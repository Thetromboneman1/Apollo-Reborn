#!/usr/bin/env python3
"""Offline test for scripts/cloud/sealed_link.py against a fake 1Password."""
from __future__ import annotations

import contextlib
import io
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts/cloud"))
sys.path.insert(0, str(ROOT / "tests"))

try:
    import cryptography  # noqa: F401
except ImportError:
    print("SKIP sealed_link_test: python cryptography not installed")
    sys.exit(0)

import sealed_link as sl  # noqa: E402
from cloud_signing_test import FakeOp  # noqa: E402

LINK = "https://drive.google.com/file/d/1AbCdEfGhIjK/view?usp=drivesdk"


class SealedLinkTests(unittest.TestCase):
    def test_key_is_created_once_and_a_sealed_link_opens_only_with_it(self):
        op = FakeOp()
        vault = sl.Vault("Apollo Cloud", op)
        first = sl.public_of(sl.load_key(vault, create=True))
        self.assertEqual(sl.public_of(sl.load_key(vault, create=True)), first)
        self.assertEqual(len([t for t in op.items if t == sl.KEY_ITEM]), 1)
        sealed = sl.seal(first, LINK)
        self.assertTrue(sealed.startswith("v1."))
        self.assertNotIn("drive", sealed)
        self.assertNotEqual(sl.seal(first, LINK), sealed)  # fresh ephemeral key and nonce each time
        self.assertEqual(sl.open_sealed(sl.load_key(vault, create=False), sealed), LINK)
        other = sl.X25519PrivateKey.generate()
        with self.assertRaisesRegex(sl.SetupError, "doesn't open"):
            sl.open_sealed(other, sealed)
        with self.assertRaisesRegex(sl.SetupError, "v1 format"):
            sl.open_sealed(other, "v0.abc")

    def test_open_without_a_key_says_how_to_make_one(self):
        with self.assertRaisesRegex(sl.SetupError, "without a link first"):
            sl.load_key(sl.Vault("Apollo Cloud", FakeOp()), create=False)

    def test_open_writes_the_link_to_a_private_file_and_masks_it(self):
        op = FakeOp()
        public = sl.public_of(sl.load_key(sl.Vault("Apollo Cloud", op), create=True))
        original = sl.Vault.__init__
        sl.Vault.__init__ = lambda self, name, runner=op: original(self, name, runner)
        try:
            with tempfile.TemporaryDirectory() as tmp, contextlib.redirect_stdout(io.StringIO()) as out:
                path = Path(tmp) / "url"
                self.assertEqual(sl.main(["open", "--sealed", sl.seal(public, LINK), "--out", str(path)]), 0)
                self.assertEqual(path.read_text(), LINK)
                self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertEqual(out.getvalue().strip(), f"::add-mask::{LINK}")
        finally:
            sl.Vault.__init__ = original


if __name__ == "__main__":
    unittest.main()
