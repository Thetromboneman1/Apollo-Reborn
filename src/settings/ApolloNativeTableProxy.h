// ApolloNativeTableProxy — the NSProxy a native-screen owner puts in front of
// one of Apollo's Eureka forms as the table's delegate and dataSource.
//
// Eureka indexes form[section][row] with no bounds guard, so a tweak-owned row
// must never reach it. The proxy answers capability questions exactly as the
// VC would and forwards everything else; a subclass overrides
// -forwardInvocation: to answer the calls for its own rows. One proxy, and so
// one remapper, per screen.
//
// Users:
//   - ApolloSettingsGeneralTable.xm: the General screen's row hide/inject map.
//   - ApolloNativeTableAppendSection(): one tweak-owned section appended after
//     a screen's native sections. It only appends, so native index paths never
//     change and native calls pass through untouched.

#import <UIKit/UIKit.h>

@interface ApolloNativeTableProxy : NSProxy {
@protected
    __weak UIViewController *_vc;
    __weak UITableView *_tableView;
}
// NSProxy has no -init; call this on +alloc.
- (instancetype)initWithVC:(UIViewController *)vc tableView:(UITableView *)tableView;
@end

// The section ApolloNativeTableAppendSection() appends. Rows are numbered from
// 0 inside the section. The donor is the screen's first native row (0, 0), for
// theming; it is nil when the form has no such row.
@protocol ApolloNativeTableSection <NSObject>
// Read when the section is installed and on every refresh.
- (BOOL)isVisible;
- (NSInteger)numberOfRows;
- (NSString *)headerTitle;
- (NSString *)footerTitle;
- (UITableViewCell *)cellForRow:(NSInteger)row donor:(UITableViewCell *)donor tableView:(UITableView *)tableView;
// NO: the row does not highlight and taps are ignored.
- (BOOL)canSelectRow:(NSInteger)row;
- (void)didSelectRow:(NSInteger)row viewController:(UIViewController *)vc;
@optional
// Called at the end of each refresh, to update cells in place.
- (void)sectionDidRefresh;
@end

#ifdef __cplusplus
extern "C" {
#endif

// Sets a zeroed return value (NO / 0 / nil) on inv.
void ApolloNativeTableZeroReturn(NSInvocation *inv);

// The Eureka table of vc (its `tableView` ivar, else the first UITableView in
// its view tree), or nil.
UITableView *ApolloNativeTableFind(UIViewController *vc);

// Appends section after the native sections of vc's table. Call it after the
// VC's own viewDidLoad (Eureka sets the table's delegate and dataSource there).
// The section header and footer are styled as the last native section's.
// Rows take the height of native row (0, 0). Returns NO, leaving the screen
// native, when vc has no table or already has a proxy.
BOOL ApolloNativeTableAppendSection(UIViewController *vc, id<ApolloNativeTableSection> section);

// Re-reads the section: reloads the table when its visibility changed, else
// inserts or deletes rows at the end of the section to match numberOfRows.
// Then calls sectionDidRefresh. No-op for a VC without an appended section.
void ApolloNativeTableRefreshAppendedSection(UIViewController *vc);

#ifdef __cplusplus
}
#endif
