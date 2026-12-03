// See ApolloNativeTableProxy.h.

#import "ApolloNativeTableProxy.h"

#import <objc/message.h>
#import <objc/runtime.h>
#include <string.h>

void ApolloNativeTableZeroReturn(NSInvocation *inv) {
    NSUInteger len = inv.methodSignature.methodReturnLength;
    if (len == 0) return;
    uint8_t zeros[256] = {0};
    if (len <= sizeof(zeros)) [inv setReturnValue:zeros];
}

UITableView *ApolloNativeTableFind(UIViewController *vc) {
    if (!vc) return nil;
    // Eureka stores the table in a `tableView` ivar; subview walk as fallback
    // (same pattern as ApolloSettings.xm's About injection).
    Class cls = object_getClass(vc);
    while (cls) {
        Ivar iv = class_getInstanceVariable(cls, "tableView");
        if (iv) {
            id tv = object_getIvar(vc, iv);
            if ([tv isKindOfClass:[UITableView class]]) return (UITableView *)tv;
            break;
        }
        cls = class_getSuperclass(cls);
    }
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:vc.view];
    while (stack.count) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        if ([v isKindOfClass:[UITableView class]]) return (UITableView *)v;
        for (UIView *sub in v.subviews) [stack addObject:sub];
    }
    return nil;
}

// MARK: - base proxy

@implementation ApolloNativeTableProxy

- (instancetype)initWithVC:(UIViewController *)vc tableView:(UITableView *)tableView {
    _vc = vc;
    _tableView = tableView;
    return self;
}

// The proxy answers capability questions exactly as the VC would, so UIKit's
// delegate-flag caching sees the native response surface.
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

- (void)forwardInvocation:(NSInvocation *)inv {
    UIViewController *vc = _vc;
    if (vc) [inv invokeWithTarget:vc];
    else ApolloNativeTableZeroReturn(inv);
}

@end

// MARK: - appended section

static BOOL ApolloNTSelectorTakesSection(SEL sel) {
    const char *name = sel_getName(sel);
    size_t len = strlen(name);
    static const char *const suffixes[] = { "InSection:", "forSection:" };
    for (size_t i = 0; i < sizeof(suffixes) / sizeof(suffixes[0]); i++) {
        size_t n = strlen(suffixes[i]);
        if (len >= n && strcmp(name + len - n, suffixes[i]) == 0) return YES;
    }
    return NO;
}

@interface ApolloNTAppendProxy : ApolloNativeTableProxy {
    id<ApolloNativeTableSection> _section;
    NSInteger _nativeSections;   // -1 until the table asks
    BOOL _showsSection;
}
- (void)refresh;
@end

@implementation ApolloNTAppendProxy

- (instancetype)initWithVC:(UIViewController *)vc tableView:(UITableView *)tableView
                   section:(id<ApolloNativeTableSection>)section {
    self = [super initWithVC:vc tableView:tableView];
    _section = section;
    _nativeSections = -1;
    _showsSection = [section isVisible];
    return self;
}

- (void)refresh {
    UITableView *tv = _tableView;
    BOOL shows = [_section isVisible];
    if (shows != _showsSection) {
        _showsSection = shows;
        [tv reloadData];
    } else if (shows && _nativeSections >= 0 && tv.numberOfSections > _nativeSections) {
        NSInteger shown = [tv numberOfRowsInSection:_nativeSections];
        NSInteger wanted = [_section numberOfRows];
        NSMutableArray<NSIndexPath *> *paths = [NSMutableArray array];
        for (NSInteger row = MIN(shown, wanted); row < MAX(shown, wanted); row++) {
            [paths addObject:[NSIndexPath indexPathForRow:row inSection:_nativeSections]];
        }
        if (wanted > shown) {
            [tv insertRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationAutomatic];
        } else if (wanted < shown) {
            [tv deleteRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationAutomatic];
        }
    }
    if ([_section respondsToSelector:@selector(sectionDidRefresh)]) [_section sectionDidRefresh];
}

// Native row (0, 0), or nil when the form has no such row: Eureka would trap
// on form[0][0].
- (NSIndexPath *)donorPathForVC:(UIViewController *)vc {
    UITableView *tv = _tableView;
    if (!tv || _nativeSections <= 0) return nil;
    NSInteger rows = ((NSInteger (*)(id, SEL, UITableView *, NSInteger))objc_msgSend)(
        vc, @selector(tableView:numberOfRowsInSection:), tv, 0);
    return rows > 0 ? [NSIndexPath indexPathForRow:0 inSection:0] : nil;
}

- (void)handleSection:(NSInvocation *)inv vc:(UIViewController *)vc {
    SEL sel = inv.selector;
    if (sel == @selector(tableView:numberOfRowsInSection:)) {
        NSInteger n = [_section numberOfRows];
        [inv setReturnValue:&n];
    } else if (sel == @selector(tableView:titleForHeaderInSection:) ||
               sel == @selector(tableView:titleForFooterInSection:)) {
        NSString *title = (sel == @selector(tableView:titleForHeaderInSection:)) ? [_section headerTitle] : [_section footerTitle];
        // setReturnValue: does not retain; pin the title to the pool.
        if (title) CFAutorelease(CFBridgingRetain(title));
        [inv setReturnValue:&title];
    } else if (sel == @selector(tableView:heightForHeaderInSection:) ||
               sel == @selector(tableView:heightForFooterInSection:) ||
               sel == @selector(tableView:estimatedHeightForHeaderInSection:) ||
               sel == @selector(tableView:estimatedHeightForFooterInSection:)) {
        CGFloat height = UITableViewAutomaticDimension;
        [inv setReturnValue:&height];
    } else if ((sel == @selector(tableView:willDisplayHeaderView:forSection:) ||
                sel == @selector(tableView:willDisplayFooterView:forSection:)) && _nativeSections > 0) {
        // Style the header and footer like the last native section's.
        NSInteger section = _nativeSections - 1;
        [inv setArgument:&section atIndex:4];
        [inv invokeWithTarget:vc];
    } else {
        ApolloNativeTableZeroReturn(inv);   // viewForHeader/Footer: nil, so UIKit uses the titles
    }
}

- (void)handleRow:(NSInteger)row invocation:(NSInvocation *)inv vc:(UIViewController *)vc {
    SEL sel = inv.selector;
    if (sel == @selector(tableView:cellForRowAtIndexPath:)) {
        UITableView *tv = _tableView;
        NSIndexPath *donorPath = [self donorPathForVC:vc];
        UITableViewCell *donor = donorPath ? ((UITableViewCell *(*)(id, SEL, UITableView *, NSIndexPath *))objc_msgSend)(
            vc, @selector(tableView:cellForRowAtIndexPath:), tv, donorPath) : nil;
        UITableViewCell *cell = [_section cellForRow:row donor:donor tableView:tv];
        if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        // setReturnValue: does not retain; pin the cell to the pool.
        CFAutorelease(CFBridgingRetain(cell));
        [inv setReturnValue:&cell];
    } else if (sel == @selector(tableView:heightForRowAtIndexPath:) ||
               sel == @selector(tableView:estimatedHeightForRowAtIndexPath:)) {
        NSIndexPath *native = [self donorPathForVC:vc];
        if (native) {
            [inv setArgument:&native atIndex:3];
            [inv invokeWithTarget:vc];
        } else {
            CGFloat height = UITableViewAutomaticDimension;
            [inv setReturnValue:&height];
        }
    } else if (sel == @selector(tableView:shouldHighlightRowAtIndexPath:)) {
        BOOL highlight = [_section canSelectRow:row];
        [inv setReturnValue:&highlight];
    } else if (sel == @selector(tableView:willSelectRowAtIndexPath:)) {
        __unsafe_unretained NSIndexPath *path = nil;
        [inv getArgument:&path atIndex:3];
        if (![_section canSelectRow:row]) path = nil;
        [inv setReturnValue:&path];   // echoes the caller's own argument
    } else if (sel == @selector(tableView:didSelectRowAtIndexPath:)) {
        __unsafe_unretained NSIndexPath *path = nil;
        [inv getArgument:&path atIndex:3];
        [_tableView deselectRowAtIndexPath:path animated:YES];
        if ([_section canSelectRow:row]) [_section didSelectRow:row viewController:vc];
    } else {
        ApolloNativeTableZeroReturn(inv);
    }
}

- (void)forwardInvocation:(NSInvocation *)inv {
    UIViewController *vc = _vc;
    if (!vc) {
        ApolloNativeTableZeroReturn(inv);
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
        if (ApolloNTSelectorTakesSection(sel) && nargs > 2 &&
            strcmp([sig getArgumentTypeAtIndex:nargs - 1], @encode(NSInteger)) == 0) {
            NSInteger section = 0;
            [inv getArgument:&section atIndex:nargs - 1];
            if (section >= _nativeSections) {
                [self handleSection:inv vc:vc];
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

static const void *kApolloNTAppendProxyKey = &kApolloNTAppendProxyKey;

BOOL ApolloNativeTableAppendSection(UIViewController *vc, id<ApolloNativeTableSection> section) {
    if (!vc || !section || objc_getAssociatedObject(vc, kApolloNTAppendProxyKey)) return NO;
    UITableView *tv = ApolloNativeTableFind(vc);
    if (!tv) return NO;
    ApolloNTAppendProxy *proxy = [[ApolloNTAppendProxy alloc] initWithVC:vc tableView:tv section:section];
    objc_setAssociatedObject(vc, kApolloNTAppendProxyKey, proxy, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    tv.delegate = (id<UITableViewDelegate>)proxy;
    tv.dataSource = (id<UITableViewDataSource>)proxy;
    [tv reloadData];
    return YES;
}

void ApolloNativeTableRefreshAppendedSection(UIViewController *vc) {
    if (!vc) return;
    [(ApolloNTAppendProxy *)objc_getAssociatedObject(vc, kApolloNTAppendProxyKey) refresh];
}
