#!/bin/bash
# Turn the built .deb and widget extension into the unsigned phone IPA, with the
# same steps and scripts as build-ipa.yml's Liquid Glass build. Linux.
#
#   package-phone-ipa.sh <base.ipa> <tweak.deb> <output.ipa>
#
# Needs setup-ios-toolchain.sh and build-widgets.sh first, and cyan on PATH.
set -euo pipefail
[[ $# == 3 ]] || { echo "usage: $0 <base.ipa> <tweak.deb> <output.ipa>" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BASE="$(realpath "$1")" DEB="$(realpath "$2")" OUT="$(realpath -m "$3")"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
cd "$ROOT"

# The base IPA's frameworks are signed with entitlements, and rcodesign carries
# those over where codesign drops them; iOS only allows them on main binaries.
cp "$BASE" "$WORK/base.ipa"
(cd "$WORK" && unzip -q base.ipa 'Payload/*.app/Frameworks/*' &&
    for framework in Payload/*.app/Frameworks/*.framework; do
        ldid -S "$framework/$(basename "$framework" .framework)"
    done && zip -qr base.ipa Payload && rm -r Payload)
bash ./build-ipa.sh --ipa "$WORK/base.ipa" --deb "$DEB" -o "$WORK/injected.ipa"
bash ./scripts/inject-widgets.sh --ipa "$WORK/injected.ipa" -o "$WORK/widgets.ipa"
rm "$WORK/injected.ipa"
bash ./patch.sh "$WORK/widgets.ipa" -o "$OUT" --liquid-glass --url-schemes dystopia,redreader --fix-safari-extension

entries="$(unzip -Z1 "$OUT")"
for need in Frameworks/ApolloReborn.dylib Frameworks/ApolloOpenInFix.dylib PlugIns/Apollofari.appex/Info.plist \
    PlugIns/ApollofariLegacy.appex/Info.plist PlugIns/ApolloRebornWidgets.appex/ApolloRebornWidgets; do
    grep -qE "^Payload/[^/]+\.app/$need\$" <<<"$entries" || { echo "Error: $OUT is missing $need" >&2; exit 1; }
done
if grep -q 'PlugIns/AthenaWidgetExtension\.appex/' <<<"$entries"; then
    echo "Error: $OUT still contains the stock widget" >&2
    exit 1
fi
# The alternate icons can go missing without any step failing.
unzip -p "$OUT" 'Payload/*.app/Info.plist' > "$WORK/Info.plist"
python3 - "$WORK/Info.plist" liquid-glass/icons.json <<'PY'
import json, plistlib, sys
info = plistlib.load(open(sys.argv[1], "rb"))
have = info["CFBundleIcons"]["CFBundleAlternateIcons"]
missing = [i["id"] for i in json.load(open(sys.argv[2]))["icons"] if i["id"] not in have]
if missing:
    sys.exit(f"Error: {len(missing)} alternate icons missing from Info.plist: {', '.join(missing[:5])}")
print(f"{len(have)} alternate icon names present")
PY
echo "Unsigned IPA: $OUT ($(wc -c < "$OUT") bytes)"
