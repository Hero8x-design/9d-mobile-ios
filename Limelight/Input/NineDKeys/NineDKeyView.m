//
//  NineDKeyView.m
//  Moonlight
//
//  9D Mobile: one round on-screen key (port of NineDKeyView.java).
//

#import "NineDKeyView.h"

#if TARGET_OS_IOS

#import "NineDKeyOverlay.h"
#import "NineDKeyDefaults.h"

// Width of the gold ring in points
static const CGFloat RING_WIDTH = 2.0;
// Camera stick: dead zone as a fraction of the radius, with hysteresis so a finger
// resting on its edge does not switch the arrows on and off: a resting stick starts
// above STICK_DEADZONE, an active one stops only below STICK_DEADZONE_EXIT.
// The push strength still counts from STICK_DEADZONE (0 between the two).
static const CGFloat STICK_DEADZONE = 0.18;
static const CGFloat STICK_DEADZONE_EXIT = 0.15;
// Angle hysteresis between the 8 directions: once a direction is held, the finger
// has to go this many degrees past the 22.5 degree sector edge before it changes,
// so a finger resting on an edge does not flip the arrows at every touch event
static const double STICK_SECTOR_HALF = 22.5;
static const double STICK_SECTOR_HYSTERESIS = 8.0;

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

    // Camera stick state
    int _stickDirs;
    // Sector (0..7) of the held direction, -1 when none is held
    int _stickSector;
    CGPoint _knob;
    BOOL _knobActive;
}

- (instancetype)initWithOverlay:(NineDKeyOverlay *)overlay spec:(NineDKeySpec *)spec {
    self = [super initWithFrame:CGRectZero];
    if (self) {
        _overlay = overlay;
        _spec = spec;
        _opacity = 70;
        _stickSector = -1;

        self.opaque = NO;
        self.backgroundColor = [UIColor clearColor];
        self.contentMode = UIViewContentModeRedraw;
        // Extra fingers on the same key are delivered here and swallowed
        self.multipleTouchEnabled = YES;

        self.isAccessibilityElement = YES;
        self.accessibilityLabel = spec.label != nil ? spec.label : spec.hint;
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
    _stickDirs = 0;
    _stickSector = -1;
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
        [self drawStickCenterX:cx centerY:cy radius:r alpha:alpha];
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

- (void)drawStickCenterX:(CGFloat)cx centerY:(CGFloat)cy radius:(CGFloat)r alpha:(CGFloat)alpha {
    // Arrow marks at the 4 edges; lit when that arrow key is held
    CGFloat a = r * 0.16;
    [self drawArrowX:cx - r * 0.78 y:cy size:a dir:NINED_DIR_LEFT alpha:alpha];
    [self drawArrowX:cx + r * 0.78 y:cy size:a dir:NINED_DIR_RIGHT alpha:alpha];
    [self drawArrowX:cx y:cy - r * 0.78 size:a dir:NINED_DIR_UP alpha:alpha];
    [self drawArrowX:cx y:cy + r * 0.78 size:a dir:NINED_DIR_DOWN alpha:alpha];

    CGPoint knob = _knobActive ? _knob : CGPointMake(cx, cy);
    CGFloat knobRadius = r * 0.32;
    [NineDColor(NINED_RGB_GOLD, _knobActive ? 230.0 / 255.0 : MAX(alpha, 120.0 / 255.0)) setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(knob.x - knobRadius, knob.y - knobRadius,
                                                       2 * knobRadius, 2 * knobRadius)] fill];

    NSString *label = _spec.label;
    if (!_knobActive && label != nil) {
        UIFont *font = [self fittedFont:label size:r * 0.22 maxWidth:r * 1.2];
        [self drawText:label font:font color:NineDColor(NINED_RGB_TEXT, 1.0) centerX:cx baseline:cy + r * 0.55];
    }
}

- (void)drawArrowX:(CGFloat)x y:(CGFloat)y size:(CGFloat)a dir:(int)dir alpha:(CGFloat)alpha {
    UIBezierPath *path = [UIBezierPath bezierPath];
    switch (dir) {
        case NINED_DIR_LEFT:
            [path moveToPoint:CGPointMake(x - a, y)];
            [path addLineToPoint:CGPointMake(x + a, y - a)];
            [path addLineToPoint:CGPointMake(x + a, y + a)];
            break;
        case NINED_DIR_RIGHT:
            [path moveToPoint:CGPointMake(x + a, y)];
            [path addLineToPoint:CGPointMake(x - a, y - a)];
            [path addLineToPoint:CGPointMake(x - a, y + a)];
            break;
        case NINED_DIR_UP:
            [path moveToPoint:CGPointMake(x, y - a)];
            [path addLineToPoint:CGPointMake(x - a, y + a)];
            [path addLineToPoint:CGPointMake(x + a, y + a)];
            break;
        default:
            [path moveToPoint:CGPointMake(x, y + a)];
            [path addLineToPoint:CGPointMake(x - a, y - a)];
            [path addLineToPoint:CGPointMake(x + a, y - a)];
            break;
    }
    [path closePath];

    BOOL lit = (_stickDirs & dir) != 0;
    [NineDColor(lit ? 0xFFFFFF : NINED_RGB_GOLD, lit ? 1.0 : MAX(alpha, 150.0 / 255.0)) setFill];
    [path fill];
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
        _knobActive = YES;
        [self updateStick:[touch locationInView:self]];
    }
    else {
        _pressedKey = YES;
    }
    [overlay keyViewDown:self];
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
        [self updateStick:[touch locationInView:self]];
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
        [self setStickDirs:0 strength:0];
    }
    [overlay keyViewUp:self wasPressed:wasPressed cancelled:cancelled];
    [self setNeedsDisplay];
}

- (void)updateStick:(CGPoint)point {
    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    CGFloat r = MIN(w, h) / 2;
    CGFloat dx = point.x - w / 2;
    CGFloat dy = point.y - h / 2;
    CGFloat dist = sqrt(dx * dx + dy * dy);

    // Keep the knob inside the stick
    if (dist > r && dist > 0) {
        _knob = CGPointMake(w / 2 + dx * r / dist, h / 2 + dy * r / dist);
    }
    else {
        _knob = point;
    }

    int dirs = 0;
    int sector = -1;
    // How far past the dead zone the finger is: 0 at the dead zone edge, 1 at the rim.
    // Only a fraction of the stick radius, so it does not depend on points, pixels or
    // the screen scale.
    CGFloat strength = 0;
    BOOL outsideDeadZone = (_stickDirs != 0) ? (dist >= r * STICK_DEADZONE_EXIT)
                                             : (dist > r * STICK_DEADZONE);
    if (r > 0 && outsideDeadZone) {
        strength = (dist / r - STICK_DEADZONE) / (1.0 - STICK_DEADZONE);
        strength = MAX(0.0, MIN(1.0, strength));
        // 8 sectors of 45 degrees, 0 = right, counter-clockwise (screen y points down)
        double angle = atan2(-dy, dx) * 180.0 / M_PI;
        if (_stickDirs != 0 && _stickSector >= 0) {
            // A direction is held: keep it until the finger is clearly past its edge
            double diff = fmod(angle - _stickSector * 45.0, 360.0);
            if (diff > 180.0) {
                diff -= 360.0;
            }
            else if (diff < -180.0) {
                diff += 360.0;
            }
            if (fabs(diff) <= STICK_SECTOR_HALF + STICK_SECTOR_HYSTERESIS) {
                sector = _stickSector;
            }
        }
        if (sector < 0) {
            sector = (int)floor(angle / 45.0 + 0.5);
            sector = ((sector % 8) + 8) % 8;
        }
        switch (sector) {
            case 0: dirs = NINED_DIR_RIGHT; break;
            case 1: dirs = NINED_DIR_RIGHT | NINED_DIR_UP; break;
            case 2: dirs = NINED_DIR_UP; break;
            case 3: dirs = NINED_DIR_LEFT | NINED_DIR_UP; break;
            case 4: dirs = NINED_DIR_LEFT; break;
            case 5: dirs = NINED_DIR_LEFT | NINED_DIR_DOWN; break;
            case 6: dirs = NINED_DIR_DOWN; break;
            default: dirs = NINED_DIR_RIGHT | NINED_DIR_DOWN; break;
        }
    }
    _stickSector = sector;
    [self setStickDirs:dirs strength:strength];
    [self setNeedsDisplay];
}

// The overlay decides how the arrows are sent (held or pulsed for the camera speed),
// so it gets every change of direction or strength
- (void)setStickDirs:(int)dirs strength:(CGFloat)strength {
    _stickDirs = dirs;
    if (dirs == 0) {
        _stickSector = -1;
    }
    [_overlay stickMovedDirs:dirs strength:strength];
}

@end

#endif
