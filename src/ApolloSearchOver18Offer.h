#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

#ifdef __cplusplus
extern "C" {
#endif

// Called when the Search tab appears. Once per API-key account and launch, reads
// the account's 18+ settings (ApolloSearchOver18.h) and, when Reddit shows it
// 18+ content but leaves NSFW out of its searches, offers to turn that setting
// on. The account is changed only on a tap of Turn On; Not Now is remembered for
// that account. Main thread only.
void ApolloSearchOver18OfferIfHidden(UIViewController *searchController);

#ifdef __cplusplus
}
#endif

NS_ASSUME_NONNULL_END
