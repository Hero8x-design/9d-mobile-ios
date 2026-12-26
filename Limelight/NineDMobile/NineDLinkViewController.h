//
//  NineDLinkViewController.h
//  Moonlight
//
//  9D Remote P0 test screen "NineLink P0" (only with NINELINK_P0): starts the embedded
//  Tailscale node, shows its state and account, lets the tester log in (Safari view, or
//  the link / QR code on another device while the state is NeedsLogin), lists the
//  tailnet's devices and opens the stream tunnel 127.0.0.1 -> PC. The node and the tunnel
//  keep running after this screen closes (until "Stop node"), so the PC list and the
//  stream can use them. Mirrors the Android NineLinkP0Activity.
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS && defined(NINELINK_P0)

@interface NineDLinkViewController : UIViewController

// Shows the screen above the given view controller (like NineDAboutViewController)
+ (void)presentFrom:(UIViewController *)presenter;

@end

#endif
