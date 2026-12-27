// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <InputMethodKit/InputMethodKit.h>
#import "WXCandidatePanel.h"

@interface WXInputController : IMKInputController <WXCandidatePanelDelegate>

- (void)refreshCompositionDisplay;

@end
