//
//  NineDLinkViewController.h
//  Moonlight
//
//  9D Remote screen "Play away from home" (only with NINED_LINK): turns the embedded
//  Tailscale node on and off, logs in and out of Tailscale (Safari view, or the link / QR
//  code on another device while a login is needed), lists the PCs of the player's tailnet
//  and remembers the chosen one (asks before closing while none is chosen). Opens from Settings, the PC list and a PC's long-press
//  menu; it needs no PC to be paired. The node and the connection keep running after this
//  screen closes, so the PC list and the stream can use them.
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS && defined(NINED_LINK)

@interface NineDLinkViewController : UIViewController

// Shows the screen above the given view controller (like NineDAboutViewController)
+ (void)presentFrom:(UIViewController *)presenter;

@end

#endif
