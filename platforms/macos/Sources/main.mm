// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <AppKit/AppKit.h>
#import <InputMethodKit/InputMethodKit.h>
#import "WXAppDelegate.h"
#import "WXInputSource.h"
#import "WXInputController.h"

static IMKServer *gIMKServer = nil;

static int RunCLI(NSArray<NSString *> *args) {
    NSString *bundlePath = @"/Library/Input Methods/Wanxiang.app";
    NSUInteger idx = [args indexOfObject:@"--app-path"];
    if (idx != NSNotFound && idx + 1 < args.count) bundlePath = args[idx + 1];

    NSURL *bundleURL = nil;
    for (NSString *arg in args) {
        if ([arg hasPrefix:@"file://"]) bundleURL = [NSURL URLWithString:arg];
    }
    if (!bundleURL) {
        NSBundle *selfBundle = NSBundle.mainBundle;
        bundleURL = selfBundle.bundleURL;
        if (![[NSFileManager defaultManager] fileExistsAtPath:[bundlePath stringByAppendingPathComponent:@"Contents/Info.plist"]]
            && [bundleURL.path hasSuffix:@".app"]) {
            // Prefer running bundle when not installed yet.
        } else if ([[NSFileManager defaultManager] fileExistsAtPath:[bundlePath stringByAppendingPathComponent:@"Contents/Info.plist"]]) {
            bundleURL = [NSURL fileURLWithPath:bundlePath isDirectory:YES];
        }
    }

    if ([args containsObject:@"--version"]) {
        NSString *ver = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"unknown";
        printf("%s\n", ver.UTF8String);
        return 0;
    }
    if ([args containsObject:@"--register-input-source"]) {
        BOOL ok = [WXInputSource registerBundleAtURL:bundleURL] && [WXInputSource enable];
        return ok ? 0 : 1;
    }
    if ([args containsObject:@"--enable-input-source"]) {
        [WXInputSource registerBundleAtURL:bundleURL];
        return [WXInputSource enable] ? 0 : 1;
    }
    if ([args containsObject:@"--select-input-source"]) {
        return [WXInputSource select] ? 0 : 1;
    }
    if ([args containsObject:@"--disable-input-source"]) {
        return [WXInputSource disable] ? 0 : 1;
    }
    if ([args containsObject:@"--quit"]) {
        NSString *bid = NSBundle.mainBundle.bundleIdentifier;
        BOOL found = NO;
        for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
            if ([app.bundleIdentifier isEqualToString:bid] && app.processIdentifier != NSProcessInfo.processInfo.processIdentifier) {
                found = [app terminate] || found;
            }
        }
        return found ? 0 : 0;
    }
    if ([args containsObject:@"--reload"]) {
        [[NSDistributedNotificationCenter defaultCenter] postNotificationName:@"im.wanxiang.ime.macos.reload"
                                                                       object:nil
                                                                     userInfo:nil
                                                          deliverImmediately:YES];
        return 0;
    }
    return -1; // normal app launch
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];
        NSMutableArray<NSString *> *args = [NSMutableArray array];
        for (int i = 1; i < argc; ++i) [args addObject:[NSString stringWithUTF8String:argv[i]]];

        int cli = RunCLI(args);
        if (cli >= 0) return cli;

        NSString *connName = [NSBundle.mainBundle objectForInfoDictionaryKey:@"InputMethodConnectionName"] ?: @"WanxiangIME_Connection";
        gIMKServer = [[IMKServer alloc] initWithName:connName
                                   controllerClass:NSStringFromClass(WXInputController.class)];
        if (!gIMKServer) {
            NSLog(@"Failed to create IMKServer with connection %@", connName);
            return 1;
        }
        WXAppDelegate *delegate = [[WXAppDelegate alloc] init];
        app.delegate = delegate;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app run];
    }
    return 0;
}
