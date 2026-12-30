#!/bin/bash
# Stands in for dsymutil on GitHub's Mac, which has too little memory for making debug symbols for the whole app.
# Bazel still expects the output file. The symbols aren't part of the app and aren't kept.
# Takes: dsymutil BINARY -o OUT --no-swiftmodule-timestamp [--flat]
if [[ "${1:-}" == --version ]]; then echo "dsymutil stand-in"; exit 0; fi
binary="${1:-}"; out=""; flat=no
while (( $# )); do
  case "$1" in
    -o) out="$2"; shift ;;
    --flat) flat=yes ;;
  esac
  shift
done
if [[ -z "$out" ]]; then echo "dsymutil stand-in: no -o" >&2; exit 1; fi
if [[ "$flat" == no ]]; then out="$out/Contents/Resources/DWARF/$(basename "$binary")"; fi
mkdir -p "$(dirname "$out")"
echo "No debug symbols: see cloud/swiftgram/dsymutil_stub.sh" > "$out"
