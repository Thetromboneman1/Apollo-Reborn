#import <Foundation/Foundation.h>
#import "ApolloSearchOver18.h"

static int sFailures = 0;

#define CHECK(cond, ...) do { \
    if (!(cond)) { sFailures++; fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, [NSString stringWithFormat:__VA_ARGS__].UTF8String); } \
} while (0)

static id Parse(NSString *json) {
    return [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL];
}

int main(void) {
    @autoreleasepool {
        // Account settings, as Reddit sends them.
        NSDictionary<NSString *, NSNumber *> *states = @{
            @"{\"over_18\": true, \"search_include_over_18\": true}": @(ApolloSearchOver18StateShown),
            @"{\"over_18\": true, \"search_include_over_18\": false}": @(ApolloSearchOver18StateHidden),
            @"{\"over_18\": false, \"search_include_over_18\": false}": @(ApolloSearchOver18StateAdultOff),
            @"{\"over_18\": false, \"search_include_over_18\": true}": @(ApolloSearchOver18StateAdultOff),
            // An answer that doesn't say is not an answer of "off".
            @"{\"over_18\": true}": @(ApolloSearchOver18StateUnknown),
            @"{\"search_include_over_18\": false}": @(ApolloSearchOver18StateUnknown),
            @"{\"over_18\": true, \"search_include_over_18\": null}": @(ApolloSearchOver18StateUnknown),
            @"{\"message\": \"Forbidden\", \"error\": 403}": @(ApolloSearchOver18StateUnknown),
            @"[]": @(ApolloSearchOver18StateUnknown),
        };
        for (NSString *json in states) {
            ApolloSearchOver18State state = ApolloSearchOver18StateFromPrefs(Parse(json));
            CHECK(state == states[json].integerValue, @"%@ read as %ld", json, (long)state);
        }
        CHECK(ApolloSearchOver18StateFromPrefs(nil) == ApolloSearchOver18StateUnknown, @"no answer");

        // The change is one form field holding JSON, and names only this setting.
        NSDictionary *change = ApolloSearchOver18EnableParameters();
        CHECK([change.allKeys isEqual:@[ @"json" ]], @"one json field, got %@", change);
        CHECK([Parse(change[@"json"] ?: @"") isEqual:@{ @"search_include_over_18": @YES }], @"only this setting, got %@", change);

        // Result counts for the log. Posts say over_18, subreddits over18.
        id posts = Parse(@"{\"data\": {\"children\": [{\"data\": {\"over_18\": true}}, {\"data\": {\"over_18\": false}}, {\"data\": {}}]}}");
        for (NSString *path in @[ @"search.json", @"r/ios/search.json" ]) {
            NSString *summary = ApolloSearchOver18ResultSummary(@"GET", path, posts);
            CHECK([summary isEqualToString:@"3 results, 1 NSFW"], @"%@: %@", path, summary);
        }
        id subreddits = Parse(@"{\"data\": {\"children\": [{\"data\": {\"over18\": true}}, {\"data\": {\"over18\": true}}, {\"data\": {\"over18\": null}}]}}");
        NSString *summary = ApolloSearchOver18ResultSummary(@"GET", @"subreddits/search.json?q=secret", subreddits);
        CHECK([summary isEqualToString:@"3 results, 2 NSFW"], @"subreddit search: %@", summary);
        summary = ApolloSearchOver18ResultSummary(@"GET", @"search.json", Parse(@"{\"data\": {\"children\": []}}"));
        CHECK([summary isEqualToString:@"0 results, 0 NSFW"], @"empty search: %@", summary);
        for (NSString *path in @[ @"api/search_reddit_names.json", @"/api/search_reddit_names" ]) {
            summary = ApolloSearchOver18ResultSummary(@"POST", path, Parse(@"{\"names\": [\"private\", \"names\"]}"));
            CHECK([summary isEqualToString:@"2 names"], @"suggestions: %@", summary);
        }
        summary = ApolloSearchOver18ResultSummary(@"POST", @"api/search_reddit_names.json", Parse(@"{\"names\": []}"));
        CHECK([summary isEqualToString:@"0 names"], @"no suggestions: %@", summary);

        // An answer that can't be read says so; any other request says nothing.
        CHECK(!ApolloSearchOver18ResultSummary(@"GET", @"r/ios/hot.json", posts), @"feeds");
        for (id bad in @[ NSNull.null, @[], @{ @"data": @{ @"children": @"x" } }, @{ @"names": @3 }, @{ @"error": @403 } ]) {
            for (NSString *path in @[ @"search.json", @"api/search_reddit_names.json" ]) {
                NSString *method = [path hasPrefix:@"api"] ? @"POST" : @"GET";
                summary = ApolloSearchOver18ResultSummary(method, path, bad == NSNull.null ? nil : bad);
                CHECK([summary isEqualToString:@"no readable answer"], @"%@ answered %@: %@", path, bad, summary);
            }
        }
        CHECK([ApolloSearchOver18ResultSummary(@"GET", @"search.json", @{ @"data": @{ @"children": @[ @"x", @{ @"data": @1 } ] } })
                  isEqualToString:@"2 results, 0 NSFW"], @"odd results are counted, not read");
        CHECK(!ApolloSearchOver18ResultSummary(nil, nil, posts), @"no request");
    }
    if (sFailures) { fprintf(stderr, "%d failure(s)\n", sFailures); return 1; }
    puts("search over-18 tests passed");
    return 0;
}
