// Linked into -fsanitize=address test binaries by the xcrun shim: macOS runs
// AddressSanitizer without LeakSanitizer, so do the same here.
const char *__asan_default_options(void);
const char *__asan_default_options(void) { return "detect_leaks=0"; }
