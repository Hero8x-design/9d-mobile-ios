//
//  NineDAboutViewController.m
//  Moonlight
//
//  9D Mobile: "About" screen opened from Settings (see NineDAboutViewController.h).
//  Plain UIKit with Auto Layout: one centered column in a scroll view, so it fits an
//  iPhone in landscape as well as an iPad sheet.
//

#import "NineDAboutViewController.h"

#if TARGET_OS_IOS

#import "NineDKeyDefaults.h"

// Fixed addresses: the web pages and the App Store Connect texts use exactly these
static NSString *const NineDAboutSourceUrl = @"https://ninedragons.online/9d-mobile/source";
static NSString *const NineDAboutPrivacyUrl = @"https://ninedragons.online/9d-mobile/privacy";
static NSString *const NineDAboutGplUrl = @"https://www.gnu.org/licenses/gpl-3.0.html";

// Widest the column gets on a big screen, side margin, height of a link button
static const CGFloat NINED_ABOUT_MAX_WIDTH = 540;
static const CGFloat NINED_ABOUT_MARGIN = 24;
static const CGFloat NINED_ABOUT_BUTTON_HEIGHT = 46;

@implementation NineDAboutViewController {
    // Address opened by each link button (index = button tag)
    NSArray<NSString *> *_linkUrls;
}

+ (void)presentFrom:(UIViewController *)presenter {
    if (presenter == nil) {
        return;
    }
    // Present above whatever is already shown
    while (presenter.presentedViewController != nil && !presenter.presentedViewController.isBeingDismissed) {
        presenter = presenter.presentedViewController;
    }

    NineDAboutViewController *about = [[NineDAboutViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:about];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    // Over full screen on an iPhone: the PC list under it does not disappear and come back
    // (which would refresh it), and nothing needs a popover anchor
    nav.modalPresentationStyle = NineDIsPad() ? UIModalPresentationFormSheet : UIModalPresentationOverFullScreen;
    [presenter presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];

    // Same dark look as Settings
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor systemBackgroundColor];
    self.title = NineDText(@"about_title");
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:NineDText(@"about_close")
                                                                              style:UIBarButtonItemStyleDone
                                                                             target:self
                                                                             action:@selector(closeTapped)];

    UIScrollView *scrollView = [[UIScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:scrollView];

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 12;
    [scrollView addSubview:stack];

    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    NSString *appName = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: @"9D Remote";
    NSString *version = info[@"CFBundleShortVersionString"] ?: @"?";
    NSString *build = info[@"CFBundleVersion"] ?: @"?";

    [stack addArrangedSubview:[self labelWithText:appName
                                             font:[UIFont boldSystemFontOfSize:26]
                                            color:[UIColor labelColor]]];
    UILabel *versionLabel = [self labelWithText:[NSString stringWithFormat:NineDText(@"about_version"), version, build]
                                           font:[UIFont systemFontOfSize:15]
                                          color:[UIColor secondaryLabelColor]];
    [stack addArrangedSubview:versionLabel];
    [stack setCustomSpacing:20 afterView:versionLabel];

    // GPL v3 notice ("Appropriate Legal Notices"): modified Moonlight, its copyright, no warranty
    [stack addArrangedSubview:[self labelWithText:NineDText(@"about_gpl_line")
                                             font:[UIFont systemFontOfSize:16]
                                            color:[UIColor labelColor]]];
    [stack addArrangedSubview:[self labelWithText:NineDText(@"about_copyright")
                                             font:[UIFont systemFontOfSize:14]
                                            color:[UIColor secondaryLabelColor]]];
    UILabel *warrantyLabel = [self labelWithText:NineDText(@"about_no_warranty")
                                            font:[UIFont systemFontOfSize:14]
                                           color:[UIColor secondaryLabelColor]];
    [stack addArrangedSubview:warrantyLabel];
    [stack setCustomSpacing:20 afterView:warrantyLabel];

    _linkUrls = @[NineDAboutSourceUrl, NineDAboutPrivacyUrl, NineDAboutGplUrl];
    NSArray<NSString *> *titles = @[NineDText(@"about_source"), NineDText(@"about_privacy"), NineDText(@"about_gpl_text")];
    for (NSUInteger i = 0; i < titles.count; i++) {
        [stack addArrangedSubview:[self linkButtonWithTitle:titles[i] tag:(NSInteger)i action:@selector(linkTapped:)]];
    }
    // Notices of the components built into the app (Tailscale, Go...): inside the app, so
    // they can be read offline
    [stack addArrangedSubview:[self linkButtonWithTitle:NineDText(@"about_licenses") tag:0 action:@selector(licensesTapped)]];

    UILayoutGuide *safeArea = self.view.safeAreaLayoutGuide;
    UILayoutGuide *contentGuide = scrollView.contentLayoutGuide;
    UILayoutGuide *frameGuide = scrollView.frameLayoutGuide;
    // As wide as allowed, up to NINED_ABOUT_MAX_WIDTH
    NSLayoutConstraint *preferredWidth = [stack.widthAnchor constraintEqualToConstant:NINED_ABOUT_MAX_WIDTH];
    preferredWidth.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        // Vertical scrolling only
        [contentGuide.widthAnchor constraintEqualToAnchor:frameGuide.widthAnchor],
        [stack.topAnchor constraintEqualToAnchor:contentGuide.topAnchor constant:NINED_ABOUT_MARGIN],
        [stack.bottomAnchor constraintEqualToAnchor:contentGuide.bottomAnchor constant:-NINED_ABOUT_MARGIN],
        [stack.centerXAnchor constraintEqualToAnchor:frameGuide.centerXAnchor],
        // Clear of the notch / rounded corners in landscape
        [stack.leadingAnchor constraintGreaterThanOrEqualToAnchor:safeArea.leadingAnchor constant:NINED_ABOUT_MARGIN],
        [stack.trailingAnchor constraintLessThanOrEqualToAnchor:safeArea.trailingAnchor constant:-NINED_ABOUT_MARGIN],
        [stack.widthAnchor constraintLessThanOrEqualToConstant:NINED_ABOUT_MAX_WIDTH],
        preferredWidth,
    ]];
}

- (UILabel *)labelWithText:(NSString *)text font:(UIFont *)font color:(UIColor *)color {
    UILabel *label = [[UILabel alloc] init];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    return label;
}

- (UIButton *)linkButtonWithTitle:(NSString *)title tag:(NSInteger)tag action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont boldSystemFontOfSize:17];
    button.titleLabel.adjustsFontSizeToFitWidth = YES;
    button.titleLabel.minimumScaleFactor = 0.7;
    button.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    button.layer.cornerRadius = 10;
    button.clipsToBounds = YES;
    button.tag = tag;
    [button.heightAnchor constraintEqualToConstant:NINED_ABOUT_BUTTON_HEIGHT].active = YES;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)linkTapped:(UIButton *)sender {
    if (sender.tag < 0 || sender.tag >= (NSInteger)_linkUrls.count) {
        return;
    }
    NSURL *url = [NSURL URLWithString:_linkUrls[(NSUInteger)sender.tag]];
    if (url != nil) {
        // An https link opens in Safari (the default browser)
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}

// NineDThirdPartyLicenses.txt (generated by ninelink/gen-licenses.py)
- (void)licensesTapped {
    if (self.navigationController.topViewController != self) {
        return; // double tap
    }
    NSString *path = [[NSBundle mainBundle] pathForResource:@"NineDThirdPartyLicenses" ofType:@"txt"];
    NSString *text = path != nil ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] : nil;
    UIViewController *vc = [[UIViewController alloc] init];
    vc.title = NineDText(@"about_licenses");
    UITextView *textView = [[UITextView alloc] init];
    textView.editable = NO;
    textView.selectable = YES;
    textView.dataDetectorTypes = UIDataDetectorTypeNone;
    textView.font = [UIFont systemFontOfSize:12];
    textView.textColor = [UIColor labelColor];
    textView.backgroundColor = [UIColor systemBackgroundColor];
    textView.textContainerInset = UIEdgeInsetsMake(16, 16, 16, 16);
    textView.text = text ?: @"-";
    vc.view = textView;
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)closeTapped {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end

#endif
