//
//  StreamFrameViewController.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/18/14.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "StreamFrameViewController.h"
#import "MainFrameViewController.h"
#import "VideoDecoderRenderer.h"
#import "StreamManager.h"
#import "ControllerSupport.h"
#import "DataManager.h"

#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <Limelight.h>

#if TARGET_OS_TV
#import <AVFoundation/AVDisplayCriteria.h>
#import <AVKit/AVDisplayManager.h>
#import <AVKit/UIWindow.h>
#endif

#if TARGET_OS_IOS
#import "NineDKeyOverlay.h"
#import "NineDKeyDefaults.h"
#import "NineDMobile.h"
#import "NineDFrame.h"
#import "HttpManager.h"
#import "HttpResponse.h"
#import "HttpRequest.h"
#import "ServerInfoResponse.h"
#endif

@interface AVDisplayCriteria()
@property(readonly) int videoDynamicRange;
@property(readonly, nonatomic) float refreshRate;
- (id)initWithRefreshRate:(float)arg1 videoDynamicRange:(int)arg2;
@end

#if TARGET_OS_IOS
// 9D Mobile: on-screen 9D keys (the NineDKeyOverlayDelegate methods are all optional)
@interface StreamFrameViewController () <UIGestureRecognizerDelegate, NineDKeyOverlayDelegate>
@end
#endif

#if !TARGET_OS_TV
// How far a swipe from the left edge must go to end the stream. Taps and short
// drags near the edge (like on a dock at the side of the host's desktop) stay
// well under this, while a deliberate swipe easily covers it.
static const CGFloat MIN_EXIT_SWIPE_DISTANCE = 100;
#endif

@implementation StreamFrameViewController {
    ControllerSupport *_controllerSupport;
    StreamManager *_streamMan;
    TemporarySettings *_settings;
    NSTimer *_inactivityTimer;
    NSTimer *_statsUpdateTimer;
    UITapGestureRecognizer *_menuTapGestureRecognizer;
    UITapGestureRecognizer *_menuDoubleTapGestureRecognizer;
    UITapGestureRecognizer *_playPauseTapGestureRecognizer;
    UITextView *_overlayView;
    UILabel *_stageLabel;
    UILabel *_tipLabel;
    UIActivityIndicatorView *_spinner;
    StreamView *_streamView;
    UIScrollView *_scrollView;
    BOOL _userIsInteracting;
    CGSize _keyboardSize;
    
#if !TARGET_OS_TV
    UIScreenEdgePanGestureRecognizer *_exitSwipeRecognizer;
#endif
#if TARGET_OS_IOS
    NineDKeyOverlay *_nineDOverlay;
    // "Quit game" was chosen: the stream is ending on purpose, show no error
    BOOL _nineDQuitting;
    // The stream is up (connectionStarted) and not ended: keys can reach the PC
    BOOL _nineDConnected;
    // iPad "Fit": the window no longer has the shape the game was made for, so the video
    // was switched from crop-to-fill to letterbox (switched back when the shape returns)
    BOOL _nineDFitLetterboxed;
    // The player used the fill key in this stream: no more automatic switching
    BOOL _nineDFitManual;
#endif
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    
#if !TARGET_OS_TV
    [[self revealViewController] setPrimaryViewController:self];
#endif
}

#if TARGET_OS_TV
- (void)controllerPauseButtonPressed:(id)sender { }
- (void)controllerPauseButtonDoublePressed:(id)sender {
    Log(LOG_I, @"Menu double-pressed -- backing out of stream");
    [self returnToMainFrame];
}
- (void)controllerPlayPauseButtonPressed:(id)sender {
    Log(LOG_I, @"Play/Pause button pressed -- backing out of stream");
    [self returnToMainFrame];
}
#endif


- (void)viewDidLoad
{
    [super viewDidLoad];
    
    [self.navigationController setNavigationBarHidden:YES animated:YES];
    
    [UIApplication sharedApplication].idleTimerDisabled = YES;
    
    _settings = [[[DataManager alloc] init] getSettings];
    
    _stageLabel = [[UILabel alloc] init];
    [_stageLabel setUserInteractionEnabled:NO];
#if TARGET_OS_IOS
    [_stageLabel setText:[NSString stringWithFormat:NineDText(@"stream_starting"), self.streamConfig.appName]];
#else
    [_stageLabel setText:[NSString stringWithFormat:@"Starting %@...", self.streamConfig.appName]];
#endif
    [_stageLabel sizeToFit];
    _stageLabel.textAlignment = NSTextAlignmentCenter;
    _stageLabel.textColor = [UIColor whiteColor];
    _stageLabel.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height / 2);
    
    _spinner = [[UIActivityIndicatorView alloc] init];
    [_spinner setUserInteractionEnabled:NO];
#if TARGET_OS_TV
    [_spinner setActivityIndicatorViewStyle:UIActivityIndicatorViewStyleLarge];
#else
    [_spinner setActivityIndicatorViewStyle:UIActivityIndicatorViewStyleMedium];
#endif
    [_spinner setColor:[UIColor whiteColor]];
    [_spinner sizeToFit];
    [_spinner startAnimating];
    _spinner.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height / 2 - _stageLabel.frame.size.height - _spinner.frame.size.height);
    
    _controllerSupport = [[ControllerSupport alloc] initWithConfig:self.streamConfig delegate:self];
    _inactivityTimer = nil;
    
    _streamView = [[StreamView alloc] initWithFrame:self.view.frame];
    [_streamView setupStreamView:_controllerSupport interactionDelegate:self config:self.streamConfig];
#if TARGET_OS_IOS
    if (self.streamConfig.nineDWholeFrame) {
        // 9D Mobile: exact game frame (or a resumed session's unknown frame): the whole
        // video at its own shape, black bars around it, never cropped or stretched
        [_streamView setNineDWholeFrame];
    }
    else {
        // 9D Mobile "Fit the phone screen": crop the video to fill the whole phone screen
        // (under the notch too); the launcher made the game the phone's shape
        [_streamView setFillVideo:YES];
    }
#endif

#if TARGET_OS_TV
    if (!_menuTapGestureRecognizer || !_menuDoubleTapGestureRecognizer || !_playPauseTapGestureRecognizer) {
        _menuTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPauseButtonPressed:)];
        _menuTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];

        _playPauseTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPlayPauseButtonPressed:)];
        _playPauseTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypePlayPause)];
        
        _menuDoubleTapGestureRecognizer = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(controllerPauseButtonDoublePressed:)];
        _menuDoubleTapGestureRecognizer.numberOfTapsRequired = 2;
        [_menuTapGestureRecognizer requireGestureRecognizerToFail:_menuDoubleTapGestureRecognizer];
        _menuDoubleTapGestureRecognizer.allowedPressTypes = @[@(UIPressTypeMenu)];
    }
    
    [self.view addGestureRecognizer:_menuTapGestureRecognizer];
    [self.view addGestureRecognizer:_menuDoubleTapGestureRecognizer];
    [self.view addGestureRecognizer:_playPauseTapGestureRecognizer];

#else
    _exitSwipeRecognizer = [[UIScreenEdgePanGestureRecognizer alloc] initWithTarget:self action:@selector(edgeSwiped:)];
    _exitSwipeRecognizer.edges = UIRectEdgeLeft;
    
    // Only a finger can swipe to end the stream, so dragging a mouse
    // along the edge of the screen won't end it
    _exitSwipeRecognizer.allowedTouchTypes = @[@(UITouchTypeDirect)];
    
    _exitSwipeRecognizer.delaysTouchesBegan = NO;
    _exitSwipeRecognizer.delaysTouchesEnded = NO;
#if TARGET_OS_IOS
    // 9D Mobile: swipes that start on a 9D key are ignored (see shouldReceiveTouch)
    _exitSwipeRecognizer.delegate = self;
#endif

    [self.view addGestureRecognizer:_exitSwipeRecognizer];
#endif
    
    _tipLabel = [[UILabel alloc] init];
    [_tipLabel setUserInteractionEnabled:NO];
    
#if TARGET_OS_TV
    [_tipLabel setText:@"Tip: Tap the Play/Pause button on the Apple TV Remote to disconnect from your PC"];
#elif TARGET_OS_IOS
    [_tipLabel setText:NineDText(@"stream_tip")];
#else
    [_tipLabel setText:@"Tip: Swipe from the left edge to disconnect from your PC"];
#endif
    
    [_tipLabel sizeToFit];
    _tipLabel.textColor = [UIColor whiteColor];
    _tipLabel.textAlignment = NSTextAlignmentCenter;
    _tipLabel.center = CGPointMake(self.view.frame.size.width / 2, self.view.frame.size.height * 0.9);
    
    _streamMan = [[StreamManager alloc] initWithConfig:self.streamConfig
                                            renderView:_streamView
                                   connectionCallbacks:self];
    NSOperationQueue* opQueue = [[NSOperationQueue alloc] init];
    [opQueue addOperation:_streamMan];
    
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(applicationWillResignActive:)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidBecomeActive:)
                                                 name: UIApplicationDidBecomeActiveNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(applicationDidEnterBackground:)
                                                 name: UIApplicationDidEnterBackgroundNotification
                                               object: nil];

#if 0
    // FIXME: This doesn't work reliably on iPad for some reason. Showing and hiding the keyboard
    // several times in a row will not correctly restore the state of the UIScrollView.
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillShow:)
                                                 name: UIKeyboardWillShowNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(keyboardWillHide:)
                                                 name: UIKeyboardWillHideNotification
                                               object: nil];
#endif
    
    // Only enable scroll and zoom in absolute touch mode
    if (_settings.absoluteTouchMode) {
        _scrollView = [[UIScrollView alloc] initWithFrame:self.view.frame];
#if !TARGET_OS_TV
        [_scrollView.panGestureRecognizer setMinimumNumberOfTouches:2];
#endif
        [_scrollView setShowsHorizontalScrollIndicator:NO];
        [_scrollView setShowsVerticalScrollIndicator:NO];
        [_scrollView setDelegate:self];
        [_scrollView setMaximumZoomScale:10.0f];
        
        // Add StreamView inside a UIScrollView for absolute mode
        [_scrollView addSubview:_streamView];
        [self.view addSubview:_scrollView];
    }
    else {
        // Add StreamView directly in relative mode
        [self.view addSubview:_streamView];
    }
    
    [self.view addSubview:_stageLabel];
    [self.view addSubview:_spinner];
    [self.view addSubview:_tipLabel];

#if TARGET_OS_IOS
    // 9D Mobile: on-screen 9D keys above the stream, shown once the stream starts.
    // Touches on a key stay on the key; all other touches reach the stream.
    if ([NineDKeyOverlay isEnabled]) {
        _nineDOverlay = [[NineDKeyOverlay alloc] initWithFrame:self.view.bounds];
        _nineDOverlay.delegate = self;
        // The Camera pad's cursor drift limit follows the game frame size. "Fit" on a screen
        // narrower than the stream (iPad 4:3): the launcher draws the game in a band of the
        // screen's shape inside the stream (1440 of 1920 wide), so the band is the frame.
        // Phones (screen at least as wide as 16:9) keep the stream size.
        CGSize hostFrame = CGSizeMake(self.streamConfig.width, self.streamConfig.height);
        if (!self.streamConfig.nineDWholeFrame && self.streamConfig.clientAspectMilli > 0) {
            CGFloat bandWidth = round(hostFrame.height * self.streamConfig.clientAspectMilli / 1000.0);
            if (bandWidth > 0 && bandWidth < hostFrame.width) {
                hostFrame.width = bandWidth;
            }
        }
        _nineDOverlay.hostFrameSize = hostFrame;
        // Client chooser guess: in trackpad mode the end of a touch is not a tap on a card
        _nineDOverlay.relativeTouchMode = !_settings.absoluteTouchMode;
        [self.view addSubview:_nineDOverlay];
    }
#endif
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];

    // Our view can change size mid-stream (rotation, iPad multitasking, or
    // folding and unfolding a foldable like iPhone Duo), so keep the stream
    // filling it. The StreamView will adapt the video and on-screen controls.
    CGRect bounds = self.view.bounds;
    if (_scrollView != nil) {
        if (!CGRectEqualToRect(_scrollView.frame, bounds)) {
            [_scrollView setZoomScale:1.0f animated:NO];
            _scrollView.frame = bounds;
            _streamView.frame = bounds;
            _scrollView.contentSize = bounds.size;
        }
    }
    else if (!CGRectEqualToRect(_streamView.frame, bounds)) {
        _streamView.frame = bounds;
    }

    _stageLabel.center = CGPointMake(bounds.size.width / 2, bounds.size.height / 2);
    _spinner.center = CGPointMake(bounds.size.width / 2, bounds.size.height / 2 - _stageLabel.frame.size.height - _spinner.frame.size.height);
    _tipLabel.center = CGPointMake(bounds.size.width / 2, bounds.size.height * 0.9);
    if (_overlayView != nil) {
        _overlayView.center = CGPointMake(bounds.size.width / 2, _overlayView.frame.size.height / 2);
    }
#if TARGET_OS_IOS
    if (_nineDOverlay != nil) {
        // Keep the 9D keys out of the notch and home indicator areas (and on an iPad out
        // of the window controls)
        CGRect keysFrame = UIEdgeInsetsInsetRect(bounds, [self nineDKeysInsets]);
        if (!CGRectEqualToRect(_nineDOverlay.frame, keysFrame)) {
            _nineDOverlay.frame = keysFrame;
        }
    }
    [self nineDCheckFitShape:bounds.size];
#endif
}

#if TARGET_OS_IOS
// 9D Mobile: insets of the area the 9D keys may use. The safe area, and on an iPad with
// iPadOS 26 or later also the window controls (close / minimize / resize) in the top-left
// corner of a window, which the safe area does not include: the Client key and the "Show
// keys" pill sit in that corner. The corner-adapted layout region of iPadOS 26 is looked
// up at run time (it does not exist on older systems), vertical adaptation: the area starts
// below the controls when there are any, and is the safe area when there are none. Not
// horizontal: that would push the whole left edge (Near, Far, Close, Chat, Camera pad) away
// from the thumb, while vertical only lowers the top line a little.
- (UIEdgeInsets)nineDKeysInsets {
    UIEdgeInsets insets = self.view.safeAreaInsets;
    if ([UIDevice currentDevice].userInterfaceIdiom != UIUserInterfaceIdiomPad) {
        return insets;
    }
    Class regionClass = NSClassFromString(@"UIViewLayoutRegion");
    SEL regionSel = NSSelectorFromString(@"safeAreaLayoutRegionWithCornerAdaptation:");
    SEL insetsSel = NSSelectorFromString(@"edgeInsetsForLayoutRegion:");
    if (regionClass == Nil || ![regionClass respondsToSelector:regionSel] || ![self.view respondsToSelector:insetsSel]) {
        return insets;
    }
    // +[UIViewLayoutRegion safeAreaLayoutRegionWithCornerAdaptation:
    //   UIViewLayoutRegionAdaptivityAxisVertical (2)]
    NSMethodSignature *regionSig = [regionClass methodSignatureForSelector:regionSel];
    if (regionSig == nil || regionSig.numberOfArguments != 3 || strcmp(regionSig.methodReturnType, @encode(id)) != 0) {
        return insets;
    }
    NSInvocation *regionCall = [NSInvocation invocationWithMethodSignature:regionSig];
    regionCall.target = regionClass;
    regionCall.selector = regionSel;
    NSInteger axis = 2;
    [regionCall setArgument:&axis atIndex:2];
    [regionCall invoke];
    __unsafe_unretained id regionResult = nil;
    [regionCall getReturnValue:&regionResult];
    id region = regionResult;
    if (region == nil) {
        return insets;
    }
    // -[UIView edgeInsetsForLayoutRegion:]
    NSMethodSignature *insetsSig = [self.view methodSignatureForSelector:insetsSel];
    if (insetsSig == nil || insetsSig.numberOfArguments != 3 || insetsSig.methodReturnLength != sizeof(UIEdgeInsets)) {
        return insets;
    }
    NSInvocation *insetsCall = [NSInvocation invocationWithMethodSignature:insetsSig];
    insetsCall.target = self.view;
    insetsCall.selector = insetsSel;
    [insetsCall setArgument:&region atIndex:2];
    [insetsCall invoke];
    UIEdgeInsets adapted = UIEdgeInsetsZero;
    [insetsCall getReturnValue:&adapted];
    // Never less than the safe area, never a silly value
    CGSize size = self.view.bounds.size;
    if (adapted.left >= 0 && adapted.top >= 0 && adapted.right >= 0 && adapted.bottom >= 0 &&
        adapted.left + adapted.right < size.width / 2 && adapted.top + adapted.bottom < size.height / 2) {
        insets.left = MAX(insets.left, adapted.left);
        insets.top = MAX(insets.top, adapted.top);
        insets.right = MAX(insets.right, adapted.right);
        insets.bottom = MAX(insets.bottom, adapted.bottom);
    }
    return insets;
}

// 9D Mobile, iPad "Fit": the launcher made the game the window's shape when the stream
// started (clientAspectMilli). If the window later takes another shape (a resizable iPad
// window), crop-to-fill would cut off the game's edges: show the whole video with bars
// instead, and fill again once the window has its old shape back. The fill key still
// works and takes over.
- (void)nineDCheckFitShape:(CGSize)size {
    int aspectMilli = self.streamConfig.clientAspectMilli;
    if ([UIDevice currentDevice].userInterfaceIdiom != UIUserInterfaceIdiomPad ||
        self.streamConfig.nineDWholeFrame || aspectMilli <= 0 || _streamView == nil || _nineDFitManual ||
        size.width <= 0 || size.height <= 0) {
        return;
    }
    // Same measure as the one sent to the launcher (long side / short side)
    int shape = [NineDMobile aspectMilliForSize:size];
    BOOL differs = abs(shape - aspectMilli) > 0.03 * aspectMilli;
    if (differs && !_nineDFitLetterboxed && [_streamView isFillVideo]) {
        Log(LOG_I, @"9D fit: window shape %d instead of %d, showing the whole video", shape, aspectMilli);
        _nineDFitLetterboxed = YES;
        [_streamView setFillVideo:NO];
    }
    else if (!differs && _nineDFitLetterboxed) {
        Log(LOG_I, @"9D fit: window shape back to %d, filling the screen again", aspectMilli);
        _nineDFitLetterboxed = NO;
        [_streamView setFillVideo:YES];
    }
}
#endif

- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scrollView {
    return _streamView;
}

- (void)willMoveToParentViewController:(UIViewController *)parent {
    // Only cleanup when we're being destroyed
    if (parent == nil) {
#if TARGET_OS_IOS
        // Release held 9D keys while the connection can still send them
        [_nineDOverlay destroy];
#endif
        [_controllerSupport cleanup];
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        [_streamMan stopStream];
        if (_inactivityTimer != nil) {
            [_inactivityTimer invalidate];
            _inactivityTimer = nil;
        }
        [[NSNotificationCenter defaultCenter] removeObserver:self];
    }
}

#if 0
- (void)keyboardWillShow:(NSNotification *)notification {
    _keyboardSize = [[[notification userInfo] objectForKey:UIKeyboardFrameBeginUserInfoKey] CGRectValue].size;

    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height -= self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}

-(void)keyboardWillHide:(NSNotification *)notification {
    // NOTE: UIKeyboardFrameEndUserInfoKey returns a different keyboard size
    // than UIKeyboardFrameBeginUserInfoKey, so it's unsuitable for use here
    // to undo the changes made by keyboardWillShow.
    
    [UIView animateWithDuration:0.3 animations:^{
        CGRect frame = self->_scrollView.frame;
        frame.size.height += self->_keyboardSize.height;
        self->_scrollView.frame = frame;
    }];
}
#endif

- (void)updateStatsOverlay {
    NSString* overlayText = [self->_streamMan getStatsOverlayText];
    
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updateOverlayText:overlayText];
    });
}

- (void)updateOverlayText:(NSString*)text {
    if (_overlayView == nil) {
        _overlayView = [[UITextView alloc] init];
#if !TARGET_OS_TV
        [_overlayView setEditable:NO];
#endif
        [_overlayView setUserInteractionEnabled:NO];
        [_overlayView setSelectable:NO];
        [_overlayView setScrollEnabled:NO];
        
        // HACK: If not using stats overlay, center the text
        if (_statsUpdateTimer == nil) {
            [_overlayView setTextAlignment:NSTextAlignmentCenter];
        }
        
        [_overlayView setTextColor:[UIColor lightGrayColor]];
        [_overlayView setBackgroundColor:[UIColor blackColor]];
#if TARGET_OS_TV
        [_overlayView setFont:[UIFont systemFontOfSize:24]];
#else
        [_overlayView setFont:[UIFont systemFontOfSize:12]];
#endif
        [_overlayView setAlpha:0.5];
        [self.view addSubview:_overlayView];
    }
    
    if (text != nil) {
        // We set our bounds to the maximum width in order to work around a bug where
        // sizeToFit interacts badly with the UITextView's line breaks, causing the
        // width to get smaller and smaller each time as more line breaks are inserted.
        [_overlayView setBounds:CGRectMake(self.view.frame.origin.x,
                                           _overlayView.frame.origin.y,
                                           self.view.frame.size.width,
                                           _overlayView.frame.size.height)];
        [_overlayView setText:text];
        [_overlayView sizeToFit];
        [_overlayView setCenter:CGPointMake(self.view.frame.size.width / 2, _overlayView.frame.size.height / 2)];
        [_overlayView setHidden:NO];
    }
    else {
        [_overlayView setHidden:YES];
    }
}

- (void) returnToMainFrame {
#if TARGET_OS_IOS
    _nineDConnected = NO;
    [_nineDOverlay hide];
#endif

    // Reset display mode back to default
    [self updatePreferredDisplayMode:NO];
    
    [_statsUpdateTimer invalidate];
    _statsUpdateTimer = nil;
    
    [self.navigationController popToRootViewControllerAnimated:YES];
}

// This will fire if the user opens control center or gets a low battery message
- (void)applicationWillResignActive:(NSNotification *)notification {
    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
    }

#if TARGET_OS_IOS
    // No 9D key may stay down on the PC while we are not in front
    [_nineDOverlay releaseAll];
#endif
    
#if !TARGET_OS_TV
    // Terminate the stream if the app is inactive for 60 seconds
    Log(LOG_I, @"Starting inactivity termination timer");
    _inactivityTimer = [NSTimer scheduledTimerWithTimeInterval:60
                                                      target:self
                                                    selector:@selector(inactiveTimerExpired:)
                                                    userInfo:nil
                                                     repeats:NO];
#endif
}

- (void)inactiveTimerExpired:(NSTimer*)timer {
    Log(LOG_I, @"Terminating stream after inactivity");

    [self returnToMainFrame];
    
    _inactivityTimer = nil;
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    // Stop the background timer, since we're foregrounded again
    if (_inactivityTimer != nil) {
        Log(LOG_I, @"Stopping inactivity timer after becoming active again");
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }
}

// This fires when the home button is pressed
- (void)applicationDidEnterBackground:(UIApplication *)application {
    Log(LOG_I, @"Terminating stream immediately for backgrounding");

    if (_inactivityTimer != nil) {
        [_inactivityTimer invalidate];
        _inactivityTimer = nil;
    }
    
    [self returnToMainFrame];
}

#if !TARGET_OS_TV
- (void)edgeSwiped:(UIScreenEdgePanGestureRecognizer*)gesture {
    // Wait for a deliberate swipe, so a tap or short drag near the edge of
    // the screen (like on a dock at the side of the host's desktop) doesn't
    // end the stream
    if (gesture.state != UIGestureRecognizerStateEnded ||
        [gesture translationInView:self.view].x < MIN_EXIT_SWIPE_DISTANCE) {
        return;
    }
    
#if TARGET_OS_IOS
    // 9D Mobile: ask whether to close the game on the PC or just leave
    Log(LOG_I, @"User swiped: showing the 9D quit dialog");
    [self nineDShowQuitDialog];
#else
    Log(LOG_I, @"User swiped to end stream");

    [self returnToMainFrame];
#endif
}
#endif

- (void) connectionStarted {
    Log(LOG_I, @"Connection started");
    dispatch_async(dispatch_get_main_queue(), ^{
        // Leave the spinner spinning until it's obscured by
        // the first frame of video.
        self->_stageLabel.hidden = YES;
        self->_tipLabel.hidden = YES;
        
        [self->_streamView showOnScreenControls];
#if TARGET_OS_IOS
        if (!self->_nineDQuitting) {
            self->_nineDConnected = YES;
        }
        [self->_nineDOverlay show];
#endif

        [self->_controllerSupport connectionEstablished];
        
        if (self->_settings.statsOverlay) {
            self->_statsUpdateTimer = [NSTimer scheduledTimerWithTimeInterval:1.0f
                                                                       target:self
                                                                     selector:@selector(updateStatsOverlay)
                                                                     userInfo:nil
                                                                      repeats:YES];
        }
    });
}

- (void)connectionTerminated:(int)errorCode {
    Log(LOG_I, @"Connection terminated: %d", errorCode);
    
    unsigned int portFlags = LiGetPortFlagsFromTerminationErrorCode(errorCode);
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443, portFlags);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;

#if TARGET_OS_IOS
        self->_nineDConnected = NO;
        [self->_nineDOverlay hide];

        if (self->_nineDQuitting) {
            // Ended on purpose by "Quit game": already going back
            return;
        }
#endif

        NSString* title;
        NSString* message;
        
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
            title = NINED_TEXT(@"conn_error_title", @"Connection Error");
#if TARGET_OS_IOS
            // 9D Mobile: neutral wording, in the device's language
            title = NineDText(@"conn_error_title");
            message = NineDText(@"net_blocked");
#else
            message = @"Your device's network connection is blocking Moonlight. Streaming may not work while connected to this network.";
#endif
        }
        else {
            switch (errorCode) {
                case ML_ERROR_GRACEFUL_TERMINATION:
                    [self returnToMainFrame];
                    return;
                    
                case ML_ERROR_NO_VIDEO_TRAFFIC:
                    title = NINED_TEXT(@"conn_error_title", @"Connection Error");
                    message = NINED_TEXT(@"err_no_video", @"No video received from host.");
                    if (portFlags != 0) {
                        char failingPorts[256];
                        LiStringifyPortFlags(portFlags, "\n", failingPorts, sizeof(failingPorts));
                        NSString* ports = [NSString stringWithUTF8String:failingPorts];
                        message = [message stringByAppendingFormat:@"\n\n%@",
                                   [NSString stringWithFormat:NINED_TEXT(@"err_check_ports", @"Check your firewall and port forwarding rules for port(s):\n%@"),
                                    ports != nil ? ports : @""]];
                    }
                    break;

                case ML_ERROR_NO_VIDEO_FRAME:
                    title = NINED_TEXT(@"conn_error_title", @"Connection Error");
                    message = NINED_TEXT(@"err_slow_network", @"Your network connection isn't performing well. Reduce your video bitrate setting or try a faster connection.");
                    break;

                case ML_ERROR_UNEXPECTED_EARLY_TERMINATION:
                case ML_ERROR_PROTECTED_CONTENT:
                    title = NINED_TEXT(@"conn_error_title", @"Connection Error");
#if TARGET_OS_IOS
                    // 9D Mobile: neutral wording, in the device's language
                    title = NineDText(@"conn_error_title");
                    message = NineDText(@"err_host_start");
#else
                    message = @"Something went wrong on your host PC when starting the stream.\n\nMake sure you don't have any DRM-protected content open on your host PC. You can also try restarting your host PC.\n\nIf the issue persists, try reinstalling your GPU drivers and GeForce Experience.";
#endif
                    break;
                    
                case ML_ERROR_FRAME_CONVERSION:
                    title = NINED_TEXT(@"conn_error_title", @"Connection Error");
                    message = NINED_TEXT(@"err_frame_conversion", @"The host PC reported a fatal video encoding error.\n\nTry disabling HDR mode, changing the streaming resolution, or changing your host PC's display resolution.");
                    break;
                    
                default:
                {
                    NSString* errorString;
                    if (abs(errorCode) > 1000) {
                        // We'll assume large errors are hex values
                        errorString = [NSString stringWithFormat:@"%08X", (uint32_t)errorCode];
                    }
                    else {
                        // Smaller values will just be printed as decimal (probably errno.h values)
                        errorString = [NSString stringWithFormat:@"%d", errorCode];
                    }
                    
                    title = NINED_TEXT(@"conn_terminated_title", @"Connection Terminated");
                    message = [NSString stringWithFormat:NINED_TEXT(@"conn_terminated_msg", @"The connection was terminated\n\nError code: %@"), errorString];
                    break;
                }
            }
        }
        
        UIAlertController* conTermAlert = [UIAlertController alertControllerWithTitle:title
                                                                              message:message
                                                                       preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:conTermAlert];
        [conTermAlert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:conTermAlert animated:YES completion:nil];
    });

    [_streamMan stopStream];
}

- (void) stageStarting:(const char*)stageName {
    Log(LOG_I, @"Starting %s", stageName);
    dispatch_async(dispatch_get_main_queue(), ^{
        NSString* stage = [NSString stringWithUTF8String:stageName];
        NSString* lowerCase = [NSString stringWithFormat:NINED_TEXT(@"stream_stage", @"%@ in progress..."), stage != nil ? stage : @""];
        NSString* titleCase = [[[lowerCase substringToIndex:1] uppercaseString] stringByAppendingString:[lowerCase substringFromIndex:1]];
        [self->_stageLabel setText:titleCase];
        [self->_stageLabel sizeToFit];
        self->_stageLabel.center = CGPointMake(self.view.frame.size.width / 2, self->_stageLabel.center.y);
    });
}

- (void) stageComplete:(const char*)stageName {
}

- (void) stageFailed:(const char*)stageName withError:(int)errorCode portTestFlags:(int)portTestFlags {
    Log(LOG_I, @"Stage %s failed: %d", stageName, errorCode);
    
    unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443, portTestFlags);

    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
#if TARGET_OS_IOS
        self->_nineDConnected = NO;
#endif

        NSString* stage = [NSString stringWithUTF8String:stageName];
        NSString* message = [NSString stringWithFormat:NINED_TEXT(@"stage_failed", @"%@ failed with error %d"), stage != nil ? stage : @"", errorCode];
        if (portTestFlags != 0) {
            char failingPorts[256];
            LiStringifyPortFlags(portTestFlags, "\n", failingPorts, sizeof(failingPorts));
            NSString* ports = [NSString stringWithUTF8String:failingPorts];
            message = [message stringByAppendingFormat:@"\n\n%@",
                       [NSString stringWithFormat:NINED_TEXT(@"err_check_ports", @"Check your firewall and port forwarding rules for port(s):\n%@"),
                        ports != nil ? ports : @""]];
        }
        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
#if TARGET_OS_IOS
            // 9D Mobile: neutral wording, in the device's language
            message = [message stringByAppendingFormat:@"\n\n%@", NineDText(@"net_blocked")];
#else
            message = [message stringByAppendingString:@"\n\nYour device's network connection is blocking Moonlight. Streaming may not work while connected to this network."];
#endif
        }
        
        UIAlertController* alert = [UIAlertController alertControllerWithTitle:NINED_TEXT(@"conn_failed_title", @"Connection Failed")
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
    
    [_streamMan stopStream];
}

- (void) launchFailed:(NSString*)message {
    Log(LOG_I, @"Launch failed: %@", message);
    
    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
#if TARGET_OS_IOS
        self->_nineDConnected = NO;
#endif

        UIAlertController* alert = [UIAlertController alertControllerWithTitle:NINED_TEXT(@"conn_error_title", @"Connection Error")
                                                                       message:message
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [Utils addHelpOptionToDialog:alert];
        [alert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [self returnToMainFrame];
        }]];
        [self presentViewController:alert animated:YES completion:nil];
    });
}

#if TARGET_OS_IOS
// 9D Mobile: a resume found the game no longer running (StreamManager launched nothing):
// back to the PC list, which shows the frame picker once it has the PC's fresh app list
- (void) nineDLaunchNeedsFramePicker {
    Log(LOG_I, @"9D: game not running any more, back to the frame picker");

    dispatch_async(dispatch_get_main_queue(), ^{
        // Allow the display to go to sleep now
        [UIApplication sharedApplication].idleTimerDisabled = NO;
        self->_nineDConnected = NO;
        [NineDMobile showToast:NineDText(@"frame_not_running")];
        // The PC can answer before the push of this screen has finished: pop after it
        id<UIViewControllerTransitionCoordinator> coordinator = self.transitionCoordinator;
        if (coordinator != nil) {
            [coordinator animateAlongsideTransition:nil completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                [self returnToMainFrame];
            }];
        }
        else {
            [self returnToMainFrame];
        }
    });
}
#endif

- (void)rumble:(unsigned short)controllerNumber lowFreqMotor:(unsigned short)lowFreqMotor highFreqMotor:(unsigned short)highFreqMotor {
    Log(LOG_I, @"Rumble on gamepad %d: %04x %04x", controllerNumber, lowFreqMotor, highFreqMotor);
    
    [_controllerSupport rumble:controllerNumber lowFreqMotor:lowFreqMotor highFreqMotor:highFreqMotor];
}

- (void) rumbleTriggers:(uint16_t)controllerNumber leftTrigger:(uint16_t)leftTrigger rightTrigger:(uint16_t)rightTrigger {
    Log(LOG_I, @"Trigger rumble on gamepad %d: %04x %04x", controllerNumber, leftTrigger, rightTrigger);
    
    [_controllerSupport rumbleTriggers:controllerNumber leftTrigger:leftTrigger rightTrigger:rightTrigger];
}

- (void) setMotionEventState:(uint16_t)controllerNumber motionType:(uint8_t)motionType reportRateHz:(uint16_t)reportRateHz {
    Log(LOG_I, @"Set motion state on gamepad %d: %02x %u Hz", controllerNumber, motionType, reportRateHz);
    
    [_controllerSupport setMotionEventState:controllerNumber motionType:motionType reportRateHz:reportRateHz];
}

- (void) setControllerLed:(uint16_t)controllerNumber r:(uint8_t)r g:(uint8_t)g b:(uint8_t)b {
    Log(LOG_I, @"Set controller LED on gamepad %d: l%02x%02x%02x", controllerNumber, r, g, b);
    
    [_controllerSupport setControllerLed:controllerNumber r:r g:g b:b];
}

- (void)connectionStatusUpdate:(int)status {
    Log(LOG_W, @"Connection status update: %d", status);

    // The stats overlay takes precedence over these warnings
    if (_statsUpdateTimer != nil) {
        return;
    }
    
    dispatch_async(dispatch_get_main_queue(), ^{
        switch (status) {
            case CONN_STATUS_OKAY:
                [self updateOverlayText:nil];
                break;
                
            case CONN_STATUS_POOR:
                if (self->_streamConfig.bitRate > 5000) {
                    [self updateOverlayText:NINED_TEXT(@"conn_slow", @"Slow connection to PC\nReduce your bitrate")];
                }
                else {
                    [self updateOverlayText:NINED_TEXT(@"conn_poor", @"Poor connection to PC")];
                }
                break;
        }
    });
}

- (void) updatePreferredDisplayMode:(BOOL)streamActive {
#if TARGET_OS_TV
    UIWindow* window = self.view.window;
    if (window == nil) {
        window = [[[UIApplication sharedApplication] delegate] window];
    }
    if (window == nil) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                window = ((UIWindowScene*)scene).windows.firstObject;
                if (window != nil) {
                    break;
                }
            }
        }
    }
    AVDisplayManager* displayManager = [window avDisplayManager];
    
    // This logic comes from Kodi and MrMC
    if (streamActive) {
        int dynamicRange;
        
        if (LiGetCurrentHostDisplayHdrMode()) {
            dynamicRange = 2; // HDR10
        }
        else {
            dynamicRange = 0; // SDR
        }
        
        AVDisplayCriteria* displayCriteria = [[AVDisplayCriteria alloc] initWithRefreshRate:[_settings.framerate floatValue]
                                                                          videoDynamicRange:dynamicRange];
        displayManager.preferredDisplayCriteria = displayCriteria;
    }
    else {
        // Switch back to the default display mode
        displayManager.preferredDisplayCriteria = nil;
    }
#endif
}

- (void) setHdrMode:(bool)enabled {
    Log(LOG_I, @"HDR is now: %s", enabled ? "active" : "inactive");
    dispatch_async(dispatch_get_main_queue(), ^{
        [self updatePreferredDisplayMode:YES];
    });
}

- (void) videoContentShown {
    [_spinner stopAnimating];
    [self.view setBackgroundColor:[UIColor blackColor]];
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    // Dispose of any resources that can be recreated.
}

- (void)gamepadPresenceChanged {
#if !TARGET_OS_TV
    [self setNeedsUpdateOfHomeIndicatorAutoHidden];
#endif
}

- (void)mousePresenceChanged {
#if !TARGET_OS_TV
    [self setNeedsUpdateOfPrefersPointerLocked];
#endif
}

- (void) streamExitRequested {
    Log(LOG_I, @"Gamepad combo requested stream exit");
    
    [self returnToMainFrame];
}

- (void)userInteractionBegan {
    // Disable hiding home bar when user is interacting.
    // iOS will force it to be shown anyway, but it will
    // also discard our edges deferring system gestures unless
    // we willingly give up home bar hiding preference.
    _userIsInteracting = YES;
#if !TARGET_OS_TV
    [self setNeedsUpdateOfHomeIndicatorAutoHidden];
#endif
}

- (void)userInteractionEnded {
    // Enable home bar hiding again if conditions allow
    _userIsInteracting = NO;
#if !TARGET_OS_TV
    [self setNeedsUpdateOfHomeIndicatorAutoHidden];
#endif
}

#if !TARGET_OS_TV
// Require a confirmation when streaming to activate a system gesture
- (UIRectEdge)preferredScreenEdgesDeferringSystemGestures {
    return UIRectEdgeAll;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    if ([_controllerSupport getConnectedGamepadCount] > 0 &&
        [_streamView getCurrentOscState] == OnScreenControlsLevelOff &&
        _userIsInteracting == NO) {
        // Autohide the home bar when a gamepad is connected
        // and the on-screen controls are disabled. We can't
        // do this all the time because any touch on the display
        // will cause the home indicator to reappear, and our
        // preferredScreenEdgesDeferringSystemGestures will also
        // be suppressed (leading to possible errant exits of the
        // stream).
        return YES;
    }
    
    return NO;
}

- (UIVerticalBarBehavior)preferredVerticalBarBehavior API_AVAILABLE(ios(27.1)) {
    // The stream is fullscreen video, so keep the vertical bar on
    // displays like the inner display of iPhone Duo out of the way
    return UIVerticalBarBehaviorDisabled;
}

- (BOOL)prefersPointerLocked {
    // Pointer lock breaks the UIKit mouse APIs, which is a problem because
    // GCMouse is horribly broken on iOS 14.0 for certain mice. Only lock
    // the cursor if there is a GCMouse present.
    return [GCMouse mice].count > 0;
}
#endif

#if TARGET_OS_IOS
// 9D Mobile: a swipe that starts on a 9D key (like the camera stick near the
// left edge) must not end the stream
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (_nineDOverlay != nil && touch.view != nil && [touch.view isDescendantOfView:_nineDOverlay]) {
        return NO;
    }
    return YES;
}

#pragma mark - 9D Mobile key actions

// Keyboard key (id 121): same as the three-finger tap. Run on the next turn of the main
// loop, not inside the key's touch-up: opening the keyboard hides the 9D keys (the key
// that is still delivering its touch among them), and that must not happen in the middle
// of the text field becoming first responder.
- (void)nineDKeyOverlayToggleKeyboard:(NineDKeyOverlay *)overlay {
    StreamView *streamView = _streamView;
    dispatch_async(dispatch_get_main_queue(), ^{
        [streamView toggleKeyboard];
    });
}

// Client key (id 124): same as "Switch / open client" in the in-stream menu
- (void)nineDKeyOverlayRequestClientSwitch:(NineDKeyOverlay *)overlay {
    if (self.presentedViewController != nil) {
        // A dialog is up (it owns the screen)
        return;
    }
    [self nineDSendClientSwitchKey];
}

// Fill key (id 122): crop-to-fill on / off for this stream ("Fit the phone screen" only;
// every stream of that frame starts filled)
- (void)nineDKeyOverlayToggleFill:(NineDKeyOverlay *)overlay {
    if (self.streamConfig.nineDWholeFrame) {
        // Exact game frame: always the whole frame, never cropped (MOBILE-FRAME.md)
        [NineDMobile showToast:NineDText(@"nd_fill_locked")];
        return;
    }
    if (_settings.videoScalingMode == VIDEO_SCALING_STRETCH) {
        // Stretch already fills the screen
        return;
    }

    BOOL fill = ![_streamView isFillVideo];
    [_streamView setFillVideo:fill];
    // The player's choice wins over the automatic letterbox for the window shape (iPad)
    _nineDFitLetterboxed = NO;
    _nineDFitManual = YES;
    [NineDMobile showToast:NineDText(fill ? @"nd_fill_on" : @"nd_fill_off")];
}

// Exit key (id 123)
- (void)nineDKeyOverlayRequestQuit:(NineDKeyOverlay *)overlay {
    [self nineDShowQuitDialog];
}

// Menu of the exit key and the left-edge swipe: switch client / quit / leave / cancel
- (void)nineDShowQuitDialog {
    if (_nineDQuitting || self.presentedViewController != nil) {
        return;
    }

    // Nothing may stay held on the PC while the dialog is up
    [_nineDOverlay releaseAll];

    // Neutral title: the first entry switches clients, it does not leave
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:NineDText(@"nd_menu_title")
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction* switchAction = [UIAlertAction actionWithTitle:NineDText(@"nd_quit_switch")
                                                           style:UIAlertActionStyleDefault
                                                         handler:^(UIAlertAction* action) {
        [self nineDSendClientSwitchKey];
    }];
    // The key needs a running stream (greyed out while connecting); the handler checks again
    switchAction.enabled = _nineDConnected;
    [alert addAction:switchAction];
    [alert addAction:[UIAlertAction actionWithTitle:NineDText(@"nd_quit_game")
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction* action) {
        [self nineDQuitGame];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:NineDText(@"nd_quit_leave")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction* action) {
        Log(LOG_I, @"9D: leaving the stream, the game keeps running");
        [self returnToMainFrame];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:NineDText(@"nd_quit_cancel")
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

// "Switch / open client": the 9D launcher on the PC (--mobile-play) opens or closes
// its client switch screen on F24 (contract: 9D-build\tools\launcher\MOBILE-CLIENT-SWITCH.md).
// VK_F24 = 0x87, sent as 0x8000 | VK like every other key, no modifiers,
// key down then key up ~50 ms later. The dialog already released every held key.
- (void)nineDSendClientSwitchKey {
    if (_nineDQuitting || !_nineDConnected) {
        // Not connected yet (or any more): nothing would reach the launcher
        Log(LOG_I, @"9D: client switch key not sent, the stream is not connected");
        return;
    }
    static const short kNineDSwitchKey = (short)(0x8000 | 0x87);
    Log(LOG_I, @"9D: client switch key (F24)");
    LiSendKeyboardEvent(kNineDSwitchKey, KEY_ACTION_DOWN, 0);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        // Harmless if the stream has stopped meanwhile (moonlight-common-c ignores it)
        LiSendKeyboardEvent(kNineDSwitchKey, KEY_ACTION_UP, 0);
    });
    // The chooser opens (or closes) on the PC: the 9D keys step aside so taps reach it
    // (and come back after the next tap on the stream, or with the "Show keys" pill)
    [_nineDOverlay noteClientSwitchKeySent];
}

// Stops the stream, then asks the PC to close the game (/cancel) off the main thread
- (void)nineDQuitGame {
    if (_nineDQuitting) {
        return;
    }
    _nineDQuitting = YES;
    Log(LOG_I, @"9D: quitting the game on the PC");

    NSString* address = self.streamConfig.host;
    unsigned short httpsPort = self.streamConfig.httpsPort;
    NSData* serverCert = self.streamConfig.serverCert;
    // Sunshine (negative last version field) knows this client by its real unique id
    BOOL useTrueUid = [self.streamConfig.appVersion containsString:@".-"];
    NSString* pcUuid = self.streamConfig.nineDPcUuid;
    NSString* appId = self.streamConfig.appID;

    [NineDMobile showToast:NineDText(@"nd_quit_closing")];

    // Popping this view controller stops the stream (willMoveToParentViewController:)
    [self returnToMainFrame];

    // Give the stream a moment to shut down before closing the app on the PC
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        HttpManager* hMan = [[HttpManager alloc] initWithAddress:address
                                                       httpsPort:httpsPort
                                                      serverCert:serverCert
                                                      useTrueUid:useTrueUid];
        HttpResponse* quitResponse = [[HttpResponse alloc] init];
        [hMan executeRequestSynchronously:[HttpRequest requestForResponse:quitResponse
                                                           withUrlRequest:[hMan newQuitAppRequest]]];

        NSString* message = nil;
        if (quitResponse.statusCode == 200) {
            // A host can answer OK without closing an app another client started
            ServerInfoResponse* serverInfoResp = [[ServerInfoResponse alloc] init];
            [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResp
                                                               withUrlRequest:[hMan newServerInfoRequest:false]
                                                                fallbackError:401
                                                              fallbackRequest:[hMan newHttpServerInfoRequest]]];
            if ([serverInfoResp isStatusOk] && [[serverInfoResp getStringTag:@"state"] hasSuffix:@"_SERVER_BUSY"]) {
                message = NineDText(@"nd_quit_not_owner");
            }
        }
        else if (quitResponse.statusCode == 599) {
            message = NineDText(@"nd_quit_not_owner");
        }
        else {
            NSString* reason = quitResponse.statusMessage.length > 0 ?
                quitResponse.statusMessage : [NSString stringWithFormat:@"%ld", (long)quitResponse.statusCode];
            message = [NSString stringWithFormat:NineDText(@"nd_quit_failed"), reason];
        }

        if (message != nil) {
            Log(LOG_W, @"9D: quit failed: %@", message);
            [NineDMobile showToast:message];
        }
        else {
            Log(LOG_I, @"9D: game closed on the PC");
            // The next start is a fresh launch: the frame is chosen again
            [NineDFrame clearSessionFrameForPc:pcUuid appId:appId];
            // ...and the PC list screen must offer a launch, not "Resume App"
            [NineDFrame noteRunningApp:@"0" forPc:pcUuid];
        }
    });
}
#endif

@end
