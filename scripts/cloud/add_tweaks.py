#!/usr/bin/env python3
"""Build and inject the tweaks an IPA gets before Sign IPA signs it.

    python3 scripts/cloud/add_tweaks.py --ipa unsigned.ipa [--tweaks a,b] [--list-file out.txt]

Tweaks are folders under cloud/tweaks/ with a tweak.json (dylib name, sources,
frameworks, min_ios). cloud/tweaks/auto.json lists the tweaks every IPA with a
given bundle ID always gets, so a new build of that app can't lose them;
--tweaks adds more for one run. Each tweak is compiled with Xcode's clang for
arm64 iOS, copied into Payload/<app>/Frameworks and loaded from the app's main
executable with an @rpath LC_LOAD_DYLIB (scripts/macho_add_load_dylib.py).
The IPA is rewritten in place. Needs macOS (xcrun); --plan-only works anywhere.
"""
from __future__ import annotations

import argparse
import json
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
TWEAKS = ROOT / "cloud/tweaks"
NAME = re.compile(r"^[a-z0-9][a-z0-9-]{0,40}$")


class TweakError(Exception):
    pass


def app_info(ipa: Path) -> dict:
    with zipfile.ZipFile(ipa) as archive:
        names = [n for n in archive.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n)]
        if len(names) != 1:
            raise TweakError("Expected one Payload/*.app in the IPA.")
        info = plistlib.loads(archive.read(names[0]))
    return {"app": names[0].split("/")[1], "bundle_id": info.get("CFBundleIdentifier", ""),
            "executable": info.get("CFBundleExecutable", "")}


def plan(bundle_id: str, requested: list[str], tweaks_dir: Path = TWEAKS, auto_tweaks: bool = True) -> list[str]:
    auto = json.loads((tweaks_dir / "auto.json").read_text()) if auto_tweaks else {}
    names = list(dict.fromkeys([*auto.get(bundle_id, []), *requested]))
    for name in names:
        if not NAME.match(name) or not (tweaks_dir / name / "tweak.json").is_file():
            raise TweakError(f"Unknown tweak '{name}' (no cloud/tweaks/{name}/tweak.json).")
    return names


def build(name: str, out_dir: Path, tweaks_dir: Path = TWEAKS) -> Path:
    spec = json.loads((tweaks_dir / name / "tweak.json").read_text())
    dylib = out_dir / spec["dylib"]
    cmd = ["xcrun", "-sdk", "iphoneos", "clang", "-arch", "arm64", f"-miphoneos-version-min={spec['min_ios']}",
           "-dynamiclib", "-fobjc-arc", "-O2", "-Wall", "-install_name", f"@rpath/{spec['dylib']}", "-o", str(dylib)]
    for framework in spec.get("frameworks", []):
        cmd += ["-framework", framework]
    cmd += [str(tweaks_dir / name / src) for src in spec["sources"]]
    print(f"Building {name} -> {spec['dylib']}", flush=True)
    subprocess.run(cmd, check=True)
    return dylib


def inject(ipa: Path, dylibs: list[Path], info: dict) -> None:
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        subprocess.run(["unzip", "-q", str(ipa), "-d", str(work)], check=True)
        app = work / "Payload" / info["app"]
        frameworks = app / "Frameworks"
        frameworks.mkdir(exist_ok=True)
        for dylib in dylibs:
            shutil.copy2(dylib, frameworks / dylib.name)
            subprocess.run([sys.executable, str(ROOT / "scripts/macho_add_load_dylib.py"),
                            str(app / info["executable"]), f"@rpath/{dylib.name}"], check=True)
        out = work / "out.ipa"
        subprocess.run(["zip", "-qry", "-y", str(out), "Payload"], cwd=work, check=True)
        shutil.move(str(out), str(ipa))


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--ipa", required=True)
    parser.add_argument("--tweaks", default="", help="comma-separated extra tweaks for this run")
    parser.add_argument("--list-file", help="write the injected tweak names here, one per line")
    parser.add_argument("--plan-only", action="store_true", help="print the tweaks without building")
    parser.add_argument("--no-auto", action="store_true",
                        help="skip the tweaks auto.json lists for this app (to test the app without them)")
    args = parser.parse_args(argv)
    try:
        ipa = Path(args.ipa)
        info = app_info(ipa)
        names = plan(info["bundle_id"], [t.strip() for t in args.tweaks.split(",") if t.strip()],
                     auto_tweaks=not args.no_auto)
        print(f"{info['bundle_id']}: tweaks {', '.join(names) or 'none'}", flush=True)
        if args.list_file:
            Path(args.list_file).write_text("".join(f"{n}\n" for n in names))
        if args.plan_only or not names:
            return 0
        with tempfile.TemporaryDirectory() as built:
            dylibs = [build(name, Path(built)) for name in names]
            inject(ipa, dylibs, info)
        print(f"Injected {len(dylibs)} tweak(s) into {info['app']}.", flush=True)
    except (TweakError, subprocess.CalledProcessError) as error:
        print(f"::error title=Tweaks::{error}", flush=True)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main())
