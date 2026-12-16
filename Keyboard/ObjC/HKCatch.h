#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs `block` and returns the Objective-C exception it raised, or nil. Swift can't catch these itself,
/// and an uncaught one ends the keyboard, so every Apple audio and speech call in the keyboard goes through here.
FOUNDATION_EXPORT NSException * _Nullable HKCatchException(NS_NOESCAPE void (^block)(void));

NS_ASSUME_NONNULL_END
