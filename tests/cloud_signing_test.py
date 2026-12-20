#!/usr/bin/env python3
"""Offline tests for scripts/cloud: fake 1Password, fake App Store Connect."""
from __future__ import annotations

import base64
import datetime as dt
import io
import json
import plistlib
import subprocess
import sys
import tempfile
import unittest
import urllib.error
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts/cloud"))

try:
    import cryptography  # noqa: F401
except ImportError:  # the macOS validation runner may not have it
    print("SKIP cloud_signing_test: python cryptography not installed")
    sys.exit(0)

from cryptography import x509  # noqa: E402
from cryptography.hazmat.primitives import hashes, serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric import ec, rsa  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature  # noqa: E402
from cryptography.hazmat.primitives.serialization import pkcs12  # noqa: E402
from cryptography.x509.oid import NameOID  # noqa: E402

import asc_signing as asc  # noqa: E402

EC_KEY = ec.generate_private_key(ec.SECP256R1())
EC_PEM = EC_KEY.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                              serialization.NoEncryption()).decode()
ISSUER = "69a6de70-1111-47e3-e053-5b8c7c11a4d1"
FUTURE = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=300)).strftime("%Y-%m-%dT%H:%M:%S.000+00:00")
SOON = (dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=5)).strftime("%Y-%m-%dT%H:%M:%S.000+00:00")


class FakeOp:
    """Records `op` calls; items live in a dict keyed by title."""

    def __init__(self, items: dict[str, dict] | None = None, files: dict[str, str] | None = None):
        self.items = items or {}
        self.files = files or {}
        self.calls: list[list[str]] = []
        self.inputs: list[str | None] = []
        self.counter = 0

    def __call__(self, argv, capture_output=True, text=True, stdin=None, input=None):
        assert (stdin is None) != (input is None), "every op call needs an explicit stdin"
        self.calls.append(argv)
        self.inputs.append(input)
        args = argv[1:]
        ok = lambda out="": subprocess.CompletedProcess(argv, 0, out, "")  # noqa: E731
        if args[:2] == ["item", "get"]:
            item = self.items.get(args[2])
            if not item:
                return subprocess.CompletedProcess(argv, 1, "", f'[ERROR] "{args[2]}" isn\'t an item in the vault')
            return ok(json.dumps(item))
        if args[:2] == ["item", "list"]:
            return ok(json.dumps([{"title": i.get("title", t), "id": i["id"]} for t, i in self.items.items()]))
        if args[:2] == ["item", "delete"]:
            key = next((t for t, i in self.items.items() if i["id"] == args[2] or t == args[2]), None)
            if key is None:
                return subprocess.CompletedProcess(argv, 1, "", "[ERROR] isn't an item")
            self.items.pop(key)
            return ok("")
        if args[:2] == ["item", "create"]:
            template = json.loads(input)
            self.counter += 1
            item = {"id": f"new{self.counter}", "title": template["title"], "vault": {"id": "v1"},
                    "fields": [{"id": f["id"], "label": f["label"], "value": f["value"], "type": f["type"]}
                               for f in template["fields"]]}
            # Same title: the dict keeps the newest under the title, the old one
            # under its id until it is deleted.
            if template["title"] in self.items:
                old = self.items.pop(template["title"])
                self.items[old["id"]] = old
            self.items[template["title"]] = item
            return ok(json.dumps(item))
        if args[0] == "read":
            return ok(self.files[args[1].rsplit("/", 1)[1]])
        raise AssertionError(f"unexpected op call {argv}")


def key_item(with_file=True):
    item = {"id": "k1", "vault": {"id": "v1"}, "fields": [
        {"id": "username", "label": "username", "value": "ABCDE12345"},
        {"id": "x", "label": "Issuer ID", "value": ISSUER}]}
    if with_file:
        item["files"] = [{"id": "f1", "name": "AuthKey_ABCDE12345.p8"}]
    return item


class FakeResponse(io.BytesIO):
    status = 200

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


def self_signed_der(key) -> bytes:
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Apple Development: Test"),
                      x509.NameAttribute(NameOID.ORGANIZATIONAL_UNIT_NAME, "TEAM123456")])
    now = dt.datetime.now(dt.timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key())
            .serial_number(1).not_valid_before(now).not_valid_after(now + dt.timedelta(days=365))
            .sign(key, hashes.SHA256()))
    return cert.public_bytes(serialization.Encoding.DER)


class FakeApple:
    """Just enough of the App Store Connect API."""

    def __init__(self, profiles=None, cert_expiry=FUTURE):
        self.requests: list[tuple[str, str, dict | None]] = []
        self.profiles = profiles if profiles is not None else []
        self.cert_expiry = cert_expiry
        self.known_certs = {"C-old"}

    def __call__(self, req, timeout=0):
        body = json.loads(req.data) if req.data else None
        path = req.full_url.replace(asc.ASC_BASE, "")
        self.requests.append((req.get_method(), path, body))
        assert req.headers["Authorization"].startswith("Bearer ")
        if req.get_method() == "POST" and path == "/v1/certificates":
            csr = x509.load_pem_x509_csr(body["data"]["attributes"]["csrContent"].encode())
            assert csr.is_signature_valid
            signer = rsa.generate_private_key(public_exponent=65537, key_size=2048)
            name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "Apple Development: Cloud"),
                              x509.NameAttribute(NameOID.ORGANIZATIONAL_UNIT_NAME, "TEAM123456")])
            now = dt.datetime.now(dt.timezone.utc)
            cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name)
                    .public_key(csr.public_key()).serial_number(2).not_valid_before(now)
                    .not_valid_after(now + dt.timedelta(days=365)).sign(signer, hashes.SHA256()))
            self.known_certs.add("C-new")
            return FakeResponse(json.dumps({"data": {"id": "C-new", "attributes": {
                "certificateContent": base64.b64encode(cert.public_bytes(serialization.Encoding.DER)).decode(),
                "expirationDate": FUTURE}}}).encode())
        if req.get_method() == "GET" and path.startswith("/v1/certificates/"):
            cid = path.rsplit("/", 1)[1]
            if cid not in self.known_certs:
                raise urllib.error.HTTPError(req.full_url, 404, "nf", {}, io.BytesIO(b"{}"))
            return FakeResponse(json.dumps({"data": {"id": cid, "attributes": {"expirationDate": self.cert_expiry}}}).encode())
        if req.get_method() == "GET" and path.startswith("/v1/profiles"):
            data, included = [], []
            for p in self.profiles:
                data.append({"id": p["id"], "attributes": {
                    "name": p["name"], "uuid": p["uuid"], "profileState": p.get("state", "ACTIVE"),
                    "expirationDate": p.get("expires", FUTURE), "profileContent": base64.b64encode(b"old").decode()},
                    "relationships": {"bundleId": {"data": {"id": p["bundle"]}},
                                      "devices": {"data": [{"id": d} for d in p["devices"]]},
                                      "certificates": {"data": [{"id": c} for c in p.get("certs", ["C-mac"])]}}})
                included.append({"type": "bundleIds", "id": p["bundle"], "attributes": {"identifier": p["identifier"]}})
            return FakeResponse(json.dumps({"data": data, "included": included, "links": {}}).encode())
        if req.get_method() == "POST" and path == "/v1/profiles":
            return FakeResponse(json.dumps({"data": {"id": "P-new", "attributes": {
                "name": "Apollo Cloud", "uuid": "aaaa-new", "profileState": "ACTIVE", "expirationDate": FUTURE,
                "profileContent": base64.b64encode(b"new-profile").decode()}}}).encode())
        if req.get_method() == "DELETE":
            return FakeResponse(b"")
        raise AssertionError(f"unexpected {req.get_method()} {path}")


def make_ipa(directory: Path, bundle="com.christianselig.Apollo") -> Path:
    ipa = directory / "in.ipa"
    with zipfile.ZipFile(ipa, "w") as archive:
        archive.writestr("Payload/Apollo.app/Info.plist", plistlib.dumps({
            "CFBundleIdentifier": bundle, "CFBundleShortVersionString": "1.15.11", "CFBundleVersion": "100",
            "CFBundleDisplayName": "Apollo"}))
        archive.writestr("Payload/Apollo.app/PlugIns/Share.appex/Info.plist", plistlib.dumps({
            "CFBundleIdentifier": bundle + ".Share"}))
    return ipa


MAC_PROFILE = {"id": "P-mac", "name": "Mac wildcard", "uuid": "952abaf9-0000", "bundle": "B-star",
               "identifier": "*", "devices": ["D-phone", "D-ipad"]}


class JwtTests(unittest.TestCase):
    def test_jwt_is_a_valid_es256_token_for_app_store_connect(self):
        token = asc.make_jwt(asc.AscKey("ABCDE12345", ISSUER, EC_PEM), issued_at=1_000_000)
        header, payload, signature = token.split(".")
        pad = lambda s: s + "=" * (-len(s) % 4)  # noqa: E731
        self.assertEqual(json.loads(base64.urlsafe_b64decode(pad(header))),
                         {"alg": "ES256", "kid": "ABCDE12345", "typ": "JWT"})
        claims = json.loads(base64.urlsafe_b64decode(pad(payload)))
        self.assertEqual((claims["iss"], claims["aud"], claims["exp"] - claims["iat"]),
                         (ISSUER, "appstoreconnect-v1", 900))
        raw = base64.urlsafe_b64decode(pad(signature))
        self.assertEqual(len(raw), 64)
        der = encode_dss_signature(int.from_bytes(raw[:32], "big"), int.from_bytes(raw[32:], "big"))
        EC_KEY.public_key().verify(der, f"{header}.{payload}".encode(), ec.ECDSA(hashes.SHA256()))


class KeyItemTests(unittest.TestCase):
    def test_reads_key_id_issuer_and_attached_p8(self):
        op = FakeOp({"ASC API Key": key_item()}, {"f1": EC_PEM})
        key = asc.load_asc_key(asc.Vault("Apollo Cloud", op))
        self.assertEqual((key.key_id, key.issuer_id), ("ABCDE12345", ISSUER))
        self.assertIn("BEGIN PRIVATE KEY", key.private_key_pem)
        self.assertIn(["op", "read", "op://v1/k1/f1"], op.calls)

    def test_issuer_in_notes_and_key_id_from_file_name_are_found(self):
        item = {"id": "k1", "vault": {"id": "v1"}, "files": [{"id": "f1", "name": "AuthKey_ABCDE12345.p8"}],
                "fields": [{"id": "notesPlain", "label": "notesPlain", "value": f"Issuer: {ISSUER}\nfrom App Store Connect"}]}
        key = asc.load_asc_key(asc.Vault("Apollo Cloud", FakeOp({"ASC API Key": item}, {"f1": EC_PEM})))
        self.assertEqual((key.key_id, key.issuer_id), ("ABCDE12345", ISSUER))

    def test_missing_issuer_lists_field_names_not_values(self):
        item = key_item()
        item["fields"] = item["fields"][:1]
        with self.assertRaises(asc.SetupError) as raised:
            asc.load_asc_key(asc.Vault("Apollo Cloud", FakeOp({"ASC API Key": item}, {"f1": EC_PEM})))
        self.assertIn("Issuer ID. Filled-in fields it has: username; attachments: AuthKey_ABCDE12345.p8", str(raised.exception))
        self.assertNotIn("ABCDE12345,", str(raised.exception))

    def test_missing_attachment_is_a_clear_setup_error(self):
        op = FakeOp({"ASC API Key": key_item(with_file=False)})
        with self.assertRaisesRegex(asc.SetupError, "AuthKey .p8"):
            asc.load_asc_key(asc.Vault("Apollo Cloud", op))

    def test_missing_item_points_at_the_setup_step(self):
        with self.assertRaisesRegex(asc.SetupError, "setup step 8"):
            asc.load_asc_key(asc.Vault("Apollo Cloud", FakeOp()))


class PrepareTests(unittest.TestCase):
    def run_prepare(self, apple: FakeApple, op: FakeOp, bundle="com.christianselig.Apollo"):
        original = asc.AscClient.__init__

        def init(self, key, opener=apple):
            original(self, key, opener)

        asc.AscClient.__init__ = init
        asc_vault = asc.Vault.__init__
        asc.Vault.__init__ = lambda self, name, runner=op: asc_vault(self, name, runner)
        try:
            with tempfile.TemporaryDirectory() as tmp:
                tmp_path = Path(tmp)
                code = asc.main(["prepare", "--ipa", str(make_ipa(tmp_path, bundle)), "--out-dir", str(tmp_path / "o")])
                out = tmp_path / "o"
                files = {p.name: p.read_bytes() for p in out.iterdir()} if out.exists() else {}
            return code, files
        finally:
            asc.AscClient.__init__ = original
            asc.Vault.__init__ = asc_vault

    def test_first_run_creates_certificate_saves_it_then_profile_copying_mac_profile(self):
        apple = FakeApple(profiles=[MAC_PROFILE])
        op = FakeOp({"ASC API Key": key_item()}, {"f1": EC_PEM})
        code, files = self.run_prepare(apple, op)
        self.assertEqual(code, 0)
        saved = {f["label"]: f["value"] for f in op.items["Signing Certificate"]["fields"]}
        self.assertEqual(saved["certificate_id"], "C-new")
        self.assertTrue(base64.b64decode(saved["private_key_b64"]).startswith(b"-----BEGIN PRIVATE KEY"))
        profile_post = next(b for m, p, b in apple.requests if m == "POST" and p == "/v1/profiles")
        rel = profile_post["data"]["relationships"]
        self.assertEqual(rel["bundleId"]["data"]["id"], "B-star")
        self.assertEqual([d["id"] for d in rel["devices"]["data"]], ["D-phone", "D-ipad"])
        self.assertEqual(rel["certificates"]["data"], [{"type": "certificates", "id": "C-new"}])
        self.assertEqual(files["profile.mobileprovision"], b"new-profile")
        password = files["signing.p12.password"].decode()
        key, cert, _ = pkcs12.load_key_and_certificates(files["signing.p12"], password.encode())
        self.assertEqual(cert.fingerprint(hashes.SHA1()).hex().upper(), files["identity.txt"].decode().strip())
        summary = json.loads(files["signing.json"])
        self.assertEqual((summary["team_id"], summary["profile_devices"]), ("TEAM123456", 2))
        self.assertNotIn(password, json.dumps(summary))
        # Certificate saved to 1Password before the profile was requested.
        save_index = next(i for i, c in enumerate(op.calls) if c[1:3] == ["item", "create"])
        self.assertGreater(save_index, 0)

    def test_second_run_reuses_certificate_and_fresh_profile(self):
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                serialization.NoEncryption())
        op = FakeOp({"ASC API Key": key_item(), "Signing Certificate": {"id": "s1", "vault": {"id": "v1"}, "fields": [
            {"label": "certificate_id", "value": "C-old"},
            {"label": "certificate_b64", "value": base64.b64encode(self_signed_der(key)).decode()},
            {"label": "private_key_b64", "value": base64.b64encode(pem).decode()}]}}, {"f1": EC_PEM})
        cloud = {"id": "P-cloud", "name": "Apollo Cloud", "uuid": "cccc", "bundle": "B-star", "identifier": "*",
                 "devices": ["D-phone", "D-ipad"], "certs": ["C-old"]}
        apple = FakeApple(profiles=[MAC_PROFILE, cloud])
        code, files = self.run_prepare(apple, op)
        self.assertEqual(code, 0)
        posts = [p for m, p, _ in apple.requests if m in ("POST", "DELETE")]
        self.assertEqual(posts, [])
        self.assertEqual(files["profile.mobileprovision"], b"old")

    def test_expiring_certificate_is_renewed_and_stale_profile_replaced(self):
        key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
        pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                serialization.NoEncryption())
        op = FakeOp({"ASC API Key": key_item(), "Signing Certificate": {"id": "s1", "vault": {"id": "v1"}, "fields": [
            {"label": "certificate_id", "value": "C-old"},
            {"label": "certificate_b64", "value": base64.b64encode(self_signed_der(key)).decode()},
            {"label": "private_key_b64", "value": base64.b64encode(pem).decode()}]}}, {"f1": EC_PEM})
        cloud = {"id": "P-cloud", "name": "Apollo Cloud", "uuid": "cccc", "bundle": "B-star", "identifier": "*",
                 "devices": ["D-phone", "D-ipad"], "certs": ["C-old"]}
        apple = FakeApple(profiles=[MAC_PROFILE, cloud], cert_expiry=SOON)
        code, _ = self.run_prepare(apple, op)
        self.assertEqual(code, 0)
        writes = [(m, p) for m, p, _ in apple.requests if m in ("POST", "DELETE")]
        self.assertEqual(writes, [("POST", "/v1/certificates"), ("DELETE", "/v1/profiles/P-cloud"),
                                  ("POST", "/v1/profiles")])
        # Renewal replaces the vault item: new copy first, then the old one goes.
        ops = [c[1:3] for c in op.calls if c[1:3] in (["item", "create"], ["item", "delete"])]
        self.assertEqual(ops, [["item", "create"], ["item", "delete"]])
        self.assertEqual(op.calls[[c[1:3] for c in op.calls].index(["item", "delete"])][3], "s1")
        saved = {f["label"]: f["value"] for f in op.items["Signing Certificate"]["fields"]}
        self.assertEqual(saved["certificate_id"], "C-new")
        self.assertNotIn("s1", op.items)
        created = json.loads(next(i for i in op.inputs if i))
        self.assertEqual({f["type"] for f in created["fields"]}, {"CONCEALED"})

    def test_explicit_app_id_profile_stops_with_explanation(self):
        explicit = dict(MAC_PROFILE, identifier="com.christianselig.Apollo")
        apple = FakeApple(profiles=[explicit])
        op = FakeOp({"ASC API Key": key_item()}, {"f1": EC_PEM})
        code, _ = self.run_prepare(apple, op)
        self.assertEqual(code, 2)
        self.assertFalse(any(m == "POST" for m, p, _ in apple.requests))  # no certificate wasted either


class SelectionTests(unittest.TestCase):
    def test_bundle_patterns(self):
        self.assertTrue(asc.bundle_covers("*", "com.x.Apollo"))
        self.assertTrue(asc.bundle_covers("com.x.*", "com.x.Apollo"))
        self.assertFalse(asc.bundle_covers("com.y.*", "com.x.Apollo"))
        self.assertTrue(asc.bundle_covers("com.x.Apollo", "com.x.Apollo"))

    def test_mirror_prefers_named_uuid_then_widest_covering_profile(self):
        def info(name, uuid, ident, devices):
            return asc.ProfileInfo(name, name, uuid, "ACTIVE", None, "b", ident, devices)
        small, big, other = info("a", "111", "*", ["1"]), info("b", "222", "*", ["1", "2"]), info("c", "952a", "com.z.*", [])
        self.assertIs(asc.choose_mirror([small, big, other], "com.x.Apollo", "952a"), other)
        self.assertIs(asc.choose_mirror([small, big, other], "com.x.Apollo", "nope"), big)
        self.assertIsNone(asc.choose_mirror([other], "com.x.Apollo", ""))


if __name__ == "__main__":
    unittest.main(verbosity=1)
