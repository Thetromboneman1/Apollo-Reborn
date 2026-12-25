#!/bin/bash
# Linux (cloud session) stand-in for the Mac toolchain the host tests use.
#
# The host tests (tests/run_*_tests.sh) call `xcrun --sdk macosx clang ...
# -framework Foundation` and some run Theos's logos.pl. On Linux this installs:
#   * libobjc2, libdispatch and GNUstep Base built with clang (ARC and blocks)
#     under /opt/gnustep, at pinned versions;
#   * a small compat library + prelude header for the Foundation APIs GNUstep
#     lacks (scripts/linux-host/compat), and CommonCrypto's digests on OpenSSL;
#   * an `xcrun` shim in /usr/local/bin that compiles against all of that;
#   * Theos at $THEOS, or ~/theos, unless it is there already (for logos.pl; the
#     iOS SDK and Swift toolchain come from setup-ios-toolchain.sh).
#
# GNUstep is close to Apple's Foundation but not identical: a test that passes
# here is a good sign, not a guarantee. Run as root; safe to run again.
set -euo pipefail
HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PREFIX=/opt/gnustep
SRC=/opt/src
export CC=clang CXX=clang++

apt-get update -qq
apt-get install -y -qq cmake ninja-build libffi-dev libxml2-dev libgnutls28-dev libicu-dev \
    libcurl4-gnutls-dev libxslt1-dev libssl-dev zlib1g-dev pkg-config libclang-rt-18-dev >/dev/null

mkdir -p "$SRC"
clone() { [ -d "$SRC/$2" ] || git clone -q --depth 1 --branch "$3" "$1" "$SRC/$2"; }

if [ ! -f "$PREFIX/lib/libobjc.so" ]; then
    clone https://github.com/gnustep/libobjc2.git libobjc2 v2.2.1
    (cd "$SRC/libobjc2" && git submodule update -q --init --depth 1 &&
     cmake -S . -B build -G Ninja -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_BUILD_TYPE=Release \
        -DTESTS=OFF -DGNUSTEP_INSTALL_TYPE=NONE >/dev/null && ninja -C build install >/dev/null)
fi

if [ ! -f "$PREFIX/lib/libdispatch.so" ]; then
    clone https://github.com/swiftlang/swift-corelibs-libdispatch.git libdispatch swift-6.0.3-RELEASE
    (cd "$SRC/libdispatch" &&
     cmake -S . -B build -G Ninja -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_BUILD_TYPE=Release \
        -DINSTALL_PRIVATE_HEADERS=YES -DBUILD_TESTING=OFF >/dev/null && ninja -C build install >/dev/null)
fi

if [ ! -f "$PREFIX/share/GNUstep/Makefiles/GNUstep.sh" ]; then
    clone https://github.com/gnustep/tools-make.git tools-make make-2_9_2
    (cd "$SRC/tools-make" && ./configure -q --prefix="$PREFIX" --with-layout=fhs \
        --with-library-combo=ng-gnu-gnu --enable-objc-arc >/dev/null && make -s install >/dev/null)
fi

if [ ! -f "$PREFIX/lib/libgnustep-base.so" ]; then
    clone https://github.com/gnustep/libs-base.git libs-base base-1_31_1
    # GNUstep packs short strings into the pointer just as the compiler packs
    # short literals, so the two can't be told apart; on Apple they can. Only
    # literals stay packed (ApolloLinuxPrelude.h gives those the literal class).
    sed -i 's/useTinyStrings = objc_registerSmallObjectClass_np/objc_registerSmallObjectClass_np/' \
        "$SRC/libs-base/Source/GSString.m"
    # GNUstep.sh reads unset variables.
    (cd "$SRC/libs-base" && set +u && . "$PREFIX/share/GNUstep/Makefiles/GNUstep.sh" &&
     CPPFLAGS="-I$PREFIX/include" LDFLAGS="-L$PREFIX/lib -Wl,-rpath,$PREFIX/lib" \
     ./configure -q --prefix="$PREFIX" --disable-importing-config-file >/dev/null &&
     make -s -j"$(nproc)" >/dev/null 2>&1 && make -s install >/dev/null)
fi

# Apple's NSDictionary key type has no bound; GNUstep's `KeyT:id<NSCopying>`
# makes `^(NSString *key, ...)` enumeration blocks a type error.
sed -i 's/KeyT *: *id<NSCopying>/KeyT/g' "$PREFIX"/include/Foundation/{NSDictionary,NSOrderedSet,NSProgress,NSSet,NSUbiquitousKeyValueStore}.h

for header in ApolloLinuxPrelude.h CommonCrypto/CommonDigest.h CoreFoundation/CoreFoundation.h \
              CoreGraphics/CoreGraphics.h os/log.h; do
    install -D -m 0644 "$HERE/compat/$header" "$PREFIX/compat/include/$header"
done
clang -shared -fPIC -fobjc-arc -fobjc-runtime=gnustep-2.2 -fblocks -DGNUSTEP -DGNUSTEP_BASE_LIBRARY=1 \
    -DGNUSTEP_RUNTIME=1 -D_NONFRAGILE_ABI=1 -I"$PREFIX/compat/include" -I"$PREFIX/include" \
    "$HERE/compat/ApolloLinuxCompat.m" -L"$PREFIX/lib" -lgnustep-base -lobjc \
    -o "$PREFIX/lib/libapollolinuxcompat.so"
clang -c -O2 -fPIC "$HERE/compat/asan_defaults.c" -o "$PREFIX/lib/apollo_asan_defaults.o"
echo "$PREFIX/lib" > /etc/ld.so.conf.d/gnustep.conf && ldconfig
install -m 0755 "$HERE/xcrun" /usr/local/bin/xcrun

THEOS="${THEOS:-$HOME/theos}"
[ -d "$THEOS" ] || git clone -q --recursive --depth 1 https://github.com/theos/theos.git "$THEOS"

echo "Apollo-Reborn Linux host tooling ready (GNUstep in $PREFIX, Theos in $THEOS)"
