#!/bin/sh

set -eu

repo=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
build=$(mktemp -d "${TMPDIR:-/tmp}/apollo-search-over18.XXXXXX")
trap 'rm -rf -- "$build"' EXIT HUP INT TERM

xcrun --sdk macosx clang -fobjc-arc -fblocks -Wall -Wextra -Werror \
    -framework Foundation \
    -I "$repo/src" \
    "$repo/src/ApolloWebJSONRoutes.m" \
    "$repo/src/ApolloSearchOver18.m" \
    "$repo/tests/search_over18_tests.m" \
    -o "$build/test"
"$build/test"
