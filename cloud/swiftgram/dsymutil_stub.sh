#!/bin/bash
# Stands in for dsymutil on GitHub's Mac, which has too little memory for making debug symbols for the whole app.
# Bazel still expects the output file. The symbols aren't part of the app and aren't kept.
# Bazel's links are the only ones that pass --no-swiftmodule-timestamp:
#     dsymutil BINARY -o OUT --no-swiftmodule-timestamp [--flat]
# Everything else, such as clang -g in a library's configure script, gets the real tool, kept next to this one.
if [[ "$*" == --version ]]; then echo "dsymutil stand-in"; exit 0; fi
if [[ " $* " != *" --no-swiftmodule-timestamp "* ]]; then exec -a dsymutil "$0.real" "$@"; fi
binary=""; out=""; flat=no
while (( $# )); do
  case "$1" in
    -o) out="$2"; shift ;;
    --flat) flat=yes ;;
    -*) ;;
    *) binary="$1" ;;
  esac
  shift
done
if [[ -z "$out" || -z "$binary" ]]; then echo "dsymutil stand-in: no binary or no -o" >&2; exit 1; fi
if [[ "$flat" == no ]]; then out="$out/Contents/Resources/DWARF/$(basename "$binary")"; fi
mkdir -p "$(dirname "$out")"
echo "No debug symbols: see cloud/swiftgram/dsymutil_stub.sh" > "$out"
