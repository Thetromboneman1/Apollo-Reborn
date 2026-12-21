#!/usr/bin/env python3
"""Offline test for scripts/cloud/fetch_ipa.py."""
from __future__ import annotations

import io
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts/cloud"))

import fetch_ipa  # noqa: E402


def ipa_bytes(apps=("X.app",)) -> bytes:
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w") as archive:
        for app in apps:
            archive.writestr(f"Payload/{app}/Info.plist", b"<plist/>")
            archive.writestr(f"Payload/{app}/PlugIns/Share.appex/Info.plist", b"<plist/>")
    return buf.getvalue()


class FakeResponse(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


class FetchTests(unittest.TestCase):
    def test_drive_share_links_become_direct_downloads(self):
        direct = "https://drive.usercontent.google.com/download?id=1AbCdEfGhIjK_-z&export=download&confirm=t"
        for link in ("https://drive.google.com/file/d/1AbCdEfGhIjK_-z/view?usp=drivesdk",
                     "https://drive.google.com/open?id=1AbCdEfGhIjK_-z",
                     "https://drive.google.com/uc?export=download&id=1AbCdEfGhIjK_-z"):
            self.assertEqual(fetch_ipa.download_url(link), direct)
        self.assertEqual(fetch_ipa.download_url(" https://example.com/a.ipa "), "https://example.com/a.ipa")
        with self.assertRaises(fetch_ipa.FetchError):
            fetch_ipa.download_url("http://example.com/a.ipa")

    def run_fetch(self, body: bytes):
        seen = []

        def opener(req, timeout=0):
            seen.append(req.full_url)
            return FakeResponse(body)

        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "in" / "unsigned.ipa"
            return fetch_ipa.fetch("https://drive.google.com/file/d/1AbCdEfGhIjK/view", out, opener), seen

    def test_downloads_and_names_the_app(self):
        app, seen = self.run_fetch(ipa_bytes())
        self.assertEqual(app, "X.app")
        self.assertIn("drive.usercontent.google.com", seen[0])

    def test_a_web_page_or_odd_zip_is_refused_with_a_reason(self):
        with self.assertRaisesRegex(fetch_ipa.FetchError, "Anyone with the link"):
            self.run_fetch(b"<!DOCTYPE html><html>Sign in</html>")
        with self.assertRaisesRegex(fetch_ipa.FetchError, "found 2"):
            self.run_fetch(ipa_bytes(("A.app", "B.app")))


if __name__ == "__main__":
    unittest.main()
