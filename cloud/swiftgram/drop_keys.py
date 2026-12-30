#!/usr/bin/env python3
"""Deletes every saved build file that could hold the Telegram API keys, before a public save.

    python3 cloud/swiftgram/drop_keys.py CONFIG_JSON CACHE_DIR
"""
from __future__ import annotations

import json
import os
import sys


def main() -> int:
    with open(sys.argv[1], encoding="utf-8") as f:
        config = json.load(f)
    keys = [str(config[name]).encode() for name in ("api_hash", "api_id")]
    if not all(keys):
        raise SystemExit("::error::The build configuration has an empty Telegram key.")
    if set(config["api_hash"]) == {"0"}:
        print("Placeholder keys: nothing to drop.")
        return 0
    dropped = 0
    for folder, _, names in os.walk(sys.argv[2]):
        for name in names:
            path = os.path.join(folder, name)
            try:
                with open(path, "rb") as f:
                    data = f.read()
            except FileNotFoundError:
                continue
            # An archive could hide the keys behind compression, so archives go too.
            if data[:2] in (b"PK", b"\x1f\x8b") or any(key in data for key in keys):
                os.remove(path)
                dropped += 1
    print(f"Dropped {dropped} files.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
