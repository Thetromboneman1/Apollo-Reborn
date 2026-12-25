#!/bin/bash
# Set up everything `make package`, the widget extension and the IPA packaging
# scripts need on Ubuntu 24.04 (x86-64), so phone builds don't wait for a Mac.
#
#   THEOS=~/theos scripts/linux-host/setup-ios-toolchain.sh
#
# Installs into $THEOS (cloned here if missing):
#   * Swift 6.2 for Linux, the compiler Xcode 26.0.1 matches, with the iOS
#     runtime libraries from Swift's own macOS download. Its resource folder is
#     put together from the macOS files only: the Linux copies of Dispatch and
#     friends clash with the SDK's.
#   * the iPhoneOS 26.0 SDK. That copy leaves the Swift symbols out of some
#     frameworks' link lists, so those lists come from its 26.5 folder.
#   * LLVM 19's linker and Mach-O tools, and ldid.
# and into /usr/local/bin and /usr/libexec the Mac commands the scripts call
# (mactools/). Run as root or with sudo available. Safe to run again.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
THEOS="${THEOS:-$HOME/theos}"
THEOS_COMMIT=9bc73406cf80b711ef4d02c15ff1dedc4478a275 # as in build-ipa.yml
SDKS_COMMIT=e006ed40fc54e646622695c057bf430cc4babd57
SWIFT=swift-6.2-RELEASE
SWIFT_LINUX_SHA256=8e3d63a3371caad495e694414b9b9a22c5f68c6473077406c7296472a41bc077
SWIFT_MACOS_SHA256=9eac4a13500c7a6dedfd90814fd31c17af2efc38150137b56b70bf5f44b2d64b
LDID_SHA256=4b8862b2fefa2cd7fa8f88cb0310779619aeaa8c72d6aff22f019b470f2fa99a
LLVM=/usr/lib/llvm-19/bin
SUDO=""
[[ "$(id -u)" == 0 ]] || SUDO=sudo

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
fetch() { # fetch <url> <sha256> <file>
    curl -fsSL --retry 3 -o "$3" "$1"
    echo "$2  $3" | sha256sum -c - >/dev/null || { echo "Error: checksum mismatch for $1" >&2; exit 1; }
}

echo "==> Packages"
$SUDO apt-get update -qq
$SUDO apt-get install -y -qq --no-install-recommends lld-19 llvm-19 p7zip-full cpio fakeroot rsync \
    zip unzip xz-utils libncurses-dev libcurl4 libxml2 libstdc++-13-dev libc6-dev binutils >/dev/null

if [[ ! -f "$THEOS/makefiles/common.mk" ]]; then
    echo "==> Theos"
    git init -q "$THEOS"
    git -C "$THEOS" fetch -q --depth 1 https://github.com/theos/theos.git "$THEOS_COMMIT"
    git -C "$THEOS" checkout -q FETCH_HEAD
    git -C "$THEOS" submodule update -q --init --recursive --depth 1
fi

TOOLCHAIN="$THEOS/toolchain/apollo-linux"
if [[ ! -f "$TOOLCHAIN/.done-$SWIFT" ]]; then
    echo "==> Swift"
    rm -rf "$TOOLCHAIN"
    mkdir -p "$TOOLCHAIN/linux" "$TOOLCHAIN/macos"
    fetch "https://download.swift.org/swift-6.2-release/ubuntu2404/$SWIFT/$SWIFT-ubuntu24.04.tar.gz" \
        "$SWIFT_LINUX_SHA256" "$WORK/swift.tar.gz" &
    linux=$!
    fetch "https://download.swift.org/swift-6.2-release/xcode/$SWIFT/$SWIFT-osx.pkg" "$SWIFT_MACOS_SHA256" "$WORK/swift.pkg"
    wait "$linux"
    tar xzf "$WORK/swift.tar.gz" -C "$TOOLCHAIN/linux" --strip-components=1 --exclude='*/lldb*' --exclude='*/swift_static/*'
    rm "$WORK/swift.tar.gz"
    # The whole package unpacks to 6 GB; keep only the iOS parts.
    (cd "$TOOLCHAIN/macos" && 7z e -so "$WORK/swift.pkg" 'Payload~' 2>/dev/null |
        cpio -idm --quiet './usr/lib/swift/iphoneos/*' './usr/lib/swift/shims/*' './usr/lib/swift/apinotes/*' \
            './usr/lib/clang/17/lib/darwin/libclang_rt.ios.a')
    rm "$WORK/swift.pkg"
    install -D "$TOOLCHAIN/macos/usr/lib/clang/17/lib/darwin/libclang_rt.ios.a" \
        "$TOOLCHAIN/linux/usr/lib/clang/17/lib/darwin/libclang_rt.ios.a"
    touch "$TOOLCHAIN/.done-$SWIFT"
fi
SW="$TOOLCHAIN/linux/usr"

echo "==> Theos toolchain"
T="$THEOS/toolchain/swift"
rm -rf "$T"
mkdir -p "$T/bin" "$T/lib/swift" "$THEOS/toolchain/linux/host/bin" "$THEOS/toolchain/linux/iphone/bin"
ln -s "$SW"/bin/* "$T/bin/"
for part in iphoneos shims apinotes; do ln -s "$TOOLCHAIN/macos/usr/lib/swift/$part" "$T/lib/swift/$part"; done
ln -s "$SW/lib/swift/host" "$T/lib/swift/host"
ln -s "$SW/lib/clang/17" "$T/lib/swift/clang"
wrapper() { # wrapper <file> <command line>
    rm -f "$1"
    printf '#!/bin/sh\nexec %s "$@"\n' "$2" > "$1"
    chmod +x "$1"
}
# Apple's swiftc turns the add-on modules (Translation + SwiftUI, ...) on itself.
wrapper "$T/bin/swiftc" "$SW/bin/swiftc -Xfrontend -enable-cross-import-overlays"
wrapper "$THEOS/toolchain/linux/host/bin/swift" "$SW/bin/swift"
B="$THEOS/toolchain/linux/iphone/bin"
for tool in clang clang++; do
    wrapper "$B/$tool" "$SW/bin/$tool --ld-path=$LLVM/ld64.lld -mlinker-version=820 -Wno-unused-command-line-argument"
done
ln -sf "$LLVM/llvm-lipo" "$B/lipo"
ln -sf "$LLVM/llvm-strip" "$B/strip"
ln -sf "$LLVM/llvm-libtool-darwin" "$B/libtool"
ln -sf "$LLVM/llvm-otool" "$B/otool"
ln -sf "$LLVM/llvm-install-name-tool" "$B/install_name_tool"
ln -sf "$LLVM/llvm-ar" "$B/ar"
ln -sf "$LLVM/dsymutil" "$B/dsymutil"
wrapper "$B/codesign_allocate" /bin/true
fetch https://github.com/ProcursusTeam/ldid/releases/download/v2.1.5-procursus7/ldid_linux_x86_64 "$LDID_SHA256" "$B/ldid"
chmod +x "$B/ldid"

SDK="$THEOS/sdks/iPhoneOS26.0.sdk"
if [[ ! -f "$SDK/.apollo-linux-$SDKS_COMMIT" ]]; then
    echo "==> iPhoneOS 26.0 SDK"
    rm -rf "$SDK"
    git init -q "$WORK/sdks"
    git -C "$WORK/sdks" remote add origin https://github.com/xybp888/iOS-SDKs.git
    git -C "$WORK/sdks" config remote.origin.promisor true
    git -C "$WORK/sdks" config remote.origin.partialclonefilter blob:none
    git -C "$WORK/sdks" fetch -q --depth 1 --filter=blob:none origin "$SDKS_COMMIT"
    git -C "$WORK/sdks" sparse-checkout set --no-cone '/iPhoneOS26.0.sdk/' '/iPhoneOS26.5.sdk/**/*.tbd'
    git -C "$WORK/sdks" checkout -q FETCH_HEAD
    python3 "$HERE/complete_sdk_tbds.py" "$WORK/sdks/iPhoneOS26.0.sdk" "$WORK/sdks/iPhoneOS26.5.sdk"
    mkdir -p "$THEOS/sdks"
    mv "$WORK/sdks/iPhoneOS26.0.sdk" "$SDK"
    touch "$SDK/.apollo-linux-$SDKS_COMMIT"
fi

echo "==> Mac commands for the packaging scripts"
$SUDO install -d /usr/libexec
$SUDO install -m 755 "$HERE/mactools/PlistBuddy" /usr/libexec/PlistBuddy
$SUDO install -m 755 "$HERE/mactools/plutil" "$HERE/mactools/vtool" /usr/local/bin/
for tool in otool lipo install_name_tool ldid; do $SUDO ln -sf "$B/$tool" "/usr/local/bin/$tool"; done
echo "==> Ready: $("$SW/bin/swiftc" --version 2>/dev/null | head -1)"
