// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "WXSettingsWindowController.h"

@implementation WXSettingsWindowController {
    NSButton *_inlineCheck;
    NSButton *_horizontalCheck;
    NSTextField *_fontField;
}

- (instancetype)init {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 480, 310)
                                                  styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    self = [super initWithWindow:window];
    if (self) {
        window.title = @"万象拼音设置";
        window.releasedWhenClosed = NO;
        [self buildControls];
        [self loadDefaults];
    }
    return self;
}

- (void)buildControls {
    NSView *content = self.window.contentView;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;

    NSTextField *title = [NSTextField labelWithString:@"万象拼音 · macOS"];
    title.font = [NSFont systemFontOfSize:18 weight:NSFontWeightSemibold];
    title.frame = NSMakeRect(24, 262, 430, 28);
    [content addSubview:title];

    _inlineCheck = [NSButton checkboxWithTitle:@"内嵌预编辑（拼音直接显示在光标处）"
                                        target:self action:@selector(saveInline:)];
    _inlineCheck.frame = NSMakeRect(24, 224, 430, 22);
    [content addSubview:_inlineCheck];

    _horizontalCheck = [NSButton checkboxWithTitle:@"横排候选窗（关闭为竖排）"
                                           target:self action:@selector(saveHorizontal:)];
    _horizontalCheck.frame = NSMakeRect(24, 194, 430, 22);
    [content addSubview:_horizontalCheck];

    NSTextField *fontLabel = [NSTextField labelWithString:@"候选字号："];
    fontLabel.frame = NSMakeRect(24, 158, 90, 22);
    [content addSubview:fontLabel];

    _fontField = [[NSTextField alloc] initWithFrame:NSMakeRect(114, 155, 56, 26)];
    _fontField.target = self;
    _fontField.action = @selector(saveFont:);
    [content addSubview:_fontField];

    NSButton *deployBtn = [NSButton buttonWithTitle:@"重新部署" target:NSApp.delegate action:@selector(redeploy:)];
    deployBtn.frame = NSMakeRect(24, 102, 96, 32);
    [content addSubview:deployBtn];

    NSButton *modelBtn = [NSButton buttonWithTitle:@"下载语言模型" target:NSApp.delegate action:@selector(downloadModel:)];
    modelBtn.frame = NSMakeRect(130, 102, 122, 32);
    [content addSubview:modelBtn];

    NSButton *dirBtn = [NSButton buttonWithTitle:@"打开用户目录" target:NSApp.delegate action:@selector(openUserDirectory:)];
    dirBtn.frame = NSMakeRect(262, 102, 122, 32);
    [content addSubview:dirBtn];

    NSButton *registerBtn = [NSButton buttonWithTitle:@"注册并启用输入法" target:NSApp.delegate action:@selector(registerInputMethod:)];
    registerBtn.frame = NSMakeRect(24, 54, 148, 32);
    [content addSubview:registerBtn];

    (void)defaults;
}

- (void)loadDefaults {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    _inlineCheck.state = ([d objectForKey:@"inline_preedit"] ? [d boolForKey:@"inline_preedit"] : YES) ? NSControlStateValueOn : NSControlStateValueOff;
    _horizontalCheck.state = ([d objectForKey:@"horizontal_candidates"] ? [d boolForKey:@"horizontal_candidates"] : YES) ? NSControlStateValueOn : NSControlStateValueOff;
    double fontSize = [d doubleForKey:@"candidate_font_size"];
    _fontField.stringValue = [NSString stringWithFormat:@"%d", (int)(fontSize >= 10 ? fontSize : 16)];
}

- (void)saveInline:(id)sender {
    (void)sender;
    [NSUserDefaults.standardUserDefaults setBool:_inlineCheck.state == NSControlStateValueOn forKey:@"inline_preedit"];
}

- (void)saveHorizontal:(id)sender {
    (void)sender;
    [NSUserDefaults.standardUserDefaults setBool:_horizontalCheck.state == NSControlStateValueOn forKey:@"horizontal_candidates"];
}

- (void)saveFont:(id)sender {
    (void)sender;
    double size = _fontField.doubleValue;
    if (size < 10) size = 10;
    if (size > 36) size = 36;
    [NSUserDefaults.standardUserDefaults setDouble:size forKey:@"candidate_font_size"];
}

@end
