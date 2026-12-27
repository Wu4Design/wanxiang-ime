// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "WXAppDelegate.h"
#import "WXInputSource.h"
#import "WXRimeEngine.h"
#import "WXModelDownloader.h"
#import "WXSettingsWindowController.h"

NSString *const WXSelectSchemaNotification = @"WXSelectSchemaNotification";
NSString *const WXToggleASCIINotification = @"WXToggleASCIINotification";
NSString *const WXReloadSettingsNotification = @"WXReloadSettingsNotification";
static NSString *const WXDistributedReloadName = @"im.wanxiang.ime.macos.reload";

@implementation WXAppDelegate {
    NSStatusItem *_statusItem;
    NSMenu *_statusMenu;
    WXSettingsWindowController *_settingsWindow;
    WXModelDownloader *_modelDownloader;
    BOOL _deploying;
}

- (NSString *)userDataDirectory {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/WanxiangIME/Rime"];
}

- (NSString *)sharedDataDirectory {
    NSString *res = NSBundle.mainBundle.resourceURL.path;
    return [res stringByAppendingPathComponent:@"rime-data"];
}

- (NSString *)logDirectory {
    return [NSTemporaryDirectory() stringByAppendingPathComponent:@"rime.wanxiang-ime"];
}

- (NSString *)appVersion {
    return [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0.1.36";
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    NSApplication.sharedApplication.activationPolicy = NSApplicationActivationPolicyAccessory;

    NSError *err = nil;
    WXRimeEngine *engine = WXRimeEngine.sharedEngine;
    BOOL ok = [engine setupWithSharedDataDir:[self sharedDataDirectory]
                                userDataDir:[self userDataDirectory]
                                    logDir:[self logDirectory]
                       distributionCodeName:@"wanxiang-ime-macos"
                                  version:[self appVersion]
                                    error:&err] &&
              [engine initializeEngine:&err];
    if (!ok) {
        NSLog(@"Wanxiang macOS engine init failed: %@", err);
    }

    // Register from current bundle location (works both in /Library/Input Methods and local build products).
    [WXInputSource registerBundleAtURL:NSBundle.mainBundle.bundleURL];

    [self createStatusItem];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onRimeMessage:)
                                                 name:WXRimeEngineMessageNotification
                                               object:nil];
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(onExternalReload:)
                                                            name:WXDistributedReloadName
                                                          object:nil];

    [self runDeploymentFullCheck:NO];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flag {
    (void)sender; (void)flag;
    [self showSettings:nil];
    return YES;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    [WXRimeEngine.sharedEngine finalizeEngine];
}

- (void)createStatusItem {
    _statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    _statusItem.button.title = @"万";
    _statusItem.button.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    _statusMenu = [[NSMenu alloc] initWithTitle:@"万象拼音"];
    _statusMenu.delegate = self;
    _statusItem.menu = _statusMenu;
}

- (void)menuNeedsUpdate:(NSMenu *)menu {
    [self rebuildMenu:menu];
}

- (void)rebuildMenu:(NSMenu *)menu {
    [menu removeAllItems];

    if (_deploying) {
        NSMenuItem *busy = [[NSMenuItem alloc] initWithTitle:@"正在部署万象词库…" action:nil keyEquivalent:@""];
        busy.enabled = NO;
        [menu addItem:busy];
        [menu addItem:NSMenuItem.separatorItem];
    }

    NSArray<WXSchemaItem *> *schemas = [WXRimeEngine.sharedEngine schemaList];
    if (schemas.count) {
        NSMenuItem *schemaParent = [[NSMenuItem alloc] initWithTitle:@"输入方案" action:nil keyEquivalent:@""];
        NSMenu *sub = [[NSMenu alloc] initWithTitle:@"输入方案"];
        for (WXSchemaItem *s in schemas) {
            NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:s.name
                                                         action:@selector(chooseSchema:)
                                                  keyEquivalent:@""];
            item.target = self;
            item.representedObject = s.schemaId;
            [sub addItem:item];
        }
        schemaParent.submenu = sub;
        [menu addItem:schemaParent];
    }

    NSMenuItem *ascii = [[NSMenuItem alloc] initWithTitle:@"切换中英文（Shift）" action:@selector(toggleASCII:) keyEquivalent:@""];
    ascii.target = self;
    [menu addItem:ascii];
    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *deploy = [[NSMenuItem alloc] initWithTitle:@"重新部署" action:@selector(redeploy:) keyEquivalent:@""];
    deploy.target = self;
    deploy.enabled = !_deploying;
    [menu addItem:deploy];

    NSMenuItem *sync = [[NSMenuItem alloc] initWithTitle:@"同步用户数据" action:@selector(syncData:) keyEquivalent:@""];
    sync.target = self;
    [menu addItem:sync];

    NSMenuItem *model = [[NSMenuItem alloc] initWithTitle:@"下载语言模型（约 288MB）" action:@selector(downloadModel:) keyEquivalent:@""];
    model.target = self;
    [menu addItem:model];

    NSMenuItem *openDir = [[NSMenuItem alloc] initWithTitle:@"打开用户配置目录" action:@selector(openUserDirectory:) keyEquivalent:@""];
    openDir.target = self;
    [menu addItem:openDir];

    NSMenuItem *settings = [[NSMenuItem alloc] initWithTitle:@"偏好设置…" action:@selector(showSettings:) keyEquivalent:@","];
    settings.target = self;
    [menu addItem:settings];

    NSMenuItem *reg = [[NSMenuItem alloc] initWithTitle:@"注册并启用输入法" action:@selector(registerInputMethod:) keyEquivalent:@""];
    reg.target = self;
    [menu addItem:reg];

    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"退出万象拼音后台" action:@selector(quitApp:) keyEquivalent:@"q"];
    quit.target = self;
    [menu addItem:quit];
}

- (void)onRimeMessage:(NSNotification *)note {
    NSString *type = note.userInfo[WXRimeMessageTypeKey];
    NSString *value = note.userInfo[WXRimeMessageValueKey];
    if ([type isEqualToString:@"option"]) {
        if ([value isEqualToString:@"ascii_mode"]) _statusItem.button.title = @"英";
        else if ([value isEqualToString:@"!ascii_mode"]) _statusItem.button.title = @"中";
    } else if ([type isEqualToString:@"deploy"]) {
        if ([value isEqualToString:@"start"]) {
            _deploying = YES;
            _statusItem.button.title = @"…";
        } else {
            BOOL success = [value isEqualToString:@"success"];
            [self finishDeployUIWithSuccess:success];
        }
    }
}

- (void)onExternalReload:(NSNotification *)note {
    (void)note;
    [self redeploy:nil];
}

- (void)runDeploymentFullCheck:(BOOL)fullCheck {
    if (_deploying) return;
    _deploying = YES;
    _statusItem.button.title = @"…";
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err = nil;
        BOOL ok = [WXRimeEngine.sharedEngine runDeploymentFullCheck:fullCheck error:&err];
        if (!ok) NSLog(@"Wanxiang deployment failed: %@", err);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finishDeployUIWithSuccess:ok];
        });
    });
}

- (void)finishDeployUIWithSuccess:(BOOL)success {
    if (!_deploying) return;
    _deploying = NO;
    _statusItem.button.title = @"万";
    [[NSNotificationCenter defaultCenter] postNotificationName:@"WXDeployFinishedNotification" object:nil];
    [[NSNotificationCenter defaultCenter] postNotificationName:WXReloadSettingsNotification object:nil];
    if (success) {
        NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
        [d setObject:[self appVersion] forKey:@"last_deployed_version"];
        [d synchronize];
    }
}

- (void)chooseSchema:(NSMenuItem *)item {
    NSString *schemaId = item.representedObject;
    if (schemaId.length) {
        [[NSNotificationCenter defaultCenter] postNotificationName:WXSelectSchemaNotification
                                                            object:self
                                                          userInfo:@{@"schema_id": schemaId}];
    }
}

- (void)toggleASCII:(id)sender {
    (void)sender;
    [[NSNotificationCenter defaultCenter] postNotificationName:WXToggleASCIINotification object:self];
}

- (void)redeploy:(id)sender {
    (void)sender;
    [self runDeploymentFullCheck:YES];
}

- (void)syncData:(id)sender {
    (void)sender;
    [WXRimeEngine.sharedEngine syncUserData];
}

- (void)openUserDirectory:(id)sender {
    (void)sender;
    [[NSWorkspace sharedWorkspace] openURL:[NSURL fileURLWithPath:[self userDataDirectory] isDirectory:YES]];
}

- (void)registerInputMethod:(id)sender {
    (void)sender;
    [WXInputSource registerBundleAtURL:NSBundle.mainBundle.bundleURL];
    [WXInputSource enable];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"输入法已注册并启用";
    alert.informativeText = @"若输入法菜单中尚未出现「万象拼音」，请注销并重新登录 macOS 账户（部分应用首次安装输入法后也需要重启才能识别）。";
    [alert addButtonWithTitle:@"好"];
    [NSApp activateIgnoringOtherApps:YES];
    [alert runModal];
}

- (void)showSettings:(id)sender {
    (void)sender;
    if (!_settingsWindow) _settingsWindow = [[WXSettingsWindowController alloc] init];
    [_settingsWindow showWindow:nil];
    [_settingsWindow.window center];
    [_settingsWindow.window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

- (void)downloadModel:(id)sender {
    (void)sender;
    if (_modelDownloader) return;
    _modelDownloader = [[WXModelDownloader alloc] init];
    _statusItem.button.title = @"↓";
    [_modelDownloader downloadToDirectory:[self userDataDirectory]
                                 fileName:@"wanxiang-lts-zh-hans.dlm"
                                    magic:@"Rime::EvoGrammar/2"
                             minimumBytes:16 * 1024 * 1024
                                     urls:[WXModelDownloader defaultModelURLs]
                               completion:^(BOOL success, NSError *error) {
        self->_modelDownloader = nil;
        self->_statusItem.button.title = @"万";
        if (success) {
            // New sessions load the mapped grammar model.
            [[NSNotificationCenter defaultCenter] postNotificationName:@"WXDeployFinishedNotification" object:nil];
            [self runDeploymentFullCheck:NO];
        } else {
            NSAlert *alert = [[NSAlert alloc] init];
            alert.messageText = @"语言模型下载失败";
            alert.informativeText = error.localizedDescription ?: @"请稍后重试，或到 GitHub Releases 手动下载 wanxiang-lts-zh-hans.dlm 放入用户目录。";
            [alert addButtonWithTitle:@"好"];
            [alert runModal];
        }
    }];
}

- (void)quitApp:(id)sender {
    (void)sender;
    [NSApp terminate:nil];
}

@end
