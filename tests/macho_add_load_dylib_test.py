#!/usr/bin/env python3
"""Offline test for scripts/macho_add_load_dylib.py on a small synthetic arm64 Mach-O."""
from __future__ import annotations

import struct
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/macho_add_load_dylib.py"
LC_SEGMENT_64, LC_LOAD_DYLIB, LC_CODE_SIGNATURE = 0x19, 0x0C, 0x1D


def dylib_cmd(name: str) -> bytes:
    raw = name.encode() + b"\0"
    size = (24 + len(raw) + 7) & ~7
    return (struct.pack("<IIIIII", LC_LOAD_DYLIB, size, 24, 2, 0x10000, 0x10000) + raw).ljust(size, b"\0")


def macho(with_signature: bool) -> bytes:
    section = b"__text".ljust(16, b"\0") + b"__TEXT".ljust(16, b"\0") + struct.pack("<QQIIIIIIII", 0, 16, 4096, 0, 0, 0, 0, 0, 0, 0)
    segment = struct.pack("<II16sQQQQiiII", LC_SEGMENT_64, 72 + 80, b"__TEXT", 0, 8192, 0, 8192, 5, 5, 1, 0) + section
    cmds = [segment, dylib_cmd("/usr/lib/libSystem.B.dylib")]
    if with_signature:
        cmds.append(struct.pack("<IIII", LC_CODE_SIGNATURE, 16, 8192, 16))
    body = b"".join(cmds)
    header = struct.pack("<IiiIIIII", 0xFEEDFACF, 0x0100000C, 0, 2, len(cmds), len(body), 0, 0)
    data = (header + body).ljust(4096, b"\0") + b"\xAA" * 4096 + b"\xBB" * 16
    return data


def load_commands(data: bytes) -> list[tuple[int, bytes]]:
    ncmds, size = struct.unpack_from("<II", data, 16)
    out, off = [], 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        out.append((cmd, data[off:off + cmdsize]))
        off += cmdsize
    assert off == 32 + size
    return out


class InjectTests(unittest.TestCase):
    def inject(self, data: bytes, *names: str) -> bytes:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "bin"
            path.write_bytes(data)
            for name in names:
                subprocess.run([sys.executable, str(SCRIPT), str(path), name], check=True, capture_output=True)
            return path.read_bytes()

    def test_code_signature_stays_the_last_load_command(self):
        before = macho(with_signature=True)
        after = self.inject(before, "@rpath/A.dylib", "@rpath/B.dylib")
        cmds = load_commands(after)
        self.assertEqual([c for c, _ in cmds], [LC_SEGMENT_64, LC_LOAD_DYLIB, LC_LOAD_DYLIB, LC_LOAD_DYLIB,
                                                LC_CODE_SIGNATURE])
        self.assertEqual(cmds[-1][1], load_commands(before)[-1][1])
        self.assertIn(b"@rpath/A.dylib", cmds[2][1])
        self.assertIn(b"@rpath/B.dylib", cmds[3][1])
        self.assertEqual(len(after), len(before))
        self.assertEqual(after[4096:], before[4096:])

    def test_without_a_signature_it_appends_and_is_idempotent(self):
        once = self.inject(macho(with_signature=False), "@rpath/A.dylib")
        self.assertEqual([c for c, _ in load_commands(once)], [LC_SEGMENT_64, LC_LOAD_DYLIB, LC_LOAD_DYLIB])
        self.assertEqual(self.inject(once, "@rpath/A.dylib"), once)


if __name__ == "__main__":
    unittest.main()
