//  MainFrameViewController.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/17/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

@import ImageIO;

#import "MainFrameViewController.h"
#import "CryptoManager.h"
#import "HttpManager.h"
#import "Connection.h"
#import "StreamManager.h"
#import "Utils.h"
#import "UIComputerView.h"
#import "UIAppView.h"
#import "DataManager.h"
#import "TemporarySettings.h"
#import "WakeOnLanManager.h"
#import "AppListResponse.h"
#import "ServerInfoResponse.h"
#import "StreamFrameViewController.h"
#import "LoadingFrameViewController.h"
#import "ComputerScrollView.h"
#import "TemporaryApp.h"
#import "IdManager.h"
#import "ConnectionHelper.h"

#if !TARGET_OS_TV
#import "SettingsViewController.h"
#else
#import <sys/utsname.h>
#endif

#if TARGET_OS_IOS
#import "AppDelegate.h"
#import "NineDKeyDefaults.h"
#import "NineDMobile.h"
#import "NineDQrPayload.h"
#import "NineDQrScannerViewController.h"
#import "NineDFrame.h"
#if TARGET_OS_IOS && defined(NINED_LINK)
#import "NineDLink.h"
#import "NineDLinkViewController.h"
#endif

// 9D Mobile: QR pairing gives up after this long (like the Android app)
static const NSTimeInterval NINED_QR_PAIR_TIMEOUT_SEC = 150;
// 9D Mobile: auto start shows "not found" if the game is not started by then
static const NSTimeInterval NINED_AUTO_START_TIMEOUT_SEC = 10;
// 9D Mobile: how long auto start waits for the PCs' state when there are several
static const int NINED_AUTO_PICK_MAX_TICKS = 30;
// 9D Mobile: auto start runs at most once per app process
static BOOL sNineDAutoChainDone;

// 9D Mobile: helpers of the 9D-only lock (only the 9D game, only PCs paired with the QR code)
@interface MainFrameViewController ()
- (BOOL) nineDHostHasGame:(TemporaryHost*)host;
- (void) nineDShowLockMessage:(NSString*)message;
// Game frame (9D-build\tools\launcher\MOBILE-FRAME.md): a fresh launch asks for the frame
// first, a running session is resumed with the frame it was launched with
- (void) nineDLaunchApp:(TemporaryApp*)app view:(UIView*)view;
- (void) nineDResumeApp:(TemporaryApp*)app;
// What the stream screen learned about the PC's running app (NineDFrame notes)
- (void) nineDApplyNotedRunningApps;
- (void) nineDShowRequestedPickerForHost:(TemporaryHost*)host;
- (UIAlertAction*) nineDOpenSettingsAction;
- (void) nineDShowQrMessage:(NSString*)message openSettings:(BOOL)openSettings;
@end
#endif

#import <VideoToolbox/VideoToolbox.h>

#include <Limelight.h>

@implementation MainFrameViewController {
    NSOperationQueue* _opQueue;
    TemporaryHost* _selectedHost;
    BOOL _showHiddenApps;
    NSString* _uniqueId;
    NSData* _clientCert;
    DiscoveryManager* _discMan;
    AppAssetManager* _appManager;
    StreamConfiguration* _streamConfig;
    UIAlertController* _pairAlert;
    LoadingFrameViewController* _loadingFrame;
    UIScrollView* hostScrollView;
    FrontViewPosition currentPosition;
    NSArray* _sortedAppList;
    NSCache* _boxArtCache;
    bool _background;
    BOOL _largeAppTiles;
#if TARGET_OS_TV
    UITapGestureRecognizer* _menuRecognizer;
#endif
#if TARGET_OS_IOS
    // 9D Mobile: QR pairing
    UIBarButtonItem* _qrButton;
#if defined(NINED_LINK)
    // Opens "Play away from home" (NineDLinkViewController)
    UIBarButtonItem* _awayButton;
#endif
    BOOL _qrBusy;                   // looking for the PC of a QR code / asking the user
    TemporaryHost* _qrPairHost;     // next hostClicked: on this PC pairs with _qrPin
    NSString* _qrPin;
    BOOL _qrPairing;                // the pairing running now uses the QR code's PIN
    NSUInteger _pairGeneration;     // invalidates old pairing watchdogs
    TemporaryHost* _pairingHost;    // PC the running PairManager pairs with
    // 9D Mobile: open the game by itself on a cold start from the app icon
    BOOL _nineDAutoArmed;           // still looking for the PC to use
    TemporaryHost* _nineDAutoHost;  // PC whose fresh app list starts the game
    BOOL _nineDAutoTimeoutStarted;
    NSUInteger _nineDAutoGeneration; // invalidates old auto start timeouts
    NSTimer* _nineDAutoPickTimer;
    int _nineDAutoPickTicks;
    // 9D Mobile: the "Choose the game frame" sheet while it is up
    __weak UIAlertController* _nineDFramePicker;
#endif
}
static NSMutableSet* hostList;

- (void)startPairing:(NSString *)PIN {
    // Needs to be synchronous to ensure the alert is shown before any potential
    // failure callback could be invoked.
    dispatch_sync(dispatch_get_main_queue(), ^{
#if TARGET_OS_IOS
        // 9D Mobile: with the QR code's PIN the launcher enters it on the PC by itself
        NSUInteger generation = ++self->_pairGeneration;
        if (self->_qrPairing) {
            self->_pairAlert = [UIAlertController alertControllerWithTitle:NineDText(@"qr_title")
                                                                   message:NineDText(@"qr_pairing_auto")
                                                            preferredStyle:UIAlertControllerStyleAlert];
        }
        else {
            self->_pairAlert = [UIAlertController alertControllerWithTitle:NineDText(@"pair_pairing_title")
                                                                   message:[NSString stringWithFormat:NineDText(@"pair_pairing_msg"), PIN]
                                                            preferredStyle:UIAlertControllerStyleAlert];
        }
        [self->_pairAlert addAction:[UIAlertAction actionWithTitle:NineDText(@"nd_quit_cancel") style:UIAlertActionStyleDestructive handler:^(UIAlertAction* action) {
            self->_pairAlert = nil;
            self->_qrPairing = NO;
            self->_pairGeneration++;
            [self->_discMan startDiscovery];
            [self hideLoadingFrame: ^{
                [self showHostSelectionView];
            }];
        }]];
        if (self->_qrPairing) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NINED_QR_PAIR_TIMEOUT_SEC * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (generation == self->_pairGeneration && self->_pairAlert != nil) {
                    [self nineDQrPairTimedOut];
                }
            });
        }
#else
        self->_pairAlert = [UIAlertController alertControllerWithTitle:@"Pairing"
                                                               message:[NSString stringWithFormat:@"Enter the following PIN on the host machine: %@\n\nIf your host PC is running Sunshine, navigate to the Sunshine web UI to enter the PIN.", PIN]
                                                        preferredStyle:UIAlertControllerStyleAlert];
        [self->_pairAlert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleDestructive handler:^(UIAlertAction* action) {
            self->_pairAlert = nil;
            [self->_discMan startDiscovery];
            [self hideLoadingFrame: ^{
                [self showHostSelectionView];
            }];
        }]];
#endif
        [[self activeViewController] presentViewController:self->_pairAlert animated:YES completion:nil];
    });
}

- (void)displayPairingFailureDialog:(NSString *)message {
#if TARGET_OS_IOS
    UIAlertController* failedDialog = [UIAlertController alertControllerWithTitle:NineDText(@"pair_failed_title")
                                                                          message:message
                                                                   preferredStyle:UIAlertControllerStyleAlert];
#else
    UIAlertController* failedDialog = [UIAlertController alertControllerWithTitle:@"Pairing Failed"
                                                                          message:message
                                                                   preferredStyle:UIAlertControllerStyleAlert];
#endif
    [Utils addHelpOptionToDialog:failedDialog];
    [failedDialog addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:nil]];
    
    [_discMan startDiscovery];
    
    [self hideLoadingFrame: ^{
        [self showHostSelectionView];
        [[self activeViewController] presentViewController:failedDialog animated:YES completion:nil];
    }];
}

- (void)pairFailed:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
#if TARGET_OS_IOS
        NSString* shownMessage = message;
        if (self->_pairAlert != nil) {
            // 9D Mobile: clearer messages for the cases the user can fix
            if ([message isEqualToString:PairManagerBusyError]) {
                shownMessage = NineDText(@"pair_session_busy");
            }
            else if ([message isEqualToString:PairManagerIncorrectPinError]) {
                shownMessage = self->_qrPairing ?
                    [NSString stringWithFormat:@"%@\n\n%@", NineDText(@"pair_incorrect_pin"), NineDText(@"qr_expired")] :
                    NineDText(@"pair_incorrect_pin");
            }
            self->_qrPairing = NO;
            self->_pairGeneration++;
            [self->_pairAlert dismissViewControllerAnimated:YES completion:^{
                [self displayPairingFailureDialog:shownMessage];
            }];
            self->_pairAlert = nil;
        }
#else
        if (self->_pairAlert != nil) {
            [self->_pairAlert dismissViewControllerAnimated:YES completion:^{
                [self displayPairingFailureDialog:message];
            }];
            self->_pairAlert = nil;
        }
#endif
    });
}

- (void)pairSuccessful:(NSData*)serverCert {
    dispatch_async(dispatch_get_main_queue(), ^{
#if TARGET_OS_IOS
        // Store the cert on the PC that was paired, even if the user moved on
        TemporaryHost* pairedHost = self->_pairingHost != nil ? self->_pairingHost : self->_selectedHost;
        pairedHost.serverCert = serverCert;
        self->_pairingHost = nil;
        self->_qrPairing = NO;
        self->_pairGeneration++;
        if (self->_pairAlert == nil && pairedHost != self->_selectedHost) {
            // Pairing was abandoned (cancel or QR timeout) and the user is elsewhere
            [self->_discMan startDiscovery];
            return;
        }
#else
        // Store the cert from pairing with the host
        self->_selectedHost.serverCert = serverCert;
#endif

        [self->_pairAlert dismissViewControllerAnimated:YES completion:nil];
        self->_pairAlert = nil;
        
        [self->_discMan startDiscovery];
        [self alreadyPaired];
    });
}

- (void)disableUpButton {
#if !TARGET_OS_TV
    [self->_upButton setTitle:nil];
    self->_upButton.hidden = YES;
#endif
}

- (void)enableUpButton {
#if TARGET_OS_IOS
    [self->_upButton setTitle:NineDText(@"hosts_button")];
    self->_upButton.hidden = NO;
#elif !TARGET_OS_TV
    [self->_upButton setTitle:@"Hosts"];
    self->_upButton.hidden = NO;
#endif
}

- (void)configureNavigationBarAppearance {
    UINavigationBar *navigationBar = self.navigationController.navigationBar;
    navigationBar.translucent = YES;
    navigationBar.tintColor = [UIColor whiteColor];

#if !TARGET_OS_TV
    // MainFrameViewController uses a dark background even when the system is in
    // Light Mode, so keep the navigation bar in Dark Mode for legibility and
    // dark translucent/Liquid Glass styling.
    navigationBar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    UINavigationBarAppearance *appearance = [[UINavigationBarAppearance alloc] init];
    [appearance configureWithDefaultBackground];
    appearance.backgroundEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
    // Match Moonlight's dark charcoal palette (#1F2124) with translucency so the
    // bar stays clearly distinct from the gray canvas on both Hosts and App Grid.
    appearance.backgroundColor = [UIColor colorWithRed:0.122 green:0.129 blue:0.141 alpha:0.85];
    appearance.shadowColor = [UIColor colorWithWhite:1.0 alpha:0.15];
    appearance.titleTextAttributes = @{ NSForegroundColorAttributeName: [UIColor whiteColor] };

    navigationBar.standardAppearance = appearance;
    navigationBar.compactAppearance = appearance;
    navigationBar.scrollEdgeAppearance = appearance;
    navigationBar.compactScrollEdgeAppearance = appearance;
#else
    // tvOS doesn't support UINavigationBarAppearance
    navigationBar.barTintColor = [UIColor colorWithRed:0.122 green:0.129 blue:0.141 alpha:1.0];
    navigationBar.titleTextAttributes = @{ NSForegroundColorAttributeName: [UIColor whiteColor] };
#endif
}

- (CGRect)hostScrollViewFrame {
    // With a translucent navigation bar, the collection view extends full-screen
    // and its top adjustedContentInset places content y=0 right below the bar.
    UIEdgeInsets safeAreaInsets = self.view.safeAreaInsets;
    CGFloat height = MAX(0, self.view.bounds.size.height - safeAreaInsets.top - safeAreaInsets.bottom);
    return CGRectMake(0, 0, self.view.bounds.size.width, height);
}

- (void)updateTitle {
    if (_selectedHost != nil) {
        self.title = _selectedHost.name;
    }
#if TARGET_OS_IOS
    else if ([hostList count] == 0) {
        self.title = NineDText(@"searching_pc_title");
    }
    else {
        self.title = NineDText(@"select_host_title");
    }
#else
    else if ([hostList count] == 0) {
        self.title = @"Searching for PCs on your network...";
    }
    else {
        self.title = @"Select Host";
    }
#endif
}

- (void)alreadyPaired {
    BOOL usingCachedAppList = false;
    
    // Capture the host here because it can change once we
    // leave the main thread
    TemporaryHost* host = _selectedHost;
    if (host == nil) {
        // 9D Mobile: also called from a background queue (hostClicked, PairManager)
        dispatch_async(dispatch_get_main_queue(), ^{
            [self hideLoadingFrame: nil];
        });
        return;
    }

#if TARGET_OS_IOS
    // 9D Mobile: the PC is online and paired, so the auto start clock starts now
    dispatch_async(dispatch_get_main_queue(), ^{
        [self nineDStartAutoTimeoutForHost:host];
    });
#endif

    if ([host.appList count] > 0) {
        usingCachedAppList = true;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (host != self->_selectedHost) {
                [self hideLoadingFrame: nil];
                return;
            }
            
            [self updateAppsForHost:host];
            [self hideLoadingFrame: nil];
        });
    }
    Log(LOG_I, @"Using cached app list: %d", usingCachedAppList);
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        // Exempt this host from discovery while handling the applist query
        [self->_discMan pauseDiscoveryForHost:host];
        
        AppListResponse* appListResp = [ConnectionHelper getAppListForHost:host];
        
        [self->_discMan resumeDiscoveryForHost:host];

        if (![appListResp isStatusOk] || [appListResp getAppList] == nil) {
            Log(LOG_W, @"Failed to get applist: %@", appListResp.statusMessage);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (host != self->_selectedHost) {
                    [self hideLoadingFrame: nil];
                    return;
                }
                
                UIAlertController* applistAlert = [UIAlertController alertControllerWithTitle:NINED_TEXT(@"conn_interrupted_title", @"Connection Interrupted")
                                                                                      message:appListResp.statusMessage
                                                                               preferredStyle:UIAlertControllerStyleAlert];
                [Utils addHelpOptionToDialog:applistAlert];
                [applistAlert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:nil]];
                [self hideLoadingFrame: ^{
                    [self showHostSelectionView];
                    [[self activeViewController] presentViewController:applistAlert animated:YES completion:nil];
                }];
                host.state = StateOffline;
            });
        } else {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self updateApplist:[appListResp getAppList] forHost:host];

                if (host != self->_selectedHost) {
                    [self hideLoadingFrame: nil];
                    return;
                }

#if TARGET_OS_IOS
                // 9D Mobile: a PC without the 9D game has nothing to show: say so and go back
                if (![self nineDHostHasGame:host]) {
                    Log(LOG_W, @"9D lock: no 9D app on %@", host.name);
                    [self hideLoadingFrame: ^{
                        [self showHostSelectionView];
                        [self nineDShowLockMessage:NineDText(@"nd_pc_no_9d")];
                    }];
                    return;
                }
#endif

                [self updateAppsForHost:host];
                [self->_appManager stopRetrieving];
                [self->_appManager retrieveAssetsFromHost:host];
#if TARGET_OS_IOS
                // 9D Mobile: only a fresh app list may start the game by itself
                [self hideLoadingFrame: ^{
                    [self nineDTryAutoStartForHost:host];
                    // A resume that found the game not running asks for the frame now
                    [self nineDShowRequestedPickerForHost:host];
                }];
#else
                [self hideLoadingFrame: nil];
#endif
            });
        }
    });
}

- (void) updateAppEntry:(TemporaryApp*)app forHost:(TemporaryHost*)host {
    DataManager* database = [[DataManager alloc] init];
    NSMutableSet* newHostAppList = [NSMutableSet setWithSet:host.appList];

    for (TemporaryApp* savedApp in newHostAppList) {
        if ([app.id isEqualToString:savedApp.id]) {
            savedApp.name = app.name;
            savedApp.hdrSupported = app.hdrSupported;
            savedApp.hidden = app.hidden;
            
            host.appList = newHostAppList;

            [database updateAppsForExistingHost:host];
            return;
        }
    }
}
    
- (void) updateApplist:(NSSet*) newList forHost:(TemporaryHost*)host {
    DataManager* database = [[DataManager alloc] init];
    NSMutableSet* newHostAppList = [NSMutableSet setWithSet:host.appList];
    
    for (TemporaryApp* app in newList) {
        BOOL appAlreadyInList = NO;
        for (TemporaryApp* savedApp in newHostAppList) {
            if ([app.id isEqualToString:savedApp.id]) {
                savedApp.name = app.name;
                savedApp.hdrSupported = app.hdrSupported;
                // Don't propagate hidden, because we want the local data to prevail
                appAlreadyInList = YES;
                break;
            }
        }
        if (!appAlreadyInList) {
            app.host = host;
            [newHostAppList addObject:app];
        }
    }
    
    BOOL appWasRemoved;
    do {
        appWasRemoved = NO;
        
        for (TemporaryApp* app in newHostAppList) {
            appWasRemoved = YES;
            for (TemporaryApp* mergedApp in newList) {
                if ([mergedApp.id isEqualToString:app.id]) {
                    appWasRemoved = NO;
                    break;
                }
            }
            if (appWasRemoved) {
                // Removing the app mutates the list we're iterating (which isn't legal).
                // We need to jump out of this loop and restart enumeration.
                
                [newHostAppList removeObject:app];
                
                // It's important to remove the app record from the database
                // since we'll have a constraint violation now that appList
                // doesn't have this app in it.
                [database removeApp:app];
                
                break;
            }
        }
        
        // Keep looping until the list is no longer being mutated
    } while (appWasRemoved);
    
    host.appList = newHostAppList;

    [database updateAppsForExistingHost:host];
    
    // This host may be eligible for a shortcut now that the app list
    // has been populated
    [self updateHostShortcuts];
}

- (void)showHostSelectionView {
#if TARGET_OS_TV
    // Remove the menu button intercept to allow the app to exit
    // when at the host selection view.
    [self.navigationController.view removeGestureRecognizer:_menuRecognizer];
#endif
    
    [_appManager stopRetrieving];
    _showHiddenApps = NO;
    _selectedHost = nil;
    _sortedAppList = nil;

#if TARGET_OS_IOS
    // 9D Mobile: back on the PC list, so no game may start by itself any more
    [self nineDCancelAutoStart];
#endif

    [self updateTitle];
    [self disableUpButton];
    
    [self.collectionView reloadData];
    [self.collectionView setContentOffset:CGPointMake(0, -self.collectionView.adjustedContentInset.top) animated:NO];
    [self.view addSubview:hostScrollView];
}

- (void) receivedAssetForApp:(TemporaryApp*)app {
    // Update the box art cache now so we don't have to do it
    // on the main thread
    [self updateBoxArtCacheForApp:app];
    
    dispatch_async(dispatch_get_main_queue(), ^{
        [self.collectionView reloadData];
    });
}

- (void)displayDnsFailedDialog {
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:NINED_TEXT(@"net_error_title", @"Network Error")
                                                                   message:NINED_TEXT(@"err_dns_failed", @"Failed to resolve host.")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [Utils addHelpOptionToDialog:alert];
    [alert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:nil]];
    [[self activeViewController] presentViewController:alert animated:YES completion:nil];
}

- (void) hostClicked:(TemporaryHost *)host view:(UIView *)view {
    // Treat clicks on offline hosts to be long clicks
    // This shows the context menu with wake, delete, etc. rather
    // than just hanging for a while and failing as we would in this
    // code path.
    if (host.state != StateOnline && view != nil) {
        [self hostLongClicked:host view:view];
        return;
    }
    
    Log(LOG_D, @"Clicked host: %@", host.name);
#if TARGET_OS_IOS
    // 9D Mobile: a QR code chose this PC: pair with its PIN if pairing is needed
    NSString* presetPin = (host == _qrPairHost) ? _qrPin : nil;
    _qrPairHost = nil;
    _qrPin = nil;
    if (view != nil && host != _nineDAutoHost) {
        // The user picked a PC: no game starts by itself any more
        [self nineDCancelAutoStart];
    }
#endif
    _selectedHost = host;
    [self updateTitle];
    [self enableUpButton];
    [self disableNavigation];
    
#if TARGET_OS_TV
    // Intercept the menu key to go back to the host page
    [self.navigationController.view addGestureRecognizer:_menuRecognizer];
#endif
    
    // If we are online, paired, and have a cached app list, skip straight
    // to the app grid without a loading frame. This is the fast path that users
    // should hit most. Check for a valid view because we don't want to hit the fast
    // path after coming back from streaming, since we need to fetch serverinfo too
    // so that our active game data is correct.
    BOOL tunnelOpening = NO;
#if TARGET_OS_IOS && defined(NINED_LINK)
    // 9D Remote "Play away from home": the tunnel is being opened again (back from the
    // background), so the cached list would only lead to a failed connection: take the path
    // with the loading frame, which waits for the tunnel
    tunnelOpening = [NineDLink isLoopbackAddress:host.activeAddress] && [NineDLink isProxyOpening];
#endif
    if (host.state == StateOnline && host.pairState == PairStatePaired && host.appList.count > 0 && view != nil && !tunnelOpening) {
        [self alreadyPaired];
        return;
    }
    
    [self showLoadingFrame: ^{
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            // Wait for the PC's status to be known
            while (host.state == StateUnknown) {
                sleep(1);
            }
            
            // Don't bother polling if the server is already offline
            if (host.state == StateOffline) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self hideLoadingFrame:^{
                        [self showHostSelectionView];
                    }];
                });
                return;
            }
            
#if TARGET_OS_IOS && defined(NINED_LINK)
            // 9D Remote "Play away from home": after a return to the foreground the tunnel is
            // opened again, which takes a few seconds. Wait for it (or for discovery to find
            // the PC on the LAN) instead of reporting a failed connection at once.
            for (int i = 0; i < 40 && [NineDLink isLoopbackAddress:host.activeAddress] && [NineDLink isProxyOpening]; i++) {
                usleep(200 * 1000);
            }
#endif
            HttpManager* hMan = [[HttpManager alloc] initWithHost:host];
            ServerInfoResponse* serverInfoResp = [[ServerInfoResponse alloc] init];

            // Exempt this host from discovery while handling the serverinfo request
            [self->_discMan pauseDiscoveryForHost:host];
            [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResp withUrlRequest:[hMan newServerInfoRequest:false]
                                                                fallbackError:401 fallbackRequest:[hMan newHttpServerInfoRequest]]];
            [self->_discMan resumeDiscoveryForHost:host];
            
            if (![serverInfoResp isStatusOk]) {
                Log(LOG_W, @"Failed to get server info: %@", serverInfoResp.statusMessage);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (host != self->_selectedHost) {
                        [self hideLoadingFrame:nil];
                        return;
                    }
                    
                    UIAlertController* applistAlert = [UIAlertController alertControllerWithTitle:NINED_TEXT(@"conn_failed_title", @"Connection Failed")
                                                                            message:serverInfoResp.statusMessage
                                                                                   preferredStyle:UIAlertControllerStyleAlert];
                    [Utils addHelpOptionToDialog:applistAlert];
                    [applistAlert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:nil]];
                    
                    // Only display an alert if this was the result of a real
                    // user action, not just passively entering the foreground again
                    [self hideLoadingFrame: ^{
                        [self showHostSelectionView];
                        if (view != nil) {
                            [[self activeViewController] presentViewController:applistAlert animated:YES completion:nil];
                        }
                    }];
                    
                    host.state = StateOffline;
                });
            } else {
                // Update the host object with this data
                [serverInfoResp populateHost:host];
                [hMan setUseTrueUid:!host.isNvidiaServerSoftware];
                if (host.pairState == PairStatePaired) {
                    Log(LOG_I, @"Already Paired");
                    [self alreadyPaired];
                }
                // Only pair when this was the result of explicit user action
                else if (view != nil) {
#if TARGET_OS_IOS && defined(NINED_LINK)
                    // 9D Remote "Play away from home": never pair through the tunnel; pair at
                    // home on the PC's Wi-Fi
                    if ([NineDLink isLoopbackAddress:host.activeAddress]) {
                        Log(LOG_I, @"9D away: refusing to pair %@ through the tunnel", host.name);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            [self hideLoadingFrame:^{
                                [self showHostSelectionView];
                                [self nineDShowLockMessage:[NineDLink text:@"pair_blocked"]];
                            }];
                        });
                        return;
                    }
#endif
#if TARGET_OS_IOS
                    // 9D Mobile: pairing only with the PIN of the 9D launcher's QR code
                    if (presetPin == nil) {
                        Log(LOG_I, @"9D lock: %@ is not paired, the launcher's QR code is needed", host.name);
                        dispatch_async(dispatch_get_main_queue(), ^{
                            [self hideLoadingFrame:^{
                                [self showHostSelectionView];
                                [self nineDShowLockMessage:NineDText(@"nd_pair_need_qr")];
                            }];
                        });
                        return;
                    }
#endif
                    Log(LOG_I, @"Trying to pair");
                    // Polling the server while pairing causes the server to screw up
                    [self->_discMan stopDiscoveryBlocking];
#if TARGET_OS_IOS
                    // startPairing reads _qrPairing on the main thread (dispatch_sync).
                    // The phone's name (sent for a manual pairing) is read there too: UIDevice is main-thread only.
                    __block NSString* deviceName = nil;
                    dispatch_sync(dispatch_get_main_queue(), ^{
                        self->_qrPairing = (presetPin != nil);
                        self->_pairingHost = host;
                        deviceName = [UIDevice currentDevice].name;
                    });
                    PairManager* pMan = [[PairManager alloc] initWithManager:hMan clientCert:self->_clientCert callback:self presetPin:presetPin deviceName:deviceName];
#else
                    PairManager* pMan = [[PairManager alloc] initWithManager:hMan clientCert:self->_clientCert callback:self];
#endif
                    [self->_opQueue addOperation:pMan];
                }
                else {
                    // Not user action, so just return to host screen
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [self hideLoadingFrame:^{
                            [self showHostSelectionView];
                        }];
                    });
                }
            }
        });
    }];
}

- (UIViewController*) activeViewController {
    UIWindow *window = self.view.window;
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
    UIViewController *topController = window.rootViewController;

    while (topController.presentedViewController) {
        topController = topController.presentedViewController;
    }

    return topController;
}

- (void)hostLongClicked:(TemporaryHost *)host view:(UIView *)view {
    Log(LOG_D, @"Long clicked host: %@", host.name);
    NSString* message;
    
    switch (host.state) {
        case StateOffline:
            message = NINED_TEXT(@"host_offline", @"Offline");
#if TARGET_OS_IOS
            // 9D Mobile: say why, as far as it is known. A PC scanned by an older build while
            // Tailscale was on has only Tailscale addresses: only a new scan gives it a LAN one
            if (![Utils isPrivateLanAddress:host.localAddress] && ![Utils isPrivateLanAddress:host.address]) {
                message = [NSString stringWithFormat:@"%@\n\n%@", message, NineDText(@"offline_no_lan_address")];
            }
            else if (host.nineDLanDenied) {
                message = [NSString stringWithFormat:@"%@\n\n%@", message, NineDText(@"lan_denied")];
            }
#if defined(NINED_LINK)
            else if (![NineDLink isEnabled] || [NineDLink chosenPcId] == nil) {
                message = [NSString stringWithFormat:@"%@\n\n%@", message, NineDText(@"offline_other_network")];
            }
#endif
#endif
            break;

        case StateOnline:
            if (host.pairState == PairStatePaired) {
                message = NINED_TEXT(@"host_online_paired", @"Online - Paired");
            }
            else {
                message = NINED_TEXT(@"host_online_unpaired", @"Online - Not Paired");
            }
            break;

        case StateUnknown:
            message = NINED_TEXT(@"host_connecting", @"Connecting");
            break;
            
        default:
            break;
    }
    
    UIAlertController* longClickAlert = [UIAlertController alertControllerWithTitle:host.name message:message preferredStyle:UIAlertControllerStyleActionSheet];
#if TARGET_OS_IOS
    if (host.state == StateOffline && host.nineDLanDenied) {
        [longClickAlert addAction:[self nineDOpenSettingsAction]];
    }
#endif
    if (host.state != StateOnline) {
        [longClickAlert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"host_wake", @"Wake PC") style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            UIAlertController* wolAlert = [UIAlertController alertControllerWithTitle:@"Wake-On-LAN" message:@"" preferredStyle:UIAlertControllerStyleAlert];
            [wolAlert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:nil]];
            if (host.mac == nil || [host.mac isEqualToString:@"00:00:00:00:00:00"]) {
                wolAlert.message = NINED_TEXT(@"wol_no_mac", @"Host MAC unknown, unable to send WOL Packet");
            } else {
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                    [WakeOnLanManager wakeHost:host];
                });
                wolAlert.message = NINED_TEXT(@"wol_sent", @"Successfully sent wake-up request. It may take a few moments for the PC to wake. If it never wakes up, ensure it's properly configured for Wake-on-LAN.");
            }
            [[self activeViewController] presentViewController:wolAlert animated:YES completion:nil];
        }]];
    }
    else if (host.pairState == PairStatePaired) {
#if !TARGET_OS_IOS
        // 9D Mobile: no "View All Apps" on iOS, the app only ever shows the 9D game
        [longClickAlert addAction:[UIAlertAction actionWithTitle:@"View All Apps" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            self->_showHiddenApps = YES;
            [self hostClicked:host view:view];
        }]];
#endif

        // 9D Mobile: no NVIDIA GameStream entry on iOS (the 9D launcher hosts the game with Sunshine)
#if !TARGET_OS_TV && !TARGET_OS_IOS
        if (host.isNvidiaServerSoftware) {
            [longClickAlert addAction:[UIAlertAction actionWithTitle:@"NVIDIA GameStream End-of-Service" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
                [Utils launchUrl:@"https://github.com/moonlight-stream/moonlight-docs/wiki/NVIDIA-GameStream-End-Of-Service-Announcement-FAQ"];
            }]];
        }
#endif
    }
    [longClickAlert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"net_test_button", @"Test Network") style:UIAlertActionStyleDefault handler:^(UIAlertAction* action) {
        [self showLoadingFrame:^{
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                // Perform the network test on a GCD worker thread. It may take a while.
                unsigned int portTestResult = LiTestClientConnectivity(CONN_TEST_SERVER, 443, ML_PORT_FLAG_ALL);
                dispatch_sync(dispatch_get_main_queue(), ^{
                    [self hideLoadingFrame:^{
                        NSString* message;
                        
                        NSString* netTestTitle = @"Network Test Complete";
#if TARGET_OS_IOS
                        // 9D Mobile: neutral wording, in the device's language
                        netTestTitle = NineDText(@"net_test_title");
                        if (portTestResult == 0) {
                            message = NineDText(@"net_test_ok");
                        }
                        else if (portTestResult == ML_TEST_RESULT_INCONCLUSIVE) {
                            message = NineDText(@"net_test_inconclusive");
                        }
                        else {
                            char blockedPorts[512];
                            LiStringifyPortFlags(portTestResult, "\n", blockedPorts, sizeof(blockedPorts));
                            message = [NSString stringWithFormat:NineDText(@"net_test_blocked"), [NSString stringWithUTF8String:blockedPorts]];
                        }
#else
                        if (portTestResult == 0) {
                            message = @"This network does not appear to be blocking Moonlight. If you still have trouble connecting, check your PC's firewall settings.\n\nVisit the Moonlight Setup Guide on GitHub for additional setup help and troubleshooting steps.";
                        }
                        else if (portTestResult == ML_TEST_RESULT_INCONCLUSIVE) {
                            message = @"The network test could not be performed because none of Moonlight's connection testing servers were reachable. Check your Internet connection or try again later.";
                        }
                        else {
                            char blockedPorts[512];
                            LiStringifyPortFlags(portTestResult, "\n", blockedPorts, sizeof(blockedPorts));
                            message = [NSString stringWithFormat:@"Your current network connection seems to be blocking Moonlight. Streaming may not work while connected to this network.\n\nThe following network ports were blocked:\n%s", blockedPorts];
                        }
#endif

                        UIAlertController* netTestAlert = [UIAlertController alertControllerWithTitle:netTestTitle message:message preferredStyle:UIAlertControllerStyleAlert];
                        [netTestAlert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:nil]];
                        [[self activeViewController] presentViewController:netTestAlert animated:YES completion:nil];
                    }];
                });
            });
        }];
    }]];
#if !TARGET_OS_TV
    if (host.state != StateOnline) {
        // 9D Mobile: no NVIDIA GameStream entry on iOS (the 9D launcher hosts the game with Sunshine)
#if !TARGET_OS_IOS
        [longClickAlert addAction:[UIAlertAction actionWithTitle:@"NVIDIA GameStream End-of-Service" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [Utils launchUrl:@"https://github.com/moonlight-stream/moonlight-docs/wiki/NVIDIA-GameStream-End-Of-Service-Announcement-FAQ"];
        }]];
#endif
#if TARGET_OS_IOS
        // 9D Mobile: help is the 9D website (same page as the Android app's Help)
        [longClickAlert addAction:[UIAlertAction actionWithTitle:NineDText(@"conn_help") style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [Utils launchUrl:NINED_URL_HELP];
        }]];
#else
        [longClickAlert addAction:[UIAlertAction actionWithTitle:@"Connection Help" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
            [Utils launchUrl:@"https://github.com/moonlight-stream/moonlight-docs/wiki/Troubleshooting"];
        }]];
#endif
    }
#endif
#if TARGET_OS_IOS && defined(NINED_LINK)
    // 9D Remote: "Play away from home" (embedded Tailscale), for any PC state
    [longClickAlert addAction:[UIAlertAction actionWithTitle:[NineDLink text:@"title"] style:UIAlertActionStyleDefault handler:^(UIAlertAction* action) {
        [NineDLinkViewController presentFrom:[self activeViewController]];
    }]];
#endif
    [longClickAlert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"host_remove", @"Remove Host") style:UIAlertActionStyleDestructive handler:^(UIAlertAction* action) {
        [self->_discMan removeHostFromDiscovery:host];
        DataManager* dataMan = [[DataManager alloc] init];
        [dataMan removeHost:host];
        @synchronized(hostList) {
            [hostList removeObject:host];
            [self updateAllHosts:[hostList allObjects]];
        }
        
    }]];
    [longClickAlert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_cancel", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    
    // required for iPad support of UIAlertSheet
    [self nineDAnchorSheet:longClickAlert toView:view];
    [[self activeViewController] presentViewController:longClickAlert animated:YES completion:nil];
}

#if TARGET_OS_IOS
// 9D Mobile: this app's page in the Settings app (Local Network, Camera)
- (UIAlertAction*) nineDOpenSettingsAction {
    return [UIAlertAction actionWithTitle:NineDText(@"qr_open_settings") style:UIAlertActionStyleDefault handler:^(UIAlertAction* action) {
        [Utils launchUrl:UIApplicationOpenSettingsURLString];
    }];
}
#endif

// 9D Mobile: an action sheet is a popover on an iPad and UIKit raises an exception when it has
// no anchor. The tapped view can be nil or gone (the PC list / app grid was redrawn meanwhile):
// then the sheet is anchored to the center of the screen.
- (void) nineDAnchorSheet:(UIAlertController*)sheet toView:(UIView*)view {
    if (view == nil || view.window == nil) {
        view = [self activeViewController].view;
    }
    sheet.popoverPresentationController.sourceView = view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(view.bounds.size.width / 2.0, view.bounds.size.height / 2.0, 1.0, 1.0);
}

- (void) addHostClicked {
    Log(LOG_D, @"Clicked add host");
#if TARGET_OS_IOS
    // 9D Mobile: no "Add PC by IP address" (and no add tile, see updateHosts):
    // PCs are added only with the 9D launcher's QR code
    [self nineDShowLockMessage:NineDText(@"nd_add_pc_qr_only")];
#else
    UIAlertController* alertController = [UIAlertController alertControllerWithTitle:@"Add Host Manually" message:@"If Moonlight doesn't find your local gaming PC automatically,\nenter the IP address of your PC" preferredStyle:UIAlertControllerStyleAlert];
    [alertController addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    [alertController addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
        NSString* hostAddress = [((UITextField*)[[alertController textFields] objectAtIndex:0]).text trim];
        [self showLoadingFrame:^{
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
                [self->_discMan discoverHost:hostAddress withCallback:^(TemporaryHost* host, NSString* error){
                    if (host != nil) {
                        dispatch_async(dispatch_get_main_queue(), ^{
                            [self hideLoadingFrame:^{
                                @synchronized(hostList) {
                                    [hostList addObject:host];
                                }
                                [self updateHosts];
                            }];
                        });
                    } else {
                        unsigned int portTestResults = LiTestClientConnectivity(CONN_TEST_SERVER, 443,
                                                                                ML_PORT_FLAG_TCP_47984 | ML_PORT_FLAG_TCP_47989);
                        if (portTestResults != ML_TEST_RESULT_INCONCLUSIVE && portTestResults != 0) {
                            error = [error stringByAppendingString:@"\n\nYour device's network connection is blocking Moonlight. Streaming may not work while connected to this network."];
                        }
                        
                        UIAlertController* hostNotFoundAlert = [UIAlertController alertControllerWithTitle:@"Add Host Manually" message:error preferredStyle:UIAlertControllerStyleAlert];
                        [Utils addHelpOptionToDialog:hostNotFoundAlert];
                        [hostNotFoundAlert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
                        dispatch_async(dispatch_get_main_queue(), ^{
                            [self hideLoadingFrame:^{
                                [[self activeViewController] presentViewController:hostNotFoundAlert animated:YES completion:nil];
                            }];
                        });
                    }
                }];
            });
        }];
    }]];
    [alertController addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
        textField.spellCheckingType = UITextSpellCheckingTypeNo;
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.smartDashesType = UITextSmartDashesTypeNo;
        textField.smartQuotesType = UITextSmartQuotesTypeNo;
        textField.smartInsertDeleteType = UITextSmartInsertDeleteTypeNo;
        textField.inlinePredictionType = UITextInlinePredictionTypeNo;
    }];
    [[self activeViewController] presentViewController:alertController animated:YES completion:nil];
#endif
}

// Returns NO (and starts nothing) when the app may not be streamed.
// 9D Mobile: on iOS this is a stream whose game frame is unknown (see nineDFrame below).
- (BOOL) prepareToStreamApp:(TemporaryApp *)app {
    return [self prepareToStreamApp:app nineDFrame:nil];
}

// 9D Mobile: nineDFrame = NineDFrameFit ("Fit the phone screen"), "WxH" (exact game frame),
// or nil when resuming a session whose frame is unknown (16:9 shown whole, never cropped).
// Ignored outside iOS.
- (BOOL) prepareToStreamApp:(TemporaryApp *)app nineDFrame:(NSString *)nineDFrame {
#if TARGET_OS_IOS
    // 9D Mobile: single choke point of the 9D-only lock in the UI (tap, long press menu,
    // quit and start, auto start). StreamManager checks the PC's fresh app list again.
    if (app == nil || ![NineDMobile isNineDAppName:app.name]) {
        Log(LOG_W, @"9D lock: refusing to stream %@", app.name);
        _streamConfig = nil;
        [NineDMobile showToast:NineDText(@"nd_only_9d")];
        return NO;
    }
#endif
    _streamConfig = [[StreamConfiguration alloc] init];
    _streamConfig.host = app.host.activeAddress;
    _streamConfig.httpsPort = app.host.httpsPort;
    _streamConfig.appID = app.id;
    _streamConfig.appName = app.name;
    _streamConfig.serverCert = app.host.serverCert;
    
    DataManager* dataMan = [[DataManager alloc] init];
    TemporarySettings* streamSettings = [dataMan getSettings];
    
    _streamConfig.frameRate = [streamSettings.framerate intValue];
    // Don't stream more FPS than the display can show. The main screen isn't
    // necessarily the one we're on (like with the inner display of iPhone Duo).
    UIScreen* screen = self.view.window.windowScene.screen ?: [UIScreen mainScreen];
    if (_streamConfig.frameRate > screen.maximumFramesPerSecond) {
        _streamConfig.frameRate = (int)screen.maximumFramesPerSecond;
        Log(LOG_W, @"Clamping FPS to maximum refresh rate: %d", _streamConfig.frameRate);
    }
    
    if (streamSettings.resolutionMode == RESOLUTION_MODE_FULL ||
        streamSettings.resolutionMode == RESOLUTION_MODE_SAFE_AREA) {
        // Match the display we're about to stream on
        CGSize displayResolution = [Utils getDisplayResolutionForWindow:self.view.window
                                                               safeArea:streamSettings.resolutionMode == RESOLUTION_MODE_SAFE_AREA];
        _streamConfig.width = displayResolution.width;
        _streamConfig.height = displayResolution.height;
        Log(LOG_I, @"Matching display resolution: %dx%d", _streamConfig.width, _streamConfig.height);
    }
    else {
        _streamConfig.height = [streamSettings.height intValue];
        _streamConfig.width = [streamSettings.width intValue];
    }
#if TARGET_OS_TV
    // Don't allow streaming 4K on the Apple TV HD
    struct utsname systemInfo;
    uname(&systemInfo);
    if (strcmp(systemInfo.machine, "AppleTV5,3") == 0 && _streamConfig.height >= 2160) {
        Log(LOG_W, @"4K streaming not supported on Apple TV HD");
        _streamConfig.width = 1920;
        _streamConfig.height = 1080;
    }
#endif
    
    _streamConfig.bitRate = [streamSettings.bitrate intValue];

#if TARGET_OS_IOS
    // 9D Mobile: the game frame (MOBILE-FRAME.md) decides the stream size. Up to 60 FPS
    // (not more than the screen shows) in every frame.
    int nineDFps = (int)MIN((NSInteger)60, screen.maximumFramesPerSecond);
    if (nineDFps <= 0) {
        nineDFps = 60;
    }
    int frameWidth = 0;
    int frameHeight = 0;
    BOOL exactFrame = [NineDFrame parseFrame:nineDFrame width:&frameWidth height:&frameHeight];
    _streamConfig.nineDFrame = [NineDFrame isValidFrame:nineDFrame] ? nineDFrame : nil;
    _streamConfig.nineDPcUuid = app.host.uuid;
    _streamConfig.nineDExactFrame = exactFrame;
    // Exact frame, or the frame of a resumed session is unknown: the whole video, never cropped
    _streamConfig.nineDWholeFrame = exactFrame || _streamConfig.nineDFrame == nil;

    if (exactFrame) {
        // The stream is exactly the game frame; the 9D launcher switches the PC screen to it
        // and the phone shows it at its own shape (gcmap bit 31, see HttpManager)
        _streamConfig.width = frameWidth;
        _streamConfig.height = frameHeight;
        _streamConfig.frameRate = nineDFps;
        // 10 Mbps per 30 FPS at 1080p, scaled by the pixel count, at least the 720p rate (5 per 30 FPS)
        double kbps = 10000.0 * nineDFps / 30.0 * ((double)frameWidth * frameHeight) / (1920.0 * 1080.0);
        double minKbps = 5000.0 * nineDFps / 30.0;
        _streamConfig.bitRate = (int)lround(MAX(kbps, minKbps));
        _streamConfig.clientAspectMilli = (int)lround(1000.0 * frameWidth / frameHeight);
        Log(LOG_I, @"9D exact game frame: %dx%d %d FPS %d kbps",
            _streamConfig.width, _streamConfig.height, _streamConfig.frameRate, _streamConfig.bitRate);
    }
    else {
        // "Fit the phone screen" (and unknown frame): 1080p on phones whose screen has at
        // least 1920 pixels on its long side, 720p otherwise, with Moonlight's default bitrate
        CGSize nativeSize = screen.nativeBounds.size;
        BOOL fullHd = MAX(nativeSize.width, nativeSize.height) >= 1920;
        _streamConfig.width = fullHd ? 1920 : 1280;
        _streamConfig.height = fullHd ? 1080 : 720;
        _streamConfig.frameRate = nineDFps;
        // Same table as SettingsViewController updateBitrate: 10 (1080p) or 5 (720p) per 30 FPS
        _streamConfig.bitRate = (int)lround((fullHd ? 10.0 : 5.0) * nineDFps / 30.0) * 1000;
        Log(LOG_I, @"9D %@ frame: %dx%d %d FPS %d kbps",
            _streamConfig.nineDFrame != nil ? @"fit" : @"unknown",
            _streamConfig.width, _streamConfig.height, _streamConfig.frameRate, _streamConfig.bitRate);

        // Tell the 9D host the screen shape so the game fills it (see HttpManager gcmap).
        // Not with Stretch: the stretched video already shows the whole stream.
        if (streamSettings.videoScalingMode != VIDEO_SCALING_STRETCH) {
            UIWindow* window = self.view.window;
            CGSize screenSize = window != nil ? window.bounds.size : screen.bounds.size;
            _streamConfig.clientAspectMilli = [NineDMobile aspectMilliForSize:screenSize];
        }
        else {
            _streamConfig.clientAspectMilli = 0;
        }
    }

    // 9D Mobile: remember the PC the game runs on for the next auto start
    if ([NineDMobile isNineDAppName:app.name]) {
        [NineDMobile setLastPcUuid:app.host.uuid];
    }
#endif

    _streamConfig.optimizeGameSettings = streamSettings.optimizeGames;
    _streamConfig.playAudioOnPC = streamSettings.playAudioOnPC;
    _streamConfig.useFramePacing = streamSettings.useFramePacing;
    _streamConfig.swapABXYButtons = streamSettings.swapABXYButtons;
    
    // multiController must be set before calling getConnectedGamepadMask
    _streamConfig.multiController = streamSettings.multiController;
    _streamConfig.gamepadMask = [ControllerSupport getConnectedGamepadMask:_streamConfig];
    
    // Probe for supported channel configurations
    int physicalOutputChannels = (int)[AVAudioSession sharedInstance].maximumOutputNumberOfChannels;
    Log(LOG_I, @"Audio device supports %d channels", physicalOutputChannels);
    
    int numberOfChannels = MIN([streamSettings.audioConfig intValue], physicalOutputChannels);
    Log(LOG_I, @"Selected number of audio channels %d", numberOfChannels);
    if (numberOfChannels >= 8) {
        _streamConfig.audioConfiguration = AUDIO_CONFIGURATION_71_SURROUND;
    }
    else if (numberOfChannels >= 6) {
        _streamConfig.audioConfiguration = AUDIO_CONFIGURATION_51_SURROUND;
    }
    else {
        _streamConfig.audioConfiguration = AUDIO_CONFIGURATION_STEREO;
    }
    
    _streamConfig.serverCodecModeSupport = app.host.serverCodecModeSupport;
    
    switch (streamSettings.preferredCodec) {
        case CODEC_PREF_AV1:
            if (VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)) {
                _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_AV1_MAIN8;
            }
            // Fall-through
            
        case CODEC_PREF_AUTO:
        case CODEC_PREF_HEVC:
            if (VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
                _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_H265;
            }
            // Fall-through
            
        case CODEC_PREF_H264:
            _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_H264;
            break;
    }
    
    // HEVC is supported if the user wants it (or it's required by the chosen resolution) and the SoC supports it
    if ((_streamConfig.width > 4096 || _streamConfig.height > 4096 || streamSettings.enableHdr) && VTIsHardwareDecodeSupported(kCMVideoCodecType_HEVC)) {
        _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_H265;
        
        // HEVC Main10 is supported if the user wants it and the display supports it
        if (streamSettings.enableHdr && (AVPlayer.availableHDRModes & AVPlayerHDRModeHDR10) != 0) {
            _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_H265_MAIN10;
        }
    }
    
    // Add the AV1 Main10 format if AV1 and HDR are both enabled and supported
    if ((_streamConfig.supportedVideoFormats & VIDEO_FORMAT_MASK_AV1) && streamSettings.enableHdr &&
        VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1) && (AVPlayer.availableHDRModes & AVPlayerHDRModeHDR10) != 0) {
        _streamConfig.supportedVideoFormats |= VIDEO_FORMAT_AV1_MAIN10;
    }

    return YES;
}

- (void)appLongClicked:(TemporaryApp *)app view:(UIView *)view {
    Log(LOG_D, @"Long clicked app: %@", app.name);
    
    [_appManager stopRetrieving];
    
#if !TARGET_OS_TV
    if (currentPosition != FrontViewPositionLeft) {
        // This must not be animated because we need the position
        // to change (and notify our callback to save settings data)
        // before we call prepareToStreamApp.
        [[self revealViewController] revealToggleAnimated:NO];
    }
#endif

#if TARGET_OS_IOS
    // 9D Mobile: menus only for the 9D game (the grid shows nothing else)
    if (![NineDMobile isNineDAppName:app.name]) {
        Log(LOG_W, @"9D lock: no menu for %@", app.name);
        return;
    }
#endif

    TemporaryApp* currentApp = [self findRunningApp:app.host];

    // Upstream offers "Resume Running App" for any running app
    BOOL allowLaunchOrResume = YES;
#if TARGET_OS_IOS
    // 9D Mobile: another app running on the PC may only be quit (then the game starts),
    // never resumed
    allowLaunchOrResume = (currentApp == nil || [app.id isEqualToString:currentApp.id]);
#endif

    NSString* message;

    if (currentApp == nil || [app.id isEqualToString:currentApp.id]) {
        if (app.hidden) {
            message = NINED_TEXT(@"app_hidden", @"Hidden");
        }
        else {
            message = @"";
        }
    }
    else {
        message = [NSString stringWithFormat:NINED_TEXT(@"app_running", @"%@ is currently running"), currentApp.name];
    }
    
    UIAlertController* alertController = [UIAlertController
                                          alertControllerWithTitle: app.name
                                          message:message
                                          preferredStyle:UIAlertControllerStyleActionSheet];
    
    if (allowLaunchOrResume) {
        [alertController addAction:[UIAlertAction
                                    actionWithTitle:currentApp == nil ? NINED_TEXT(@"app_launch", @"Launch App") : ([app.id isEqualToString:currentApp.id] ? NINED_TEXT(@"app_resume", @"Resume App") : NINED_TEXT(@"app_resume_running", @"Resume Running App")) style:UIAlertActionStyleDefault handler:^(UIAlertAction* action){
#if TARGET_OS_IOS
            // 9D Mobile: a fresh launch asks for the game frame, a resume keeps the session's
            if (currentApp != nil) {
                Log(LOG_I, @"Resuming application: %@", currentApp.name);
                [self nineDResumeApp:currentApp];
            }
            else {
                Log(LOG_I, @"Launching application: %@", app.name);
                [self nineDLaunchApp:app view:view];
            }
#else
            BOOL prepared;
            if (currentApp != nil) {
                Log(LOG_I, @"Resuming application: %@", currentApp.name);
                prepared = [self prepareToStreamApp:currentApp];
            }
            else {
                Log(LOG_I, @"Launching application: %@", app.name);
                prepared = [self prepareToStreamApp:app];
            }

            if (prepared) {
                [self performSegueWithIdentifier:@"createStreamFrame" sender:nil];
            }
#endif
        }]];
    }

    if (currentApp != nil) {
        [alertController addAction:[UIAlertAction actionWithTitle:
                                    [app.id isEqualToString:currentApp.id] ? NINED_TEXT(@"app_quit", @"Quit App") : NINED_TEXT(@"app_quit_and_start", @"Quit Running App and Start") style:UIAlertActionStyleDestructive handler:^(UIAlertAction* action){
                                        Log(LOG_I, @"Quitting application: %@", currentApp.name);
                                        [self showLoadingFrame: ^{
                                            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                                                HttpManager* hMan = [[HttpManager alloc] initWithHost:app.host];
                                                HttpResponse* quitResponse = [[HttpResponse alloc] init];
                                                HttpRequest* quitRequest = [HttpRequest requestForResponse: quitResponse withUrlRequest:[hMan newQuitAppRequest]];
                                                
                                                // Exempt this host from discovery while handling the quit operation
                                                [self->_discMan pauseDiscoveryForHost:app.host];
                                                [hMan executeRequestSynchronously:quitRequest];
                                                if (quitResponse.statusCode == 200) {
                                                    ServerInfoResponse* serverInfoResp = [[ServerInfoResponse alloc] init];
                                                    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResp withUrlRequest:[hMan newServerInfoRequest:false]
                                                                                                        fallbackError:401 fallbackRequest:[hMan newHttpServerInfoRequest]]];
                                                    if (![serverInfoResp isStatusOk] || [[serverInfoResp getStringTag:@"state"] hasSuffix:@"_SERVER_BUSY"]) {
                                                        // On newer GFE versions, the quit request succeeds even though the app doesn't
                                                        // really quit if another client tries to kill your app. We'll patch the response
                                                        // to look like the old error in that case, so the UI behaves.
                                                        quitResponse.statusCode = 599;
                                                    }
                                                    else if ([serverInfoResp isStatusOk]) {
                                                        // Update the host object with this info
                                                        [serverInfoResp populateHost:app.host];
                                                    }
                                                }
                                                [self->_discMan resumeDiscoveryForHost:app.host];

                                                // If it fails, display an error and stop the current operation
                                                if (quitResponse.statusCode != 200) {
                                                    dispatch_async(dispatch_get_main_queue(), ^{
                                                        // 9D Mobile: built here, UIKit is main-thread only
                                                        UIAlertController* alert = [UIAlertController alertControllerWithTitle:NINED_TEXT(@"app_quit_failed_title", @"Quitting App Failed")
                                                                                                    message:NINED_TEXT(@"app_quit_failed_msg", @"Failed to quit app. If this app was started by "
                                                                 "another device, you'll need to quit from that device.")
                                                                                             preferredStyle:UIAlertControllerStyleAlert];
                                                        [alert addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_ok", @"OK") style:UIAlertActionStyleDefault handler:nil]];
                                                        [self updateAppsForHost:app.host];
                                                        [self hideLoadingFrame: ^{
                                                            [[self activeViewController] presentViewController:alert animated:YES completion:nil];
                                                        }];
                                                    });
                                                }
                                                else {
                                                    app.host.currentGame = @"0";
#if TARGET_OS_IOS
                                                    // 9D Mobile: the closed session's game frame is not needed any more
                                                    [NineDFrame clearSessionFrameForPc:app.host.uuid appId:currentApp.id];
#endif
                                                    dispatch_async(dispatch_get_main_queue(), ^{
#if TARGET_OS_IOS
                                                        // 9D Mobile: then start the 9D game; its frame is chosen first
                                                        if (![app.id isEqualToString:currentApp.id]) {
                                                            [self hideLoadingFrame: ^{
                                                                [self nineDLaunchApp:app view:view];
                                                            }];
                                                        }
                                                        else {
                                                            [self hideLoadingFrame:nil];
                                                        }
#else
                                                        // If it succeeds and we're to start streaming, segue to the stream
                                                        if (![app.id isEqualToString:currentApp.id] && [self prepareToStreamApp:app]) {
                                                            [self hideLoadingFrame: ^{
                                                                [self performSegueWithIdentifier:@"createStreamFrame" sender:nil];
                                                            }];
                                                        }
                                                        else {
                                                            // Otherwise, just hide the loading icon
                                                            [self hideLoadingFrame:nil];
                                                        }
#endif
                                                    });
                                                }
                                            });
                                        }];
                                        
                                    }]];
    }

#if !TARGET_OS_IOS
    // 9D Mobile: no "Hide App" / "Show App" on iOS (the grid only ever shows the 9D game)
    if (currentApp == nil || ![app.id isEqualToString:currentApp.id] || app.hidden) {
        [alertController addAction:[UIAlertAction actionWithTitle:app.hidden ? @"Show App" : @"Hide App"
                                                            style:app.hidden ? UIAlertActionStyleDefault : UIAlertActionStyleDestructive
                                                          handler:^(UIAlertAction* action) {
            app.hidden = !app.hidden;
            [self updateAppEntry:app forHost:app.host];

            // Don't call updateAppsForHost because that will nuke this
            // app immediately if we're not showing hidden apps.
        }]];
    }
#endif

    [alertController addAction:[UIAlertAction actionWithTitle:NINED_TEXT(@"nd_cancel", @"Cancel") style:UIAlertActionStyleCancel handler:nil]];

    // required for iPad support of UIAlertSheet
    [self nineDAnchorSheet:alertController toView:view];
    [[self activeViewController] presentViewController:alertController animated:YES completion:nil];
}

- (void) appClicked:(TemporaryApp *)app view:(UIView *)view {
    Log(LOG_D, @"Clicked app: %@", app.name);
#if TARGET_OS_IOS
    [self nineDCancelAutoStart];
#endif

    [_appManager stopRetrieving];
    
#if !TARGET_OS_TV
    if (currentPosition != FrontViewPositionLeft) {
        // This must not be animated because we need the position
        // to change (and notify our callback to save settings data)
        // before we call prepareToStreamApp.
        [[self revealViewController] revealToggleAnimated:NO];
    }
#endif
    
    if ([self findRunningApp:app.host]) {
        // If there's a running app, display a menu
        [self appLongClicked:app view:view];
    }
#if TARGET_OS_IOS
    else {
        // 9D Mobile: the game frame is chosen before the launch
        [self nineDLaunchApp:app view:view];
    }
#else
    else if ([self prepareToStreamApp:app]) {
        [self performSegueWithIdentifier:@"createStreamFrame" sender:nil];
    }
#endif
}

- (TemporaryApp*) findRunningApp:(TemporaryHost*)host {
    for (TemporaryApp* app in host.appList) {
        if ([app.id isEqualToString:host.currentGame]) {
            return app;
        }
    }
    return nil;
}

#if !TARGET_OS_TV
- (void)revealController:(SWRevealViewController *)revealController didMoveToPosition:(FrontViewPosition)position {
    // If we moved back to the center position, we should save the settings
    if (position == FrontViewPositionLeft) {
        [(SettingsViewController*)[revealController rearViewController] saveSettings];
    }
#if TARGET_OS_IOS
    else {
        // 9D Mobile: the user opened the settings, so do not start a game under them
        [self nineDCancelAutoStart];
    }
#endif

    currentPosition = position;
}
#endif

#if TARGET_OS_TV
- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    [self appClicked:_sortedAppList[indexPath.row] view:nil];
}
#endif

- (void)prepareForSegue:(UIStoryboardSegue *)segue sender:(id)sender {
    if ([segue.destinationViewController isKindOfClass:[StreamFrameViewController class]]) {
        StreamFrameViewController* streamFrame = segue.destinationViewController;
        streamFrame.streamConfig = _streamConfig;
    }
}

- (void) showLoadingFrame:(void (^)(void))completion {
    [_loadingFrame showLoadingFrame:completion];
}

- (void) hideLoadingFrame:(void (^)(void))completion {
    [self enableNavigation];
    [_loadingFrame dismissLoadingFrame:completion];
}

- (void)updateHostScrollViewInsets {
    if (hostScrollView == nil) {
        return;
    }

    UIEdgeInsets safeInsets = self.view.safeAreaInsets;
    CGFloat horizontalSafe = safeInsets.left + safeInsets.right;
    CGFloat availableWidth = MAX(0, hostScrollView.bounds.size.width - horizontalSafe);
    CGFloat extraHorizontal = MAX(0, (availableWidth - hostScrollView.contentSize.width) / 2.0);
    hostScrollView.contentInset = UIEdgeInsetsMake(0, safeInsets.left + extraHorizontal, 0, safeInsets.right + extraHorizontal);
}

// Adjust the subviews for the safe area on the iPhone X.
- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    
    [self updateHostScrollViewInsets];
    [self.view setNeedsLayout];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];

    // Our view can change size (like when an iPhone Duo is folded or unfolded),
    // so keep the host list sized to it and lay the hosts out again if it changes.
    CGRect hostFrame = [self hostScrollViewFrame];
    if (hostScrollView != nil && !CGRectEqualToRect(hostScrollView.frame, hostFrame)) {
        hostScrollView.frame = hostFrame;
        [self updateHosts];
    }

#if !TARGET_OS_TV
    // The app tiles are scaled when their cells are configured, so reload them
    // if a display change means we now need a different tile size.
    BOOL largeAppTiles = [self shouldUseLargeAppTiles];
    if (largeAppTiles != _largeAppTiles) {
        _largeAppTiles = largeAppTiles;
        [self.collectionView reloadData];
    }
#endif
}

#if !TARGET_OS_TV
- (BOOL)shouldUseLargeAppTiles {
    // Use iPad-sized tiles on displays that are regular-sized in both dimensions, like
    // the inner display of iPhone Duo, rather than phone-sized tiles.
    return self.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular &&
        self.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassRegular;
}

- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)collectionViewLayout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    CGSize itemSize = ((UICollectionViewFlowLayout*)collectionViewLayout).itemSize;
    if ([self shouldUseLargeAppTiles] && itemSize.width < 150) {
        // Same size as the iPad storyboard's tiles and our app views
        return CGSizeMake(150, 200);
    }
    return itemSize;
}
#endif

- (void)viewDidLoad
{
    [super viewDidLoad];

    [self configureNavigationBarAppearance];
#if TARGET_OS_TV
    UIImageSymbolConfiguration *settingsIconConfig = [UIImageSymbolConfiguration configurationWithPointSize:40 weight:UIImageSymbolWeightMedium];
    _settingsButton.image = [UIImage systemImageNamed:@"gearshape" withConfiguration:settingsIconConfig];
#else
    _settingsButton.image = [UIImage systemImageNamed:@"gearshape"];
#endif
    _settingsButton.title = nil;
    _settingsButton.accessibilityLabel = NINED_TEXT(@"nd_settings", @"Settings");
        
#if !TARGET_OS_TV
    // Set the side bar button action. When it's tapped, it'll show the sidebar.
    [_settingsButton setTarget:self.revealViewController];
    [_settingsButton setAction:@selector(revealToggle:)];
    
    // Set the host name button action. When it's tapped, it'll show the host selection view.
    [_upButton setTarget:self];
    [_upButton setAction:@selector(showHostSelectionView)];
    [self disableUpButton];
    
    // Set the gesture
    [self.view addGestureRecognizer:self.revealViewController.panGestureRecognizer];
    
    // Get callbacks associated with the viewController
    [self.revealViewController setDelegate:self];
    
    // Disable bounce-back on reveal VC otherwise the settings will snap closed
    // if the user drags all the way off the screen opposite the settings pane.
    self.revealViewController.bounceBackOnOverdraw = NO;

    // The navigation bar can sit below a reserved area at the top of the screen even
    // with the status bar hidden (like on iPhone Duo), so fill that area with the
    // navigation bar color instead of leaving a black band above the bar.
    self.navigationController.view.backgroundColor = [UIColor colorWithRed:0.122 green:0.129 blue:0.141 alpha:1.0];

#if TARGET_OS_IOS
    // 9D Mobile: "Scan QR" next to the settings button
    _qrButton = [[UIBarButtonItem alloc] initWithTitle:NineDText(@"qr_scan_button")
                                                 style:UIBarButtonItemStylePlain
                                                target:self
                                                action:@selector(nineDQrButtonTapped:)];
    _qrButton.accessibilityLabel = NineDText(@"qr_scan_button");
    NSMutableArray<UIBarButtonItem*>* leftItems = [NSMutableArray array];
    UIBarButtonItem* settingsItem = self.settingsButton;
    if (settingsItem != nil) {
        [leftItems addObject:settingsItem];
    }
    [leftItems addObject:_qrButton];
#if defined(NINED_LINK)
    // "Play away from home", also reachable before any PC is paired
    _awayButton = [[UIBarButtonItem alloc] initWithTitle:[NineDLink text:@"title"]
                                                   style:UIBarButtonItemStylePlain
                                                  target:self
                                                  action:@selector(nineDAwayButtonTapped:)];
    [leftItems addObject:_awayButton];
#endif
    self.navigationItem.leftBarButtonItems = leftItems;
#endif
#else
    // The settings button will direct the user into the Settings app on tvOS
    [_settingsButton setTarget:self];
    [_settingsButton setAction:@selector(openTvSettings:)];
    
    // Restore focus on the selected app on view controller pop navigation
    self.restoresFocusAfterTransition = NO;
    self.collectionView.remembersLastFocusedIndexPath = YES;
    
    _menuRecognizer = [[UITapGestureRecognizer alloc] init];
    [_menuRecognizer addTarget:self action: @selector(showHostSelectionView)];
    _menuRecognizer.allowedPressTypes = [[NSArray alloc] initWithObjects:[NSNumber numberWithLong:UIPressTypeMenu], nil];
#endif
    
    _loadingFrame = [self.storyboard instantiateViewControllerWithIdentifier:@"loadingFrame"];
    
    // Set the current position to the center
    currentPosition = FrontViewPositionLeft;
    
    // Set up crypto
    [CryptoManager generateKeyPairUsingSSL];
    _uniqueId = [IdManager getUniqueId];
    _clientCert = [CryptoManager readCertFromFile];

    _appManager = [[AppAssetManager alloc] initWithCallback:self];
    _opQueue = [[NSOperationQueue alloc] init];
    
    // Only initialize the host picker list once
    if (hostList == nil) {
        hostList = [[NSMutableSet alloc] init];
    }
    
    _boxArtCache = [[NSCache alloc] init];
        
    hostScrollView = [[ComputerScrollView alloc] init];
    hostScrollView.frame = [self hostScrollViewFrame];
    hostScrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [hostScrollView setShowsHorizontalScrollIndicator:NO];
    hostScrollView.delaysContentTouches = NO;
    
    self.collectionView.delaysContentTouches = NO;
    self.collectionView.allowsMultipleSelection = NO;
#if !TARGET_OS_TV
    self.collectionView.multipleTouchEnabled = NO;
#else
    // This is the only way to get long press events on a UICollectionViewCell :(
    UILongPressGestureRecognizer* cellLongPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleCollectionViewLongPress:)];
    cellLongPress.delaysTouchesBegan = YES;
    [self.collectionView addGestureRecognizer:cellLongPress];
#endif
    
    [self retrieveSavedHosts];
    _discMan = [[DiscoveryManager alloc] initWithHosts:[hostList allObjects] andCallback:self];

#if TARGET_OS_IOS
    // 9D Mobile: open the game by itself, once, when the app was started from its icon
    AppDelegate* appDelegate = (AppDelegate*)[UIApplication sharedApplication].delegate;
    _nineDAutoArmed = !sNineDAutoChainDone &&
        [NineDMobile boolSetting:NineDAutoStartKey] &&
        !appDelegate.nineDOpenedWithAction &&
        appDelegate.nineDPendingQrLink == nil &&
        appDelegate.pcUuidToLoad == nil;
    sNineDAutoChainDone = YES;
    if (_nineDAutoArmed) {
        if ([hostList count] == 1) {
            // Upstream opens the only PC below; start the game once its app list is in
            _nineDAutoArmed = NO;
            _nineDAutoHost = [hostList anyObject];
            Log(LOG_I, @"9D auto start: only PC %@", _nineDAutoHost.name);
        }
        else if ([hostList count] > 1) {
            // Wait until the PCs' state is known, then pick one (or let the user pick)
            _nineDAutoPickTicks = 0;
            _nineDAutoPickTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                                   target:self
                                                                 selector:@selector(nineDAutoPickTick:)
                                                                 userInfo:nil
                                                                  repeats:YES];
        }
        else {
            // No saved PC: it has to be paired first
            _nineDAutoArmed = NO;
        }
    }
#endif

    if ([hostList count] == 1) {
        [self hostClicked:[hostList anyObject] view:nil];
    }
    else {
        [self updateTitle];
        [self.view addSubview:hostScrollView];
    }
}

#if TARGET_OS_TV
-(void)handleCollectionViewLongPress:(UILongPressGestureRecognizer *)gestureRecognizer
{
    // FIXME: Something is delaying touches so we only get to the Begin state
    // before we actually want to signal the long press.
    if (gestureRecognizer.state != UIGestureRecognizerStateBegan) {
        return;
    }
    
    CGPoint point = [gestureRecognizer locationInView:self.collectionView];
    NSIndexPath *indexPath = [self.collectionView indexPathForItemAtPoint:point];
    if (indexPath != nil) {
        [self appLongClicked:_sortedAppList[indexPath.row] view:nil];
    }
}

- (void)openTvSettings:(id)sender
{
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:nil];
}
#endif

-(void)beginForegroundRefresh
{
    if (!_background) {
        // This will kick off box art caching
        [self updateHosts];
        
        // Reset state first so we can rediscover hosts that were deleted before
        [_discMan resetDiscoveryState];
        [_discMan startDiscovery];
        
        // This will refresh the applist when a paired host is selected
        if (_selectedHost != nil && _selectedHost.pairState == PairStatePaired) {
            [self hostClicked:_selectedHost view:nil];
        }
    }
}

-(void)handlePendingShortcutAction
{
    // Check if we have a pending shortcut action
    AppDelegate* delegate = (AppDelegate*)[UIApplication sharedApplication].delegate;
    if (delegate.pcUuidToLoad != nil) {
        // Find the host it corresponds to
        TemporaryHost* matchingHost = nil;
        for (TemporaryHost* host in hostList) {
            if ([host.uuid isEqualToString:delegate.pcUuidToLoad]) {
                matchingHost = host;
                break;
            }
        }
        
        // Clear the pending shortcut action
        delegate.pcUuidToLoad = nil;
        
        // Complete the request
        if (delegate.shortcutCompletionHandler != nil) {
            delegate.shortcutCompletionHandler(matchingHost != nil);
            delegate.shortcutCompletionHandler = nil;
        }
        
        if (matchingHost != nil && _selectedHost != matchingHost) {
            // Navigate to the host page
            [self hostClicked:matchingHost view:nil];
        }
    }
}

-(void)handleReturnToForeground
{
    _background = NO;
    
    [self beginForegroundRefresh];
    
    // Check for a pending shortcut action when returning to foreground
    [self handlePendingShortcutAction];

#if TARGET_OS_IOS
    [self nineDHandlePendingQrLink];
#endif
}

-(void)handleEnterBackground
{
    _background = YES;
    
    [_discMan stopDiscovery];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    
#if !TARGET_OS_TV
    [[self revealViewController] setPrimaryViewController:self];
#endif
    
    [self.navigationController setNavigationBarHidden:NO animated:YES];
    
    // Check for a pending shortcut action when appearing
    [self handlePendingShortcutAction];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(handleReturnToForeground)
                                                 name: UIApplicationDidBecomeActiveNotification
                                               object: nil];
    
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(handleEnterBackground)
                                                 name: UIApplicationWillResignActiveNotification
                                               object: nil];

#if TARGET_OS_IOS
    // 9D Mobile: a pairing link opened while we are on screen
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(nineDHandlePendingQrLink)
                                                 name: NineDQrLinkNotification
                                               object: nil];
    // ...or before (cold start, or while streaming)
    [self nineDHandlePendingQrLink];

    // 9D Mobile: "Quit game" finishes on the PC after the stream screen has gone
    [[NSNotificationCenter defaultCenter] addObserver: self
                                             selector: @selector(nineDApplyNotedRunningApps)
                                                 name: NineDRunningAppNotedNotification
                                               object: nil];
    [self nineDApplyNotedRunningApps];
#endif
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    
    // We can get here on home press while streaming
    // since the stream view segues to us just before
    // entering the background. We can't check the app
    // state here (since it's in transition), so we have
    // to use this function that will use our internal
    // state here to determine whether we're foreground.
    //
    // Note that this is neccessary here as we may enter
    // this view via an error dialog from the stream
    // view, so we won't get a return to active notification
    // for that which would normally fire beginForegroundRefresh.
#if TARGET_OS_IOS
    // 9D Mobile: first what the stream screen learned (the refresh below may correct it)
    [self nineDApplyNotedRunningApps];
#endif
    [self beginForegroundRefresh];
}

- (void)viewDidDisappear:(BOOL)animated
{
    [super viewDidDisappear:animated];
    
    // when discovery stops, we must create a new instance because
    // you cannot restart an NSOperation when it is finished
    [_discMan stopDiscovery];
    
    // Purge the box art cache
    [_boxArtCache removeAllObjects];
    
    // Remove our lifetime observers to avoid triggering them
    // while streaming
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void) retrieveSavedHosts {
    DataManager* dataMan = [[DataManager alloc] init];
    NSArray* hosts = [dataMan getHosts];
    @synchronized(hostList) {
        [hostList addObjectsFromArray:hosts];
        
        // Initialize the non-persistent host state
        for (TemporaryHost* host in hostList) {
            if (host.activeAddress == nil) {
                host.activeAddress = host.localAddress;
            }
            if (host.activeAddress == nil) {
                host.activeAddress = host.externalAddress;
            }
            if (host.activeAddress == nil) {
                host.activeAddress = host.address;
            }
            if (host.activeAddress == nil) {
                host.activeAddress = host.ipv6Address;
            }
        }
    }
}

- (void) updateAllHosts:(NSArray *)hosts {
    // We must copy the array here because it could be modified
    // before our main thread dispatch happens.
    NSArray* hostsCopy = [NSArray arrayWithArray:hosts];
    dispatch_async(dispatch_get_main_queue(), ^{
        Log(LOG_D, @"New host list:");
        for (TemporaryHost* host in hostsCopy) {
            Log(LOG_D, @"Host: \n{\n\t name:%@ \n\t address:%@ \n\t localAddress:%@ \n\t externalAddress:%@ \n\t ipv6Address:%@ \n\t uuid:%@ \n\t mac:%@ \n\t pairState:%d \n\t online:%d \n\t activeAddress:%@ \n}", host.name, host.address, host.localAddress, host.externalAddress, host.ipv6Address, host.uuid, host.mac, host.pairState, host.state, host.activeAddress);
        }
        @synchronized(hostList) {
            [hostList removeAllObjects];
            [hostList addObjectsFromArray:hostsCopy];
        }
        [self updateHosts];
    });
}

- (void)updateHostShortcuts {
#if !TARGET_OS_TV
    NSMutableArray* quickActions = [[NSMutableArray alloc] init];
    
    @synchronized (hostList) {
        for (TemporaryHost* host in hostList) {
            // Pair state may be unknown if we haven't polled it yet, but the app list
            // count will persist from paired PCs
            // 9D Mobile: a PC whose reply had no uuid cannot have a shortcut (nil would raise)
            if ([host.appList count] > 0 && host.uuid.length > 0) {
                UIApplicationShortcutItem* shortcut = [[UIApplicationShortcutItem alloc]
                                                       initWithType:@"PC"
                                                       localizedTitle:(host.name.length > 0 ? host.name : @"PC")
                                                       localizedSubtitle:nil
                                                       icon:[UIApplicationShortcutIcon iconWithType:UIApplicationShortcutIconTypePlay]
                                                       userInfo:[NSDictionary dictionaryWithObject:host.uuid forKey:@"UUID"]];
                [quickActions addObject: shortcut];
            }
        }
    }
    
    [UIApplication sharedApplication].shortcutItems = quickActions;
#endif
}

- (void)updateHosts {
    Log(LOG_I, @"Updating hosts...");
    [[hostScrollView subviews] makeObjectsPerformSelector:@selector(removeFromSuperview)];
    UIComputerView* addComp = [[UIComputerView alloc] initForAddWithCallback:self];
    UIComputerView* compView;
    float prevEdge = -1;
    @synchronized (hostList) {
        // Sort the host list in alphabetical order
        NSArray* sortedHostList = [[hostList allObjects] sortedArrayUsingSelector:@selector(compareName:)];
        for (TemporaryHost* comp in sortedHostList) {
            compView = [[UIComputerView alloc] initWithComputer:comp andCallback:self];
            compView.center = CGPointMake([self getCompViewX:compView addComp:addComp prevEdge:prevEdge], hostScrollView.frame.size.height / 2);
            prevEdge = compView.frame.origin.x + compView.frame.size.width;
            [hostScrollView addSubview:compView];
            
            // Start jobs to decode the box art in advance
            for (TemporaryApp* app in comp.appList) {
                dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_LOW, 0), ^{
                    [self updateBoxArtCacheForApp:app];
                });
            }
        }
    }
    
    // Create or delete host shortcuts as needed
    [self updateHostShortcuts];
    
    // Update the title in case we now have a PC
    [self updateTitle];

#if TARGET_OS_IOS
    // 9D Mobile: no "Add PC" tile (PCs are added only with the 9D launcher's QR code).
    // addComp is only used for the spacing here.
    CGFloat contentRight = prevEdge > 0 ? prevEdge : 0;
    [hostScrollView setContentSize:CGSizeMake(contentRight + [self hostPaddingForAddView:addComp], hostScrollView.frame.size.height)];
    [self updateHostScrollViewInsets];
#else
    prevEdge = [self getCompViewX:addComp addComp:addComp prevEdge:prevEdge];
    addComp.center = CGPointMake(prevEdge, hostScrollView.frame.size.height / 2);
    
    [hostScrollView addSubview:addComp];
    CGFloat trailingPadding = [self hostPaddingForAddView:addComp];
    [hostScrollView setContentSize:CGSizeMake(CGRectGetMaxX(addComp.frame) + trailingPadding, hostScrollView.frame.size.height)];
    [self updateHostScrollViewInsets];
#endif
}

- (CGFloat)hostPaddingForAddView:(UIComputerView *)addComp {
#if TARGET_OS_TV
    return 100.0;
#else
    return addComp.frame.size.width / 2.0;
#endif
}

- (float) getCompViewX:(UIComputerView*)comp addComp:(UIComputerView*)addComp prevEdge:(float)prevEdge {
    CGFloat padding = [self hostPaddingForAddView:addComp];
    
    if (prevEdge == -1) {
        return hostScrollView.frame.origin.x + comp.frame.size.width / 2 + padding;
    } else {
        return prevEdge + comp.frame.size.width / 2 + padding;
    }
}

// This function forces immediate decoding of the UIImage, rather
// than the default lazy decoding that results in janky scrolling.
+ (UIImage*) loadBoxArtForCaching:(TemporaryApp*)app {
    UIImage* boxArt;
    
    NSData* imageData = [NSData dataWithContentsOfFile:[AppAssetManager boxArtPathForApp:app]];
    if (imageData == nil) {
        // No box art on disk
        return nil;
    }
    
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)imageData, NULL);
    if (source == NULL) {
        // 9D Mobile: empty or unreadable file (CFRelease(NULL) below would crash)
        return nil;
    }
    CGImageRef cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil);
    if (cgImage == NULL) {
        CFRelease(source);
        return nil;
    }

    size_t width = CGImageGetWidth(cgImage);
    size_t height = CGImageGetHeight(cgImage);
    
    CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
    CGContextRef imageContext =  CGBitmapContextCreate(NULL, width, height, 8, width * 4, colorSpace,
                                                       (CGBitmapInfo)kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(colorSpace);
    if (imageContext == NULL) {
        CGImageRelease(cgImage);
        CFRelease(source);
        return nil;
    }

    CGContextDrawImage(imageContext, CGRectMake(0, 0, width, height), cgImage);
    
    CGImageRef outputImage = CGBitmapContextCreateImage(imageContext);

    boxArt = outputImage != NULL ? [UIImage imageWithCGImage:outputImage] : nil;
    
    CGImageRelease(outputImage);
    CGContextRelease(imageContext);
    
    CGImageRelease(cgImage);
    CFRelease(source);
    
    return boxArt;
}

- (void) updateBoxArtCacheForApp:(TemporaryApp*)app {
    if ([_boxArtCache objectForKey:app] == nil) {
        UIImage* image = [MainFrameViewController loadBoxArtForCaching:app];
        if (image != nil) {
            // Add the image to our cache if it was present
            [_boxArtCache setObject:image forKey:app];
        }
    }
}

- (void) updateAppsForHost:(TemporaryHost*)host {
    if (host != _selectedHost) {
        Log(LOG_W, @"Mismatched host during app update");
        return;
    }
    
    _sortedAppList = [host.appList allObjects];
    _sortedAppList = [_sortedAppList sortedArrayUsingSelector:@selector(compareName:)];
    
#if TARGET_OS_IOS
    // 9D Mobile: only the 9D game, always (no "View All Apps", no hidden apps, no
    // fallback to the other apps when the PC has no 9D entry: alreadyPaired then
    // goes back to the PC list with a message)
    NSMutableArray* nineDAppList = [NSMutableArray array];
    for (TemporaryApp* app in _sortedAppList) {
        if ([NineDMobile isNineDAppName:app.name]) {
            if (app.hidden) {
                // Hidden with "Hide App" in an older version (that menu is gone)
                app.hidden = NO;
                [self updateAppEntry:app forHost:host];
            }
            [nineDAppList addObject:app];
        }
    }
    _sortedAppList = nineDAppList;
#else
    if (!_showHiddenApps) {
        NSMutableArray* visibleAppList = [NSMutableArray array];
        for (TemporaryApp* app in _sortedAppList) {
            if (!app.hidden) {
                [visibleAppList addObject:app];
            }
        }
        _sortedAppList = visibleAppList;
    }
#endif

    [hostScrollView removeFromSuperview];
    [self.collectionView reloadData];
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewCell* cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"AppCell" forIndexPath:indexPath];
    
    if (indexPath.row >= (NSInteger)_sortedAppList.count) {
        // 9D Mobile: the app list got shorter before the grid was reloaded
        return cell;
    }
    TemporaryApp* app = _sortedAppList[indexPath.row];
    UIAppView* appView = [[UIAppView alloc] initWithApp:app cache:_boxArtCache andCallback:self];
    
    CGFloat scale = 1.0;
    if (appView.bounds.size.width > 10.0) {
        scale = cell.bounds.size.width / appView.bounds.size.width;
        [appView setCenter:CGPointMake(appView.bounds.size.width / 2 * scale, appView.bounds.size.height / 2 * scale)];
        appView.transform = CGAffineTransformMakeScale(scale, scale);
    }
    
    for (UIView *subview in [cell.contentView.subviews copy]) {
        [subview removeFromSuperview];
    }
    cell.clipsToBounds = NO;
    cell.contentView.clipsToBounds = NO;
    [cell.contentView addSubview:appView];
    
    cell.layer.masksToBounds = NO;
#if !TARGET_OS_TV
    // Shadow opacity is controlled inside UIAppView based on whether the app
    // is hidden or not during the update cycle.
    // On tvOS, UIImageView with adjustsImageWhenAncestorFocused provides its own
    // rounded corners and focus shadow; a rectangular cell shadowPath leaves
    // sharp black corners visible behind unselected tiles.
    CGFloat cornerRadius = appView.layer.cornerRadius * scale;
    UIBezierPath *shadowPath = [UIBezierPath bezierPathWithRoundedRect:cell.bounds cornerRadius:cornerRadius];
    cell.contentView.layer.masksToBounds = NO;
    cell.contentView.layer.shadowColor = [UIColor blackColor].CGColor;
    cell.contentView.layer.shadowOffset = CGSizeMake(0.0f, 4.0f);
    cell.contentView.layer.shadowRadius = 6.0f;
    cell.contentView.layer.shadowPath = shadowPath.CGPath;
    cell.exclusiveTouch = YES;
#endif

    return cell;
}

- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)collectionView {
    return 1; // App collection only
}

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    if (_selectedHost != nil && _sortedAppList != nil) {
        return _sortedAppList.count;
    }
    else {
        return 0;
    }
}

- (void)didReceiveMemoryWarning
{
    [super didReceiveMemoryWarning];
    
    // Purge the box art cache on low memory
    [_boxArtCache removeAllObjects];
}

- (void)touchesBegan:(NSSet *)touches withEvent:(UIEvent *)event {
    [self.view endEditing:YES];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void) disableNavigation {
    self.navigationController.navigationBar.topItem.rightBarButtonItem.enabled = NO;
    self.navigationController.navigationBar.topItem.leftBarButtonItem.enabled = NO;
#if TARGET_OS_IOS
    _qrButton.enabled = NO;
#if defined(NINED_LINK)
    _awayButton.enabled = NO;
#endif
#endif
}

- (void) enableNavigation {
    self.navigationController.navigationBar.topItem.rightBarButtonItem.enabled = YES;
    self.navigationController.navigationBar.topItem.leftBarButtonItem.enabled = YES;
#if TARGET_OS_IOS
    _qrButton.enabled = YES;
#if defined(NINED_LINK)
    _awayButton.enabled = YES;
#endif
#endif
}

#if TARGET_OS_TV
- (BOOL)canBecomeFocused {
    return YES;
}
#endif

#if TARGET_OS_IOS
#pragma mark - 9D Mobile auto start

- (void) nineDCancelAutoStart {
    _nineDAutoArmed = NO;
    _nineDAutoHost = nil;
    _nineDAutoGeneration++;
    [_nineDAutoPickTimer invalidate];
    _nineDAutoPickTimer = nil;
}

// Several PCs: use the last one the game ran on, or the only paired one that is
// online, once the PCs' state is known (same rules as the Android app)
- (void) nineDAutoPickTick:(NSTimer*)timer {
    if (!_nineDAutoArmed || _selectedHost != nil || _qrBusy || _pairAlert != nil ||
        ++_nineDAutoPickTicks > NINED_AUTO_PICK_MAX_TICKS) {
        [self nineDCancelAutoStart];
        return;
    }
    if (_background || self.view.window == nil) {
        // Not on screen: keep waiting
        return;
    }

    NSString* lastPc = [NineDMobile lastPcUuid];
    TemporaryHost* lastMatch = nil;
    TemporaryHost* onlyReady = nil;
    int ready = 0;
    BOOL stillPolling = NO;
    @synchronized (hostList) {
        for (TemporaryHost* host in hostList) {
            if (host.state == StateOnline && host.pairState == PairStatePaired) {
                ready++;
                onlyReady = host;
                if (lastPc != nil && [host.uuid isEqualToString:lastPc]) {
                    lastMatch = host;
                }
            }
            else if (host.state == StateUnknown) {
                stillPolling = YES;
            }
        }
    }

    TemporaryHost* target = lastMatch;
    if (target == nil && ready == 1 && !stillPolling) {
        target = onlyReady;
    }
    if (target == nil) {
        // Several PCs, or still waiting for one: the user picks
        return;
    }

    [_nineDAutoPickTimer invalidate];
    _nineDAutoPickTimer = nil;
    _nineDAutoArmed = NO;
    _nineDAutoHost = target;
    Log(LOG_I, @"9D auto start: PC %@", target.name);
    [self hostClicked:target view:nil];
}

// The PC answered as paired: from now on the game must start within the timeout
- (void) nineDStartAutoTimeoutForHost:(TemporaryHost*)host {
    if (host == nil || host != _nineDAutoHost || _nineDAutoTimeoutStarted) {
        return;
    }
    _nineDAutoTimeoutStarted = YES;

    NSUInteger generation = _nineDAutoGeneration;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NINED_AUTO_START_TIMEOUT_SEC * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (generation != self->_nineDAutoGeneration || self->_nineDAutoHost == nil) {
            return;
        }
        Log(LOG_W, @"9D auto start: game not found in time");
        [self nineDCancelAutoStart];
        [NineDMobile showToast:NineDText(@"nd_auto_start_not_found")];
    });
}

// Called with a fresh app list of host (never a cached one: app ids can change)
- (void) nineDTryAutoStartForHost:(TemporaryHost*)host {
    if (host == nil || host != _nineDAutoHost || host != _selectedHost) {
        return;
    }
    if (_background || self.view.window == nil || _qrBusy || _pairAlert != nil ||
        currentPosition != FrontViewPositionLeft) {
        // Not now: the timeout tells the user
        return;
    }

    TemporaryApp* game = nil;
    for (TemporaryApp* app in host.appList) {
        if ([NineDMobile isNineDAppName:app.name]) {
            game = app;
            break;
        }
    }
    if (game == nil) {
        // Not on this PC (yet): the timeout tells the user
        return;
    }

    [self nineDCancelAutoStart];

    NSString* runningId = host.currentGame;
    if (runningId.length > 0 && ![runningId isEqualToString:@"0"] && ![runningId isEqualToString:game.id]) {
        // Never quit another app (maybe another device's session) without asking: a tap does that
        [NineDMobile showToast:NineDText(@"nd_auto_start_other_running")];
        return;
    }

    Log(LOG_I, @"9D auto start: %@ (%@) on %@", game.name, game.id, host.name);
    [_appManager stopRetrieving];
    if ([runningId isEqualToString:game.id]) {
        // The game runs already: back into it with the frame it was launched with
        [self nineDResumeApp:game];
    }
    else {
        // Fresh launch: the player chooses the game frame first
        [self nineDLaunchApp:game view:nil];
    }
}

#pragma mark - 9D Mobile game frame

- (void) nineDLaunchApp:(TemporaryApp*)app view:(UIView*)view {
    if (app == nil || ![NineDMobile isNineDAppName:app.name]) {
        // Refuses (9D-only lock) and tells the user
        [self prepareToStreamApp:app];
        return;
    }
    if (_nineDFramePicker != nil && _nineDFramePicker.presentingViewController != nil) {
        // Already asking (double tap)
        return;
    }

    NSString* pcUuid = app.host.uuid;
    // A view that left the screen (app grid reloaded) cannot anchor the iPad popover
    UIView* anchor = (view != nil && view.window != nil) ? view : nil;
    _nineDFramePicker = [NineDFrame presentPickerFrom:[self activeViewController]
                                           sourceView:anchor
                                               pcUuid:pcUuid
                                           completion:^(NSString* frame) {
        if (frame == nil) {
            Log(LOG_I, @"9D frame picker: cancelled");
            return;
        }
        Log(LOG_I, @"9D frame picker: %@", frame);
        [NineDFrame setLastChoice:frame forPc:pcUuid];
        if ([self prepareToStreamApp:app nineDFrame:frame]) {
            // StreamManager checks the PC's fresh state: a game that runs already keeps its frame
            self->_streamConfig.nineDFromPicker = YES;
            [self performSegueWithIdentifier:@"createStreamFrame" sender:nil];
        }
    }];
}

- (void) nineDResumeApp:(TemporaryApp*)app {
    // nil when this phone did not launch the session (or forgot it): shown whole, never cropped
    NSString* frame = [NineDFrame sessionFrameForPc:app.host.uuid appId:app.id];
    Log(LOG_I, @"9D resume with frame %@", frame != nil ? frame : @"(unknown)");
    if ([self prepareToStreamApp:app nineDFrame:frame]) {
        // StreamManager checks the PC's fresh state: no game running = back to the picker
        _streamConfig.nineDResume = YES;
        [self performSegueWithIdentifier:@"createStreamFrame" sender:nil];
    }
}

// Copies what the stream screen learned (launch / resume / quit) into the cached
// host.currentGame, so the next tap offers the right thing before discovery polls again
- (void) nineDApplyNotedRunningApps {
    NSArray* hosts;
    @synchronized (hostList) {
        hosts = [hostList allObjects];
    }
    for (TemporaryHost* host in hosts) {
        NSString* running = [NineDFrame takeNotedRunningAppForPc:host.uuid];
        if (running == nil) {
            continue;
        }
        Log(LOG_I, @"9D: %@ runs app %@ (noted by the stream screen)", host.name, running);
        host.currentGame = running;
        if (host == _selectedHost) {
            [self updateAppsForHost:host];
        }
    }
}

// Called with the PC's fresh app list: a resume found the game not running, so the
// player chooses the frame for a fresh launch now
- (void) nineDShowRequestedPickerForHost:(TemporaryHost*)host {
    NSString* appId = nil;
    if (host == nil || ![NineDFrame takePickerRequestForPc:host.uuid appId:&appId]) {
        return;
    }
    if (_background || self.view.window == nil || currentPosition != FrontViewPositionLeft) {
        return;
    }
    TemporaryApp* game = nil;
    for (TemporaryApp* app in host.appList) {
        if ([app.id isEqualToString:appId] && [NineDMobile isNineDAppName:app.name]) {
            game = app;
            break;
        }
    }
    if (game == nil || [host.currentGame isEqualToString:game.id]) {
        // Gone, or running again meanwhile (a tap resumes it then)
        return;
    }
    Log(LOG_I, @"9D: game not running on %@, showing the frame picker", host.name);
    [self nineDLaunchApp:game view:nil];
}

#pragma mark - 9D Mobile lock (only the 9D game, only QR-paired PCs)

- (BOOL) nineDHostHasGame:(TemporaryHost*)host {
    for (TemporaryApp* app in host.appList) {
        if ([NineDMobile isNineDAppName:app.name]) {
            return YES;
        }
    }
    return NO;
}

- (void) nineDShowLockMessage:(NSString*)message {
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:NineDText(@"nd_app_title")
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:NineDText(@"nd_ok") style:UIAlertActionStyleDefault handler:nil]];
    [[self activeViewController] presentViewController:alert animated:YES completion:nil];
}

#pragma mark - 9D Mobile QR pairing

- (void) nineDShowQrMessage:(NSString*)message {
    [self nineDShowQrMessage:message openSettings:NO];
}

- (void) nineDShowQrMessage:(NSString*)message openSettings:(BOOL)openSettings {
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:NineDText(@"qr_title")
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    if (openSettings) {
        [alert addAction:[self nineDOpenSettingsAction]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:NineDText(@"nd_ok") style:UIAlertActionStyleDefault handler:nil]];
    [[self activeViewController] presentViewController:alert animated:YES completion:nil];
}

#if defined(NINED_LINK)
- (void) nineDAwayButtonTapped:(id)sender {
    [self nineDCancelAutoStart];
    [NineDLinkViewController presentFrom:[self activeViewController]];
}
#endif

- (void) nineDQrButtonTapped:(id)sender {
    if (_qrBusy || _pairAlert != nil || [_loadingFrame isShown]) {
        return;
    }
    [self nineDCancelAutoStart];

    [NineDQrScannerViewController presentFrom:[self activeViewController] completion:^(NSString *text) {
        if (text != nil) {
            [self nineDHandleQrText:text fromLink:NO];
        }
    }];
}

// A ninedm://pair link opened the app (Camera app scan): handle it when we are on screen and idle
- (void) nineDHandlePendingQrLink {
    AppDelegate* appDelegate = (AppDelegate*)[UIApplication sharedApplication].delegate;
    if (appDelegate.nineDPendingQrLink == nil || self.view.window == nil || _background) {
        // Nothing to do, or later (viewDidAppear / return to foreground)
        return;
    }
    if (_qrBusy || _pairAlert != nil || [_loadingFrame isShown] || [self activeViewController] != self.view.window.rootViewController) {
        // Busy (loading, pairing or a dialog is up): try again shortly
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self nineDHandlePendingQrLink];
        });
        return;
    }

    NSString* link = appDelegate.nineDPendingQrLink;
    appDelegate.nineDPendingQrLink = nil;
    [self nineDHandleQrText:link fromLink:YES];
}

- (void) nineDHandleQrText:(NSString*)text fromLink:(BOOL)fromLink {
    if (_qrBusy || _pairAlert != nil) {
        return;
    }

    NineDQrError error = NineDQrErrorNone;
    NineDQrPayload* payload = [NineDQrPayload parse:text error:&error];
    if (payload == nil) {
        Log(LOG_W, @"9D QR: rejected code (%d)", (int)error);
        [self nineDShowQrMessage:NineDText(error == NineDQrErrorUnsupportedVersion ? @"qr_unsupported" : @"qr_invalid")];
        return;
    }

    [self nineDCancelAutoStart];

    if (!fromLink) {
        [self nineDQrFindPc:payload confirmed:NO];
        return;
    }

    // Any app or web page can open a link: ask before contacting anything
    _qrBusy = YES;
    UIAlertController* confirm = [UIAlertController alertControllerWithTitle:NineDText(@"qr_title")
                                                                     message:[NSString stringWithFormat:NineDText(@"qr_link_confirm"), payload.pcName, [payload hostsForDisplay]]
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:NineDText(@"nd_quit_cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction* action) {
        self->_qrBusy = NO;
    }]];
    [confirm addAction:[UIAlertAction actionWithTitle:NineDText(@"qr_link_ok") style:UIAlertActionStyleDefault handler:^(UIAlertAction* action) {
        self->_qrBusy = NO;
        [self nineDQrFindPc:payload confirmed:YES];
    }]];
    [[self activeViewController] presentViewController:confirm animated:YES completion:nil];
}

// Asks each address of the QR code for serverinfo (off the main thread). The code of a PC that is
// already paired: a short try there, then through "Play away from home" (nothing to pair).
- (void) nineDQrFindPc:(NineDQrPayload*)payload confirmed:(BOOL)confirmed {
    if (_qrBusy) {
        return;
    }
    _qrBusy = YES;

    [self showLoadingFrame:^{
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
            TemporaryHost* found = nil;
            BOOL isNew = NO;
            NSArray<NSString*>* lanAddresses = [payload lanAddresses];
            NSArray<TemporaryHost*>* savedPcs = [self->_discMan nineDSavedPcsForCodeHosts:payload.hosts];
            BOOL throughTunnel = NO;
            // 9D Mobile: retry for up to ~10 s, 1 s apart. The first LAN request fails while
            // iOS is still showing the Local Network permission prompt.
            NSDate* deadline = [NSDate dateWithTimeIntervalSinceNow:10];
            while (savedPcs.count == 0) {
                for (NSString* ip in payload.hosts) {
                    // The QR code's Tailscale address (if any) is saved with the PC for play away
                    // from home, its LAN address (if another one answered) for play at home
                    found = [self->_discMan nineDFindOrAddHost:[payload addressForHost:ip]
                                              tailscaleAddress:[payload tailscaleAddressForAnsweredHost:ip]
                                                  lanAddresses:lanAddresses
                                                         isNew:&isNew];
                    if (found != nil) {
                        break;
                    }
                }
                if (found != nil || [deadline timeIntervalSinceNow] <= 1) {
                    break;
                }
                [NSThread sleepForTimeInterval:1];
            }
            if (found == nil) {
                if (savedPcs.count == 0) {
                    // The app was just opened with the code: the tunnel may have answered meanwhile
                    savedPcs = [self->_discMan nineDSavedPcsForCodeHosts:payload.hosts];
                }
                if (savedPcs.count > 0) {
                    found = [self nineDQrFindSavedPcs:savedPcs payload:payload isNew:&isNew throughTunnel:&throughTunnel];
                }
            }
            if (found == nil && lanAddresses.count > 0 && [Utils isLocalNetworkDeniedForAddress:lanAddresses[0]]) {
                Log(LOG_W, @"9D QR: the Local Network permission is off");
                dispatch_async(dispatch_get_main_queue(), ^{
                    self->_qrBusy = NO;
                    [self hideLoadingFrame:^{
                        [self nineDShowQrMessage:NineDText(@"lan_denied") openSettings:YES];
                    }];
                });
                return;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (throughTunnel) {
                    // Like a tap on the PC. Without the PIN: never paired through the tunnel
                    Log(LOG_I, @"9D QR: saved PC found through the away-from-home tunnel");
                    [self hideLoadingFrame:^{
                        [self nineDQrOpenPc:found pin:nil];
                    }];
                    return;
                }
#if defined(NINED_LINK)
                if (found == nil && savedPcs.count > 0) {
                    Log(LOG_W, @"9D QR: saved PC not reachable");
                    self->_qrBusy = NO;
                    [self hideLoadingFrame:^{
                        [self nineDShowSavedPcMessage];
                    }];
                    return;
                }
#endif
                [self nineDQrFoundPc:found isNew:isNew payload:payload confirmed:confirmed];
            });
        });
    }];
}

// Blocking. The QR code belongs to these saved PCs (DiscoveryManager nineDSavedPcsForCodeHosts)
- (TemporaryHost*) nineDQrFindSavedPcs:(NSArray<TemporaryHost*>*)savedPcs
                               payload:(NineDQrPayload*)payload
                                 isNew:(BOOL*)isNew
                         throughTunnel:(BOOL*)throughTunnel {
    // LAN addresses first, else in the order of the code
    NSMutableArray<NSString*>* addresses = [NSMutableArray array];
    NSUInteger lanCount = 0;
    for (NSString* ip in payload.hosts) {
        if ([Utils isPrivateLanAddress:ip]) {
            [addresses insertObject:[payload addressForHost:ip] atIndex:lanCount++];
        }
        else {
            [addresses addObject:[payload addressForHost:ip]];
        }
    }

    NSArray<NSString*>* lanAddresses = [payload lanAddresses];
    NSString* answeredAddress = nil;
    TemporaryHost* found = [_discMan nineDFindSavedPcs:savedPcs
                                           atAddresses:addresses
                                          lanAddresses:lanAddresses
                                       answeredAddress:&answeredAddress];
    if (found != nil) {
        *throughTunnel = YES;
        return found;
    }
    if (answeredAddress == nil) {
        return nil;
    }
    NSString* ip = [Utils addressPortStringToAddress:answeredAddress];
    return [_discMan nineDFindOrAddHost:answeredAddress
                       tailscaleAddress:[payload tailscaleAddressForAnsweredHost:ip]
                           lanAddresses:lanAddresses
                                  isNew:isNew];
}

#if defined(NINED_LINK)
// The scanned PC is already paired but cannot be reached: no new scan helps away from home
- (void) nineDShowSavedPcMessage {
    UIAlertController* alert = [UIAlertController alertControllerWithTitle:[NineDLink text:@"title"]
                                                                   message:[NineDLink text:@"qr_paired"]
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:[NineDLink text:@"close"] style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:[NineDLink text:@"qr_paired_open"] style:UIAlertActionStyleDefault handler:^(UIAlertAction* action) {
        [NineDLinkViewController presentFrom:[self activeViewController]];
    }]];
    [[self activeViewController] presentViewController:alert animated:YES completion:nil];
}
#endif

- (void) nineDQrFoundPc:(TemporaryHost*)host isNew:(BOOL)isNew payload:(NineDQrPayload*)payload confirmed:(BOOL)confirmed {
    if (host == nil) {
        Log(LOG_W, @"9D QR: PC not reachable at %@", [payload hostsForDisplay]);
        _qrBusy = NO;
        [self hideLoadingFrame:^{
            [self nineDShowQrMessage:NineDText(@"qr_not_found")];
        }];
        return;
    }

    if (isNew) {
        @synchronized(hostList) {
            [hostList addObject:host];
        }
        [self updateHosts];
    }

    [self hideLoadingFrame:^{
        if (host.pairState == PairStatePaired || confirmed) {
            // Already paired: straight to the app list. Link: the user already agreed.
            [self nineDQrOpenPc:host pin:payload.pin];
            return;
        }

        // Scanned in the app: confirm the PC that answered before pairing
        NSString* name = host.name.length > 0 ? host.name : payload.pcName;
        NSString* address = host.activeAddress != nil ? host.activeAddress : @"";
        UIAlertController* confirm = [UIAlertController alertControllerWithTitle:NineDText(@"qr_title")
                                                                         message:[NSString stringWithFormat:NineDText(@"qr_confirm"), name, address]
                                                                  preferredStyle:UIAlertControllerStyleAlert];
        [confirm addAction:[UIAlertAction actionWithTitle:NineDText(@"nd_quit_cancel") style:UIAlertActionStyleCancel handler:^(UIAlertAction* action) {
            self->_qrBusy = NO;
        }]];
        [confirm addAction:[UIAlertAction actionWithTitle:NineDText(@"qr_pair_ok") style:UIAlertActionStyleDefault handler:^(UIAlertAction* action) {
            [self nineDQrOpenPc:host pin:payload.pin];
        }]];
        [[self activeViewController] presentViewController:confirm animated:YES completion:nil];
    }];
}

// Opens the PC like a tap; if it still needs pairing, PairManager uses the QR code's PIN
- (void) nineDQrOpenPc:(TemporaryHost*)host pin:(NSString*)pin {
    _qrBusy = NO;
    if (_selectedHost != nil && _selectedHost != host) {
        [self showHostSelectionView];
    }
    _qrPairHost = host;
    _qrPin = pin;
    [self hostClicked:host view:self.view];
}

// No answer from the PC in time (launcher closed, code expired...): give up like Cancel
- (void) nineDQrPairTimedOut {
    Log(LOG_W, @"9D QR: pairing timed out");
    UIAlertController* pairAlert = _pairAlert;
    _pairAlert = nil;
    _qrPairing = NO;
    _pairGeneration++;
    [_discMan startDiscovery];

    void (^finish)(void) = ^{
        [self hideLoadingFrame:^{
            [self showHostSelectionView];
            [self nineDShowQrMessage:NineDText(@"qr_timeout")];
        }];
    };
    if (pairAlert != nil && pairAlert.presentingViewController != nil) {
        [pairAlert dismissViewControllerAnimated:YES completion:finish];
    }
    else {
        finish();
    }
}
#endif

@end
