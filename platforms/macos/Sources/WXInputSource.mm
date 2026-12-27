// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "WXInputSource.h"
#import <Carbon/Carbon.h>

NSString *const WXInputSourceRootID = @"im.wanxiang.ime.macos";
NSString *const WXInputSourceHansID = @"im.wanxiang.ime.macos.Hans";
NSString *const WXInputSourceHantID = @"im.wanxiang.ime.macos.Hant";

static TISInputSourceRef WXFindInputSource(NSString *sourceID) {
    CFArrayRef list = TISCreateInputSourceList((__bridge CFDictionaryRef)@{
        (__bridge NSString *)kTISPropertyInputSourceID: sourceID,
    }, true);
    if (!list) return nullptr;
    TISInputSourceRef found = CFArrayGetCount(list) > 0 ? (TISInputSourceRef)CFRetain(CFArrayGetValueAtIndex(list, 0)) : nullptr;
    CFRelease(list);
    return found;
}

@implementation WXInputSource

+ (BOOL)registerBundleAtURL:(NSURL *)bundleURL {
    OSStatus status = TISRegisterInputSource((__bridge CFURLRef)bundleURL);
    if (status != noErr) {
        NSLog(@"Wanxiang: TISRegisterInputSource(%@) failed: %d", bundleURL.path, (int)status);
    }
    return status == noErr;
}

+ (BOOL)enable {
    TISInputSourceRef source = WXFindInputSource(WXInputSourceHansID);
    if (!source) return NO;
    OSStatus status = TISEnableInputSource(source);
    CFRelease(source);
    return status == noErr;
}

+ (BOOL)select {
    [self enable];
    TISInputSourceRef source = WXFindInputSource(WXInputSourceHansID);
    if (!source) return NO;
    OSStatus status = TISSelectInputSource(source);
    CFRelease(source);
    return status == noErr;
}

+ (BOOL)disable {
    BOOL ok = YES;
    for (NSString *identifier in @[WXInputSourceHansID, WXInputSourceHantID]) {
        TISInputSourceRef source = WXFindInputSource(identifier);
        if (source) {
            ok = (TISDisableInputSource(source) == noErr) && ok;
            CFRelease(source);
        }
    }
    return ok;
}

+ (BOOL)isSelected {
    TISInputSourceRef current = TISCopyCurrentKeyboardInputSource();
    BOOL selected = NO;
    if (current) {
        CFStringRef sid = TISGetInputSourceProperty(current, kTISPropertyInputSourceID);
        if (sid) selected = [(__bridge NSString *)sid hasPrefix:WXInputSourceRootID];
        CFRelease(current);
    }
    return selected;
}

@end
