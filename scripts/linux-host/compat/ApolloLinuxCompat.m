#import "ApolloLinuxPrelude.h"
#include <stdio.h>
#import <objc/runtime.h>
@implementation NSURL (ApolloLinuxCompat)
- (BOOL)setResourceValue:(id)value forKey:(NSString *)key error:(NSError **)error {
    (void)value; (void)key; (void)error;
    return YES; // backup exclusion etc. mean nothing on Linux
}
@end
@implementation NSFileManager (ApolloLinuxCompat)
- (BOOL)replaceItemAtURL:(NSURL *)original withItemAtURL:(NSURL *)replacement backupItemName:(NSString *)backup
                 options:(NSUInteger)options resultingItemURL:(NSURL **)result error:(NSError **)error {
    (void)backup; (void)options;
    // rename(2) is atomic for files; for directories the old one must go first.
    if (rename(replacement.path.fileSystemRepresentation, original.path.fileSystemRepresentation) != 0) {
        if (![self removeItemAtURL:original error:error]) return NO;
        if (![self moveItemAtURL:replacement toURL:original error:error]) return NO;
    }
    if (result) *result = original;
    return YES;
}
@end

@implementation NSAttributedString (ApolloLinuxCompat)
// Collect runs forward, then call the block in the requested order.
- (NSArray *)apolloCompatRunsIn:(NSRange)range attribute:(NSString *)name {
    NSMutableArray *runs = [NSMutableArray array];
    NSUInteger at = range.location, end = NSMaxRange(range);
    while (at < end) {
        NSRange effective;
        id value = name ? [self attribute:name atIndex:at longestEffectiveRange:&effective inRange:NSMakeRange(at, end - at)]
                        : [self attributesAtIndex:at longestEffectiveRange:&effective inRange:NSMakeRange(at, end - at)];
        NSRange clipped = NSIntersectionRange(effective, NSMakeRange(at, end - at));
        if (clipped.length == 0) clipped = NSMakeRange(at, 1);
        [runs addObject:@[ value ?: [NSNull null], [NSValue valueWithRange:clipped] ]];
        at = NSMaxRange(clipped);
    }
    return runs;
}
- (void)apolloCompatEnumerate:(NSString *)name range:(NSRange)range options:(NSUInteger)opts block:(void (^)(id, NSRange, BOOL *))block {
    NSArray *runs = [self apolloCompatRunsIn:range attribute:name];
    NSEnumerator *e = (opts & NSAttributedStringEnumerationReverse) ? runs.reverseObjectEnumerator : runs.objectEnumerator;
    BOOL stop = NO;
    for (NSArray *run in e) {
        id value = run[0] == [NSNull null] ? nil : run[0];
        block(value, [run[1] rangeValue], &stop);
        if (stop) break;
    }
}
- (void)enumerateAttribute:(NSString *)name inRange:(NSRange)range options:(NSAttributedStringEnumerationOptions)opts
                usingBlock:(void (^)(id value, NSRange range, BOOL *stop))block {
    [self apolloCompatEnumerate:name range:range options:opts block:block];
}
- (void)enumerateAttributesInRange:(NSRange)range options:(NSAttributedStringEnumerationOptions)opts
                        usingBlock:(void (^)(NSDictionary *attrs, NSRange range, BOOL *stop))block {
    [self apolloCompatEnumerate:nil range:range options:opts block:^(id value, NSRange r, BOOL *stop) { block(value ?: @{}, r, stop); }];
}
@end

// Apple's suite defaults read and write the suite's own persistent domain;
// GNUstep has no initWithSuiteName:, and its writes go to the app domain.
@interface ApolloLinuxSuiteDefaults : NSUserDefaults
@property (nonatomic, copy) NSString *apolloSuite;
@end
@implementation ApolloLinuxSuiteDefaults
- (NSMutableDictionary *)apolloDomain {
    return [[self persistentDomainForName:self.apolloSuite] mutableCopy] ?: [NSMutableDictionary dictionary];
}
- (id)objectForKey:(NSString *)key {
    id value = [self persistentDomainForName:self.apolloSuite][key];
    return value ?: [super objectForKey:key];
}
- (void)setObject:(id)value forKey:(NSString *)key {
    if (!value) { [self removeObjectForKey:key]; return; }
    NSMutableDictionary *domain = [self apolloDomain];
    domain[key] = value;
    [self setPersistentDomain:domain forName:self.apolloSuite];
}
- (void)removeObjectForKey:(NSString *)key {
    NSMutableDictionary *domain = [self apolloDomain];
    [domain removeObjectForKey:key];
    [self setPersistentDomain:domain forName:self.apolloSuite];
}
- (void)setBool:(BOOL)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
- (void)setInteger:(NSInteger)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
- (void)setDouble:(double)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
- (void)setFloat:(float)value forKey:(NSString *)key { [self setObject:@(value) forKey:key]; }
@end

@implementation NSUserDefaults (ApolloLinuxCompat)
- (instancetype)initWithSuiteName:(NSString *)suiteName {
    if (suiteName.length == 0) return [self initWithUser:NSUserName()];
    ApolloLinuxSuiteDefaults *suite = [[ApolloLinuxSuiteDefaults alloc] initWithUser:NSUserName()];
    suite.apolloSuite = suiteName;
    return (id)suite;
}
@end

@implementation NSHTTPURLResponse (ApolloLinuxCompat)
- (NSString *)valueForHTTPHeaderField:(NSString *)field {
    __block NSString *found = nil;
    [self.allHeaderFields enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
        if ([key isKindOfClass:[NSString class]] && [key caseInsensitiveCompare:field] == NSOrderedSame) {
            found = value;
            *stop = YES;
        }
    }];
    return found;
}
@end

// Apple's NSJSONSerialization returns nil for a top-level fragment ("x", 42,
// null) unless NSJSONReadingFragmentsAllowed is set; GNUstep returns it.
static IMP sApolloLinuxJSONOriginal;
static id ApolloLinuxJSONObjectWithData(id self, SEL _cmd, NSData *data, NSJSONReadingOptions options, NSError **error) {
    id object = ((id (*)(id, SEL, NSData *, NSJSONReadingOptions, NSError **))sApolloLinuxJSONOriginal)(self, _cmd, data, options, error);
    if (object && !(options & NSJSONReadingAllowFragments) &&
        ![object isKindOfClass:[NSDictionary class]] && ![object isKindOfClass:[NSArray class]]) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:3840
                                            userInfo:@{ NSLocalizedDescriptionKey: @"JSON text did not start with array or object" }];
        return nil;
    }
    return object;
}

__attribute__((constructor)) static void ApolloLinuxCompatInstall(void) {
    Method method = class_getClassMethod([NSJSONSerialization class], @selector(JSONObjectWithData:options:error:));
    if (method) sApolloLinuxJSONOriginal = method_setImplementation(method, (IMP)ApolloLinuxJSONObjectWithData);
}
