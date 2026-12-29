#!/usr/bin/env python3
"""Encrypts files passed between this workflow's jobs, because artifacts of a public repository are public.

    handoff.py pubkey                      print this run's public key
    handoff.py seal --pubkey KEY IN OUT    encrypt; needs no secret
    handoff.py open IN OUT                 decrypt

The private key is derived from the 1Password service account token and the run ID, so jobs holding the token can open
what other jobs sealed, and nothing has to be stored.
"""
from __future__ import annotations

import argparse
import base64
import os
import sys
from pathlib import Path

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF

INFO = b"swiftgram-build-handoff v1"
RAW = serialization.Encoding.Raw, serialization.PublicFormat.Raw


def derive(secret: bytes, salt: bytes) -> bytes:
    return HKDF(algorithm=hashes.SHA256(), length=32, salt=salt, info=INFO).derive(secret)


def private_key() -> X25519PrivateKey:
    token = os.environ.get("OP_SERVICE_ACCOUNT_TOKEN", "")
    run = os.environ.get("GITHUB_RUN_ID", "")
    if len(token) < 64 or not run:
        sys.exit("::error title=Hand-off::The 1Password token or the run ID is missing.")
    return X25519PrivateKey.from_private_bytes(derive(token.encode(), b"run " + run.encode()))


def seal(recipient: bytes, data: bytes) -> bytes:
    ephemeral = X25519PrivateKey.generate()
    public = ephemeral.public_key().public_bytes(*RAW)
    key = derive(ephemeral.exchange(X25519PublicKey.from_public_bytes(recipient)), public + recipient)
    return public + AESGCM(key).encrypt(bytes(12), data, INFO)  # the key is used once, so a fixed nonce is safe


def open_sealed(private: X25519PrivateKey, blob: bytes) -> bytes:
    public, recipient = blob[:32], private.public_key().public_bytes(*RAW)
    key = derive(private.exchange(X25519PublicKey.from_public_bytes(public)), public + recipient)
    return AESGCM(key).decrypt(bytes(12), blob[32:], INFO)


def write_private(path: Path, data: bytes) -> None:
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(descriptor, "wb") as handle:
        handle.write(data)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("pubkey")
    for name in ("seal", "open"):
        p = sub.add_parser(name)
        if name == "seal":
            p.add_argument("--pubkey", required=True)
        p.add_argument("input", type=Path)
        p.add_argument("output", type=Path)
    args = parser.parse_args()
    if args.command == "pubkey":
        print(base64.urlsafe_b64encode(private_key().public_key().public_bytes(*RAW)).decode())
    elif args.command == "seal":
        write_private(args.output, seal(base64.urlsafe_b64decode(args.pubkey), args.input.read_bytes()))
    else:
        try:
            write_private(args.output, open_sealed(private_key(), args.input.read_bytes()))
        except InvalidTag:
            sys.exit(f"::error title=Hand-off::{args.input.name} was changed or belongs to another run.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
