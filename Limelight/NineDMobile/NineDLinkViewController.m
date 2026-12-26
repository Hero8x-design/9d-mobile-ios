//
//  NineDLinkViewController.m
//  Moonlight
//
//  9D Remote screen "Play away from home" (see NineDLinkViewController.h).
//  Plain UIKit with Auto Layout, one column in a scroll view (like NineDAboutViewController).
//
//  Before the login the steps and the notice about the data Tailscale receives come first,
//  above the switch and the login button. Once logged in the switch, the status and the PC
//  list come first and the steps and the notice move below them (arrangeForLogin:).
//
//  The login URL is shown only here, only while a login is needed, and is never logged or
//  stored. iOS has no FLAG_SECURE, so the link and its QR code are hidden while the app is
//  inactive (app switcher snapshot) and while the screen is captured (screen recording,
//  ReplayKit broadcast, mirroring or AirPlay: scene capture state / UIScreen.isCaptured,
//  re-checked on change and on every status poll).
//

#import "NineDLinkViewController.h"

#if TARGET_OS_IOS && defined(NINED_LINK)

#import <CoreImage/CoreImage.h>
#import <SafariServices/SafariServices.h>

#import "NineDLink.h"
#import "NineDKeyDefaults.h"
#import "NineDMobile.h"

static const NSTimeInterval NINED_LINK_STATUS_PERIOD = 1.0;
static const NSTimeInterval NINED_LINK_PATH_PERIOD = 4.0;
// The first answer through a new connection may take this long (relay, encryption handshake)
static const NSTimeInterval NINED_LINK_FIRST_ANSWER = 15.0;
// Connecting to Tailscale longer than this: say that something is wrong
static const NSTimeInterval NINED_LINK_SLOW_START = 20.0;
static const CGFloat NINED_LINK_MAX_WIDTH = 600;
static const CGFloat NINED_LINK_MARGIN = 20;
static const CGFloat NINED_LINK_BUTTON_HEIGHT = 44;
static const CGFloat NINED_LINK_QR_SIZE = 220;

static NSString *const NINED_LINK_URL_DOWNLOAD = @"https://tailscale.com/download";
static NSString *const NINED_LINK_URL_TERMS = @"https://tailscale.com/terms";
static NSString *const NINED_LINK_URL_PRIVACY = @"https://tailscale.com/privacy-policy";

static NSString *NLText(NSString *key) {
    return [NineDLink text:key];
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

static BOOL NineDBool(id value) {
    return [value respondsToSelector:@selector(boolValue)] && [value boolValue];
}

static NSTimeInterval NineDUptime(void) {
    return [NSProcessInfo processInfo].systemUptime;
}

@interface NineDLinkViewController () <UIAdaptivePresentationControllerDelegate>
@end

@implementation NineDLinkViewController {
    UIScrollView *_scrollView;
    UIStackView *_stack;
    UIStackView *_introBox;          // what it is, the steps
    UIStackView *_dataBox;           // what Tailscale receives
    UIView *_switchRow;
    UIStackView *_pcBox;             // title, list and connection of the PC
    UILabel *_pcTitle;
    BOOL _loggedInLayout;            // the PC list is on top (see arrangeForLogin:)

    UISwitch *_switch;
    UIStackView *_statusBox;
    UILabel *_statusLabel;
    UILabel *_detailLabel;           // small line for support while it is not ready
    UILabel *_loginTitle;
    UIButton *_loginButton;
    UIStackView *_authBox;
    UILabel *_capturedLabel;
    UITextView *_authUrlView;
    UIImageView *_qrView;
    UILabel *_accountLabel;
    UIButton *_logoutButton;
    UILabel *_peersEmptyLabel;
    UIStackView *_peersBox;
    UILabel *_pathLabel;
    UIButton *_advancedButton;
    UIStackView *_advancedBox;
    UITextField *_portField;
    UILabel *_buildLabel;

    NSTimer *_statusTimer;
    NSTimer *_pathTimer;

    NSArray<NineDLinkPc *> *_pcs;    // index = button tag
    NSString *_pcsKey;               // what the list was last drawn from
    NSString *_state;                // last polled state, "" = not known yet
    NSTimeInterval _startingSince;   // uptime, 0 = not connecting to Tailscale now
    NSString *_authUrl;              // current login URL ("" when none)
    NSString *_qrForUrl;
    BOOL _openLoginWhenReady;        // the login button was pressed before there was a URL
    BOOL _busy;                      // turning on / off, logging out
    BOOL _statusInFlight;
    BOOL _pathInFlight;
    BOOL _appInactive;

    // Who answers through the open connection ("Ready" only for a paired PC)
    NSString *_checkKey;             // chosen PC + address the result below is about
    BOOL _checkKnown;
    NineDLinkPcCheck _check;
    int _checkMisses;                // unanswered checks in a row
    NSInteger _checkCode;            // error code of the last unanswered check, else 0
    NSTimeInterval _checkSince;      // uptime when _checkKey was new
    BOOL _checkInFlight;
    BOOL _pathKnown;                 // the last ping of the PC, for the same connection
    BOOL _pathDirect;
    double _pathMs;                  // < 0 = no answer
    __weak SFSafariViewController *_safari;
    __weak UIAlertController *_noPcAlert;   // see askBeforeClosing
}

+ (void)presentFrom:(UIViewController *)presenter {
    if (presenter == nil) {
        return;
    }
    while (presenter.presentedViewController != nil && !presenter.presentedViewController.isBeingDismissed) {
        presenter = presenter.presentedViewController;
    }
    if ([presenter isKindOfClass:[UINavigationController class]] &&
        [((UINavigationController *)presenter).viewControllers.firstObject isKindOfClass:[NineDLinkViewController class]]) {
        return; // already open (double tap)
    }
    NineDLinkViewController *vc = [[NineDLinkViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.modalPresentationStyle = NineDIsPad() ? UIModalPresentationFormSheet : UIModalPresentationOverFullScreen;
    // Swiping the iPad form sheet down asks the same question as the Close button
    nav.presentationController.delegate = vc;
    [presenter presentViewController:nav animated:YES completion:nil];
}

// ---- lifecycle ----

- (void)viewDidLoad {
    [super viewDidLoad];
    _authUrl = @"";
    _state = @"";
    _pcs = @[];

    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.title = NLText(@"title");
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:NLText(@"close")
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(closeTapped)];
    [self buildUi];
    [self refreshUi];

    __weak NineDLinkViewController *weakSelf = self;
    // Only the version number: starts nothing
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
    // Also called again when Safari or the log view closes: never two timers
    [_statusTimer invalidate];
    [_pathTimer invalidate];
    __weak NineDLinkViewController *weakSelf = self;
    _statusTimer = [NSTimer scheduledTimerWithTimeInterval:NINED_LINK_STATUS_PERIOD repeats:YES block:^(NSTimer *timer) {
        [weakSelf pollStatus];
    }];
    _pathTimer = [NSTimer scheduledTimerWithTimeInterval:NINED_LINK_PATH_PERIOD repeats:YES block:^(NSTimer *timer) {
        [weakSelf pollPath];
        [weakSelf pollCheck];
    }];
    [self pollStatus];
    [self pollPath];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    // Safari (login) covers this screen without stopping the polling: only a real close
    // stops it
    if (self.isBeingDismissed || self.navigationController.isBeingDismissed || self.isMovingFromParentViewController) {
        [self.view endEditing:YES];
        [self stopTimers];
    }
}

- (void)stopTimers {
    [_statusTimer invalidate];
    [_pathTimer invalidate];
    _statusTimer = nil;
    _pathTimer = nil;
}

- (void)appWillResignActive {
    _appInactive = YES;
    [self updateAuthVisibility]; // keep the login link / QR out of the app switcher snapshot
}

- (void)appDidBecomeActive {
    _appInactive = NO;
    _startingSince = 0;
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
    [self.view endEditing:YES]; // applies a port being typed
    if ([self isPcMissing]) {
        [self askBeforeClosing];
        return;
    }
    [self closeNow];
}

- (void)closeNow {
    [self stopTimers];
    // From the presenter: closes this screen even while an alert above it is still going away
    [self.navigationController.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

// Logged in and turned on, but the player has to choose the PC. Not while the app is still
// looking for it: that goes on after the screen is closed.
- (BOOL)isPcMissing {
    return [self isLoggedIn] && [NineDLink chosenPcId] == nil && ![NineDLink isChoosingPc];
}

- (void)askBeforeClosing {
    UIViewController *top = self.navigationController ?: self;
    if (top.presentedViewController != nil) {
        return; // already asked
    }
    NSString *message = NLText(@"no_pc_message");
    if (_pcs.count == 0) {
        message = [NSString stringWithFormat:@"%@\n\n%@", message, NLText(@"peers_none")];
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NLText(@"no_pc_title")
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak NineDLinkViewController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:NLText(@"no_pc_close") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [weakSelf closeNow];
    }]];
    UIAlertAction *choose = [UIAlertAction actionWithTitle:NLText(@"no_pc_choose") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NineDLinkViewController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        [strongSelf.navigationController popToViewController:strongSelf animated:YES]; // from the log
        [strongSelf scrollToTop]; // the list is there once logged in
    }];
    [alert addAction:choose];
    alert.preferredAction = choose;
    _noPcAlert = alert;
    [top presentViewController:alert animated:YES completion:nil];
}

// The form sheet was swiped down while modalInPresentation (no PC chosen) kept it open
- (void)presentationControllerDidAttemptToDismiss:(UIPresentationController *)presentationController {
    [self closeTapped];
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
        _pathKnown = NO;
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

- (void)forgetCheck:(NSString *)newKey {
    _checkKey = newKey;
    _checkKnown = NO;
    _checkMisses = 0;
    _checkCode = 0;
    _checkSince = NineDUptime();
    _pathKnown = NO;
}

// Asks the PC itself. One unanswered request does not count, and no timeout during the first
// seconds of a new connection (see NINED_LINK_FIRST_ANSWER), unless it is another PC of the
// list that is paired: then the player should hear that soon.
- (void)pollCheck {
    NSString *address = [NineDLink tunnelAddress];
    NSString *key = address != nil ? [NSString stringWithFormat:@"%@ %@", [NineDLink chosenPcId], address] : nil;
    if (key == nil || ![key isEqualToString:_checkKey]) {
        [self forgetCheck:key];
    }
    if (key == nil || _checkInFlight) {
        return;
    }
    _checkInFlight = YES;
    __weak NineDLinkViewController *weakSelf = self;
    [NineDLink checkPc:^(NineDLinkPcCheck result, NSInteger code) {
        NineDLinkViewController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        strongSelf->_checkInFlight = NO;
        if (![key isEqualToString:strongSelf->_checkKey]) {
            return; // another PC was chosen meanwhile
        }
        strongSelf->_checkCode = code;
        if (result == NineDLinkPcNoAnswer) {
            strongSelf->_checkMisses++;
            BOOL early = !strongSelf->_checkKnown && code == NSURLErrorTimedOut &&
                NineDUptime() - strongSelf->_checkSince < NINED_LINK_FIRST_ANSWER && [strongSelf otherPairedPc] == nil;
            if (strongSelf->_checkMisses < 2 || early) {
                [strongSelf refreshUi]; // the support line
                return;
            }
        }
        else {
            strongSelf->_checkMisses = 0;
        }
        strongSelf->_check = result;
        strongSelf->_checkKnown = YES;
        [strongSelf refreshUi];
    }];
}

// ---- UI updates (main thread) ----

- (BOOL)isOn {
    return [NineDLink isEnabled];
}

- (BOOL)isLoggedIn {
    return [self isOn] && [_state isEqualToString:@"Running"];
}

- (void)showStatus:(NineDLinkStatus *)status {
    _state = status.state ?: @"";
    if (![self isOn] || [@[@"Running", @"NeedsLogin", @"NeedsMachineAuth", @"StartFailed"] containsObject:_state]) {
        _startingSince = 0;
    }
    else if (_startingSince == 0) {
        _startingSince = NineDUptime();
    }

    // Login link: only while a login is needed, cleared as soon as the state moves on
    [self showAuthUrl:[self isOn] ? (status.authURL ?: @"") : @""];
    // Capture can start without a notification reaching us (e.g. while Safari covers
    // this screen): re-check every poll
    [self updateAuthVisibility];

    NSString *account = [self accountFrom:status.selfJson];
    _accountLabel.text = account;
    _accountLabel.hidden = account.length == 0;

    [self showPcs:status.pcs ?: @[]];
    if (!_checkKnown) {
        [self pollCheck]; // the first answer soon, later ones with the path
    }
    [self refreshUi];

    if ([self isLoggedIn] || ![self isOn]) {
        _openLoginWhenReady = NO;
        // Login done: close the Safari view by itself (Tailscale's page does not return
        // to the app)
        if (_safari != nil && _safari.presentingViewController != nil && !_safari.isBeingDismissed) {
            [_safari dismissViewControllerAnimated:YES completion:nil];
        }
    }
    else if (_openLoginWhenReady && _authUrl.length > 0 && !_appInactive &&
             self.view.window != nil && self.navigationController.presentedViewController == nil) {
        _openLoginWhenReady = NO;
        [self openLoginPage];
    }
}

// Everything that depends on the switch, the state and the chosen PC
- (void)refreshUi {
    BOOL on = [self isOn];
    BOOL loggedIn = [self isLoggedIn];

    if (!_busy && _switch.on != on) {
        [_switch setOn:on animated:YES];
    }
    _switch.enabled = !_busy;

    BOOL ready = NO;
    _statusLabel.text = [self statusTextReady:&ready];
    _statusLabel.textColor = ready ? [UIColor systemGreenColor] : [UIColor labelColor];
    NSString *detail = ready ? nil : [self detailText];
    _detailLabel.text = detail;
    _detailLabel.hidden = detail.length == 0;

    // The login step is visible while this is off (so it can be found without a PC or an
    // account) and while a login is needed, not while a stored login is being resumed
    BOOL waitsForApproval = on && [_state isEqualToString:@"NeedsMachineAuth"];
    BOOL needsLogin = !on || [_state isEqualToString:@"NeedsLogin"] ||
        (_openLoginWhenReady && !loggedIn && !waitsForApproval);
    _loginTitle.hidden = !needsLogin;
    _loginButton.hidden = !needsLogin;
    NSString *title = NLText(@"login_on");
    if (on) {
        title = NLText(_openLoginWhenReady && _authUrl.length == 0 ? @"login_wait" : @"login");
    }
    if (![title isEqualToString:[_loginButton titleForState:UIControlStateNormal]]) {
        [_loginButton setTitle:title forState:UIControlStateNormal];
    }
    _loginButton.enabled = !_busy;

    // Also while this is off, so the data can be deleted without turning it on first
    _logoutButton.hidden = !(loggedIn || waitsForApproval || [_state isEqualToString:@"StartFailed"] ||
                             (!on && [NineDLink hasLocalData]));
    _logoutButton.enabled = !_busy;

    _peersEmptyLabel.hidden = _pcs.count > 0;
    _peersEmptyLabel.text = NLText(loggedIn ? @"peers_none" : @"peers_login_first");

    if (![NineDLink isProxyRunning]) {
        _pathLabel.hidden = YES;
    }

    self.navigationController.modalInPresentation = [self isPcMissing];
    UIAlertController *noPcAlert = _noPcAlert;
    if (noPcAlert.presentingViewController != nil && !noPcAlert.isBeingPresented && !noPcAlert.isBeingDismissed &&
        [NineDLink chosenPcId] != nil) {
        [noPcAlert dismissViewControllerAnimated:YES completion:nil]; // chosen by itself meanwhile
    }

    // While a stored login is resumed or the network is away the order stays as it is
    if (loggedIn) {
        [self arrangeForLogin:YES];
    }
    else if (!on || [_state isEqualToString:@"NeedsLogin"] || [_state isEqualToString:@"NeedsMachineAuth"]) {
        [self arrangeForLogin:NO];
    }
}

// Logged in: the PC list right under the switch and the status, the steps and the data notice
// below the account. Otherwise: the steps and the data notice above the switch and the login
// button.
- (void)arrangeForLogin:(BOOL)loggedIn {
    if (loggedIn == _loggedInLayout) {
        return;
    }
    _loggedInLayout = loggedIn;
    _pcTitle.text = NLText(loggedIn ? @"pc_title" : @"step_pc");
    [_stack removeArrangedSubview:_introBox];
    [_stack removeArrangedSubview:_dataBox];
    NSUInteger index = loggedIn ? [_stack.arrangedSubviews indexOfObject:_logoutButton] + 1 : 0;
    [_stack insertArrangedSubview:_introBox atIndex:index];
    [_stack insertArrangedSubview:_dataBox atIndex:index + 1];
    [self setSectionSpacing];

    if (self.view.window == nil) {
        return; // not on the screen yet: starts at the top anyway
    }
    if (loggedIn) {
        [self scrollToTop];
    }
    else {
        // Just turned off or logged out: keep the switch, its status and the login button in
        // view, with the notice right above them
        [self.view layoutIfNeeded];
        CGRect rect = CGRectUnion([_switchRow convertRect:_switchRow.bounds toView:_scrollView],
                                  [_statusLabel convertRect:_statusLabel.bounds toView:_scrollView]);
        if (!_loginButton.hidden) {
            rect = CGRectUnion(rect, [_loginButton convertRect:_loginButton.bounds toView:_scrollView]);
        }
        [_scrollView scrollRectToVisible:CGRectInset(rect, 0, -NINED_LINK_MARGIN) animated:NO];
    }
}

- (void)scrollToTop {
    [self.view layoutIfNeeded];
    [_scrollView setContentOffset:CGPointMake(0, -_scrollView.adjustedContentInset.top) animated:NO];
}

// Again after every move: a stack view may forget the spacing of a view taken out
- (void)setSectionSpacing {
    for (UIView *v in @[_introBox, _statusBox, _pcBox, _logoutButton]) {
        [_stack setCustomSpacing:20 afterView:v];
    }
}

- (NineDLinkPc *)chosenPc {
    NSString *chosen = [NineDLink chosenPcId];
    for (NineDLinkPc *pc in _pcs) {
        if ([pc.pcId isEqualToString:chosen]) {
            return pc;
        }
    }
    return nil;
}

// The PC to tap instead: one that is paired with this app, when the chosen one is not known
// as such. nil when nothing is wrong with the choice as far as the list tells.
- (NineDLinkPc *)otherPairedPc {
    if ([NineDLink chosenPcId] == nil || [self chosenPc].match != NineDLinkPcMatchNone) {
        return nil;
    }
    NineDLinkPc *first = _pcs.firstObject; // paired and online ones come first
    return first.match != NineDLinkPcMatchNone ? first : nil;
}

// What is known while it is not ready, in one line a player can send as a screenshot: no
// account, name, address or link in it
- (NSString *)detailText {
    if (![self isOn] || _busy || _state.length == 0) {
        return nil;
    }
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    [parts addObject:[NSString stringWithFormat:NLText(@"dt_node"), _state]];
    if ([_state isEqualToString:@"Running"]) {
        [self addPcDetailsTo:parts];
    }
    return [NSString stringWithFormat:NLText(@"dt_line"), [parts componentsJoinedByString:@" · "]];
}

- (void)addPcDetailsTo:(NSMutableArray<NSString *> *)parts {
    if ([NineDLink chosenPcId] == nil) {
        NSUInteger paired = 0;
        for (NineDLinkPc *pc in _pcs) {
            paired += pc.match != NineDLinkPcMatchNone ? 1 : 0;
        }
        [parts addObject:[NSString stringWithFormat:NLText(@"dt_no_pc"), @(_pcs.count).stringValue, @(paired).stringValue]];
        return;
    }
    NineDLinkPc *chosen = [self chosenPc];
    if (chosen == nil) {
        [parts addObject:NLText(@"dt_pc_gone")];
    }
    else {
        [parts addObject:NLText(chosen.match != NineDLinkPcMatchNone ? @"dt_paired" : @"dt_not_paired")];
        [parts addObject:NLText(chosen.online ? @"dt_pc_online" : @"dt_pc_offline")];
    }

    if (![NineDLink isProxyRunning]) {
        BOOL opening = [NineDLink isProxyOpening];
        NSString *error = opening ? nil : [NineDLink lastProxyError];
        NSString *link = NLText(opening ? @"dt_link_opening" : @"dt_link_closed");
        [parts addObject:error.length > 0 ? [NSString stringWithFormat:@"%@: %@", link, error] : link];
        return;
    }
    [parts addObject:NLText(@"dt_link_open")];
    if (_checkKnown && _check == NineDLinkPcReady) {
        [parts addObject:NLText(@"dt_ready")];
    }
    else if (_checkKnown && _check == NineDLinkPcNotPaired) {
        [parts addObject:NLText(@"dt_answers_unpaired")];
    }
    else if (_checkKnown || _checkMisses > 0) {
        [parts addObject:[NSString stringWithFormat:NLText(@"dt_no_answer"), @(_checkCode).stringValue]];
    }
    else {
        [parts addObject:NLText(@"dt_wait")];
    }
    if (_pathKnown) {
        NSString *ms = [NSString stringWithFormat:@"%.0f", _pathMs];
        [parts addObject:_pathMs < 0 ? NLText(@"dt_no_path") :
            [NSString stringWithFormat:NLText(_pathDirect ? @"dt_direct" : @"dt_relay"), ms]];
    }
}

- (NSString *)statusTextReady:(BOOL *)ready {
    BOOL on = [self isOn];
    if (_busy) {
        return NLText(on ? @"st_starting" : @"st_stopping");
    }
    if (!on) {
        return NLText(@"st_off");
    }
    if ([_state isEqualToString:@"NeedsLogin"]) {
        return NLText(@"st_needs_login");
    }
    if ([_state isEqualToString:@"NeedsMachineAuth"]) {
        return NLText(@"st_machine_auth");
    }
    if ([_state isEqualToString:@"StartFailed"]) {
        return NLText(@"st_failed");
    }
    if (![_state isEqualToString:@"Running"]) {
        BOOL slow = _startingSince > 0 && NineDUptime() - _startingSince > NINED_LINK_SLOW_START;
        return NLText(slow ? @"st_starting_slow" : @"st_starting");
    }
    if ([NineDLink chosenPcId] == nil) {
        return NLText([NineDLink isChoosingPc] ? @"st_looking" : @"st_choose");
    }

    NSString *name = [NineDLink chosenPcName] ?: @"PC";
    BOOL answered = [NineDLink isProxyRunning] && _checkKnown;
    if (answered && _check == NineDLinkPcReady) {
        // The PC's own answer counts more than the online mark of the list, which may be late
        *ready = YES;
        return [NSString stringWithFormat:NLText(@"st_pc_ready"), name];
    }

    NSString *problem = nil;
    NineDLinkPc *pc = [self chosenPc];
    NSString *error = [NineDLink lastProxyError];
    if (pc != nil && !pc.online && !(answered && _check == NineDLinkPcNotPaired)) {
        problem = [NSString stringWithFormat:NLText(@"st_pc_offline"), name];
    }
    else if (answered && _check == NineDLinkPcNotPaired) {
        problem = [NSString stringWithFormat:NLText(@"st_pc_not_paired"), name];
    }
    else if (answered) {
        // The ping reaches Tailscale on the PC, not Sunshine: it tells a missing connection
        // from missing streaming software
        BOOL noPath = _checkCode == NSURLErrorTimedOut && _pathKnown && _pathMs < 0;
        problem = [NSString stringWithFormat:NLText(noPath ? @"st_pc_no_path" : @"st_pc_no_answer"), name];
    }
    else if (error.length > 0 && ![NineDLink isProxyRunning] && ![NineDLink isProxyOpening]) {
        problem = [NSString stringWithFormat:NLText(@"st_pc_error"), name, error];
    }
    if (problem == nil) {
        return [NSString stringWithFormat:NLText(@"st_pc_opening"), name];
    }
    // Never switched by itself: the player chose. The problem comes first: the chosen PC may be
    // the right one all the same (renamed, or a second PC that is not paired yet).
    NineDLinkPc *other = [self otherPairedPc];
    if (other != nil) {
        problem = [NSString stringWithFormat:@"%@\n\n%@", problem, [NSString stringWithFormat:NLText(@"st_pc_other"), other.name]];
    }
    return problem;
}

- (void)showAuthUrl:(NSString *)url {
    if ([url isEqualToString:_authUrl]) {
        return;
    }
    _authUrl = [url copy];
    BOOL show = url.length > 0;
    _authUrlView.text = show ? url : @"";
    if (show) {
        if (![url isEqualToString:_qrForUrl]) {
            _qrForUrl = _authUrl;
            _qrView.image = [self qrImageFor:url size:NINED_LINK_QR_SIZE];
        }
    }
    else {
        _qrForUrl = nil;
        _qrView.image = nil;
    }
    [self updateAuthVisibility];
}

- (NSString *)accountFrom:(NSString *)selfJson {
    NSDictionary *o = NineDJson(selfJson ?: @"{}");
    if (![self isOn] || ![o isKindOfClass:[NSDictionary class]]) {
        return @"";
    }
    NSString *login = NineDString(o[@"loginName"]);
    if (login.length == 0) {
        return @"";
    }
    NSMutableString *s = [NSMutableString stringWithFormat:NLText(@"account"), login];
    NSString *host = NineDString(o[@"hostName"]);
    if (host.length > 0) {
        [s appendFormat:@"\n%@", [NSString stringWithFormat:NLText(@"self_host"), host]];
    }
    return s;
}

- (void)showPcs:(NSArray<NineDLinkPc *> *)pcs {
    if (![self isLoggedIn]) {
        pcs = @[];
    }
    NSString *chosen = [NineDLink chosenPcId];
    NSMutableString *key = [NSMutableString stringWithString:chosen ?: @"-"];
    for (NineDLinkPc *pc in pcs) {
        [key appendFormat:@"\n%@ %@ %d %d %d", pc.pcId, pc.name, (int)pc.online, (int)pc.expired, (int)pc.match];
    }
    if ([key isEqualToString:_pcsKey]) {
        return; // same list: do not redraw under the player's finger
    }
    _pcsKey = key;
    _pcs = pcs;
    for (UIView *v in [_peersBox.arrangedSubviews copy]) {
        [_peersBox removeArrangedSubview:v];
        [v removeFromSuperview];
    }
    for (NSUInteger i = 0; i < pcs.count; i++) {
        NineDLinkPc *pc = pcs[i];
        BOOL isChosen = [pc.pcId isEqualToString:chosen];
        NSString *state = NLText(pc.expired ? @"key_expired" : (pc.online ? @"online" : @"offline"));
        if (pc.match != NineDLinkPcMatchNone) {
            state = [NSString stringWithFormat:@"%@, %@", NLText(@"pc_paired"), state];
        }
        NSString *label = [NSString stringWithFormat:@"%@%@\n%@", isChosen ? @"\u2713 " : @"", pc.name, state];
        UIButton *b = [self buttonWithTitle:label action:@selector(peerTapped:)];
        b.tag = (NSInteger)i;
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.titleLabel.numberOfLines = 0;
        b.titleLabel.textAlignment = NSTextAlignmentLeft;
        b.titleLabel.font = isChosen ? [UIFont boldSystemFontOfSize:16] : [UIFont systemFontOfSize:16];
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        b.contentEdgeInsets = UIEdgeInsetsMake(8, 12, 8, 12);
#pragma clang diagnostic pop
        if (isChosen) {
            b.accessibilityTraits |= UIAccessibilityTraitSelected;
        }
        [_peersBox addArrangedSubview:b];
    }
}

- (void)showPath:(NSString *)json {
    NSDictionary *o = json != nil ? NineDJson(json) : nil;
    double ms = -1;
    if ([o isKindOfClass:[NSDictionary class]] && [o[@"latencyMs"] respondsToSelector:@selector(doubleValue)]) {
        ms = [o[@"latencyMs"] doubleValue];
    }
    _pathKnown = json != nil && [NineDLink isProxyRunning];
    _pathDirect = [o isKindOfClass:[NSDictionary class]] && NineDBool(o[@"direct"]);
    _pathMs = ms;
    if (ms < 0 || ![NineDLink isProxyRunning]) {
        _pathLabel.hidden = YES; // no answer: the status text says whether the PC is online
        return;
    }
    NSString *latency = [NSString stringWithFormat:@"%.0f", ms];
    _pathLabel.text = [NSString stringWithFormat:NLText(NineDBool(o[@"direct"]) ? @"path_direct" : @"path_relay"), latency];
    _pathLabel.hidden = NO;
}

- (void)showBuildInfo:(NSString *)json {
    NSDictionary *o = NineDJson(json);
    NSString *version = [o isKindOfClass:[NSDictionary class]] ? NineDString(o[@"tailscaleVersion"]) : @"";
    // "1.2.3", without a build suffix
    version = [version componentsSeparatedByString:@"-"].firstObject ?: @"";
    _buildLabel.text = version.length > 0 ? [NSString stringWithFormat:NLText(@"build"), version] : @"";
}

// ---- actions ----

- (void)setBusy:(BOOL)busy {
    _busy = busy;
    [self refreshUi];
}

- (void)showMessage:(NSString *)message {
    UIViewController *top = self.navigationController ?: self;
    if (self.view.window == nil || top.presentedViewController != nil) {
        [NineDMobile showToast:message];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NLText(@"title")
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NLText(@"ok") style:UIAlertActionStyleDefault handler:nil]];
    [top presentViewController:alert animated:YES completion:nil];
}

// doneText is shown on success (nil = nothing)
- (NineDLinkResult)resultWithDoneText:(NSString *)doneText {
    __weak NineDLinkViewController *weakSelf = self;
    return ^(NSString *error) {
        NineDLinkViewController *strongSelf = weakSelf;
        if (strongSelf == nil) {
            return;
        }
        [strongSelf setBusy:NO];
        NSString *message = error ?: doneText;
        if (message != nil) {
            [strongSelf showMessage:message];
        }
        [strongSelf pollStatus];
    };
}

- (void)turnOn {
    if (_busy) {
        return;
    }
    // The switch is stored at once; the UI follows isEnabled
    [NineDLink turnOnWithResult:[self resultWithDoneText:nil]];
    _state = @"";
    [self setBusy:YES];
    [_switch setOn:YES animated:YES];
}

- (void)switchChanged {
    if (_switch.on) {
        [self turnOn];
        return;
    }
    if (_busy) {
        return;
    }
    _openLoginWhenReady = NO;
    [NineDLink turnOffWithResult:[self resultWithDoneText:nil]];
    [self clearSession];
    [self setBusy:YES];
}

// Off or logged out: nothing of the old session stays on the screen
- (void)clearSession {
    _state = @"";
    [self showAuthUrl:@""];
    _accountLabel.text = @"";
    _accountLabel.hidden = YES;
    [self showPcs:@[]];
}

- (void)loginTapped {
    if (![self isOn]) {
        _openLoginWhenReady = YES;
        [self turnOn];
        return;
    }
    if (_authUrl.length > 0) {
        [self openLoginPage];
        return;
    }
    // Opens by itself as soon as Tailscale has answered with the login page
    _openLoginWhenReady = YES;
    [self refreshUi];
}

- (void)openLoginPage {
    NSString *url = _authUrl;
    NSURL *u = [url hasPrefix:@"https://"] ? [NSURL URLWithString:url] : nil;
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

- (void)logoutTapped {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NLText(@"logout")
                                                                   message:NLText(@"logout_confirm")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NLText(@"cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak NineDLinkViewController *weakSelf = self;
    [alert addAction:[UIAlertAction actionWithTitle:NLText(@"logout") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NineDLinkViewController *strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf->_busy) {
            return;
        }
        strongSelf->_openLoginWhenReady = NO;
        [NineDLink logoutWithResult:[strongSelf resultWithDoneText:NLText(@"logout_done")]];
        [strongSelf clearSession];
        [strongSelf setBusy:YES];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)peerTapped:(UIButton *)sender {
    [self.view endEditing:YES];
    if (sender.tag < 0 || sender.tag >= (NSInteger)_pcs.count) {
        return;
    }
    NineDLinkPc *pc = _pcs[(NSUInteger)sender.tag];
    [NineDLink choosePcWithId:pc.pcId name:pc.name];
    [self forgetCheck:nil];
    _pathLabel.hidden = YES;
    [self pollStatus]; // redraws the check mark
}

- (void)portEdited {
    NSString *text = [_portField.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSInteger port = text.integerValue;
    if (![NineDLink isValidBasePort:port]) {
        _portField.text = [NSString stringWithFormat:@"%u", (unsigned int)[NineDLink basePort]];
        [NineDMobile showToast:NLText(@"bad_port")];
        return;
    }
    if (port != [NineDLink basePort]) {
        [NineDLink setBasePort:(unsigned short)port];
    }
}

- (void)advancedTapped {
    _advancedBox.hidden = !_advancedBox.hidden;
    [self updateAdvancedTitle];
}

- (void)updateAdvancedTitle {
    [_advancedButton setTitle:[NSString stringWithFormat:@"%@ %@", NLText(@"advanced"), _advancedBox.hidden ? @"\u25B8" : @"\u25BE"]
                     forState:UIControlStateNormal];
}

- (void)openWeb:(NSString *)url {
    NSURL *u = [NSURL URLWithString:url];
    if (u != nil) {
        [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
    }
}

- (void)downloadTapped {
    [self openWeb:NINED_LINK_URL_DOWNLOAD];
}

- (void)termsTapped {
    [self openWeb:NINED_LINK_URL_TERMS];
}

- (void)privacyTapped {
    [self openWeb:NINED_LINK_URL_PRIVACY];
}

- (void)logsTapped {
    __weak NineDLinkViewController *weakSelf = self;
    [NineDLink fetchLogs:^(NSString *logs) {
        NineDLinkViewController *strongSelf = weakSelf;
        if (strongSelf == nil || strongSelf.navigationController.topViewController != strongSelf) {
            return; // closed meanwhile, or the log is already open (double tap)
        }
        UIViewController *vc = [[UIViewController alloc] init];
        vc.title = NLText(@"logs");
        UITextView *tv = [[UITextView alloc] init];
        tv.editable = NO;
        tv.selectable = YES;
        tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
        tv.text = logs.length > 0 ? logs : @"-";
        tv.backgroundColor = [UIColor systemBackgroundColor];
        vc.view = tv;
        [strongSelf.navigationController pushViewController:vc animated:YES];
        dispatch_async(dispatch_get_main_queue(), ^{
            // Newest lines are at the end
            if (tv.text.length > 0) {
                [tv scrollRangeToVisible:NSMakeRange(tv.text.length - 1, 1)];
            }
        });
    }];
}

// ---- layout ----

- (void)buildUi {
    UIScrollView *scrollView = [[UIScrollView alloc] init];
    _scrollView = scrollView;
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self.view addSubview:scrollView];

    UIStackView *stack = [self columnWithSpacing:10];
    _stack = stack;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scrollView addSubview:stack];

    UIColor *normal = [UIColor labelColor];
    UIColor *dim = [UIColor secondaryLabelColor];

    _introBox = [self columnWithSpacing:10];
    [_introBox addArrangedSubview:[self labelWithText:NLText(@"intro") size:15 color:normal]];
    [_introBox addArrangedSubview:[self labelWithText:NLText(@"steps") size:15 color:normal]];
    [_introBox addArrangedSubview:[self labelWithText:NLText(@"pair_first") size:13 color:dim]];
    [stack addArrangedSubview:_introBox];

    // What Tailscale receives, right above the switch and the login button that start it
    // until the login is done, then below the PC list and the account
    _dataBox = [self columnWithSpacing:0];
    [_dataBox addArrangedSubview:[self labelWithText:NLText(@"data_notice") size:14 color:normal]];
    [_dataBox addArrangedSubview:[self linkWithTitle:NLText(@"ts_privacy") action:@selector(privacyTapped)]];
    [stack addArrangedSubview:_dataBox];

    // On / off
    UIStackView *row = [[UIStackView alloc] init];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 10;
    UILabel *switchLabel = [self titleWithText:NLText(@"switch")];
    [row addArrangedSubview:switchLabel];
    _switch = [[UISwitch alloc] init];
    _switch.on = [NineDLink isEnabled];
    _switch.accessibilityLabel = NLText(@"switch");
    [_switch setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_switch setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_switch addTarget:self action:@selector(switchChanged) forControlEvents:UIControlEventValueChanged];
    [row addArrangedSubview:_switch];
    _switchRow = row;
    [stack addArrangedSubview:row];
    _statusBox = [self columnWithSpacing:4];
    _statusLabel = [self labelWithText:@"" size:16 color:normal];
    [_statusBox addArrangedSubview:_statusLabel];
    _detailLabel = [self labelWithText:@"" size:12 color:dim];
    _detailLabel.hidden = YES;
    [_statusBox addArrangedSubview:_detailLabel];
    [stack addArrangedSubview:_statusBox];

    // Step 2: login
    _loginTitle = [self titleWithText:NLText(@"step_login")];
    [stack addArrangedSubview:_loginTitle];
    _loginButton = [self buttonWithTitle:NLText(@"login_on") action:@selector(loginTapped)];
    _loginButton.backgroundColor = [UIColor systemBlueColor];
    [_loginButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [_loginButton setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.5] forState:UIControlStateDisabled];
    [stack addArrangedSubview:_loginButton];

    _authBox = [[UIStackView alloc] init];
    _authBox.axis = UILayoutConstraintAxisVertical;
    _authBox.alignment = UIStackViewAlignmentFill;
    _authBox.spacing = 8;
    _authBox.hidden = YES;
    [_authBox addArrangedSubview:[self labelWithText:NLText(@"login_hint") size:14 color:normal]];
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

    // Shown instead of the link / QR while the screen is recorded or mirrored
    _capturedLabel = [self labelWithText:NLText(@"login_captured") size:14 color:[UIColor systemOrangeColor]];
    _capturedLabel.hidden = YES;
    [stack addArrangedSubview:_capturedLabel];

    // Step 3: the PC
    _pcBox = [self columnWithSpacing:10];
    _pcTitle = [self titleWithText:NLText(@"step_pc")];
    [_pcBox addArrangedSubview:_pcTitle];
    _peersEmptyLabel = [self labelWithText:@"" size:14 color:dim];
    [_pcBox addArrangedSubview:_peersEmptyLabel];
    _peersBox = [self columnWithSpacing:8];
    [_pcBox addArrangedSubview:_peersBox];
    _pathLabel = [self labelWithText:@"" size:14 color:dim];
    _pathLabel.hidden = YES;
    [_pcBox addArrangedSubview:_pathLabel];
    [stack addArrangedSubview:_pcBox];

    // Below the list, so that it does not push the list off a small screen
    _accountLabel = [self labelWithText:@"" size:15 color:normal];
    _accountLabel.hidden = YES;
    [stack addArrangedSubview:_accountLabel];
    _logoutButton = [self buttonWithTitle:NLText(@"logout") action:@selector(logoutTapped)];
    _logoutButton.hidden = YES;
    [stack addArrangedSubview:_logoutButton];
    [self setSectionSpacing];

    // Tailscale is somebody else's service
    [stack addArrangedSubview:[self separator]];
    [stack addArrangedSubview:[self labelWithText:[NSString stringWithFormat:NLText(@"about_ts"), [NineDLink hostname]]
                                             size:13 color:dim]];
    [stack addArrangedSubview:[self linkWithTitle:NLText(@"get_ts") action:@selector(downloadTapped)]];
    [stack addArrangedSubview:[self linkWithTitle:NLText(@"ts_terms") action:@selector(termsTapped)]];

    // Advanced (closed)
    _advancedButton = [self linkWithTitle:@"" action:@selector(advancedTapped)];
    [stack addArrangedSubview:_advancedButton];
    _advancedBox = [[UIStackView alloc] init];
    _advancedBox.axis = UILayoutConstraintAxisVertical;
    _advancedBox.spacing = 10;
    _advancedBox.hidden = YES;
    [self updateAdvancedTitle];
    UIStackView *portRow = [[UIStackView alloc] init];
    portRow.axis = UILayoutConstraintAxisHorizontal;
    portRow.spacing = 8;
    portRow.alignment = UIStackViewAlignmentCenter;
    UILabel *portLabel = [self labelWithText:NLText(@"base_port") size:14 color:normal];
    [portLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [portRow addArrangedSubview:portLabel];
    _portField = [[UITextField alloc] init];
    _portField.keyboardType = UIKeyboardTypeNumberPad;
    _portField.borderStyle = UITextBorderStyleRoundedRect;
    _portField.text = [NSString stringWithFormat:@"%u", (unsigned int)[NineDLink basePort]];
    [_portField addTarget:self action:@selector(portEdited) forControlEvents:UIControlEventEditingDidEnd];
    [_portField.widthAnchor constraintEqualToConstant:100].active = YES;
    [portRow addArrangedSubview:_portField];
    [portRow addArrangedSubview:[[UIView alloc] init]]; // filler
    [_advancedBox addArrangedSubview:portRow];
    [_advancedBox addArrangedSubview:[self buttonWithTitle:NLText(@"logs") action:@selector(logsTapped)]];
    [_advancedBox addArrangedSubview:[self labelWithText:NLText(@"logs_note") size:12 color:dim]];
    _buildLabel = [self labelWithText:@"" size:12 color:dim];
    [_advancedBox addArrangedSubview:_buildLabel];
    [stack addArrangedSubview:_advancedBox];

    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    UILayoutGuide *contentGuide = scrollView.contentLayoutGuide;
    UILayoutGuide *frameGuide = scrollView.frameLayoutGuide;
    // Above the keyboard, so the port field at the end stays visible
    NSLayoutYAxisAnchor *bottom = self.view.bottomAnchor;
    if (@available(iOS 15.0, *)) {
        bottom = self.view.keyboardLayoutGuide.topAnchor;
    }
    NSLayoutConstraint *preferredWidth = [stack.widthAnchor constraintEqualToConstant:NINED_LINK_MAX_WIDTH];
    preferredWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:bottom],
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

- (UIStackView *)columnWithSpacing:(CGFloat)spacing {
    UIStackView *column = [[UIStackView alloc] init];
    column.axis = UILayoutConstraintAxisVertical;
    column.alignment = UIStackViewAlignmentFill;
    column.spacing = spacing;
    return column;
}

- (UILabel *)labelWithText:(NSString *)text size:(CGFloat)size color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size];
    label.textColor = color;
    label.numberOfLines = 0;
    return label;
}

- (UILabel *)titleWithText:(NSString *)text {
    UILabel *label = [self labelWithText:text size:17 color:[UIColor labelColor]];
    label.font = [UIFont boldSystemFontOfSize:17];
    label.accessibilityTraits |= UIAccessibilityTraitHeader;
    return label;
}

- (UIView *)separator {
    UIView *line = [[UIView alloc] init];
    line.backgroundColor = [UIColor separatorColor];
    [line.heightAnchor constraintEqualToConstant:1].active = YES;
    return line;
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

- (UIButton *)linkWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:36].active = YES;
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
