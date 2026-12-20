# Linux host tooling

Runs the repo's Foundation-only host tests on Linux, for cloud sessions with no
Mac. `setup.sh` (run as root, safe to repeat) installs:

- libobjc2 2.2.1, libdispatch (swift-6.0.3) and GNUstep Base 1.31.1, built with
  clang (ARC and blocks) under `/opt/gnustep`;
- `compat/`: the Foundation APIs GNUstep lacks that the tests use
  (`-[NSFileManager replaceItemAtURL:…]`, `-[NSURL setResourceValue:forKey:error:]`,
  `-[NSAttributedString enumerateAttribute(s)…]`, an unavailable `NS_UNAVAILABLE`)
  and CommonCrypto's SHA digests on OpenSSL;
- `xcrun`: a shim for `xcrun --sdk macosx clang|clang++ … -framework Foundation`
  that compiles against the above;
- Theos at `~/theos`, for `logos.pl` (some test runners preprocess `.xm`).

There is no iOS SDK or Swift toolchain, so `make package`, IPAs and the
simulator still need a Mac. GNUstep differs from Apple's Foundation in places:
a test that passes here is a good sign, not proof. When a test fails only here,
fill the gap in `compat/` rather than changing the test.

## Status (validate-downstream's host test runners)

12 of the 15 `tests/run_*_tests.sh` runners in `scripts/validate-downstream.sh`
pass on Linux, as do its Python and shell checks. Known Linux-only failures,
which pass in macOS CI:

- `run_spelling_tests.sh`: the production check compares a string's class with
  `object_getClass(@"")`. On GNUstep `@""` is a tagged tiny string while longer
  literals are `NSConstantString`, so literal detection can't match Apple's.
- `run_listing_response_tests.sh` and `run_multireddit_expansion_tests.sh`: the
  test binaries build but hit a GNUstep runtime difference (a tagged small
  object where an object is expected). Not investigated yet.

Because validate-downstream stops at its first failure, run single runners
directly on Linux (`bash tests/run_offline_library_tests.sh`).
