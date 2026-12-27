#import "ApolloSearchOver18.h"
#import "ApolloWebJSONRoutes.h"

static NSString *const kApolloSearchOver18Parameter = @"include_over_18";

static BOOL ApolloSearchPathNamesOver18(NSString *path) {
    NSRange query = [path rangeOfString:@"?"];
    if (query.location == NSNotFound) return NO;
    for (NSString *item in [[path substringFromIndex:NSMaxRange(query)] componentsSeparatedByString:@"&"]) {
        if ([[item componentsSeparatedByString:@"="].firstObject isEqualToString:kApolloSearchOver18Parameter]) return YES;
    }
    return NO;
}

id ApolloSearchParametersIncludingOver18(NSString *method, NSString *path, id parameters, BOOL accountShowsOver18) {
    if (!accountShowsOver18 || !ApolloWebJSONRequestIsSearchRead(method, path)) return parameters;
    if (parameters && ![parameters isKindOfClass:[NSDictionary class]]) return parameters;
    if (parameters[kApolloSearchOver18Parameter] || ApolloSearchPathNamesOver18(path)) return parameters;
    NSMutableDictionary *included = [NSMutableDictionary dictionaryWithDictionary:parameters ?: @{}];
    included[kApolloSearchOver18Parameter] = @"on";
    return [included copy];
}
