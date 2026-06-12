//
//  LumaExceptionCatcher.h
//  Luma
//
//  Minimal Objective-C exception trap for framework calls that throw
//  NSException (uncatchable from Swift). Used to harden
//  PHPhotoLibrary.localIdentifierMappings/cloudIdentifierMappings, which
//  raise NSInvalidArgumentException ("key cannot be nil") when handed
//  malformed identifier strings instead of returning .failure mappings.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface LumaExceptionCatcher : NSObject

/// Runs `block`, returning the NSException it raised, or nil on success.
+ (nullable NSException *)catchException:(void (NS_NOESCAPE ^)(void))block;

@end

NS_ASSUME_NONNULL_END
