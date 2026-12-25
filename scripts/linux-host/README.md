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

`setup.sh` installs no iOS SDK or Swift toolchain; for `make package` and IPAs
see "Phone builds" below. The simulator still needs a Mac. GNUstep differs from Apple's Foundation in places:
a test that passes here is a good sign, not proof. When a test fails only here,
fill the gap in `compat/` rather than changing the test.

## Status (validate-downstream's host test runners)

All of them pass on Linux, as do its Python and shell checks, and the Repository
Validation workflow runs them there. Two gaps the tooling covers:

- Logos' internal generator compares selector pointers, which are not unique in
  libobjc2, so the hooks under test were never installed. The `xcrun` shim
  compiles a copy that uses `sel_isEqual`.
- GNUstep packs short strings into the pointer, literal or not. `setup.sh` turns
  that off for runtime strings, and the prelude's `object_getClass` reports the
  literal class for packed literals, as on Apple.

## Phone builds

`.github/workflows/phone-build.yml` builds the whole IPA on Linux, and
`pr-build-ipa.yml` builds the PR test IPAs the same way. The same steps work in a cloud session:

```bash
export THEOS=~/theos-ios
scripts/linux-host/setup-ios-toolchain.sh        # about 3 minutes, once
make -j"$(nproc)" package FINALPACKAGE=1
scripts/linux-host/build-widgets.sh
scripts/linux-host/package-phone-ipa.sh base.ipa packages/*.deb out.ipa  # cyan on PATH
```

- `mactools/` has the few uses of `PlistBuddy`, `plutil` and `vtool` the
  packaging scripts make.
- `widget-resources/` holds what only Xcode can compile for the widgets
  (`Assets.car`, `Info.plist`, App Intents metadata). `build-widgets.sh` stops
  if their sources have changed; `widget_resource_inputs.py` says how to redo them.
- The open-source linker takes Foundation's Swift symbols from Foundation, not
  the iOS 14 and 15 overlay library, so these builds need iOS 16 or later.
