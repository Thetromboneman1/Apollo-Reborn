#!/usr/bin/env python3
"""Read-only review of the Apple developer account behind Swiftgram's signing.

Answers, without a Mac: which development certificates exist, whether the
Swiftgram app IDs have push enabled, and which provisioning profiles cover the
app and its extensions. Every App Store Connect call is a GET; nothing is
created, changed or revoked. Of the vault's items only `ASC API Key` is opened;
the others are checked by title.

Actions logs on this fork are public, so this prints no names, device
identifiers, key identifiers or secrets.
"""
from __future__ import annotations

import base64
import hashlib
import json
import os
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request

ASC_BASE = "https://api.appstoreconnect.apple.com"
KEY_ITEM = "ASC API Key"
MAIN_BUNDLE = "com.boneman.swiftgram"
SUFFIXES = ("", ".Share", ".NotificationContent", ".NotificationService", ".SiriIntents", ".Widget", ".BroadcastUpload")
# Public fingerprint of the certificate that signed the archived Mac builds.
MAC_CERT_SHA1 = "e93b5c057b6906aa93c538c799cc5036ea948d31"
UUID_RE = re.compile(r"\b[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\b")
KEY_ID_RE = re.compile(r"^[A-Z0-9]{10}$")


def op(*args: str) -> str:
    result = subprocess.run(["op", *args], capture_output=True, text=True, stdin=subprocess.DEVNULL)
    if result.returncode != 0:
        raise SystemExit(f"::error::1Password `op {args[0]}` failed; check the token and its vault access")
    return result.stdout


def load_key(vault: str) -> tuple[str, str, str]:
    item = json.loads(op("item", "get", KEY_ITEM, "--vault", vault, "--format", "json"))
    values = [str(entry.get("value") or "").strip() for entry in item.get("fields", [])]
    files = item.get("files", [])
    key_id = next((v for v in values if KEY_ID_RE.match(v)), None)
    if key_id is None:
        names = (re.search(r"AuthKey_([A-Z0-9]{10})\.p8", str(f.get("name", ""))) for f in files)
        key_id = next((m.group(1) for m in names if m), None)
    issuer = next((m.group(0) for v in values for m in [UUID_RE.search(v)] if m), None)
    pem = next((v for v in values if "BEGIN PRIVATE KEY" in v), None)
    if pem is None:
        attached = next((f for f in files if str(f.get("name", "")).lower().endswith(".p8")), None)
        if attached:
            pem = op("read", f"op://{item['vault']['id']}/{item['id']}/{attached['id']}")
    if not (key_id and issuer and pem):
        raise SystemExit(f"::error::'{KEY_ITEM}' is missing its key ID, issuer ID or .p8 file")
    return key_id, issuer, pem


def make_token(key_id: str, issuer: str, pem: str) -> str:
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

    def encode(data: bytes) -> str:
        return base64.urlsafe_b64encode(data).rstrip(b"=").decode()

    now = int(time.time())
    header = {"alg": "ES256", "kid": key_id, "typ": "JWT"}
    payload = {"iss": issuer, "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    unsigned = ".".join(encode(json.dumps(part).encode()) for part in (header, payload))
    key = serialization.load_pem_private_key(pem.encode(), password=None)
    r, s = decode_dss_signature(key.sign(unsigned.encode(), ec.ECDSA(hashes.SHA256())))
    return unsigned + "." + encode(r.to_bytes(32, "big") + s.to_bytes(32, "big"))


def get_all(token: str, path: str) -> tuple[list[dict], list[dict]]:
    data: list[dict] = []
    included: list[dict] = []
    url: str | None = ASC_BASE + path
    while url:
        if not url.startswith(ASC_BASE + "/"):
            raise SystemExit("::error::unexpected App Store Connect page address")
        request = urllib.request.Request(url, method="GET", headers={"Authorization": f"Bearer {token}"})
        try:
            with urllib.request.urlopen(request, timeout=60) as response:
                page = json.load(response)
        except urllib.error.HTTPError as error:
            raise SystemExit(f"::error::App Store Connect GET {path.split('?')[0]} returned {error.code}") from None
        data += page.get("data", [])
        included += page.get("included", [])
        url = (page.get("links") or {}).get("next")
    return data, included


def main() -> int:
    vault = os.environ["CLOUD_VAULT"]
    titles = {str(i.get("title", "")) for i in json.loads(op("item", "list", "--vault", vault, "--format", "json"))}
    print("Vault items present:")
    for title in (KEY_ITEM, "Signing Certificate", "Swiftgram Signing", "Telegram API", "Cloudflare API Token"):
        print(f"  {title}: {'yes' if title in titles else 'NO'}")

    token = make_token(*load_key(vault))

    certificates, _ = get_all(token, "/v1/certificates?limit=200")
    labels: dict[str, str] = {}
    print("Certificates:")
    for certificate in certificates:
        attributes = certificate["attributes"]
        sha1 = hashlib.sha1(base64.b64decode(attributes.get("certificateContent") or "")).hexdigest()
        mark = " <- signed the archived Mac builds" if sha1 == MAC_CERT_SHA1 else ""
        labels[certificate["id"]] = sha1[:8]
        print(f"  {sha1[:8]} {attributes.get('certificateType')} expires {str(attributes.get('expirationDate'))[:10]}{mark}")

    bundles, included = get_all(token, "/v1/bundleIds?limit=200&include=bundleIdCapabilities&limit[bundleIdCapabilities]=50")
    capabilities = {i["id"]: i["attributes"]["capabilityType"] for i in included if i["type"] == "bundleIdCapabilities"}
    by_identifier = {b["attributes"]["identifier"]: b for b in bundles}
    print("App IDs:")
    for suffix in SUFFIXES:
        bundle = by_identifier.get(MAIN_BUNDLE + suffix)
        if bundle is None:
            print(f"  {MAIN_BUNDLE + suffix}: NOT REGISTERED")
            continue
        links = (bundle.get("relationships", {}).get("bundleIdCapabilities", {}).get("data")) or []
        found = sorted(capabilities.get(link["id"], "?") for link in links)
        print(f"  {MAIN_BUNDLE + suffix}: {', '.join(found) or 'no capabilities'}")

    profiles, included = get_all(
        token, "/v1/profiles?limit=200&include=bundleId,certificates,devices"
               "&limit[certificates]=50&limit[devices]=50")
    identifiers = {i["id"]: i["attributes"]["identifier"] for i in included if i["type"] == "bundleIds"}
    print("Swiftgram profiles:")
    count = 0
    for profile in profiles:
        relations = profile.get("relationships", {})
        bundle_link = (relations.get("bundleId", {}).get("data")) or {}
        identifier = identifiers.get(bundle_link.get("id"), "")
        if identifier != MAIN_BUNDLE and not identifier.startswith(MAIN_BUNDLE + "."):
            continue
        count += 1
        attributes = profile["attributes"]
        used = [labels.get(c["id"], "unknown") for c in (relations.get("certificates", {}).get("data") or [])]
        devices = len(relations.get("devices", {}).get("data") or [])
        print(f"  {identifier}: {attributes.get('profileType')} {attributes.get('profileState')} "
              f"expires {str(attributes.get('expirationDate'))[:10]}, certificates {', '.join(used) or 'none'}, "
              f"{devices} devices")
    if count == 0:
        print("  none")
    return 0


if __name__ == "__main__":
    sys.exit(main())
