//
//  NineDKeyOverlay.m
//  Moonlight
//
//  9D Mobile: manager of the on-screen 9D keys shown over the stream
//  (port of NineDKeyOverlay.java). Everything here runs on the main thread.
//

#import "NineDKeyOverlay.h"

#if TARGET_OS_IOS

#import <QuartzCore/QuartzCore.h>
#import "NineDKeyView.h"
#import "NineDKeyDefaults.h"
#import "NineDMobile.h"

#include <Limelight.h>

NSString *const NineDKeyLayoutSuiteName = @"OSC_9D";

static NSString *const PREF_MENU_OPEN = @"menu_open";
// Revision of the default layout the saved positions were last brought in line with
static NSString *const PREF_LAYOUT_REV = @"layout_rev";
// 2 = Near / Far above Close / Chat, Client key on the top line (14/12)
// 3 = no Pick up key, Attack with 1..5 / 6..0 in rings around it, 6..0 out of the menu (15/12)
static const NSInteger LAYOUT_REV = 3;
// Settings in the standard NSUserDefaults (same names as the Android preferences)
static NSString *const PREF_SHOW_KEYS = @"checkbox_show_9d_keys";
static NSString *const PREF_OPACITY = @"seekbar_9d_keys_opacity";
static const NSInteger DEFAULT_OPACITY = 70;

// A key tap shorter than this is stretched so the game sees it
static const NSTimeInterval MIN_HOLD_TIME = 0.070;
// Holding Ctrl this long locks it until it is tapped again
static const NSTimeInterval CTRL_LOCK_TIME = 0.600;
// Smallest / largest key diameter in edit mode, as a fraction of the layout box height
// (the overlay height on phones, see LAYOUT_MAX_HEIGHT)
static const CGFloat MIN_EDIT_SIZE = 0.06;
static const CGFloat MAX_EDIT_SIZE = 0.30;
// Layout box (iPad): the default layout and the key sizes are made for a box at most this
// many points high. On a phone (landscape height 320..440 pt) the box is the whole
// overlay, so nothing changes there. On a big iPad the keys keep the size of a large
// phone instead of growing with the screen (the Camera pad was 26% of 1004 pt = 50 mm),
// and each key keeps its distance to its nearest corners (NineDKeyCorner), so the left
// column and the right-hand keys stay within thumb reach of the bottom corners.
static const CGFloat LAYOUT_MAX_HEIGHT = 560.0;
// Squarest layout box: a squarer overlay (a resizable iPad window) lays the keys out in a
// 4:3 box inside it, so the top line and the menu rows never run into each other
static const CGFloat LAYOUT_MIN_ASPECT = 4.0 / 3.0;
// iPad: a window being resized lays out on every frame; the keys are rebuilt once the size
// has stayed the same this long (and no finger is on a key)
static const NSTimeInterval RESIZE_SETTLE_TIME = 0.15;
// iPad: a keyboard covering more than this part of the overlay height hides the keys (all
// but the keyboard key); a smaller one (hardware keyboard bar, floating keyboard) only
// hides the keys it covers
static const CGFloat KEYBOARD_BIG_PART = 1.0 / 3.0;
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
// top center, away from the bars, chat, minimap, party and buff windows. The point moves
// left or right by CAMERA_PARK_LEAD with the swipe direction (see CAMERA_DRIFT_*). Two
// points CAMERA_PARK_ALT_STEP apart (about 19 px at 1920 wide) are used in turn, so two
// presses in a row are never a double click (a right double click on another player
// opens the party menu); the second one is further from the middle, never nearer.
static const double CAMERA_PARK_X = 0.50;
static const double CAMERA_PARK_ALT_STEP = 0.01;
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
// How far the cursor may drift from the middle of the safe area while the right button is
// down, in counts on each axis, before it is parked again (release, park, press) so it can
// never reach a game window. The camera keeps the rest of the movement and goes on after
// the new press. Horizontal: CAMERA_DRIFT_FRAC_X of the game frame width (hostFrameSize),
// at least CAMERA_DRIFT_X (1024 wide frame), i.e. the cursor stays within about 30..70% of
// the width. Vertical: CAMERA_DRIFT_Y for a 768 high frame, more on larger frames up to
// CAMERA_DRIFT_MAX_SCALE_Y.
//
// Horizontal swipes go one way for long (turning around), so the park point is chosen by
// the direction of the swipe: CAMERA_PARK_LEAD of the width against it (swipe right =
// park at 40%), and the drift allowed that way grows by the same amount while the other
// way shrinks by it. The cursor stays in the same 30..70% band, but a one-way swipe goes
// about 1.5 times as far (1024 wide frame: ~307 counts instead of 200 in build 18; 1920
// wide: ~576 instead of 200) before a repark.
//
// Windows moves the cursor by accelerated pixels ("Enhance pointer precision" applies to
// the relative moves Sunshine sends) while the camera gets the exact counts, so a fast
// swipe one way and a slow swipe back cancel in counts but not on the screen. The drift
// is therefore estimated pessimistically: a count away from the safe point adds 1, a count
// back toward it only gives CAMERA_DRIFT_BACK_CREDIT back. The path length (every count
// adds) is also capped at CAMERA_PATH_LIMIT times the limit, so no swipe pattern can walk
// the cursor away: with an acceleration gain g, the cursor stays within
// g * CAMERA_PATH_LIMIT * CAMERA_DRIFT_* pixels of the safe point in the worst case and
// within g * CAMERA_DRIFT_* for an ordinary drag.
//
// Why build 18 was jerky: every repark stops the camera for ~90 ms (release, 40 ms, park,
// 50 ms, press) and then the motion that waited came in one packet, a visible jump. Build
// 18 had a single centred park point and 200 counts each way horizontally whatever the
// frame size, i.e. a repark every 100 points of finger travel at Normal (~50 degrees, two
// or three per 180 degree turn, more at Fast), and the vertical 80 counts (40 points of
// vertical travel, also counted as path length) added more on diagonal swipes. On top of
// that each touch event was sent as it came, so the camera moved in uneven steps.
// Now: motion is sent once per display frame, caught up smoothly after a press, the
// direction-aware park point and frame-sized limit make reparks rarer, and they never
// happen just because the finger paused. A long one-way swipe still needs one now and
// then: the game does not lock the cursor, so it cannot be avoided from the phone.
static const int CAMERA_DRIFT_X = 200;
static const double CAMERA_DRIFT_FRAC_X = 0.2;
static const int CAMERA_DRIFT_Y = 80;
static const double CAMERA_DRIFT_REF_WIDTH = 1024.0;
static const double CAMERA_DRIFT_REF_HEIGHT = 768.0;
static const double CAMERA_DRIFT_MAX_SCALE_Y = 1.3;
static const double CAMERA_DRIFT_BACK_CREDIT = 0.5;
static const double CAMERA_PATH_LIMIT = 2.5;
// Park point shift against the swipe direction, as a fraction of the frame width (and, in
// counts, the same number of pixels: Windows moves the cursor about one pixel per count
// for the small per-frame steps sent here)
static const double CAMERA_PARK_LEAD = 0.10;
// A swipe counts as going left / right (park point shifted) when its horizontal motion is
// at least this many counts and at least this part of the vertical motion
static const double CAMERA_PARK_DIR_MIN = 4.0;
static const double CAMERA_PARK_DIR_RATIO = 0.25;
// While the finger rests on the pad (no movement for CAMERA_PAUSE_TIME, nothing left to
// send) and the cursor has used this part of a limit, it is parked again right then: the
// next swipe would hit the limit at once anyway. Long pause and nearly used up only, so a
// short stop to aim or a change of direction never costs a release / press.
static const double CAMERA_PAUSE_REPARK_PART = 0.85;
static const NSTimeInterval CAMERA_PAUSE_TIME = 0.300;
// Motion is sent once per display frame (CADisplayLink, 60 / 120 Hz), through a light
// low-pass: each frame sends 1 - exp(-dt / CAMERA_SMOOTH_TIME) of what the finger did and
// has not been sent yet (~12 ms of extra delay), so uneven touch timing becomes even
// steps; whole counts only, the fraction is carried to the next frame. Less than
// CAMERA_TAIL_COUNTS left is sent at once (no endless tail).
static const double CAMERA_SMOOTH_TIME = 0.012;
static const double CAMERA_TAIL_COUNTS = 0.5;
// Right after the right button goes down the motion that waited (drag start slop, park
// and press delays, a repark) is caught up gently: the smoothing time starts at
// CAMERA_CATCHUP_TIME and goes back to CAMERA_SMOOTH_TIME over CAMERA_CATCHUP_WINDOW,
// instead of one big jump in the first packet
static const double CAMERA_CATCHUP_TIME = 0.050;
static const NSTimeInterval CAMERA_CATCHUP_WINDOW = 0.300;

// Client chooser (F24): the launcher ignores a second press within 400 ms
// (MOBILE-CLIENT-SWITCH.md), so a second press this soon is ignored here too. Kept below
// the launcher's 400 ms: a press the launcher does take is never missed here (that would
// leave the keys hidden over the game); a press in between is counted here but not on
// the PC, which at worst shows the keys while the chooser is still up.
static const NSTimeInterval SWITCH_KEY_DEBOUNCE = 0.30;
// The launcher closes its chooser after 60 s without a tap (each tap restarts the 60 s):
// the keys come back a little after that if no tap came
static const NSTimeInterval CHOOSER_AUTO_CLOSE = 62.0;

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
    // Keys of older layouts that are gone (Pick up, menu row 3 keys 6..0)
    [prefs removeObjectForKey:NineDPrefKeyForId(NINED_ID_PICKUP_OLD)];
    for (NSInteger keyId = NINED_ID_MENU_ROW3_OLD; keyId < NINED_ID_MENU_ROW3_KEEP; keyId++) {
        [prefs removeObjectForKey:NineDPrefKeyForId(keyId)];
    }
}

// YES when a saved {x, y, size} is the first layout's default of that key ({x, y, size}
// from legacyDefaultsWithAspect, nil = no such key). Saved values went through a round
// to whole points and to 4 decimals, so they match within a few thousandths.
static BOOL NineDIsLegacyDefault(NSArray<NSNumber *> *legacy, double x, double y, double size) {
    if (legacy.count != 3) {
        return NO;
    }
    const double tolerance = 0.004;
    return fabs(legacy[0].doubleValue - x) <= tolerance &&
           fabs(legacy[1].doubleValue - y) <= tolerance &&
           fabs(legacy[2].doubleValue - size) <= tolerance;
}

// Size of the layout box for an overlay of w x h points (see LAYOUT_MAX_HEIGHT): the whole
// overlay on phones, at most LAYOUT_MAX_HEIGHT high and never squarer than
// LAYOUT_MIN_ASPECT on an iPad
static CGSize NineDLayoutBox(CGFloat w, CGFloat h) {
    if (h <= LAYOUT_MAX_HEIGHT && w >= h * LAYOUT_MIN_ASPECT) {
        return CGSizeMake(w, h);
    }
    CGFloat aspect = MAX(w / h, LAYOUT_MIN_ASPECT);
    CGFloat boxHeight = MIN(MIN(h, LAYOUT_MAX_HEIGHT), w / aspect);
    return CGSizeMake(boxHeight * aspect, boxHeight);
}

// Default frame of a key (spec fractions of the layout box) in an overlay of w x h. The
// box sits in the corner the key belongs to (NineDKeyCorner); when the box is the whole
// overlay (phones) this is simply x * w, y * h, size * h.
static CGRect NineDDefaultKeyFrame(NineDKeySpec *spec, CGFloat w, CGFloat h, CGSize box) {
    CGFloat size = NineDClamp(round(spec.size * box.height), 1, MIN(w, h));
    CGFloat left = spec.x * box.width;
    CGFloat top = spec.y * box.height;
    NineDKeyCorner corner = [NineDKeyDefaults cornerForKeyId:spec.keyId];
    if (corner == NineDKeyCornerBottomRight) {
        left += w - box.width;
    }
    if (corner != NineDKeyCornerTopLeft) {
        top += h - box.height;
    }
    left = NineDClamp(round(left), 0, w - size);
    top = NineDClamp(round(top), 0, h - size);
    return CGRectMake(left, top, size, size);
}

// Default frame of a key in layout revision 2 (before the layout box): x * w, y * h,
// size * h, kept inside the overlay
static CGRect NineDRevision2KeyFrame(NineDKeySpec *spec, CGFloat w, CGFloat h) {
    CGFloat size = NineDClamp(round(spec.size * h), 1, MIN(w, h));
    CGFloat left = NineDClamp(round(spec.x * w), 0, w - size);
    CGFloat top = NineDClamp(round(spec.y * h), 0, h - size);
    return CGRectMake(left, top, size, size);
}

// YES when a saved {x, y, size} is what edit mode saved for a key that sat at "frame"
// (x / w, y / h, size / sizeRef, 4 decimals) and was never moved by hand
static BOOL NineDSavedMatchesFrame(double x, double y, double size, CGRect frame,
                                   CGFloat w, CGFloat h, CGFloat sizeRef) {
    if (CGRectIsNull(frame) || w <= 0 || h <= 0 || sizeRef <= 0) {
        return NO;
    }
    const double tolerance = 0.004;
    return fabs(NineDRound4(frame.origin.x / w) - x) <= tolerance &&
           fabs(NineDRound4(frame.origin.y / h) - y) <= tolerance &&
           fabs(NineDRound4(frame.size.width / sizeRef) - size) <= tolerance;
}

static BOOL NineDIsModifierVk(int vk) {
    return vk == NINED_VK_LCONTROL || vk == NINED_VK_LMENU || vk == NINED_VK_LSHIFT;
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

// Moves the part of the finger motion the low-pass lets through this frame from
// "pending" to "carry" (sent from there in whole counts)
static void NineDCameraLetThrough(double *pending, double *carry, double alpha) {
    double take = fabs(*pending) < CAMERA_TAIL_COUNTS ? *pending : *pending * alpha;
    *pending -= take;
    *carry += take;
}

// Counts of "want" that may be sent on one axis without passing the drift limit
// (see CAMERA_DRIFT_*). "limit" is the limit on the side "want" goes to (the two sides
// differ when the park point was shifted for the swipe direction): toward the park point
// everything back to it plus that limit, away from it what is left of that limit; never
// more than the path cap ("pathCap" counts in all) allows
static int NineDCameraAllowed(int want, double drift, double path, double limit, double pathCap) {
    if (want == 0) {
        return 0;
    }
    double size = fabs(drift);
    BOOL away = size < 1e-9 || ((want > 0) == (drift > 0));
    double room = away ? limit - size : size / CAMERA_DRIFT_BACK_CREDIT + limit;
    room = MIN(room, pathCap - path);
    int most = (int)floor(MAX(0.0, room));
    return want > 0 ? MIN(want, most) : MAX(want, -most);
}

// Drift estimate (signed counts from the safe point) after "sent" counts on that axis
static double NineDCameraDriftAfter(double drift, int sent) {
    if (sent == 0) {
        return drift;
    }
    double s = (double)sent;
    if (fabs(drift) < 1e-9 || (s > 0) == (drift > 0)) {
        return drift + s;
    }
    // Back toward the safe point: only part of it counts (the cursor may have moved less)
    double size = fabs(drift);
    double credited = fabs(s) * CAMERA_DRIFT_BACK_CREDIT;
    if (credited <= size) {
        return drift > 0 ? drift - credited : drift + credited;
    }
    // Past the safe point: the counts beyond it count in full on the other side
    double beyond = fabs(s) - size / CAMERA_DRIFT_BACK_CREDIT;
    return s > 0 ? beyond : -beyond;
}

// -1 / 0 / +1: whether this motion (counts) goes left / not clearly sideways / right
// (see CAMERA_PARK_DIR_*)
static int NineDCameraParkDirection(double x, double y) {
    if (fabs(x) < CAMERA_PARK_DIR_MIN || fabs(x) < CAMERA_PARK_DIR_RATIO * fabs(y)) {
        return 0;
    }
    return x > 0 ? 1 : -1;
}

// Display link target that does not keep the overlay alive (CADisplayLink retains its target)
@interface NineDCameraLinkProxy : NSObject
@property (nonatomic, weak) NineDKeyOverlay *overlay;
- (void)tick:(CADisplayLink *)link;
@end

@interface NineDKeyOverlay ()
- (void)editDoneTapped:(id)sender;
- (void)editResetTapped:(id)sender;
- (void)showKeysTapped:(id)sender;
- (void)cameraTick:(CADisplayLink *)link;
- (void)systemKeyboardFrameChanged:(NSNotification *)note;
@end

@implementation NineDCameraLinkProxy
- (void)tick:(CADisplayLink *)link {
    NineDKeyOverlay *overlay = self.overlay;
    if (overlay == nil) {
        [link invalidate];
        return;
    }
    [overlay cameraTick:link];
}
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
    // Overlay size the current key views were built for (zero = none yet), and its layout
    // box (NineDLayoutBox; key sizes are saved as fractions of its height)
    CGSize _builtSize;
    CGSize _builtBox;
    // iPad: resizable window, keyboards that cover only part of the screen
    BOOL _isPad;
    // iPad: bumped to cancel a pending rebuild after a resize (RESIZE_SETTLE_TIME)
    NSUInteger _resizeToken;
    // iPad: where the system keyboard is, in screen coordinates (CGRectNull = none / unknown)
    CGRect _keyboardScreenFrame;
    // A layout move replaced hand-placed keys: text key of the note to show once they show
    // (nil = none)
    NSString *_layoutNoteKey;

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
    // Finger motion not let through the low-pass yet, in counts
    double _camPendingX;
    double _camPendingY;
    // Let through but not sent yet: the fraction of a count (so slow drags still move)
    double _camCarryX;
    double _camCarryY;
    // Since the right button went down: estimated cursor drift (signed counts, see
    // CAMERA_DRIFT_*) and path length (every count sent adds) on each axis
    double _camDriftX;
    double _camDriftY;
    double _camPathX;
    double _camPathY;
    // Sends the motion once per display frame while a drag runs (see CAMERA_SMOOTH_TIME)
    CADisplayLink *_camLink;
    CFTimeInterval _camLastTick;
    // Uptime of the last right button press (catch-up smoothing) and of the last finger
    // movement on the pad (pause repark)
    NSTimeInterval _camPressTime;
    NSTimeInterval _camLastMoveTime;
    // Which of the two park points the next press uses
    NSUInteger _camParkIndex;
    // Shift of the current park point for the swipe direction, in counts: > 0 = parked
    // left of the middle (more room to the right), < 0 = parked right, 0 = middle
    double _camLeadX;
    // Direction (-1 / 0 / +1) the pending repark parks for
    int _camReparkDir;
    // This drag (logged when it ends): start uptime, reparks at a limit / in a pause
    NSTimeInterval _camDragStartTime;
    NSUInteger _camLimitReparks;
    NSUInteger _camPauseReparks;
    // Bumped to cancel the pending park / press step and the pending cursor restore
    NSUInteger _camPhaseToken;
    NSUInteger _camRestoreToken;

    // Client chooser on the PC (F24): believed open, keys hidden for it, a stream finger
    // came down since the keys hid, token of the pending auto-close timer, last F24
    BOOL _chooserOpen;
    BOOL _chooserKeysHidden;
    BOOL _chooserSawStreamTouch;
    NSUInteger _chooserToken;
    NSTimeInterval _lastSwitchKeyTime;
    // "Show keys" pill shown while the keys are hidden for the chooser
    UIButton *_showKeysPill;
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

        // iPad: a hardware keyboard (only the bar above it shows) or a floating / split
        // keyboard leaves most of the screen free, so the keys only step aside where the
        // keyboard really is (see applyVisibility). Phones keep hiding all keys.
        _isPad = [UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad;
        _keyboardScreenFrame = CGRectNull;
        if (_isPad) {
            for (NSNotificationName name in @[UIKeyboardWillChangeFrameNotification, UIKeyboardDidChangeFrameNotification,
                                              UIKeyboardWillHideNotification]) {
                [[NSNotificationCenter defaultCenter] addObserver:self
                                                         selector:@selector(systemKeyboardFrameChanged:)
                                                             name:name
                                                           object:nil];
            }
        }
    }
    return self;
}

- (void)dealloc {
    [_camLink invalidate];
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
        if (_isPad && _builtSize.width > 0) {
            // A resizable iPad window lays out on every frame of a resize: rebuild once
            // the size has settled (a rebuild lets go of everything held)
            [self scheduleSettledRebuild];
        }
        else {
            // Rotation, split view, safe area change...: rebuild for the new size
            _rebuilding = YES;
            [self refreshLayout];
            _rebuilding = NO;
        }
    }
    if (_editBar != nil) {
        _editBar.center = CGPointMake(size.width / 2, size.height / 2);
    }
    if (_toast != nil) {
        _toast.center = CGPointMake(size.width / 2, size.height * 0.85);
    }
    [self layoutShowKeysPill];
}

// iPad: rebuild RESIZE_SETTLE_TIME after the last size change, never while a finger is
// on a key (a rebuild replaces the views and lets go of what they hold)
- (void)scheduleSettledRebuild {
    NSUInteger token = ++_resizeToken;
    __weak NineDKeyOverlay *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(RESIZE_SETTLE_TIME * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf settledRebuild:token];
    });
}

- (void)settledRebuild:(NSUInteger)token {
    if (_destroyed || token != _resizeToken) {
        return;
    }
    CGSize size = self.bounds.size;
    if (size.width <= 0 || size.height <= 0 || CGSizeEqualToSize(size, _builtSize)) {
        return;
    }
    if ([self fingerOnKey]) {
        [self scheduleSettledRebuild];
        return;
    }
    _rebuilding = YES;
    [self refreshLayout];
    _rebuilding = NO;
    if (_editBar != nil) {
        _editBar.center = CGPointMake(size.width / 2, size.height / 2);
    }
    if (_toast != nil) {
        _toast.center = CGPointMake(size.width / 2, size.height * 0.85);
    }
    [self layoutShowKeysPill];
}

// A key or the Camera pad is being touched (or dragged in edit mode)
- (BOOL)fingerOnKey {
    if (_camState != NineDCameraStateIdle || _editTarget != nil) {
        return YES;
    }
    for (NineDKeyView *view in _views) {
        if (view.pressedKey) {
            return YES;
        }
    }
    return NO;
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
    // Phones: the whole overlay. iPad: a box of at most LAYOUT_MAX_HEIGHT points.
    CGSize box = NineDLayoutBox(w, h);
    _builtBox = box;

    // Where the keys were by default in the first layout (see legacyDefaultsWithAspect)
    NSDictionary<NSNumber *, NSArray<NSNumber *> *> *legacy = [NineDKeyDefaults legacyDefaultsWithAspect:w / h];

    // Where layout 2 put the keys on this overlay (before the layout box and the iPad
    // right-hand key spacing; the same places as now on phones)
    NSMutableDictionary<NSNumber *, NSValue *> *revision2 = [NSMutableDictionary dictionary];
    for (NineDKeySpec *spec in [NineDKeyDefaults createWithAspect:w / h revision:2]) {
        revision2[@(spec.keyId)] = [NSValue valueWithCGRect:NineDRevision2KeyFrame(spec, w, h)];
    }
    // Where layout 4 put them (Near / Far before 26/12; the other keys are where they are now)
    NSMutableDictionary<NSNumber *, NSValue *> *revision4 = [NSMutableDictionary dictionary];
    for (NineDKeySpec *spec in [NineDKeyDefaults createWithAspect:box.width / box.height revision:4]) {
        revision4[@(spec.keyId)] = [NSValue valueWithCGRect:NineDDefaultKeyFrame(spec, w, h, box)];
    }

    NSInteger savedRev = [_prefs integerForKey:PREF_LAYOUT_REV];
    if (savedRev < 2) {
        // Layout 2 (user 14/12): Near / Far go right above Close / Chat. The left column
        // takes its new default places once, wherever it was saved before. If one of
        // those keys had been moved by hand, a short note says why it moved.
        NSArray<NSNumber *> *moved = @[@(NINED_ID_ZOOM_IN), @(NINED_ID_ZOOM_OUT), @(NINED_ID_ESC),
                                       @(NINED_ID_CHAT), @(NINED_ID_CAMERA)];
        BOOL handMoved = NO;
        for (NSNumber *keyId in moved) {
            CGFloat ox = 0, oy = 0, os = 0;
            if ([self loadPositionForId:keyId.integerValue x:&ox y:&oy size:&os] &&
                !NineDIsLegacyDefault(legacy[keyId], ox, oy, os)) {
                handMoved = YES;
            }
            [_prefs removeObjectForKey:NineDPrefKeyForId(keyId.integerValue)];
        }
        if (handMoved) {
            _layoutNoteKey = @"nd_layout_left_moved";
        }
    }
    if (savedRev < 3) {
        // Layout 3 (user 15/12): the Pick up key is gone, Attack is the big key with 1..5 /
        // 6..0 in rings around it and Ctrl / Alt beside. Those keys take their new default places
        // once; a note says so if one of them had been moved by hand.
        NSMutableDictionary<NSNumber *, NSValue *> *revision3 = [NSMutableDictionary dictionary];
        for (NineDKeySpec *spec in [NineDKeyDefaults createWithAspect:box.width / box.height revision:3]) {
            revision3[@(spec.keyId)] = [NSValue valueWithCGRect:NineDDefaultKeyFrame(spec, w, h, box)];
        }
        NSArray<NSNumber *> *moved = @[@(NINED_ID_PICKUP_OLD), @(NINED_ID_ATTACK), @112, @113, @114,
                                       @115, @116, @118, @119];
        BOOL handMoved = NO;
        for (NSNumber *keyId in moved) {
            CGFloat ox = 0, oy = 0, os = 0;
            if ([self loadPositionForId:keyId.integerValue x:&ox y:&oy size:&os]) {
                NSValue *frame2 = revision2[keyId];
                NSValue *frame3 = revision3[keyId];
                BOOL untouched = NineDIsLegacyDefault(legacy[keyId], ox, oy, os) ||
                    (frame2 != nil && NineDSavedMatchesFrame(ox, oy, os, frame2.CGRectValue, w, h, h)) ||
                    (frame3 != nil && NineDSavedMatchesFrame(ox, oy, os, frame3.CGRectValue, w, h, box.height));
                // The Pick up key is gone: moving it by hand is no reason for a note
                if (!untouched && keyId.integerValue != NINED_ID_PICKUP_OLD) {
                    handMoved = YES;
                }
            }
            [_prefs removeObjectForKey:NineDPrefKeyForId(keyId.integerValue)];
        }
        // 6..0 left menu row 3 for the outer ring: ` and F2 take the first places of the
        // shorter row (menu keys, no note)
        for (NSInteger keyId = NINED_ID_MENU_ROW3_OLD; keyId <= NINED_ID_MENU_ROW3_KEEP + 1; keyId++) {
            [_prefs removeObjectForKey:NineDPrefKeyForId(keyId)];
        }
        if (handMoved) {
            _layoutNoteKey = @"nd_layout_right_moved";
        }
    }
    if (savedRev < LAYOUT_REV) {
        [_prefs setInteger:LAYOUT_REV forKey:PREF_LAYOUT_REV];
    }

    for (NineDKeySpec *spec in [NineDKeyDefaults createWithAspect:box.width / box.height]) {
        NineDKeyView *view = [[NineDKeyView alloc] initWithOverlay:self spec:spec];
        view.opacity = _opacity;

        // Default position, replaced by the saved one if there is a valid one
        CGRect frame = NineDDefaultKeyFrame(spec, w, h, box);
        CGFloat sx = 0, sy = 0, ss = 0;
        if ([self loadPositionForId:spec.keyId x:&sx y:&sy size:&ss]) {
            NSValue *oldFrame = revision2[@(spec.keyId)];
            NSValue *oldFrame4 = revision4[@(spec.keyId)];
            if (NineDIsLegacyDefault(legacy[@(spec.keyId)], sx, sy, ss) ||
                (oldFrame != nil && NineDSavedMatchesFrame(sx, sy, ss, oldFrame.CGRectValue, w, h, h)) ||
                (oldFrame4 != nil && NineDSavedMatchesFrame(sx, sy, ss, oldFrame4.CGRectValue, w, h, box.height)) ||
                NineDSavedMatchesFrame(sx, sy, ss, frame, w, h, box.height)) {
                // Saved by edit mode (it saves every key) but never moved by hand: the key
                // takes its current default place (Near / Far moved above Close / Chat; iPad:
                // right-hand keys spaced out, keys sized and placed by the layout box)
                [_prefs removeObjectForKey:NineDPrefKeyForId(spec.keyId)];
            }
            else {
                // Moved by hand: same place (fractions of the overlay), size in the box
                CGFloat size = NineDClamp(round(ss * box.height), 1, MIN(w, h));
                frame = CGRectMake(NineDClamp(round(sx * w), 0, w - size),
                                   NineDClamp(round(sy * h), 0, h - size),
                                   size, size);
            }
        }
        view.frame = frame;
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
    if (_showKeysPill != nil) {
        [self bringSubviewToFront:_showKeysPill];
    }
    if (_toast != nil) {
        [self bringSubviewToFront:_toast];
    }

    [self applyVisibility];
    [self showLayoutNoteIfPending];
}

// The one-time "keys rearranged" note, once the keys are on screen
- (void)showLayoutNoteIfPending {
    if (_layoutNoteKey == nil || !_shown || _destroyed || _builtSize.width <= 0) {
        return;
    }
    NSString *key = _layoutNoteKey;
    _layoutNoteKey = nil;
    [self showToast:NineDText(key)];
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
    // Out of the way while the on-screen keyboard is open. Phones: all keys. iPad: the keys
    // under the keyboard; with a big docked keyboard all but the keyboard key, which
    // stays to close it (see KEYBOARD_BIG_PART).
    BOOL padKeyboard = _keyboardOpen && _isPad;
    BOOL on = _shown && (!_keyboardOpen || padKeyboard);
    CGRect cover = padKeyboard ? [self keyboardCover] : CGRectNull;
    BOOL bigKeyboard = padKeyboard && [self keyboardHidesKeys];
    // While the PC's client chooser is up only the "Show keys" pill stays
    BOOL keysOn = on && !_chooserKeysHidden;
    for (NineDKeyView *view in _views) {
        // Menu keys are forced visible while editing so they can be placed
        BOOL visible = keysOn && (view.spec.group == NINED_GROUP_ALWAYS || _menuOpen || _editing);
        if (visible && padKeyboard) {
            if (bigKeyboard) {
                visible = view.spec.kind == NineDKeyKindKeyboardToggle && !CGRectIntersectsRect(view.frame, cover);
            }
            else if (!CGRectIsNull(cover) && CGRectIntersectsRect(view.frame, cover)) {
                visible = NO;
            }
        }
        view.hidden = !visible;
    }
    _editBar.hidden = !(keysOn && _editing);
    [self setShowKeysPillVisible:(on && _chooserKeysHidden)];
    self.hidden = !on;
}

#pragma mark - Client chooser

- (BOOL)isHiddenForClientChooser {
    return _chooserKeysHidden;
}

- (void)setShowKeysPillVisible:(BOOL)visible {
    if (!visible) {
        _showKeysPill.hidden = YES;
        return;
    }
    if (_showKeysPill == nil) {
        NSString *title = NineDText(@"nd_show_keys");
        UIFont *font = [UIFont boldSystemFontOfSize:14];
        UIButton *pill = [UIButton buttonWithType:UIButtonTypeCustom];
        [pill setTitle:title forState:UIControlStateNormal];
        [pill setTitleColor:NineDColor(NINED_RGB_GOLD, 1.0) forState:UIControlStateNormal];
        [pill setTitleColor:NineDColor(NINED_RGB_TEXT, 1.0) forState:UIControlStateHighlighted];
        pill.titleLabel.font = font;
        pill.backgroundColor = NineDColor(NINED_RGB_RED_DARK, 0.85);
        pill.layer.borderWidth = 1;
        pill.layer.borderColor = NineDColor(NINED_RGB_GOLD, 1.0).CGColor;
        CGSize textSize = [title sizeWithAttributes:@{NSFontAttributeName: font}];
        CGFloat height = MAX(32.0, ceil(textSize.height) + 14);
        pill.frame = CGRectMake(0, 0, ceil(textSize.width) + 28, height);
        pill.layer.cornerRadius = height / 2;
        pill.accessibilityLabel = title;
        [pill addTarget:self action:@selector(showKeysTapped:) forControlEvents:UIControlEventTouchUpInside];
        _showKeysPill = pill;
        [self addSubview:pill];
    }
    [self layoutShowKeysPill];
    _showKeysPill.hidden = NO;
    [self bringSubviewToFront:_showKeysPill];
    if (_toast != nil) {
        [self bringSubviewToFront:_toast];
    }
}

// Top-left corner of the key area (already out of the notch). The launcher's chooser
// (MobileChooseLayoutGet) has only its centred title in the top band (13..19% of the
// height); the cards start at 20% and 12% of the width. With crop-to-fill on a long
// phone the pill can reach the left end of the title band, never a card or a button.
- (void)layoutShowKeysPill {
    if (_showKeysPill == nil) {
        return;
    }
    CGRect frame = _showKeysPill.frame;
    frame.origin = CGPointMake(4, 4);
    _showKeysPill.frame = frame;
}

- (void)showKeysTapped:(id)sender {
    if (_destroyed || !_chooserKeysHidden) {
        return;
    }
    [self haptic];
    // The chooser may still be open: a Client press now closes it (keys stay), and the
    // next tap on the stream ends the "open" guess as usual
    _chooserKeysHidden = NO;
    [self applyVisibility];
}

- (void)noteClientSwitchKeySent {
    if (_destroyed) {
        return;
    }
    NSTimeInterval now = [NSProcessInfo processInfo].systemUptime;
    if (_lastSwitchKeyTime > 0 && now - _lastSwitchKeyTime < SWITCH_KEY_DEBOUNCE) {
        // The launcher takes it as the same press
        return;
    }
    _lastSwitchKeyTime = now;

    if (_chooserOpen) {
        // This press closes the chooser on the PC: the keys stay / come back
        [self clientChooserClosed];
        return;
    }

    // The chooser opens: nothing may stay held on the PC, the keys step aside so taps on
    // the stream reach the chooser as clicks
    [self releaseAll];
    if (_editing) {
        [self savePositions];
        _editing = NO;
        _editTarget = nil;
        [self setNeedsDisplayForAllKeys];
    }
    _chooserOpen = YES;
    _chooserKeysHidden = YES;
    _chooserSawStreamTouch = NO;
    [self clientChooserRestartTimer];
    [self applyVisibility];
}

// The launcher closes the chooser 60 s after the last tap: so does this guess
- (void)clientChooserRestartTimer {
    NSUInteger token = ++_chooserToken;
    __weak NineDKeyOverlay *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(CHOOSER_AUTO_CLOSE * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf clientChooserTimerFired:token];
    });
}

- (void)clientChooserTimerFired:(NSUInteger)token {
    if (_destroyed || token != _chooserToken || !_chooserOpen) {
        return;
    }
    [self clientChooserClosed];
}

- (void)clientChooserClosed {
    BOOL wasHidden = _chooserKeysHidden;
    _chooserOpen = NO;
    _chooserKeysHidden = NO;
    _chooserSawStreamTouch = NO;
    _chooserToken++;
    if (wasHidden) {
        [self applyVisibility];
    }
}

// Stream start / end: whatever the chooser did, the keys are back
- (void)resetClientChooser {
    _chooserOpen = NO;
    _chooserKeysHidden = NO;
    _chooserSawStreamTouch = NO;
    _chooserToken++;
}

- (void)requestClientSwitch {
    // Nothing may stay pressed on the PC (a latched Ctrl / Alt would also reach the chooser)
    [self releaseAll];
    id<NineDKeyOverlayDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(nineDKeyOverlayRequestClientSwitch:)]) {
        [delegate nineDKeyOverlayRequestClientSwitch:self];
    }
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

// iPad: the system keyboard moved, changed size or went away (hardware keyboard bar,
// floating / split keyboard, docked keyboard). While the stream's keyboard is open the
// keys under it hide; nothing may stay held on a key that hides.
- (void)systemKeyboardFrameChanged:(NSNotification *)note {
    if (_destroyed) {
        return;
    }
    CGRect frame = CGRectNull;
    if (![note.name isEqualToString:UIKeyboardWillHideNotification]) {
        NSValue *value = note.userInfo[UIKeyboardFrameEndUserInfoKey];
        if ([value isKindOfClass:[NSValue class]]) {
            frame = value.CGRectValue;
        }
        // A floating keyboard may report an empty frame
        if (CGRectIsEmpty(frame)) {
            frame = CGRectNull;
        }
    }
    BOOL same = CGRectIsNull(frame) ? CGRectIsNull(_keyboardScreenFrame) : CGRectEqualToRect(frame, _keyboardScreenFrame);
    if (same) {
        return;
    }
    _keyboardScreenFrame = frame;
    if (_keyboardOpen) {
        [self releaseAll];
        [self applyVisibility];
    }
}

// iPad: the part of the overlay the system keyboard covers (CGRectNull = none / unknown)
- (CGRect)keyboardCover {
    if (CGRectIsNull(_keyboardScreenFrame) || self.window == nil) {
        return CGRectNull;
    }
    // The keyboard frame is in the screen's coordinates
    UIScreen *screen = self.window.windowScene.screen;
    CGRect local = screen != nil ? [self convertRect:_keyboardScreenFrame fromCoordinateSpace:screen.coordinateSpace]
                                 : [self convertRect:_keyboardScreenFrame fromView:nil];
    CGRect cover = CGRectIntersection(self.bounds, local);
    return CGRectIsEmpty(cover) ? CGRectNull : cover;
}

// The open keyboard leaves no room for the keys: always on phones, on an iPad when a
// docked keyboard covers more than KEYBOARD_BIG_PART of the height
- (BOOL)keyboardHidesKeys {
    if (!_keyboardOpen) {
        return NO;
    }
    if (!_isPad) {
        return YES;
    }
    CGRect cover = [self keyboardCover];
    return !CGRectIsNull(cover) && cover.size.height > self.bounds.size.height * KEYBOARD_BIG_PART;
}

- (void)setNeedsDisplayForAllKeys {
    for (NineDKeyView *view in _views) {
        [view setNeedsDisplay];
    }
}

- (void)show {
    _shown = YES;
    // A new stream: the client chooser of an earlier one is gone
    [self resetClientChooser];
    [self applyVisibility];
    [self showLayoutNoteIfPending];
}

- (void)hide {
    [self releaseAll];
    [self resetClientChooser];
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
    [self resetClientChooser];
    [_showKeysPill removeFromSuperview];
    _showKeysPill = nil;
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

// Saves every key position as fractions of the size the keys were built for (the size as
// a fraction of the layout box height, which is the overlay height on phones)
- (void)savePositions {
    CGFloat w = _builtSize.width;
    CGFloat h = _builtSize.height;
    CGFloat sizeRef = _builtBox.height;
    if (w <= 0 || h <= 0 || sizeRef <= 0 || _views.count == 0) {
        return;
    }
    for (NineDKeyView *view in _views) {
        CGRect frame = view.frame;
        NSDictionary *entry = @{@"x": @(NineDRound4(frame.origin.x / w)),
                                @"y": @(NineDRound4(frame.origin.y / h)),
                                @"s": @(NineDRound4(frame.size.width / sizeRef))};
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
            // Toggles and the Client key act on release; the camera pad sends through cameraPad*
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
        case NineDKeyKindClientSwitch:
            if (wasPressed && !cancelled) {
                [self requestClientSwitch];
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
        CGFloat boxHeight = _builtBox.height > 0 ? _builtBox.height : h;
        size = NineDClamp(size, round(boxHeight * MIN_EDIT_SIZE), round(boxHeight * MAX_EDIT_SIZE));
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

// The pad only sends while the keys are on screen (not under the keyboard, not hidden for
// the client chooser) and not being edited
- (BOOL)cameraInputAllowed {
    return !_destroyed && _shown && ![self keyboardHidesKeys] && !_chooserKeysHidden && !_editing;
}

// Game frame width in PC pixels (the smallest frame when unknown)
- (double)cameraFrameWidth {
    return _hostFrameSize.width > 0 ? _hostFrameSize.width : CAMERA_DRIFT_REF_WIDTH;
}

// Drift limits in counts for the stream's game frame (see CAMERA_DRIFT_*), from the
// middle of the safe area; the X limit is also the base of the path cap
- (double)cameraDriftLimitX {
    return MAX((double)CAMERA_DRIFT_X, CAMERA_DRIFT_FRAC_X * [self cameraFrameWidth]);
}

// Horizontal limit from the current park point toward the right (sign > 0) or the left
- (double)cameraDriftLimitXToward:(int)sign {
    double limit = [self cameraDriftLimitX];
    return MAX(1.0, sign > 0 ? limit + _camLeadX : limit - _camLeadX);
}

- (double)cameraDriftLimitY {
    double scale = 1.0;
    if (_hostFrameSize.height > 0) {
        scale = MAX(1.0, MIN(CAMERA_DRIFT_MAX_SCALE_Y, _hostFrameSize.height / CAMERA_DRIFT_REF_HEIGHT));
    }
    return CAMERA_DRIFT_Y * scale;
}

// Share of the horizontal drift limit used on the side the cursor is on
- (double)cameraDriftUsedX {
    return fabs(_camDriftX) / [self cameraDriftLimitXToward:(_camDriftX >= 0 ? 1 : -1)];
}

// Largest share of a drift limit (or of a path cap) used since the right button went down
- (double)cameraDriftUsed {
    double limitX = [self cameraDriftLimitX];
    double limitY = [self cameraDriftLimitY];
    double drift = MAX([self cameraDriftUsedX], fabs(_camDriftY) / limitY);
    double path = MAX(_camPathX / (limitX * CAMERA_PATH_LIMIT), _camPathY / (limitY * CAMERA_PATH_LIMIT));
    return MAX(drift, path);
}

// Forgets the motion that was not sent yet
- (void)cameraClearMotion {
    _camPendingX = 0;
    _camPendingY = 0;
    _camCarryX = 0;
    _camCarryY = 0;
}

- (void)cameraStartLink {
    if (_camLink != nil || _destroyed) {
        return;
    }
    NineDCameraLinkProxy *proxy = [[NineDCameraLinkProxy alloc] init];
    proxy.overlay = self;
    CADisplayLink *link = nil;
    if (@available(iOS 27.0, *)) {
        // Same as the video renderer: follow the window scene's display
        UIWindowScene *windowScene = self.window.windowScene;
        if (windowScene != nil) {
            link = [windowScene displayLinkWithTarget:proxy selector:@selector(tick:)];
        }
    }
    if (link == nil) {
        link = [CADisplayLink displayLinkWithTarget:proxy selector:@selector(tick:)];
    }
    // Every frame the screen shows (up to 120 Hz on ProMotion screens), at least 60 Hz
    link.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    _camLastTick = 0;
    // Common modes: it keeps firing while a scroll view tracks a finger
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    _camLink = link;
}

- (void)cameraStopLink {
    [_camLink invalidate];
    _camLink = nil;
    _camLastTick = 0;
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
    [self cameraClearMotion];
    _camLastMoveTime = [NSProcessInfo processInfo].systemUptime;
    _camDragStartTime = _camLastMoveTime;
    _camLimitReparks = 0;
    _camPauseReparks = 0;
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
    if (!CGPointEqualToPoint(point, _camLastPoint)) {
        _camLastMoveTime = [NSProcessInfo processInfo].systemUptime;
    }

    if (_camState == NineDCameraStateArmed) {
        CGFloat dx = point.x - _camDownPoint.x;
        CGFloat dy = point.y - _camDownPoint.y;
        if (sqrt(dx * dx + dy * dy) < CAMERA_DRAG_SLOP) {
            return;
        }
        // A real drag: the movement so far counts too, so the camera follows the finger
        // (eased in after the press, see CAMERA_CATCHUP_TIME)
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
    // mouse on the PC). Nothing is sent here: the display link sends it once per frame
    // (cameraTick:). While parking, the motion waits in _camPending*.
    _camPendingX += (point.x - _camLastPoint.x) * _camScale;
    _camPendingY += (point.y - _camLastPoint.y) * _camScale;
    _camLastPoint = point;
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
        [self cameraClearMotion];
        return;
    }
    // The first move past the slop tells which way the swipe goes
    [self cameraParkAndPressToward:NineDCameraParkDirection(_camPendingX, _camPendingY)];
}

// Moves the cursor to the next safe point and presses the right button a little later
// (never while a finger is on the stream: it waits in Suspended until the stream is free).
// direction: -1 / +1 = the swipe goes left / right, so the point is shifted the other way
// and the drift allowed that way grows (CAMERA_PARK_LEAD); 0 = the middle.
- (void)cameraParkAndPressToward:(int)direction {
    if ([NineDMobile streamTouchCount] > 0) {
        [self cameraSuspend];
        return;
    }
    NSUInteger index = _camParkIndex % 2;
    _camParkIndex = (index + 1) % 2;
    double frameWidth = [self cameraFrameWidth];
    double leadCounts = MIN(CAMERA_PARK_LEAD * frameWidth, 0.6 * [self cameraDriftLimitX]);
    double parkX;
    if (direction == 0) {
        _camLeadX = 0;
        parkX = CAMERA_PARK_X + CAMERA_PARK_ALT_STEP * (double)index;
    }
    else {
        double sign = direction > 0 ? 1.0 : -1.0;
        _camLeadX = sign * leadCounts;
        // Swipe right: left of the middle (the second point a little further left)
        parkX = CAMERA_PARK_X - sign * (leadCounts / frameWidth + CAMERA_PARK_ALT_STEP * (double)index);
    }
    LiSendMousePositionEvent((short)lround(parkX * CAMERA_PARK_REF),
                             (short)lround(CAMERA_PARK_Y * CAMERA_PARK_REF),
                             CAMERA_PARK_REF, CAMERA_PARK_REF);
    _camState = NineDCameraStateParking;
    [self cameraStartLink];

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
    _camDriftX = 0;
    _camDriftY = 0;
    _camPathX = 0;
    _camPathY = 0;
    // The motion made while parking follows from the next frame on, eased in
    _camPressTime = [NSProcessInfo processInfo].systemUptime;
    [self cameraStartLink];
}

// One display frame while the pad runs: lets part of the finger motion through the
// low-pass and sends its whole counts (at most one packet per frame), within the drift
// limits. Parks again when a limit holds motion back, or early during a pause.
- (void)cameraTick:(CADisplayLink *)link {
    if (_destroyed || _camState == NineDCameraStateIdle || _camState == NineDCameraStateArmed ||
        _camState == NineDCameraStateSuspended) {
        [self cameraStopLink];
        return;
    }
    CFTimeInterval now = link.timestamp;
    CFTimeInterval dt = _camLastTick > 0 ? now - _camLastTick : link.duration;
    _camLastTick = now;
    if (_camState != NineDCameraStateDragging) {
        // Parking / reparking: the motion waits until the button is down
        return;
    }
    if (!(dt > 0) || dt > 0.1) {
        dt = link.duration > 0 ? link.duration : 1.0 / 60.0;
    }

    NSTimeInterval uptime = [NSProcessInfo processInfo].systemUptime;
    double smoothTime = CAMERA_SMOOTH_TIME;
    NSTimeInterval sincePress = uptime - _camPressTime;
    if (sincePress >= 0 && sincePress < CAMERA_CATCHUP_WINDOW) {
        // Just pressed: what waited meanwhile is caught up over a few frames
        smoothTime = CAMERA_CATCHUP_TIME + (CAMERA_SMOOTH_TIME - CAMERA_CATCHUP_TIME) * (sincePress / CAMERA_CATCHUP_WINDOW);
    }
    double alpha = 1.0 - exp(-dt / smoothTime);
    NineDCameraLetThrough(&_camPendingX, &_camCarryX, alpha);
    NineDCameraLetThrough(&_camPendingY, &_camCarryY, alpha);

    if (![self cameraSendCarry]) {
        // The cursor went as far as allowed: park it again for the way the swipe goes
        // (what was held back, or else the side the cursor drifted to), the rest follows
        int direction = NineDCameraParkDirection(_camCarryX + _camPendingX, _camCarryY + _camPendingY);
        if (direction == 0) {
            direction = NineDCameraParkDirection(_camDriftX, _camDriftY);
        }
        _camLimitReparks++;
        [self cameraReparkToward:direction];
        return;
    }

    // The finger has rested for a while and a limit is nearly used up: park again now,
    // while the camera is still anyway, rather than right at the start of the next swipe
    if (uptime - _camLastMoveTime >= CAMERA_PAUSE_TIME &&
        fabs(_camPendingX) < CAMERA_TAIL_COUNTS && fabs(_camPendingY) < CAMERA_TAIL_COUNTS &&
        [self cameraDriftUsed] >= CAMERA_PAUSE_REPARK_PART) {
        // Most likely the turn goes on the same way after the pause
        int direction = 0;
        if ([self cameraDriftUsedX] >= CAMERA_PAUSE_REPARK_PART) {
            direction = _camDriftX > 0 ? 1 : -1;
        }
        _camPauseReparks++;
        [self cameraReparkToward:direction];
    }
}

// Sends the whole counts of _camCarry* the drift limits allow (the fraction stays).
// NO when a limit held some of them back.
- (BOOL)cameraSendCarry {
    if (_camState != NineDCameraStateDragging) {
        return YES;
    }
    double limitX = [self cameraDriftLimitX];
    double limitY = [self cameraDriftLimitY];
    // Whole counts only (toward zero); the fraction stays for the next frame
    int wantX = (int)_camCarryX;
    int wantY = (int)_camCarryY;
    int sendX = NineDCameraAllowed(wantX, _camDriftX, _camPathX,
                                   [self cameraDriftLimitXToward:(wantX > 0 ? 1 : -1)],
                                   limitX * CAMERA_PATH_LIMIT);
    int sendY = NineDCameraAllowed(wantY, _camDriftY, _camPathY, limitY, limitY * CAMERA_PATH_LIMIT);
    if (sendX != 0 || sendY != 0) {
        LiSendMouseMoveEvent((short)sendX, (short)sendY);
        _camCarryX -= sendX;
        _camCarryY -= sendY;
        _camDriftX = NineDCameraDriftAfter(_camDriftX, sendX);
        _camDriftY = NineDCameraDriftAfter(_camDriftY, sendY);
        _camPathX += abs(sendX);
        _camPathY += abs(sendY);
    }
    return sendX == wantX && sendY == wantY;
}

// Releases the right button, then (after CAMERA_RELEASE_DELAY) parks for "direction"
// (see cameraParkAndPressToward:) and presses again
- (void)cameraReparkToward:(int)direction {
    _camReparkDir = direction;
    // What was held back goes through the low-pass again after the new press
    _camPendingX += _camCarryX;
    _camPendingY += _camCarryY;
    _camCarryX = 0;
    _camCarryY = 0;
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
    [self cameraParkAndPressToward:_camReparkDir];
}

// Finger lifted or cancelled: sends the last bit of motion, lets go of the right button,
// then puts the cursor back where the stream input last put it (a tap without movement
// sends nothing at all)
- (void)cameraEndDrag {
    NineDCameraState state = _camState;
    if (state == NineDCameraStateDragging) {
        // What the low-pass still holds goes out now (within the limits), rounded
        _camCarryX = round(_camCarryX + _camPendingX);
        _camCarryY = round(_camCarryY + _camPendingY);
        _camPendingX = 0;
        _camPendingY = 0;
        [self cameraSendCarry];
    }
    if (state != NineDCameraStateIdle && state != NineDCameraStateArmed &&
        (_camLimitReparks > 0 || _camPauseReparks > 0)) {
        // To measure on a real phone how often a drag still stops for a repark
        Log(LOG_I, @"9D camera: drag of %.1f s, %lu repark(s) at a limit, %lu in a pause",
            [NSProcessInfo processInfo].systemUptime - _camDragStartTime,
            (unsigned long)_camLimitReparks, (unsigned long)_camPauseReparks);
    }
    _camLimitReparks = 0;
    _camPauseReparks = 0;
    _camState = NineDCameraStateIdle;
    _camPhaseToken++;
    [self cameraClearMotion];
    [self cameraStopLink];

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
    [self cameraClearMotion];
    [self cameraStopLink];
    _camDriftX = 0;
    _camDriftY = 0;
    _camPathX = 0;
    _camPathY = 0;
    _camLeadX = 0;
}

#pragma mark - Camera pad and stream fingers

// The stream input (StreamView) moves the cursor to a finger on the stream and clicks
// there. The right button of the pad must never be down at that moment: the cursor
// would land with it held on whatever window the finger touched (bag, quick slots...
// act on the right button release), and the camera would jump. StreamView posts this
// before it sends the touch down to the PC, and again when a stream finger is lifted.
// It also tells the client chooser guess that a tap on the stream ended.
- (void)streamTouchesChanged:(NSNotification *)note {
    if (_destroyed) {
        return;
    }
    NSUInteger count = [NineDMobile streamTouchCount];
    if (count > 0) {
        [self cameraSuspend];
    }
    else if (_camState == NineDCameraStateSuspended) {
        [self cameraScheduleResume];
    }

    if (_chooserOpen) {
        if (count > 0) {
            // A tap on the chooser: the launcher restarts its 60 s, so does the guess
            _chooserSawStreamTouch = YES;
            [self clientChooserRestartTimer];
        }
        else if (_chooserSawStreamTouch && !self.relativeTouchMode) {
            // That tap ended: a card or Back closes the chooser, the keys come back (the
            // click itself is sent by StreamView right after this). Not in relative touch
            // mode: there the first touches only move the cursor to a card (the pill and
            // the 60 s bring the keys back).
            [self clientChooserClosed];
        }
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
    [self cameraClearMotion];
    [self cameraStopLink];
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
    [self cameraClearMotion];
    [self cameraParkAndPressToward:0];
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
