//
//  NineDAboutViewController.h
//  Moonlight
//
//  9D Mobile: "About" screen opened from Settings: app name and version, the
//  GNU GPL v3 notice of this modified Moonlight, and links (opened in Safari) to the
//  source code, the privacy policy and the licence text.
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS

@interface NineDAboutViewController : UIViewController

// Shows the About screen above the given view controller: a centered sheet on an iPad,
// full screen on an iPhone (without hiding the screens under it, so nothing restarts
// when it closes)
+ (void)presentFrom:(UIViewController *)presenter;

@end

#endif
