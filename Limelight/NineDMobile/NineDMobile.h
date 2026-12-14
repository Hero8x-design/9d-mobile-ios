//
//  NineDMobile.h
//  Moonlight
//
//  9D Mobile: settings and small helpers shared by the 9D flows
//  (auto start, fill screen, automatic resolution, 9D-only app grid).
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS

// Name of the game's app entry in Sunshine (created by the 9D launcher)
FOUNDATION_EXPORT NSString *const NineDAppName;

// Standard NSUserDefaults keys (same names as the Android preferences)
FOUNDATION_EXPORT NSString *const NineDAutoStartKey;
// No longer read (the game frame picker replaced "Fill the phone screen" and "Automatic
// resolution", see NineDFrame.h); kept so the names stay reserved
FOUNDATION_EXPORT NSString *const NineDFillScreenKey;
FOUNDATION_EXPORT NSString *const NineDAutoResolutionKey;
// 9D Mobile: no longer read, the app grid always shows only the 9D game (kept so
// Settings can overwrite an old "off" value with YES)
FOUNDATION_EXPORT NSString *const NineDOnlyGameKey;
FOUNDATION_EXPORT NSString *const NineDLastPcKey;
// "Camera speed" of the on-screen camera pad (NineDCameraSpeed value)
FOUNDATION_EXPORT NSString *const NineDCameraSpeedKey;
// Posted (main thread, no object) when the number of fingers on the stream changes;
// read it with +streamTouchCount
FOUNDATION_EXPORT NSString *const NineDStreamTouchesChangedNotification;
// Posted (main thread, no object) when the stream's on-screen keyboard opens or closes;
// read it with +streamKeyboardVisible
FOUNDATION_EXPORT NSString *const NineDStreamKeyboardChangedNotification;

// Camera pad drag speeds, in the order of the settings row
typedef NS_ENUM(NSInteger, NineDCameraSpeed) {
    NineDCameraSpeedSlow = 0,
    NineDCameraSpeedNormal = 1,
    NineDCameraSpeedFast = 2,
};

@interface NineDMobile : NSObject

// On/off setting (default on when it was never saved)
+ (BOOL)boolSetting:(NSString *)key;
+ (void)setBoolSetting:(NSString *)key value:(BOOL)value;

// Camera pad drag speed (default Normal when it was never saved or is invalid)
+ (NineDCameraSpeed)cameraSpeed;
+ (void)setCameraSpeed:(NineDCameraSpeed)speed;

// Last absolute cursor position the stream input sent to the PC (the arguments of
// LiSendMousePositionEvent), so the camera pad can put the cursor back after a drag.
// Main thread only.
+ (void)noteHostCursorX:(short)x y:(short)y refWidth:(short)refWidth refHeight:(short)refHeight;
// The stream moved the cursor by relative motion: the last position is no longer known
+ (void)forgetHostCursor;
// NO (and the outputs untouched) when no position is known
+ (BOOL)getHostCursorX:(short *)x y:(short *)y refWidth:(short *)refWidth refHeight:(short *)refHeight;

// Fingers on the stream itself (not on the 9D keys, no real mouse). StreamView sets it
// before it sends a touch down to the PC and when a finger is lifted or cancelled; every
// change posts NineDStreamTouchesChangedNotification at once on the main thread.
// Main thread only.
+ (void)noteStreamTouchCount:(NSUInteger)count;
+ (NSUInteger)streamTouchCount;

// The stream's on-screen keyboard is open (StreamView sets it when its text field starts
// and ends editing; every change posts NineDStreamKeyboardChangedNotification at once on
// the main thread). The 9D keys hide while it is open. Main thread only.
+ (void)noteStreamKeyboardVisible:(BOOL)visible;
+ (BOOL)streamKeyboardVisible;

// uuid of the PC the 9D game was last started on, or nil
+ (NSString *)lastPcUuid;
+ (void)setLastPcUuid:(NSString *)uuid;

// Same app name, ignoring case, outer spaces and Unicode composition (Vietnamese accents)
+ (BOOL)isSameAppName:(NSString *)a as:(NSString *)b;
+ (BOOL)isNineDAppName:(NSString *)name;

// round(1000 * long side / short side), 0 for an empty size
+ (int)aspectMilliForSize:(CGSize)size;

// Short message near the bottom of the key window (like an Android Toast). Any thread.
+ (void)showToast:(NSString *)text;

@end

#endif
