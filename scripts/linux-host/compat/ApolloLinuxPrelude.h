// Force-included by the Linux xcrun shim: fills small gaps between GNUstep and
// Apple's Foundation so the repo's host tests compile unchanged.
#pragma once
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
// Apple's <sys/qos.h> classes; libdispatch on Linux maps them in
// dispatch_get_global_queue.
#ifndef QOS_CLASS_USER_INITIATED
typedef unsigned int qos_class_t;
#define QOS_CLASS_USER_INTERACTIVE 0x21
#define QOS_CLASS_USER_INITIATED 0x19
#define QOS_CLASS_DEFAULT 0x15
#define QOS_CLASS_UTILITY 0x11
#define QOS_CLASS_BACKGROUND 0x09
#define QOS_CLASS_UNSPECIFIED 0x00
#endif
#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
// On Apple every string literal has one class, which runtime strings don't
// share. Here short literals are packed (GSTinyString; setup.sh keeps runtime
// strings from being), so report the class longer literals have.
static inline Class apollo_object_getClass(id object) {
    Class cls = object_getClass(object);
    static Class tiny, literal;
    if (!literal) { tiny = objc_getClass("GSTinyString"); literal = objc_getClass("NSConstantString"); }
    return cls && cls == tiny ? literal : cls;
}
#define object_getClass(object) apollo_object_getClass(object)
#undef NS_UNAVAILABLE
#define NS_UNAVAILABLE __attribute__((unavailable))
// Toll-free bridging for the few CFString calls the tests make; the CFString
// is an NSString underneath.
#define kCFAllocatorDefault ((void *)0)
#define kCFStringEncodingUTF8 0x08000100
static inline CFStringRef CFStringCreateWithCString(void *allocator, const char *cString, unsigned int encoding) {
    (void)allocator; (void)encoding;
    return (__bridge_retained CFStringRef)[[NSString alloc] initWithUTF8String:cString];
}
#ifndef CFBridgingRelease
static inline id CFBridgingRelease(CFTypeRef cf) { return (__bridge_transfer id)cf; }
#endif
@interface NSURL (ApolloLinuxCompat)
- (BOOL)setResourceValue:(id)value forKey:(NSString *)key error:(NSError **)error;
@end
@interface NSFileManager (ApolloLinuxCompat)
- (BOOL)replaceItemAtURL:(NSURL *)original withItemAtURL:(NSURL *)replacement backupItemName:(NSString *)backup
                 options:(NSUInteger)options resultingItemURL:(NSURL **)result error:(NSError **)error;
@end
#ifndef NSAttributedStringEnumerationReverse
typedef NS_OPTIONS(NSUInteger, NSAttributedStringEnumerationOptions) {
    NSAttributedStringEnumerationReverse = (1UL << 1),
    NSAttributedStringEnumerationLongestEffectiveRangeNotRequired = (1UL << 20),
};
#endif
@interface NSUserDefaults (ApolloLinuxCompat)
- (instancetype)initWithSuiteName:(NSString *)suiteName;
@end
@interface NSHTTPURLResponse (ApolloLinuxCompat)
- (NSString *)valueForHTTPHeaderField:(NSString *)field;
@end
@interface NSAttributedString (ApolloLinuxCompat)
- (void)enumerateAttribute:(NSString *)name inRange:(NSRange)range options:(NSAttributedStringEnumerationOptions)opts
                usingBlock:(void (^)(id value, NSRange range, BOOL *stop))block;
- (void)enumerateAttributesInRange:(NSRange)range options:(NSAttributedStringEnumerationOptions)opts
                        usingBlock:(void (^)(NSDictionary *attrs, NSRange range, BOOL *stop))block;
@end
#endif
