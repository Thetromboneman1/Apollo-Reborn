#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

// Why NSFW is missing from search on API-key accounts. Foundation-only:
// tests/run_search_over18_tests.sh. The Search tab's check and offer are in
// ApolloSearchOver18Offer.
//
// Reddit has two 18+ account settings: over_18 (its settings page's "Show
// mature content") and search_include_over_18, "include not safe for work
// (NSFW) search results in searches", which only old Reddit's preferences page
// shows. For a signed-in account Reddit is reported to go by the second one and
// ignore a request's own include_over_18, so with it off the Search tab's
// suggestions leave NSFW subreddits out even though Apollo asks for them
// (-[RDKClient searchRedditNames:includeOver18:…], always YES).

typedef NS_ENUM(NSInteger, ApolloSearchOver18State) {
    ApolloSearchOver18StateUnknown = 0, // no readable answer
    ApolloSearchOver18StateShown,       // both settings on
    ApolloSearchOver18StateHidden,      // 18+ content on, but not in search
    ApolloSearchOver18StateAdultOff,    // 18+ content off altogether
};

// Reads Reddit's GET or PATCH api/v1/me/prefs answer.
ApolloSearchOver18State ApolloSearchOver18StateFromPrefs(id _Nullable prefs);

// The PATCH api/v1/me/prefs parameters that turn search_include_over_18 on and
// change nothing else.
NSDictionary<NSString *, NSString *> *ApolloSearchOver18EnableParameters(void);

// For the log: what Reddit answered a search or suggestions request with, as
// counts ("25 results, 3 NSFW", "5 names", "no readable answer"). Never the query
// or any name. nil for any other request.
NSString *_Nullable ApolloSearchOver18ResultSummary(NSString *_Nullable method, NSString *_Nullable path, id _Nullable object);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
