// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "MainViewController.h"
#import "WXWorkspace.h"
#import "WXRimeEngine.h"
#import "WXModelDownloader.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface MainViewController () <UIDocumentPickerDelegate>
@end

@implementation MainViewController {
    UILabel *_statusLabel;
    UITextView *_logView;
    UIButton *_deployButton;
    UIButton *_modelButton;
    BOOL _busy;
    WXModelDownloader *_downloader;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"万象拼音";
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:scroll.topAnchor constant:20],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.leadingAnchor constant:20],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.trailingAnchor constant:-20],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.bottomAnchor constant:-30],
        [stack.widthAnchor constraintEqualToAnchor:scroll.widthAnchor constant:-40],
    ]];

    [stack addArrangedSubview:[self paragraph:@"基于 librime-evo 内核的万象拼音。词库编译在本 App 内进行，完成后键盘扩展自动加载共享结果，避免键盘进程内存超限。"]];

    _statusLabel = [self paragraph:@""];
    _statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    [stack addArrangedSubview:_statusLabel];

    _deployButton = [self buttonWithTitle:@"部署 / 重新部署词库" action:@selector(deployTapped:)];
    [stack addArrangedSubview:_deployButton];

    [stack addArrangedSubview:[self horizontalRow:@[
        [self buttonWithTitle:@"同步用户词频" action:@selector(syncTapped:)],
        [self buttonWithTitle:@"导入词库/配置…" action:@selector(importTapped:)],
    ]]];

    _modelButton = [self buttonWithTitle:@"下载语言模型（约 288MB，可选）" action:@selector(modelTapped:)];
    [stack addArrangedSubview:_modelButton];

    [stack addArrangedSubview:[self horizontalRow:@[
        [self buttonWithTitle:@"导出同步快照到“文件”" action:@selector(exportTapped:)],
        [self buttonWithTitle:@"打开系统设置" action:@selector(openKeyboardSettings:)],
    ]]];

    [stack addArrangedSubview:[self paragraph:
        @"启用键盘步骤：\n"
        @"1. 点上方「部署 / 重新部署词库」，等待完成。\n"
        @"2. 打开系统「设置 → 通用 → 键盘 → 键盘 → 添加新键盘…」，在第三方键盘列表选择「万象拼音」。\n"
        @"3. 在任意输入框长按地球键切换到「万象拼音」。\n\n"
        @"隐私说明：默认键盘无需「允许完全访问」即可读取已部署词库并打字。模型下载与词库编译都在本 App 中完成。"]];

    _logView = [[UITextView alloc] init];
    _logView.editable = NO;
    _logView.font = [UIFont fontWithName:@"Menlo" size:11] ?: [UIFont systemFontOfSize:11];
    _logView.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _logView.layer.cornerRadius = 8;
    [_logView.heightAnchor constraintGreaterThanOrEqualToConstant:130].active = YES;
    [stack addArrangedSubview:_logView];

    [self refreshStatus];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshStatus];
}

- (UILabel *)paragraph:(NSString *)text {
    UILabel *l = [[UILabel alloc] init];
    l.text = text;
    l.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    l.textColor = UIColor.labelColor;
    l.numberOfLines = 0;
    return l;
}

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    b.backgroundColor = UIColor.secondarySystemBackgroundColor;
    b.layer.cornerRadius = 10;
    b.contentEdgeInsets = UIEdgeInsetsMake(12, 14, 12, 14);
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UIStackView *)horizontalRow:(NSArray<UIView *> *)views {
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis = UILayoutConstraintAxisHorizontal;
    s.spacing = 10;
    s.distribution = UIStackViewDistributionFillEqually;
    return s;
}

- (void)appendLog:(NSString *)line {
    NSString *ts = [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                  dateStyle:NSDateFormatterNoStyle
                                                  timeStyle:NSDateFormatterMediumStyle];
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_logView.text = [self->_logView.text stringByAppendingFormat:@"%@  %@\n", ts, line];
        NSRange bottom = NSMakeRange(self->_logView.text.length, 0);
        [self->_logView scrollRangeToVisible:bottom];
    });
}

- (void)refreshStatus {
    WXWorkspace *ws = WXWorkspace.sharedWorkspace;
    BOOL groupContainer = ![ws.rootDirectory containsString:@"/Containers/Data/Application/"];
    NSString *state = ws.isWorkspaceReady
        ? [NSString stringWithFormat:@"✅ 词库已就绪（部署标识 %@）", ws.deployToken]
        : @"⚠️ 词库尚未部署，键盘暂时只能直接输入英文";
    _statusLabel.text = [NSString stringWithFormat:@"%@\n存储：%@", state, groupContainer ? @"App Group 共享容器" : @"本机沙盒（未配置 App Group 时的测试回退）"];
}

- (void)setBusy:(BOOL)busy {
    _busy = busy;
    _deployButton.enabled = !busy;
    _modelButton.enabled = !busy;
    [self refreshStatus];
}

- (void)deployTapped:(id)sender {
    (void)sender;
    [self requestDeploy:NO];
}

- (void)requestDeploy:(BOOL)force {
    if (_busy) return;
    [self setBusy:YES];
    [self appendLog:force ? @"开始强制部署…" : @"开始部署词库（首次可能需要几分钟）…"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *bundled = [[NSBundle mainBundle] resourceURL].path;
        bundled = [bundled stringByAppendingPathComponent:@"rime-data"];
        NSError *err = nil;
        BOOL ok = [WXWorkspace.sharedWorkspace prepareAndDeployBundledSchemeAt:bundled force:force error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setBusy:NO];
            if (ok) {
                [self appendLog:@"部署完成！现在长按地球键切换到万象键盘，试试输入 nihao。"];
            } else {
                [self appendLog:[NSString stringWithFormat:@"部署失败：%@", err.localizedDescription]];
                [self showAlertTitle:@"部署失败" message:err.localizedDescription];
            }
        });
    });
}

- (BOOL)ensureEngineInitializedOnCurrentThread:(NSError **)error {
    WXWorkspace *ws = WXWorkspace.sharedWorkspace;
    if (!ws.isWorkspaceReady) return NO;
    WXRimeEngine *engine = WXRimeEngine.sharedEngine;
    NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0.1.36";
    if (!engine.isSetup) {
        if (![engine setupWithSharedDataDir:ws.sharedDataDirectory
                                userDataDir:ws.userDataDirectory
                                    logDir:[ws.rootDirectory stringByAppendingPathComponent:@"Logs"]
                       distributionCodeName:ws.distributionCodeName
                                  version:version
                                    error:error]) return NO;
    }
    return [engine initializeEngine:error];
}

- (void)syncTapped:(id)sender {
    (void)sender;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err = nil;
        BOOL ok = [self ensureEngineInitializedOnCurrentThread:&err];
        if (ok) [WXRimeEngine.sharedEngine syncUserData];
        [self appendLog:ok ? @"用户词频已同步并导出 userdb 文本。" : [NSString stringWithFormat:@"同步跳过：%@（请先完成部署）", err.localizedDescription ?: @""]];
    });
}

- (void)modelTapped:(id)sender {
    (void)sender;
    [self requestModelDownload];
}

- (void)requestModelDownload {
    if (_busy) return;
    [self setBusy:YES];
    [self appendLog:@"开始下载 wanxiang-lts-zh-hans.dlm（约 288MB，优先 CNB）…"];
    __block UIBackgroundTaskIdentifier bgTask = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"WanxiangModelDownload" expirationHandler:^{
        [UIApplication.sharedApplication endBackgroundTask:bgTask];
        bgTask = UIBackgroundTaskInvalid;
    }];

    WXWorkspace *ws = WXWorkspace.sharedWorkspace;
    _downloader = [[WXModelDownloader alloc] init];
    [_downloader downloadToDirectory:ws.userDataDirectory
                            fileName:@"wanxiang-lts-zh-hans.dlm"
                               magic:@"Rime::EvoGrammar/2"
                        minimumBytes:16 * 1024 * 1024
                                urls:[WXModelDownloader defaultModelURLs]
                          completion:^(BOOL success, NSError *error) {
        [UIApplication.sharedApplication endBackgroundTask:bgTask];
        bgTask = UIBackgroundTaskInvalid;
        self->_downloader = nil;
        [self setBusy:NO];
        if (success) {
            [self appendLog:@"语言模型下载并校验成功！键盘新建会话后生效。"];
            [self showAlertTitle:@"模型已就绪" message:@"语法模型已放入用户目录并通过文件头校验。"];
        } else {
            [self appendLog:[NSString stringWithFormat:@"模型下载失败：%@", error.localizedDescription]];
            [self showAlertTitle:@"模型下载失败" message:error.localizedDescription];
        }
    }];
}

- (void)importTapped:(id)sender {
    (void)sender;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
                                              initForOpeningContentTypes:@[UTTypeData] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    picker.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;
    WXWorkspace *ws = WXWorkspace.sharedWorkspace;
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:ws.userDataDirectory withIntermediateDirectories:YES attributes:nil error:nil];
    NSInteger imported = 0;
    for (NSURL *url in urls) {
        NSString *name = url.lastPathComponent;
        NSString *ext = name.pathExtension.lowercaseString;
        if (!([ext isEqualToString:@"yaml"] || [ext isEqualToString:@"txt"])) continue;
        NSData *data = [NSData dataWithContentsOfURL:url];
        if (!data) continue;
        NSString *dest = [ws.userDataDirectory stringByAppendingPathComponent:name];
        if ([data writeToFile:dest atomically:YES]) imported++;
    }
    [self appendLog:[NSString stringWithFormat:@"已导入 %ld 个词库/配置文件，请点击「部署 / 重新部署词库」生效。", (long)imported]];
}

- (void)exportTapped:(id)sender {
    (void)sender;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        [self ensureEngineInitializedOnCurrentThread:nil];
        [WXRimeEngine.sharedEngine syncUserData];

        WXWorkspace *ws = WXWorkspace.sharedWorkspace;
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *stamp = [[NSNumber numberWithLongLong:(long long)(NSDate.date.timeIntervalSince1970 * 1000)] stringValue];
        NSString *exportRoot = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject
                                stringByAppendingPathComponent:[@"RimeExport-" stringByAppendingString:stamp]];
        NSError *error = nil;
        if (![fm createDirectoryAtPath:exportRoot withIntermediateDirectories:YES attributes:nil error:&error]) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self showAlertTitle:@"导出失败" message:error.localizedDescription];
            });
            return;
        }
        NSArray *topFiles = [fm contentsOfDirectoryAtPath:ws.userDataDirectory error:nil] ?: @[];
        for (NSString *file in topFiles) {
            if ([file.pathExtension isEqualToString:@"yaml"]) {
                [fm copyItemAtPath:[ws.userDataDirectory stringByAppendingPathComponent:file]
                            toPath:[exportRoot stringByAppendingPathComponent:file] error:nil];
            }
        }
        NSString *userSync = [ws.userDataDirectory stringByAppendingPathComponent:@"sync"];
        if ([fm fileExistsAtPath:userSync]) {
            [fm copyItemAtPath:userSync toPath:[exportRoot stringByAppendingPathComponent:@"sync"] error:nil];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self appendLog:[NSString stringWithFormat:@"快照已导出到“文件 → 我的 iPhone → 万象拼音 → %@”。", exportRoot.lastPathComponent]];
            [self showAlertTitle:@"导出完成" message:[NSString stringWithFormat:@"已保存到“文件”App：%@", exportRoot.lastPathComponent]];
        });
    });
}

- (void)openKeyboardSettings:(id)sender {
    (void)sender;
    NSURL *url = [NSURL URLWithString:UIApplicationOpenSettingsURLString];
    if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}

- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message ?: @""
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
