#!/usr/bin/env python3
"""Stand-in provisioning profiles for compiling Swiftgram without any signing material.

    python3 cloud/swiftgram/compile_inputs.py DIR

Bazel needs a profile per bundle to work out entitlements, but nothing is signed on the Mac runner. These are signed
with a throwaway key made here, and the Linux signing step replaces every one with Apple's.
"""
from __future__ import annotations

import datetime as dt
import plistlib
import subprocess
import sys
import tempfile
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from contract import APP_ID, BUNDLES, TEAM, profile_entitlements  # noqa: E402


def main() -> int:
    out = Path(sys.argv[1]) / "profiles"
    out.mkdir(parents=True)
    now = dt.datetime.now(dt.timezone.utc).replace(tzinfo=None, microsecond=0)
    with tempfile.TemporaryDirectory() as tmp:
        key, cert, body = (str(Path(tmp) / name) for name in ("key.pem", "cert.pem", "body.plist"))
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "7", "-subj",
                        "/CN=Swiftgram compile stand-in", "-keyout", key, "-out", cert], check=True, capture_output=True)
        for suffix, name in BUNDLES.items():
            Path(body).write_bytes(plistlib.dumps({
                "AppIDName": name, "ApplicationIdentifierPrefix": [TEAM], "CreationDate": now, "Platform": ["iOS"],
                "Entitlements": profile_entitlements(suffix), "ExpirationDate": now + dt.timedelta(days=7),
                "Name": f"Compile stand-in {APP_ID}{suffix}", "TeamIdentifier": [TEAM], "TeamName": "Compile stand-in",
                "TimeToLive": 7, "UUID": str(uuid.uuid4()), "Version": 1, "ProvisionedDevices": [],
                "DeveloperCertificates": [],
            }))
            subprocess.run(["openssl", "smime", "-sign", "-binary", "-nodetach", "-outform", "der", "-signer", cert,
                            "-inkey", key, "-in", body, "-out", str(out / f"{name}.mobileprovision")],
                           check=True, capture_output=True)
    print(f"Wrote {len(BUNDLES)} stand-in profiles.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
