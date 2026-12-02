// Show Hidden Posts settings: a section appended below Auto Hide on Apollo's
// Mark Read / Hiding Posts screen, a Eureka form. Eureka indexes
// form[section][row] without bounds checks, so a proxy (as in
// settings/ApolloSettingsGeneralTable.xm) answers every call for the appended
// section and passes native calls through unchanged.

#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#include <string.h>

#import "ApolloCommon.h"
#import "ApolloShowHiddenPosts.h"
#import "ApolloThemeRuntime.h"
#import "ApolloWebJSON.h"
#import "UserDefaultConstants.h"

enum {
    ApolloSHPRowShow = 0,
    ApolloSHPRowRemember,
    ApolloSHPRowReset,
};

static NSString *const kApolloSHPFooter =
    @"Posts you hid show up again in subreddit feeds. That includes posts hidden by Hide Read Posts, Auto Hide Read Posts and Reddit's \"hide posts I voted on\" options. Home, Popular, All and multireddits still hide them.\n\nA subreddit's ••• menu changes this for that subreddit. Remember Per Subreddit keeps that choice after Apollo quits.";

static BOOL ApolloSHPSelectorTakesSection(SEL sel) {
    const char *name = sel_getName(sel);
    size_t len = strlen(name);
    static const char *const suffixes[] = { "InSection:", "forSection:" };
    for (size_t i = 0; i < sizeof(suffixes) / sizeof(suffixes[0]); i++) {
        size_t n = strlen(suffixes[i]);
        if (len >= n && strcmp(name + len - n, suffixes[i]) == 0) return YES;
    }
    return NO;
}

static void ApolloSHPZeroReturn(NSInvocation *inv) {
    NSUInteger len = inv.methodSignature.methodReturnLength;
    if (len == 0) return;
    uint8_t zeros[256] = {0};
    if (len <= sizeof(zeros)) [inv setReturnValue:zeros];
}

static UISwitch *ApolloSHPFirstSwitch(UIView *view) {
    if ([view isKindOfClass:[UISwitch class]]) return (UISwitch *)view;
    for (UIView *sub in view.subviews) {
        UISwitch *found = ApolloSHPFirstSwitch(sub);
        if (found) return found;
    }
    return nil;
}

@interface ApolloSHPProxy : NSProxy {
    __weak UIViewController *_vc;
    __weak UITableView *_tableView;
    NSInteger _nativeSections;
    BOOL _showsSection;
    UITableViewCell *_cells[3];
}
+ (instancetype)proxyForVC:(UIViewController *)vc tableView:(UITableView *)tableView;
- (void)refresh;
@end

@implementation ApolloSHPProxy

+ (instancetype)proxyForVC:(UIViewController *)vc tableView:(UITableView *)tableView {
    ApolloSHPProxy *proxy = [self alloc];   // NSProxy has no -init
    proxy->_vc = vc;
    proxy->_tableView = tableView;
    proxy->_nativeSections = -1;
    // Reddit ignores show=all for API-key-free accounts.
    proxy->_showsSection = !ApolloWebJSONHasUsableSession();
    return proxy;
}

// The proxy answers capability questions exactly as the VC would.
- (BOOL)respondsToSelector:(SEL)sel {
    UIViewController *vc = _vc;
    return vc ? [vc respondsToSelector:sel] : NO;
}

- (BOOL)conformsToProtocol:(Protocol *)protocol {
    UIViewController *vc = _vc;
    return vc ? [vc conformsToProtocol:protocol] : NO;
}

- (BOOL)isKindOfClass:(Class)cls {
    UIViewController *vc = _vc;
    return vc ? [vc isKindOfClass:cls] : NO;
}

- (NSMethodSignature *)methodSignatureForSelector:(SEL)sel {
    UIViewController *vc = _vc;
    NSMethodSignature *sig = vc ? [vc methodSignatureForSelector:sel] : nil;
    return sig ?: [NSMethodSignature signatureWithObjCTypes:"v@:"];
}

- (NSInteger)rowCount {
    // Also this launch's choices: they win over the setting until Apollo quits.
    return ApolloShowHiddenHasChoices([NSUserDefaults standardUserDefaults]) ? 3 : 2;
}

// Shows or hides the section when the account changed, and adds or removes the
// Reset row when a ••• menu changed the choices.
- (void)refresh {
    UITableView *tv = _tableView;
    BOOL shows = !ApolloWebJSONHasUsableSession();
    if (shows != _showsSection) {
        _showsSection = shows;
        [tv reloadData];
        return;
    }
    if (!shows || _nativeSections < 0 || tv.numberOfSections <= _nativeSections) return;
    // Only the Reset row comes and goes.
    NSInteger shown = [tv numberOfRowsInSection:_nativeSections];
    NSInteger wanted = [self rowCount];
    NSArray<NSIndexPath *> *reset = @[ [NSIndexPath indexPathForRow:ApolloSHPRowReset inSection:_nativeSections] ];
    if (wanted > shown) {
        [tv insertRowsAtIndexPaths:reset withRowAnimation:UITableViewRowAnimationAutomatic];
    } else if (wanted < shown) {
        [tv deleteRowsAtIndexPaths:reset withRowAnimation:UITableViewRowAnimationAutomatic];
    }
    [self updateSwitches];
}

- (void)updateSwitches {
    ((UISwitch *)_cells[ApolloSHPRowShow].accessoryView).on = ApolloShowHiddenShowsInSubreddits();
    ((UISwitch *)_cells[ApolloSHPRowRemember].accessoryView).on = ApolloShowHiddenRemembersChoices();
}

// The screen's first native row ("Disable Marking Posts Read", a switch row),
// or nil when the form has no such row: Eureka would trap on form[0][0].
- (NSIndexPath *)donorPathForVC:(UIViewController *)vc {
    UITableView *tv = _tableView;
    if (!tv || _nativeSections <= 0) return nil;
    NSInteger rows = ((NSInteger (*)(id, SEL, UITableView *, NSInteger))objc_msgSend)(
        vc, @selector(tableView:numberOfRowsInSection:), tv, 0);
    return rows > 0 ? [NSIndexPath indexPathForRow:0 inSection:0] : nil;
}

- (UITableViewCell *)cellForRow:(NSInteger)row vc:(UIViewController *)vc {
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
        [self updateSwitches];
    }

    // Borrow the live theming of the screen's first native switch row.
    UITableView *tv = _tableView;
    NSIndexPath *donorPath = [self donorPathForVC:vc];
    UITableViewCell *donor = donorPath ? ((UITableViewCell *(*)(id, SEL, UITableView *, NSIndexPath *))objc_msgSend)(
        vc, @selector(tableView:cellForRowAtIndexPath:), tv, donorPath) : nil;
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

- (void)promptResetFromVC:(UIViewController *)vc {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Reset Subreddit Choices?"
                                                                   message:@"Every subreddit goes back to the Show Hidden Posts setting."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak ApolloSHPProxy *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:@"Reset" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        ApolloShowHiddenClearChoices([NSUserDefaults standardUserDefaults]);
        [weakSelf refresh];
    }]];
    [vc presentViewController:alert animated:YES completion:nil];
}

- (void)handleSection:(NSInvocation *)inv {
    SEL sel = inv.selector;
    if (sel == @selector(tableView:numberOfRowsInSection:)) {
        NSInteger n = [self rowCount];
        [inv setReturnValue:&n];
    } else if (sel == @selector(tableView:titleForHeaderInSection:) ||
               sel == @selector(tableView:titleForFooterInSection:)) {
        NSString *title = (sel == @selector(tableView:titleForHeaderInSection:)) ? @"Subreddit Feeds" : kApolloSHPFooter;
        [inv setReturnValue:&title];   // a constant string, no lifetime to pin
    } else if (sel == @selector(tableView:heightForHeaderInSection:) ||
               sel == @selector(tableView:heightForFooterInSection:) ||
               sel == @selector(tableView:estimatedHeightForHeaderInSection:) ||
               sel == @selector(tableView:estimatedHeightForFooterInSection:)) {
        CGFloat height = UITableViewAutomaticDimension;
        [inv setReturnValue:&height];
    } else if ((sel == @selector(tableView:willDisplayHeaderView:forSection:) ||
                sel == @selector(tableView:willDisplayFooterView:forSection:)) && _nativeSections > 0) {
        // Style it like the native Auto Hide section above, which also has a
        // header and a footer.
        NSInteger section = _nativeSections - 1;
        [inv setArgument:&section atIndex:4];
        UIViewController *vc = _vc;
        if (vc) [inv invokeWithTarget:vc];
    } else {
        ApolloSHPZeroReturn(inv);   // viewForHeader/Footer: nil, so UIKit uses the titles
    }
}

- (void)handleRow:(NSInteger)row invocation:(NSInvocation *)inv vc:(UIViewController *)vc {
    SEL sel = inv.selector;
    if (sel == @selector(tableView:cellForRowAtIndexPath:)) {
        UITableViewCell *cell = [self cellForRow:row vc:vc];
        [inv setReturnValue:&cell];   // kept alive by _cells
    } else if (sel == @selector(tableView:heightForRowAtIndexPath:) ||
               sel == @selector(tableView:estimatedHeightForRowAtIndexPath:)) {
        // Same height as the native switch rows.
        NSIndexPath *native = [self donorPathForVC:vc];
        if (native) {
            [inv setArgument:&native atIndex:3];
            [inv invokeWithTarget:vc];
        } else {
            CGFloat height = UITableViewAutomaticDimension;
            [inv setReturnValue:&height];
        }
    } else if (sel == @selector(tableView:shouldHighlightRowAtIndexPath:)) {
        BOOL highlight = (row == ApolloSHPRowReset);
        [inv setReturnValue:&highlight];
    } else if (sel == @selector(tableView:willSelectRowAtIndexPath:)) {
        __unsafe_unretained NSIndexPath *path = nil;
        [inv getArgument:&path atIndex:3];
        if (row != ApolloSHPRowReset) path = nil;
        [inv setReturnValue:&path];   // echoes the caller's own argument
    } else if (sel == @selector(tableView:didSelectRowAtIndexPath:)) {
        __unsafe_unretained NSIndexPath *path = nil;
        [inv getArgument:&path atIndex:3];
        [_tableView deselectRowAtIndexPath:path animated:YES];
        if (row == ApolloSHPRowReset) [self promptResetFromVC:vc];
    } else {
        ApolloSHPZeroReturn(inv);
    }
}

- (void)forwardInvocation:(NSInvocation *)inv {
    UIViewController *vc = _vc;
    if (!vc) {
        ApolloSHPZeroReturn(inv);
        return;
    }
    SEL sel = inv.selector;

    if (sel == @selector(numberOfSectionsInTableView:)) {
        [inv invokeWithTarget:vc];
        NSInteger n = 0;
        [inv getReturnValue:&n];
        _nativeSections = n;
        if (_showsSection) {
            n += 1;
            [inv setReturnValue:&n];
        }
        return;
    }

    // Anything past the native sections is ours, also while the section is
    // hidden: UIKit can still send end-of-display calls for it after a reload.
    if (_nativeSections >= 0) {
        NSMethodSignature *sig = inv.methodSignature;
        NSUInteger nargs = sig.numberOfArguments;
        if (ApolloSHPSelectorTakesSection(sel) && nargs > 2 &&
            strcmp([sig getArgumentTypeAtIndex:nargs - 1], @encode(NSInteger)) == 0) {
            NSInteger section = 0;
            [inv getArgument:&section atIndex:nargs - 1];
            if (section >= _nativeSections) {
                [self handleSection:inv];
                return;
            }
        }
        for (NSUInteger i = 2; i < nargs; i++) {
            if ([sig getArgumentTypeAtIndex:i][0] != '@') continue;
            __unsafe_unretained id arg = nil;
            [inv getArgument:&arg atIndex:i];
            if ([arg isKindOfClass:[NSIndexPath class]] && ((NSIndexPath *)arg).section >= _nativeSections) {
                [self handleRow:((NSIndexPath *)arg).row invocation:inv vc:vc];
                return;
            }
        }
    }

    [inv invokeWithTarget:vc];
}

@end

static const void *kApolloSHPProxyKey = &kApolloSHPProxyKey;

%hook _TtC6Apollo41SettingsMarkReadHidingPostsViewController

- (void)viewDidLoad {
    %orig;   // Eureka builds the form and claims the table's delegate/dataSource here
    UIViewController *vc = (UIViewController *)self;
    UITableView *tv = nil;
    Ivar ivar = class_getInstanceVariable(object_getClass(vc), "tableView");
    if (ivar) tv = object_getIvar(vc, ivar);
    if (![tv isKindOfClass:[UITableView class]]) {
        ApolloLog(@"[ShowHiddenPosts] no table on Mark Read / Hiding Posts; leaving it native");
        return;
    }
    ApolloSHPProxy *proxy = [ApolloSHPProxy proxyForVC:vc tableView:tv];
    objc_setAssociatedObject(vc, kApolloSHPProxyKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    tv.delegate = (id<UITableViewDelegate>)proxy;
    tv.dataSource = (id<UITableViewDataSource>)proxy;
    [tv reloadData];
    ApolloLog(@"[ShowHiddenPosts] settings section installed on Mark Read / Hiding Posts");
}

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    [(ApolloSHPProxy *)objc_getAssociatedObject(self, kApolloSHPProxyKey) refresh];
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
