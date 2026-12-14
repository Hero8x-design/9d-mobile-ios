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

// Camera pad = drag with the right mouse button held, like on the PC. In the main game
// the camera turns only while the right button is down: 0.25 degree per mouse count
// (DirectInput relative motion, XProc_MainGame.cpp OnMousePoll), and a right click
// without movement does nothing in the 3D world. But the game does not hide or lock
// the cursor: it drifts with the motion, and game windows act on the right button
// under the cursor (bag: sell / use the item when the button is released, quick slots:
// use, buffs: cancel). So the cursor is parked on a safe point before the button goes
// down, and parked again before it drifts far.

// Finger movement (points) before a touch on the pad becomes a drag. A tap sends nothing.
static const CGFloat CAMERA_DRAG_SLOP = 8.0;
// Mouse counts per point of finger movement at "Normal": 0.5 degree per point
// (300 points across turn the camera about 150 degrees)
static const double CAMERA_COUNTS_PER_POINT = 2.0;
// Drag speed multiplier by NineDCameraSpeed (Slow / Normal / Fast)
static const double CAMERA_SPEED_FACTOR[3] = {0.6, 1.0, 1.6};
// Safe points where the cursor is parked before the right button goes down, as
// fractions of the video: above the character, below the target / zone windows at the
// top center, away from the bars, chat, minimap, party and buff windows. Two points
// (about 19 px apart at 1920 wide) are used in turn, so two presses in a row are never
// a double click (a right double click on another player opens the party menu).
static const double CAMERA_PARK_X[2] = {0.50, 0.51};
// A little lower than a third of the height: the cursor may drift further up than down
// before a repark (see CAMERA_DRIFT_*), and the target / zone windows are at the top
static const double CAMERA_PARK_Y = 0.36;
// Reference size of the parked position (position = fraction * reference)
static const short CAMERA_PARK_REF = 10000;
// Wait after parking the cursor before pressing the right button: the game reads the
// cursor position from window messages and remembers "cursor on the game" for 50 ms
static const NSTimeInterval CAMERA_PRESS_DELAY = 0.050;
// Wait after releasing the right button before the cursor is moved, so the game
// handles the release where the button was held
static const NSTimeInterval CAMERA_RELEASE_DELAY = 0.040;
// Counts sent on each axis since the right button went down, as a path length (every
// count adds, whatever its direction), after which the cursor is parked again (release,
// park, press) before it can drift onto a game window. The camera keeps the rest of the
// movement and goes on after the new press.
// Path length, not the net total: Windows moves the cursor by accelerated pixels
// ("Enhance pointer precision" applies to the relative moves Sunshine sends) while the
// camera gets the exact counts, so a fast swipe one way and a slow swipe back cancel in
// counts but not on the screen. With an acceleration gain g, the cursor stays within
// g * CAMERA_DRIFT_* pixels of the safe point.
static const int CAMERA_DRIFT_X = 200;
static const int CAMERA_DRIFT_Y = 80;

// Camera pad steps
typedef NS_ENUM(NSInteger, NineDCameraState) {
    // No finger, or everything released
    NineDCameraStateIdle = 0,
    // Finger down but not moved past CAMERA_DRAG_SLOP yet: nothing sent
    NineDCameraStateArmed,
    // Cursor parked, waiting CAMERA_PRESS_DELAY to press the right button
    NineDCameraStateParking,
    // Right button down: finger movement is sent as mouse motion
    NineDCameraStateDragging,
    // Right button released to park again, waiting CAMERA_RELEASE_DELAY to move the cursor
    NineDCameraStateReparking,
    // A finger is on the stream (it moves the cursor and clicks there): right button up,
    // pad motion ignored. Goes on (park, press) CAMERA_RELEASE_DELAY after the last
    // stream finger is lifted, if the pad finger is still down.
    NineDCameraStateSuspended,
};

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

static int NineDClampInt(int value, int lo, int hi) {
    if (hi < lo) {
        return lo;
    }
    return MAX(lo, MIN(hi, value));
}

// Latched modifiers the PC must not see together with this overlay key
static uint8_t NineDModsToSuspend(int vk) {
    if (NineDIsModifierVk(vk)) {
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
    // The stream's on-screen keyboard is open: keys hidden (with nothing held) until it closes
    BOOL _keyboardOpen;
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

    // Camera pad (right mouse button drag)
    NineDCameraState _camState;
    // Finger position at touch down and at the last move (pad view points)
    CGPoint _camDownPoint;
    CGPoint _camLastPoint;
    // Mouse counts per point for this drag (from the "Camera speed" setting)
    double _camScale;
    // Motion not sent yet, in counts (keeps the fraction, so slow drags still move)
    double _camPendingX;
    double _camPendingY;
    // Path length in counts sent on each axis since the right button went down
    // (bounds how far the cursor can have drifted, see CAMERA_DRIFT_*)
    int _camPathX;
    int _camPathY;
    // Which of the two park points the next press uses
    NSUInteger _camParkIndex;
    // Bumped to cancel the pending park / press step and the pending cursor restore
    NSUInteger _camPhaseToken;
    NSUInteger _camRestoreToken;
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

        // Fingers put on / lifted from the stream (posted by StreamView before it sends
        // the touch to the PC), so the camera pad can let go of the right button first
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(streamTouchesChanged:)
                                                     name:NineDStreamTouchesChangedNotification
                                                   object:nil];

        // The stream's on-screen keyboard opens / closes (posted by StreamView)
        _keyboardOpen = [NineDMobile streamKeyboardVisible];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(streamKeyboardChanged:)
                                                     name:NineDStreamKeyboardChangedNotification
                                                   object:nil];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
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
    // Out of the way while the on-screen keyboard is open
    BOOL on = _shown && !_keyboardOpen;
    for (NineDKeyView *view in _views) {
        // Menu keys are forced visible while editing so they can be placed
        BOOL visible = on && (view.spec.group == NINED_GROUP_ALWAYS || _menuOpen || _editing);
        view.hidden = !visible;
    }
    _editBar.hidden = !(on && _editing);
    self.hidden = !on;
}

// The stream's on-screen keyboard opened (keys hide, everything held is let go first:
// keys, latched Ctrl / Alt, the camera pad's right button) or closed (keys come back)
- (void)streamKeyboardChanged:(NSNotification *)note {
    if (_destroyed) {
        return;
    }
    BOOL open = [NineDMobile streamKeyboardVisible];
    if (open == _keyboardOpen) {
        return;
    }
    if (open) {
        [self releaseAll];
        if (_editing) {
            // Keep what was moved so far, like leaving the stream does
            [self savePositions];
            _editing = NO;
            _editTarget = nil;
            [self setNeedsDisplayForAllKeys];
        }
    }
    _keyboardOpen = open;
    [self applyVisibility];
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
            // Toggles act on release; the camera pad sends through cameraPad*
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
            // The view already ended the drag (cameraPadEnded:)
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
        // Modifiers do not keep a one-shot Ctrl alive
        if (!NineDIsModifierVk(vk)) {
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

#pragma mark - Camera pad

// The pad only sends while the keys are on screen (not under the keyboard) and not being edited
- (BOOL)cameraInputAllowed {
    return !_destroyed && _shown && !_keyboardOpen && !_editing;
}

- (void)cameraPadBegan:(NineDKeyView *)view point:(CGPoint)point {
    if (_camState != NineDCameraStateIdle) {
        // (Only one finger owns the pad, so this should not happen) end the old drag
        [self cameraEndDrag];
    }
    if (![self cameraInputAllowed]) {
        return;
    }
    _camState = NineDCameraStateArmed;
    _camDownPoint = point;
    _camLastPoint = point;
    _camPendingX = 0;
    _camPendingY = 0;
    // Read the setting once per drag (it is changed outside the stream)
    NSInteger speed = (NSInteger)[NineDMobile cameraSpeed];
    if (speed < 0 || speed > 2) {
        speed = (NSInteger)NineDCameraSpeedNormal;
    }
    _camScale = CAMERA_COUNTS_PER_POINT * CAMERA_SPEED_FACTOR[speed];
}

- (void)cameraPadMoved:(NineDKeyView *)view point:(CGPoint)point {
    if (_camState == NineDCameraStateIdle) {
        // Released meanwhile (hide, edit mode, app in background...): the finger has
        // to be lifted and put down again
        return;
    }
    if (![self cameraInputAllowed]) {
        [self cameraReleaseNow];
        return;
    }

    if (_camState == NineDCameraStateArmed) {
        CGFloat dx = point.x - _camDownPoint.x;
        CGFloat dy = point.y - _camDownPoint.y;
        if (sqrt(dx * dx + dy * dy) < CAMERA_DRAG_SLOP) {
            return;
        }
        // A real drag: the movement so far counts too, so the camera follows the finger
        _camPendingX += dx * _camScale;
        _camPendingY += dy * _camScale;
        _camLastPoint = point;
        [self cameraStartDrag];
        return;
    }

    if (_camState == NineDCameraStateSuspended) {
        // The stream finger owns the cursor: this motion is dropped, the camera goes on
        // from here once the stream is free again
        _camLastPoint = point;
        return;
    }

    // Finger right = camera turns right, finger down = camera tilts down (same as the
    // mouse on the PC). While parking, the motion waits in _camPending*.
    _camPendingX += (point.x - _camLastPoint.x) * _camScale;
    _camPendingY += (point.y - _camLastPoint.y) * _camScale;
    _camLastPoint = point;
    if (_camState == NineDCameraStateDragging) {
        [self cameraFlush];
    }
}

- (void)cameraPadEnded:(NineDKeyView *)view {
    [self cameraEndDrag];
}

- (void)cameraStartDrag {
    // A cursor restore of the previous drag that is still waiting is not needed any more
    _camRestoreToken++;
    if ([NineDMobile streamTouchCount] > 0) {
        // A finger is already on the stream: do not move the cursor from under it, start
        // once it is lifted (nothing was sent yet, the button is up)
        _camState = NineDCameraStateSuspended;
        _camPhaseToken++;
        _camPendingX = 0;
        _camPendingY = 0;
        return;
    }
    [self cameraParkAndPress];
}

// Moves the cursor to the next safe point and presses the right button a little later
// (never while a finger is on the stream: it waits in Suspended until the stream is free)
- (void)cameraParkAndPress {
    if ([NineDMobile streamTouchCount] > 0) {
        [self cameraSuspend];
        return;
    }
    NSUInteger index = _camParkIndex % 2;
    _camParkIndex = (index + 1) % 2;
    LiSendMousePositionEvent((short)lround(CAMERA_PARK_X[index] * CAMERA_PARK_REF),
                             (short)lround(CAMERA_PARK_Y * CAMERA_PARK_REF),
                             CAMERA_PARK_REF, CAMERA_PARK_REF);
    _camState = NineDCameraStateParking;

    NSUInteger token = ++_camPhaseToken;
    __weak NineDKeyOverlay *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(CAMERA_PRESS_DELAY * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf cameraPressStep:token];
    });
}

- (void)cameraPressStep:(NSUInteger)token {
    if (token != _camPhaseToken || _camState != NineDCameraStateParking) {
        // Finger lifted or everything released meanwhile
        return;
    }
    if (![self cameraInputAllowed]) {
        [self cameraReleaseNow];
        return;
    }
    if ([NineDMobile streamTouchCount] > 0) {
        // A stream finger came down meanwhile: the cursor is under it now, so no press
        [self cameraSuspend];
        return;
    }
    LiSendMouseButtonEvent(BUTTON_ACTION_PRESS, BUTTON_RIGHT);
    _camState = NineDCameraStateDragging;
    _camPathX = 0;
    _camPathY = 0;
    // Motion made while parking
    [self cameraFlush];
}

// Sends the whole counts of the pending motion (one packet per touch event), but never
// more than the cursor may drift; parks again when that limit stops the motion
- (void)cameraFlush {
    if (_camState != NineDCameraStateDragging) {
        return;
    }
    // Whole counts only; the fraction stays for the next move
    int wantX = (int)_camPendingX;
    int wantY = (int)_camPendingY;
    // Room left on each axis: motion back does not give room back (see CAMERA_DRIFT_*)
    int roomX = MAX(0, CAMERA_DRIFT_X - _camPathX);
    int roomY = MAX(0, CAMERA_DRIFT_Y - _camPathY);
    int sendX = NineDClampInt(wantX, -roomX, roomX);
    int sendY = NineDClampInt(wantY, -roomY, roomY);
    if (sendX != 0 || sendY != 0) {
        LiSendMouseMoveEvent((short)sendX, (short)sendY);
        _camPendingX -= sendX;
        _camPendingY -= sendY;
        _camPathX += abs(sendX);
        _camPathY += abs(sendY);
    }
    if (sendX != wantX || sendY != wantY) {
        // The cursor went as far as allowed: park it again, the rest follows after
        [self cameraRepark];
    }
}

// Releases the right button, then (after CAMERA_RELEASE_DELAY) parks and presses again
- (void)cameraRepark {
    LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, BUTTON_RIGHT);
    _camState = NineDCameraStateReparking;

    NSUInteger token = ++_camPhaseToken;
    __weak NineDKeyOverlay *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(CAMERA_RELEASE_DELAY * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf cameraReparkStep:token];
    });
}

- (void)cameraReparkStep:(NSUInteger)token {
    if (token != _camPhaseToken || _camState != NineDCameraStateReparking) {
        return;
    }
    if (![self cameraInputAllowed]) {
        [self cameraReleaseNow];
        return;
    }
    [self cameraParkAndPress];
}

// Finger lifted or cancelled: lets go of the right button, then puts the cursor back
// where the stream input last put it (a tap without movement sends nothing at all)
- (void)cameraEndDrag {
    NineDCameraState state = _camState;
    _camState = NineDCameraStateIdle;
    _camPhaseToken++;
    _camPendingX = 0;
    _camPendingY = 0;

    switch (state) {
        case NineDCameraStateIdle:
        case NineDCameraStateArmed:
            break;
        case NineDCameraStateParking:
            // Parked but the button never went down
            [self cameraRestoreCursorAfter:0];
            break;
        case NineDCameraStateDragging:
            LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, BUTTON_RIGHT);
            [self cameraRestoreCursorAfter:CAMERA_RELEASE_DELAY];
            break;
        case NineDCameraStateReparking:
            // The button is already up (released less than CAMERA_RELEASE_DELAY ago)
            [self cameraRestoreCursorAfter:CAMERA_RELEASE_DELAY];
            break;
        case NineDCameraStateSuspended:
            // The button is already up and the cursor is where the stream finger put it
            // (that finger may still be down): leave it there
            break;
    }
}

- (void)cameraRestoreCursorAfter:(NSTimeInterval)delay {
    NSUInteger token = ++_camRestoreToken;
    if (delay <= 0) {
        [self cameraRestoreStep:token];
        return;
    }
    __weak NineDKeyOverlay *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf cameraRestoreStep:token];
    });
}

- (void)cameraRestoreStep:(NSUInteger)token {
    if (token != _camRestoreToken || _destroyed) {
        // A new drag started (it parks the cursor itself), or everything was released
        return;
    }
    short x = 0, y = 0, refWidth = 0, refHeight = 0;
    if ([NineDMobile getHostCursorX:&x y:&y refWidth:&refWidth refHeight:&refHeight]) {
        // Not through StreamView, so the remembered position stays the stream's own
        LiSendMousePositionEvent(x, y, refWidth, refHeight);
    }
    // Else (relative touch mode) the cursor just stays on the safe point
}

// Stops the pad at once: right button up if it is down, no restore, nothing pending.
// Used by releaseAll (hide, destroy, edit mode, quit dialog, focus loss, rebuild).
- (void)cameraReleaseNow {
    if (_camState == NineDCameraStateDragging) {
        LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, BUTTON_RIGHT);
    }
    _camState = NineDCameraStateIdle;
    _camPhaseToken++;
    _camRestoreToken++;
    _camPendingX = 0;
    _camPendingY = 0;
    _camPathX = 0;
    _camPathY = 0;
}

#pragma mark - Camera pad and stream fingers

// The stream input (StreamView) moves the cursor to a finger on the stream and clicks
// there. The right button of the pad must never be down at that moment: the cursor
// would land with it held on whatever window the finger touched (bag, quick slots...
// act on the right button release), and the camera would jump. StreamView posts this
// before it sends the touch down to the PC, and again when a stream finger is lifted.
- (void)streamTouchesChanged:(NSNotification *)note {
    if (_destroyed) {
        return;
    }
    if ([NineDMobile streamTouchCount] > 0) {
        [self cameraSuspend];
    }
    else if (_camState == NineDCameraStateSuspended) {
        [self cameraScheduleResume];
    }
}

// Lets go of the right button (if down) and waits for the stream to be free.
// Nothing to do when no drag runs (Idle) or nothing was sent yet (Armed: the drag start
// checks the stream itself).
- (void)cameraSuspend {
    switch (_camState) {
        case NineDCameraStateIdle:
        case NineDCameraStateArmed:
            return;
        case NineDCameraStateDragging:
            LiSendMouseButtonEvent(BUTTON_ACTION_RELEASE, BUTTON_RIGHT);
            break;
        case NineDCameraStateParking:
        case NineDCameraStateReparking:
        case NineDCameraStateSuspended:
            // The button is up; only the pending park / press / resume step is cancelled
            break;
    }
    _camState = NineDCameraStateSuspended;
    // No press, repark or resume step may run any more
    _camPhaseToken++;
    // A cursor restore still waiting from an earlier drag would move the cursor away
    // from under the stream finger
    _camRestoreToken++;
    _camPendingX = 0;
    _camPendingY = 0;
}

// The last stream finger was lifted while the pad finger is still down: park and press
// again, after CAMERA_RELEASE_DELAY so the game handles that finger's click (sent right
// after this by the stream input) where it was
- (void)cameraScheduleResume {
    NSUInteger token = ++_camPhaseToken;
    __weak NineDKeyOverlay *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(CAMERA_RELEASE_DELAY * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf cameraResumeStep:token];
    });
}

- (void)cameraResumeStep:(NSUInteger)token {
    if (token != _camPhaseToken || _camState != NineDCameraStateSuspended) {
        // Pad finger lifted, a new stream finger came down, or everything released
        return;
    }
    if (![self cameraInputAllowed]) {
        [self cameraReleaseNow];
        return;
    }
    // (Parks only if the stream is still free, else stays Suspended)
    _camPendingX = 0;
    _camPendingY = 0;
    [self cameraParkAndPress];
}

#pragma mark - Release

- (void)releaseAll {
    // Pending stretched KEY_UPs become no-ops; the keys are released below
    [_pendingKeyUps removeAllObjects];

    // Camera pad: right mouse button up, no pending park / press / restore
    [self cameraReleaseNow];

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
