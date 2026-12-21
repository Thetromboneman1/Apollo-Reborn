#!/usr/bin/env python3
"""Offline test for scripts/cloud/apollo_ota.py: fake Cloudflare API and worker."""
from __future__ import annotations

import hashlib
import io
import json
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts/cloud"))
sys.path.insert(0, str(ROOT / "tests"))

try:
    import cryptography  # noqa: F401
except ImportError:
    print("SKIP apollo_ota_publish_test: python cryptography not installed")
    sys.exit(0)

import apollo_ota as ota  # noqa: E402
from cloud_signing_test import FakeOp, FakeResponse, make_ipa  # noqa: E402

ACCOUNT = "acc1"


class FakeCloudflare:
    def __init__(self, with_template=True, reusable=False, existing_bypass_app=False):
        self.calls: list[tuple[str, str, bytes | None]] = []
        self.existing_bypass_app = existing_bypass_app
        self.access_updated: dict | None = None
        self.uploads: dict[str, bytes] = {}
        self.with_template = with_template
        self.reusable = reusable
        self.access_created: dict | None = None

    def ok(self, result):
        return FakeResponse(json.dumps({"success": True, "result": result}).encode())

    def __call__(self, req, timeout=0):
        method, url = req.get_method(), req.full_url
        if "/u/" in url:
            assert req.headers["X-upload-token"]
            slot, rest = url.split("/u/", 1)[1].split("/", 1)
            self.uploads[rest if slot == "apollo" else f"{slot}:{rest}"] = req.data
            return FakeResponse(b"ok")
        path = url.replace(ota.CF_API, "")
        self.calls.append((method, path, req.data))
        if path.startswith("/accounts?"):
            return self.ok([{"id": ACCOUNT}])
        if path.startswith(f"/accounts/{ACCOUNT}/storage/kv/namespaces?"):
            return self.ok([])
        if path == f"/accounts/{ACCOUNT}/storage/kv/namespaces" and method == "POST":
            return self.ok({"id": "kv1", "title": "apollo-ota"})
        if path == f"/accounts/{ACCOUNT}/workers/subdomain":
            return self.ok({"subdomain": "corn"})
        if path == f"/accounts/{ACCOUNT}/access/organizations":
            return self.ok({"auth_domain": "corn.cloudflareaccess.com"})
        if path.startswith(f"/accounts/{ACCOUNT}/access/apps?"):
            # The download app is listed first, as on the real account.
            apps = [{"id": "fbdl", "domain": "facebook-ota.corn.workers.dev/abc/dl", "aud": "fbdlaud"},
                    {"id": "fb", "domain": "facebook-ota.corn.workers.dev/abc", "aud": "fbaud"}] if self.with_template else []
            if self.existing_bypass_app:
                apps.append({"id": "mine", "domain": "apollo-ota.corn.workers.dev/install", "aud": "apolloaud"})
            return self.ok(apps)
        if path in (f"/accounts/{ACCOUNT}/access/apps/fbdl/policies", f"/accounts/{ACCOUNT}/access/apps/mine/policies"):
            return self.ok([{"id": "byp", "name": "Downloads", "decision": "bypass", "precedence": 1,
                             "include": [{"everyone": {}}], "exclude": [], "require": []}])
        if path == f"/accounts/{ACCOUNT}/access/apps/mine" and method == "PUT":
            self.access_updated = json.loads(req.data)
            return self.ok({"id": "mine", "aud": "apolloaud"})
        if path == f"/accounts/{ACCOUNT}/access/apps/fb/policies":
            policy = {"id": "pol1", "uid": "u", "name": "Me", "decision": "allow", "precedence": 1,
                      "include": [{"email": {"email": "me@example.com"}}], "exclude": [], "require": [],
                      "created_at": "x"}
            if self.reusable:
                policy["reusable"] = True
            return self.ok([policy])
        if path == f"/accounts/{ACCOUNT}/access/apps" and method == "POST":
            self.access_created = json.loads(req.data)
            return self.ok({"id": "new", "aud": "apolloaud"})
        if path == f"/accounts/{ACCOUNT}/workers/scripts/apollo-ota" and method == "PUT":
            return self.ok({"id": "apollo-ota"})
        if path == f"/accounts/{ACCOUNT}/workers/scripts/apollo-ota/subdomain":
            return self.ok({"enabled": True})
        raise AssertionError(f"unexpected {method} {path}")


class PublishTests(unittest.TestCase):
    def run_publish(self, cf: FakeCloudflare, op: FakeOp, size=45 * 1024 * 1024, extra=()):
        original_cf = ota.Cloudflare.__init__
        original_vault = ota.Vault.__init__
        original_put = ota.put
        ota.Cloudflare.__init__ = lambda self, token, opener=cf: original_cf(self, token, opener)
        ota.Vault.__init__ = lambda self, name, runner=op: original_vault(self, name, runner)
        ota.put = lambda url, token, data, opener=cf: original_put(url, token, data, opener)
        try:
            with tempfile.TemporaryDirectory() as tmp:
                ipa = make_ipa(Path(tmp))
                with zipfile.ZipFile(ipa, "a", compression=zipfile.ZIP_STORED) as archive:
                    archive.writestr("Payload/Apollo.app/padding", b"\0" * max(0, size - ipa.stat().st_size - 200))
                size = ipa.stat().st_size
                url_file = Path(tmp) / "url.txt"
                code = ota.main(["publish", "--ipa", str(ipa), "--build-id", "42-abc1234", "--note", "n",
                                 "--url-file", str(url_file), *extra])
                return code, (url_file.read_text().strip() if url_file.exists() else "")
        finally:
            ota.Cloudflare.__init__ = original_cf
            ota.Vault.__init__ = original_vault
            ota.put = original_put

    def token_op(self):
        return FakeOp({"Cloudflare API Token": {"id": "t", "vault": {"id": "v1"}, "fields": [
            {"id": "credential", "label": "credential", "value": "cf-token"}]}})

    def test_first_publish_sets_everything_up_and_uploads_in_chunks(self):
        cf, op = FakeCloudflare(), self.token_op()
        code, url = self.run_publish(cf, op)
        self.assertEqual(code, 0)
        self.assertEqual(url, "https://apollo-ota.corn.workers.dev/install")
        state = {f["label"]: f["value"] for f in op.items["Apollo OTA"]["fields"]}
        self.assertEqual(state["kv_namespace_id"], "kv1")
        self.assertEqual(len(state["upload_token"]), 64)
        created = cf.access_created
        self.assertEqual(created["domain"], "apollo-ota.corn.workers.dev/install")
        self.assertEqual(created["policies"], [{"name": "Me", "decision": "allow", "precedence": 1,
                                                "include": [{"email": {"email": "me@example.com"}}],
                                                "exclude": [], "require": []}])
        deploy = next(d for m, p, d in cf.calls if m == "PUT")
        self.assertIn(b"export default", deploy)
        metadata = json.loads(deploy.split(b"\r\n\r\n", 1)[1].split(b"\r\n", 1)[0])
        bindings = {b["name"]: b for b in metadata["bindings"]}
        self.assertEqual(bindings["TOKEN_SHA"]["text"], hashlib.sha256(state["upload_token"].encode()).hexdigest())
        self.assertEqual(bindings["TOKEN_SHA"]["type"], "secret_text")
        self.assertEqual(bindings["APPS"]["text"], "apollo,x")
        self.assertEqual((bindings["AUD"]["text"], bindings["TEAM"]["text"], bindings["KV"]["namespace_id"]),
                         ("apolloaud", "https://corn.cloudflareaccess.com", "kv1"))
        self.assertEqual(sorted(cf.uploads), ["chunk/42-abc1234/0", "chunk/42-abc1234/1", "chunk/42-abc1234/2", "meta"])
        meta = json.loads(cf.uploads["meta"])
        self.assertEqual((meta["chunks"], meta["bundleId"], meta["title"]), (3, "com.christianselig.Apollo", "Apollo"))
        self.assertEqual(sum(len(cf.uploads[f"chunk/42-abc1234/{i}"]) for i in range(3)), meta["size"])

    def test_another_slot_publishes_beside_apollo_under_its_own_title(self):
        cf = FakeCloudflare()
        code, _ = self.run_publish(cf, self.token_op(), size=1024, extra=["--slug", "x", "--title", "X"])
        self.assertEqual(code, 0)
        self.assertEqual(sorted(cf.uploads), ["x:chunk/42-abc1234/0", "x:meta"])
        self.assertEqual(json.loads(cf.uploads["x:meta"])["title"], "X")
        deploy = next(d for m, p, d in cf.calls if m == "PUT")
        metadata = json.loads(deploy.split(b"\r\n\r\n", 1)[1].split(b"\r\n", 1)[0])
        self.assertEqual({b["name"]: b for b in metadata["bindings"]}["APPS"]["text"], "apollo,x")
        self.assertEqual(ota.app_slots("tv"), "apollo,x,tv")
        with self.assertRaises(SystemExit):
            ota.main(["publish", "--ipa", "a.ipa", "--build-id", "1", "--slug", "../apollo"])

    def test_token_item_with_another_cloudflare_title_is_used(self):
        op = FakeOp({"MCP Cloudflare": {"id": "t", "title": "MCP Cloudflare", "vault": {"id": "v1"}, "fields": [
            {"id": "notes", "label": "notesPlain", "value": ""},
            {"id": "pw", "label": "api key", "type": "CONCEALED", "value": "cf-token"}]}})
        self.assertEqual(ota.load_token(ota.Vault("Apollo Cloud", op)), "cf-token")
        op.items["Cloudflare old"] = {"id": "o", "vault": {"id": "v1"}, "fields": []}
        with self.assertRaisesRegex(ota.SetupError, "Several items"):
            ota.load_token(ota.Vault("Apollo Cloud", op))

    def test_setup_check_proves_vault_write_access_and_cleans_up(self):
        import check_setup
        op = FakeOp({"x": {"id": "x", "vault": {"id": "v1"}, "fields": []}})
        check_setup.check_vault(ota.Vault("Apollo Cloud", op))
        self.assertNotIn("Apollo Cloud write check", op.items)
        self.assertEqual([c[1:3] for c in op.calls], [["item", "list"], ["item", "create"], ["item", "delete"]])

    def test_reusable_policies_are_referenced_not_copied(self):
        cf = FakeCloudflare(reusable=True)
        self.assertEqual(self.run_publish(cf, self.token_op(), size=1024)[0], 0)
        self.assertEqual(cf.access_created["policies"], [{"id": "pol1", "precedence": 1}])

    def test_a_bypass_rule_is_never_copied_and_an_open_install_page_is_repaired(self):
        cf = FakeCloudflare(existing_bypass_app=True)
        self.assertEqual(self.run_publish(cf, self.token_op(), size=1024)[0], 0)
        self.assertIsNone(cf.access_created)
        self.assertEqual([p["decision"] for p in cf.access_updated["policies"]], ["allow"])
        self.assertEqual(cf.access_updated["domain"], "apollo-ota.corn.workers.dev/install")

    def test_without_an_existing_ota_access_app_it_stops_instead_of_guessing(self):
        cf = FakeCloudflare(with_template=False)
        code, _ = self.run_publish(cf, self.token_op(), size=1024)
        self.assertEqual(code, 2)
        self.assertFalse(any(m == "PUT" for m, _, _ in cf.calls))
        self.assertEqual(cf.uploads, {})


if __name__ == "__main__":
    unittest.main(verbosity=1)
