//
//  StreamView.h
//  Moonlight
//
//  Created by Cameron Gutman on 10/19/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "ControllerSupport.h"
#import "OnScreenControls.h"
#import "StreamConfiguration.h"

@protocol UserInteractionDelegate <NSObject>

- (void) userInteractionBegan;
- (void) userInteractionEnded;

@end

#if TARGET_OS_TV
@interface StreamView : UIView <UITextFieldDelegate>
#else
@interface StreamView : UIView <UITextFieldDelegate, UIPointerInteractionDelegate>
#endif

- (void) setupStreamView:(ControllerSupport*)controllerSupport
     interactionDelegate:(id<UserInteractionDelegate>)interactionDelegate
                  config:(StreamConfiguration*)streamConfig;
- (void) showOnScreenControls;
- (OnScreenControlsLevel) getCurrentOscState;
- (CGSize) getVideoAreaSize;

#if !TARGET_OS_TV
- (void) updateCursorLocation:(CGPoint)location isMouse:(BOOL)isMouse;
#endif

// Shows / hides the on-screen keyboard (same as the three-finger tap)
- (void) toggleKeyboard;

#if TARGET_OS_IOS
// 9D Mobile: crop the video to fill the view (YES) or use the settings' scaling (NO).
// No effect when the settings use Stretch, or after setNineDWholeFrame.
- (void) setFillVideo:(BOOL)fill;
- (BOOL) isFillVideo;
// 9D Mobile game frame: the whole video at its own shape, centered with black bars
// (aspect-fit), whatever the scaling setting (Stretch too), for the rest of the stream.
// Touch and mouse input map onto the fitted video (adjustCoordinatesForVideoArea).
- (void) setNineDWholeFrame;
#endif

@end
