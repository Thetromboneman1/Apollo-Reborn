#!/bin/bash
# Runs the real backup confirmation UI with a stub restore engine. No account data
# or real backup is read or written. Uses SIM_DEVICE or the booted iOS simulator;
# with neither, it boots a temporary one and deletes it afterwards.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEVICE="${SIM_DEVICE:-booted}"
TEMP_DEVICE=""
BUNDLE=app.apolloreborn.backupdocumenttests
WORK="$(mktemp -d /tmp/apollo-backup-document-tests.XXXXXX)"
cleanup() {
    xcrun simctl terminate "$DEVICE" "$BUNDLE" >/dev/null 2>&1 || true
    xcrun simctl uninstall "$DEVICE" "$BUNDLE" >/dev/null 2>&1 || true
    if [[ -n "$TEMP_DEVICE" ]]; then
        xcrun simctl shutdown "$TEMP_DEVICE" >/dev/null 2>&1 || true
        xcrun simctl delete "$TEMP_DEVICE" >/dev/null 2>&1 || true
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT
# Only an iOS simulator counts: a booted watch or TV can't run the test app.
if [[ -z "${SIM_DEVICE:-}" ]]; then
    PICK="$(xcrun simctl list -j | python3 -c '
import json, sys
state = json.load(sys.stdin)
booted = [d["udid"] for runtime, devices in state["devices"].items() if ".iOS-" in runtime
          for d in devices if d["state"] == "Booted"]
if booted:
    print("booted", booted[0])
    raise SystemExit
runtimes = [r for r in state["runtimes"] if r.get("isAvailable") and r.get("platform") == "iOS"]
if not runtimes:
    raise SystemExit("No iOS simulator runtime is installed.")
newest = max(runtimes, key=lambda r: [int(n) for n in r["version"].split(".")])
phones = [d for d in newest["supportedDeviceTypes"] if d.get("productFamily") == "iPhone"]
if not phones:
    raise SystemExit("The newest iOS runtime supports no iPhone simulator.")
print("create", phones[-1]["identifier"], newest["identifier"])
')"
    read -r ACTION FIRST SECOND <<< "$PICK"
    if [[ "$ACTION" == booted ]]; then
        DEVICE="$FIRST"
    else
        TEMP_DEVICE="$(xcrun simctl create "Apollo backup document tests" "$FIRST" "$SECOND")"
        DEVICE="$TEMP_DEVICE"
        xcrun simctl bootstatus "$DEVICE" -b >/dev/null
    fi
fi
mkdir -p "$WORK/Test.app"
python3 - "$WORK/Test.app/Info.plist" <<'PY'
import plistlib, sys
with open(sys.argv[1], 'wb') as output:
    plistlib.dump(dict(
        CFBundleIdentifier='app.apolloreborn.backupdocumenttests', CFBundleExecutable='Test',
        CFBundleName='Backup Document Tests', CFBundlePackageType='APPL', CFBundleVersion='1',
        CFBundleShortVersionString='1', MinimumOSVersion='15.0', UIDeviceFamily=[1, 2],
        UILaunchScreen={}, UIApplicationSceneManifest={
            'UIApplicationSupportsMultipleScenes': False,
            'UISceneConfigurations': {'UIWindowSceneSessionRoleApplication': [{
                'UISceneConfigurationName': 'Default', 'UISceneDelegateClassName': 'Test'}]}}), output)
PY
xcrun clang -target arm64-apple-ios15.0-simulator \
    -isysroot "$(xcrun --sdk iphonesimulator --show-sdk-path)" -fobjc-arc \
    -I "$ROOT/src" -framework UIKit -framework Foundation \
    "$ROOT/tests/backup_document_tests.m" "$ROOT/src/settings/ApolloBackupDocument.m" \
    -o "$WORK/Test.app/Test"
codesign -f -s - "$WORK/Test.app" >/dev/null
xcrun simctl install "$DEVICE" "$WORK/Test.app"
CONTAINER="$(xcrun simctl get_app_container "$DEVICE" "$BUNDLE" data)"
rm -f "$CONTAINER/Documents/results.json"
LAUNCHED="$(xcrun simctl launch --terminate-running-process "$DEVICE" "$BUNDLE")"
echo "$LAUNCHED"
# The app takes a few seconds, but a simulator that has only just booted on a
# busy Mac can need far longer. Stop early only if the app itself is gone.
for ((attempt=0; attempt<360; attempt++)); do
    [[ -f "$CONTAINER/Documents/results.json" ]] && break
    if ! kill -0 "${LAUNCHED##* }" 2>/dev/null; then
        sleep 1
        [[ -f "$CONTAINER/Documents/results.json" ]] && break
        echo "The test app exited before writing its results." >&2
        exit 1
    fi
    sleep 0.5
done
if [[ ! -f "$CONTAINER/Documents/results.json" ]]; then
    echo "The test app wrote no results within 3 minutes." >&2
    exit 1
fi
python3 - "$CONTAINER/Documents/results.json" <<'PY'
import json, sys
with open(sys.argv[1]) as source:
    checks = json.load(source)
for check in checks:
    print(('PASS' if check['passed'] else 'FAIL') + ': ' + check['check'])
assert len(checks) == 13 and all(check['passed'] for check in checks), 'Backup document UI checks failed'
PY
