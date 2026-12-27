// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import <AppKit/AppKit.h>
#import "WXRimeEngine.h"

NS_ASSUME_NONNULL_BEGIN

@class WXCandidatePanel;

@protocol WXCandidatePanelDelegate <NSObject>
- (void)panel:(WXCandidatePanel *)panel didSelectCandidateAtIndex:(NSInteger)index;
- (void)panel:(WXCandidatePanel *)panel didChangePageBackward:(BOOL)backward;
- (void)panel:(WXCandidatePanel *)panel didMoveCursorToBytePosition:(NSInteger)bytePosition;
@end

@interface WXCandidatePanel : NSPanel
@property (nonatomic, weak, nullable) id<WXCandidatePanelDelegate> panelDelegate;
@property (nonatomic, copy) NSString *preedit;
@property (nonatomic, assign) BOOL showsPreedit;
@property (nonatomic, copy) NSArray<WXCandidateItem *> *candidates;
@property (nonatomic, assign) NSInteger highlightedIndex;
@property (nonatomic, assign) CGFloat fontSize;

+ (instancetype)sharedPanel;
- (instancetype)initWithContentRect:(NSRect)rect;
- (void)refreshContent;
- (void)presentNearRect:(NSRect)anchor;
- (void)dismiss;

@end

NS_ASSUME_NONNULL_END
