#!/usr/bin/env bash
# Linux runners: 1Password CLI, rcodesign and a Python with cryptography, all on PATH for later steps.
set -euo pipefail
bin="$RUNNER_TEMP/bin"
mkdir -p "$bin"
curl -fsSL --retry 3 -o "$RUNNER_TEMP/op.zip" \
  "https://cache.agilebits.com/dist/1P/op2/pkg/v${OP_VERSION}/op_linux_amd64_v${OP_VERSION}.zip"
echo "$OP_SHA256  $RUNNER_TEMP/op.zip" | sha256sum --check --strict
unzip -q -o "$RUNNER_TEMP/op.zip" op -d "$bin"
curl -fsSL --retry 3 -o "$RUNNER_TEMP/rcodesign.tgz" \
  "https://github.com/indygreg/apple-platform-rs/releases/download/apple-codesign%2F${RCODESIGN_VERSION}/apple-codesign-${RCODESIGN_VERSION}-x86_64-unknown-linux-musl.tar.gz"
echo "$RCODESIGN_SHA256  $RUNNER_TEMP/rcodesign.tgz" | sha256sum --check --strict
tar xzf "$RUNNER_TEMP/rcodesign.tgz" -C "$bin" --strip-components=1
python3 -m venv "$RUNNER_TEMP/venv"
"$RUNNER_TEMP/venv/bin/python" -m pip install --quiet 'cryptography>=42,<47'
printf '%s\n' "$RUNNER_TEMP/venv/bin" "$bin" >> "$GITHUB_PATH"
