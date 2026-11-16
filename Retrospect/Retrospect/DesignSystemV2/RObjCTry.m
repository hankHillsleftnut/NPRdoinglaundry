#import "RObjCTry.h"

@implementation RObjCTry
+ (BOOL)tryBlock:(void (NS_NOESCAPE ^)(void))block {
    @try {
        block();
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}
@end
