#import "ApolloSearchOver18.h"
#import "ApolloWebJSONRoutes.h"

static NSString *const kApolloSearchOver18Preference = @"search_include_over_18";

static NSDictionary *ApolloSearchOver18Dictionary(id object) {
    return [object isKindOfClass:[NSDictionary class]] ? object : nil;
}

static BOOL ApolloSearchOver18IsTrue(id value) {
    return [value isKindOfClass:[NSNumber class]] && [value boolValue];
}

ApolloSearchOver18State ApolloSearchOver18StateFromPrefs(id prefs) {
    NSDictionary *settings = ApolloSearchOver18Dictionary(prefs);
    id adult = settings[@"over_18"];
    id search = settings[kApolloSearchOver18Preference];
    if (![adult isKindOfClass:[NSNumber class]] || ![search isKindOfClass:[NSNumber class]]) return ApolloSearchOver18StateUnknown;
    if (![adult boolValue]) return ApolloSearchOver18StateAdultOff;
    return [search boolValue] ? ApolloSearchOver18StateShown : ApolloSearchOver18StateHidden;
}

NSDictionary<NSString *, NSString *> *ApolloSearchOver18EnableParameters(void) {
    return @{ @"json": [NSString stringWithFormat:@"{\"%@\": true}", kApolloSearchOver18Preference] };
}

NSString *ApolloSearchOver18ResultSummary(NSString *method, NSString *path, id object) {
    static NSString *const kUnreadable = @"no readable answer";
    NSDictionary *answer = ApolloSearchOver18Dictionary(object);
    if ([path containsString:@"api/search_reddit_names"]) {
        NSArray *names = answer[@"names"];
        if (![names isKindOfClass:[NSArray class]]) return kUnreadable;
        return [NSString stringWithFormat:@"%lu names", (unsigned long)names.count];
    }
    if (!ApolloWebJSONRequestIsSearchRead(method, path)) return nil;
    NSArray *children = ApolloSearchOver18Dictionary(answer[@"data"])[@"children"];
    if (![children isKindOfClass:[NSArray class]]) return kUnreadable;
    NSUInteger adult = 0;
    for (id child in children) {
        NSDictionary *thing = ApolloSearchOver18Dictionary(ApolloSearchOver18Dictionary(child)[@"data"]);
        if (ApolloSearchOver18IsTrue(thing[@"over_18"]) || ApolloSearchOver18IsTrue(thing[@"over18"])) adult++;
    }
    return [NSString stringWithFormat:@"%lu results, %lu NSFW", (unsigned long)children.count, (unsigned long)adult];
}
