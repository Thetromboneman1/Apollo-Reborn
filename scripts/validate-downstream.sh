#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD=false

if [[ "${1:-}" == "--build" ]]; then
  BUILD=true
elif [[ $# -gt 0 ]]; then
  printf 'usage: %s [--build]\n' "$0" >&2
  exit 2
fi

python3 "$ROOT/scripts/documentation_health.py" --check
python3 -m py_compile \
  "$ROOT/scripts/generate_release_notes.py" \
  "$ROOT/scripts/upstream_pr_batch.py" \
  "$ROOT/scripts/update_source_json.py" \
  "$ROOT/scripts/validate_release_inputs.py" \
  "$ROOT/scripts/cloud/asc_signing.py" \
  "$ROOT/scripts/cloud/apollo_ota.py" \
  "$ROOT/scripts/cloud/check_setup.py" \
  "$ROOT/scripts/cloud/fetch_ipa.py" \
  "$ROOT/scripts/cloud/sealed_link.py" \
  "$ROOT/scripts/cloud/add_tweaks.py"

bash -n \
  "$ROOT/build-ipa.sh" \
  "$ROOT/patch.sh" \
  "$ROOT/scripts/publish-upstream-pr-batch.sh" \
  "$ROOT/scripts/push-validated-docs.sh" \
  "$ROOT/scripts/publish-upstream-sync-review.sh" \
  "$ROOT/scripts/build_release_variants.sh" \
  "$ROOT/scripts/validate_release_variants.sh" \
  "$ROOT/scripts/verify-base-ipa.sh"

bash "$ROOT/tests/upstream_sync_publish_test.sh"
bash "$ROOT/tests/push_validated_docs_test.sh"
python3 "$ROOT/tests/upstream_pr_batch_test.py"
python3 "$ROOT/tests/upstream_batch_preservation_test.py"
python3 "$ROOT/tests/pr_ipa_authorization_test.py"
python3 "$ROOT/tests/cloud_signing_test.py"
python3 "$ROOT/tests/apollo_ota_publish_test.py"
python3 "$ROOT/tests/fetch_ipa_test.py"
python3 "$ROOT/tests/sealed_link_test.py"
python3 "$ROOT/tests/add_tweaks_test.py"
python3 "$ROOT/tests/macho_add_load_dylib_test.py"
if command -v node >/dev/null 2>&1; then node "$ROOT/tests/apollo_ota_worker_test.mjs"; fi
bash "$ROOT/tests/verify_base_ipa_test.sh"
python3 "$ROOT/tests/integration_review_regression_test.py"
bash "$ROOT/tests/run_allplus_feed_tests.sh"
bash "$ROOT/tests/run_allplus_merge_tests.sh"
bash "$ROOT/tests/run_allplus_slider_tests.sh"
bash "$ROOT/tests/run_spelling_tests.sh"
bash "$ROOT/tests/run_search_bar_preferences_tests.sh"
bash "$ROOT/tests/run_unread_badge_migration_tests.sh"
bash "$ROOT/tests/run_native_direct_action_gate_tests.sh"
bash "$ROOT/tests/run_offline_library_tests.sh"
bash "$ROOT/tests/run_duo_profile_navigation_tests.sh"
bash "$ROOT/tests/run_gallery_portrait_lock_tests.sh"
bash "$ROOT/tests/run_listing_response_tests.sh"
bash "$ROOT/tests/run_multireddit_expansion_tests.sh"
bash "$ROOT/tests/run_old_reddit_dependency_tests.sh"
bash "$ROOT/tests/run_session_expiry_tests.sh"
bash "$ROOT/tests/run_web_json_search_tests.sh"

if [[ "$BUILD" == true ]]; then
  : "${THEOS:?THEOS must point to a Theos checkout for --build}"
  make -C "$ROOT" package FINALPACKAGE=1
  compgen -G "$ROOT/packages/*.deb" >/dev/null || {
    printf 'Apollo-Reborn build did not produce a package\n' >&2
    exit 1
  }
fi

printf 'Apollo-Reborn downstream validation passed\n'
