// Show Hidden Posts settings: a section appended below Auto Hide on Apollo's
// Mark Read / Hiding Posts screen, a Eureka form.
// ApolloNativeTableAppendSection() (settings/ApolloNativeTableProxy.h) answers
// every call for the section and passes native calls through unchanged.

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

#import "ApolloCommon.h"
#import "ApolloShowHiddenPosts.h"
#import "ApolloThemeRuntime.h"
#import "ApolloWebJSON.h"
#import "UserDefaultConstants.h"
#import "settings/ApolloNativeTableProxy.h"

enum {
    ApolloSHPRowShow = 0,
    ApolloSHPRowRemember,
    ApolloSHPRowReset,
};

static NSString *const kApolloSHPFooter =
    @"Posts you hid show up again in subreddit feeds. That includes posts hidden by Hide Read Posts, Auto Hide Read Posts and Reddit's “hide posts I voted on” options. Home, Popular, All and multireddits still hide them.\n\nA subreddit's ••• menu changes this for that subreddit. Remember Per Subreddit keeps that choice after Apollo quits.";

static UISwitch *ApolloSHPFirstSwitch(UIView *view) {
    if ([view isKindOfClass:[UISwitch class]]) return (UISwitch *)view;
    for (UIView *sub in view.subviews) {
        UISwitch *found = ApolloSHPFirstSwitch(sub);
        if (found) return found;
    }
    return nil;
}

@interface ApolloSHPSection : NSObject <ApolloNativeTableSection> {
    UITableViewCell *_cells[3];
}
@end

@implementation ApolloSHPSection

// Reddit ignores show=all for API-key-free accounts.
- (BOOL)isVisible {
    return !ApolloWebJSONHasUsableSession();
}

- (NSInteger)numberOfRows {
    // Also this launch's choices: they win over the setting until Apollo quits.
    return ApolloShowHiddenHasChoices([NSUserDefaults standardUserDefaults]) ? 3 : 2;
}

- (NSString *)headerTitle {
    return @"Subreddit Feeds";
}

- (NSString *)footerTitle {
    return kApolloSHPFooter;
}

// A ••• menu may have changed the choices while another screen was on top.
- (void)sectionDidRefresh {
    ((UISwitch *)_cells[ApolloSHPRowShow].accessoryView).on = ApolloShowHiddenShowsInSubreddits();
    ((UISwitch *)_cells[ApolloSHPRowRemember].accessoryView).on = ApolloShowHiddenRemembersChoices();
}

- (UITableViewCell *)cellForRow:(NSInteger)row donor:(UITableViewCell *)donor tableView:(UITableView *)tv {
    if (row < ApolloSHPRowShow || row > ApolloSHPRowReset) return nil;
    UITableViewCell *cell = _cells[row];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.textLabel.numberOfLines = 0;
        if (row == ApolloSHPRowReset) {
            cell.textLabel.text = @"Reset Subreddit Choices";
        } else {
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UISwitch *toggle = [[UISwitch alloc] init];
            if (row == ApolloSHPRowShow) {
                cell.textLabel.text = @"Show Hidden Posts";
                [toggle addAction:[UIAction actionWithHandler:^(UIAction *action) {
                    BOOL on = ((UISwitch *)action.sender).isOn;
                    ApolloShowHiddenSetShowsInSubreddits(on);
                    [[NSUserDefaults standardUserDefaults] setBool:on forKey:UDKeyShowHiddenPostsInSubreddits];
                }] forControlEvents:UIControlEventValueChanged];
            } else {
                cell.textLabel.text = @"Remember Per Subreddit";
                [toggle addAction:[UIAction actionWithHandler:^(UIAction *action) {
                    BOOL on = ((UISwitch *)action.sender).isOn;
                    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
                    [defaults setBool:on forKey:UDKeyShowHiddenPostsRememberPerSubreddit];
                    ApolloShowHiddenSetRemembersChoices(on, defaults);
                }] forControlEvents:UIControlEventValueChanged];
            }
            toggle.accessibilityLabel = cell.textLabel.text;
            cell.accessoryView = toggle;
        }
        _cells[row] = cell;
        [self sectionDidRefresh];
    }

    // Borrow the live theming of the screen's first native switch row.
    if (donor) {
        cell.backgroundColor = donor.backgroundColor;
        cell.textLabel.font = donor.textLabel.font;
        cell.textLabel.textColor = donor.textLabel.textColor;
        UISwitch *donorSwitch = ApolloSHPFirstSwitch(donor);
        if (donorSwitch && [cell.accessoryView isKindOfClass:[UISwitch class]]) {
            ((UISwitch *)cell.accessoryView).onTintColor = donorSwitch.onTintColor;
        }
    }
    if (row == ApolloSHPRowReset) {
        cell.textLabel.textColor = ApolloThemeAccentColor() ?: tv.tintColor ?: [UIColor systemBlueColor];
    }
    return cell;
}

- (BOOL)canSelectRow:(NSInteger)row {
    return row == ApolloSHPRowReset;
}

- (void)didSelectRow:(__unused NSInteger)row viewController:(UIViewController *)vc {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Reset Subreddit Choices?"
                                                                   message:@"Every subreddit goes back to the Show Hidden Posts setting."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIViewController *weakVC = vc;
    [alert addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        ApolloShowHiddenClearChoices([NSUserDefaults standardUserDefaults]);
        ApolloNativeTableRefreshAppendedSection(weakVC);
    }]];
    [vc presentViewController:alert animated:YES completion:nil];
}

@end

%hook _TtC6Apollo41SettingsMarkReadHidingPostsViewController

- (void)viewDidLoad {
    %orig;   // Eureka builds the form and claims the table's delegate/dataSource here
    UIViewController *vc = (UIViewController *)self;
    if (!ApolloNativeTableAppendSection(vc, [ApolloSHPSection new])) {
        ApolloLog(@"[ShowHiddenPosts] no table on Mark Read / Hiding Posts; leaving it native");
        return;
    }
    ApolloLog(@"[ShowHiddenPosts] settings section installed on Mark Read / Hiding Posts");
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    ApolloNativeTableRefreshAppendedSection((UIViewController *)self);
}

%end

%ctor {
    Class cls = objc_getClass("_TtC6Apollo41SettingsMarkReadHidingPostsViewController");
    if (!cls) {
        ApolloLog(@"[ShowHiddenPosts] Mark Read / Hiding Posts screen not found; settings not shown");
        return;
    }
    %init(_TtC6Apollo41SettingsMarkReadHidingPostsViewController = cls);
}
