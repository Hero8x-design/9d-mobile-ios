//
//  NineDQrScannerViewController.m
//  Moonlight
//
//  9D Mobile: camera QR scanner (AVCaptureMetadataOutput, QR codes only).
//

#import "NineDQrScannerViewController.h"

#if TARGET_OS_IOS

#import <AVFoundation/AVFoundation.h>
#import "NineDKeyDefaults.h"

@interface NineDQrScannerViewController () <AVCaptureMetadataOutputObjectsDelegate>
- (void)sessionInterrupted:(NSNotification *)note;
- (void)sessionInterruptionEnded:(NSNotification *)note;
@end

@implementation NineDQrScannerViewController {
    NineDQrScanCompletion _completion;
    AVCaptureSession *_session;
    AVCaptureVideoPreviewLayer *_previewLayer;
    dispatch_queue_t _sessionQueue;
    UILabel *_promptLabel;
    UIButton *_closeButton;
    BOOL _finished;
}

#pragma mark - Permission

+ (void)showAlertFrom:(UIViewController *)presenter message:(NSString *)message openSettings:(BOOL)openSettings {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NineDText(@"qr_title")
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    if (openSettings) {
        [alert addAction:[UIAlertAction actionWithTitle:NineDText(@"qr_open_settings")
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            NSURL *url = [NSURL URLWithString:UIApplicationOpenSettingsURLString];
            if (url != nil) {
                [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
            }
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:NineDText(@"qr_close")
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [presenter presentViewController:alert animated:YES completion:nil];
}

+ (void)presentScannerFrom:(UIViewController *)presenter completion:(NineDQrScanCompletion)completion {
    if ([AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo] == nil) {
        [self showAlertFrom:presenter message:NineDText(@"qr_no_camera") openSettings:NO];
        return;
    }
    NineDQrScannerViewController *scanner = [[NineDQrScannerViewController alloc] initWithCompletion:completion];
    [presenter presentViewController:scanner animated:YES completion:nil];
}

+ (void)presentFrom:(UIViewController *)presenter completion:(NineDQrScanCompletion)completion {
    AVAuthorizationStatus status = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeVideo];
    switch (status) {
        case AVAuthorizationStatusAuthorized:
            [self presentScannerFrom:presenter completion:completion];
            break;

        case AVAuthorizationStatusNotDetermined: {
            __weak UIViewController *weakPresenter = presenter;
            [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL granted) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    UIViewController *strongPresenter = weakPresenter;
                    if (strongPresenter == nil || strongPresenter.view.window == nil) {
                        return;
                    }
                    if (granted) {
                        [self presentScannerFrom:strongPresenter completion:completion];
                    }
                    else {
                        [self showAlertFrom:strongPresenter message:NineDText(@"qr_camera_denied") openSettings:YES];
                    }
                });
            }];
            break;
        }

        default:
            // Denied or restricted
            [self showAlertFrom:presenter message:NineDText(@"qr_camera_denied") openSettings:YES];
            break;
    }
}

#pragma mark - Lifecycle

- (instancetype)initWithCompletion:(NineDQrScanCompletion)completion {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _completion = [completion copy];
        _sessionQueue = dispatch_queue_create("9D.online.mobile.qrscanner", DISPATCH_QUEUE_SERIAL);
        self.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    return self;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor blackColor];

    _session = [[AVCaptureSession alloc] init];
    AVCaptureDevice *device = [AVCaptureDevice defaultDeviceWithMediaType:AVMediaTypeVideo];
    NSError *error = nil;
    AVCaptureDeviceInput *input = device != nil ? [AVCaptureDeviceInput deviceInputWithDevice:device error:&error] : nil;
    if (input != nil && [_session canAddInput:input]) {
        [_session addInput:input];

        AVCaptureMetadataOutput *output = [[AVCaptureMetadataOutput alloc] init];
        if ([_session canAddOutput:output]) {
            [_session addOutput:output];
            // The types can only be set once the output is in the session
            if ([output.availableMetadataObjectTypes containsObject:AVMetadataObjectTypeQRCode]) {
                output.metadataObjectTypes = @[AVMetadataObjectTypeQRCode];
            }
            [output setMetadataObjectsDelegate:self queue:dispatch_get_main_queue()];
        }
    }
    else {
        Log(LOG_W, @"9D QR: no camera input: %@", error);
    }
    // iPad: keep the camera when other apps share the screen (Stage Manager, windows,
    // Slide Over), where the system allows it. Otherwise the session is interrupted and
    // the prompt says why (sessionInterrupted:).
    if (@available(iOS 16.0, *)) {
        if (_session.isMultitaskingCameraAccessSupported) {
            // Never let a refused setting (older systems wanted an entitlement) stop the scanner
            @try {
                _session.multitaskingCameraAccessEnabled = YES;
            }
            @catch (NSException *exception) {
                Log(LOG_W, @"9D QR: multitasking camera access not allowed: %@", exception.reason);
            }
        }
    }
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(sessionInterrupted:)
                                                 name:AVCaptureSessionWasInterruptedNotification
                                               object:_session];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(sessionInterruptionEnded:)
                                                 name:AVCaptureSessionInterruptionEndedNotification
                                               object:_session];

    _previewLayer = [AVCaptureVideoPreviewLayer layerWithSession:_session];
    _previewLayer.videoGravity = AVLayerVideoGravityResizeAspectFill;
    _previewLayer.frame = self.view.bounds;
    [self.view.layer addSublayer:_previewLayer];

    _promptLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _promptLabel.text = NineDText(@"qr_scan_prompt");
    _promptLabel.textColor = NineDColor(NINED_RGB_TEXT, 1.0);
    _promptLabel.backgroundColor = NineDColor(NINED_RGB_BG, 0.75);
    _promptLabel.textAlignment = NSTextAlignmentCenter;
    _promptLabel.numberOfLines = 0;
    _promptLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    _promptLabel.layer.cornerRadius = 10;
    _promptLabel.clipsToBounds = YES;
    [self.view addSubview:_promptLabel];

    _closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [_closeButton setTitle:NineDText(@"qr_close") forState:UIControlStateNormal];
    [_closeButton setTitleColor:NineDColor(NINED_RGB_TEXT, 1.0) forState:UIControlStateNormal];
    _closeButton.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    _closeButton.backgroundColor = NineDColor(NINED_RGB_RED, 0.9);
    _closeButton.layer.cornerRadius = 10;
    _closeButton.layer.borderWidth = 1;
    _closeButton.layer.borderColor = NineDColor(NINED_RGB_GOLD, 1.0).CGColor;
    [_closeButton addTarget:self action:@selector(closeTapped:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_closeButton];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];

    CGRect bounds = self.view.bounds;
    UIEdgeInsets safe = self.view.safeAreaInsets;
    _previewLayer.frame = bounds;
    [self updatePreviewRotation];

    CGFloat maxWidth = MIN(bounds.size.width - safe.left - safe.right - 32, 560);
    CGSize promptSize = [_promptLabel sizeThatFits:CGSizeMake(maxWidth - 24, CGFLOAT_MAX)];
    CGFloat promptWidth = MIN(ceil(promptSize.width) + 24, maxWidth);
    _promptLabel.frame = CGRectMake((bounds.size.width - promptWidth) / 2,
                                    safe.top + 16,
                                    promptWidth,
                                    ceil(promptSize.height) + 16);

    CGFloat buttonWidth = 140, buttonHeight = 44;
    _closeButton.frame = CGRectMake((bounds.size.width - buttonWidth) / 2,
                                    bounds.size.height - safe.bottom - buttonHeight - 16,
                                    buttonWidth,
                                    buttonHeight);
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

// Turning the iPad over (landscape left <-> right) keeps the same size, so there may be no
// layout pass: turn the camera picture with the interface here too
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    __weak NineDQrScannerViewController *weakSelf = self;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [weakSelf updatePreviewRotation];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [weakSelf updatePreviewRotation];
    }];
}

// Posted on the session's queue: the camera stopped (on an iPad, often because other
// apps share the screen)
- (void)sessionInterrupted:(NSNotification *)note {
    NSNumber *reason = note.userInfo[AVCaptureSessionInterruptionReasonKey];
    BOOL multitasking = [reason isKindOfClass:[NSNumber class]] &&
        reason.integerValue == AVCaptureSessionInterruptionReasonVideoDeviceNotAvailableWithMultipleForegroundApps;
    Log(LOG_W, @"9D QR: camera interrupted (reason %@)", reason);
    if (!multitasking) {
        return;
    }
    __weak NineDQrScannerViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf showPrompt:NineDText(@"qr_camera_multitask")];
    });
}

- (void)sessionInterruptionEnded:(NSNotification *)note {
    Log(LOG_I, @"9D QR: camera back");
    __weak NineDQrScannerViewController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf showPrompt:NineDText(@"qr_scan_prompt")];
    });
}

- (void)showPrompt:(NSString *)text {
    if (_promptLabel == nil || [_promptLabel.text isEqualToString:text]) {
        return;
    }
    _promptLabel.text = text;
    [self.view setNeedsLayout];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    AVCaptureSession *session = _session;
    dispatch_async(_sessionQueue, ^{
        if (!session.isRunning) {
            [session startRunning];
        }
    });
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self stopSession];
}

- (void)stopSession {
    AVCaptureSession *session = _session;
    dispatch_async(_sessionQueue, ^{
        if (session.isRunning) {
            [session stopRunning];
        }
    });
}

// Keep the camera picture upright for the current (landscape) orientation
- (void)updatePreviewRotation {
    AVCaptureConnection *connection = _previewLayer.connection;
    UIWindowScene *scene = self.view.window.windowScene;
    if (connection == nil || scene == nil) {
        return;
    }

    UIInterfaceOrientation orientation;
    if (@available(iOS 16.0, *)) {
        orientation = scene.effectiveGeometry.interfaceOrientation;
    }
    else {
        orientation = scene.interfaceOrientation;
    }

    CGFloat angle;
    AVCaptureVideoOrientation videoOrientation;
    switch (orientation) {
        case UIInterfaceOrientationLandscapeLeft:
            angle = 180;
            videoOrientation = AVCaptureVideoOrientationLandscapeLeft;
            break;
        case UIInterfaceOrientationPortrait:
            angle = 90;
            videoOrientation = AVCaptureVideoOrientationPortrait;
            break;
        case UIInterfaceOrientationPortraitUpsideDown:
            angle = 270;
            videoOrientation = AVCaptureVideoOrientationPortraitUpsideDown;
            break;
        case UIInterfaceOrientationLandscapeRight:
        default:
            angle = 0;
            videoOrientation = AVCaptureVideoOrientationLandscapeRight;
            break;
    }

    if (@available(iOS 17.0, *)) {
        if ([connection isVideoRotationAngleSupported:angle]) {
            connection.videoRotationAngle = angle;
        }
    }
    else {
        if (connection.isVideoOrientationSupported) {
            connection.videoOrientation = videoOrientation;
        }
    }
}

#pragma mark - Result

- (void)closeTapped:(id)sender {
    [self finishWithText:nil];
}

- (void)finishWithText:(NSString *)text {
    if (_finished) {
        return;
    }
    _finished = YES;
    [self stopSession];

    NineDQrScanCompletion completion = _completion;
    _completion = nil;
    UIViewController *presenter = self.presentingViewController;
    void (^done)(void) = ^{
        if (completion != nil) {
            completion(text);
        }
    };
    if (presenter != nil) {
        [presenter dismissViewControllerAnimated:YES completion:done];
    }
    else {
        done();
    }
}

- (void)captureOutput:(AVCaptureOutput *)output
didOutputMetadataObjects:(NSArray<__kindof AVMetadataObject *> *)metadataObjects
       fromConnection:(AVCaptureConnection *)connection {
    if (_finished) {
        return;
    }
    for (AVMetadataObject *object in metadataObjects) {
        if (![object isKindOfClass:[AVMetadataMachineReadableCodeObject class]]) {
            continue;
        }
        if (![object.type isEqualToString:AVMetadataObjectTypeQRCode]) {
            continue;
        }
        NSString *text = ((AVMetadataMachineReadableCodeObject *)object).stringValue;
        if (text.length > 0) {
            Log(LOG_I, @"9D QR: code scanned");
            [self finishWithText:text];
            return;
        }
    }
}

@end

#endif
