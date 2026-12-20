// Linux shim: CoreGraphics geometry on top of GNUstep's NSGeometry.
#pragma once
#ifdef __OBJC__
#import <Foundation/NSGeometry.h>
typedef double CGFloat;
typedef NSPoint CGPoint;
typedef NSSize CGSize;
typedef NSRect CGRect;
#define CGPointMake NSMakePoint
#define CGSizeMake NSMakeSize
#define CGRectMake NSMakeRect
#define CGRectZero NSZeroRect
#define CGPointZero NSZeroPoint
#define CGSizeZero NSZeroSize
#define CGRectGetMinX NSMinX
#define CGRectGetMinY NSMinY
#define CGRectGetMaxX NSMaxX
#define CGRectGetMaxY NSMaxY
#define CGRectGetMidX NSMidX
#define CGRectGetMidY NSMidY
#define CGRectGetWidth NSWidth
#define CGRectGetHeight NSHeight
#define CGRectEqualToRect NSEqualRects
#define CGSizeEqualToSize NSEqualSizes
#define CGPointEqualToPoint NSEqualPoints
#define CGRectContainsPoint(r, p) NSPointInRect(p, r)
#define CGRectIntersectsRect NSIntersectsRect
#define CGRectIntersection NSIntersectionRect
#define CGRectUnion NSUnionRect
#define CGRectIsEmpty NSIsEmptyRect
#define CGRectInset NSInsetRect
#define CGRectOffset NSOffsetRect
#endif
