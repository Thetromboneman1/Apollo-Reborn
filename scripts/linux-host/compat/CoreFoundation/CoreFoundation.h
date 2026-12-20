// Linux shim: the few CoreFoundation pieces the host tests use (Apple's
// Foundation imports CoreFoundation; GNUstep's doesn't).
#pragma once
#include <stdint.h>
#include <stdbool.h>
#include <time.h>
typedef double CFTimeInterval;
typedef double CFAbsoluteTime;
typedef signed long CFIndex;
typedef const void *CFTypeRef;
typedef const struct __CFString *CFStringRef;
typedef const struct __CFDictionary *CFDictionaryRef;
typedef const struct __CFArray *CFArrayRef;
#define CF_RETURNS_RETAINED __attribute__((cf_returns_retained))
#define kCFAbsoluteTimeIntervalSince1970 978307200.0
static inline CFAbsoluteTime CFAbsoluteTimeGetCurrent(void) {
    struct timespec now;
    clock_gettime(CLOCK_REALTIME, &now);
    return (double)now.tv_sec + (double)now.tv_nsec / 1e9 - kCFAbsoluteTimeIntervalSince1970;
}
