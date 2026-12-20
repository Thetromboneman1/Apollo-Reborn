#!/usr/bin/env python3
"""Fast preflight for the Phone build: prove every key works before a 40-minute build.

Checks, without changing anything on Apple's or Cloudflare's side:
  1. the 1Password service account can open the "Apollo Cloud" vault and
     WRITE to it (creates and deletes a scratch item; the build saves the
     certificate there, and a read-only account is the common setup slip);
  2. the App Store Connect key in "ASC API Key" signs in and can read
     certificates and profiles;
  3. the Cloudflare token is active and can read Workers, KV and Access.
Prints one line per check and an ::error:: with the fix for each failure.
"""
from __future__ import annotations

import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from asc_signing import AscClient, SetupError, Vault, load_asc_key, log  # noqa: E402
import apollo_ota  # noqa: E402


def check_vault(vault: Vault) -> None:
    titles = vault.list_titles()
    log(f"1Password: vault '{vault.name}' opened ({len(titles)} item(s)).")
    created = vault.create("Apollo Cloud write check",
                           {"note": "Temporary item from the Phone build preflight; safe to delete."}, concealed=False)
    if not created.get("id"):
        raise SetupError("1Password created the write-check item but returned no id.")
    vault.delete(created["id"])
    log("1Password: the service account can write to the vault.")


def check_apple(vault: Vault) -> None:
    api = AscClient(load_asc_key(vault))
    api.request("GET", "/v1/certificates?limit=1")
    api.request("GET", "/v1/profiles?limit=1")
    log("Apple: the App Store Connect key works and can read certificates and profiles.")


def check_cloudflare(vault: Vault) -> None:
    cf = apollo_ota.Cloudflare(apollo_ota.load_token(vault))
    account = apollo_ota.pick_account(cf)
    cf.call("GET", f"/accounts/{account}/workers/scripts")
    cf.call("GET", f"/accounts/{account}/storage/kv/namespaces?per_page=1")
    cf.call("GET", f"/accounts/{account}/access/apps?per_page=1")
    log("Cloudflare: the token can read Workers, KV and Access.")


def main() -> int:
    vault = Vault(os.environ.get("APOLLO_CLOUD_VAULT", "Apollo Cloud"))
    failures = 0
    for name, check in (("1Password", check_vault), ("Apple", check_apple), ("Cloudflare", check_cloudflare)):
        try:
            check(vault)
        except SetupError as error:
            failures += 1
            print(f"::error title={name} setup::{error}", flush=True)
            if name == "1Password":
                break  # nothing else can be read without the vault
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
