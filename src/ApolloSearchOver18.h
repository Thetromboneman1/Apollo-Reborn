#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

// NSFW results in search for API-key accounts. Foundation-only:
// tests/run_search_over18_tests.sh.
//
// Apollo 1.15.11 asks for NSFW names in the Search tab's suggestions
// (-[RDKClient searchRedditNames:includeOver18:…], always YES), but post search
// (-search:subredditName:restrictSubreddit:sort:…, 0x100035e74) and subreddit
// search (-searchSubredditsWithQuery:…, 0x100037664) send no include_over_18.
// Reddit's API seems to leave NSFW results out of a search that doesn't ask
// (upstream #737; other API clients need the parameter too). Its docs don't list
// it for /subreddits/search, which may ignore it.

// The parameters to send a RedditKit request with: `parameters` plus
// include_over_18=on for a search read (ApolloWebJSONRequestIsSearchRead), else
// `parameters` itself. Left alone when `accountShowsOver18` is NO (the account's
// own 18+ setting, over_18 in /api/v1/me) and when the request already says
// either way (All+, Siri).
id _Nullable ApolloSearchParametersIncludingOver18(NSString *_Nullable method, NSString *_Nullable path,
                                                   id _Nullable parameters, BOOL accountShowsOver18);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
