#!/usr/bin/env python3
"""Lets a Swiftgram checkout build on an Intel Mac with Xcode 26.

    python3 cloud/swiftgram/intel_host.py SWIFTGRAM_DIR

Swiftgram pins the Apple silicon downloads of three build tools. This swaps in the Intel downloads of the same
releases, and drops the link to ScreenCaptureKit, which the iOS 26 SDK doesn't have. The app itself is still arm64.
Xcode 26.6's optimizer crashes on the share sheet (its CopyPropagation pass, in ShareScreen's init), so that one
module is built without optimization.
"""
from __future__ import annotations

import sys
from pathlib import Path

SWAPS = {
    "versions.json": [
        ("9.2.0:dd466352a3e4d3581b8898740ee1ff208866ccbe25f8d367c5dcb950219587e6",
         "9.2.0:14c9bcb01303b38192e0e2895051c1bcf19bf89d7e416f5aeeeb48b6b624cfbf"),
    ],
    "MODULE.bazel": [
        ("wasi-sdk-33.0-arm64-macos.tar.gz", "wasi-sdk-33.0-x86_64-macos.tar.gz"),
        ('"wasi-sdk-33.0-arm64-macos"', '"wasi-sdk-33.0-x86_64-macos"'),
        ("85c997a2665ead91673b5bb88b7d0df3fc8900df3bfa244f720d478187bbdc78",
         "18f3f201ba9734e6a4455b0b6410690395a55e9ffa9f6f5066f66083a94b93b3"),
        ("lean-4.34.1-darwin_aarch64.tar.zst", "lean-4.34.1-darwin.tar.zst"),
        ('"lean-4.34.1-darwin_aarch64"', '"lean-4.34.1-darwin"'),
        ("65f22a4f047738ec742667b3247e836a86ebf06eabc12655c3dee00637e37866",
         "c2fee70250444e46c1106a27bddfef948d1e563eef431eaac05bb946b2f73d3a"),
    ],
    "submodules/TelegramCallsUI/BUILD": [
        ('["-Wl,-weak_framework,ScreenCaptureKit"]', "[]"),
    ],
    "submodules/TelegramUI/Components/ShareScreen/BUILD": [
        ('"-warnings-as-errors",', '"-warnings-as-errors", "-Onone",'),
    ],
}


def main() -> int:
    root = Path(sys.argv[1])
    for name, swaps in SWAPS.items():
        path = root / name
        text = path.read_text(encoding="utf-8")
        for old, new in swaps:
            if text.count(old) != 1:
                raise SystemExit(f"::error::{name} no longer has exactly one {old[:60]}; update intel_host.py")
            text = text.replace(old, new)
        path.write_text(text, encoding="utf-8")
    print("Set up for an Intel Mac.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
