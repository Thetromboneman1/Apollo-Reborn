#import <Foundation/Foundation.h>
#import "ApolloSearchOver18.h"

static int sFailures = 0;

#define CHECK(cond, ...) do { \
    if (!(cond)) { sFailures++; fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, [NSString stringWithFormat:__VA_ARGS__].UTF8String); } \
} while (0)

int main(void) {
    @autoreleasepool {
        // The three searches as RedditKit sends them: paths are relative, and
        // subreddit search puts its query in the path with no parameters.
        NSDictionary *search = @{ @"q": @"cats", @"restrict_sr": @"false", @"sort": @"relevance" };
        for (NSString *path in @[ @"search.json", @"r/ios/search.json", @"r/ios+apple/search.json", @"subreddits/search.json" ]) {
            NSDictionary *sent = ApolloSearchParametersIncludingOver18(@"GET", path, search, YES);
            NSMutableDictionary *expected = [search mutableCopy];
            expected[@"include_over_18"] = @"on";
            CHECK([sent isEqual:expected], @"%@ must ask for NSFW results and keep its parameters, sent %@", path, sent);
        }
        CHECK(search.count == 3, @"the caller's parameters aren't changed");
        CHECK([ApolloSearchParametersIncludingOver18(@"GET", @"subreddits/search.json?q=cats", nil, YES)
                  isEqual:@{ @"include_over_18": @"on" }], @"subreddit search with its query in the path");

        // An account with 18+ content off keeps it off.
        CHECK(ApolloSearchParametersIncludingOver18(@"GET", @"search.json", search, NO) == search, @"18+ off: post search");
        CHECK(ApolloSearchParametersIncludingOver18(@"GET", @"subreddits/search.json?q=cats", nil, NO) == nil, @"18+ off: subreddit search");

        // A request that already says either way is left alone.
        NSDictionary *off = @{ @"q": @"cats", @"include_over_18": @NO };
        CHECK(ApolloSearchParametersIncludingOver18(@"GET", @"search", off, YES) == off, @"Siri's search keeps its own choice");
        CHECK(ApolloSearchParametersIncludingOver18(@"GET", @"search.json?q=cats&include_over_18=off", search, YES) == search,
              @"a choice in the path is kept too");
        // The name only counts as a parameter, not as something searched for.
        CHECK([ApolloSearchParametersIncludingOver18(@"GET", @"subreddits/search.json?q=include_over_18", nil, YES)
                  isEqual:@{ @"include_over_18": @"on" }], @"searching for the parameter's name");

        // Everything else is sent as it was.
        for (NSString *path in @[ @"r/ios/hot.json", @"r/search/hot.json", @"api/search_reddit_names.json", @"user/search/about.json",
                                  @"api/v1/me", @"subreddits/mine/subscriber.json" ]) {
            CHECK(ApolloSearchParametersIncludingOver18(@"GET", path, search, YES) == search, @"%@ isn't a search", path);
        }
        CHECK(ApolloSearchParametersIncludingOver18(@"POST", @"search.json", search, YES) == search, @"writes");
        CHECK(ApolloSearchParametersIncludingOver18(nil, nil, nil, YES) == nil, @"no method or path");
        NSArray *list = @[ @"q" ];
        CHECK(ApolloSearchParametersIncludingOver18(@"GET", @"search.json", list, YES) == list, @"parameters that aren't a dictionary");
    }
    if (sFailures) { fprintf(stderr, "%d failure(s)\n", sFailures); return 1; }
    puts("search over-18 tests passed");
    return 0;
}
