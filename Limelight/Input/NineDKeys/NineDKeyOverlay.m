//
//  NineDKeyOverlay.m
//  Moonlight
//
//  9D Mobile: manager of the on-screen 9D keys shown over the stream
//  (port of NineDKeyOverlay.java). Everything here runs on the main thread.
//

#import "NineDKeyOverlay.h"

#if TARGET_OS_IOS

#import "NineDKeyView.h"
#import "NineDKeyDefaults.h"
#import "NineDMobile.h"

#include <Limelight.h>

NSString *const NineDKeyLayoutSuiteName = @"OSC_9D";

static NSString *const PREF_MENU_OPEN = @"menu_open";
// Settings in the standard NSUserDefaults (same names as the Android preferences)
static NSString *const PREF_SHOW_KEYS = @"checkbox_show_9d_keys";
static NSString *const PREF_OPACITY = @"seekbar_9d_keys_opacity";
static const NSInteger DEFAULT_OPACITY = 70;

// A key tap shorter than this is stretched so the game sees it
static const NSTimeInterval MIN_HOLD_TIME = 0.070;
// Holding Ctrl this long locks it until it is tapped again
static const NSTimeInterval CTRL_LOCK_TIME = 0.600;
// Smallest / largest key diameter in edit mode, as a fraction of the overlay height
static const CGFloat MIN_EDIT_SIZE = 0.06;
static const CGFloat MAX_EDIT_SIZE = 0.30;
// Finger movement (points) before an edit drag starts
static const CGFloat TOUCH_SLOP = 8.0;

// Camera stick. The game turns the camera a fixed 2.5 degrees on every frame an arrow
// key is down (XProc_MainGame.cpp, _XDEF_KEY_CAMERAROTATESPEED), so holding an arrow
// always turns at full speed. To make the stick slower and analog, the arrows are
// pulsed: every press has a fixed length (STICK_PRESS_TIME, as long as MIN_HOLD_TIME so
// no press is merged or lost on the way to the PC), and only the rest gap after it
// changes so that the share of time the arrows are down ("duty") follows the push.
// The speed only depends on the duty, not on the phone's refresh rate, screen scale
// or touch rate.
static const NSTimeInterval STICK_PRESS_TIME = 0.070;
// A direction change during a press restarts the press for the new arrows, but one
// press never grows past this (a finger on a sector edge must not hold the arrows)
static const NSTimeInterval STICK_PRESS_MAX_TIME = 0.280;
// Duty with the finger at the rim, by NineDCameraSpeed (Slow / Normal / Fast).
// Fast at the rim = arrows held (the old behaviour).
static const double STICK_MAX_DUTY[3] = {0.35, 0.60, 1.0};
// Duty at the dead zone edge, as a fraction of the rim duty; between the two the duty
// grows with the square of the push, so small pushes turn gently
static const double STICK_MIN_RESPONSE = 0.25;

static CGFloat NineDClamp(CGFloat value, CGFloat lo, CGFloat hi) {
    if (hi < lo) {
        return lo;
    }
    return MAX(lo, MIN(hi, value));
}

static BOOL NineDIsFraction(double f) {
    return !isnan(f) && !isinf(f) && f >= 0.0 && f <= 1.0;
}

static double NineDRound4(double d) {
    return round(d * 10000.0) / 10000.0;
}

static NSString *NineDPrefKeyForId(NSInteger keyId) {
    return [NSString stringWithFormat:@"k%ld", (long)keyId];
}

static NSUserDefaults *NineDLayoutDefaults(void) {
    NSUserDefaults *prefs = [[NSUserDefaults alloc] initWithSuiteName:NineDKeyLayoutSuiteName];
    return prefs != nil ? prefs : [NSUserDefaults standardUserDefaults];
}

// Removes every saved key position (ids do not depend on the screen shape)
static void NineDRemoveSavedPositions(NSUserDefaults *prefs) {
    for (NineDKeySpec *spec in [NineDKeyDefaults createWithAspect:16.0 / 9.0]) {
        [prefs removeObjectForKey:NineDPrefKeyForId(spec.keyId)];
    }
}

static BOOL NineDIsModifierVk(int vk) {
    return vk == NINED_VK_LCONTROL || vk == NINED_VK_LMENU || vk == NINED_VK_LSHIFT;
}

static BOOL NineDIsArrowVk(int vk) {
    return vk >= NINED_VK_LEFT && vk <= NINED_VK_DOWN;
}

// Latched modifiers the PC must not see together with this overlay key
static uint8_t NineDModsToSuspend(int vk) {
    if (NineDIsModifierVk(vk) || NineDIsArrowVk(vk)) {
        // The camera arrows may be used together with Alt + stream click
        return 0;
    }
    // Alt is only for Alt + stream click (khinh cong)
    uint8_t mods = MODIFIER_ALT;
    if (vk == NINED_VK_ESCAPE) {
        // Ctrl+Esc opens the Start menu on the PC
        mods |= MODIFIER_CTRL;
    }
    return mods;
}

static int NineDVkForModifier(uint8_t modBit) {
    switch (modBit) {
        case MODIFIER_CTRL:
            return NINED_VK_LCONTROL;
        case MODIFIER_ALT:
            return NINED_VK_LMENU;
        case MODIFIER_SHIFT:
            return NINED_VK_LSHIFT;
        default:
            return 0;
    }
}

@interface NineDKeyOverlay ()
- (void)editDoneTapped:(id)sender;
- (void)editResetTapped:(id)sender;
@end

@implementation NineDKeyOverlay {
    NSUserDefaults *_prefs;
    NSMutableArray<NineDKeyView *> *_views;
    UIView *_editBar;
    UILabel *_toast;
    NSUInteger _toastGeneration;
    UIImpactFeedbackGenerator *_haptic;

    BOOL _shown;
    BOOL _menuOpen;
    BOOL _destroyed;
    BOOL _rebuilding;
    // Overlay size the current key views were built for (zero = none yet)
    CGSize _builtSize;

    // Edit mode
    __weak NineDKeyView *_editTarget;
    CGPoint _editStartPoint;
    CGRect _editStartFrame;
    BOOL _editMoved;
    BOOL _editResizing;

    // Input state
    NSMutableOrderedSet<NSNumber *> *_heldVks;
    // Delayed KEY_UP of a short tap: VK -> token of the pending block (at most one per VK)
    NSMutableDictionary<NSNumber *, NSNumber *> *_pendingKeyUps;
    NSUInteger _nextToken;
    // Latched modifiers that are lifted on the PC while certain overlay keys are down,
    // by the VK that needed it. Alt is only meant for Alt + stream click: an overlay key
    // must never become Alt+Tab, Alt+Space, Alt+Esc, Alt+Enter... (nor Ctrl+Esc).
    NSMutableDictionary<NSNumber *, NSNumber *> *_suspendedFor;
    // Latched modifiers that are currently up on the PC because of _suspendedFor
    uint8_t _suspendedMods;
    uint8_t _latchedMods;
    BOOL _ctrlLocked;
    // A key was pressed while a one-shot Ctrl was latched; release Ctrl after that key
    BOOL _ctrlOneShotUsed;

    // Camera stick: arrows the finger points at, arrows down on the PC right now
    // (NINED_DIR_* masks), share of the time the arrows are down, rim duty from the
    // "Camera speed" setting, and the timer that ends the current press or gap
    // (nil while released or while the arrows are simply held)
    int _stickWantedDirs;
    int _stickSentDirs;
    double _stickDuty;
    double _stickMaxDuty;
    NSTimer *_stickTimer;
    // Pulse phase (times are systemUptime): in a press or in the rest gap after it,
    // start/planned end of the press, arrows of the last press, start of the gap and
    // length of the press before it (the gap is sized from it)
    BOOL _stickPressing;
    NSTimeInterval _stickPressStart;
    NSTimeInterval _stickPressEnd;
    int _stickPressDirs;
    NSTimeInterval _stickGapStart;
    NSTimeInterval _stickLastPressLen;
}

#pragma mark - Settings

+ (BOOL)isEnabled {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:PREF_SHOW_KEYS] == nil) {
        return YES;
    }
    return [defaults boolForKey:PREF_SHOW_KEYS];
}

+ (void)setEnabled:(BOOL)enabled {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:PREF_SHOW_KEYS];
}

+ (NSInteger)savedOpacity {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSInteger opacity = DEFAULT_OPACITY;
    if ([defaults objectForKey:PREF_OPACITY] != nil) {
        opacity = [defaults integerForKey:PREF_OPACITY];
    }
    return MAX(10, MIN(100, opacity));
}

+ (void)resetSavedLayout {
    NineDRemoveSavedPositions(NineDLayoutDefaults());
}

#pragma mark - Lifecycle

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _prefs = NineDLayoutDefaults();
        _menuOpen = [_prefs boolForKey:PREF_MENU_OPEN];
        _opacity = [NineDKeyOverlay savedOpacity];
        _views = [NSMutableArray array];
        _heldVks = [NSMutableOrderedSet orderedSet];
        _pendingKeyUps = [NSMutableDictionary dictionary];
        _suspendedFor = [NSMutableDictionary dictionary];

        self.backgroundColor = [UIColor clearColor];
        self.opaque = NO;
        self.multipleTouchEnabled = YES;
        self.hidden = YES;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (_destroyed || _rebuilding) {
        return;
    }

    CGSize size = self.bounds.size;
    if (size.width <= 0 || size.height <= 0) {
        return;
    }
    if (!CGSizeEqualToSize(size, _builtSize)) {
        // Rotation, split view, safe area change...: rebuild for the new size
        _rebuilding = YES;
        [self refreshLayout];
        _rebuilding = NO;
    }
    if (_editBar != nil) {
        _editBar.center = CGPointMake(size.width / 2, size.height / 2);
    }
    if (_toast != nil) {
        _toast.center = CGPointMake(size.width / 2, size.height * 0.85);
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (hit == self) {
        // Empty area: let the touch reach the stream (swallowed while editing)
        return _editing ? self : nil;
    }
    return hit;
}

// Touches on the empty area in edit mode end here and go nowhere
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
}

#pragma mark - Layout

- (void)refreshLayout {
    if (_editing) {
        // Keep what the user has moved so far
        [self savePositions];
    }
    [self rebuild];
}

- (void)rebuild {
    if (_destroyed) {
        return;
    }
    // Views are about to be replaced: never leave a key down on the PC
    [self releaseAll];
    [self removeKeyViews];

    CGFloat w = self.bounds.size.width;
    CGFloat h = self.bounds.size.height;
    if (w <= 0 || h <= 0) {
        // Not laid out yet: layoutSubviews builds the keys once there is a size
        return;
    }
    _builtSize = self.bounds.size;

    for (NineDKeySpec *spec in [NineDKeyDefaults createWithAspect:w / h]) {
        NineDKeyView *view = [[NineDKeyView alloc] initWithOverlay:self spec:spec];
        view.opacity = _opacity;

        // Default position, replaced by the saved one if there is a valid one
        CGFloat fx = spec.x;
        CGFloat fy = spec.y;
        CGFloat fs = spec.size;
        CGFloat sx = 0, sy = 0, ss = 0;
        if ([self loadPositionForId:spec.keyId x:&sx y:&sy size:&ss]) {
            fx = sx;
            fy = sy;
            fs = ss;
        }

        CGFloat size = NineDClamp(round(fs * h), 1, MIN(w, h));
        CGFloat left = NineDClamp(round(fx * w), 0, w - size);
        CGFloat top = NineDClamp(round(fy * h), 0, h - size);
        view.frame = CGRectMake(left, top, size, size);
        [self addSubview:view];
        [_views addObject:view];

        // Keep the modifier keys looking latched after a re-layout
        if (spec.kind == NineDKeyKindLatchMod && (_latchedMods & spec.modBit) != 0) {
            [view setLatched:YES locked:(spec.modBit == MODIFIER_CTRL && _ctrlLocked)];
        }
    }

    // The edit bar goes last so it is drawn above the keys
    _editBar = [self createEditBar];
    _editBar.center = CGPointMake(w / 2, h / 2);
    [self addSubview:_editBar];
    if (_toast != nil) {
        [self bringSubviewToFront:_toast];
    }

    [self applyVisibility];
}

- (void)removeKeyViews {
    for (NineDKeyView *view in _views) {
        [view removeFromSuperview];
    }
    [_views removeAllObjects];
    _builtSize = CGSizeZero;
    [_editBar removeFromSuperview];
    _editBar = nil;
    _editTarget = nil;
}

- (void)applyVisibility {
    for (NineDKeyView *view in _views) {
        // Menu keys are forced visible while editing so they can be placed
        BOOL visible = _shown && (view.spec.group == NINED_GROUP_ALWAYS || _menuOpen || _editing);
        view.hidden = !visible;
    }
    _editBar.hidden = !(_shown && _editing);
    self.hidden = !_shown;
}

- (void)setNeedsDisplayForAllKeys {
    for (NineDKeyView *view in _views) {
        [view setNeedsDisplay];
    }
}

- (void)show {
    _shown = YES;
    [self applyVisibility];
}

- (void)hide {
    [self releaseAll];
    if (_editing) {
        // Leaving the stream ends edit mode; keep the changes
        [self savePositions];
        _editing = NO;
        _editTarget = nil;
        [self setNeedsDisplayForAllKeys];
    }
    _shown = NO;
    [self applyVisibility];
}

- (void)destroy {
    [self releaseAll];
    if (_editing) {
        [self savePositions];
        _editing = NO;
    }
    [self removeKeyViews];
    [_toast removeFromSuperview];
    _toast = nil;
    _destroyed = YES;
}

- (void)setOpacity:(NSInteger)opacity {
    _opacity = MAX(10, MIN(100, opacity));
    for (NineDKeyView *view in _views) {
        view.opacity = _opacity;
    }
}

#pragma mark - Persistence

// Loads {x, y, size} fractions; NO if nothing valid is saved
- (BOOL)loadPositionForId:(NSInteger)keyId x:(CGFloat *)x y:(CGFloat *)y size:(CGFloat *)size {
    NSString *key = NineDPrefKeyForId(keyId);
    id value = [_prefs objectForKey:key];
    if (value == nil) {
        return NO;
    }

    if ([value isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)value;
        id vx = dict[@"x"];
        id vy = dict[@"y"];
        id vs = dict[@"s"];
        if ([vx isKindOfClass:[NSNumber class]] && [vy isKindOfClass:[NSNumber class]] && [vs isKindOfClass:[NSNumber class]]) {
            double fx = [(NSNumber *)vx doubleValue];
            double fy = [(NSNumber *)vy doubleValue];
            double fs = [(NSNumber *)vs doubleValue];
            if (NineDIsFraction(fx) && NineDIsFraction(fy) && NineDIsFraction(fs) && fs > 0) {
                *x = fx;
                *y = fy;
                *size = fs;
                return YES;
            }
        }
    }

    // Broken value: drop it and use the default
    Log(LOG_W, @"9D keys: removing bad layout entry %@", key);
    [_prefs removeObjectForKey:key];
    return NO;
}

// Saves every key position as fractions of the size the keys were built for
- (void)savePositions {
    CGFloat w = _builtSize.width;
    CGFloat h = _builtSize.height;
    if (w <= 0 || h <= 0 || _views.count == 0) {
        return;
    }
    for (NineDKeyView *view in _views) {
        CGRect frame = view.frame;
        NSDictionary *entry = @{@"x": @(NineDRound4(frame.origin.x / w)),
                                @"y": @(NineDRound4(frame.origin.y / h)),
                                @"s": @(NineDRound4(frame.size.width / h))};
        [_prefs setObject:entry forKey:NineDPrefKeyForId(view.spec.keyId)];
    }
}

// "Default" button: forget the saved layout and rebuild from the defaults
- (void)resetLayout {
    NineDRemoveSavedPositions(_prefs);
    [_prefs setBool:_menuOpen forKey:PREF_MENU_OPEN];
    [self rebuild];
    [self showToast:NineDText(@"toast_reset_9d_keys_success")];
}

#pragma mark - Edit mode UI

- (UIButton *)editButtonWithTitle:(NSString *)title background:(UIColor *)background textColor:(UIColor *)textColor action:(SEL)action {
    UIFont *font = [UIFont boldSystemFontOfSize:16];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:textColor forState:UIControlStateNormal];
    button.titleLabel.font = font;
    button.backgroundColor = background;
    button.layer.cornerRadius = 8;
    button.layer.borderWidth = 1;
    button.layer.borderColor = NineDColor(NINED_RGB_GOLD, 1.0).CGColor;
    CGSize textSize = [title sizeWithAttributes:@{NSFontAttributeName: font}];
    button.frame = CGRectMake(0, 0, MAX(88.0, ceil(textSize.width) + 32), ceil(textSize.height) + 16);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (UIView *)createEditBar {
    const CGFloat pad = 10;
    const CGFloat gap = 8;
    const CGFloat buttonGap = 16;
    UIColor *gold = NineDColor(NINED_RGB_GOLD, 1.0);
    UIColor *redDark = NineDColor(NINED_RGB_RED_DARK, 1.0);

    UIView *bar = [[UIView alloc] initWithFrame:CGRectZero];
    bar.backgroundColor = NineDColor(NINED_RGB_BG, 0xC0 / 255.0);
    bar.layer.cornerRadius = 12;
    bar.layer.borderWidth = 1;
    bar.layer.borderColor = gold.CGColor;

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectZero];
    hint.text = NineDText(@"nd_edit_hint");
    hint.textColor = NineDColor(NINED_RGB_TEXT, 1.0);
    hint.font = [UIFont systemFontOfSize:14];
    hint.textAlignment = NSTextAlignmentCenter;
    hint.numberOfLines = 0;
    CGFloat maxHintWidth = MAX(120.0, MIN(420.0, self.bounds.size.width - 2 * pad - 20));
    CGSize hintSize = [hint sizeThatFits:CGSizeMake(maxHintWidth, CGFLOAT_MAX)];
    hintSize = CGSizeMake(MIN(ceil(hintSize.width), maxHintWidth), ceil(hintSize.height));

    UIButton *done = [self editButtonWithTitle:NineDText(@"nd_edit_done") background:gold textColor:redDark
                                        action:@selector(editDoneTapped:)];
    UIButton *reset = [self editButtonWithTitle:NineDText(@"nd_edit_reset") background:redDark textColor:gold
                                         action:@selector(editResetTapped:)];

    CGFloat rowWidth = done.frame.size.width + buttonGap + reset.frame.size.width;
    CGFloat rowHeight = MAX(done.frame.size.height, reset.frame.size.height);
    CGFloat contentWidth = MAX(hintSize.width, rowWidth);
    bar.frame = CGRectMake(0, 0, contentWidth + 2 * pad, pad + hintSize.height + gap + rowHeight + pad);

    hint.frame = CGRectMake(pad + (contentWidth - hintSize.width) / 2, pad, hintSize.width, hintSize.height);
    CGFloat rowX = pad + (contentWidth - rowWidth) / 2;
    CGFloat rowY = pad + hintSize.height + gap;
    done.frame = CGRectMake(rowX, rowY, done.frame.size.width, rowHeight);
    reset.frame = CGRectMake(rowX + done.frame.size.width + buttonGap, rowY, reset.frame.size.width, rowHeight);

    [bar addSubview:hint];
    [bar addSubview:done];
    [bar addSubview:reset];
    // Touches on the bar background stay on the bar (they never reach the stream)
    bar.userInteractionEnabled = YES;
    return bar;
}

- (void)editDoneTapped:(id)sender {
    [self setEditingMode:NO];
}

- (void)editResetTapped:(id)sender {
    [self resetLayout];
}

// Short message near the bottom (like an Android Toast)
- (void)showToast:(NSString *)text {
    if (_toast == nil) {
        _toast = [[UILabel alloc] initWithFrame:CGRectZero];
        _toast.userInteractionEnabled = NO;
        _toast.textAlignment = NSTextAlignmentCenter;
        _toast.numberOfLines = 0;
        _toast.font = [UIFont systemFontOfSize:14];
        _toast.textColor = NineDColor(NINED_RGB_TEXT, 1.0);
        _toast.backgroundColor = NineDColor(NINED_RGB_BG, 0.85);
        _toast.layer.cornerRadius = 8;
        _toast.clipsToBounds = YES;
    }
    _toast.text = text;
    CGFloat maxWidth = MAX(100.0, MIN(400.0, self.bounds.size.width - 40));
    CGSize textSize = [_toast sizeThatFits:CGSizeMake(maxWidth, CGFLOAT_MAX)];
    _toast.frame = CGRectMake(0, 0, MIN(ceil(textSize.width), maxWidth) + 24, ceil(textSize.height) + 12);
    _toast.center = CGPointMake(self.bounds.size.width / 2, self.bounds.size.height * 0.85);
    if (_toast.superview != self) {
        [self addSubview:_toast];
    }
    [self bringSubviewToFront:_toast];
    _toast.alpha = 1.0;

    NSUInteger generation = ++_toastGeneration;
    __weak NineDKeyOverlay *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf fadeToast:generation];
    });
}

- (void)fadeToast:(NSUInteger)generation {
    UILabel *toast = _toast;
    if (toast == nil || generation != _toastGeneration) {
        return;
    }
    [UIView animateWithDuration:0.3 animations:^{
        toast.alpha = 0.0;
    }];
}

#pragma mark - Menu / edit / special keys

- (void)haptic {
    if (_haptic == nil) {
        _haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    }
    [_haptic impactOccurred];
    [_haptic prepare];
}

- (void)toggleMenu {
    _menuOpen = !_menuOpen;
    if (!_menuOpen) {
        // Release menu keys that are still held by another finger
        for (NineDKeyView *view in _views) {
            if (view.spec.group == NINED_GROUP_MENU && view.pressedKey) {
                [view resetState];
                [self sendKeyUpNow:view.spec.vk];
            }
        }
    }
    [_prefs setBool:_menuOpen forKey:PREF_MENU_OPEN];
    [self applyVisibility];
}

- (void)toggleKeyboard {
    id<NineDKeyOverlayDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(nineDKeyOverlayToggleKeyboard:)]) {
        [delegate nineDKeyOverlayToggleKeyboard:self];
    }
}

- (void)toggleFill {
    id<NineDKeyOverlayDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(nineDKeyOverlayToggleFill:)]) {
        [delegate nineDKeyOverlayToggleFill:self];
    }
}

- (void)requestQuit {
    // Nothing may stay pressed on the PC behind the dialog
    [self releaseAll];
    id<NineDKeyOverlayDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(nineDKeyOverlayRequestQuit:)]) {
        [delegate nineDKeyOverlayRequestQuit:self];
    }
}

- (void)setEditingMode:(BOOL)edit {
    if (edit == _editing) {
        return;
    }
    if (edit) {
        // Nothing may stay pressed on the PC while keys are being moved
        [self releaseAll];
        _editing = YES;
    }
    else {
        [self savePositions];
        _editing = NO;
        _editTarget = nil;
        [self showToast:NineDText(@"nd_edit_saved")];
    }
    [self applyVisibility];
    [self setNeedsDisplayForAllKeys];
}

#pragma mark - Key view callbacks

- (void)keyViewDown:(NineDKeyView *)view {
    [self haptic];
    switch (view.spec.kind) {
        case NineDKeyKindTap:
        case NineDKeyKindHold:
            [self keyDown:view.spec];
            break;
        case NineDKeyKindLatchMod:
            [self modifierDown:view];
            break;
        default:
            // Toggles act on release; the stick sends its arrows itself
            break;
    }
}

- (void)keyViewUp:(NineDKeyView *)view wasPressed:(BOOL)wasPressed cancelled:(BOOL)cancelled {
    NineDKeySpec *spec = view.spec;
    switch (spec.kind) {
        case NineDKeyKindTap:
        case NineDKeyKindHold:
            if (wasPressed) {
                [self keyUp:spec downTime:view.downTime];
            }
            break;
        case NineDKeyKindLatchMod:
            if (wasPressed) {
                [self modifierUp:view heldTime:[NSProcessInfo processInfo].systemUptime - view.downTime];
            }
            break;
        case NineDKeyKindCameraStick:
            // The view already released its arrows
            break;
        case NineDKeyKindMenuToggle:
            if (wasPressed && !cancelled) {
                [self toggleMenu];
            }
            break;
        case NineDKeyKindEditToggle:
            if (wasPressed && !cancelled) {
                [self setEditingMode:YES];
            }
            break;
        case NineDKeyKindKeyboardToggle:
            if (wasPressed && !cancelled) {
                [self toggleKeyboard];
            }
            break;
        case NineDKeyKindFillToggle:
            if (wasPressed && !cancelled) {
                [self toggleFill];
            }
            break;
        case NineDKeyKindQuit:
            if (wasPressed && !cancelled) {
                [self requestQuit];
            }
            break;
    }
}

// Edit mode: drag a key to move it, drag its bottom-right corner to resize it.
// Tapping the edit key (without dragging) leaves edit mode.
- (void)editTouchBegan:(NineDKeyView *)view touch:(UITouch *)touch {
    _editTarget = view;
    _editStartPoint = [touch locationInView:self];
    _editStartFrame = view.frame;
    _editMoved = NO;
    CGPoint inView = [touch locationInView:view];
    _editResizing = inView.x >= view.bounds.size.width * 0.7 && inView.y >= view.bounds.size.height * 0.7;
}

- (void)editTouchMoved:(NineDKeyView *)view touch:(UITouch *)touch {
    CGFloat w = _builtSize.width;
    CGFloat h = _builtSize.height;
    if (_editTarget != view || w <= 0 || h <= 0) {
        return;
    }

    CGPoint point = [touch locationInView:self];
    CGFloat dx = point.x - _editStartPoint.x;
    CGFloat dy = point.y - _editStartPoint.y;
    if (!_editMoved && fabs(dx) < TOUCH_SLOP && fabs(dy) < TOUCH_SLOP) {
        return;
    }
    _editMoved = YES;

    CGRect frame = view.frame;
    if (_editResizing) {
        // Keep it round: one size from the larger drag direction
        CGFloat size = _editStartFrame.size.width + round(MAX(dx, dy));
        size = NineDClamp(size, round(h * MIN_EDIT_SIZE), round(h * MAX_EDIT_SIZE));
        size = MIN(size, MIN(w - frame.origin.x, h - frame.origin.y));
        size = MAX(1.0, size);
        frame.size = CGSizeMake(size, size);
    }
    else {
        frame.origin.x = NineDClamp(_editStartFrame.origin.x + round(dx), 0, w - frame.size.width);
        frame.origin.y = NineDClamp(_editStartFrame.origin.y + round(dy), 0, h - frame.size.height);
    }
    view.frame = frame;
    [view setNeedsDisplay];
}

- (void)editTouchEnded:(NineDKeyView *)view cancelled:(BOOL)cancelled {
    if (!cancelled && _editTarget == view && !_editMoved && view.spec.kind == NineDKeyKindEditToggle) {
        _editTarget = nil;
        [self setEditingMode:NO];
        return;
    }
    _editTarget = nil;
}

#pragma mark - Keys

// Same encoding as KeyboardSupport and the Android app: 0x8000 | VK = Windows
// virtual-key code, flags 0 = normalized (US layout) key
- (void)sendKey:(int)vk down:(BOOL)down modifiers:(uint8_t)modifiers {
    if (vk == 0) {
        return;
    }
    LiSendKeyboardEvent((short)(0x8000 | (vk & 0xFF)),
                        down ? KEY_ACTION_DOWN : KEY_ACTION_UP,
                        (char)modifiers);
}

// Modifiers that are really down on the PC right now
- (uint8_t)hostMods {
    return (uint8_t)(_latchedMods & ~_suspendedMods);
}

- (void)keyDown:(NineDKeySpec *)spec {
    int vk = spec.vk;
    if (vk == 0) {
        return;
    }
    NSNumber *key = @(vk);
    if (_pendingKeyUps[key] != nil) {
        // Quick second tap while the first tap's stretched KEY_UP is still waiting:
        // finish that tap now, then press again (otherwise this press would be lost)
        [_pendingKeyUps removeObjectForKey:key];
        [self finishKeyUp:vk];
    }
    if ([_heldVks containsObject:key]) {
        return;
    }

    // Lift latched modifiers that must not combine with this key, then press it
    uint8_t suspend = (uint8_t)(NineDModsToSuspend(vk) & _latchedMods);
    if (suspend != 0) {
        _suspendedFor[key] = @(suspend);
        [self updateSuspendedMods];
    }
    [_heldVks addObject:key];
    [self sendKey:vk down:YES modifiers:[self hostMods]];

    if ((_latchedMods & MODIFIER_CTRL) != 0 && !_ctrlLocked) {
        _ctrlOneShotUsed = YES;
    }
}

- (void)keyUp:(NineDKeySpec *)spec downTime:(NSTimeInterval)downTime {
    int vk = spec.vk;
    if (vk == 0) {
        return;
    }
    NSTimeInterval held = [NSProcessInfo processInfo].systemUptime - downTime;
    if (held >= MIN_HOLD_TIME) {
        [self finishKeyUp:vk];
    }
    else {
        // Too short for the game to notice: keep it down a little longer
        NSNumber *token = @(++_nextToken);
        _pendingKeyUps[@(vk)] = token;
        __weak NineDKeyOverlay *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((MIN_HOLD_TIME - held) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakSelf firePendingKeyUp:vk token:token];
        });
    }
}

- (void)firePendingKeyUp:(int)vk token:(NSNumber *)token {
    NSNumber *key = @(vk);
    NSNumber *current = _pendingKeyUps[key];
    if (current == nil || ![current isEqualToNumber:token]) {
        // Cancelled (released already, or replaced by a newer tap)
        return;
    }
    [_pendingKeyUps removeObjectForKey:key];
    [self finishKeyUp:vk];
}

// Brings the PC's modifier keys in line with _suspendedFor: lifts the latched
// modifiers that a held key needs lifted, and presses again the ones no longer needed.
- (void)updateSuspendedMods {
    uint8_t wanted = 0;
    for (NSNumber *mods in _suspendedFor.allValues) {
        wanted |= mods.unsignedCharValue;
    }
    wanted &= _latchedMods;

    const uint8_t bits[3] = {MODIFIER_CTRL, MODIFIER_ALT, MODIFIER_SHIFT};
    for (int i = 0; i < 3; i++) {
        uint8_t bit = bits[i];
        BOOL isSuspended = (_suspendedMods & bit) != 0;
        BOOL shouldSuspend = (wanted & bit) != 0;
        if (shouldSuspend && !isSuspended) {
            _suspendedMods |= bit;
            [self sendKey:NineDVkForModifier(bit) down:NO modifiers:[self hostMods]];
        }
        else if (!shouldSuspend && isSuspended) {
            _suspendedMods &= (uint8_t)~bit;
            if ((_latchedMods & bit) != 0) {
                // Still latched: press it again on the PC
                [self sendKey:NineDVkForModifier(bit) down:YES modifiers:[self hostMods]];
            }
        }
    }
}

- (void)finishKeyUp:(int)vk {
    [self sendKeyUpNow:vk];

    // One-shot Ctrl: released after the key it was combined with
    if (_ctrlOneShotUsed && !_ctrlLocked && (_latchedMods & MODIFIER_CTRL) != 0 && ![self anyNonModifierHeld]) {
        _ctrlOneShotUsed = NO;
        [self releaseModifier:MODIFIER_CTRL];
    }
}

- (void)sendKeyUpNow:(int)vk {
    NSNumber *key = @(vk);
    if ([_heldVks containsObject:key]) {
        [_heldVks removeObject:key];
        // Key up carries the modifiers that are still held (same as a real keyboard)
        [self sendKey:vk down:NO modifiers:[self hostMods]];
    }
    if (_suspendedFor[key] != nil) {
        [_suspendedFor removeObjectForKey:key];
        // Press latched modifiers again once no held key needs them lifted
        [self updateSuspendedMods];
    }
}

- (BOOL)anyNonModifierHeld {
    for (NSNumber *key in _heldVks) {
        int vk = key.intValue;
        // Modifiers and the camera arrows do not keep a one-shot Ctrl alive
        if (!NineDIsModifierVk(vk) && !NineDIsArrowVk(vk)) {
            return YES;
        }
    }
    return NO;
}

#pragma mark - Modifiers

- (void)modifierDown:(NineDKeyView *)view {
    NineDKeySpec *spec = view.spec;
    uint8_t bit = spec.modBit;
    if ((_latchedMods & bit) != 0) {
        // Tapping a latched modifier releases it (and any lock)
        [self releaseModifier:bit];
        [view setLatched:NO locked:NO];
        return;
    }

    _latchedMods |= bit;
    [_heldVks addObject:@(spec.vk)];

    // A key that must not combine with this modifier is still held (e.g. Tab while Alt
    // is tapped): keep the modifier up on the PC until that key is released
    BOOL suspend = NO;
    for (NSNumber *held in [_heldVks array]) {
        if ((NineDModsToSuspend(held.intValue) & bit) != 0) {
            NSNumber *old = _suspendedFor[held];
            uint8_t mods = (uint8_t)((old != nil ? old.unsignedCharValue : 0) | bit);
            _suspendedFor[held] = @(mods);
            suspend = YES;
        }
    }
    if (suspend) {
        _suspendedMods |= bit;
    }
    else {
        [self sendKey:spec.vk down:YES modifiers:[self hostMods]];
    }
    if (bit == MODIFIER_CTRL) {
        _ctrlLocked = NO;
        _ctrlOneShotUsed = NO;
    }
    [view setLatched:YES locked:NO];
}

- (void)modifierUp:(NineDKeyView *)view heldTime:(NSTimeInterval)heldTime {
    NineDKeySpec *spec = view.spec;
    if (spec.modBit == MODIFIER_CTRL && (_latchedMods & MODIFIER_CTRL) != 0 && heldTime >= CTRL_LOCK_TIME) {
        // Long press: Ctrl stays down until tapped again
        _ctrlLocked = YES;
        [view setLatched:YES locked:YES];
    }
}

- (void)releaseModifier:(uint8_t)modBit {
    if ((_latchedMods & modBit) == 0) {
        return;
    }
    _latchedMods &= (uint8_t)~modBit;
    int vk = NineDVkForModifier(modBit);
    BOOL wasSuspended = (_suspendedMods & modBit) != 0;
    _suspendedMods &= (uint8_t)~modBit;
    NSNumber *key = @(vk);
    if ([_heldVks containsObject:key]) {
        [_heldVks removeObject:key];
        if (!wasSuspended) {
            // (A suspended modifier is already up on the PC)
            [self sendKey:vk down:NO modifiers:[self hostMods]];
        }
    }
    if (modBit == MODIFIER_CTRL) {
        _ctrlLocked = NO;
        _ctrlOneShotUsed = NO;
    }
    for (NineDKeyView *view in _views) {
        if (view.spec.kind == NineDKeyKindLatchMod && view.spec.modBit == modBit) {
            [view setLatched:NO locked:NO];
        }
    }
}

#pragma mark - Camera stick

// The stick only sends while the keys are on screen and not being edited
- (BOOL)stickInputAllowed {
    return !_destroyed && _shown && !_editing;
}

- (void)stickMovedDirs:(int)dirs strength:(CGFloat)strength {
    if (![self stickInputAllowed]) {
        // Destroyed, hidden or in edit mode: same as a released stick, so nothing is
        // pressed and no pulse timer starts again (a finger may still be on the stick)
        dirs = 0;
    }
    if (dirs == 0) {
        // Finger lifted or back in the dead zone
        [self stopStickPulse];
        [self sendStickDirs:0];
        [self resetStickState];
        return;
    }

    BOOL starting = (_stickWantedDirs == 0);
    if (starting) {
        // Read the setting once per push (it is changed outside the stream)
        NineDCameraSpeed speed = [NineDMobile cameraSpeed];
        _stickMaxDuty = STICK_MAX_DUTY[(NSInteger)speed];
    }
    double push = MAX(0.0, MIN(1.0, (double)strength));
    double response = STICK_MIN_RESPONSE + (1.0 - STICK_MIN_RESPONSE) * push * push;
    _stickDuty = MAX(0.0, MIN(1.0, _stickMaxDuty * response));
    _stickWantedDirs = dirs;
    NSTimeInterval now = [NSProcessInfo processInfo].systemUptime;

    if (_stickDuty >= 0.999) {
        // Full speed: just hold the arrows (follows a new direction at once)
        [self stopStickPulse];
        _stickPressing = NO;
        [self sendStickDirs:dirs];
        return;
    }

    if (_stickTimer == nil) {
        // A fresh push (or the end of a full speed hold) starts with a press, so the
        // camera answers at once
        [self startStickPressAt:now];
        return;
    }

    if (_stickPressing) {
        if (dirs != _stickPressDirs) {
            // New direction during a press: switch the arrows now and give the new
            // ones a full press, up to STICK_PRESS_MAX_TIME for the whole press (the
            // gap after it grows with it, so the speed stays)
            [self sendStickDirs:dirs];
            _stickPressDirs = dirs;
            NSTimeInterval end = MIN(now + STICK_PRESS_TIME, _stickPressStart + STICK_PRESS_MAX_TIME);
            if (end > _stickPressEnd) {
                _stickPressEnd = end;
                [self scheduleStickTimerAt:end now:now];
            }
        }
        return;
    }

    // In the rest gap
    if ((dirs & _stickPressDirs) == 0) {
        // A clearly new direction (no arrow in common with the last press): press it
        // at once instead of waiting for the end of the gap
        [self startStickPressAt:now];
        return;
    }
    // Same or next-door direction (shares an arrow), maybe another push: keep the
    // gap so the speed stays on the curve; the next press uses the new arrows
    // (_stickWantedDirs). The gap follows the new duty
    NSTimeInterval gapEnd = _stickGapStart + [self stickGapAfterPress:_stickLastPressLen];
    if (gapEnd <= now) {
        [self startStickPressAt:now];
    }
    else {
        [self scheduleStickTimerAt:gapEnd now:now];
    }
}

// Rest gap after a press of pressLen seconds, so that press / (press + gap) = duty
- (NSTimeInterval)stickGapAfterPress:(NSTimeInterval)pressLen {
    double duty = MAX(0.01, MIN(1.0, _stickDuty));
    return pressLen * (1.0 - duty) / duty;
}

// Puts the wanted arrows down for one fixed-length press
- (void)startStickPressAt:(NSTimeInterval)now {
    [self sendStickDirs:_stickWantedDirs];
    _stickPressing = YES;
    _stickPressDirs = _stickWantedDirs;
    _stickPressStart = now;
    _stickPressEnd = now + STICK_PRESS_TIME;
    [self scheduleStickTimerAt:_stickPressEnd now:now];
}

// (Re)arms the one-shot timer that ends the current press or gap at the given
// systemUptime
- (void)scheduleStickTimerAt:(NSTimeInterval)when now:(NSTimeInterval)now {
    NSTimeInterval delay = MAX(0.0, when - now);
    if (_stickTimer != nil && _stickTimer.isValid) {
        _stickTimer.fireDate = [NSDate dateWithTimeIntervalSinceNow:delay];
        return;
    }
    __weak NineDKeyOverlay *weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:delay repeats:NO block:^(NSTimer *t) {
        [weakSelf stickTimerFired:t];
    }];
    timer.tolerance = 0.003;
    // Common modes: keeps pulsing while UIKit tracks touches
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    _stickTimer = timer;
}

- (void)stopStickPulse {
    [_stickTimer invalidate];
    _stickTimer = nil;
}

// Clears the pulse state (the arrows themselves are released by the caller)
- (void)resetStickState {
    _stickWantedDirs = 0;
    _stickDuty = 0;
    _stickPressing = NO;
    _stickPressStart = 0;
    _stickPressEnd = 0;
    _stickPressDirs = 0;
    _stickGapStart = 0;
    _stickLastPressLen = 0;
}

// End of a press (start the rest gap) or of a rest gap (start the next press)
- (void)stickTimerFired:(NSTimer *)timer {
    if (timer != _stickTimer) {
        // Stopped or replaced meanwhile
        return;
    }
    // A one-shot timer is finished once it has fired; a new one is made when needed
    _stickTimer = nil;

    if (![self stickInputAllowed] || _stickWantedDirs == 0) {
        [self sendStickDirs:0];
        [self resetStickState];
        return;
    }

    NSTimeInterval now = [NSProcessInfo processInfo].systemUptime;
    if (_stickPressing) {
        // Press done: lift the arrows for a gap sized from how long they were down
        _stickPressing = NO;
        _stickLastPressLen = MAX(STICK_PRESS_TIME, now - _stickPressStart);
        _stickGapStart = now;
        [self sendStickDirs:0];
        [self scheduleStickTimerAt:now + [self stickGapAfterPress:_stickLastPressLen] now:now];
    }
    else {
        [self startStickPressAt:now];
    }
}

// Puts the arrows of newDirs down on the PC and lifts the others
- (void)sendStickDirs:(int)newDirs {
    int oldDirs = _stickSentDirs;
    if (newDirs == oldDirs) {
        return;
    }
    _stickSentDirs = newDirs;

    const int dirs[4] = {NINED_DIR_LEFT, NINED_DIR_UP, NINED_DIR_RIGHT, NINED_DIR_DOWN};
    const int vks[4] = {NINED_VK_LEFT, NINED_VK_UP, NINED_VK_RIGHT, NINED_VK_DOWN};

    // Releases first, then presses, so diagonals change cleanly
    for (int i = 0; i < 4; i++) {
        if ((oldDirs & dirs[i]) != 0 && (newDirs & dirs[i]) == 0) {
            [self sendKeyUpNow:vks[i]];
        }
    }
    for (int i = 0; i < 4; i++) {
        NSNumber *key = @(vks[i]);
        if ((oldDirs & dirs[i]) == 0 && (newDirs & dirs[i]) != 0 && ![_heldVks containsObject:key]) {
            [_heldVks addObject:key];
            [self sendKey:vks[i] down:YES modifiers:[self hostMods]];
        }
    }
}

#pragma mark - Release

- (void)releaseAll {
    // Pending stretched KEY_UPs become no-ops; the keys are released below
    [_pendingKeyUps removeAllObjects];

    // Stop the camera stick pulses; its arrows are in _heldVks and released below
    [self stopStickPulse];
    _stickSentDirs = 0;
    [self resetStickState];

    // Normal keys first, modifiers last
    NSMutableArray<NSNumber *> *mods = [NSMutableArray array];
    for (NSNumber *key in [_heldVks array]) {
        int vk = key.intValue;
        if (NineDIsModifierVk(vk)) {
            [mods addObject:key];
        }
        else {
            [self sendKey:vk down:NO modifiers:[self hostMods]];
        }
    }
    [_heldVks removeAllObjects];
    for (NSNumber *key in mods) {
        // Also for a suspended (already lifted) modifier: an extra KEY_UP is harmless
        [self sendKey:key.intValue down:NO modifiers:0];
    }
    _latchedMods = 0;
    _suspendedMods = 0;
    [_suspendedFor removeAllObjects];
    _ctrlLocked = NO;
    _ctrlOneShotUsed = NO;

    for (NineDKeyView *view in _views) {
        [view resetState];
    }
}

@end

#endif
