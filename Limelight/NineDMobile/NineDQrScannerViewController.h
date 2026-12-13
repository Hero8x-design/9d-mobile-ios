//
//  NineDQrScannerViewController.h
//  Moonlight
//
//  9D Mobile: full-screen camera scanner for the launcher's pairing QR code.
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS

// text = the scanned QR text, or nil when the user closed the scanner.
// Called on the main thread after the scanner is dismissed.
typedef void (^NineDQrScanCompletion)(NSString *text);

@interface NineDQrScannerViewController : UIViewController

// Asks for the camera permission when needed (or explains how to allow it),
// then presents the scanner full screen over presenter. completion is only
// called when the scanner was shown.
+ (void)presentFrom:(UIViewController *)presenter completion:(NineDQrScanCompletion)completion;

- (instancetype)initWithCompletion:(NineDQrScanCompletion)completion;

@end

#endif
