//
//  NineDMobile.m
//  Moonlight
//
//  9D Mobile: settings and small helpers shared by the 9D flows.
//

#import "NineDMobile.h"

#if TARGET_OS_IOS

#import "NineDKeyDefaults.h"

NSString *const NineDAppName = @"Cửu Long Tranh Bá";

NSString *const NineDAutoStartKey = @"checkbox_9d_auto_start";
NSString *const NineDFillScreenKey = @"checkbox_9d_fill_screen";
NSString *const NineDAutoResolutionKey = @"checkbox_9d_auto_resolution";
NSString *const NineDOnlyGameKey = @"checkbox_9d_only_game";
NSString *const NineDLastPcKey = @"9d_last_pc";
NSString *const NineDCameraSpeedKey = @"list_9d_camera_speed";
NSString *const NineDStreamTouchesChangedNotification = @"NineDStreamTouchesChanged";
NSString *const NineDStreamKeyboardChangedNotification = @"NineDStreamKeyboardChanged";

// The toast on screen (main thread only)
static UILabel *sToastLabel;

// Last absolute cursor position sent by the stream input (main thread only)
static BOOL sHostCursorKnown;
static short sHostCursorX, sHostCursorY, sHostCursorRefWidth, sHostCursorRefHeight;

// Fingers on the stream right now (main thread only)
static NSUInteger sStreamTouchCount;

// The stream's on-screen keyboard is open (main thread only)
static BOOL sStreamKeyboardVisible;

@implementation NineDMobile

+ (BOOL)boolSetting:(NSString *)key {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:key] == nil) {
        return YES;
    }
    return [defaults boolForKey:key];
}

+ (void)setBoolSetting:(NSString *)key value:(BOOL)value {
    [[NSUserDefaults standardUserDefaults] setBool:value forKey:key];
}

+ (NineDCameraSpeed)cameraSpeed {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:NineDCameraSpeedKey] == nil) {
        return NineDCameraSpeedNormal;
    }
    NSInteger value = [defaults integerForKey:NineDCameraSpeedKey];
    if (value < NineDCameraSpeedSlow || value > NineDCameraSpeedFast) {
        return NineDCameraSpeedNormal;
    }
    return (NineDCameraSpeed)value;
}

+ (void)setCameraSpeed:(NineDCameraSpeed)speed {
    if (speed < NineDCameraSpeedSlow || speed > NineDCameraSpeedFast) {
        speed = NineDCameraSpeedNormal;
    }
    [[NSUserDefaults standardUserDefaults] setInteger:speed forKey:NineDCameraSpeedKey];
}

+ (void)noteHostCursorX:(short)x y:(short)y refWidth:(short)refWidth refHeight:(short)refHeight {
    if (refWidth <= 0 || refHeight <= 0) {
        return;
    }
    sHostCursorX = x;
    sHostCursorY = y;
    sHostCursorRefWidth = refWidth;
    sHostCursorRefHeight = refHeight;
    sHostCursorKnown = YES;
}

+ (void)forgetHostCursor {
    sHostCursorKnown = NO;
}

+ (BOOL)getHostCursorX:(short *)x y:(short *)y refWidth:(short *)refWidth refHeight:(short *)refHeight {
    if (!sHostCursorKnown || x == NULL || y == NULL || refWidth == NULL || refHeight == NULL) {
        return NO;
    }
    *x = sHostCursorX;
    *y = sHostCursorY;
    *refWidth = sHostCursorRefWidth;
    *refHeight = sHostCursorRefHeight;
    return YES;
}

+ (void)noteStreamTouchCount:(NSUInteger)count {
    if (count == sStreamTouchCount) {
        return;
    }
    sStreamTouchCount = count;
    [[NSNotificationCenter defaultCenter] postNotificationName:NineDStreamTouchesChangedNotification
                                                        object:nil];
}

+ (NSUInteger)streamTouchCount {
    return sStreamTouchCount;
}

+ (void)noteStreamKeyboardVisible:(BOOL)visible {
    visible = visible ? YES : NO;
    if (visible == sStreamKeyboardVisible) {
        return;
    }
    sStreamKeyboardVisible = visible;
    [[NSNotificationCenter defaultCenter] postNotificationName:NineDStreamKeyboardChangedNotification
                                                        object:nil];
}

+ (BOOL)streamKeyboardVisible {
    return sStreamKeyboardVisible;
}

+ (NSString *)lastPcUuid {
    return [[NSUserDefaults standardUserDefaults] stringForKey:NineDLastPcKey];
}

+ (void)setLastPcUuid:(NSString *)uuid {
    if (uuid.length > 0) {
        [[NSUserDefaults standardUserDefaults] setObject:uuid forKey:NineDLastPcKey];
    }
}

+ (NSString *)normalizedAppName:(NSString *)name {
    NSString *trimmed = [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return [trimmed precomposedStringWithCanonicalMapping];
}

+ (BOOL)isSameAppName:(NSString *)a as:(NSString *)b {
    if (a == nil || b == nil) {
        return NO;
    }
    return [[self normalizedAppName:a] caseInsensitiveCompare:[self normalizedAppName:b]] == NSOrderedSame;
}

+ (BOOL)isNineDAppName:(NSString *)name {
    return [self isSameAppName:name as:NineDAppName];
}

+ (int)aspectMilliForSize:(CGSize)size {
    CGFloat longSide = MAX(size.width, size.height);
    CGFloat shortSide = MIN(size.width, size.height);
    if (shortSide <= 0) {
        return 0;
    }
    return (int)lround(1000.0 * longSide / shortSide);
}

+ (UIWindow *)keyWindow {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *windowScene = (UIWindowScene *)scene;
            UIWindow *window = windowScene.keyWindow ?: windowScene.windows.firstObject;
            if (window != nil) {
                return window;
            }
        }
    }
    return nil;
}

+ (void)showToast:(NSString *)text {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self showToast:text];
        });
        return;
    }

    UIWindow *window = [self keyWindow];
    if (window == nil || text.length == 0) {
        return;
    }

    [sToastLabel removeFromSuperview];

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.userInteractionEnabled = NO;
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    label.font = [UIFont systemFontOfSize:15];
    label.textColor = NineDColor(NINED_RGB_TEXT, 1.0);
    label.backgroundColor = NineDColor(NINED_RGB_BG, 0.9);
    label.layer.cornerRadius = 10;
    label.clipsToBounds = YES;
    label.text = text;

    CGFloat padX = 14, padY = 8;
    CGFloat maxWidth = MIN(window.bounds.size.width * 0.8, 560.0);
    CGSize textSize = [label sizeThatFits:CGSizeMake(maxWidth - 2 * padX, CGFLOAT_MAX)];
    CGFloat width = MIN(ceil(textSize.width), maxWidth - 2 * padX) + 2 * padX;
    label.frame = CGRectMake(0, 0, width, ceil(textSize.height) + 2 * padY);
    CGFloat bottom = window.bounds.size.height - window.safeAreaInsets.bottom - 24;
    label.center = CGPointMake(window.bounds.size.width / 2, bottom - label.frame.size.height / 2);

    [window addSubview:label];
    sToastLabel = label;

    NSTimeInterval visibleTime = text.length > 60 ? 4.5 : 3.0;
    [UIView animateWithDuration:0.3
                          delay:visibleTime
                        options:UIViewAnimationOptionCurveEaseIn
                     animations:^{
        label.alpha = 0.0;
    }
                     completion:^(BOOL finished) {
        [label removeFromSuperview];
        if (sToastLabel == label) {
            sToastLabel = nil;
        }
    }];
}

@end

#endif
