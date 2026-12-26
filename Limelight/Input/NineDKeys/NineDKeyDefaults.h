//
//  NineDKeyDefaults.h
//  Moonlight
//
//  9D Mobile: default layout of the on-screen 9D keys (landscape), plus the
//  shared 9D texts (Vietnamese / English) and colors.
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS

#import "NineDKeySpec.h"

// Windows virtual-key codes used by Cuu Long Tranh Ba
#define NINED_VK_TAB 0x09
#define NINED_VK_RETURN 0x0D
#define NINED_VK_ESCAPE 0x1B
#define NINED_VK_SPACE 0x20
#define NINED_VK_END 0x23
#define NINED_VK_HOME 0x24
#define NINED_VK_LEFT 0x25
#define NINED_VK_UP 0x26
#define NINED_VK_RIGHT 0x27
#define NINED_VK_DOWN 0x28
#define NINED_VK_F2 0x71
#define NINED_VK_F5 0x74
#define NINED_VK_F11 0x7A
#define NINED_VK_F12 0x7B
#define NINED_VK_LSHIFT 0xA0
#define NINED_VK_LCONTROL 0xA2
#define NINED_VK_LMENU 0xA4   // left Alt
#define NINED_VK_OEM_3 0xC0   // ` ~
#define NINED_VK_OEM_6 0xDD   // ] }

#define NINED_ID_EDIT 100
#define NINED_ID_MENU 101
#define NINED_ID_KEYBOARD 121
#define NINED_ID_FILL 122
#define NINED_ID_EXIT 123
#define NINED_ID_SWITCH 124
// Left column (moved by the 2nd layout: Near / Far above Close / Chat)
#define NINED_ID_ESC 102
#define NINED_ID_CHAT 103
#define NINED_ID_CAMERA 104
#define NINED_ID_ZOOM_IN 105
#define NINED_ID_ZOOM_OUT 106

// 9D theme colors (0xRRGGBB)
#define NINED_RGB_RED 0x8E1B1B
#define NINED_RGB_RED_DARK 0x5A0E0E
#define NINED_RGB_GOLD 0xD9A441
#define NINED_RGB_BG 0x160C0A
#define NINED_RGB_TEXT 0xEEE4D0
#define NINED_RGB_EDIT 0x4CD964

// Color from 0xRRGGBB
FOUNDATION_EXPORT UIColor *NineDColor(uint32_t rgb, CGFloat alpha);

// 9D Mobile text by key (same names as the Android string resources).
// Vietnamese when the device prefers Vietnamese, English otherwise. On an iPad a text
// "<key>~ipad" is used when there is one (says iPad instead of phone).
FOUNDATION_EXPORT NSString *NineDText(NSString *key);

// YES on an iPad (or the iPad simulator). Safe on any thread.
FOUNDATION_EXPORT BOOL NineDIsPad(void);

// Help page opened by the "Help" / "Connection Help" buttons: the app's own guide and FAQ,
// not the game's home page (which also sells the game currency)
#define NINED_URL_HELP @"https://ninedragons.online/9d-remote"

// Revisions of the default layout (saved positions equal to an older default are
// recognised as never moved by hand)
// 1 = first layout (Near / Far right of the Camera pad, no Client key)
// 2 = Near / Far above Close / Chat, Client key on the top line (14/12)
// 3 = right-hand keys kept apart on squarish (iPad) screens (14/12)
// 4 = no Pick up key; Attack is the big key, 1..5 in a ring around it, 6..0 in an outer
//     ring (moved out of the menu) (15/12)
// 5 = Near / Far a little smaller and centered on Close / Chat (26/12)
#define NINED_LAYOUT_REVISION 5
// Right-hand keys whose place changed in revision 4 (110 = the old Pick up key)
#define NINED_ID_PICKUP_OLD 110
#define NINED_ID_ATTACK 111
// Outer ring keys 6, 7, 8, 9, 0 (125..129, revision 4)
#define NINED_ID_OUTER_RING 125
// Menu row 3: 150..154 were 6..0 before revision 4, 155 = `, 156 = F2
#define NINED_ID_MENU_ROW3_OLD 150
#define NINED_ID_MENU_ROW3_KEEP 155

// Corner a key keeps its distance to when the overlay is larger than the layout box
// (big iPad screens, see NineDKeyOverlay rebuild)
typedef NS_ENUM(NSInteger, NineDKeyCorner) {
    // Top line, edit / menu keys and the menu rows
    NineDKeyCornerTopLeft = 0,
    // Left column: Near, Far, Close, Chat, Camera pad
    NineDKeyCornerBottomLeft,
    // Right-hand keys: Attack, 1..5, 6..0, Tab, Ctrl, Alt, B (and the old Pick up key)
    NineDKeyCornerBottomRight,
};

@interface NineDKeyDefaults : NSObject

// aspect = overlay width / height, used to space the menu rows so keys do
// not overlap on wide or squarish screens (current revision)
+ (NSArray<NineDKeySpec *> *)createWithAspect:(CGFloat)aspect;

// The default layout of one revision (1..NINED_LAYOUT_REVISION, see above)
+ (NSArray<NineDKeySpec *> *)createWithAspect:(CGFloat)aspect revision:(NSInteger)revision;

+ (NineDKeyCorner)cornerForKeyId:(NSInteger)keyId;

// Default {x, y, size} of the keys whose place changed since the first layout, as the
// FIRST layout had them (same fractions as NineDKeySpec), by key id. A saved position
// equal to one of these was never moved by hand (edit mode saves every key), so the
// overlay drops it and the key goes to its new default place.
+ (NSDictionary<NSNumber *, NSArray<NSNumber *> *> *)legacyDefaultsWithAspect:(CGFloat)aspect;

@end

#endif
