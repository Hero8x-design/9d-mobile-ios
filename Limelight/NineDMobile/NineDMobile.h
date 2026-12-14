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
FOUNDATION_EXPORT NSString *const NineDFillScreenKey;
FOUNDATION_EXPORT NSString *const NineDAutoResolutionKey;
// 9D Mobile: no longer read, the app grid always shows only the 9D game (kept so
// Settings can overwrite an old "off" value with YES)
FOUNDATION_EXPORT NSString *const NineDOnlyGameKey;
FOUNDATION_EXPORT NSString *const NineDLastPcKey;
// "Camera speed" of the on-screen camera stick (NineDCameraSpeed value)
FOUNDATION_EXPORT NSString *const NineDCameraSpeedKey;

// Camera stick speeds, in the order of the settings row
typedef NS_ENUM(NSInteger, NineDCameraSpeed) {
    NineDCameraSpeedSlow = 0,
    NineDCameraSpeedNormal = 1,
    NineDCameraSpeedFast = 2,
};

@interface NineDMobile : NSObject

// On/off setting (default on when it was never saved)
+ (BOOL)boolSetting:(NSString *)key;
+ (void)setBoolSetting:(NSString *)key value:(BOOL)value;

// Camera stick speed (default Normal when it was never saved or is invalid)
+ (NineDCameraSpeed)cameraSpeed;
+ (void)setCameraSpeed:(NineDCameraSpeed)speed;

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
