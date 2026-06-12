//
//  LumaExceptionCatcher.m
//  Luma
//

#import "LumaExceptionCatcher.h"

@implementation LumaExceptionCatcher

+ (nullable NSException *)catchException:(void (NS_NOESCAPE ^)(void))block {
    @try {
        block();
        return nil;
    } @catch (NSException *exception) {
        return exception;
    }
}

@end
