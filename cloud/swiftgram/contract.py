"""What a Swiftgram phone build must be: its bundles, team and entitlements. Standard library only."""
from __future__ import annotations

import plistlib
import re
from pathlib import Path

TEAM = "B86H3B6X8P"
APP_ID = "com.boneman.swiftgram"
GROUP = f"group.{APP_ID}"
MINIMUM_IOS = "15.0"
# Bundle ID suffix -> the profile file name Swiftgram's build looks for.
BUNDLES = {
    "": "Telegram",
    ".Share": "Share",
    ".NotificationContent": "NotificationContent",
    ".NotificationService": "NotificationService",
    ".SiriIntents": "Intents",
    ".Widget": "Widget",
    ".BroadcastUpload": "BroadcastUpload",
}


def profile_plist(raw: bytes) -> dict:
    match = re.search(rb"<\?xml.*?</plist>", raw, re.S)  # the signature wraps the plist unencrypted
    if not match:
        raise ValueError("the provisioning profile has no plist in it")
    return plistlib.loads(match.group(0))


def profile_entitlements(suffix: str) -> dict:
    """The entitlements an Apple development profile grants this bundle."""
    entitlements = {
        "application-identifier": f"{TEAM}.{APP_ID}{suffix}",
        "com.apple.developer.team-identifier": TEAM,
        "com.apple.security.application-groups": [GROUP],
        "get-task-allow": True,
        "keychain-access-groups": [f"{TEAM}.*"],
    }
    if not suffix:
        entitlements["aps-environment"] = "development"
    return entitlements


def signed_entitlements(suffix: str) -> dict:
    """The entitlements a bundle is signed with, the same as Swiftgram's own build gives it.

    The app and the share extension list theirs in Telegram/BUILD, without a keychain group: adding one would change
    where the app looks for the keys it already stored. The other extensions take everything their profile grants.
    """
    entitlements = profile_entitlements(suffix)
    if suffix in ("", ".Share"):
        del entitlements["keychain-access-groups"]
    return entitlements


def bundles(app: Path) -> dict[str, Path]:
    """Bundle ID suffix -> path, for the app and every extension. Fails unless they are exactly the expected ones."""
    found: dict[str, Path] = {}
    for path in [app, *sorted(app.rglob("*.appex"))]:
        identifier = plistlib.loads((path / "Info.plist").read_bytes())["CFBundleIdentifier"]
        if not identifier.startswith(APP_ID):
            raise ValueError(f"{path.name} has the bundle ID {identifier}")
        found[identifier[len(APP_ID):]] = path
    if set(found) != set(BUNDLES):
        raise ValueError(f"unexpected bundles: missing {sorted(set(BUNDLES) - set(found))}, "
                         f"extra {sorted(set(found) - set(BUNDLES))}")
    return found
