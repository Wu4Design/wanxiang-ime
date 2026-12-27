// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <Foundation/Foundation.h>

FOUNDATION_EXPORT NSString *const WXInputSourceRootID;     // im.wanxiang.ime.macos
FOUNDATION_EXPORT NSString *const WXInputSourceHansID;     // ...Hans
FOUNDATION_EXPORT NSString *const WXInputSourceHantID;     // ...Hant

@interface WXInputSource : NSObject

+ (BOOL)registerBundleAtURL:(NSURL *)bundleURL;
+ (BOOL)enable;
+ (BOOL)select;
+ (BOOL)disable;
+ (BOOL)isSelected;

@end
