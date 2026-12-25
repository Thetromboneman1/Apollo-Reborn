#!/usr/bin/env python3
"""Guard for the Xcode-compiled files in widget-resources/.

--check fails when what they were compiled from has changed since: the asset
catalog, project.yml, or any App Intent the widgets declare. Rebuild them on a
Mac (copy them out of a Mac-built ApolloRebornWidgets.appex), then run --write.
"""
import hashlib
import re
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent.parent
RECORD = HERE / "widget-resources/INPUTS.sha256"


def app_intents():
    """The source of every AppIntent type, up to the brace that closes it."""
    parts = []
    for path in sorted((ROOT / "widgets/Sources").glob("*.swift")):
        lines = path.read_text().splitlines()
        for i, line in enumerate(lines):
            if re.match(r"\s*(public )?(struct|enum|class) \w+\s*:.*\b(\w*AppIntent|AppEntity|AppEnum|LiveActivityIntent|AppShortcutsProvider)\b", line):
                end = next(j for j in range(i, len(lines)) if lines[j].rstrip() == "}")
                parts.append("\n".join(lines[i:end + 1]))
    return "\n".join(parts).encode()


def current():
    catalog = ROOT / "widgets/Sources/Assets.xcassets"
    digest = hashlib.sha256()
    for path in sorted(p for p in catalog.rglob("*") if p.is_file()):
        digest.update(path.relative_to(catalog).as_posix().encode() + b"\0" + path.read_bytes())
    return "".join(f"{value}  {name}\n" for name, value in (
        ("Assets.xcassets", digest.hexdigest()),
        ("project.yml", hashlib.sha256((ROOT / "widgets/project.yml").read_bytes()).hexdigest()),
        ("app-intents", hashlib.sha256(app_intents()).hexdigest()),
    ))


if sys.argv[1:] == ["--write"]:
    RECORD.write_text(current())
elif sys.argv[1:] == ["--check"]:
    if RECORD.read_text() != current():
        changed = [new.split()[1] for new, old in zip(current().splitlines(), RECORD.read_text().splitlines()) if new != old]
        sys.exit(f"::error title=Widget resources are stale::{', '.join(changed)} changed since widget-resources/ was compiled by Xcode.")
else:
    sys.exit(__doc__)
