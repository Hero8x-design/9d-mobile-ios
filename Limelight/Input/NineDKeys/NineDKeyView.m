//
//  NineDKeyView.m
//  Moonlight
//
//  9D Mobile: one round on-screen key (port of NineDKeyView.java).
//

#import "NineDKeyView.h"

#if TARGET_OS_IOS

#import <GameController/GameController.h>
#import "NineDKeyOverlay.h"
#import "NineDKeyDefaults.h"

// Width of the gold ring in points
static const CGFloat RING_WIDTH = 2.0;

// Baseline that centers the font's ascender..descender box on cy
static CGFloat NineDCenteredBaseline(UIFont *font, CGFloat cy) {
    return cy + (font.ascender + font.descender) / 2;
}

@implementation NineDKeyView {
    __weak NineDKeyOverlay *_overlay;
    // The finger that owns this key (only the first finger on a key counts)
    __weak UITouch *_touch;
    BOOL _latched;
    BOOL _locked;

    // Camera pad: where the finger is (dot drawn while a finger is on the pad)
    CGPoint _knob;
    BOOL _knobActive;
}

- (instancetype)initWithOverlay:(NineDKeyOverlay *)overlay spec:(NineDKeySpec *)spec {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _overlay = overlay;
        _spec = spec;
        _opacity = 70;

        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.contentMode = UIViewContentModeRedraw;
        // Extra fingers on the same key are delivered here and swallowed
        self.multipleTouchEnabled = YES;

        self.isAccessibilityElement = YES;
        self.accessibilityLabel = spec.label != nil ? spec.label : spec.hint;
        if (spec.kind == NineDKeyKindClientSwitch) {
            // The short "Client" label says little on its own
            self.accessibilityLabel = NineDText(@"nd_quit_switch");
        }
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}

- (void)setOpacity:(NSInteger)opacity {
    _opacity = opacity;
    [self setNeedsDisplay];
}

- (void)setLatched:(BOOL)latched locked:(BOOL)locked {
    _latched = latched;
    _locked = locked;
    [self setNeedsDisplay];
}

- (void)resetState {
    _pressedKey = NO;
    _latched = NO;
    _locked = NO;
    _knobActive = NO;
    [self setNeedsDisplay];
}

#pragma mark - Drawing

- (UIFont *)fittedFont:(NSString *)text size:(CGFloat)size maxWidth:(CGFloat)maxWidth {
    if (size <= 0) {
        size = 1;
    }
    UIFont *font = [UIFont boldSystemFontOfSize:size];
    CGFloat textWidth = [text sizeWithAttributes:@{NSFontAttributeName: font}].width;
    if (textWidth > maxWidth && textWidth > 0 && maxWidth > 0) {
        font = [UIFont boldSystemFontOfSize:size * maxWidth / textWidth];
    }
    return font;
}

// Draws text centered on cx with its baseline at "baseline"
- (void)drawText:(NSString *)text font:(UIFont *)font color:(UIColor *)color centerX:(CGFloat)cx baseline:(CGFloat)baseline {
    NSDictionary<NSAttributedStringKey, id> *attrs = @{NSFontAttributeName: font,
                                                       NSForegroundColorAttributeName: color};
    CGSize textSize = [text sizeWithAttributes:attrs];
    [text drawAtPoint:CGPointMake(cx - textSize.width / 2, baseline - font.ascender) withAttributes:attrs];
}

// Small hints under a label are only drawn when they are plain ASCII, so a missing
// symbol glyph (like the power sign) never shows up as a box
- (BOOL)canDrawSmallHint:(NSString *)text {
    for (NSUInteger i = 0; i < text.length; i++) {
        if ([text characterAtIndex:i] > 0x7F) {
            return NO;
        }
    }
    return YES;
}

- (void)drawRect:(CGRect)rect {
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat cx = w / 2;
    CGFloat cy = h / 2;
    CGFloat r = MIN(w, h) / 2 - RING_WIDTH;
    if (r <= 0) {
        return;
    }

    NineDKeyOverlay *overlay = _overlay;
    BOOL editing = overlay != nil && overlay.isEditing;
    CGFloat alpha = (CGFloat)_opacity / 100.0;
    BOOL active = _pressedKey || _latched;
    CGRect circleRect = CGRectMake(cx - r, cy - r, 2 * r, 2 * r);

    // Body
    UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:circleRect];
    [NineDColor(active ? NINED_RGB_GOLD : NINED_RGB_RED_DARK, active ? MAX(alpha, 200.0 / 255.0) : alpha) setFill];
    [circle fill];

    // Gold ring (thicker and white when a modifier is locked)
    circle.lineWidth = _locked ? RING_WIDTH * 2 : RING_WIDTH;
    [NineDColor(_locked ? 0xFFFFFF : NINED_RGB_GOLD, MAX(alpha, 150.0 / 255.0)) setStroke];
    [circle stroke];

    if (_spec.kind == NineDKeyKindCameraStick) {
        [self drawCameraPadCenterX:cx centerY:cy radius:r alpha:alpha];
    }
    else {
        [self drawLabelsCenterX:cx centerY:cy width:w active:active];
    }

    if (editing) {
        UIBezierPath *dashed = [UIBezierPath bezierPathWithOvalInRect:circleRect];
        CGFloat pattern[2] = {RING_WIDTH * 3, RING_WIDTH * 2};
        [dashed setLineDash:pattern count:2 phase:0];
        dashed.lineWidth = RING_WIDTH;
        [NineDColor(NINED_RGB_EDIT, 1.0) setStroke];
        [dashed stroke];

        // Resize handle at the bottom-right
        CGFloat handleRadius = MAX(RING_WIDTH * 2.5, w * 0.07);
        UIBezierPath *handle = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(w * 0.85 - handleRadius, h * 0.85 - handleRadius,
                                                                                 2 * handleRadius, 2 * handleRadius)];
        [NineDColor(NINED_RGB_EDIT, 1.0) setFill];
        [handle fill];
    }
}

- (void)drawLabelsCenterX:(CGFloat)cx centerY:(CGFloat)cy width:(CGFloat)w active:(BOOL)active {
    UIColor *textColor = NineDColor(active ? NINED_RGB_RED_DARK : NINED_RGB_TEXT, 1.0);
    CGFloat maxTextWidth = w * 0.84;
    NSString *label = _spec.label;
    NSString *hint = _spec.hint;

    if (label != nil) {
        UIFont *font = [self fittedFont:label size:w * 0.22 maxWidth:maxTextWidth];
        [self drawText:label font:font color:textColor centerX:cx baseline:NineDCenteredBaseline(font, cy) - w * 0.04];
        if (hint.length > 0 && [self canDrawSmallHint:hint]) {
            UIFont *hintFont = [self fittedFont:hint size:w * 0.14 maxWidth:maxTextWidth * 0.8];
            UIColor *hintColor = NineDColor(active ? NINED_RGB_RED_DARK : NINED_RGB_GOLD, 1.0);
            [self drawText:hint font:hintFont color:hintColor centerX:cx baseline:cy + w * 0.26];
        }
    }
    else if (hint.length > 0) {
        UIFont *font = [self fittedFont:hint size:w * 0.34 maxWidth:maxTextWidth];
        [self drawText:hint font:font color:textColor centerX:cx baseline:NineDCenteredBaseline(font, cy)];
    }
}

// Camera pad: a round drag area with its label (no arrows: it drags with the right
// mouse button). While a finger is on it, a dot shows where the finger is.
- (void)drawCameraPadCenterX:(CGFloat)cx centerY:(CGFloat)cy radius:(CGFloat)r alpha:(CGFloat)alpha {
    // Thin inner ring so it reads as a pad rather than a button
    CGFloat innerRadius = r * 0.62;
    UIBezierPath *inner = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(cx - innerRadius, cy - innerRadius,
                                                                            2 * innerRadius, 2 * innerRadius)];
    inner.lineWidth = RING_WIDTH;
    [NineDColor(NINED_RGB_GOLD, MAX(alpha, 120.0 / 255.0) * 0.6) setStroke];
    [inner stroke];

    NSString *label = _spec.label;
    if (label != nil) {
        UIFont *font = [self fittedFont:label size:r * 0.34 maxWidth:r * 1.4];
        [self drawText:label font:font color:NineDColor(NINED_RGB_TEXT, 1.0) centerX:cx baseline:NineDCenteredBaseline(font, cy)];
    }

    if (_knobActive) {
        CGFloat dotRadius = r * 0.24;
        [NineDColor(NINED_RGB_GOLD, 0.6) setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(_knob.x - dotRadius, _knob.y - dotRadius,
                                                           2 * dotRadius, 2 * dotRadius)] fill];
    }
}

// Keeps the finger dot inside the pad
- (void)setKnobPoint:(CGPoint)point {
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat r = MIN(w, h) / 2;
    CGFloat dx = point.x - w / 2;
    CGFloat dy = point.y - h / 2;
    CGFloat dist = sqrt(dx * dx + dy * dy);
    if (dist > r && dist > 0) {
        _knob = CGPointMake(w / 2 + dx * r / dist, h / 2 + dy * r / dist);
    }
    else {
        _knob = point;
    }
}

#pragma mark - Touch

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    // Only the first finger on this key counts (same rule as the Android app).
    // Touches are never passed on, so they cannot reach the stream.
    if (_touch != nil) {
        return;
    }
    UITouch *touch = [touches anyObject];
    if (touch == nil) {
        return;
    }
    // iPad trackpad / mouse: GCMouse already sends its buttons to the PC wherever the
    // pointer is (StreamView leaves such clicks to GCMouse too). A click on a key would
    // also press the key, so a pointer click is ignored here (swallowed, it is not passed
    // on to the stream either). Fingers on the keys work as always. Same rule as
    // StreamView handleMouseButtonEvent: on an iPhone the pointer may not come via GCMouse.
    if (touch.type == UITouchTypeIndirectPointer && [GCMouse current] != nil &&
        [UIDevice currentDevice].userInterfaceIdiom != UIUserInterfaceIdiomPhone) {
        return;
    }
    _touch = touch;

    NineDKeyOverlay *overlay = _overlay;
    if (overlay == nil) {
        return;
    }
    if (overlay.isEditing) {
        [overlay editTouchBegan:self touch:touch];
        return;
    }

    _downTime = [NSProcessInfo processInfo].systemUptime;
    if (_spec.kind == NineDKeyKindCameraStick) {
        CGPoint point = [touch locationInView:self];
        _knobActive = YES;
        [self setKnobPoint:point];
        [overlay keyViewDown:self];
        [overlay cameraPadBegan:self point:point];
    }
    else {
        _pressedKey = YES;
        [overlay keyViewDown:self];
    }
    [self setNeedsDisplay];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = _touch;
    if (touch == nil || ![touches containsObject:touch]) {
        return;
    }

    NineDKeyOverlay *overlay = _overlay;
    if (overlay == nil) {
        return;
    }
    if (overlay.isEditing) {
        [overlay editTouchMoved:self touch:touch];
        return;
    }

    if (_spec.kind == NineDKeyKindCameraStick) {
        CGPoint point = [touch locationInView:self];
        if (_knobActive) {
            [self setKnobPoint:point];
            [self setNeedsDisplay];
        }
        [overlay cameraPadMoved:self point:point];
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self finishTouches:touches cancelled:NO];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [self finishTouches:touches cancelled:YES];
}

- (void)finishTouches:(NSSet<UITouch *> *)touches cancelled:(BOOL)cancelled {
    UITouch *touch = _touch;
    if (touch == nil || ![touches containsObject:touch]) {
        return;
    }
    _touch = nil;

    NineDKeyOverlay *overlay = _overlay;
    if (overlay == nil) {
        return;
    }
    if (overlay.isEditing) {
        [overlay editTouchEnded:self cancelled:cancelled];
        return;
    }

    BOOL wasPressed = _pressedKey;
    _pressedKey = NO;
    if (_spec.kind == NineDKeyKindCameraStick) {
        _knobActive = NO;
        // Lets go of the right mouse button (nothing is sent for a tap)
        [overlay cameraPadEnded:self];
    }
    [overlay keyViewUp:self wasPressed:wasPressed cancelled:cancelled];
    [self setNeedsDisplay];
}

@end

#endif
