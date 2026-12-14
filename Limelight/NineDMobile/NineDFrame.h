//
//  NineDFrame.h
//  Moonlight
//
//  9D Mobile: the game frame chosen before each fresh launch of the 9D game
//  (contract: 9D-build\tools\launcher\MOBILE-FRAME.md).
//
//  - "fit" (NineDFrameFit): today's way, a 16:9 stream cropped to fill the phone, the
//    launcher sizes the game to the phone's shape.
//  - "WxH" (like "1440x900"): exact frame. The app asks for a W x H stream with bit 31 of
//    gcmap set, the launcher switches the PC screen to W x H and the game covers it, and
//    the phone shows the whole stream at its own shape (black bars, never cropped).
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS

// "Fit the phone screen"
FOUNDATION_EXPORT NSString *const NineDFrameFit;
// Posted on the main thread by noteRunningApp:forPc:
FOUNDATION_EXPORT NSString *const NineDRunningAppNotedNotification;

@interface NineDFrame : NSObject

// Exact frames of the picker, "WxH", smallest first (the game's usual window sizes from
// ND_ScreenMode.cpp, minimum 1024x720, up to 1920x1080)
+ (NSArray<NSString *> *)frameSizes;

// YES (and the size) for a valid "WxH" exact frame; NO for NineDFrameFit, nil or junk.
// width / height may be NULL.
+ (BOOL)parseFrame:(NSString *)frame width:(int *)width height:(int *)height;

// NineDFrameFit or a valid "WxH"
+ (BOOL)isValidFrame:(NSString *)frame;

// Picker row text: "Fit the phone screen" or "1440 × 900  (16:10)"
+ (NSString *)titleForFrame:(NSString *)frame;

// Last choice of the picker for this PC (pre-selected next time), nil when none
+ (NSString *)lastChoiceForPc:(NSString *)pcUuid;
+ (void)setLastChoice:(NSString *)frame forPc:(NSString *)pcUuid;

// Frame the game session running on this PC was launched with from this phone, nil when
// unknown. Set when a launch succeeds, cleared by "Quit game". Any thread.
+ (NSString *)sessionFrameForPc:(NSString *)pcUuid appId:(NSString *)appId;
+ (void)setSessionFrame:(NSString *)frame forPc:(NSString *)pcUuid appId:(NSString *)appId;
+ (void)clearSessionFrameForPc:(NSString *)pcUuid appId:(NSString *)appId;

// What this phone last learned about the PC's running app outside the PC list screen
// (launch or resume succeeded: appId; "Quit game" or a resume that found nothing: "0").
// The PC list screen copies it into its cached host.currentGame (see takeNotedRunningApp)
// so the next tap offers the right thing. Any thread; posts
// NineDRunningAppNotedNotification on the main thread.
+ (void)noteRunningApp:(NSString *)appId forPc:(NSString *)pcUuid;
// The noted app id for this PC ("0" = none), removed by the call; nil when nothing noted
+ (NSString *)takeNotedRunningAppForPc:(NSString *)pcUuid;

// A resume found the game no longer running: the PC list screen shows the picker for this
// app once it has the PC's fresh app list. Kept 60 s at most. Any thread.
+ (void)requestPickerForPc:(NSString *)pcUuid appId:(NSString *)appId;
// YES (and the app id) once when a picker was requested for this PC; clears the request
+ (BOOL)takePickerRequestForPc:(NSString *)pcUuid appId:(NSString **)appId;

// Shows the "Choose the game frame" action sheet over presenter (iPad: popover on
// sourceView, or centered without an arrow when sourceView is nil). completion runs once,
// on the main thread, with NineDFrameFit or "WxH", or nil for Cancel.
// Returns the sheet (nil if presenter is nil; completion is not called then).
+ (UIAlertController *)presentPickerFrom:(UIViewController *)presenter
                              sourceView:(UIView *)sourceView
                                  pcUuid:(NSString *)pcUuid
                              completion:(void (^)(NSString *frame))completion;

@end

#endif
