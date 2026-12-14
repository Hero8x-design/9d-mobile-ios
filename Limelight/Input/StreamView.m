//
//  StreamView.m
//  Moonlight
//
//  Created by Cameron Gutman on 10/19/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "StreamView.h"
#include <Limelight.h>
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>
#import "DataManager.h"
#import "ControllerSupport.h"
#import "KeyboardSupport.h"
#import "RelativeTouchHandler.h"
#import "AbsoluteTouchHandler.h"
#import "KeyboardInputField.h"
#import "NineDMobile.h"
#if TARGET_OS_IOS
#import "NineDTypingBar.h"
#endif

@implementation StreamView {
    OnScreenControls* onScreenControls;
    
    KeyboardInputField* keyInputField;
    BOOL isInputingText;
    NSMutableSet* keysDown;
    
    float streamAspectRatio;
    int videoScalingMode;
    // Scaling mode chosen in the settings (videoScalingMode may differ in 9D fill mode)
    int baseVideoScalingMode;
#if TARGET_OS_IOS
    // 9D Mobile: whole game frame, aspect-fit for good (setNineDWholeFrame)
    BOOL nineDWholeFrame;
    // 9D Mobile: typed text above the on-screen keyboard (while it is open)
    NineDTypingBar* nineDTypingBar;
    // 9D Mobile: a keyboard notification came since the text field was last opened, and
    // the token of the pending "did a keyboard come up" check
    BOOL nineDKeyboardSeen;
    NSUInteger nineDKeyboardCheckToken;
#endif

    // iOS 13.4 mouse support
    NSInteger lastMouseButtonMask;
    float lastMouseX;
    float lastMouseY;
    CGPoint lastScrollTranslation;
    
    UIResponder* touchHandler;
    
    id<UserInteractionDelegate> interactionDelegate;
    __weak ControllerSupport* controllerSupport;
    NSTimer* interactionTimer;
    BOOL hasUserInteracted;
#if !TARGET_OS_TV
    NSInteger lastHingeStatus;
#endif
    
    NSDictionary<NSString *, NSNumber *> *dictCodes;
}

- (void) setupStreamView:(ControllerSupport*)controllerSupport
     interactionDelegate:(id<UserInteractionDelegate>)interactionDelegate
                  config:(StreamConfiguration*)streamConfig {
    self->interactionDelegate = interactionDelegate;
    self->controllerSupport = controllerSupport;
    self->streamAspectRatio = (float)streamConfig.width / (float)streamConfig.height;
#if TARGET_OS_IOS
    // 9D Mobile: no finger (or keyboard) of an earlier stream can still count
    [NineDMobile noteStreamTouchCount:0];
    [NineDMobile noteStreamKeyboardVisible:NO];
    // Whether a keyboard really comes up when the text field opens (toggleKeyboard)
    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    NSArray<NSNotificationName> *keyboardNotes = @[UIKeyboardWillShowNotification, UIKeyboardDidShowNotification,
                                                   UIKeyboardWillChangeFrameNotification, UIKeyboardDidChangeFrameNotification];
    for (NSNotificationName name in keyboardNotes) {
        [center removeObserver:self name:name object:nil];
        [center addObserver:self selector:@selector(nineDKeyboardNotification:) name:name object:nil];
    }
#endif

    TemporarySettings* settings = [[[DataManager alloc] init] getSettings];

    // The video can extend past our bounds when it's scaled to fill them
    self->videoScalingMode = settings.videoScalingMode;
    self->baseVideoScalingMode = settings.videoScalingMode;
    self.clipsToBounds = (videoScalingMode == VIDEO_SCALING_FILL);

    keysDown = [[NSMutableSet alloc] init];
    keyInputField = [[KeyboardInputField alloc] initWithFrame:CGRectZero];
    [keyInputField setKeyboardType:UIKeyboardTypeDefault];
    [keyInputField setAutocorrectionType:UITextAutocorrectionTypeNo];
    [keyInputField setAutocapitalizationType:UITextAutocapitalizationTypeNone];
    [keyInputField setSpellCheckingType:UITextSpellCheckingTypeNo];
    [self addSubview:keyInputField];
    
#if TARGET_OS_TV
    // tvOS requires RelativeTouchHandler to manage Apple Remote input
    self->touchHandler = [[RelativeTouchHandler alloc] initWithView:self];
#else
    // iOS uses RelativeTouchHandler or AbsoluteTouchHandler depending on user preference
    if (settings.absoluteTouchMode) {
        self->touchHandler = [[AbsoluteTouchHandler alloc] initWithView:self];
    }
    else {
        self->touchHandler = [[RelativeTouchHandler alloc] initWithView:self];
    }
    
    onScreenControls = [[OnScreenControls alloc] initWithView:self controllerSup:controllerSupport streamConfig:streamConfig];
    OnScreenControlsLevel level = (OnScreenControlsLevel)[settings.onscreenControls integerValue];
    if (settings.absoluteTouchMode) {
        Log(LOG_I, @"On-screen controls disabled in absolute touch mode");
        [onScreenControls setLevel:OnScreenControlsLevelOff];
    }
    else if (level == OnScreenControlsLevelAuto) {
        [controllerSupport initAutoOnScreenControlMode:onScreenControls];
    }
    else {
        Log(LOG_I, @"Setting manual on-screen controls level: %d", (int)level);
        [onScreenControls setLevel:level];
    }
    
    // It would be nice to just use GCMouse,
    // but unfortunately that isn't possible today. GCMouse doesn't recognize many
    // mice correctly, but UIKit does. We will register for both and ignore UIKit
    // events if a GCMouse is connected.
    [self addInteraction:[[UIPointerInteraction alloc] initWithDelegate:self]];
    
    UIPanGestureRecognizer *discreteMouseWheelRecognizer = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(mouseWheelMovedDiscrete:)];
    discreteMouseWheelRecognizer.maximumNumberOfTouches = 0;
    discreteMouseWheelRecognizer.allowedScrollTypesMask = UIScrollTypeMaskDiscrete;
    discreteMouseWheelRecognizer.allowedTouchTypes = @[@(UITouchTypeIndirectPointer)];
    [self addGestureRecognizer:discreteMouseWheelRecognizer];
    
    UIPanGestureRecognizer *continuousMouseWheelRecognizer = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(mouseWheelMovedContinuous:)];
    continuousMouseWheelRecognizer.maximumNumberOfTouches = 0;
    continuousMouseWheelRecognizer.allowedScrollTypesMask = UIScrollTypeMaskContinuous;
    continuousMouseWheelRecognizer.allowedTouchTypes = @[@(UITouchTypeIndirectPointer)];
    [self addGestureRecognizer:continuousMouseWheelRecognizer];
    
    UIHoverGestureRecognizer *stylusHoverRecognizer = [[UIHoverGestureRecognizer alloc] initWithTarget:self action:@selector(sendStylusHoverEvent:)];
    stylusHoverRecognizer.allowedTouchTypes = @[@(UITouchTypePencil)];
    [self addGestureRecognizer:stylusHoverRecognizer];
    if (@available(iOS 27.1, *)) {
        lastHingeStatus = UIHingeStatusUnknown;
        __weak typeof(self) weakSelf = self;
        UIHingeInteraction *hingeInteraction = [[UIHingeInteraction alloc] initWithUpdateHandler:^(UIHingeInteraction *interaction, UIHingeInteractionUpdate *update) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf == nil) {
                return;
            }
            UIHingeStatus status = update.hinge != nil ? update.hinge.status : UIHingeStatusUnknown;
            if (status != strongSelf->lastHingeStatus) {
                strongSelf->lastHingeStatus = status;
                [strongSelf->onScreenControls updateLayout];
            }
        }];
        [self addInteraction:hingeInteraction];
    }
#endif
    
    // This is critical to ensure keyboard events are delivered to this
    // StreamView and not our parent UIView, especially on tvOS.
    [self becomeFirstResponder];
}

- (void)startInteractionTimer {
    // Restart user interaction tracking
    hasUserInteracted = NO;
    
    BOOL timerAlreadyRunning = interactionTimer != nil;
    
    // Start/restart the timer
    [interactionTimer invalidate];
    interactionTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                        target:self
                        selector:@selector(interactionTimerExpired:)
                        userInfo:nil
                        repeats:NO];
    
    // Notify the delegate if this was a new user interaction
    if (!timerAlreadyRunning) {
        [interactionDelegate userInteractionBegan];
    }
}

- (void)interactionTimerExpired:(NSTimer *)timer {
    if (!hasUserInteracted) {
        // User has finished touching the screen
        interactionTimer = nil;
        [interactionDelegate userInteractionEnded];
    }
    else {
        // User is still touching the screen. Restart the timer.
        [self startInteractionTimer];
    }
}

- (void) showOnScreenControls {
#if !TARGET_OS_TV
    [onScreenControls show];
#endif
}

- (OnScreenControlsLevel) getCurrentOscState {
    if (onScreenControls == nil) {
        return OnScreenControlsLevelOff;
    }
    else {
        return [onScreenControls getLevel];
    }
}

- (CGSize) getVideoAreaSize {
    if (streamAspectRatio <= 0) {
        // Not set up yet
        return self.bounds.size;
    }

    switch (videoScalingMode) {
        case VIDEO_SCALING_STRETCH:
            // Fill our bounds, distorting the video if the aspect ratios differ
            return self.bounds.size;

        case VIDEO_SCALING_FILL:
            // Fill our bounds while preserving the aspect ratio, cropping the edges
            // of the video that don't fit (like the sides of a 16:9 stream on the
            // inner display of iPhone Duo)
            if (self.bounds.size.width > self.bounds.size.height * streamAspectRatio) {
                return CGSizeMake(self.bounds.size.width, self.bounds.size.width / streamAspectRatio);
            } else {
                return CGSizeMake(self.bounds.size.height * streamAspectRatio, self.bounds.size.height);
            }

        case VIDEO_SCALING_FIT:
        default:
            if (self.bounds.size.width > self.bounds.size.height * streamAspectRatio) {
                return CGSizeMake(self.bounds.size.height * streamAspectRatio, self.bounds.size.height);
            } else {
                return CGSizeMake(self.bounds.size.width, self.bounds.size.width / streamAspectRatio);
            }
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];

    // Our size can change mid-stream (rotation, iPad multitasking, or folding and
    // unfolding a foldable like iPhone Duo), so keep the video layer sized to the
    // same video region that we use for mapping touch and mouse input.
    CGSize videoSize = [self getVideoAreaSize];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (CALayer* layer in self.layer.sublayers) {
        if ([layer isKindOfClass:[AVSampleBufferDisplayLayer class]]) {
            layer.position = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
            layer.bounds = CGRectMake(0, 0, videoSize.width, videoSize.height);
        }
    }
    [CATransaction commit];

#if !TARGET_OS_TV
    [onScreenControls updateLayout];
#endif
}

- (CGPoint) adjustCoordinatesForVideoArea:(CGPoint)point {
    // These are now relative to the StreamView, however we need to scale them
    // further to make them relative to the actual video portion.
    float x = point.x - self.bounds.origin.x;
    float y = point.y - self.bounds.origin.y;
    
    // For some reason, we don't seem to always get to the bounds of the window
    // so we'll subtract 1 pixel if we're to the left/below of the origin and
    // and add 1 pixel if we're to the right/above. It should be imperceptible
    // to the user but it will allow activation of gestures that require contact
    // with the edge of the screen (like Aero Snap).
    if (x < self.bounds.size.width / 2) {
        x--;
    }
    else {
        x++;
    }
    if (y < self.bounds.size.height / 2) {
        y--;
    }
    else {
        y++;
    }
    
    // The video is centered in our bounds (see layoutSubviews)
    CGSize videoSize = [self getVideoAreaSize];
    CGPoint videoOrigin = CGPointMake(self.bounds.size.width / 2 - videoSize.width / 2,
                                      self.bounds.size.height / 2 - videoSize.height / 2);
    
    // Confine the cursor to the video region. We don't just discard events outside
    // the region because we won't always get one exactly when the mouse leaves the region.
    return CGPointMake(MIN(MAX(x, videoOrigin.x), videoOrigin.x + videoSize.width) - videoOrigin.x,
                       MIN(MAX(y, videoOrigin.y), videoOrigin.y + videoSize.height) - videoOrigin.y);
}

#if !TARGET_OS_TV

- (uint16_t)getRotationFromAzimuthAngle:(float)azimuthAngle {
    // iOS reports azimuth of 0 when the stylus is pointing west, but Moonlight expects
    // rotation of 0 to mean the stylus is pointing north. Rotate the azimuth angle
    // clockwise by 90 degrees to convert from iOS to Moonlight rotation conventions.
    int32_t rotationAngle = (azimuthAngle - M_PI_2) * (180.f / M_PI);
    if (rotationAngle < 0) {
        rotationAngle += 360;
    }
    return (uint16_t)rotationAngle;
}

- (uint8_t)getTiltFromAltitudeAngle:(float)altitudeAngle {
    // iOS reports an altitude of 0 when the stylus is parallel to the touch surface,
    // while Moonlight expects a tilt of 0 when the stylus is perpendicular to the surface.
    // Subtract the tilt angle from 90 to convert from iOS to Moonlight tilt conventions.
    uint8_t altitudeDegs = abs((int16_t)(altitudeAngle * (180.f / M_PI)));
    return 90 - MIN(90, altitudeDegs);
}

- (BOOL)sendStylusEvent:(UITouch*)event {
    uint8_t type;
    
    // Don't touch stylus events if the host doesn't support them. We want to pass
    // them as normal touches for legacy hosts that don't understand pen events.
    if (!(LiGetHostFeatureFlags() & LI_FF_PEN_TOUCH_EVENTS)) {
        return NO;
    }
    
    switch (event.phase) {
        case UITouchPhaseBegan:
            type = LI_TOUCH_EVENT_DOWN;
            break;
        case UITouchPhaseMoved:
            type = LI_TOUCH_EVENT_MOVE;
            break;
        case UITouchPhaseEnded:
            type = LI_TOUCH_EVENT_UP;
            break;
        case UITouchPhaseCancelled:
            type = LI_TOUCH_EVENT_CANCEL;
            break;
        default:
            return YES;
    }

    CGPoint location = [self adjustCoordinatesForVideoArea:[event locationInView:self]];
    CGSize videoSize = [self getVideoAreaSize];
    
    return LiSendPenEvent(type, LI_TOOL_TYPE_PEN, 0, location.x / videoSize.width, location.y / videoSize.height,
                          (event.force / event.maximumPossibleForce) / sin(event.altitudeAngle),
                          0.0f, 0.0f,
                          [self getRotationFromAzimuthAngle:[event azimuthAngleInView:self]],
                          [self getTiltFromAltitudeAngle:event.altitudeAngle]) != LI_ERR_UNSUPPORTED;
}

- (void)sendStylusHoverEvent:(UIHoverGestureRecognizer*)gesture {
    uint8_t type;
    
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            type = LI_TOUCH_EVENT_HOVER;
            break;

        case UIGestureRecognizerStateEnded:
            type = LI_TOUCH_EVENT_HOVER_LEAVE;
            break;

        default:
            return;
    }

    CGPoint location = [self adjustCoordinatesForVideoArea:[gesture locationInView:self]];
    CGSize videoSize = [self getVideoAreaSize];
    
    float distance = gesture.zOffset;
    uint16_t rotationAngle = [self getRotationFromAzimuthAngle:[gesture azimuthAngleInView:self]];
    uint8_t tiltAngle = [self getTiltFromAltitudeAngle:gesture.altitudeAngle];
    
    LiSendPenEvent(type, LI_TOOL_TYPE_PEN, 0, location.x / videoSize.width, location.y / videoSize.height,
                   distance, 0.0f, 0.0f, rotationAngle, tiltAngle);
}

#endif

#if TARGET_OS_IOS
// 9D Mobile: tells the camera pad how many fingers are on the stream now (fingers on
// the 9D keys belong to other views; a real mouse is not a finger). Called before the
// touch is sent to the PC, so a right button held by the pad is released first.
- (void)nineDNoteStreamTouches:(UIEvent *)event {
    NSUInteger count = 0;
    for (UITouch *touch in [event touchesForView:self]) {
        if (touch.type == UITouchTypeIndirectPointer) {
            continue;
        }
        if (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled) {
            continue;
        }
        count++;
    }
    [NineDMobile noteStreamTouchCount:count];
}
#endif

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
#if TARGET_OS_IOS
    [self nineDNoteStreamTouches:event];
#endif
    if ([self handleMouseButtonEvent:BUTTON_ACTION_PRESS
                          forTouches:touches
                           withEvent:event]) {
        // If it's a mouse event, we're done
        return;
    }
    
    Log(LOG_D, @"Touch down");
    
    // Notify of user interaction and start expiration timer
    [self startInteractionTimer];
    
#if !TARGET_OS_TV
    for (UITouch* touch in touches) {
        if (touch.type == UITouchTypePencil) {
            if ([self sendStylusEvent:touch]) {
                return;
            }
        }
    }
#endif
    
    if (![onScreenControls handleTouchDownEvent:touches]) {
        // We still inform the touch handler even if we're going trigger the
        // keyboard activation gesture. This is important to ensure the touch
        // handler has a consistent view of touch events to correctly suppress
        // activation of one or two finger gestures when a three finger gesture
        // is triggered.
        [touchHandler touchesBegan:touches withEvent:event];

#if TARGET_OS_TV
        NSUInteger streamTouchCount = [[event allTouches] count];
#else
        // 9D Mobile: fingers held on the on-screen 9D keys do not count
        NSUInteger streamTouchCount = [[event touchesForView:self] count];
#endif
        if (streamTouchCount == 3) {
            [self toggleKeyboard];
        }
    }
}

// Three-finger tap, or the 9D keyboard key: show / hide the on-screen keyboard
- (void) toggleKeyboard {
    if (keyInputField == nil) {
        // Not set up yet
        return;
    }

#if TARGET_OS_IOS
    // 9D Mobile: whether the keyboard is up is read from the text field itself. The flag
    // alone could say "open" after the system took the keyboard away (an alert, the app
    // going to the background...), and then the 9D keyboard key only "closed" a keyboard
    // that was not there: the keyboard never came up on that tap.
    BOOL keyboardUp = keyInputField.isFirstResponder;
#else
    BOOL keyboardUp = isInputingText;
#endif
    if (keyboardUp) {
        Log(LOG_D, @"Closing the keyboard");
        [keyInputField resignFirstResponder];
        isInputingText = false;
    } else {
        Log(LOG_D, @"Opening the keyboard");
        // Prepare the textbox used to capture keyboard events.
        keyInputField.delegate = self;
        keyInputField.text = @"0";
#if !TARGET_OS_TV
        // Prepare the toolbar above the keyboard for more options
        UIToolbar *customToolbarView = [self createKeyboardToolbar];
#if TARGET_OS_IOS
        // 9D Mobile: a bar right above the keyboard shows what is typed (display only),
        // with the toolbar under it
        nineDTypingBar = [[NineDTypingBar alloc] initWithWidth:self.bounds.size.width toolbar:customToolbarView];
        keyInputField.inputAccessoryView = nineDTypingBar;
#else
        keyInputField.inputAccessoryView = customToolbarView;
#endif
#endif
        [keyInputField addTarget:self action:@selector(onKeyboardPressed:) forControlEvents:UIControlEventEditingChanged];
#if TARGET_OS_IOS
        // Set before becomeFirstResponder: the keyboard notification may come during it
        nineDKeyboardSeen = NO;
        if (![keyInputField becomeFirstResponder]) {
            // Nothing opened (no window yet, or the system refused): leave everything as
            // it was so the next tap tries again
            Log(LOG_W, @"9D keyboard: could not be opened (field in a window %d, key window %d, stream view first responder %d, hardware keyboard %d)",
                keyInputField.window != nil, keyInputField.window.isKeyWindow, self.isFirstResponder,
                GCKeyboard.coalescedKeyboard != nil);
            keyInputField.inputAccessoryView = nil;
            nineDTypingBar = nil;
            isInputingText = false;
            return;
        }
        // Make sure a keyboard really came up (see nineDCheckKeyboardShown:)
        [self nineDScheduleKeyboardCheck:1];
#else
        [keyInputField becomeFirstResponder];
#endif

        // Undo causes issues for our state management, so turn it off
        [keyInputField.undoManager disableUndoRegistration];

        isInputingText = true;
    }
}

#if !TARGET_OS_TV
// The toolbar above the keyboard: Done, Win, Esc, Tab, Shift, Ctrl, Alt, Del
- (UIToolbar *)createKeyboardToolbar {
    UIToolbar *customToolbarView = [[UIToolbar alloc] initWithFrame:CGRectMake(0, 0, self.bounds.size.width, 44)];

    UIBarButtonItem *doneBarButton = [self createButtonWithImageNamed:@"DoneIcon.png" backgroundColor:[UIColor clearColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x00 isToggleable:NO];
    UIBarButtonItem *windowsBarButton = [self createButtonWithImageNamed:@"WindowsIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x5B isToggleable:YES];
    UIBarButtonItem *tabBarButton = [self createButtonWithImageNamed:@"TabIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x09 isToggleable:NO];
    UIBarButtonItem *shiftBarButton = [self createButtonWithImageNamed:@"ShiftIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0xA0 isToggleable:YES];
    UIBarButtonItem *escapeBarButton = [self createButtonWithImageNamed:@"EscapeIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x1B isToggleable:NO];
    UIBarButtonItem *controlBarButton = [self createButtonWithImageNamed:@"ControlIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0xA2 isToggleable:YES];
    UIBarButtonItem *altBarButton = [self createButtonWithImageNamed:@"AltIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0xA4 isToggleable:YES];
    UIBarButtonItem *deleteBarButton = [self createButtonWithImageNamed:@"DeleteIcon.png" backgroundColor:[UIColor blackColor] target:self action:@selector(toolbarButtonClicked:) keyCode:0x2E isToggleable:NO];
    UIBarButtonItem *flexibleSpace = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];

    [customToolbarView setItems:[NSArray arrayWithObjects:doneBarButton, windowsBarButton, escapeBarButton, tabBarButton, shiftBarButton, controlBarButton, altBarButton, deleteBarButton, flexibleSpace, nil]];
    return customToolbarView;
}
#endif

#if TARGET_OS_IOS
// 9D Mobile: any keyboard show / frame notification means a keyboard (or, with a hardware
// keyboard, the bar above it) is on its way
- (void)nineDKeyboardNotification:(NSNotification *)note {
    if (!nineDKeyboardSeen) {
        CGRect frame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
        Log(LOG_I, @"9D keyboard: %@ (frame %@)", note.name, NSStringFromCGRect(frame));
    }
    nineDKeyboardSeen = YES;
}

- (void)nineDScheduleKeyboardCheck:(NSInteger)attempt {
    NSUInteger token = ++nineDKeyboardCheckToken;
    __weak StreamView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf nineDCheckKeyboardShown:attempt token:token];
    });
}

// 9D Mobile: the text field took the keys, but did a keyboard come up? (The user saw the
// 9D keys go away and no keyboard.) Logs what it finds. No keyboard after the first wait:
// try once more with the plain toolbar instead of the typing bar above the keyboard. Still
// none: close the text field, so the 9D keys come back instead of an empty screen.
- (void)nineDCheckKeyboardShown:(NSInteger)attempt token:(NSUInteger)token {
    if (token != nineDKeyboardCheckToken || keyInputField == nil) {
        return;
    }
    BOOL firstResponder = keyInputField.isFirstResponder;
    BOOL hardwareKeyboard = GCKeyboard.coalescedKeyboard != nil;
    // iPad: the bar above the keyboard is in the keyboard's window, so a keyboard is up
    // even if no notification said so (a floating / split keyboard may not send them all)
    BOOL pad = [UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad;
    BOOL accessoryShown = pad && keyInputField.inputAccessoryView.window != nil;
    Log(LOG_I, @"9D keyboard: check %ld: text field first responder %d, in a window %d, keyboard notification %d, hardware keyboard %d, typing bar %d, bar on screen %d",
        (long)attempt, firstResponder, keyInputField.window != nil, nineDKeyboardSeen, hardwareKeyboard,
        nineDTypingBar != nil, accessoryShown);
    if (!firstResponder || nineDKeyboardSeen || hardwareKeyboard || accessoryShown) {
        // Closed meanwhile, or the keyboard is up (with a hardware keyboard iOS shows only
        // the bar above it: typing on that keyboard works)
        return;
    }
    if (attempt == 1 && nineDTypingBar != nil) {
        Log(LOG_W, @"9D keyboard: no keyboard came up, trying again without the typing bar");
        nineDTypingBar = nil;
        keyInputField.inputAccessoryView = [self createKeyboardToolbar];
        [keyInputField reloadInputViews];
        [self nineDScheduleKeyboardCheck:2];
        return;
    }
    if (pad) {
        // iPad: the 9D keys only step aside where a keyboard really is (NineDKeyOverlay),
        // so they and the keyboard key (which closes the text field) are still on screen.
        // Closing here could shut a floating keyboard the check did not see.
        Log(LOG_W, @"9D keyboard: no keyboard seen on iPad, leaving the text field open");
        return;
    }
    Log(LOG_W, @"9D keyboard: no keyboard came up, closing the text field so the 9D keys come back");
    [keyInputField resignFirstResponder];
    isInputingText = false;
}

// 9D Mobile: switch between crop-to-fill and the scaling mode from the settings
- (void) setFillVideo:(BOOL)fill {
    if (nineDWholeFrame) {
        // The game frame is always shown whole
        return;
    }
    if (baseVideoScalingMode == VIDEO_SCALING_STRETCH) {
        // Stretch already fills the screen (distorted), so it wins
        return;
    }

    int mode;
    if (fill) {
        mode = VIDEO_SCALING_FILL;
    }
    else {
        mode = (baseVideoScalingMode == VIDEO_SCALING_FILL) ? VIDEO_SCALING_FIT : baseVideoScalingMode;
    }

    if (mode != videoScalingMode) {
        videoScalingMode = mode;
        self.clipsToBounds = (videoScalingMode == VIDEO_SCALING_FILL);
        // layoutSubviews resizes the video layer; touch mapping follows getVideoAreaSize
        [self setNeedsLayout];
    }
}

- (BOOL) isFillVideo {
    return videoScalingMode == VIDEO_SCALING_FILL;
}

// 9D Mobile game frame: never crop (FILL) or distort (STRETCH) the game frame
- (void) setNineDWholeFrame {
    nineDWholeFrame = YES;
    self.clipsToBounds = NO;
    if (videoScalingMode != VIDEO_SCALING_FIT) {
        videoScalingMode = VIDEO_SCALING_FIT;
        // layoutSubviews resizes the video layer; touch mapping follows getVideoAreaSize
        [self setNeedsLayout];
    }
}
#endif

- (UIBarButtonItem *)createButtonWithImageNamed:(NSString *)imageName backgroundColor:(UIColor *)backgroundColor target:(id)target action:(SEL)action keyCode:(NSInteger)keyCode isToggleable:(BOOL)isToggleable {
    UIImage *image = [UIImage imageNamed:imageName];
    UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
    config.image = image;
    config.contentInsets = NSDirectionalEdgeInsetsMake(6, 6, 6, 6);
    config.background.backgroundColor = backgroundColor;
    config.background.cornerRadius = 10.0;
    UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
    button.frame = CGRectMake(0, 0, 30, 30);
    button.imageView.contentMode = UIViewContentModeScaleAspectFit;
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    objc_setAssociatedObject(button, "keyCode", @(keyCode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, "isToggleable", @(isToggleable), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(button, "isOn", @(NO), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIBarButtonItem *barButton = [[UIBarButtonItem alloc] initWithCustomView:button];
    return barButton;
}

- (void)toolbarButtonClicked:(UIButton *)sender {
    BOOL isToggleable = [objc_getAssociatedObject(sender, "isToggleable") boolValue];
    BOOL isOn = [objc_getAssociatedObject(sender, "isOn") boolValue];
    if (isToggleable){
        isOn = !isOn;
        // Update the button's appearance based on its new state
        UIButtonConfiguration *config = sender.configuration;
        config.background.backgroundColor = isOn ? [UIColor lightGrayColor] : [UIColor blackColor];
        sender.configuration = config;
    }
    // Update the new on/off state of the button
    objc_setAssociatedObject(sender, "isOn", @(isOn), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Get the keyCode parameter and convert to short for key press event
    short keyCode = [objc_getAssociatedObject(sender, "keyCode") shortValue];
    // Close keyboard if done button clicked
    if (!keyCode) {
        [keyInputField resignFirstResponder];
        isInputingText = false;
    }
    else {
        // Send key press event using keyCode parameter, toggle if necessary
        if (isToggleable){
            if (isOn){
                LiSendKeyboardEvent(keyCode, KEY_ACTION_DOWN, 0);
                [keysDown addObject:@(keyCode)];
            } else {
                LiSendKeyboardEvent(keyCode, KEY_ACTION_UP, 0);
                [keysDown removeObject:@(keyCode)];
            }
        }
        else {
            LiSendKeyboardEvent(keyCode, KEY_ACTION_DOWN, 0);
            usleep(50 * 1000);
            LiSendKeyboardEvent(keyCode, KEY_ACTION_UP, 0);
        }
    }
}

- (BOOL)handleMouseButtonEvent:(int)buttonAction forTouches:(NSSet *)touches withEvent:(UIEvent *)event {
#if !TARGET_OS_TV
    UITouch* touch = [touches anyObject];
    if (touch.type == UITouchTypeIndirectPointer) {
        // iPhone only supports mice through AssistiveTouch, which doesn't always
        // give us the mouse buttons through GCMouse. Use these button events until
        // GCMouse delivers one, so each click isn't sent to the host twice.
        if ([GCMouse current] != nil &&
            ([UIDevice currentDevice].userInterfaceIdiom != UIUserInterfaceIdiomPhone ||
             [controllerSupport hasReceivedMouseButtonEvents])) {
            // We'll handle this with GCMouse. Do nothing here.
            return YES;
        }
        
        UIEventButtonMask normalizedButtonMask;
        
        // iOS 14+ includes the released button in the buttonMask for the release
        // event. Normalize that behavior here.
        if (buttonAction == BUTTON_ACTION_RELEASE) {
            normalizedButtonMask = lastMouseButtonMask & ~event.buttonMask;
        }
        else {
            normalizedButtonMask = event.buttonMask;
        }
        
        UIEventButtonMask changedButtons = lastMouseButtonMask ^ normalizedButtonMask;
                    
        for (int i = BUTTON_LEFT; i <= BUTTON_X2; i++) {
            UIEventButtonMask buttonFlag;
            
            switch (i) {
                // Right and Middle are reversed from what iOS uses
                case BUTTON_RIGHT:
                    buttonFlag = UIEventButtonMaskForButtonNumber(2);
                    break;
                case BUTTON_MIDDLE:
                    buttonFlag = UIEventButtonMaskForButtonNumber(3);
                    break;
                    
                default:
                    buttonFlag = UIEventButtonMaskForButtonNumber(i);
                    break;
            }
            
            if (changedButtons & buttonFlag) {
                LiSendMouseButtonEvent(buttonAction, i);
            }
        }
        
        lastMouseButtonMask = normalizedButtonMask;
        return YES;
    }
#endif
    
    return NO;
}

- (void)touchesMoved:(NSSet *)touches withEvent:(UIEvent *)event {
#if !TARGET_OS_TV
    for (UITouch* touch in touches) {
        if (touch.type == UITouchTypePencil) {
            if ([self sendStylusEvent:touch]) {
                return;
            }
        }
    }
    
    UITouch *touch = [touches anyObject];
    if (touch.type == UITouchTypeIndirectPointer) {
        if ([GCMouse current] != nil) {
            // We'll handle this with GCMouse. Do nothing here.
            return;
        }
        
        // We must handle this event to properly support
        // drags while the middle, X1, or X2 mouse buttons are
        // held down. For some reason, left and right buttons
        // don't require this, but we do it anyway for them too.
        // Cursor movement without a button held down is handled
        // in pointerInteraction:regionForRequest:defaultRegion.
        [self updateCursorLocation:[touch locationInView:self] isMouse:YES];
        return;
    }
#endif
    
    hasUserInteracted = YES;
    
    if (![onScreenControls handleTouchMovedEvent:touches]) {
        [touchHandler touchesMoved:touches withEvent:event];
    }
}

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    BOOL handled = NO;
    
    for (UIPress* press in presses) {
        // For now, we'll treated it as handled if we handle at least one of the
        // UIPress events inside the set.
        if ([KeyboardSupport sendKeyEventForPress:press down:YES]) {
            // This will prevent the legacy UITextField from receiving the event
            handled = YES;
        }
    }
    
    if (!handled) {
        [super pressesBegan:presses withEvent:event];
    }
}

- (void)pressesEnded:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    BOOL handled = NO;
    
    for (UIPress* press in presses) {
        // For now, we'll treated it as handled if we handle at least one of the
        // UIPress events inside the set.
        if ([KeyboardSupport sendKeyEventForPress:press down:NO]) {
            // This will prevent the legacy UITextField from receiving the event
            handled = YES;
        }
    }
    
    if (!handled) {
        [super pressesEnded:presses withEvent:event];
    }
}

- (void)touchesEnded:(NSSet *)touches withEvent:(UIEvent *)event {
#if TARGET_OS_IOS
    // (The pad goes on only CAMERA_RELEASE_DELAY later, after the release sent below)
    [self nineDNoteStreamTouches:event];
#endif
    if ([self handleMouseButtonEvent:BUTTON_ACTION_RELEASE
                          forTouches:touches
                           withEvent:event]) {
        // If it's a mouse event, we're done
        return;
    }
    
    Log(LOG_D, @"Touch up");
    
    hasUserInteracted = YES;
    
#if !TARGET_OS_TV
    for (UITouch* touch in touches) {
        if (touch.type == UITouchTypePencil) {
            if ([self sendStylusEvent:touch]) {
                return;
            }
        }
    }
#endif
    
    if (![onScreenControls handleTouchUpEvent:touches]) {
        [touchHandler touchesEnded:touches withEvent:event];
    }
}

- (void)touchesCancelled:(NSSet *)touches withEvent:(UIEvent *)event {
#if TARGET_OS_IOS
    [self nineDNoteStreamTouches:event];
#endif
    // Release any on-screen controls held by these touches, so they don't
    // keep a stick deflected (or get re-applied when the controls are laid
    // out again) after the system cancels the touches
    [onScreenControls handleTouchUpEvent:touches];
    [touchHandler touchesCancelled:touches withEvent:event];
    [self handleMouseButtonEvent:BUTTON_ACTION_RELEASE
                      forTouches:touches
                       withEvent:event];
#if !TARGET_OS_TV
    for (UITouch* touch in touches) {
        if (touch.type == UITouchTypePencil) {
            [self sendStylusEvent:touch];
        }
    }
#endif
}

#if !TARGET_OS_TV
- (void) updateCursorLocation:(CGPoint)location isMouse:(BOOL)isMouse {
    CGPoint normalizedLocation = [self adjustCoordinatesForVideoArea:location];
    CGSize videoSize = [self getVideoAreaSize];
    
    // Send the mouse position relative to the video region if it has changed
    // if we're receiving coordinates from a real mouse.
    //
    // NB: It is important for functionality (not just optimization) to only
    // send it if the value has changed. We will receive one of these events
    // any time the user presses a modifier key, which can result in errant
    // mouse motion when using a Citrix X1 mouse.
    if (normalizedLocation.x != lastMouseX || normalizedLocation.y != lastMouseY || !isMouse) {
        if (lastMouseX != 0 || lastMouseY != 0 || !isMouse) {
            short posX = (short)normalizedLocation.x;
            short posY = (short)normalizedLocation.y;
            short refWidth = (short)videoSize.width;
            short refHeight = (short)videoSize.height;
            LiSendMousePositionEvent(posX, posY, refWidth, refHeight);
#if TARGET_OS_IOS
            // 9D Mobile: the camera pad puts the cursor back here after a drag
            [NineDMobile noteHostCursorX:posX y:posY refWidth:refWidth refHeight:refHeight];
#endif
        }
        
        if (isMouse) {
            lastMouseX = normalizedLocation.x;
            lastMouseY = normalizedLocation.y;
        }
    }
}

- (UIPointerRegion *)pointerInteraction:(UIPointerInteraction *)interaction
                       regionForRequest:(UIPointerRegionRequest *)request
                          defaultRegion:(UIPointerRegion *)defaultRegion {
    if ([GCMouse current] != nil) {
        // We'll handle this with GCMouse. On iPhone, the system pointer comes from
        // AssistiveTouch, so keep it hidden over the stream (see styleForRegion)
        // instead of showing it in addition to the host's cursor.
        if ([UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPhone) {
            return [UIPointerRegion regionWithRect:self.bounds identifier:nil];
        }
        return nil;
    }
    
    // The video is centered in our bounds (see layoutSubviews)
    CGSize videoSize = [self getVideoAreaSize];
    CGPoint videoOrigin = CGPointMake(self.bounds.size.width / 2 - videoSize.width / 2,
                                      self.bounds.size.height / 2 - videoSize.height / 2);

    // Move the cursor on the host if no buttons are pressed.
    // Motion with buttons pressed in handled in touchesMoved:
    if (lastMouseButtonMask == 0) {
        [self updateCursorLocation:request.location isMouse:YES];
    }
    
    // The pointer interaction should cover the visible video region only
    return [UIPointerRegion regionWithRect:CGRectIntersection(CGRectMake(videoOrigin.x, videoOrigin.y, videoSize.width, videoSize.height), self.bounds) identifier:nil];
}

- (UIPointerStyle *)pointerInteraction:(UIPointerInteraction *)interaction styleForRegion:(UIPointerRegion *)region {
    // Always hide the mouse cursor over our stream view
    return [UIPointerStyle hiddenPointerStyle];
}

- (void)mouseWheelMovedContinuous:(UIPanGestureRecognizer *)gesture {
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            break;
        
        case UIGestureRecognizerStateEnded:
        default:
            // Ignore recognition failure and other states
            lastScrollTranslation = CGPointMake(0, 0);
            return;
    }
    
    CGPoint currentScrollTranslation = [gesture translationInView:self];
    const short translationMultiplier = 120 * 20; // WHEEL_DELTA * 20
    
    {
        short translationDeltaY = ((currentScrollTranslation.y - lastScrollTranslation.y) / self.bounds.size.height) * translationMultiplier;
        if (translationDeltaY != 0) {
            LiSendHighResScrollEvent(translationDeltaY);
            lastScrollTranslation = currentScrollTranslation;
        }
    }

    {
        short translationDeltaX = ((currentScrollTranslation.x - lastScrollTranslation.x) / self.bounds.size.width) * translationMultiplier;
        if (translationDeltaX != 0) {
            // Direction is reversed from vertical scrolling
            LiSendHighResHScrollEvent(-translationDeltaX);
            lastScrollTranslation = currentScrollTranslation;
        }
    }
}

- (void)mouseWheelMovedDiscrete:(UIPanGestureRecognizer *)gesture {
    switch (gesture.state) {
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged:
            break;
        
        case UIGestureRecognizerStateEnded:
        default:
            // Ignore recognition failure and other states
            lastScrollTranslation = CGPointMake(0, 0);
            return;
    }
    
    // Using velocityInView is 0 for discrete scroll events
    // when scrolling very slowly, but translationInView does work.
    CGPoint currentScrollTranslation = [gesture translationInView:self];
    
    {
        short translationDeltaY = currentScrollTranslation.y - lastScrollTranslation.y;
        if (translationDeltaY != 0) {
            LiSendScrollEvent(translationDeltaY > 0 ? 1 : -1);
        }
    }

    {
        short translationDeltaX = currentScrollTranslation.x - lastScrollTranslation.x;
        if (translationDeltaX != 0) {
            // Direction is reversed from vertical scrolling
            LiSendHScrollEvent(translationDeltaX < 0 ? 1 : -1);
        }
    }
    
    lastScrollTranslation = currentScrollTranslation;
}

#endif

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    // Disable the 3 finger tap gestures that trigger the copy/paste/undo toolbar on iOS 13+
    return gestureRecognizer.name == nil || ![gestureRecognizer.name hasPrefix:@"kbProductivity."];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    // This method is called when the "Return" key is pressed.
    LiSendKeyboardEvent(0x0d, KEY_ACTION_DOWN, 0);
    usleep(50 * 1000);
    LiSendKeyboardEvent(0x0d, KEY_ACTION_UP, 0);
#if TARGET_OS_IOS
    // 9D Mobile: Enter sent the line (chat), so the typed text starts over
    [nineDTypingBar clear];
#endif
    return NO;
}

#if TARGET_OS_IOS
// 9D Mobile: the on-screen keyboard opened: the 9D keys step aside (NineDKeyOverlay).
// Told on the next turn of the main loop, once becomeFirstResponder has finished and the
// keyboard is on its way (hiding views in the middle of it must not disturb it), and only
// if the field is still the one being typed in.
- (void)textFieldDidBeginEditing:(UITextField *)textField {
    [nineDTypingBar clear];
    __weak UITextField *field = textField;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (field != nil && field.isFirstResponder) {
            [NineDMobile noteStreamKeyboardVisible:YES];
        }
    });
}
#endif

- (void)textFieldDidEndEditing:(UITextField *)textField {
    for (NSNumber* keyCode in keysDown) {
        LiSendKeyboardEvent([keyCode shortValue], KEY_ACTION_UP, 0);
    }
    [keysDown removeAllObjects];
#if TARGET_OS_IOS
    // 9D Mobile: the keyboard closed (Done, three-finger tap, or by the system): the next
    // toggle opens it again, the typed text is gone and the 9D keys come back
    isInputingText = false;
    [nineDTypingBar clear];
    [NineDMobile noteStreamKeyboardVisible:NO];
#endif
}

- (void)onKeyboardPressed:(UITextField *)textField {
    NSString* inputText = textField.text;
#if TARGET_OS_IOS
    // 9D Mobile: show what was typed above the keyboard (the keys are sent below as before).
    // Same reading as below: empty = backspace, else everything after the "0" sentinel.
    if ([inputText isEqual:@""]) {
        [nineDTypingBar deleteBackward];
    }
    else if (inputText.length > 1) {
        [nineDTypingBar appendText:[inputText substringFromIndex:1]];
    }
#endif
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        // If the text became empty, we know the user pressed the backspace key.
        if ([inputText isEqual:@""]) {
            LiSendKeyboardEvent(0x08, KEY_ACTION_DOWN, 0);
            usleep(50 * 1000);
            LiSendKeyboardEvent(0x08, KEY_ACTION_UP, 0);
        } else {
            // Character 0 will be our known sentinel value
            
            // Check if any characters exist which can't be represented in a basic key event
            for (int i = 1; i < [inputText length]; i++) {
                struct KeyEvent event = [KeyboardSupport translateKeyEvent:[inputText characterAtIndex:i] withModifierFlags:0];
                if (event.keycode == 0) {
                    // We found an unknown key, so send the entire string as UTF-8
                    const char* utf8String = [inputText UTF8String];
                    
                    // Skip the first character which is our sentinel
                    LiSendUtf8TextEvent(utf8String + 1, (int)strlen(utf8String) - 1);
                    return;
                }
            }
            
            // We didn't find any unknown characters, so send them all as basic key events
            for (int i = 1; i < [inputText length]; i++) {
                struct KeyEvent event = [KeyboardSupport translateKeyEvent:[inputText characterAtIndex:i] withModifierFlags:0];
                assert(event.keycode != 0);
                [self sendLowLevelEvent:event];
            }
        }
    });
    
    // Reset text field back to known state
    textField.text = @"0";
    
    // Move the insertion point back to the end of the text box
    UITextRange *textRange = [textField textRangeFromPosition:textField.endOfDocument toPosition:textField.endOfDocument];
    [textField setSelectedTextRange:textRange];
}

- (void)specialCharPressed:(UIKeyCommand *)cmd {
    struct KeyEvent event = [KeyboardSupport translateKeyEvent:0x20 withModifierFlags:[cmd modifierFlags]];
    event.keycode = [[dictCodes valueForKey:[cmd input]] intValue];
    [self sendLowLevelEvent:event];
}

- (void)keyPressed:(UIKeyCommand *)cmd {
    struct KeyEvent event = [KeyboardSupport translateKeyEvent:[[cmd input] characterAtIndex:0] withModifierFlags:[cmd modifierFlags]];
    [self sendLowLevelEvent:event];
}

- (void)sendLowLevelEvent:(struct KeyEvent)event {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        // When we want to send a modified key (like uppercase letters) we need to send the
        // modifier ("shift") seperately from the key itself.
        if (event.modifier != 0) {
            LiSendKeyboardEvent(event.modifierKeycode, KEY_ACTION_DOWN, event.modifier);
        }
        // Let the host know these are not (necessarily) normalized to US English scancodes
        LiSendKeyboardEvent2(event.keycode, KEY_ACTION_DOWN, event.modifier, SS_KBE_FLAG_NON_NORMALIZED);
        usleep(50 * 1000);
        LiSendKeyboardEvent2(event.keycode, KEY_ACTION_UP, event.modifier, SS_KBE_FLAG_NON_NORMALIZED);
        if (event.modifier != 0) {
            LiSendKeyboardEvent(event.modifierKeycode, KEY_ACTION_UP, event.modifier);
        }
    });
}

- (BOOL)canBecomeFirstResponder {
    return YES;
}

- (NSArray<UIKeyCommand *> *)keyCommands
{
    NSString *charset = @"qwertyuiopasdfghjklzxcvbnm1234567890\t§[]\\'\"/.,`<>-´ç+`¡'º;ñ= ";
    
    NSMutableArray<UIKeyCommand *> * commands = [NSMutableArray<UIKeyCommand *> array];
    dictCodes = [[NSDictionary alloc] initWithObjectsAndKeys: [NSNumber numberWithInt: 0x0d], @"\r", [NSNumber numberWithInt: 0x08], @"\b", [NSNumber numberWithInt: 0x1b], UIKeyInputEscape, [NSNumber numberWithInt: 0x28], UIKeyInputDownArrow, [NSNumber numberWithInt: 0x26], UIKeyInputUpArrow, [NSNumber numberWithInt: 0x25], UIKeyInputLeftArrow, [NSNumber numberWithInt: 0x27], UIKeyInputRightArrow, nil];
    
    [charset enumerateSubstringsInRange:NSMakeRange(0, charset.length)
                                options:NSStringEnumerationByComposedCharacterSequences
                             usingBlock:^(NSString *substring, NSRange substringRange, NSRange enclosingRange, BOOL *stop) {
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:0 action:@selector(keyPressed:)]];
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:UIKeyModifierShift action:@selector(keyPressed:)]];
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:UIKeyModifierControl action:@selector(keyPressed:)]];
                                 [commands addObject:[UIKeyCommand keyCommandWithInput:substring modifierFlags:UIKeyModifierAlternate action:@selector(keyPressed:)]];
                             }];
    
    for (NSString *c in [dictCodes keyEnumerator]) {
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:0
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierShift
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierShift | UIKeyModifierAlternate
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierShift | UIKeyModifierControl
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierControl
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierControl | UIKeyModifierAlternate
                                                       action:@selector(specialCharPressed:)]];
        [commands addObject:[UIKeyCommand keyCommandWithInput:c
                                                modifierFlags:UIKeyModifierAlternate
                                                       action:@selector(specialCharPressed:)]];
    }
    
    return commands;
}

#if !TARGET_OS_TV
- (BOOL)isMultipleTouchEnabled {
    return YES;
}
#endif

@end
