//
//  NineDKeyOverlay.h
//  Moonlight
//
//  9D Mobile: transparent view over the stream that holds the on-screen 9D keys.
//  Touches on a key never reach the stream; touches anywhere else pass through
//  (except in edit mode, where the whole overlay swallows them).
//  Everything here runs on the main thread.
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS

#import "NineDKeySpec.h"

@class NineDKeyOverlay;
@class NineDKeyView;

// Actions of the keys that are not plain PC keys (implemented by the stream view controller)
@protocol NineDKeyOverlayDelegate <NSObject>
@optional
// Keyboard key (id 121): show / hide the on-screen keyboard
- (void)nineDKeyOverlayToggleKeyboard:(NineDKeyOverlay *)overlay;
// Fill key (id 122): switch the video between crop-to-fill and letterbox
- (void)nineDKeyOverlayToggleFill:(NineDKeyOverlay *)overlay;
// Exit key (id 123): open the quit / leave dialog. All keys are released before this is called.
- (void)nineDKeyOverlayRequestQuit:(NineDKeyOverlay *)overlay;
// Client key (id 124): send F24 to the 9D launcher (client chooser). All keys are released
// before this is called. The receiver calls -noteClientSwitchKeySent once F24 is sent.
- (void)nineDKeyOverlayRequestClientSwitch:(NineDKeyOverlay *)overlay;
@end

// Name of the NSUserDefaults suite of the key layout (like the Android "OSC_9D" prefs)
FOUNDATION_EXPORT NSString *const NineDKeyLayoutSuiteName;

@interface NineDKeyOverlay : UIView

@property (nonatomic, weak) id<NineDKeyOverlayDelegate> delegate;
// Key opacity in percent (10..100)
@property (nonatomic) NSInteger opacity;
@property (nonatomic, readonly, getter=isEditing) BOOL editing;

// "Show 9D keys" setting (standard NSUserDefaults, default on)
+ (BOOL)isEnabled;
+ (void)setEnabled:(BOOL)enabled;
// "9D key opacity" setting in percent (standard NSUserDefaults, default 70)
+ (NSInteger)savedOpacity;
// Forgets the saved key layout (like the Android "reset 9D keys" setting)
+ (void)resetSavedLayout;

- (instancetype)initWithFrame:(CGRect)frame;

// (Re)builds all keys for the current size. Called by itself when the size changes.
- (void)refreshLayout;
- (void)show;
// Hides the keys and releases everything that is held
- (void)hide;
// Sends KEY_UP for every held key and latched modifier and lets go of the camera
// pad's right mouse button. Call on stop, focus loss and connection end so nothing
// stays stuck on the PC.
- (void)releaseAll;
// Releases everything and stops all work (call before dropping the overlay)
- (void)destroy;

// Game frame size of the stream in PC pixels (streamConfig width x height); the camera
// pad's cursor drift limit grows with it. Zero = unknown (smallest frame assumed).
@property (nonatomic) CGSize hostFrameSize;

// F24 (client chooser key) was just sent to the PC, by the Client key or the in-stream
// menu. The launcher opens its client chooser (or closes it when it is open), and the
// phone cannot see which: the keys hide (all game keys and the Camera pad, so taps on
// the stream reach the chooser as mouse clicks) when the chooser is believed closed, and
// a small "Show keys" pill stays on screen. The keys come back after the next tap on the
// stream ends (tapping a card or Back closes the chooser), with the pill, when no tap
// came for about as long as the launcher waits (60 s), when F24 is sent again while the
// chooser is believed open, and when the stream ends or restarts.
// In relative (trackpad) touch mode a finger on the stream first moves the cursor, so the
// end of a touch says nothing: there only the pill and the 60 s bring the keys back.
- (void)noteClientSwitchKeySent;
// The stream uses relative (trackpad) touch input (settings: absolute touch off)
@property (nonatomic) BOOL relativeTouchMode;
// YES while the keys are hidden for the client chooser
@property (nonatomic, readonly, getter=isHiddenForClientChooser) BOOL hiddenForClientChooser;

// ---- Used by NineDKeyView only ----
- (void)keyViewDown:(NineDKeyView *)view;
- (void)keyViewUp:(NineDKeyView *)view wasPressed:(BOOL)wasPressed cancelled:(BOOL)cancelled;
// Camera pad (right mouse button drag), points in the pad view's coordinates.
// Began / moved / ended of the one finger that owns the pad; ended also on cancel.
- (void)cameraPadBegan:(NineDKeyView *)view point:(CGPoint)point;
- (void)cameraPadMoved:(NineDKeyView *)view point:(CGPoint)point;
- (void)cameraPadEnded:(NineDKeyView *)view;
- (void)editTouchBegan:(NineDKeyView *)view touch:(UITouch *)touch;
- (void)editTouchMoved:(NineDKeyView *)view touch:(UITouch *)touch;
- (void)editTouchEnded:(NineDKeyView *)view cancelled:(BOOL)cancelled;

@end

#endif
