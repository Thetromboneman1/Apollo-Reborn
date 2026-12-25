#!/usr/bin/env python3
"""Fill in link lists (.tbd) that lack a Swift framework's Swift symbols.

    complete_sdk_tbds.py <SDK to fix> <newer SDK>

Only lists of frameworks with a Swift module but no Swift symbols are replaced,
and only with a newer list that has them. The headers and Swift interfaces stay
those of the first SDK, so code still can't use anything newer than it.
"""
import sys
from pathlib import Path


def main():
    old, new = Path(sys.argv[1]), Path(sys.argv[2])
    done = []
    for tbd in sorted((old / "System/Library/Frameworks").glob("*.framework/*.tbd")):
        name = tbd.stem
        if not (tbd.parent / f"Modules/{name}.swiftmodule").is_dir() or b"$s" in tbd.read_bytes():
            continue
        newer = new / tbd.relative_to(old)
        if newer.is_file() and b"$s" in newer.read_bytes():
            tbd.write_bytes(newer.read_bytes())
            done.append(name)
    print(f"Completed {len(done)} link lists: {', '.join(done)}")
    # SwiftUICore split off from SwiftUI in iOS 18, and SwiftUI re-exports it. The
    # SDK copy lost the notes that make Apple's linker keep using SwiftUI, so an
    # older iOS would look for a library it doesn't have. Name SwiftUI instead.
    core = old / "System/Library/Frameworks/SwiftUICore.framework/SwiftUICore.tbd"
    text = core.read_text()
    fixed = text.replace("/SwiftUICore.framework/SwiftUICore", "/SwiftUI.framework/SwiftUI", 1)
    if fixed == text:
        sys.exit("Error: SwiftUICore.tbd has no install name to change")
    core.write_text(fixed)
    if "WidgetKit" not in done:
        sys.exit("Error: WidgetKit's Swift symbols are still missing")


main()
