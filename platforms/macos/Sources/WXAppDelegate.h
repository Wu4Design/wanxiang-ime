// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <AppKit/AppKit.h>

extern NSString *const WXSelectSchemaNotification;
extern NSString *const WXToggleASCIINotification;
extern NSString *const WXReloadSettingsNotification;

@interface WXAppDelegate : NSObject <NSApplicationDelegate, NSMenuDelegate>

@property (nonatomic, readonly, copy) NSString *userDataDirectory;
@property (nonatomic, readonly, copy) NSString *sharedDataDirectory;

- (void)redeploy:(id)sender;
- (void)downloadModel:(id)sender;
- (void)openUserDirectory:(id)sender;
- (void)registerInputMethod:(id)sender;
- (void)showSettings:(id)sender;

@end
