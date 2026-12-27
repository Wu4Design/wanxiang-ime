// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "WXInputController.h"
#import "WXRimeEngine.h"
#import "WXRimeKeyMap.h"
#import "WXInputSource.h"
#import <Carbon/Carbon.h>

static NSRange WXEmptyRange(void) { return NSMakeRange(NSNotFound, 0); }

@implementation WXInputController {
    RimeSessionId _session;
    __weak id<IMKTextInput> _client;
    NSEventModifierFlags _lastFlags;
    NSString *_lastMarked;
    NSRange _lastSelection;
    BOOL _markedActive;
}

- (instancetype)initWithServer:(IMKServer *)server delegate:(id)delegate client:(id)inputClient {
    self = [super initWithServer:server delegate:delegate client:inputClient];
    if (self) {
        _session = 0;
        _lastMarked = @"";
        _lastSelection = NSMakeRange(0, 0);
        _markedActive = NO;
        _client = (id<IMKTextInput>)inputClient;
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onDeployFinished:)
                                                     name:@"WXDeployFinishedNotification"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onSelectSchema:)
                                                     name:@"WXSelectSchemaNotification"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onToggleASCII:)
                                                     name:@"WXToggleASCIINotification"
                                                   object:nil];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(onReloadSettings:)
                                                     name:@"WXReloadSettingsNotification"
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    WXCandidatePanel *panel = WXCandidatePanel.sharedPanel;
    if (panel.panelDelegate == self) {
        [panel dismiss];
        panel.panelDelegate = nil;
    }
    if (_session) [[WXRimeEngine sharedEngine] destroySession:_session];
}

- (void)onDeployFinished:(NSNotification *)note {
    (void)note;
    if (_session && ![[WXRimeEngine sharedEngine] sessionExists:_session]) _session = 0;
}

- (void)onSelectSchema:(NSNotification *)note {
    NSString *schemaId = note.userInfo[@"schema_id"];
    if (schemaId.length && [self ensureSession]) {
        [WXRimeEngine.sharedEngine selectSchema:schemaId session:_session];
        [self rimeUpdate];
    }
}

- (void)onToggleASCII:(NSNotification *)note {
    (void)note;
    if ([self ensureSession]) {
        WXRimeEngine *engine = WXRimeEngine.sharedEngine;
        BOOL current = [engine getOption:@"ascii_mode" session:_session];
        [engine setOption:@"ascii_mode" value:!current session:_session];
        [self rimeUpdate];
    }
}

- (void)onReloadSettings:(NSNotification *)note {
    (void)note;
    [self rimeUpdate];
}

- (BOOL)ensureSession {
    WXRimeEngine *engine = WXRimeEngine.sharedEngine;
    if (!engine.isInitialized) return NO;
    if (!_session || ![engine sessionExists:_session]) {
        _session = [engine createSession];
        if (_session) {
            [engine setOption:@"soft_cursor" value:NO session:_session];
        }
    }
    return _session != 0;
}

- (NSUInteger)recognizedEvents:(id)sender {
    (void)sender;
    return NSEventMaskKeyDown | NSEventMaskFlagsChanged;
}

- (void)activateServer:(id)sender {
    _client = (id<IMKTextInput>)sender;
    [self ensureSession];
    _lastFlags = NSEventModifierFlags(0);
    _lastMarked = nil;
}

- (void)deactivateServer:(id)sender {
    [self commitComposition:sender];
    WXCandidatePanel *panel = WXCandidatePanel.sharedPanel;
    if (panel.panelDelegate == self) {
        [panel dismiss];
        panel.panelDelegate = nil;
    }
    _lastMarked = nil;
}

- (void)commitComposition:(id)sender {
    id<IMKTextInput> client = (id<IMKTextInput>)sender ?: _client;
    if (![self ensureSession]) return;
    WXRimeEngine *engine = WXRimeEngine.sharedEngine;
    [engine commitCompositionForSession:_session];
    NSString *commit = [engine consumeCommitForSession:_session];
    if (commit.length && client) {
        [client insertText:commit replacementRange:WXEmptyRange()];
    }
    if (_markedActive && client) {
        [client setMarkedText:@"" selectionRange:NSMakeRange(0, 0) replacementRange:WXEmptyRange()];
    }
    [engine clearCompositionForSession:_session];
    _markedActive = NO;
    _lastMarked = @"";
    _lastSelection = NSMakeRange(0, 0);
    WXCandidatePanel *panel = WXCandidatePanel.sharedPanel;
    if (panel.panelDelegate == self) [panel dismiss];
}

- (BOOL)handleEvent:(NSEvent *)event client:(id)sender {
    id<IMKTextInput> client = (id<IMKTextInput>)sender ?: _client;
    if (client) _client = client;
    if (![self ensureSession]) {
        // First deployment may still be running; never drop user keys.
        return NO;
    }

    NSEventModifierFlags flags = event.modifierFlags;
    if (event.type == NSEventTypeKeyDown) {
        if (flags & NSEventModifierFlagCommand) return NO; // keep Cmd shortcuts in host app

        int keycode = [WXRimeKeyMap rimeKeysymForEvent:event];
        if (keycode == WXKeycodeVoid) return NO;

        int mask = [WXRimeKeyMap modifierMaskFromFlags:flags];
        // Option + letter with non-ASCII character should not feed dead compose chars.
        if ((flags & NSEventModifierFlagOption) && event.characters.length == 0) {
            keycode = [WXRimeKeyMap rimeKeysymForKeyCode:event.keyCode
                                             characters:event.charactersIgnoringModifiers
                           charactersIgnoringModifiers:event.charactersIgnoringModifiers];
        }

        BOOL handled = [WXRimeEngine.sharedEngine processKeyCode:keycode mask:mask session:_session];
        _lastFlags = flags;
        [self rimeUpdate];
        return handled;
    }

    if (event.type == NSEventTypeFlagsChanged) {
        int keysym = [WXRimeKeyMap modifierKeysymForKeyCode:event.keyCode];
        if (!keysym) {
            _lastFlags = flags;
            return NO;
        }
        int mask = [WXRimeKeyMap modifierMaskFromFlags:flags];
        BOOL handled = NO;
        if (event.keyCode == kVK_CapsLock) {
            // Process Caps Lock only on state-down transition so one press never toggles twice.
            BOOL wasDown = (_lastFlags & NSEventModifierFlagCapsLock) != 0;
            BOOL nowDown = (flags & NSEventModifierFlagCapsLock) != 0;
            if (nowDown && !wasDown) {
                handled = [WXRimeEngine.sharedEngine processKeyCode:keysym mask:mask session:_session];
            }
        } else {
            BOOL pressed = [WXRimeKeyMap modifierWasPressedForKeyCode:event.keyCode
                                                            newFlags:flags
                                                            oldFlags:_lastFlags];
            int releaseMask = pressed ? mask : (mask | WXReleaseMask);
            handled = [WXRimeEngine.sharedEngine processKeyCode:keysym mask:releaseMask session:_session];
        }
        _lastFlags = flags;
        [self rimeUpdate];
        return handled;
    }
    return NO;
}

- (void)rimeUpdate {
    if (![self ensureSession]) return;
    id<IMKTextInput> client = _client;
    WXRimeEngine *engine = WXRimeEngine.sharedEngine;

    NSString *commit = [engine consumeCommitForSession:_session];
    if (commit.length && client) {
        [client insertText:commit replacementRange:WXEmptyRange()];
        _lastMarked = @"";
        _lastSelection = NSMakeRange(0, 0);
        _markedActive = NO;
    }

    WXSnapshot *snap = [engine snapshotForSession:_session];
    WXCandidatePanel *panel = WXCandidatePanel.sharedPanel;

    if (!snap || (snap.preedit.length == 0 && snap.candidates.count == 0)) {
        if (_markedActive && client) {
            [client setMarkedText:@"" selectionRange:NSMakeRange(0, 0) replacementRange:WXEmptyRange()];
        }
        _lastMarked = @"";
        _markedActive = NO;
        [panel dismiss];
        return;
    }

    BOOL inlinePreedit = [NSUserDefaults.standardUserDefaults objectForKey:@"inline_preedit"]
        ? [NSUserDefaults.standardUserDefaults boolForKey:@"inline_preedit"] : YES;

    if (client) {
        NSString *marked = snap.preedit.length ? snap.preedit : @"";
        NSRange sel = inlinePreedit ? snap.selectionRangeUTF16 : NSMakeRange(0, 0);
        if (NSMaxRange(sel) > marked.length) sel = NSMakeRange(0, marked.length);
        if (!_markedActive || ![marked isEqualToString:_lastMarked] || !NSEqualRanges(sel, _lastSelection)) {
            [client setMarkedText:marked selectionRange:sel replacementRange:WXEmptyRange()];
            _lastMarked = marked;
            _lastSelection = sel;
            _markedActive = YES;
        }
    }

    if (snap.candidates.count > 0) {
        panel.panelDelegate = self;
        panel.preedit = snap.preedit;
        panel.showsPreedit = !inlinePreedit;
        panel.candidates = snap.candidates;
        NSInteger hi = snap.highlightedIndex;
        if (hi < 0 || hi >= (NSInteger)snap.candidates.count) hi = 0;
        panel.highlightedIndex = hi;
        [panel refreshContent];

        NSRect lineRect = NSZeroRect;
        if (client) {
            [client attributesForCharacterIndex:0 lineHeightRectangle:&lineRect];
        }
        if (NSIsEmptyRect(lineRect) || NSIsInfiniteRect(lineRect)) {
            NSPoint mouse = NSEvent.mouseLocation;
            lineRect = NSMakeRect(mouse.x, mouse.y, 1, 20);
        }
        [panel presentNearRect:lineRect];
    } else {
        [panel dismiss];
    }
}

- (void)refreshCompositionDisplay {
    [self rimeUpdate];
}

#pragma mark - WXCandidatePanelDelegate

- (void)panel:(WXCandidatePanel *)panel didSelectCandidateAtIndex:(NSInteger)index {
    (void)panel;
    if (![self ensureSession]) return;
    [WXRimeEngine.sharedEngine selectCandidateOnCurrentPage:index session:_session];
    [self rimeUpdate];
}

- (void)panel:(WXCandidatePanel *)panel didChangePageBackward:(BOOL)backward {
    (void)panel;
    if (![self ensureSession]) return;
    [WXRimeEngine.sharedEngine changePageBackward:backward session:_session];
    [self rimeUpdate];
}

- (void)panel:(WXCandidatePanel *)panel didMoveCursorToBytePosition:(NSInteger)bytePosition {
    (void)panel; (void)bytePosition;
}

@end
