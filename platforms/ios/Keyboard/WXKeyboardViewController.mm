// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "WXKeyboardViewController.h"
#import "WXRimeEngine.h"
#import "WXWorkspace.h"

static const CGFloat kCandidateBarHeight = 44.0;
static const CGFloat kKeySpacing = 5.0;
static const CGFloat kSideInset = 4.0;
static const int kRimeBackSpace = 0xff08;
static const int kRimeReturn = 0xff0d;
static const int kRimeSpace = 0x20;

@interface WXCandidateButton : UIButton
@property (nonatomic, assign) NSInteger candidateIndex;
@end
@implementation WXCandidateButton
@end

@interface WXKeyboardViewController ()
@property (nonatomic, strong) UIButton *backspaceButton;

@end

@implementation WXKeyboardViewController {
    UIScrollView *_candidateScroll;
    UIButton *_prevPageBtn;
    UIButton *_nextPageBtn;
    NSMutableArray<NSMutableArray<UIButton *> *> *_keyRows;
    NSLayoutConstraint *_heightConstraint;

    RimeSessionId _session;
    BOOL _engineReady;
    BOOL _engineInitializing;
    NSString *_deployTokenLoaded;
    BOOL _shiftActive; // one-shot uppercase in English mode
    BOOL _symbolMode;
    BOOL _isAscii;
    WXSnapshot *_snap;
    NSTimer *_deleteRepeatTimer;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [self keyboardBackgroundColor];
    _keyRows = [NSMutableArray array];
    [self buildCandidateBar];
    [self buildKeyRows];

    _heightConstraint = [self.view.heightAnchor constraintEqualToConstant:286.0];
    _heightConstraint.priority = UILayoutPriorityDefaultHigh;
    _heightConstraint.active = YES;

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onMemoryWarning:)
                                                 name:UIApplicationDidReceiveMemoryWarningNotification
                                               object:nil];
    [self startEngineIfNeeded];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stopBackspaceRepeat];
    if (_session) [WXRimeEngine.sharedEngine destroySession:_session];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self startEngineIfNeeded];
    [self refreshAfterRimeChange];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self stopBackspaceRepeat];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat targetH = self.view.bounds.size.width > 500 ? 330.0 : 286.0;
    if (fabs(_heightConstraint.constant - targetH) > 0.5) _heightConstraint.constant = targetH;
    [self layoutKeyFrames];
}

#pragma mark - Engine lifecycle (extension never compiles/deploys schemas)

- (void)startEngineIfNeeded {
    WXWorkspace *ws = WXWorkspace.sharedWorkspace;
    if (!_engineReady) {
        if (_engineInitializing || !ws.isWorkspaceReady) {
            [self reloadCandidates];
            return;
        }
        _engineInitializing = YES;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            WXWorkspace *w = WXWorkspace.sharedWorkspace;
            WXRimeEngine *engine = WXRimeEngine.sharedEngine;
            NSString *version = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"0.1.36";
            NSError *err = nil;
            BOOL ok = YES;
            if (!engine.isSetup) {
                ok = [engine setupWithSharedDataDir:w.sharedDataDirectory
                                        userDataDir:w.userDataDirectory
                                            logDir:[w.rootDirectory stringByAppendingPathComponent:@"Logs"]
                               distributionCodeName:w.distributionCodeName
                                         version:version
                                            error:&err];
            }
            if (ok) ok = [engine initializeEngine:&err];
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_engineInitializing = NO;
                self->_engineReady = ok;
                if (ok) [self ensureFreshSession];
                else NSLog(@"Wanxiang keyboard engine init failed: %@", err);
                [self refreshAfterRimeChange];
            });
        });
        return;
    }
    [self ensureFreshSession];
}

- (void)ensureFreshSession {
    if (!_engineReady) return;
    WXWorkspace *ws = WXWorkspace.sharedWorkspace;
    if (!ws.isWorkspaceReady) {
        if (_session) { [WXRimeEngine.sharedEngine destroySession:_session]; _session = 0; }
        _snap = nil;
        return;
    }
    NSString *token = ws.deployToken ?: @"";
    BOOL tokenChanged = _deployTokenLoaded.length && ![_deployTokenLoaded isEqualToString:token];
    if (!_session || tokenChanged || ![WXRimeEngine.sharedEngine sessionExists:_session]) {
        if (_session) [WXRimeEngine.sharedEngine destroySession:_session];
        _session = [WXRimeEngine.sharedEngine createSession];
        _deployTokenLoaded = token;
        if (_session) {
            [WXRimeEngine.sharedEngine setOption:@"soft_cursor" value:NO session:_session];
            _snap = [WXRimeEngine.sharedEngine snapshotForSession:_session];
            _isAscii = _snap ? _snap.isAsciiMode : NO;
        }
    }
}

- (BOOL)hasActiveComposition {
    return _session != 0 && (_snap.preedit.length > 0 || _snap.candidates.count > 0);
}

- (void)onMemoryWarning:(NSNotification *)note {
    (void)note;
    if (_session) {
        [WXRimeEngine.sharedEngine clearCompositionForSession:_session];
        [WXRimeEngine.sharedEngine destroySession:_session];
        _session = 0;
    }
    _snap = nil;
    [self reloadCandidates];
}

#pragma mark - Candidate bar

- (void)buildCandidateBar {
    UIView *bar = [[UIView alloc] initWithFrame:CGRectZero];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:bar];
    [NSLayoutConstraint activateConstraints:@[
        [bar.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [bar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [bar.heightAnchor constraintEqualToConstant:kCandidateBarHeight],
    ]];

    _candidateScroll = [[UIScrollView alloc] init];
    _candidateScroll.showsHorizontalScrollIndicator = NO;
    _candidateScroll.translatesAutoresizingMaskIntoConstraints = NO;

    _prevPageBtn = [self smallBarButton:@"‹" action:@selector(prevPageTapped:)];
    _nextPageBtn = [self smallBarButton:@"›" action:@selector(nextPageTapped:)];
    UIButton *globeBtn = [self smallBarButton:@"🌐" action:@selector(globeTapped:)];

    UIView *trailing = [[UIView alloc] init];
    trailing.translatesAutoresizingMaskIntoConstraints = NO;
    for (UIButton *b in @[globeBtn, _nextPageBtn, _prevPageBtn]) {
        b.translatesAutoresizingMaskIntoConstraints = NO;
        [trailing addSubview:b];
    }
    [NSLayoutConstraint activateConstraints:@[
        [globeBtn.leadingAnchor constraintEqualToAnchor:trailing.leadingAnchor],
        [globeBtn.centerYAnchor constraintEqualToAnchor:trailing.centerYAnchor],
        [globeBtn.widthAnchor constraintEqualToConstant:28],
        [_nextPageBtn.leadingAnchor constraintEqualToAnchor:globeBtn.trailingAnchor constant:2],
        [_nextPageBtn.centerYAnchor constraintEqualToAnchor:trailing.centerYAnchor],
        [_nextPageBtn.widthAnchor constraintEqualToConstant:28],
        [_prevPageBtn.leadingAnchor constraintEqualToAnchor:_nextPageBtn.trailingAnchor constant:2],
        [_prevPageBtn.centerYAnchor constraintEqualToAnchor:trailing.centerYAnchor],
        [_prevPageBtn.widthAnchor constraintEqualToConstant:28],
        [_prevPageBtn.trailingAnchor constraintEqualToAnchor:trailing.trailingAnchor constant:-4],
        [trailing.widthAnchor constraintEqualToConstant:92],
    ]];

    [bar addSubview:_candidateScroll];
    [bar addSubview:trailing];
    [NSLayoutConstraint activateConstraints:@[
        [_candidateScroll.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor],
        [_candidateScroll.topAnchor constraintEqualToAnchor:bar.topAnchor],
        [_candidateScroll.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor],
        [_candidateScroll.trailingAnchor constraintEqualToAnchor:trailing.leadingAnchor],
        [trailing.topAnchor constraintEqualToAnchor:bar.topAnchor],
        [trailing.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor],
        [trailing.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor],
    ]];
}

- (UIButton *)smallBarButton:(NSString *)title action:(SEL)action {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:20];
    b.frame = CGRectMake(0, 0, 32, 40);
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)reloadCandidates {
    for (UIView *v in _candidateScroll.subviews) [v removeFromSuperview];

    CGFloat x = 8;
    CGFloat h = kCandidateBarHeight - 6;
    CGFloat y = 3;

    WXWorkspace *ws = WXWorkspace.sharedWorkspace;
    if (!_engineReady || !ws.isWorkspaceReady) {
        NSString *hint = ws.isWorkspaceReady ? @"正在加载词库…（可先用英文输入）" : @"请先在「万象拼音」App 中部署词库";
        UILabel *hintLabel = [[UILabel alloc] initWithFrame:CGRectMake(x, y, 290, h)];
        hintLabel.text = hint;
        hintLabel.font = [UIFont systemFontOfSize:13];
        hintLabel.textColor = UIColor.secondaryLabelColor;
        [_candidateScroll addSubview:hintLabel];
        [_candidateScroll setContentSize:CGSizeMake(310, kCandidateBarHeight)];
        return;
    }

    if (_snap.preedit.length) {
        UILabel *pre = [[UILabel alloc] init];
        pre.text = _snap.preedit;
        pre.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        pre.textColor = UIColor.systemBlueColor;
        [pre sizeToFit];
        pre.frame = CGRectMake(x, y, pre.frame.size.width + 10, h);
        [_candidateScroll addSubview:pre];
        x = CGRectGetMaxX(pre.frame) + 8;
    }

    if (_snap.candidates.count) {
        for (WXCandidateItem *item in _snap.candidates) {
            BOOL highlighted = item.index == _snap.highlightedIndex;
            NSString *label = item.label.length ? item.label : [NSString stringWithFormat:@"%ld", (long)(item.index + 1)];
            NSString *title = item.comment.length
                ? [NSString stringWithFormat:@"%@ %@ %@", label, item.text, item.comment]
                : [NSString stringWithFormat:@"%@ %@", label, item.text];
            WXCandidateButton *b = [WXCandidateButton buttonWithType:UIButtonTypeSystem];
            b.candidateIndex = item.index;
            [b setTitle:title forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:16];
            [b setTitleColor:highlighted ? UIColor.whiteColor : UIColor.labelColor forState:UIControlStateNormal];
            b.backgroundColor = highlighted ? UIColor.systemBlueColor : UIColor.secondarySystemBackgroundColor;
            b.layer.cornerRadius = 6;
            CGSize fit = [title sizeWithAttributes:@{NSFontAttributeName: b.titleLabel.font}];
            CGFloat bw = ceil(fit.width) + 20;
            b.frame = CGRectMake(x, y, bw, h);
            [b addTarget:self action:@selector(candidateTapped:) forControlEvents:UIControlEventTouchUpInside];
            [_candidateScroll addSubview:b];
            x += bw + 6;
        }
    } else if (!_snap.preedit.length) {
        UILabel *ready = [[UILabel alloc] initWithFrame:CGRectMake(x, y, 220, h)];
        ready.text = _isAscii ? @"英文模式" : @"万象拼音 · 输入中文";
        ready.font = [UIFont systemFontOfSize:13];
        ready.textColor = UIColor.tertiaryLabelColor;
        [_candidateScroll addSubview:ready];
        x += 230;
    }
    [_candidateScroll setContentSize:CGSizeMake(MAX(x, _candidateScroll.bounds.size.width), kCandidateBarHeight)];
}

#pragma mark - Key layout

- (NSArray *)specForRow:(NSInteger)row {
    if (row == 0) {
        return _symbolMode ? @[@"1",@"2",@"3",@"4",@"5",@"6",@"7",@"8",@"9",@"0"]
                           : @[@"q",@"w",@"e",@"r",@"t",@"y",@"u",@"i",@"o",@"p"];
    }
    if (row == 1) {
        return _symbolMode ? @[@"-",@"/",@":",@";",@"(",@")",@"@",@"#",@"&"]
                           : @[@"a",@"s",@"d",@"f",@"g",@"h",@"j",@"k",@"l"];
    }
    if (row == 2) {
        NSArray *middle = _symbolMode ? @[@"*",@"%",@"+",@"=",@"_",@"~",@"?"]
                                      : @[@"z",@"x",@"c",@"v",@"b",@"n",@"m"];
        return [@[@"act_shift"] arrayByAddingObjectsFromArray:[middle arrayByAddingObject:@"act_del"]];
    }
    return @[@"act_lang", @"act_sym", @",", @"act_space", @".", @"act_return"];
}

- (void)buildKeyRows {
    for (NSInteger r = 0; r < 4; ++r) {
        NSMutableArray<UIButton *> *rowBtns = [NSMutableArray array];
        for (NSUInteger c = 0; c < 10; ++c) {
            UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
            btn.layer.cornerRadius = 6;
            btn.layer.masksToBounds = YES;
            [self.view addSubview:btn];
            if (r == 2 && c == 8) {
                // Row 2's 9th item (index 8) is always the backspace button.
                self.backspaceButton = btn;
                [btn addTarget:self action:@selector(beginBackspace:) forControlEvents:UIControlEventTouchDown];
                [btn addTarget:self action:@selector(endBackspace:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
            } else {
                [btn addTarget:self action:@selector(keyTapped:) forControlEvents:UIControlEventTouchUpInside];
            }
            [rowBtns addObject:btn];
        }
        [_keyRows addObject:rowBtns];
    }
}

- (NSString *)displayTitleForKeyId:(NSString *)keyId {
    if ([keyId isEqualToString:@"act_shift"]) return _shiftActive ? @"⇧✓" : @"⇧";
    if ([keyId isEqualToString:@"act_del"]) return @"⌫";
    if ([keyId isEqualToString:@"act_lang"]) return _isAscii ? @"英" : @"中";
    if ([keyId isEqualToString:@"act_sym"]) return _symbolMode ? @"ABC" : @"123";
    if ([keyId isEqualToString:@"act_space"]) return _isAscii || _symbolMode ? @"space" : @"空格";
    if ([keyId isEqualToString:@"act_return"]) return [self hasActiveComposition] ? @"确认" : @"换行";
    if ([keyId isEqualToString:@","]) return _isAscii ? @"," : @"，";
    if ([keyId isEqualToString:@"."]) return _isAscii ? @"." : @"。";
    if (_shiftActive && keyId.length == 1) return keyId.uppercaseString;
    return keyId;
}

- (CGFloat)weightForKeyId:(NSString *)keyId {
    if ([keyId isEqualToString:@"act_space"]) return 3.2;
    if ([keyId isEqualToString:@"act_shift"] || [keyId isEqualToString:@"act_del"]) return 1.35;
    if ([keyId isEqualToString:@"act_lang"]) return 1.15;
    if ([keyId isEqualToString:@"act_return"]) return 1.55;
    if ([keyId isEqualToString:@","] || [keyId isEqualToString:@"."]) return 0.9;
    return 1.0;
}

- (void)layoutKeyFrames {
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    if (w < 10 || h < 60) return;

    CGFloat usableW = w - 2 * kSideInset;
    CGFloat topY = kCandidateBarHeight + 3;
    CGFloat keyAreaH = MAX(120.0, h - topY - 6);
    CGFloat rowH = floor((keyAreaH - 3 * kKeySpacing) / 4.0);

    for (NSInteger r = 0; r < 4; ++r) {
        NSArray<NSString *> *ids = [self specForRow:r];
        NSArray<UIButton *> *buttons = _keyRows[r];
        CGFloat totalWeight = 0;
        for (NSString *kid in ids) totalWeight += [self weightForKeyId:kid];
        CGFloat gapSum = kKeySpacing * (ids.count - 1);
        CGFloat unitW = (usableW - gapSum) / totalWeight;
        CGFloat rowUsed = totalWeight * unitW;
        CGFloat x = kSideInset + MAX(0, (usableW - rowUsed - gapSum) * 0.5);

        for (NSUInteger idx = 0; idx < buttons.count; ++idx) {
            UIButton *btn = buttons[idx];
            if (idx >= ids.count) { btn.hidden = YES; continue; }
            NSString *kid = ids[idx];
            CGFloat bw = floor(unitW * [self weightForKeyId:kid]);
            btn.hidden = NO;
            btn.frame = CGRectMake(floor(x), topY + r * (rowH + kKeySpacing), bw, rowH);
            x = CGRectGetMaxX(btn.frame) + kKeySpacing;

            [btn setTitle:[self displayTitleForKeyId:kid] forState:UIControlStateNormal];
            btn.accessibilityIdentifier = kid;
            BOOL special = [kid hasPrefix:@"act_"];
            btn.backgroundColor = [self keyBackgroundForSpecial:special];
            CGFloat fs = (kid.length == 1 && !special) ? 21.0 : 15.0;
            if ([kid isEqualToString:@"act_shift"] || [kid isEqualToString:@"act_del"]) fs = 19.0;
            btn.titleLabel.font = [UIFont systemFontOfSize:fs];
            [btn setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
        }
    }
}

- (UIColor *)keyBackgroundForSpecial:(BOOL)special {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        if (trait.userInterfaceStyle == UIUserInterfaceStyleDark) {
            return special ? [UIColor colorWithWhite:0.22 alpha:1] : [UIColor colorWithWhite:0.36 alpha:1];
        }
        return special ? [UIColor colorWithWhite:0.78 alpha:1] : UIColor.whiteColor;
    }];
}

- (UIColor *)keyboardBackgroundColor {
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        return trait.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithWhite:0.15 alpha:1] : [UIColor colorWithWhite:0.85 alpha:1];
    }];
}

#pragma mark - Input handling

- (void)keyTapped:(UIButton *)sender {
    NSString *kid = sender.accessibilityIdentifier;
    if (!kid.length) return;

    if ([kid isEqualToString:@"act_shift"]) {
        _shiftActive = !_shiftActive;
        [self layoutKeyFrames];
        return;
    }

    if ([kid isEqualToString:@"act_lang"]) {
        if (_engineReady && _session) {
            BOOL current = [WXRimeEngine.sharedEngine getOption:@"ascii_mode" session:_session];
            [WXRimeEngine.sharedEngine setOption:@"ascii_mode" value:!current session:_session];
            _isAscii = !current;
            [self refreshAfterRimeChange];
        } else {
            _isAscii = !_isAscii;
            [self layoutKeyFrames];
        }
        return;
    }

    if ([kid isEqualToString:@"act_sym"]) {
        _symbolMode = !_symbolMode;
        [self layoutKeyFrames];
        return;
    }

    if ([kid isEqualToString:@"act_space"]) {
        if (_engineReady && _session && !_isAscii && !_symbolMode && [self hasActiveComposition]) {
            [WXRimeEngine.sharedEngine processKeyCode:kRimeSpace mask:0 session:_session];
            [self refreshAfterRimeChange];
        } else {
            [self.textDocumentProxy insertText:@" "];
        }
        return;
    }

    if ([kid isEqualToString:@"act_return"]) {
        if (_engineReady && _session && [self hasActiveComposition]) {
            [WXRimeEngine.sharedEngine processKeyCode:kRimeReturn mask:0 session:_session];
            [self refreshAfterRimeChange];
        } else {
            [self.textDocumentProxy insertText:@"\n"];
        }
        return;
    }

    // Printable key: letters, digits, punctuation.
    unichar base = [kid characterAtIndex:0];
    NSString *directText = [self displayTitleForKeyId:kid];

    if (_symbolMode || !_engineReady || !_session || _isAscii) {
        [self.textDocumentProxy insertText:directText];
        _shiftActive = NO;
        [self layoutKeyFrames];
        return;
    }

    // Chinese mode with live Rime session: feed lowercase ASCII code point.
    int keycode = (int)base;
    if (keycode >= 'A' && keycode <= 'Z') keycode += 32;
    [WXRimeEngine.sharedEngine processKeyCode:keycode mask:0 session:_session];
    _shiftActive = NO;
    [self refreshAfterRimeChange];
}

#pragma mark - Backspace with clean touch-down auto-repeat

- (void)beginBackspace:(id)sender {
    (void)sender;
    [self deleteOnce];
    [self scheduleNextBackspaceAfter:0.42];
}

- (void)endBackspace:(id)sender {
    (void)sender;
    [self stopBackspaceRepeat];
}

- (void)scheduleNextBackspaceAfter:(NSTimeInterval)delay {
    [self stopBackspaceRepeat];
    _deleteRepeatTimer = [NSTimer scheduledTimerWithTimeInterval:delay
                                                          target:self
                                                        selector:@selector(backspaceTimerFired:)
                                                        userInfo:nil
                                                         repeats:NO];
}

- (void)backspaceTimerFired:(NSTimer *)timer {
    (void)timer;
    _deleteRepeatTimer = nil;
    [self deleteOnce];
    [self scheduleNextBackspaceAfter:0.09];
}

- (void)stopBackspaceRepeat {
    [_deleteRepeatTimer invalidate];
    _deleteRepeatTimer = nil;
}

- (void)deleteOnce {
    if (_engineReady && _session && [self hasActiveComposition]) {
        [WXRimeEngine.sharedEngine processKeyCode:kRimeBackSpace mask:0 session:_session];
        [self refreshAfterRimeChange];
    } else {
        [self.textDocumentProxy deleteBackward];
        if (_engineReady && _session) {
            _snap = [WXRimeEngine.sharedEngine snapshotForSession:_session];
            [self reloadCandidates];
            [self layoutKeyFrames];
        }
    }
}

- (void)candidateTapped:(WXCandidateButton *)sender {
    if (!_engineReady || !_session) return;
    [WXRimeEngine.sharedEngine selectCandidateOnCurrentPage:sender.candidateIndex session:_session];
    [self refreshAfterRimeChange];
}

- (void)prevPageTapped:(id)sender {
    (void)sender;
    if (!_engineReady || !_session) return;
    [WXRimeEngine.sharedEngine changePageBackward:YES session:_session];
    [self refreshAfterRimeChange];
}

- (void)nextPageTapped:(id)sender {
    (void)sender;
    if (!_engineReady || !_session) return;
    [WXRimeEngine.sharedEngine changePageBackward:NO session:_session];
    [self refreshAfterRimeChange];
}

- (void)globeTapped:(id)sender {
    (void)sender;
    [self advanceToNextInputMode];
}

- (void)refreshAfterRimeChange {
    if (_engineReady && _session) {
        WXRimeEngine *engine = WXRimeEngine.sharedEngine;
        NSString *commit = [engine consumeCommitForSession:_session];
        if (commit.length) [self.textDocumentProxy insertText:commit];
        _snap = [engine snapshotForSession:_session];
        _isAscii = _snap ? _snap.isAsciiMode : [engine getOption:@"ascii_mode" session:_session];
    }
    _prevPageBtn.enabled = _snap.pageNumber > 0;
    _nextPageBtn.enabled = _snap && !_snap.isLastPage;
    [self reloadCandidates];
    [self layoutKeyFrames];
}

@end
