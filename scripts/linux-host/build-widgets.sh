#!/bin/bash
# Build ApolloRebornWidgets.appex on Linux, from the settings in
# widgets/project.yml. Needs scripts/linux-host/setup-ios-toolchain.sh first.
#
# Three things only Xcode can make are kept, compiled, in widget-resources/:
# Assets.car, Info.plist and the App Intents metadata. INPUTS.sha256 there
# records what they were made from, and the build stops if that has changed.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
THEOS="${THEOS:-$HOME/theos}"
SDK="$THEOS/sdks/iPhoneOS26.0.sdk"
TARGET=arm64-apple-ios17.0
OUT="$ROOT/widgets/build/Build/Products/Release-iphoneos"
OBJ="$ROOT/widgets/build/linux"
APPEX="$OUT/ApolloRebornWidgets.appex"

cd "$ROOT"
python3 "$HERE/widget_resource_inputs.py" --check
rm -rf "$APPEX" "$APPEX.dSYM" "$OBJ"
mkdir -p "$APPEX" "$OBJ"

python3 "$HERE/intentdefinition_to_swift.py" widgets/Sources/RebornWidgets.intentdefinition > "$OBJ/Intents.swift"

# shellcheck disable=SC2207
OBJC=($(sed -n 's|^ *- path: ../\(src/palhome/.*\.m\)$|\1|p' widgets/project.yml))
[[ ${#OBJC[@]} -gt 0 ]] || { echo "Error: no Objective-C sources in widgets/project.yml" >&2; exit 1; }
CC="$THEOS/toolchain/linux/iphone/bin/clang"
printf '%s\n' "${OBJC[@]}" | xargs -P "$(nproc)" -I{} sh -c \
    '"$1" -target "$2" -isysroot "$3" -resource-dir "$4" -fobjc-arc -fapplication-extension -Os -g -Isrc -c "$5" -o "$6/$(basename "$5" .m).o"' \
    _ "$CC" "$TARGET" "$SDK" "$THEOS/toolchain/swift/lib/swift/clang" {} "$OBJ"

"$THEOS/toolchain/swift/bin/swiftc" -c -wmo -O -g -swift-version 5 -parse-as-library -application-extension \
    -module-name ApolloRebornWidgets -target "$TARGET" -sdk "$SDK" \
    -resource-dir "$THEOS/toolchain/swift/lib/swift" -import-objc-header widgets/Sources/PalHomeBridge.h \
    -Xcc -Isrc widgets/Sources/*.swift "$OBJ/Intents.swift" -o "$OBJ/Widgets.o"

"$CC" -target "$TARGET" -isysroot "$SDK" -resource-dir "$THEOS/toolchain/swift/lib/swift/clang" \
    -fapplication-extension -fobjc-arc -fobjc-link-runtime -e _NSExtensionMain -Wl,-dead_strip \
    -L"$THEOS/toolchain/swift/lib/swift/iphoneos" -L"$SDK/usr/lib/swift" \
    -rpath /usr/lib/swift -rpath @executable_path/Frameworks -rpath @executable_path/../../Frameworks \
    "$OBJ"/*.o -framework Foundation -framework UIKit -framework ImageIO -o "$APPEX/ApolloRebornWidgets"

"$THEOS/toolchain/linux/iphone/bin/dsymutil" "$APPEX/ApolloRebornWidgets" -o "$APPEX.dSYM"
"$THEOS/toolchain/linux/iphone/bin/strip" -S -x "$APPEX/ApolloRebornWidgets"
cp -R "$HERE/widget-resources/Assets.car" "$HERE/widget-resources/Info.plist" \
    "$HERE/widget-resources/Metadata.appintents" widgets/Sources/RebornWidgets.intentdefinition "$APPEX/"
echo "Built $APPEX"
