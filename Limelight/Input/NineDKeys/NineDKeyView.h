//
//  NineDKeyView.h
//  Moonlight
//
//  9D Mobile: one round on-screen key. Input logic lives in NineDKeyOverlay;
//  this view only draws itself and turns touches into overlay calls.
//

#import <UIKit/UIKit.h>

#if TARGET_OS_IOS

#import "NineDKeySpec.h"

@class NineDKeyOverlay;

// Camera stick directions (bit mask)
#define NINED_DIR_LEFT 1
#define NINED_DIR_UP 2
#define NINED_DIR_RIGHT 4
#define NINED_DIR_DOWN 8

@interface NineDKeyView : UIView

@property (nonatomic, readonly) NineDKeySpec *spec;
// Opacity in percent (10..100)
@property (nonatomic) NSInteger opacity;
// YES while a finger holds this key down
@property (nonatomic, readonly) BOOL pressedKey;
// Uptime (seconds) of the last key down
@property (nonatomic, readonly) NSTimeInterval downTime;

- (instancetype)initWithOverlay:(NineDKeyOverlay *)overlay spec:(NineDKeySpec *)spec;

- (void)setLatched:(BOOL)latched locked:(BOOL)locked;

// Clears all touch state without sending anything (the overlay releases keys itself)
- (void)resetState;

@end

#endif
