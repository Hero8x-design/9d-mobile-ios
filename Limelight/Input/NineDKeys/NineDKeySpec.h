//
//  NineDKeySpec.h
//  Moonlight
//
//  9D Mobile: default definition of one on-screen 9D key (immutable).
//  Positions are fractions so they work on every screen size:
//  x = left edge / overlay width, y = top edge / overlay height,
//  size = diameter / overlay height.
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS

typedef NS_ENUM(NSInteger, NineDKeyKind) {
    // Short press = key down + key up
    NineDKeyKindTap,
    // Key stays down while the finger is down (e.g. zoom)
    NineDKeyKindHold,
    // Ctrl / Alt latch that is combined with the next key or a tap on the stream
    NineDKeyKindLatchMod,
    // Camera pad: dragging on it drags with the right mouse button held (turns the
    // camera like on the PC). The name is kept from the old arrow-key stick.
    NineDKeyKindCameraStick,
    // Shows / hides the menu group keys
    NineDKeyKindMenuToggle,
    // Enters / leaves layout edit mode
    NineDKeyKindEditToggle,
    // Shows / hides the on-screen keyboard
    NineDKeyKindKeyboardToggle,
    // Switches the video between crop-to-fill and letterbox
    NineDKeyKindFillToggle,
    // Opens the quit / leave dialog
    NineDKeyKindQuit,
    // "Switch / open client": sends F24 to the 9D launcher on the PC, which opens (or
    // closes) its client chooser (9D-build\tools\launcher\MOBILE-CLIENT-SWITCH.md)
    NineDKeyKindClientSwitch,
};

// Keys of this group are always shown
#define NINED_GROUP_ALWAYS 0
// Keys of this group are shown only while the menu is open
#define NINED_GROUP_MENU 1

@interface NineDKeySpec : NSObject

// Stable id, used as the key of the saved position
@property (nonatomic, readonly) NSInteger keyId;
// Big label, nil = show the hint big instead
@property (nonatomic, readonly, copy) NSString *label;
// Key name shown small under the label (or big when there is no label)
@property (nonatomic, readonly, copy) NSString *hint;
// Windows virtual-key code, 0 = none
@property (nonatomic, readonly) int vk;
@property (nonatomic, readonly) NineDKeyKind kind;
@property (nonatomic, readonly) NSInteger group;
@property (nonatomic, readonly) CGFloat x;
@property (nonatomic, readonly) CGFloat y;
@property (nonatomic, readonly) CGFloat size;
// MODIFIER_* bit of Limelight.h, only for NineDKeyKindLatchMod
@property (nonatomic, readonly) uint8_t modBit;

- (instancetype)initWithId:(NSInteger)keyId
                     label:(NSString *)label
                      hint:(NSString *)hint
                        vk:(int)vk
                      kind:(NineDKeyKind)kind
                     group:(NSInteger)group
                         x:(CGFloat)x
                         y:(CGFloat)y
                      size:(CGFloat)size
                    modBit:(uint8_t)modBit;

// YES for keys that send a VK when pressed (tap / hold)
- (BOOL)sendsKey;

@end

#endif
