//
//  SettingsViewController.m
//  Moonlight
//
//  Created by Diego Waxemberg on 10/27/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "SettingsViewController.h"
#import "TemporarySettings.h"
#import "DataManager.h"
#import "Utils.h"

#import <VideoToolbox/VideoToolbox.h>
#import <AVFoundation/AVFoundation.h>

#if TARGET_OS_IOS
#import "NineDKeyOverlay.h"
#import "NineDKeyDefaults.h"
#import "NineDMobile.h"
#import "NineDAboutViewController.h"
#if TARGET_OS_IOS && defined(NINED_LINK)
#import "NineDLink.h"
#import "NineDLinkViewController.h"
#endif
#endif

enum {
    RESOLUTION_TABLE_SIZE = 7,
    RESOLUTION_TABLE_SAFE_AREA_INDEX = 4,
    RESOLUTION_TABLE_FULL_INDEX = 5,
    RESOLUTION_TABLE_CUSTOM_INDEX = RESOLUTION_TABLE_SIZE - 1,
};

@implementation SettingsViewController {
    NSInteger _bitrate;
    NSInteger _lastSelectedResolutionIndex;
    BOOL _safeAreaPadded;
    CGSize _resolutionTable[RESOLUTION_TABLE_SIZE];
    CGSize _lastWindowSize;
    UIEdgeInsets _lastWindowSafeAreaInsets;
    CGFloat _lastWindowNativeScale;
#if TARGET_OS_IOS
    // 9D Mobile settings (No / Yes)
    UISegmentedControl *_nineDKeysSelector;
    UISegmentedControl *_nineDAutoStartSelector;
    // Slow / Normal / Fast
    UISegmentedControl *_nineDCameraSpeedSelector;
    // Opens the About screen (version, GPL v3 notice, source code, privacy, licences)
    UIButton *_nineDAboutButton;
#endif
}

@dynamic overrideUserInterfaceStyle;

static NSString* bitrateFormat = @"Bitrate: %.1f Mbps";
static const int bitrateTable[] = {
    500,
    1000,
    1500,
    2000,
    2500,
    3000,
    4000,
    5000,
    6000,
    7000,
    8000,
    9000,
    10000,
    12000,
    15000,
    18000,
    20000,
    30000,
    40000,
    50000,
    60000,
    70000,
    80000,
    100000,
    120000,
    150000,
};

-(int)getSliderValueForBitrate:(NSInteger)bitrate {
    int i;
    
    for (i = 0; i < (sizeof(bitrateTable) / sizeof(*bitrateTable)); i++) {
        if (bitrate <= bitrateTable[i]) {
            return i;
        }
    }
    
    // Return the last entry in the table
    return i - 1;
}

- (UIWindow *)activeWindow {
    UIWindow *window = self.view.window ?: ((AppDelegate *)[UIApplication sharedApplication].delegate).window;
    if (window == nil) {
        for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]]) {
                UIWindowScene *windowScene = (UIWindowScene*)scene;
                window = windowScene.keyWindow ?: windowScene.windows.firstObject;
                if (window != nil) {
                    break;
                }
            }
        }
    }
    return window;
}

// The safe area and full screen resolutions depend on the display we're
// shown on, which can change while we're alive (like when an iPhone Duo is
// folded or unfolded), so we recompute them whenever our window metrics change.
- (BOOL)updateDisplayResolutions {
    UIWindow *window = [self activeWindow];
    if (window == nil) {
        return NO;
    }

    CGSize windowSize = window.bounds.size;
    UIEdgeInsets safeInsets = window.safeAreaInsets;
    CGFloat nativeScale = (window.windowScene.screen ?: window.screen).nativeScale;
    if (CGSizeEqualToSize(windowSize, _lastWindowSize) &&
        UIEdgeInsetsEqualToEdgeInsets(safeInsets, _lastWindowSafeAreaInsets) &&
        nativeScale == _lastWindowNativeScale) {
        return NO;
    }

    _lastWindowSize = windowSize;
    _lastWindowSafeAreaInsets = safeInsets;
    _lastWindowNativeScale = nativeScale;

    _resolutionTable[RESOLUTION_TABLE_SAFE_AREA_INDEX] = [Utils getDisplayResolutionForWindow:window safeArea:YES];
    _resolutionTable[RESOLUTION_TABLE_FULL_INDEX] = [Utils getDisplayResolutionForWindow:window safeArea:NO];
    return YES;
}

- (void)refreshDisplayResolutions {
    NSInteger selectedResolution = [self.resolutionSelector selectedSegmentIndex];
    BOOL lastSegmentSelected = selectedResolution + 1 == [self.resolutionSelector numberOfSegments];
    if ([self updateDisplayResolutions] && !lastSegmentSelected &&
        (selectedResolution == RESOLUTION_TABLE_SAFE_AREA_INDEX || selectedResolution == RESOLUTION_TABLE_FULL_INDEX)) {
        [self updateResolutionDisplayViewText];
    }
}

// This view is rooted at a ScrollView. To make it scrollable,
// we'll update content size here.
-(void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self refreshDisplayResolutions];

    CGFloat highestViewY = 0;
    
    // Enumerate the scroll view's subviews looking for the
    // highest view Y value to set our scroll view's content
    // size.
    for (UIView* view in self.scrollView.subviews) {
        // UIScrollViews have 2 default child views
        // which represent the horizontal and vertical scrolling
        // indicators. Ignore any views we don't recognize.
        if (![view isKindOfClass:[UILabel class]] &&
            ![view isKindOfClass:[UISegmentedControl class]] &&
            ![view isKindOfClass:[UISlider class]]) {
            continue;
        }
        
        CGFloat currentViewY = view.frame.origin.y + view.frame.size.height;
        if (currentViewY > highestViewY) {
            highestViewY = currentViewY;
        }
    }
#if TARGET_OS_IOS
    // 9D Mobile: the About button is the last item
    if (_nineDAboutButton != nil) {
        highestViewY = MAX(highestViewY, CGRectGetMaxY(_nineDAboutButton.frame));
    }
#endif

    // Add a bit of padding so the view doesn't end right at the button of the display
    self.scrollView.contentSize = CGSizeMake(self.scrollView.contentSize.width,
                                             highestViewY + 20);
}

// Adjust the subviews for the safe area on the iPhone X.
- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    
    // HACK: The official safe area is much too large for our purposes
    // so we'll just use the presence of any safe area to indicate we should
    // pad by 20. The safe area can change many times (like when an iPhone Duo
    // is folded or unfolded), so only pad once and remove it when not needed.
    BOOL needsPadding = self.view.safeAreaInsets.left >= 20 || self.view.safeAreaInsets.right >= 20;
    if (needsPadding != _safeAreaPadded) {
        for (UIView* view in self.view.subviews) {
            view.frame = CGRectOffset(view.frame, needsPadding ? 20 : -20, 0);
        }
        _safeAreaPadded = needsPadding;
    }

    [self refreshDisplayResolutions];
}

- (BOOL)isCustomResolution:(CGSize)res {
    if (res.width <= 0 || res.height <= 0) {
        return NO;
    }

    // Only compare against the fixed resolutions, since a custom resolution
    // can match the display-dependent ones on some displays but not others
    for (int i = 0; i < RESOLUTION_TABLE_SAFE_AREA_INDEX; i++) {
        if (res.width == _resolutionTable[i].width && res.height == _resolutionTable[i].height) {
            return NO;
        }
    }
    
    return YES;
}

// Older versions saved the safe area and full screen resolutions as the size of
// the display they were chosen on, computed from the window size and UI scale.
- (BOOL)isLegacyDisplayResolution:(CGSize)res safeArea:(BOOL)safeArea {
    UIWindow *window = [self activeWindow];
    CGFloat width = window.frame.size.width;
    if (safeArea) {
        width -= window.safeAreaInsets.left + window.safeAreaInsets.right;
    }
    return window != nil &&
        (NSInteger)res.width == (NSInteger)(width * window.screen.scale) &&
        (NSInteger)res.height == (NSInteger)(window.frame.size.height * window.screen.scale);
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Always run settings in dark mode because we want the light fonts
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    
    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* currentSettings = [dataMan getSettings];
    
    // Ensure we pick a bitrate that falls exactly onto a slider notch
    _bitrate = bitrateTable[[self getSliderValueForBitrate:[currentSettings.bitrate intValue]]];

    self.resolutionDisplayView.layer.cornerRadius = 10;
    self.resolutionDisplayView.clipsToBounds = YES;
#if !TARGET_OS_IOS
    // 9D Mobile: no tap on iOS (it opened a Moonlight web page about custom resolutions;
    // 9D Remote chooses the game frame before each launch)
    UITapGestureRecognizer *resolutionDisplayViewTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(resolutionDisplayViewTapped:)];
    [self.resolutionDisplayView addGestureRecognizer:resolutionDisplayViewTap];
#endif
    
    _resolutionTable[0] = CGSizeMake(640, 360);
    _resolutionTable[1] = CGSizeMake(1280, 720);
    _resolutionTable[2] = CGSizeMake(1920, 1080);
    _resolutionTable[3] = CGSizeMake(3840, 2160);
    [self updateDisplayResolutions]; // safe area and full screen

    CGSize savedRes = CGSizeMake([currentSettings.width integerValue], [currentSettings.height integerValue]);

    // Treat display sizes saved by older versions as the display-matching options
    // they were chosen from, so they're saved as such and follow the display
    BOOL legacyFull = (currentSettings.resolutionMode == RESOLUTION_MODE_FIXED) && [self isCustomResolution:savedRes] && [self isLegacyDisplayResolution:savedRes safeArea:NO];
    BOOL legacySafeArea = (currentSettings.resolutionMode == RESOLUTION_MODE_FIXED) && [self isCustomResolution:savedRes] && !legacyFull && [self isLegacyDisplayResolution:savedRes safeArea:YES];

    // Don't populate the custom entry unless we have a custom resolution
    if (currentSettings.resolutionMode == RESOLUTION_MODE_FIXED && [self isCustomResolution:savedRes] && !legacyFull && !legacySafeArea) {
        _resolutionTable[RESOLUTION_TABLE_CUSTOM_INDEX] = savedRes;
    }
    else {
        _resolutionTable[RESOLUTION_TABLE_CUSTOM_INDEX] = CGSizeMake(0, 0);
    }
    
    NSInteger framerate;
    switch ([currentSettings.framerate integerValue]) {
        case 30:
            framerate = 0;
            break;
        default:
        case 60:
            framerate = 1;
            break;
        case 120:
            framerate = 2;
            break;
    }

    NSInteger resolution = 1;
    if (currentSettings.resolutionMode == RESOLUTION_MODE_SAFE_AREA || legacySafeArea) {
        resolution = RESOLUTION_TABLE_SAFE_AREA_INDEX;
    }
    else if (currentSettings.resolutionMode == RESOLUTION_MODE_FULL || legacyFull) {
        resolution = RESOLUTION_TABLE_FULL_INDEX;
    }
    else if ([self isCustomResolution:_resolutionTable[RESOLUTION_TABLE_CUSTOM_INDEX]]) {
        resolution = RESOLUTION_TABLE_CUSTOM_INDEX;
    }
    else {
        for (int i = 0; i < RESOLUTION_TABLE_SAFE_AREA_INDEX; i++) {
            if ((int) _resolutionTable[i].height == [currentSettings.height intValue]
                && (int) _resolutionTable[i].width == [currentSettings.width intValue]) {
                resolution = i;
                break;
            }
        }
    }

    // Only show the 120 FPS option if we have a > 60-ish Hz display
    UIWindow *window = [self activeWindow];
    UIScreen *screen = window.windowScene.screen ?: window.screen ?: [UIScreen mainScreen];
    if (screen.maximumFramesPerSecond <= 62) {
        [self.framerateSelector removeSegmentAtIndex:2 animated:NO];
        if (framerate >= 2) {
            framerate = 1;
        }
    }

    // Disable codec selector segments for unsupported codecs
    if (!VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)) {
        [self.codecSelector removeSegmentAtIndex:2 animated:NO];
    }
    if (!VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
        [self.codecSelector removeSegmentAtIndex:1 animated:NO];

        // Only enable the 4K option for "recent" devices. We'll judge that by whether
        // they support HEVC decoding (A9 or later).
        [self.resolutionSelector setEnabled:NO forSegmentAtIndex:3];
    }
    switch (currentSettings.preferredCodec) {
        case CODEC_PREF_AUTO:
            [self.codecSelector setSelectedSegmentIndex:self.codecSelector.numberOfSegments - 1];
            break;
            
        case CODEC_PREF_AV1:
            [self.codecSelector setSelectedSegmentIndex:2];
            break;
            
        case CODEC_PREF_HEVC:
            [self.codecSelector setSelectedSegmentIndex:1];
            break;
            
        case CODEC_PREF_H264:
            [self.codecSelector setSelectedSegmentIndex:0];
            break;
    }
    
    if (!VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC) || !(AVPlayer.availableHDRModes & AVPlayerHDRModeHDR10)) {
        [self.hdrSelector removeAllSegments];
        [self.hdrSelector insertSegmentWithTitle:NINED_TEXT(@"set_hdr_unsupported", @"Unsupported on this device") atIndex:0 animated:NO];
        [self.hdrSelector setEnabled:NO];
    }
    else {
        [self.hdrSelector setSelectedSegmentIndex:currentSettings.enableHdr ? 1 : 0];
    }
    
    [self.videoScalingSelector setSelectedSegmentIndex:currentSettings.videoScalingMode];
    [self.touchModeSelector setSelectedSegmentIndex:currentSettings.absoluteTouchMode ? 1 : 0];
    [self.touchModeSelector addTarget:self action:@selector(touchModeChanged) forControlEvents:UIControlEventValueChanged];
    [self.statsOverlaySelector setSelectedSegmentIndex:currentSettings.statsOverlay ? 1 : 0];
    [self.optimizeSettingsSelector setSelectedSegmentIndex:currentSettings.optimizeGames ? 1 : 0];
    [self.framePacingSelector setSelectedSegmentIndex:currentSettings.useFramePacing ? 1 : 0];
    [self.multiControllerSelector setSelectedSegmentIndex:currentSettings.multiController ? 1 : 0];
    [self.swapABXYButtonsSelector setSelectedSegmentIndex:currentSettings.swapABXYButtons ? 1 : 0];
    [self.audioOnPCSelector setSelectedSegmentIndex:currentSettings.playAudioOnPC ? 1 : 0];
    NSInteger onscreenControls = [currentSettings.onscreenControls integerValue];
    _lastSelectedResolutionIndex = resolution;
    [self.resolutionSelector setSelectedSegmentIndex:resolution];
    [self.resolutionSelector addTarget:self action:@selector(newResolutionChosen) forControlEvents:UIControlEventValueChanged];
    [self.framerateSelector setSelectedSegmentIndex:framerate];
    [self.framerateSelector addTarget:self action:@selector(updateBitrate) forControlEvents:UIControlEventValueChanged];
    [self.onscreenControlSelector setSelectedSegmentIndex:onscreenControls];
    [self.onscreenControlSelector setEnabled:!currentSettings.absoluteTouchMode];
    [self.bitrateSlider setMinimumValue:0];
    [self.bitrateSlider setMaximumValue:(sizeof(bitrateTable) / sizeof(*bitrateTable)) - 1];
    [self.bitrateSlider setValue:[self getSliderValueForBitrate:_bitrate] animated:YES];
    [self.bitrateSlider addTarget:self action:@selector(bitrateSliderMoved) forControlEvents:UIControlEventValueChanged];
    [self updateBitrateText];
    [self updateResolutionDisplayViewText];
#if TARGET_OS_IOS
    [self localizeNineDStoryboardTexts];
    [self hideNineDStreamSizeSettings];
    [self addNineDKeysSetting];
#endif
}

#if TARGET_OS_IOS
// 9D Mobile: the setting titles and choices come from the storyboards in English: show
// them in the device's language (labels by their English text, segments per control)
- (void) localizeNineDStoryboardTexts {
    NSDictionary<NSString *, NSString *> *labelKeys = @{
        @"Resolution": @"set_resolution",
        @"Frame Rate": @"set_frame_rate",
        @"Video Scaling": @"set_video_scaling",
        @"Touch Mode": @"set_touch_mode",
        @"On-Screen Controls": @"set_onscreen_controls",
        @"Optimize Game Settings": @"set_optimize_games",
        @"Multi-Controller Mode": @"set_multi_controller",
        @"Swap A/B and X/Y Buttons": @"set_swap_abxy",
        @"Play Audio on PC": @"set_audio_on_pc",
        @"Preferred Codec": @"set_codec",
        @"HDR (Beta)": @"set_hdr",
        @"Frame Pacing Preference": @"set_frame_pacing",
        @"Statistics Overlay": @"set_stats_overlay",
    };
    [self localizeNineDLabelsIn:self.view keys:labelKeys];

    // "Full" is the full screen resolution in the resolution row, all controls elsewhere
    [self localizeNineDSegments:self.resolutionSelector fullKey:@"set_res_full"];
    [self localizeNineDSegments:self.videoScalingSelector fullKey:nil];
    [self localizeNineDSegments:self.touchModeSelector fullKey:nil];
    [self localizeNineDSegments:self.onscreenControlSelector fullKey:@"set_full"];
    [self localizeNineDSegments:self.optimizeSettingsSelector fullKey:nil];
    [self localizeNineDSegments:self.multiControllerSelector fullKey:nil];
    [self localizeNineDSegments:self.swapABXYButtonsSelector fullKey:nil];
    [self localizeNineDSegments:self.audioOnPCSelector fullKey:nil];
    [self localizeNineDSegments:self.codecSelector fullKey:nil];
    [self localizeNineDSegments:self.hdrSelector fullKey:nil];
    [self localizeNineDSegments:self.framePacingSelector fullKey:nil];
    [self localizeNineDSegments:self.statsOverlaySelector fullKey:nil];
}

// 9D Mobile: Resolution, Frame Rate and Bitrate have no effect in this app: the game frame
// chosen before each launch sets all three (MainFrameViewController prepareToStreamApp).
// They are the top of the storyboard, down to the bitrate slider: hide them and move the
// other settings up. The hidden controls keep the stored values.
- (void) hideNineDStreamSizeSettings {
    UIView *container = self.scrollView != nil ? self.scrollView : self.view;
    if (self.bitrateSlider == nil || self.bitrateSlider.superview != container) {
        return;
    }
    CGFloat lastY = CGRectGetMinY(self.bitrateSlider.frame);
    CGFloat top = CGFLOAT_MAX;
    CGFloat nextTop = CGFLOAT_MAX;
    NSMutableArray<UIView *> *below = [NSMutableArray array];
    for (UIView *view in container.subviews) {
        if (view != self.resolutionDisplayView &&
            ![view isKindOfClass:[UILabel class]] &&
            ![view isKindOfClass:[UISegmentedControl class]] &&
            ![view isKindOfClass:[UISlider class]]) {
            continue; // scroll indicators
        }
        CGFloat y = CGRectGetMinY(view.frame);
        if (y <= lastY) {
            top = MIN(top, y);
            view.hidden = YES;
        }
        else {
            nextTop = MIN(nextTop, y);
            [below addObject:view];
        }
    }
    if (below.count == 0) {
        return;
    }
    for (UIView *view in below) {
        view.frame = CGRectOffset(view.frame, 0, top - nextTop);
    }
}

- (void) localizeNineDLabelsIn:(UIView *)view keys:(NSDictionary<NSString *, NSString *> *)keys {
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:[UILabel class]]) {
            UILabel *label = (UILabel *)subview;
            NSString *key = label.text != nil ? keys[label.text] : nil;
            if (key != nil) {
                label.text = NineDText(key);
                // Same frame as before: longer texts shrink a little instead of being cut
                label.adjustsFontSizeToFitWidth = YES;
                label.minimumScaleFactor = 0.7;
            }
        }
        else if (![subview isKindOfClass:[UISegmentedControl class]] &&
                 ![subview isKindOfClass:[UISlider class]]) {
            [self localizeNineDLabelsIn:subview keys:keys];
        }
    }
}

- (void) localizeNineDSegments:(UISegmentedControl *)control fullKey:(NSString *)fullKey {
    if (control == nil) {
        return;
    }
    NSDictionary<NSString *, NSString *> *keys = @{
        @"No": @"nd_no",
        @"Yes": @"nd_yes",
        @"Safe Area": @"set_res_safe_area",
        @"Custom": @"set_res_custom",
        @"Fit": @"set_scale_fit",
        @"Fill": @"set_scale_fill",
        @"Stretch": @"set_scale_stretch",
        @"Touchpad": @"set_touchpad",
        @"Touchscreen": @"set_touchscreen",
        @"Off": @"set_off",
        @"Auto": @"set_auto",
        @"Simple": @"set_simple",
        @"Single": @"set_single",
        @"Lowest Latency": @"set_lowest_latency",
        @"Smoothest Video": @"set_smoothest_video",
    };
    for (NSUInteger i = 0; i < control.numberOfSegments; i++) {
        NSString *title = [control titleForSegmentAtIndex:i];
        if (title == nil) {
            continue;
        }
        NSString *key = [title isEqualToString:@"Full"] ? fullKey : keys[title];
        if (key != nil) {
            [control setTitle:NineDText(key) forSegmentAtIndex:i];
        }
    }
}

// 9D Mobile: the 9D settings, added below the last setting and styled like the others
- (void) addNineDKeysSetting {
    _nineDKeysSelector = [self addNineDRowWithTitle:NineDText(@"title_checkbox_show_9d_keys")
                                                 on:[NineDKeyOverlay isEnabled]];
    _nineDAutoStartSelector = [self addNineDRowWithTitle:NineDText(@"title_checkbox_9d_auto_start")
                                                      on:[NineDMobile boolSetting:NineDAutoStartKey]];
    // 9D Mobile: no "Fill the phone screen" / "Automatic resolution" switches any more: the game
    // frame is chosen before each launch (NineDFrame); "Fit the phone screen" = both on
    // Camera pad drag speed: Slow / Normal / Fast (segment index = NineDCameraSpeed value)
    _nineDCameraSpeedSelector = [self addNineDRowWithTitle:NineDText(@"title_9d_camera_speed")
                                                     items:@[NineDText(@"nd_camera_speed_slow"),
                                                             NineDText(@"nd_camera_speed_normal"),
                                                             NineDText(@"nd_camera_speed_fast")]
                                                  selected:(NSInteger)[NineDMobile cameraSpeed]];
    // 9D Mobile: no "Show only Cửu Long Tranh Bá" switch: the app only ever shows the 9D game

    CGFloat y = [self nineDLowestSettingY] + 20;
#if defined(NINED_LINK)
    // "Play away from home": reachable without any PC
    UIButton *awayButton = [self addNineDButtonWithTitle:[NineDLink text:@"title"]
                                              identifier:@"nineDAwayButton"
                                                  action:@selector(nineDAwayTapped)
                                                       y:y];
    y = CGRectGetMaxY(awayButton.frame) + 12;
#endif
    // The About button is the last item (see viewDidLayoutSubviews)
    _nineDAboutButton = [self addNineDButtonWithTitle:NineDText(@"about_title")
                                           identifier:@"nineDAboutButton"
                                               action:@selector(nineDAboutTapped)
                                                    y:y];
}

// Bottom of the lowest setting
- (CGFloat) nineDLowestSettingY {
    UIView *container = self.scrollView != nil ? self.scrollView : self.view;

    CGFloat lowestY = 0;
    for (UIView *view in container.subviews) {
        if ([view isKindOfClass:[UILabel class]] ||
            [view isKindOfClass:[UISegmentedControl class]] ||
            [view isKindOfClass:[UISlider class]]) {
            lowestY = MAX(lowestY, CGRectGetMaxY(view.frame));
        }
    }
    return lowestY;
}

// A full-width button at y, below the settings
- (UIButton *) addNineDButtonWithTitle:(NSString *)title identifier:(NSString *)identifier action:(SEL)action y:(CGFloat)y {
    UIView *container = self.scrollView != nil ? self.scrollView : self.view;
    UISegmentedControl *styleSource = self.statsOverlaySelector;
    CGFloat x = styleSource != nil ? styleSource.frame.origin.x : 16;
    CGFloat width = styleSource != nil ? styleSource.frame.size.width : 300;

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = self.bitrateLabel.font != nil ? self.bitrateLabel.font : [UIFont boldSystemFontOfSize:17];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.titleLabel.minimumScaleFactor = 0.7;
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.15];
    button.layer.cornerRadius = 8;
    button.clipsToBounds = YES;
    button.accessibilityIdentifier = identifier;
    button.frame = CGRectMake(x, y, width, 40);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];

    [container addSubview:button];
    return button;
}

#if defined(NINED_LINK)
- (void) nineDAwayTapped {
    [NineDLinkViewController presentFrom:self];
}
#endif

- (void) nineDAboutTapped {
    [NineDAboutViewController presentFrom:self];
}

// One "title + No / Yes" row below the lowest setting
- (UISegmentedControl *) addNineDRowWithTitle:(NSString *)title on:(BOOL)on {
    return [self addNineDRowWithTitle:title
                                items:@[NineDText(@"nd_no"), NineDText(@"nd_yes")]
                             selected:on ? 1 : 0];
}

// One "title + choices" row below the lowest setting
- (UISegmentedControl *) addNineDRowWithTitle:(NSString *)title items:(NSArray<NSString *> *)items selected:(NSInteger)selected {
    UIView *container = self.scrollView != nil ? self.scrollView : self.view;

    CGFloat lowestY = 0;
    for (UIView *view in container.subviews) {
        if ([view isKindOfClass:[UILabel class]] ||
            [view isKindOfClass:[UISegmentedControl class]] ||
            [view isKindOfClass:[UISlider class]]) {
            lowestY = MAX(lowestY, CGRectGetMaxY(view.frame));
        }
    }

    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    label.text = title;
    label.font = self.bitrateLabel.font != nil ? self.bitrateLabel.font : [UIFont boldSystemFontOfSize:17];
    label.textColor = self.bitrateLabel.textColor != nil ? self.bitrateLabel.textColor : [UIColor whiteColor];
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.7;
    [label sizeToFit];
    CGFloat labelX = self.bitrateLabel != nil ? self.bitrateLabel.frame.origin.x : 22;
    UISegmentedControl *styleSource = self.statsOverlaySelector;
    // Keep long titles inside the settings panel
    CGFloat maxLabelWidth = styleSource != nil ? MAX(CGRectGetMaxX(styleSource.frame) - labelX, 208.0) : 300.0;
    label.frame = CGRectMake(labelX, lowestY + 8,
                             MIN(MAX(label.frame.size.width, 208.0), maxLabelWidth), label.frame.size.height);

    UISegmentedControl *selector = [[UISegmentedControl alloc] initWithItems:items];
    if (styleSource != nil) {
        selector.tintColor = styleSource.tintColor;
        selector.selectedSegmentTintColor = styleSource.selectedSegmentTintColor;
        selector.frame = CGRectMake(styleSource.frame.origin.x, CGRectGetMaxY(label.frame) + 8,
                                    styleSource.frame.size.width, styleSource.frame.size.height);
    }
    else {
        selector.frame = CGRectMake(16, CGRectGetMaxY(label.frame) + 8, 300, 28);
    }
    if (selected >= 0 && selected < (NSInteger)items.count) {
        selector.selectedSegmentIndex = selected;
    }

    [container addSubview:label];
    [container addSubview:selector];
    return selector;
}
#endif

- (void) touchModeChanged {
    // Disable on-screen controls in absolute touch mode
    [self.onscreenControlSelector setEnabled:[self.touchModeSelector selectedSegmentIndex] == 0];
}

- (void) updateBitrate {
    NSInteger fps = [self getChosenFrameRate];
    NSInteger width = [self getChosenStreamWidth];
    NSInteger height = [self getChosenStreamHeight];
    NSInteger defaultBitrate;
    
    // This logic is shamelessly stolen from Moonlight Qt:
    // https://github.com/moonlight-stream/moonlight-qt/blob/master/app/settings/streamingpreferences.cpp
    
    // Don't scale bitrate linearly beyond 60 FPS. It's definitely not a linear
    // bitrate increase for frame rate once we get to values that high.
    float frameRateFactor = (fps <= 60 ? fps : (sqrtf(fps / 60.f) * 60.f)) / 30.f;

    // TODO: Collect some empirical data to see if these defaults make sense.
    // We're just using the values that the Shield used, as we have for years.
    struct {
        NSInteger pixels;
        int factor;
    } resTable[] = {
        { 640 * 360, 1 },
        { 854 * 480, 2 },
        { 1280 * 720, 5 },
        { 1920 * 1080, 10 },
        { 2560 * 1440, 20 },
        { 3840 * 2160, 40 },
        { -1, -1 }
    };

    // Calculate the resolution factor by linear interpolation of the resolution table
    float resolutionFactor;
    NSInteger pixels = width * height;
    for (int i = 0;; i++) {
        if (pixels == resTable[i].pixels) {
            // We can bail immediately for exact matches
            resolutionFactor = resTable[i].factor;
            break;
        }
        else if (pixels < resTable[i].pixels) {
            if (i == 0) {
                // Never go below the lowest resolution entry
                resolutionFactor = resTable[i].factor;
            }
            else {
                // Interpolate between the entry greater than the chosen resolution (i) and the entry less than the chosen resolution (i-1)
                resolutionFactor = ((float)(pixels - resTable[i-1].pixels) / (resTable[i].pixels - resTable[i-1].pixels)) * (resTable[i].factor - resTable[i-1].factor) + resTable[i-1].factor;
            }
            break;
        }
        else if (resTable[i].pixels == -1) {
            // Never go above the highest resolution entry
            resolutionFactor = resTable[i-1].factor;
            break;
        }
    }

    defaultBitrate = round(resolutionFactor * frameRateFactor) * 1000;
    _bitrate = MIN(defaultBitrate, 100000);
    [self.bitrateSlider setValue:[self getSliderValueForBitrate:_bitrate] animated:YES];
    
    [self updateBitrateText];
}

- (void) newResolutionChosen {
    BOOL lastSegmentSelected = [self.resolutionSelector selectedSegmentIndex] + 1 == [self.resolutionSelector numberOfSegments];
    if (lastSegmentSelected) {
        [self promptCustomResolutionDialog];
    }
    else {
        [self updateBitrate];
        [self updateResolutionDisplayViewText];
        _lastSelectedResolutionIndex = [self.resolutionSelector selectedSegmentIndex];
    }
}

- (void) promptCustomResolutionDialog {
    UIAlertController *alertController = [UIAlertController alertControllerWithTitle:NINED_TEXT(@"custom_res_enter", @"Enter Custom Resolution") message:nil preferredStyle:UIAlertControllerStyleAlert];

    [alertController addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = NINED_TEXT(@"custom_res_width", @"Video Width");
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
        textField.keyboardType = UIKeyboardTypeNumberPad;
        
        if (self->_resolutionTable[RESOLUTION_TABLE_CUSTOM_INDEX].width == 0) {
            textField.text = @"";
        }
        else {
            textField.text = [NSString stringWithFormat:@"%d", (int) self->_resolutionTable[RESOLUTION_TABLE_CUSTOM_INDEX].width];
        }
    }];

    [alertController addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = NINED_TEXT(@"custom_res_height", @"Video Height");
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
        textField.keyboardType = UIKeyboardTypeNumberPad;
        
        if (self->_resolutionTable[RESOLUTION_TABLE_CUSTOM_INDEX].height == 0) {
            textField.text = @"";
        }
        else {
            textField.text = [NSString stringWithFormat:@"%d", (int) self->_resolutionTable[RESOLUTION_TABLE_CUSTOM_INDEX].height];
        }
    }];

    [alertController addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSArray * textfields = alertController.textFields;
        UITextField *widthField = textfields[0];
        UITextField *heightField = textfields[1];
        
        long width = [widthField.text integerValue];
        long height = [heightField.text integerValue];
        if (width <= 0 || height <= 0) {
            // Restore the previous selection
            [self.resolutionSelector setSelectedSegmentIndex:self->_lastSelectedResolutionIndex];
            return;
        }
        
        // H.264 maximum
        int maxResolutionDimension = 4096;
        if (VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
            // HEVC maximum
            maxResolutionDimension = 8192;
        }
        
        // Cap to maximum valid dimensions
        width = MIN(width, maxResolutionDimension);
        height = MIN(height, maxResolutionDimension);
        
        // Cap to minimum valid dimensions
        width = MAX(width, 256);
        height = MAX(height, 256);

        // Video encoders require even dimensions
        width &= ~1;
        height &= ~1;

        self->_resolutionTable[RESOLUTION_TABLE_CUSTOM_INDEX] = CGSizeMake(width, height);
        [self updateBitrate];
        [self updateResolutionDisplayViewText];
        self->_lastSelectedResolutionIndex = [self.resolutionSelector selectedSegmentIndex];
        
#if TARGET_OS_IOS
        // 9D Mobile: neutral wording, in the device's language
        UIAlertController *alertController = [UIAlertController alertControllerWithTitle:NineDText(@"custom_res_title") message:NineDText(@"custom_res_msg") preferredStyle:UIAlertControllerStyleAlert];
#else
        UIAlertController *alertController = [UIAlertController alertControllerWithTitle:@"Custom Resolution Selected" message: @"Custom resolutions are not officially supported by GeForce Experience, so it will not set your host display resolution. You will need to set it manually while in game.\n\nResolutions that are not supported by your client or host PC may cause streaming errors." preferredStyle:UIAlertControllerStyleAlert];
#endif
        [alertController addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:alertController animated:YES completion:nil];
    }]];

    [alertController addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_cancel", @"Cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
        // Restore the previous selection
        [self.resolutionSelector setSelectedSegmentIndex:self->_lastSelectedResolutionIndex];
    }]];

    [self presentViewController:alertController animated:YES completion:nil];
}

#if !TARGET_OS_IOS
// 9D Mobile: not used on iOS (see viewDidLoad)
- (void)resolutionDisplayViewTapped:(UITapGestureRecognizer *)sender {
    NSURL *url = [NSURL URLWithString:@"https://moonlight-stream.org/custom-resolution"];
    if ([[UIApplication sharedApplication] canOpenURL:url]) {
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}
#endif

- (void) updateResolutionDisplayViewText {
    NSInteger width = [self getChosenStreamWidth];
    NSInteger height = [self getChosenStreamHeight];
    CGFloat viewFrameWidth = self.resolutionDisplayView.frame.size.width;
    CGFloat viewFrameHeight = self.resolutionDisplayView.frame.size.height;
    CGFloat padding = 10;
    CGFloat fontSize = [UIFont smallSystemFontSize];
    
    for (UIView *subview in self.resolutionDisplayView.subviews) {
        [subview removeFromSuperview];
    }
    UILabel *label1 = [[UILabel alloc] init];
    label1.text = NINED_TEXT(@"set_res_display", @"Set PC/Game resolution: ");
    label1.font = [UIFont systemFontOfSize:fontSize];
    [label1 sizeToFit];
    label1.frame = CGRectMake(padding, (viewFrameHeight - label1.frame.size.height) / 2, label1.frame.size.width, label1.frame.size.height);

    UILabel *label2 = [[UILabel alloc] init];
    label2.text = [NSString stringWithFormat:@"%ld x %ld", (long)width, (long)height];
    [label2 sizeToFit];
    label2.frame = CGRectMake(viewFrameWidth - label2.frame.size.width - padding, (viewFrameHeight - label2.frame.size.height) / 2, label2.frame.size.width, label2.frame.size.height);

    [self.resolutionDisplayView addSubview:label1];
    [self.resolutionDisplayView addSubview:label2];
}

- (void) bitrateSliderMoved {
    assert(self.bitrateSlider.value < (sizeof(bitrateTable) / sizeof(*bitrateTable)));
    _bitrate = bitrateTable[(int)self.bitrateSlider.value];
    [self updateBitrateText];
}

- (void) updateBitrateText {
    // Display bitrate in Mbps
    [self.bitrateLabel setText:[NSString stringWithFormat:NINED_TEXT(@"set_bitrate", bitrateFormat), _bitrate / 1000.]];
}

- (NSInteger) getChosenFrameRate {
    switch ([self.framerateSelector selectedSegmentIndex]) {
        case 0:
            return 30;
        case 1:
            return 60;
        case 2:
            return 120;
        default:
            abort();
    }
}

- (uint32_t) getChosenCodecPreference {
    // Auto is always the last segment
    if (self.codecSelector.selectedSegmentIndex == self.codecSelector.numberOfSegments - 1) {
        return CODEC_PREF_AUTO;
    }
    else {
        switch (self.codecSelector.selectedSegmentIndex) {
            case 0:
                return CODEC_PREF_H264;
                
            case 1:
                return CODEC_PREF_HEVC;
                
            case 2:
                return CODEC_PREF_AV1;
                
            default:
                abort();
        }
    }
}

- (NSInteger) getChosenStreamHeight {
    // because the 4k resolution can be removed
    BOOL lastSegmentSelected = [self.resolutionSelector selectedSegmentIndex] + 1 == [self.resolutionSelector numberOfSegments];
    if (lastSegmentSelected) {
        return _resolutionTable[RESOLUTION_TABLE_CUSTOM_INDEX].height;
    }

    return _resolutionTable[[self.resolutionSelector selectedSegmentIndex]].height;
}

- (NSInteger) getChosenStreamWidth {
    // because the 4k resolution can be removed
    BOOL lastSegmentSelected = [self.resolutionSelector selectedSegmentIndex] + 1 == [self.resolutionSelector numberOfSegments];
    if (lastSegmentSelected) {
        return _resolutionTable[RESOLUTION_TABLE_CUSTOM_INDEX].width;
    }

    return _resolutionTable[[self.resolutionSelector selectedSegmentIndex]].width;
}

- (void) saveSettings {
    DataManager* dataMan = [[DataManager alloc] init];
    NSInteger framerate = [self getChosenFrameRate];
    NSInteger height = [self getChosenStreamHeight];
    NSInteger width = [self getChosenStreamWidth];

    // Track whether the user chose a dynamic display-matching mode so it follows
    // whichever display the stream starts on without overwriting width/height
    ResolutionMode resolutionMode = RESOLUTION_MODE_FIXED;
    NSInteger selectedResolution = [self.resolutionSelector selectedSegmentIndex];
    BOOL lastSegmentSelected = selectedResolution + 1 == [self.resolutionSelector numberOfSegments];
    if (!lastSegmentSelected && selectedResolution == RESOLUTION_TABLE_SAFE_AREA_INDEX) {
        resolutionMode = RESOLUTION_MODE_SAFE_AREA;
    }
    else if (!lastSegmentSelected && selectedResolution == RESOLUTION_TABLE_FULL_INDEX) {
        resolutionMode = RESOLUTION_MODE_FULL;
    }

    NSInteger onscreenControls = [self.onscreenControlSelector selectedSegmentIndex];
    BOOL optimizeGames = [self.optimizeSettingsSelector selectedSegmentIndex] == 1;
    BOOL multiController = [self.multiControllerSelector selectedSegmentIndex] == 1;
    BOOL swapABXYButtons = [self.swapABXYButtonsSelector selectedSegmentIndex] == 1;
    BOOL audioOnPC = [self.audioOnPCSelector selectedSegmentIndex] == 1;
    uint32_t preferredCodec = [self getChosenCodecPreference];
    BOOL useFramePacing = [self.framePacingSelector selectedSegmentIndex] == 1;
    BOOL absoluteTouchMode = [self.touchModeSelector selectedSegmentIndex] == 1;
    BOOL statsOverlay = [self.statsOverlaySelector selectedSegmentIndex] == 1;
    BOOL enableHdr = [self.hdrSelector selectedSegmentIndex] == 1;
    uint32_t videoScalingMode = (uint32_t)[self.videoScalingSelector selectedSegmentIndex];
    [dataMan saveSettingsWithBitrate:_bitrate
                           framerate:framerate
                              height:height
                               width:width
                      resolutionMode:resolutionMode
                         audioConfig:2 // Stereo
                    onscreenControls:onscreenControls
                       optimizeGames:optimizeGames
                     multiController:multiController
                     swapABXYButtons:swapABXYButtons
                           audioOnPC:audioOnPC
                      preferredCodec:preferredCodec
                      useFramePacing:useFramePacing
                           enableHdr:enableHdr
                   absoluteTouchMode:absoluteTouchMode
                        statsOverlay:statsOverlay
                    videoScalingMode:videoScalingMode];
#if TARGET_OS_IOS
    if (_nineDKeysSelector != nil) {
        [NineDKeyOverlay setEnabled:[_nineDKeysSelector selectedSegmentIndex] == 1];
    }
    if (_nineDAutoStartSelector != nil) {
        [NineDMobile setBoolSetting:NineDAutoStartKey value:[_nineDAutoStartSelector selectedSegmentIndex] == 1];
    }
    if (_nineDCameraSpeedSelector != nil && [_nineDCameraSpeedSelector selectedSegmentIndex] >= 0) {
        [NineDMobile setCameraSpeed:(NineDCameraSpeed)[_nineDCameraSpeedSelector selectedSegmentIndex]];
    }
    // 9D Mobile: the 9D-only lock cannot be turned off (overwrites an old "off" value)
    [NineDMobile setBoolSetting:NineDOnlyGameKey value:YES];
#endif
}

- (void)didReceiveMemoryWarning {
    [super didReceiveMemoryWarning];
    // Dispose of any resources that can be recreated.
}


#pragma mark - Navigation

- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {
}


@end
