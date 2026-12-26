//
//  NineDLinkViewController.m
//  Moonlight
//
//  9D Remote P0 test screen "NineLink P0" (see NineDLinkViewController.h).
//  Plain UIKit with Auto Layout, one column in a scroll view (like NineDAboutViewController).
//
//  The login URL is shown only here, only while the state is NeedsLogin, and is never
//  logged or stored. iOS has no FLAG_SECURE, so the link and its QR code are hidden
//  while the app is inactive (app switcher snapshot) and while the screen is captured
//  (screen recording, ReplayKit broadcast, mirroring or AirPlay: scene capture state /
//  UIScreen.isCaptured, re-checked on change and on every status poll).
//

#import "NineDLinkViewController.h"

#if TARGET_OS_IOS && defined(NINELINK_P0)

#import <CoreImage/CoreImage.h>
#import <SafariServices/SafariServices.h>

#import "NineDLink.h"
#import "NineDKeyDefaults.h"
#import "NineDMobile.h"

static const NSTimeInterval NINED_LINK_STATUS_PERIOD = 1.0;
static const NSTimeInterval NINED_LINK_PATH_PERIOD = 4.0;
static const CGFloat NINED_LINK_MAX_WIDTH = 600;
static const CGFloat NINED_LINK_MARGIN = 20;
static const CGFloat NINED_LINK_BUTTON_HEIGHT = 44;
static const CGFloat NINED_LINK_QR_SIZE = 220;

static NSString *NLText(NSString *key) {
    return [NineDLink text:key];
}

@implementation NineDLinkViewController {
    UILabel *_stateLabel;
    UILabel *_accountLabel;
    UILabel *_buildLabel;
    UILabel *_proxyLabel;
    UILabel *_pathLabel;
    UILabel *_peersEmptyLabel;
    UIButton *_startButton;
    UIButton *_stopButton;
    UIButton *_loginButton;
    UIButton *_logoutButton;
    UIButton *_stopProxyButton;
    UIStackView *_authBox;
    UILabel *_capturedLabel;
    UITextView *_authUrlView;
    UIImageView *_qrView;
    UIStackView *_peersBox;
    UITextField *_portField;

    NSTimer *_statusTimer;
    NSTimer *_pathTimer;
    NSArray<NSString *> *_peerIps;   // index = peer button tag

    NSString *_authUrl;              // current login URL ("" when none)
    NSString *_qrForUrl;
    NSString *_lastPeersJson;
    NSString *_lastState;
    BOOL _busy;
    BOOL _statusInFlight;
    BOOL _pathInFlight;
    BOOL _appInactive;
    __weak SFSafariViewController *_safari;
}

+ (void)presentFrom:(UIViewController *)presenter {
    if (presenter == nil) {
        return;
    }
    while (presenter.presentedViewController != nil && !presenter.presentedViewController.isBeingDismissed) {
        presenter = presenter.presentedViewController;
    }
    NineDLinkViewController *vc = [[NineDLinkViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.modalPresentationStyle = NineDIsPad() ? UIModalPresentationFormSheet : UIModalPresentationOverFullScreen;
    [presenter presentViewController:nav animated:YES completion:nil];
}

// ---- lifecycle ----

- (void)viewDidLoad {
    [super viewDidLoad];
    _authUrl = @"";
    _lastState = @"";
    _peerIps = @[];

    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.title = NLText(@"title");
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:NLText(@"close")
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(closeTapped)];
    [self buildUi];
    [self refreshProxyUi];

    __weak NineDLinkViewController *weakSelf = self;
    [NineDLink fetchBuildInfo:^(NSString *json) {
        [weakSelf showBuildInfo:json];
    }];

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appWillResignActive)
                                                 name:UIApplicationWillResignActiveNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(appDidBecomeActive)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];
    // Screen recording / mirroring / AirPlay started or stopped
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(updateAuthVisibility)
                                                 name:UIScreenCapturedDidChangeNotification
                                               object:nil];
#pragma clang diagnostic pop
    if (@available(iOS 17.0, *)) {
        [self registerForTraitChanges:@[UITraitSceneCaptureState.class] withAction:@selector(updateAuthVisibility)];
    }
}

- (void)dealloc {
    [_statusTimer invalidate];
    [_pathTimer invalidate];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Also called again when Safari or the Logs view closes: never two timers
    [_statusTimer invalidate];
    [_pathTimer invalidate];
    __weak NineDLinkViewController *weakSelf = self;
    _statusTimer = [NSTimer scheduledTimerWithTimeInterval:NINED_LINK_STATUS_PERIOD repeats:YES block:^(NSTimer *timer) {
        [weakSelf pollStatus];
    }];
    _pathTimer = [NSTimer scheduledTimerWithTimeInterval:NINED_LINK_PATH_PERIOD repeats:YES block:^(NSTimer *timer) {
        [weakSelf pollPath];
    }];
    [self pollStatus];
    [self pollPath];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // Safari (login) covers this screen without stopping the polling: only a real close
    // stops it
    if (self.isBeingDismissed || self.navigationController.isBeingDismissed || self.isMovingFromParentViewController) {
        [_statusTimer invalidate];
        [_pathTimer invalidate];
        _statusTimer = nil;
        _pathTimer = nil;
    }
}

- (void)appWillResignActive {
    _appInactive = YES;
    [self updateAuthVisibility]; // keep the login link / QR out of the app switcher snapshot
}

- (void)appDidBecomeActive {
    _appInactive = NO;
    [self updateAuthVisibility];
    [self pollStatus];
}

// YES while the screen is recorded (also by ReplayKit/Control Center), mirrored or
// AirPlayed: anything shown could then be seen or scanned by someone else.
- (BOOL)isScreenCaptured {
    if (@available(iOS 17.0, *)) {
        UIWindowScene *scene = self.view.window.windowScene;
        UITraitCollection *traits = scene != nil ? scene.traitCollection : self.traitCollection;
        if (traits.sceneCaptureState == UISceneCaptureStateActive) {
            return YES;
        }
    }
    // Deprecated in iOS 18 in favour of sceneCaptureState but still reported: checked too
    // in case the scene trait is unspecified
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    UIScreen *screen = self.view.window.windowScene.screen ?: [UIScreen mainScreen];
    BOOL captured = screen.isCaptured;
#pragma clang diagnostic pop
    return captured;
}

// The single place that decides whether the login link / QR is visible
- (void)updateAuthVisibility {
    if (_authBox == nil) {
        return;
    }
    BOOL wanted = _authUrl.length > 0 && !_appInactive;
    BOOL captured = wanted && [self isScreenCaptured];
    _authBox.hidden = !wanted || captured;
    _capturedLabel.hidden = !captured;
    _qrView.hidden = (_qrView.image == nil);
}

- (void)closeTapped {
    [_statusTimer invalidate];
    [_pathTimer invalidate];
    _statusTimer = nil;
    _pathTimer = nil;
    [self dismissViewControllerAnimated:YES completion:nil];
}

// ---- polling ----

- (void)pollStatus {
    if (_statusInFlight) {
        return; // the serial queue is still busy (e.g. a 3 s status or a logout)
    }
    _statusInFlight = YES;
    __weak NineDLinkViewController *weakSelf = self;
    [NineDLink fetchStatus:^(NineDLinkStatus *status) {
        NineDLinkViewController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        strongSelf->_statusInFlight = NO;
        [strongSelf showStatus:status];
    }];
}

- (void)pollPath {
    if (_pathInFlight) {
        return;
    }
    if (![NineDLink isProxyRunning]) {
        _pathLabel.hidden = YES;
        return;
    }
    _pathInFlight = YES;
    __weak NineDLinkViewController *weakSelf = self;
    [NineDLink fetchPathInfo:^(NSString *json) {
        NineDLinkViewController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        strongSelf->_pathInFlight = NO;
        [strongSelf showPath:json];
    }];
}

// ---- UI updates (main thread) ----

- (void)showStatus:(NineDLinkStatus *)status {
    NSString *state = status.state ?: @"";
    _lastState = state;
    _stateLabel.text = [NSString stringWithFormat:NLText(@"state"), [self describeState:state], state];
    [self updateButtons];

    // Login link: only while NeedsLogin, cleared as soon as the state moves on
    [self showAuthUrl:status.authURL ?: @""];
    // Capture can start without a notification reaching us (e.g. while Safari covers
    // this screen): re-check every poll
    [self updateAuthVisibility];

    _accountLabel.text = [NSString stringWithFormat:NLText(@"account"), [self describeSelf:status.selfJson]];

    NSString *peers = status.peersJson ?: @"[]";
    if (![peers isEqualToString:_lastPeersJson]) {
        _lastPeersJson = peers;
        [self showPeers:peers];
    }
    [self refreshProxyUi];

    // Login done: close the Safari view by itself (Tailscale's page does not return to the app)
    if ([state isEqualToString:@"Running"] && _safari != nil && _safari.presentingViewController != nil) {
        [_safari dismissViewControllerAnimated:YES completion:nil];
    }
}

- (void)updateButtons {
    BOOL notStarted = _lastState.length == 0 || [_lastState isEqualToString:@"NotStarted"] || [_lastState isEqualToString:@"StartFailed"];
    // StartFailed: Start builds a new node (Go closes the failed one); Log out wipes a
    // state that keeps failing (e.g. corrupt) even though control cannot be told
    _startButton.enabled = !_busy && notStarted;
    _stopButton.enabled = !_busy && !notStarted;
    _logoutButton.enabled = !_busy && ([_lastState isEqualToString:@"Running"] || [_lastState isEqualToString:@"StartFailed"]);
    _loginButton.enabled = !_busy && _authUrl.length > 0;
    _stopProxyButton.enabled = !_busy && [NineDLink isProxyRunning];
}

- (void)showAuthUrl:(NSString *)url {
    if ([url isEqualToString:_authUrl]) {
        return;
    }
    _authUrl = url;
    BOOL show = url.length > 0;
    _authUrlView.text = show ? url : @"";
    if (show) {
        if (![url isEqualToString:_qrForUrl]) {
            _qrForUrl = url;
            _qrView.image = [self qrImageFor:url size:NINED_LINK_QR_SIZE];
        }
    }
    else {
        _qrForUrl = nil;
        _qrView.image = nil;
    }
    [self updateAuthVisibility];
    [self updateButtons];
}

- (NSString *)describeState:(NSString *)state {
    if ([state isEqualToString:@"NotStarted"]) return NLText(@"st_not_started");
    if ([state isEqualToString:@"Initializing"] || [state isEqualToString:@"NoState"] || [state isEqualToString:@"Starting"]) return NLText(@"st_starting");
    if ([state isEqualToString:@"NeedsLogin"]) return NLText(@"st_needs_login");
    if ([state isEqualToString:@"NeedsMachineAuth"]) return NLText(@"st_machine_auth");
    if ([state isEqualToString:@"Stopped"]) return NLText(@"st_stopped");
    if ([state isEqualToString:@"Running"]) return NLText(@"st_running");
    if ([state isEqualToString:@"StartFailed"]) return NLText(@"st_failed");
    return NLText(@"st_unknown");
}

static id NineDJson(NSString *json) {
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (data == nil) {
        return nil;
    }
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
}

static NSString *NineDString(id value) {
    return [value isKindOfClass:[NSString class]] ? (NSString *)value : @"";
}

- (NSString *)describeSelf:(NSString *)selfJson {
    NSDictionary *o = NineDJson(selfJson);
    if (![o isKindOfClass:[NSDictionary class]]) {
        return NLText(@"account_none");
    }
    NSString *login = NineDString(o[@"loginName"]);
    if (login.length == 0) {
        return NLText(@"account_none");
    }
    NSMutableString *s = [NSMutableString stringWithString:login];
    NSString *tailnet = NineDString(o[@"tailnet"]);
    if (tailnet.length > 0) {
        [s appendFormat:@"\n%@", [NSString stringWithFormat:NLText(@"tailnet"), tailnet]];
    }
    NSArray *ips = [o[@"ips"] isKindOfClass:[NSArray class]] ? o[@"ips"] : nil;
    if (ips.count > 0) {
        [s appendFormat:@"\n%@", [NSString stringWithFormat:NLText(@"self_ip"), [ips componentsJoinedByString:@", "]]];
    }
    NSString *host = NineDString(o[@"hostName"]);
    if (host.length > 0) {
        [s appendFormat:@"\n%@", [NSString stringWithFormat:NLText(@"self_host"), host]];
    }
    NSString *expiry = NineDString(o[@"keyExpiry"]);
    if (expiry.length > 0) {
        [s appendFormat:@"\n%@", [NSString stringWithFormat:NLText(@"key_expiry"), expiry]];
    }
    return s;
}

static NSString *NineDFirstIPv4(NSArray *ips) {
    for (id ip in ips) {
        NSString *s = NineDString(ip);
        if ([s containsString:@"."] && ![s containsString:@":"]) {
            return s;
        }
    }
    return nil;
}

- (void)showPeers:(NSString *)peersJson {
    for (UIView *v in [_peersBox.arrangedSubviews copy]) {
        [_peersBox removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    NSMutableArray<NSString *> *ips = [NSMutableArray array];
    NSArray *peers = NineDJson(peersJson);
    if ([peers isKindOfClass:[NSArray class]]) {
        for (NSDictionary *p in peers) {
            if (![p isKindOfClass:[NSDictionary class]]) {
                continue;
            }
            NSString *ip4 = NineDFirstIPv4([p[@"ips"] isKindOfClass:[NSArray class]] ? p[@"ips"] : nil);
            if (ip4 == nil) {
                continue;
            }
            NSString *name = NineDString(p[@"hostName"]);
            NSString *os = NineDString(p[@"os"]);
            BOOL online = [p[@"online"] respondsToSelector:@selector(boolValue)] && [p[@"online"] boolValue];
            NSMutableString *label = [NSMutableString stringWithString:name.length > 0 ? name : @"?"];
            if (os.length > 0) {
                [label appendFormat:@" (%@)", os];
            }
            [label appendFormat:@"\n%@ - %@", ip4, NLText(online ? @"online" : @"offline")];
            if ([p[@"expired"] respondsToSelector:@selector(boolValue)] && [p[@"expired"] boolValue]) {
                [label appendFormat:@" - %@", NLText(@"key_expired")];
            }
            if ([p[@"sharee"] respondsToSelector:@selector(boolValue)] && [p[@"sharee"] boolValue]) {
                [label appendFormat:@" - %@", NLText(@"shared")];
            }
            UIButton *b = [self buttonWithTitle:label action:@selector(peerTapped:)];
            b.tag = (NSInteger)ips.count;
            b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
            b.titleLabel.numberOfLines = 0;
            b.titleLabel.textAlignment = NSTextAlignmentLeft;
            b.titleLabel.font = [UIFont systemFontOfSize:16];
            b.contentEdgeInsets = UIEdgeInsetsMake(8, 12, 8, 12);
            [_peersBox addArrangedSubview:b];
            [ips addObject:ip4];
        }
    }
    _peerIps = ips;
    _peersEmptyLabel.hidden = ips.count > 0;
}

- (void)refreshProxyUi {
    NSString *peer = [NineDLink proxyPeerIp];
    if (peer != nil) {
        _proxyLabel.text = [NSString stringWithFormat:NLText(@"proxy_on"), NineDLinkListenIP, peer, (unsigned int)[NineDLink proxyBasePort]];
    }
    else {
        NSString *error = [NineDLink lastProxyError];
        _proxyLabel.text = error.length > 0 ? [NSString stringWithFormat:NLText(@"proxy_lost"), error] : NLText(@"proxy_off");
        _pathLabel.hidden = YES;
    }
    _stopProxyButton.enabled = !_busy && peer != nil;
}

- (void)showPath:(NSString *)json {
    if (json == nil || ![NineDLink isProxyRunning]) {
        _pathLabel.hidden = YES;
        return;
    }
    NSDictionary *o = NineDJson(json);
    NSString *text;
    if ([o isKindOfClass:[NSDictionary class]]) {
        double ms = [o[@"latencyMs"] respondsToSelector:@selector(doubleValue)] ? [o[@"latencyMs"] doubleValue] : -1;
        NSString *latency = ms >= 0 ? [NSString stringWithFormat:@"%.0f", ms] : @"?";
        NSString *error = NineDString(o[@"error"]);
        NSString *derp = NineDString(o[@"derpRegion"]);
        if ([o[@"direct"] respondsToSelector:@selector(boolValue)] && [o[@"direct"] boolValue]) {
            text = [NSString stringWithFormat:NLText(@"path_direct"), NineDString(o[@"endpoint"]), latency];
        }
        else if (derp.length > 0) {
            text = [NSString stringWithFormat:NLText(@"path_relay"), derp, latency];
        }
        else {
            text = [NSString stringWithFormat:NLText(@"path_unknown"), error.length > 0 ? error : @"-"];
        }
        if (error.length > 0 && ms < 0 && ![text containsString:error]) {
            text = [text stringByAppendingFormat:@" (%@)", error];
        }
    }
    else {
        text = [NSString stringWithFormat:NLText(@"path_unknown"), @"-"];
    }
    _pathLabel.text = text;
    _pathLabel.hidden = NO;
}

- (void)showBuildInfo:(NSString *)json {
    NSDictionary *o = NineDJson(json);
    if (![o isKindOfClass:[NSDictionary class]]) {
        _buildLabel.text = @"";
        return;
    }
    BOOL logtail = ![o[@"logtailCompiledIn"] respondsToSelector:@selector(boolValue)] || [o[@"logtailCompiledIn"] boolValue];
    _buildLabel.text = [NSString stringWithFormat:NLText(@"build"), NineDString(o[@"tailscaleVersion"]), logtail ? @"true" : @"false"];
}

// ---- actions ----

- (void)setBusy:(BOOL)busy {
    _busy = busy;
    [self updateButtons];
    [self refreshProxyUi];
}

- (NineDLinkResult)reportResult {
    __weak NineDLinkViewController *weakSelf = self;
    return ^(NSString *error) {
        NineDLinkViewController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        [strongSelf setBusy:NO];
        strongSelf->_lastPeersJson = nil; // redraw
        if (error != nil) {
            [NineDMobile showToast:[NSString stringWithFormat:NLText(@"error"), error]];
        }
        [strongSelf pollStatus];
    };
}

- (void)startTapped {
    [self setBusy:YES];
    [NineDLink startWithResult:[self reportResult]];
}

- (void)stopTapped {
    [self setBusy:YES];
    [NineDLink stopWithResult:[self reportResult]];
}

- (void)logoutTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NLText(@"logout")
                                                                   message:NLText(@"logout_confirm")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NLText(@"cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak NineDLinkViewController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:NLText(@"logout") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NineDLinkViewController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        [strongSelf setBusy:YES];
        [NineDLink logoutWithResult:[strongSelf reportResult]];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)loginTapped {
    NSString *url = _authUrl;
    if (![url hasPrefix:@"https://"]) {
        return;
    }
    NSURL *u = [NSURL URLWithString:url];
    if (u == nil) {
        return;
    }
    // System Safari view (Google refuses logins in a web view; this is not one). It shares
    // Safari's cookies, so a login already done in Safari is reused. Closed automatically
    // when the node turns Running.
    SFSafariViewController *safari = [[SFSafariViewController alloc] initWithURL:u];
    safari.dismissButtonStyle = SFSafariViewControllerDismissButtonStyleDone;
    _safari = safari;
    [self presentViewController:safari animated:YES completion:nil];
}

- (void)peerTapped:(UIButton *)sender {
    [_portField resignFirstResponder];
    if (sender.tag < 0 || sender.tag >= (NSInteger)_peerIps.count) {
        return;
    }
    NSString *ip = _peerIps[(NSUInteger)sender.tag];
    NSInteger port = [[_portField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]] integerValue];
    // HTTPS is port - 5 and RTSP port + 21: all must stay in range
    if (port < 6 || port > 65535 - 21) {
        [NineDMobile showToast:NLText(@"bad_port")];
        return;
    }
    [self setBusy:YES];
    [NineDLink startProxyToPeer:ip basePort:(unsigned short)port result:[self reportResult]];
}

- (void)stopProxyTapped {
    [self setBusy:YES];
    [NineDLink stopProxyWithResult:[self reportResult]];
}

- (void)logsTapped {
    __weak NineDLinkViewController *weakSelf = self;
    [NineDLink fetchLogs:^(NSString *logs) {
        NineDLinkViewController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        UIViewController *vc = [[UIViewController alloc] init];
        vc.title = NLText(@"logs");
        vc.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        UITextView *tv = [[UITextView alloc] init];
        tv.editable = NO;
        tv.selectable = YES;
        tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
        tv.text = logs.length > 0 ? logs : @"-";
        tv.backgroundColor = [UIColor systemBackgroundColor];
        vc.view = tv;
        vc.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                             target:strongSelf
                                                                                             action:@selector(closeLogs)];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        [strongSelf presentViewController:nav animated:YES completion:^{
            // Newest lines are at the end
            if (tv.text.length > 0) {
                [tv scrollRangeToVisible:NSMakeRange(tv.text.length - 1, 1)];
            }
        }];
    }];
}

- (void)closeLogs {
    [self dismissViewControllerAnimated:YES completion:nil];
}

// ---- layout ----

- (void)buildUi {
    UIScrollView *scrollView = [[UIScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.view addSubview:scrollView];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 10;
    [scrollView addSubview:stack];

    [stack addArrangedSubview:[self labelWithText:NLText(@"p0_note") size:13 color:[UIColor secondaryLabelColor]]];

    _stateLabel = [self labelWithText:@"" size:16 color:[UIColor labelColor]];
    [stack addArrangedSubview:_stateLabel];

    UIStackView *row = [[UIStackView alloc] init];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.distribution = UIStackViewDistributionFillEqually;
    row.spacing = 10;
    _startButton = [self buttonWithTitle:NLText(@"start") action:@selector(startTapped)];
    _stopButton = [self buttonWithTitle:NLText(@"stop") action:@selector(stopTapped)];
    [row addArrangedSubview:_startButton];
    [row addArrangedSubview:_stopButton];
    [stack addArrangedSubview:row];

    // Login
    _loginButton = [self buttonWithTitle:NLText(@"login") action:@selector(loginTapped)];
    _loginButton.enabled = NO;
    [stack addArrangedSubview:_loginButton];

    _authBox = [[UIStackView alloc] init];
    _authBox.axis = UILayoutConstraintAxisVertical;
    _authBox.alignment = UIStackViewAlignmentFill;
    _authBox.spacing = 8;
    _authBox.hidden = YES;
    [_authBox addArrangedSubview:[self labelWithText:NLText(@"login_hint") size:14 color:[UIColor labelColor]]];
    _authUrlView = [[UITextView alloc] init];
    _authUrlView.editable = NO;
    _authUrlView.selectable = YES; // can be copied to finish the login on another device
    _authUrlView.scrollEnabled = NO;
    _authUrlView.dataDetectorTypes = UIDataDetectorTypeNone;
    _authUrlView.font = [UIFont systemFontOfSize:14];
    _authUrlView.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    _authUrlView.layer.cornerRadius = 8;
    [_authBox addArrangedSubview:_authUrlView];
    _qrView = [[UIImageView alloc] init];
    _qrView.contentMode = UIViewContentModeScaleAspectFit;
    _qrView.layer.magnificationFilter = kCAFilterNearest;
    [_qrView.heightAnchor constraintEqualToConstant:NINED_LINK_QR_SIZE].active = YES;
    [_authBox addArrangedSubview:_qrView];
    [_authBox addArrangedSubview:[self labelWithText:NLText(@"login_warning") size:13 color:[UIColor systemOrangeColor]]];
    [stack addArrangedSubview:_authBox];
    [stack setCustomSpacing:16 afterView:_authBox];

    // Shown instead of the link / QR while the screen is recorded or mirrored
    _capturedLabel = [self labelWithText:NLText(@"login_captured") size:14 color:[UIColor systemOrangeColor]];
    _capturedLabel.hidden = YES;
    [stack addArrangedSubview:_capturedLabel];
    [stack setCustomSpacing:16 afterView:_capturedLabel];

    _accountLabel = [self labelWithText:@"" size:15 color:[UIColor labelColor]];
    [stack addArrangedSubview:_accountLabel];

    _logoutButton = [self buttonWithTitle:NLText(@"logout") action:@selector(logoutTapped)];
    _logoutButton.enabled = NO;
    [stack addArrangedSubview:_logoutButton];

    // Peers + tunnel
    UILabel *peersTitle = [self labelWithText:NLText(@"peers") size:16 color:[UIColor labelColor]];
    peersTitle.font = [UIFont boldSystemFontOfSize:16];
    [stack setCustomSpacing:20 afterView:_logoutButton];
    [stack addArrangedSubview:peersTitle];

    UIStackView *portRow = [[UIStackView alloc] init];
    portRow.axis = UILayoutConstraintAxisHorizontal;
    portRow.spacing = 8;
    portRow.alignment = UIStackViewAlignmentCenter;
    UILabel *portLabel = [self labelWithText:NLText(@"base_port") size:14 color:[UIColor labelColor]];
    [portLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [portRow addArrangedSubview:portLabel];
    _portField = [[UITextField alloc] init];
    _portField.keyboardType = UIKeyboardTypeNumberPad;
    _portField.borderStyle = UITextBorderStyleRoundedRect;
    _portField.text = [NSString stringWithFormat:@"%u", (unsigned int)NineDLinkDefaultBasePort];
    [_portField.widthAnchor constraintEqualToConstant:100].active = YES;
    [portRow addArrangedSubview:_portField];
    [portRow addArrangedSubview:[[UIView alloc] init]]; // filler
    [stack addArrangedSubview:portRow];

    _peersEmptyLabel = [self labelWithText:NLText(@"peers_none") size:14 color:[UIColor secondaryLabelColor]];
    [stack addArrangedSubview:_peersEmptyLabel];
    _peersBox = [[UIStackView alloc] init];
    _peersBox.axis = UILayoutConstraintAxisVertical;
    _peersBox.spacing = 8;
    [stack addArrangedSubview:_peersBox];

    _proxyLabel = [self labelWithText:@"" size:15 color:[UIColor labelColor]];
    [stack setCustomSpacing:16 afterView:_peersBox];
    [stack addArrangedSubview:_proxyLabel];
    _pathLabel = [self labelWithText:@"" size:15 color:[UIColor labelColor]];
    _pathLabel.hidden = YES;
    [stack addArrangedSubview:_pathLabel];
    _stopProxyButton = [self buttonWithTitle:NLText(@"proxy_stop") action:@selector(stopProxyTapped)];
    _stopProxyButton.enabled = NO;
    [stack addArrangedSubview:_stopProxyButton];
    [stack addArrangedSubview:[self labelWithText:NLText(@"proxy_hint") size:13 color:[UIColor secondaryLabelColor]]];

    // Diagnostics
    UIButton *logs = [self buttonWithTitle:NLText(@"logs") action:@selector(logsTapped)];
    [stack addArrangedSubview:logs];
    _buildLabel = [self labelWithText:@"" size:12 color:[UIColor secondaryLabelColor]];
    [stack addArrangedSubview:_buildLabel];

    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    UILayoutGuide *contentGuide = scrollView.contentLayoutGuide;
    UILayoutGuide *frameGuide = scrollView.frameLayoutGuide;
    NSLayoutConstraint *preferredWidth = [stack.widthAnchor constraintEqualToConstant:NINED_LINK_MAX_WIDTH];
    preferredWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [contentGuide.widthAnchor constraintEqualToAnchor:frameGuide.widthAnchor],
        [stack.topAnchor constraintEqualToAnchor:contentGuide.topAnchor constant:NINED_LINK_MARGIN],
        [stack.bottomAnchor constraintEqualToAnchor:contentGuide.bottomAnchor constant:-NINED_LINK_MARGIN],
        [stack.centerXAnchor constraintEqualToAnchor:frameGuide.centerXAnchor],
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:safeArea.leadingAnchor constant:NINED_LINK_MARGIN],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:safeArea.trailingAnchor constant:-NINED_LINK_MARGIN],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:NINED_LINK_MAX_WIDTH],
        preferredWidth,
    ]];
}

- (UILabel *)labelWithText:(NSString *)text size:(CGFloat)size color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size];
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.titleLabel.minimumScaleFactor = 0.7;
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    button.layer.cornerRadius = 10;
    button.clipsToBounds = YES;
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:NINED_LINK_BUTTON_HEIGHT].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

// Crisp black-on-white QR code of text (CoreImage), nil on failure
- (UIImage *)qrImageFor:(NSString *)text size:(CGFloat)size {
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
    if (filter == nil || data == nil) {
        return nil;
    }
    [filter setValue:data forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *image = filter.outputImage;
    if (image == nil || image.extent.size.width <= 0) {
        return nil;
    }
    CGFloat scale = ceil(size * [UIScreen mainScreen].scale / image.extent.size.width);
    image = [image imageByApplyingTransform:CGAffineTransformMakeScale(scale, scale)];
    // Quiet zone: white margin of 2 modules around the code
    CIImage *white = [[CIImage imageWithColor:[CIColor colorWithRed:1 green:1 blue:1]] imageByCroppingToRect:CGRectInset(image.extent, -2 * scale, -2 * scale)];
    image = [image imageByCompositingOverImage:white];
    CIContext *context = [CIContext contextWithOptions:nil];
    CGImageRef cg = [context createCGImage:image fromRect:image.extent];
    if (cg == NULL) {
        return nil;
    }
    UIImage *result = [UIImage imageWithCGImage:cg scale:[UIScreen mainScreen].scale orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    return result;
}

@end

#endif
