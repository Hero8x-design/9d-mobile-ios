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
// Sends KEY_UP for every held key and latched modifier. Call on stop,
// focus loss and connection end so no key stays stuck on the PC.
- (void)releaseAll;
// Releases everything and stops all work (call before dropping the overlay)
- (void)destroy;

// ---- Used by NineDKeyView only ----
- (void)keyViewDown:(NineDKeyView *)view;
- (void)keyViewUp:(NineDKeyView *)view wasPressed:(BOOL)wasPressed cancelled:(BOOL)cancelled;
// Camera stick: wanted arrows (NINED_DIR_* mask, 0 = released) and how far the finger
// is pushed past the dead zone (0..1). Called on every finger move.
- (void)stickMovedDirs:(int)dirs strength:(CGFloat)strength;
- (void)editTouchBegan:(NineDKeyView *)view touch:(UITouch *)touch;
- (void)editTouchMoved:(NineDKeyView *)view touch:(UITouch *)touch;
- (void)editTouchEnded:(NineDKeyView *)view cancelled:(BOOL)cancelled;

@end

#endif
