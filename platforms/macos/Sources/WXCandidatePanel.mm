// BSD 3-Clause License. Copyright (c) 2026, Wanxiang IME contributors.
#import "WXCandidatePanel.h"

static const CGFloat kPaddingH = 12.0;
static const CGFloat kPaddingV = 8.0;
static const CGFloat kCandidateGap = 20.0;
static const CGFloat kPreeditGap = 4.0;

@interface WXCandidateContentView : NSView
@property (nonatomic, weak) WXCandidatePanel *owner;
@property (nonatomic) NSArray<NSAttributedString *> *rowStrings;
@property (nonatomic) NSArray<NSValue *> *rowRects;
@property (nonatomic) NSInteger highlightedIndex;
@property (nonatomic) NSAttributedString *preeditString;
@property (nonatomic) NSPoint preeditPoint;
@end

@implementation WXCandidateContentView

- (BOOL)isFlipped { return YES; }

- (void)drawRect:(NSRect)dirtyRect {
    (void)dirtyRect;
    NSRect bounds = self.bounds;
    NSBezierPath *bg = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(bounds, 0.5, 0.5)
                                                         xRadius:10
                                                         yRadius:10];
    [[NSColor colorWithCalibratedWhite:0.12 alpha:0.95] setFill];
    [bg fill];

    for (NSUInteger i = 0; i < self.rowRects.count; ++i) {
        if ((NSInteger)i != self.highlightedIndex) continue;
        NSRect r = self.rowRects[i].rectValue;
        NSRect hr = NSMakeRect(r.origin.x - 6, r.origin.y, r.size.width + 12, r.size.height);
        NSBezierPath *hp = [NSBezierPath bezierPathWithRoundedRect:hr xRadius:6 yRadius:6];
        [[NSColor colorWithCalibratedRed:0.16 green:0.48 blue:0.92 alpha:1.0] setFill];
        [hp fill];
    }

    if (self.preeditString) {
        [self.preeditString drawAtPoint:self.preeditPoint];
    }
    for (NSUInteger i = 0; i < self.rowStrings.count && i < self.rowRects.count; ++i) {
        NSRect r = self.rowRects[i].rectValue;
        [self.rowStrings[i] drawAtPoint:NSMakePoint(r.origin.x, r.origin.y)];
    }
}

- (void)mouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    for (NSUInteger i = 0; i < self.rowRects.count; ++i) {
        NSRect r = self.rowRects[i].rectValue;
        r = NSMakeRect(r.origin.x - 6, r.origin.y, r.size.width + 12, r.size.height);
        if (NSPointInRect(p, r)) {
            if (self.owner.panelDelegate) {
                [self.owner.panelDelegate panel:self.owner didSelectCandidateAtIndex:(NSInteger)i];
            }
            return;
        }
    }
}

- (void)scrollWheel:(NSEvent *)event {
    if (fabs(event.scrollingDeltaY) < 1) return;
    if (self.owner.panelDelegate) {
        [self.owner.panelDelegate panel:self.owner didChangePageBackward:event.scrollingDeltaY > 0];
    }
}

@end

@implementation WXCandidatePanel {
    WXCandidateContentView *_content;
}

+ (instancetype)sharedPanel {
    static WXCandidatePanel *panel;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        panel = [[WXCandidatePanel alloc] initWithContentRect:NSMakeRect(0, 0, 320, 64)];
    });
    return panel;
}

- (instancetype)initWithContentRect:(NSRect)rect {
    self = [super initWithContentRect:rect
                            styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
                              backing:NSBackingStoreBuffered
                                defer:NO];
    if (self) {
        self.level = NSStatusWindowLevel + 1;
        self.opaque = NO;
        self.backgroundColor = NSColor.clearColor;
        self.hasShadow = YES;
        self.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
                                  NSWindowCollectionBehaviorFullScreenAuxiliary |
                                  NSWindowCollectionBehaviorStationary;
        _candidates = @[];
        _preedit = @"";
        _fontSize = 16.0;
        _content = [[WXCandidateContentView alloc] initWithFrame:rect];
        _content.owner = self;
        _content.rowStrings = @[];
        _content.rowRects = @[];
        _content.highlightedIndex = 0;
        self.contentView = _content;
    }
    return self;
}

- (NSFont *)candidateFont {
    CGFloat size = [[NSUserDefaults standardUserDefaults] doubleForKey:@"candidate_font_size"];
    return [NSFont systemFontOfSize:size >= 10 ? size : 16.0 weight:NSFontWeightMedium];
}

- (void)refreshContent {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSFont *candFont = [self candidateFont];
    CGFloat fontSize = candFont.pointSize;
    NSFont *labelFont = [NSFont systemFontOfSize:fontSize * 0.80];
    NSFont *commentFont = [NSFont systemFontOfSize:fontSize * 0.84];
    NSFont *preeditFont = [NSFont systemFontOfSize:fontSize weight:NSFontWeightSemibold];
    BOOL horizontal = [defaults objectForKey:@"horizontal_candidates"] ? [defaults boolForKey:@"horizontal_candidates"] : YES;
    CGFloat rowHeight = ceil(fontSize * 1.45);

    NSMutableArray<NSAttributedString *> *rows = [NSMutableArray array];
    for (NSUInteger i = 0; i < self.candidates.count; ++i) {
        WXCandidateItem *item = self.candidates[i];
        BOOL highlighted = (NSInteger)i == self.highlightedIndex;
        NSString *textLine = [NSString stringWithFormat:@"%@  %@", item.label, item.text];
        NSMutableAttributedString *row = [[NSMutableAttributedString alloc]
                                          initWithString:textLine
                                          attributes:@{
                                              NSFontAttributeName: candFont,
                                              NSForegroundColorAttributeName: highlighted ? NSColor.whiteColor : [NSColor colorWithCalibratedWhite:0.94 alpha:1],
                                          }];
        NSRange labelRange = NSMakeRange(0, item.label.length);
        [row addAttribute:NSFontAttributeName value:labelFont range:labelRange];
        [row addAttribute:NSForegroundColorAttributeName
                     value:highlighted ? [NSColor colorWithCalibratedRed:0.75 green:0.90 blue:1 alpha:1]
                                       : [NSColor colorWithCalibratedWhite:0.62 alpha:1]
                     range:labelRange];
        if (item.comment.length) {
            NSAttributedString *comment = [[NSAttributedString alloc] initWithString:[@"  " stringByAppendingString:item.comment]
                                                                          attributes:@{
                                                                              NSFontAttributeName: commentFont,
                                                                              NSForegroundColorAttributeName: highlighted ? [NSColor colorWithCalibratedWhite:0.90 alpha:1] : [NSColor colorWithCalibratedWhite:0.56 alpha:1],
                                                                          }];
            [row appendAttributedString:comment];
        }
        [rows addObject:row];
    }

    NSMutableArray<NSValue *> *rects = [NSMutableArray arrayWithCapacity:rows.count];
    CGFloat top = kPaddingV;
    NSAttributedString *preeditStr = nil;
    NSPoint preeditPoint = NSZeroPoint;
    if (self.showsPreedit && self.preedit.length) {
        preeditStr = [[NSAttributedString alloc] initWithString:self.preedit attributes:@{
            NSFontAttributeName: preeditFont,
            NSForegroundColorAttributeName: [NSColor colorWithCalibratedRed:0.56 green:0.84 blue:1 alpha:1],
        }];
        preeditPoint = NSMakePoint(kPaddingH, kPaddingV);
        top = kPaddingV + rowHeight + kPreeditGap;
    }

    CGFloat width = preeditStr ? preeditStr.size.width + kPaddingH * 2 : 120.0;
    CGFloat height = 0;
    if (horizontal) {
        CGFloat x = kPaddingH;
        for (NSAttributedString *row in rows) {
            [rects addObject:[NSValue valueWithRect:NSMakeRect(x, top, row.size.width, rowHeight)]];
            x += row.size.width + kCandidateGap;
        }
        if (rows.count) width = MAX(width, x - kCandidateGap + kPaddingH);
        height = top + (rows.count ? rowHeight : 0) + kPaddingV;
    } else {
        for (NSAttributedString *row in rows) {
            [rects addObject:[NSValue valueWithRect:NSMakeRect(kPaddingH, top, row.size.width, rowHeight)]];
            width = MAX(width, row.size.width + kPaddingH * 2);
            top += rowHeight;
        }
        height = top + kPaddingV;
    }

    width = MIN(MAX(width, 100.0), 920.0);
    height = MIN(MAX(height, rowHeight + kPaddingV * 2), 480.0);

    [self setContentSize:NSMakeSize(width, height)];
    NSRect contentBounds = NSMakeRect(0, 0, width, height);
    _content.frame = contentBounds;
    _content.rowStrings = rows;
    _content.rowRects = rects;
    _content.highlightedIndex = self.highlightedIndex;
    _content.preeditString = preeditStr;
    _content.preeditPoint = preeditPoint;
    [_content setNeedsDisplay:YES];
}

- (void)presentNearRect:(NSRect)anchor {
    NSScreen *screen = NSScreen.mainScreen;
    for (NSScreen *candidate in NSScreen.screens) {
        if (NSIntersectsRect(candidate.frame, anchor)) { screen = candidate; break; }
    }
    NSRect visible = screen.visibleFrame;
    NSSize size = self.contentView.frame.size;
    CGFloat x = anchor.origin.x;
    if (x + size.width > NSMaxX(visible) - 4) x = NSMaxX(visible) - size.width - 4;
    x = MAX(x, NSMinX(visible) + 4);
    CGFloat y = anchor.origin.y - size.height - 4;
    if (y < NSMinY(visible) + 4) y = NSMaxY(anchor) + 4;
    [self setFrameOrigin:NSMakePoint(x, y)];
    [self orderFront:nil];
}

- (void)dismiss {
    [self orderOut:nil];
}

@end
