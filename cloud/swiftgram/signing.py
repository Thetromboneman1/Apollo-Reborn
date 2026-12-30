#!/usr/bin/env python3
"""Sign Swiftgram on Linux with the existing cloud certificate.

    signing.py telegram-config --out FILE      build configuration with the Telegram API keys from 1Password
                                               (--placeholder: with stand-in keys, for a compile check)
    signing.py prepare --out-dir DIR           certificate and one profile per bundle
    signing.py sign --ipa IN --signing-dir DIR --out OUT
    signing.py verify --ipa OUT --signing-dir DIR

This never makes, renews or revokes a certificate and never deletes or changes a profile. It only adds a development
profile for a Swiftgram bundle ID when none fits the cloud certificate, for the devices the existing profile lists.
It prints no secrets, names or device identifiers: Actions logs of this repository are public.
"""
from __future__ import annotations

import argparse
import base64
import datetime as dt
import hashlib
import json
import os
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path[:0] = [str(ROOT / "scripts/cloud"), str(Path(__file__).resolve().parent)]
import check_signed  # noqa: E402
from asc_signing import (AscClient, Certificate, SetupError, Vault, field_value, list_profiles,  # noqa: E402
                         load_asc_key, log, now_utc, parse_apple_date, write_p12)
from contract import (APP_ID, BUNDLES, MINIMUM_IOS, TEAM, bundles, profile_entitlements, profile_plist,  # noqa: E402
                      signed_entitlements)

CERT_ITEM = "Signing Certificate"
CERT_SHA1_PREFIX = "0ef1e3f0"  # public fingerprint of the certificate the user chose for Swiftgram
TELEGRAM_ITEM = "Telegram API"
MINIMUM_VALIDITY = dt.timedelta(days=30)


# ---------------------------------------------------------------- Telegram API keys


def telegram_config(vault: Vault, out: Path) -> None:
    item = vault.get(TELEGRAM_ITEM)
    if item is None:
        raise SetupError(f"The '{vault.name}' 1Password vault has no '{TELEGRAM_ITEM}' item. Copy it there, with its "
                         "fields 'App api_id' and 'App api_hash', and start the build again.")
    api_id, api_hash = field_value(item, "App api_id"), field_value(item, "App api_hash")
    if not re.fullmatch(r"[1-9][0-9]{0,9}", api_id or "") or not re.fullmatch(r"[0-9a-f]{32}", api_hash or ""):
        raise SetupError(f"'{TELEGRAM_ITEM}' needs a number in 'App api_id' and 32 hex digits in 'App api_hash'.")
    print(f"::add-mask::{api_id}\n::add-mask::{api_hash}", flush=True)
    out.write_text(json.dumps(build_configuration(api_id, api_hash)))
    out.chmod(0o600)
    log("Telegram API keys found.")


def build_configuration(api_id: str, api_hash: str) -> dict:
    """The same values as scripts/configuration.json.tpl in the Swiftgram fork."""
    return {
        "bundle_id": APP_ID, "api_id": api_id, "api_hash": api_hash, "team_id": TEAM, "app_center_id": "",
        "is_internal_build": "true", "is_appstore_build": "false", "appstore_id": "0",
        "app_specific_url_scheme": "sg", "premium_iap_product_id": "", "enable_siri": False, "enable_icloud": False,
        "sg_config": "",
    }


# ---------------------------------------------------------------- certificate and profiles


def load_certificate(api: AscClient, vault: Vault) -> Certificate:
    from cryptography import x509
    from cryptography.hazmat.primitives import serialization

    item = vault.get(CERT_ITEM)
    values = [field_value(item, name) if item else None for name in ("certificate_id", "certificate_b64", "private_key_b64")]
    if not all(values):
        raise SetupError(f"'{CERT_ITEM}' in the '{vault.name}' vault is missing or incomplete.")
    asc_id, der, key_pem = str(values[0]), base64.b64decode(values[1]), base64.b64decode(values[2])
    if not hashlib.sha1(der).hexdigest().startswith(CERT_SHA1_PREFIX):
        raise SetupError(f"'{CERT_ITEM}' is not the certificate chosen for Swiftgram ({CERT_SHA1_PREFIX}...). "
                         "Nothing was signed.")
    spki = (serialization.Encoding.DER, serialization.PublicFormat.SubjectPublicKeyInfo)
    key = serialization.load_pem_private_key(key_pem, password=None)
    if x509.load_der_x509_certificate(der).public_key().public_bytes(*spki) != key.public_key().public_bytes(*spki):
        raise SetupError(f"The private key in '{CERT_ITEM}' doesn't belong to its certificate.")
    remote = api.request("GET", f"/v1/certificates/{asc_id}").get("data")
    expires = parse_apple_date(((remote or {}).get("attributes") or {}).get("expirationDate"))
    if not remote or not expires or expires - now_utc() < MINIMUM_VALIDITY:
        raise SetupError("The cloud certificate was revoked or expires within 30 days.")
    log(f"Certificate: {CERT_SHA1_PREFIX}..., expires {expires.date()}.")
    return Certificate(asc_id, der, key_pem, expires)


def check_profile(raw: bytes, suffix: str, certificate_der: bytes) -> dict:
    """The profile's plist, after checking that it can carry the entitlements this bundle is signed with."""
    name = APP_ID + suffix
    profile = profile_plist(raw)
    granted = profile["Entitlements"]
    for key, value in signed_entitlements(suffix).items():
        if granted.get(key) != value and not (key == "keychain-access-groups" and set(value) <= set(granted.get(key, []))):
            raise SetupError(f"{name}: the profile doesn't grant {key} as needed.")
    if not suffix and granted.get("aps-environment") != "development":
        raise SetupError(f"{name}: the profile has no push notifications.")
    if TEAM not in profile.get("TeamIdentifier", []):
        raise SetupError(f"{name}: the profile belongs to another team.")
    if certificate_der not in profile.get("DeveloperCertificates", []):
        raise SetupError(f"{name}: the profile doesn't list the cloud certificate.")
    if not profile.get("ProvisionedDevices"):
        raise SetupError(f"{name}: the profile lists no devices.")
    if profile["ExpirationDate"].replace(tzinfo=dt.timezone.utc) - now_utc() < MINIMUM_VALIDITY:
        raise SetupError(f"{name}: the profile expires within 30 days.")
    return profile


def ensure_profiles(api: AscClient, certificate: Certificate) -> dict[str, bytes]:
    data, _ = api.get_all(f"/v1/bundleIds?filter[identifier]={APP_ID}&limit=200")
    identifiers = {b["attributes"]["identifier"]: b["id"] for b in data}
    missing = [APP_ID + s for s in BUNDLES if APP_ID + s not in identifiers]
    if missing:
        raise SetupError(f"These App IDs aren't registered: {', '.join(missing)}.")
    existing = list_profiles(api)
    names = {p.name for p in existing}
    active = [p for p in existing if p.state == "ACTIVE" and p.content]
    app_profiles = [p for p in active if p.bundle_id == identifiers[APP_ID]]
    if not app_profiles:
        raise SetupError("No active profile for the app to copy the device list from.")
    devices = max((p.device_ids for p in app_profiles), key=len)
    cutoff = now_utc() + MINIMUM_VALIDITY
    result = {}
    for suffix, name in BUNDLES.items():
        fits = next((p for p in active if p.bundle_id == identifiers[APP_ID + suffix]
                     and certificate.asc_id in p.certificate_ids and set(devices) <= set(p.device_ids)
                     and p.expires and p.expires > cutoff), None)
        if fits:
            content = fits.content
            log(f"Profile: reusing the one for {APP_ID + suffix} (expires {fits.expires.date()}).")
        else:
            title = f"Swiftgram Cloud {name}"
            if title in names:
                title += now_utc().strftime(" %Y-%m-%d %H%M")
            content = api.request("POST", "/v1/profiles", {"data": {
                "type": "profiles",
                "attributes": {"name": title, "profileType": "IOS_APP_DEVELOPMENT"},
                "relationships": {
                    "bundleId": {"data": {"type": "bundleIds", "id": identifiers[APP_ID + suffix]}},
                    "certificates": {"data": [{"type": "certificates", "id": certificate.asc_id}]},
                    "devices": {"data": [{"type": "devices", "id": d} for d in devices]},
                },
            }})["data"]["attributes"].get("profileContent")
            log(f"Profile: added '{title}' for {APP_ID + suffix}, {len(devices)} devices.")
        result[suffix] = base64.b64decode(content or "")
        check_profile(result[suffix], suffix, certificate.der)
    return result


def prepare(vault: Vault, out: Path) -> None:
    out.mkdir(mode=0o700, parents=True, exist_ok=True)
    api = AscClient(load_asc_key(vault))
    certificate = load_certificate(api, vault)
    for suffix, raw in ensure_profiles(api, certificate).items():
        (out / f"{BUNDLES[suffix]}.mobileprovision").write_bytes(raw)
    password, _, team = write_p12(certificate, out / "signing.p12")
    if team != TEAM:
        raise SetupError("The cloud certificate belongs to another team.")
    password_file = out / "signing.p12.password"
    password_file.write_text(password)
    password_file.chmod(0o600)
    (out / "certificate.der").write_bytes(certificate.der)
    log("Signing files ready.")


# ---------------------------------------------------------------- sign and verify


def unpack(ipa: Path, work: Path) -> Path:
    subprocess.run(["unzip", "-q", str(ipa.resolve()), "Payload/*", "-d", str(work)], check=True)
    apps = list((work / "Payload").glob("*.app"))
    if len(apps) != 1:
        raise SetupError("The IPA doesn't hold exactly one app.")
    return apps[0]


def sign(ipa: Path, signing_dir: Path, out: Path, rcodesign: str) -> None:
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        app = unpack(ipa, work)
        # rcodesign takes every RCODESIGN_* variable for a setting of its own and stops at one it doesn't know,
        # such as the workflow's RCODESIGN_SHA256.
        environment = {k: v for k, v in os.environ.items() if not k.startswith("RCODESIGN_")}

        def run(target: Path, entitlements: dict | None = None) -> None:
            command = [rcodesign, "sign", "--p12-file", str(signing_dir / "signing.p12"), "--p12-password-file",
                       str(signing_dir / "signing.p12.password"), "--timestamp-url", "none", "--shallow"]
            if entitlements is not None:
                plist = work / "entitlements.plist"
                plist.write_bytes(plistlib.dumps(entitlements))
                command += ["--entitlements-xml-file", str(plist)]
            result = subprocess.run([*command, str(target)], capture_output=True, text=True, env=environment)
            if result.returncode:
                print(result.stderr[-1500:], flush=True)
                raise SetupError(f"Could not sign {target.relative_to(app.parent)}.")
            log(f"  signed {target.relative_to(app.parent)}")

        # Inside out: a bundle's seal covers the signatures of what is in it.
        for dylib in sorted(app.rglob("*.dylib")):
            run(dylib)
        for framework in sorted(app.rglob("*.framework"), key=lambda p: -len(p.parts)):
            run(framework)
        for suffix, bundle in sorted(bundles(app).items(), key=lambda entry: -len(entry[1].parts)):
            shutil.copyfile(signing_dir / f"{BUNDLES[suffix]}.mobileprovision", bundle / "embedded.mobileprovision")
            run(bundle, signed_entitlements(suffix))
        out.unlink(missing_ok=True)
        subprocess.run(["zip", "-qry", "-6", str(out.resolve()), "Payload"], cwd=work, check=True)
    log(f"Signed IPA: {out.stat().st_size / 1048576:.1f} MB.")


def verify(ipa: Path, signing_dir: Path) -> dict:
    """Swiftgram's own requirements, on top of check_signed.py's check of every signature and seal."""
    from cryptography.hazmat.primitives.serialization import Encoding
    from cryptography.hazmat.primitives.serialization.pkcs7 import load_der_pkcs7_certificates

    certificate = (signing_dir / "certificate.der").read_bytes()
    with tempfile.TemporaryDirectory() as tmp:
        app = unpack(ipa, Path(tmp))
        if (app / "Watch").exists():
            raise SetupError("The IPA holds a watch app, which this build doesn't sign.")
        versions = set()
        for suffix, bundle in bundles(app).items():
            info = plistlib.loads((bundle / "Info.plist").read_bytes())
            versions.add((info["CFBundleShortVersionString"], info["CFBundleVersion"]))
            slots = check_signed.parse(bundle / info["CFBundleExecutable"])["slots"]
            if plistlib.loads(slots[5][8:]) != signed_entitlements(suffix):
                raise SetupError(f"{APP_ID + suffix}: signed with other entitlements than expected.")
            signers = [c.public_bytes(Encoding.DER) for c in load_der_pkcs7_certificates(slots[0x10000][8:])]
            if certificate not in signers:
                raise SetupError(f"{APP_ID + suffix}: not signed with the cloud certificate.")
            check_profile((bundle / "embedded.mobileprovision").read_bytes(), suffix, certificate)
            if not suffix and info["MinimumOSVersion"] != MINIMUM_IOS:
                raise SetupError(f"The app needs iOS {info['MinimumOSVersion']}, expected {MINIMUM_IOS}.")
        if len(versions) != 1:
            raise SetupError("The app and its extensions have different versions.")
    version, build = versions.pop()
    log(f"Swiftgram check passed: {version} ({build}), {len(BUNDLES)} bundles, development push, app group and "
        "profiles match the cloud certificate.")
    return {"version": version, "build": build}


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--vault", default=os.environ.get("APOLLO_CLOUD_VAULT", "Apollo Cloud"))
    sub = parser.add_subparsers(dest="command", required=True)
    config = sub.add_parser("telegram-config")
    config.add_argument("--out", type=Path, required=True)
    config.add_argument("--placeholder", action="store_true")
    sub.add_parser("prepare").add_argument("--out-dir", type=Path, required=True)
    for name in ("sign", "verify"):
        p = sub.add_parser(name)
        p.add_argument("--ipa", type=Path, required=True)
        p.add_argument("--signing-dir", type=Path, required=True)
        if name == "sign":
            p.add_argument("--out", type=Path, required=True)
            p.add_argument("--rcodesign", default="rcodesign")
    args = parser.parse_args()
    try:
        if args.command == "telegram-config":
            if args.placeholder:
                args.out.write_text(json.dumps(build_configuration("1", "0" * 32)))
            else:
                telegram_config(Vault(args.vault), args.out)
        elif args.command == "prepare":
            prepare(Vault(args.vault), args.out_dir)
        elif args.command == "sign":
            sign(args.ipa, args.signing_dir, args.out, args.rcodesign)
        else:
            verify(args.ipa, args.signing_dir)
    except (SetupError, ValueError) as error:
        print(f"::error title=Swiftgram signing::{error}", flush=True)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
