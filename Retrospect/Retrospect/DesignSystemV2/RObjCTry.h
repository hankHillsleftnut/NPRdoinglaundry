#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Contains Objective-C exceptions from optional system-material KVC access.
@interface RObjCTry : NSObject
+ (BOOL)tryBlock:(void (NS_NOESCAPE ^)(void))block NS_SWIFT_NAME(tryBlock(_:));
@end

NS_ASSUME_NONNULL_END
