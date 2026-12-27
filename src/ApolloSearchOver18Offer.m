#import "ApolloSearchOver18Offer.h"

#import "ApolloAccountCredentials.h"
#import "ApolloCommon.h"
#import "ApolloSearchOver18.h"
#import "ApolloToast.h"
#import "ApolloWebSessionStore.h"

static NSString *const kApolloSearchOver18DeclinedKey = @"ApolloSearchNSFWOfferDeclinedAccounts";
static NSString *const kApolloSearchOver18PrefsPath = @"api/v1/me/prefs";

typedef void (^ApolloSearchOver18Completion)(NSHTTPURLResponse *response, id object, NSError *error);

// RedditKit's request method, which Apollo's own preference calls go through.
@protocol ApolloSearchOver18Client <NSObject>
- (id)taskWithMethod:(NSString *)method path:(NSString *)path parameters:(id)parameters
          completion:(ApolloSearchOver18Completion)completion;
@end

static NSString *ApolloSearchOver18Username(id client) {
    id name = nil;
    @try { name = [client valueForKeyPath:@"currentUser.username"]; }
    @catch (__unused NSException *e) { name = nil; }
    return [name isKindOfClass:[NSString class]] && [name length] > 0 ? [name lowercaseString] : nil;
}

static NSArray<NSString *> *ApolloSearchOver18Declined(void) {
    return [[NSUserDefaults standardUserDefaults] stringArrayForKey:kApolloSearchOver18DeclinedKey] ?: @[];
}

static void ApolloSearchOver18TurnOn(id<ApolloSearchOver18Client> client) {
    [client taskWithMethod:@"PATCH" path:kApolloSearchOver18PrefsPath parameters:ApolloSearchOver18EnableParameters()
                completion:^(NSHTTPURLResponse *response, id object, NSError *error) {
        // Reddit answers a change with the settings as they are now.
        ApolloSearchOver18State state = ApolloSearchOver18StateFromPrefs(object);
        ApolloLog(@"[SearchOver18] turn on: HTTP %ld, state %ld, error %@", (long)response.statusCode, (long)state, error.localizedDescription);
        if (!error && state == ApolloSearchOver18StateShown) {
            ApolloShowToastWithStyle(@"NSFW Search Results On", @"Search again to see them.", ApolloToastStyleSuccess, nil);
        } else {
            ApolloShowToastWithStyle(@"Couldn't Change the Reddit Setting", error.localizedDescription ?: @"Reddit didn't save the change.",
                                     ApolloToastStyleError, nil);
        }
    }];
}

static void ApolloSearchOver18Present(UIViewController *controller, id<ApolloSearchOver18Client> client, NSString *username) {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Show NSFW in Search?"
                         message:@"Your Reddit account shows NSFW content but leaves it out of search results. Apollo can turn on that Reddit account setting for you."
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Not Now" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
        NSArray *declined = ApolloSearchOver18Declined();
        if (![declined containsObject:username]) {
            [[NSUserDefaults standardUserDefaults] setObject:[declined arrayByAddingObject:username] forKey:kApolloSearchOver18DeclinedKey];
        }
    }]];
    UIAlertAction *turnOn = [UIAlertAction actionWithTitle:@"Turn On" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        ApolloSearchOver18TurnOn(client);
    }];
    [alert addAction:turnOn];
    alert.preferredAction = turnOn;
    [controller presentViewController:alert animated:YES completion:nil];
}

void ApolloSearchOver18OfferIfHidden(UIViewController *searchController) {
    static NSMutableSet<NSString *> *checked;
    if (!checked) checked = [NSMutableSet set];
    id client = ApolloActiveAccountClient();
    NSString *username = ApolloSearchOver18Username(client);
    if (!username || [checked containsObject:username] || ApolloWebSessionFor(username)) return;
    if (![client respondsToSelector:@selector(taskWithMethod:path:parameters:completion:)]) return;
    [checked addObject:username];
    __weak UIViewController *weakController = searchController;
    [(id<ApolloSearchOver18Client>)client taskWithMethod:@"GET" path:@"api/v1/me/prefs.json" parameters:nil
                                              completion:^(NSHTTPURLResponse *response, id object, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            ApolloSearchOver18State state = ApolloSearchOver18StateFromPrefs(object);
            NSDictionary *prefs = [object isKindOfClass:[NSDictionary class]] ? object : nil;
            ApolloLog(@"[SearchOver18] account settings: HTTP %ld, over_18=%@, search_include_over_18=%@, error %@", (long)response.statusCode,
                      prefs[@"over_18"], prefs[@"search_include_over_18"], error.localizedDescription);
            // No answer: ask again the next time the Search tab appears.
            if (state == ApolloSearchOver18StateUnknown && !prefs) [checked removeObject:username];
            if (state != ApolloSearchOver18StateHidden || [ApolloSearchOver18Declined() containsObject:username]) return;
            UIViewController *controller = weakController;
            if (!controller.viewIfLoaded.window || controller.presentedViewController || ApolloActiveAccountClient() != client) {
                // Left the tab or switched accounts meanwhile: offer next time.
                [checked removeObject:username];
                return;
            }
            ApolloSearchOver18Present(controller, client, username);
        });
    }];
}
