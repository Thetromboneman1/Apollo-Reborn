#!/usr/bin/env python3
"""Offline test for scripts/cloud/add_tweaks.py planning, the XShareMedia link pattern and the
X class/selector names XVideoHoldDownload depends on."""
from __future__ import annotations

import io
import json
import plistlib
import re
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts/cloud"))

import add_tweaks  # noqa: E402


def ipa_with(bundle_id: str, tmp: Path) -> Path:
    path = tmp / "a.ipa"
    with zipfile.ZipFile(path, "w") as archive:
        archive.writestr("Payload/Twitter.app/Info.plist",
                         plistlib.dumps({"CFBundleIdentifier": bundle_id, "CFBundleExecutable": "Twitter"}))
    return path


class PlanTests(unittest.TestCase):
    def test_x_always_gets_its_fixes_and_other_apps_get_nothing(self):
        x_fixes = ["x-share-media", "x-video-hold-download"]
        self.assertEqual(add_tweaks.plan("com.atebits.Tweetie2", []), x_fixes)
        self.assertEqual(add_tweaks.plan("com.atebits.Tweetie2", ["x-share-media"]), x_fixes)
        self.assertEqual(add_tweaks.plan("com.example.other", []), [])
        self.assertEqual(add_tweaks.plan("com.atebits.Tweetie2", [], auto_tweaks=False), [])
        with self.assertRaisesRegex(add_tweaks.TweakError, "Unknown tweak"):
            add_tweaks.plan("com.example.other", ["../etc"])

    def test_every_auto_tweak_has_its_sources(self):
        auto = json.loads((ROOT / "cloud/tweaks/auto.json").read_text())
        for bundle, names in auto.items():
            if bundle.startswith("_"):
                continue
            for name in names:
                spec = json.loads((ROOT / "cloud/tweaks" / name / "tweak.json").read_text())
                for src in spec["sources"]:
                    self.assertTrue((ROOT / "cloud/tweaks" / name / src).is_file(), src)

    def test_app_info_and_plan_only(self):
        with tempfile.TemporaryDirectory() as tmp:
            ipa = ipa_with("com.atebits.Tweetie2", Path(tmp))
            self.assertEqual(add_tweaks.app_info(ipa)["executable"], "Twitter")
            out = Path(tmp) / "list.txt"
            self.assertEqual(add_tweaks.main(["--ipa", str(ipa), "--plan-only", "--list-file", str(out)]), 0)
            self.assertEqual(out.read_text(), "x-share-media\nx-video-hold-download\n")


class LinkPatternTests(unittest.TestCase):
    """The regex in XShareMedia.m, run with Python's re (same syntax for this pattern)."""

    def setUp(self):
        source = (ROOT / "cloud/tweaks/x-share-media/XShareMedia.m").read_text()
        raw = re.search(r'regularExpressionWithPattern:@"(.+?)"\n', source).group(1)
        self.pattern = re.compile(raw.replace("\\\\", "\\"), re.I)

    def rewrite(self, text):
        return self.pattern.sub(lambda m: f"https://d.fixupx.com/{m.group(1) or 'i'}/status/{m.group(2)}", text)

    def test_post_links_become_media_links(self):
        cases = {
            "https://x.com/BamaZack18/status/1869999999999999999?s=46&t=abc":
                "https://d.fixupx.com/BamaZack18/status/1869999999999999999",
            "https://twitter.com/jack/status/20": "https://d.fixupx.com/jack/status/20",
            "https://mobile.twitter.com/jack/statuses/20/photo/1": "https://d.fixupx.com/jack/status/20",
            "https://x.com/i/web/status/123": "https://d.fixupx.com/i/status/123",
            "Look https://x.com/a_b/status/5 lol": "Look https://d.fixupx.com/a_b/status/5 lol",
        }
        for text, expected in cases.items():
            self.assertEqual(self.rewrite(text), expected)

    def test_other_links_are_left_alone(self):
        for text in ("https://x.com/jack", "https://x.com/jack/likes", "https://notx.com/jack/status/1",
                     "https://example.com/x.com/jack/status/1"):
            self.assertEqual(self.rewrite(text), text)


class VideoHoldNamesTests(unittest.TestCase):
    """XVideoHoldDownload hooks X and NeoFreeBird by name. These are the names read from X 12.53
    and NeoFreeBird 7.5.0; a typo here would silently leave X's own press-and-hold in place."""

    def test_hooks_and_lookups_use_the_names_read_from_x(self):
        source = (ROOT / "cloud/tweaks/x-video-hold-download/XVideoHoldDownload.m").read_text()
        for name in (
            '"_TtC14T1TwitterSwift39ImmersiveLongPressFastForwardPluginView", @selector(handleLongPress:)',
            '"_TtC14T1TwitterSwift36ImmersiveLongPressSettingsPluginView", @selector(handleLongPress:)',
            '"T1InlineMediaView", NSSelectorFromString(@"_t1_longPressAction")',
            'objc_getClass("_TtC14T1TwitterSwift17ImmersiveCardView")',
            'objc_getClass("DownloadInlineButton")',
            "@selector(presentDownloadOptionsForMediaEntities:)",
        ):
            self.assertIn(name, source)
        # Swift class names carry their own length: _TtC<module len><module><class len><class>.
        for mangled in re.findall(r'"(_TtC[^"]+)"', source):
            rest = mangled[4:]
            for _ in range(2):
                n = re.match(r"\d+", rest).group(0)
                rest = rest[len(n) + int(n):]
            self.assertEqual(rest, "", mangled)


if __name__ == "__main__":
    unittest.main()
