#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Names the Objective-C method behind each return address of a crash, from UIKit and WebKit, which iOS
/// leaves unnamed in a keyboard's stack. One line per frame, like "4  UIKitCore  -[UIApplication foo] + 40".
FOUNDATION_EXPORT NSArray<NSString *> *HKNameFrames(NSArray<NSNumber *> *addresses);

/// The UIKit method that called iOS's "not available in this kind of extension" check in this stack, as
/// "Class|selector|meta", or nil if it isn't an Objective-C method that can be patched.
FOUNDATION_EXPORT NSString * _Nullable HKBlockedCaller(NSArray<NSNumber *> *addresses);

/// Replaces each "Class|selector|meta" method with one that does nothing and returns zero or nil, in this
/// keyboard process only. Returns the methods it patched, as "-[Class selector]".
FOUNDATION_EXPORT NSArray<NSString *> *HKPatchMethods(NSArray<NSString *> *methods);

NS_ASSUME_NONNULL_END
