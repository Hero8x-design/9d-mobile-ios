//
//  StreamManager.m
//  Moonlight
//
//  Created by Diego Waxemberg on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

#import "StreamManager.h"
#import "CryptoManager.h"
#import "HttpManager.h"
#import "Utils.h"

#import "StreamView.h"
#import "ServerInfoResponse.h"
#import "HttpResponse.h"
#import "HttpRequest.h"
#import "IdManager.h"

#if TARGET_OS_IOS
#import "AppListResponse.h"
#import "TemporaryApp.h"
#import "NineDMobile.h"
#import "NineDKeyDefaults.h"
#import "NineDFrame.h"
#endif

#include <Limelight.h>

#if TARGET_OS_IOS
// 9D Mobile: last check before anything is launched or resumed on the PC (every UI path,
// shortcut, link and auto start ends here). Looks the app id up in the PC's fresh app
// list: the app must be the 9D game, and a running app that would be resumed must be
// the 9D game too. Returns nil when the stream may start, else the message to show.
static NSString* NineDCheckStreamApp(HttpManager* hMan, StreamConfiguration* config,
                                     NSString* serverState, NSString* currentGame) {
    // Same retries as ConnectionHelper getAppListForHost (this runs off the main thread)
    NSSet* appList = nil;
    for (int i = 0; i < 3 && appList == nil; i++) {
        if (i > 0) {
            [NSThread sleepForTimeInterval:1];
        }
        AppListResponse* appListResp = [[AppListResponse alloc] init];
        [hMan executeRequestSynchronously:[HttpRequest requestForResponse:appListResp withUrlRequest:[hMan newAppListRequest]]];
        if ([appListResp isStatusOk]) {
            appList = [appListResp getAppList];
        }
        if (appList == nil) {
            Log(LOG_W, @"9D lock: no app list on try %d: %@", i, appListResp.statusMessage);
        }
    }
    if (appList == nil) {
        return NineDText(@"nd_only_9d_check_failed");
    }

    BOOL hasNineDApp = NO;
    NSString* requestedName = nil;
    NSString* runningName = nil;
    for (TemporaryApp* app in appList) {
        if (app.id == nil) {
            continue;
        }
        if ([NineDMobile isNineDAppName:app.name]) {
            hasNineDApp = YES;
        }
        if (config.appID != nil && [app.id isEqualToString:config.appID]) {
            requestedName = app.name;
        }
        if (currentGame != nil && [app.id isEqualToString:currentGame]) {
            runningName = app.name;
        }
    }

    if (!hasNineDApp) {
        Log(LOG_W, @"9D lock: no 9D app on the PC");
        return NineDText(@"nd_pc_no_9d");
    }
    if (![NineDMobile isNineDAppName:requestedName] || ![NineDMobile isNineDAppName:config.appName]) {
        Log(LOG_W, @"9D lock: refusing app %@ (%@)", config.appID, requestedName);
        return NineDText(@"nd_only_9d");
    }
    if ([serverState hasSuffix:@"_SERVER_BUSY"] && ![NineDMobile isNineDAppName:runningName]) {
        // A resume would bring back whatever runs now: only allowed for the 9D game
        Log(LOG_W, @"9D lock: running app %@ (%@) is not the 9D game", currentGame, runningName);
        return NineDText(@"nd_only_9d_other_running");
    }
    return nil;
}
#endif

@implementation StreamManager {
    StreamConfiguration* _config;

    UIView* _renderView;
    id<ConnectionCallbacks> _callbacks;
    Connection* _connection;
}

- (id) initWithConfig:(StreamConfiguration*)config renderView:(UIView*)view connectionCallbacks:(id<ConnectionCallbacks>)callbacks {
    self = [super init];
    _config = config;
    _renderView = view;
    _callbacks = callbacks;
    _config.riKey = [Utils randomBytes:16];
    _config.riKeyId = arc4random();
    return self;
}

- (void)main {
    [CryptoManager generateKeyPairUsingSSL];
    
    HttpManager* hMan = [[HttpManager alloc] initWithAddress:_config.host httpsPort:_config.httpsPort
                                                     serverCert:_config.serverCert];
    
    ServerInfoResponse* serverInfoResp = [[ServerInfoResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResp withUrlRequest:[hMan newServerInfoRequest:false]
                                       fallbackError:401 fallbackRequest:[hMan newHttpServerInfoRequest]]];
    NSString* pairStatus = [serverInfoResp getStringTag:@"PairStatus"];
    NSString* appversion = [serverInfoResp getStringTag:@"appversion"];
    NSString* gfeVersion = [serverInfoResp getStringTag:@"GfeVersion"];
    NSString* serverState = [serverInfoResp getStringTag:@"state"];
    if (![serverInfoResp isStatusOk]) {
        [_callbacks launchFailed:serverInfoResp.statusMessage];
        return;
    }
    else if (pairStatus == NULL || appversion == NULL || serverState == NULL) {
        [_callbacks launchFailed:NINED_TEXT(@"launch_err_connect", @"Failed to connect to PC")];
        return;
    }

    // Preserve the shared placeholder UID for GFE, but allow non-GFE hosts
    // to identify and manage this client using its real persisted UID.
    [hMan setUseTrueUid:![serverState containsString:@"MJOLNIR"]];

    // 9D Mobile: the screen aspect (and the exact frame bit) in gcmap is only for Sunshine
    if ([serverState containsString:@"MJOLNIR"]) {
        _config.clientAspectMilli = 0;
        _config.nineDExactFrame = NO;
    }

    if (![pairStatus isEqualToString:@"1"]) {
        // Not paired
        [_callbacks launchFailed:NINED_TEXT(@"launch_err_not_paired", @"Device not paired to PC")];
        return;
    }
    
    // Only perform this check on GFE (as indicated by MJOLNIR in state value)
    if ((_config.width > 4096 || _config.height > 4096) && [serverState containsString:@"MJOLNIR"]) {
        // Pascal added support for 8K HEVC encoding support. Maxwell 2 could encode HEVC but only up to 4K.
        // We can't directly identify Pascal, but we can look for HEVC Main10 which was added in the same generation.
        NSString* codecSupport = [serverInfoResp getStringTag:@"ServerCodecModeSupport"];
        if (codecSupport == nil || !([codecSupport intValue] & 0x200)) {
            [_callbacks launchFailed:NINED_TEXT(@"launch_err_over_4k", @"Your host PC's GPU doesn't support streaming video resolutions over 4K.")];
            return;
        }
    }
    
    // Populate the config's version fields from serverinfo
    _config.appVersion = appversion;
    _config.gfeVersion = gfeVersion;

#if TARGET_OS_IOS
    // 9D Mobile: only the 9D game may be launched or resumed
    NSString* nineDCurrentGame = [[serverInfoResp getStringTag:TAG_CURRENT_GAME] trim];
    NSString* nineDError = NineDCheckStreamApp(hMan, _config, serverState, nineDCurrentGame);
    if (nineDError != nil) {
        [_callbacks launchFailed:nineDError];
        return;
    }
#endif

    // resumeApp and launchApp handle calling launchFailed
    NSString* sessionUrl;
    if ([serverState hasSuffix:@"_SERVER_BUSY"]) {
#if TARGET_OS_IOS
        // 9D Mobile: the UI thought nothing ran (stale cache) and asked for a frame, but the
        // session already runs with the frame it was launched with (Sunshine does not run
        // the launcher again). Crop to fill only when both are "fit"; otherwise show the
        // whole video, never cropped (MOBILE-FRAME.md section 6).
        if (_config.nineDFromPicker && !_config.nineDWholeFrame) {
            NSString* sessionFrame = [NineDFrame sessionFrameForPc:_config.nineDPcUuid appId:_config.appID];
            BOOL bothFit = [sessionFrame isEqualToString:NineDFrameFit] && [_config.nineDFrame isEqualToString:NineDFrameFit];
            Log(LOG_I, @"9D: chose %@ but the game runs already (session frame %@): %@",
                _config.nineDFrame, sessionFrame != nil ? sessionFrame : @"unknown",
                bothFit ? @"fill" : @"whole frame");
            if (!bothFit) {
                _config.nineDWholeFrame = YES;
                // Before the renderer is created below (the main queue runs blocks in order)
                UIView* renderView = _renderView;
                dispatch_async(dispatch_get_main_queue(), ^{
                    if ([renderView isKindOfClass:[StreamView class]]) {
                        [(StreamView*)renderView setNineDWholeFrame];
                    }
                });
            }
        }
#endif
        // App already running, resume it
        if (![self resumeApp:hMan receiveSessionUrl:&sessionUrl]) {
            return;
        }
#if TARGET_OS_IOS
        [NineDFrame noteRunningApp:_config.appID forPc:_config.nineDPcUuid];
#endif
    } else {
#if TARGET_OS_IOS
        // 9D Mobile: a resume (no picker) found the game no longer running: never launch it
        // blind with a guessed frame, the player chooses the frame first (MOBILE-FRAME.md)
        if (_config.nineDResume && !_config.nineDFromPicker) {
            Log(LOG_I, @"9D: resume found no running game, back to the frame picker");
            [NineDFrame clearSessionFrameForPc:_config.nineDPcUuid appId:_config.appID];
            [NineDFrame noteRunningApp:@"0" forPc:_config.nineDPcUuid];
            [NineDFrame requestPickerForPc:_config.nineDPcUuid appId:_config.appID];
            if ([_callbacks respondsToSelector:@selector(nineDLaunchNeedsFramePicker)]) {
                [_callbacks nineDLaunchNeedsFramePicker];
            }
            else {
                [_callbacks launchFailed:NineDText(@"frame_not_running")];
            }
            return;
        }
#endif
        // Start app
        if (![self launchApp:hMan receiveSessionUrl:&sessionUrl]) {
            return;
        }
#if TARGET_OS_IOS
        // 9D Mobile: the session runs with this frame from now on; resuming it later
        // (no picker then) asks for the same frame
        if (_config.nineDFrame != nil) {
            [NineDFrame setSessionFrame:_config.nineDFrame forPc:_config.nineDPcUuid appId:_config.appID];
        }
        [NineDFrame noteRunningApp:_config.appID forPc:_config.nineDPcUuid];
#endif
    }
    
    // Populate RTSP session URL from launch/resume response
    _config.rtspSessionUrl = sessionUrl;
    
    // Initializing the renderer must be done on the main thread
    dispatch_async(dispatch_get_main_queue(), ^{
        VideoDecoderRenderer* renderer = [[VideoDecoderRenderer alloc] initWithView:self->_renderView callbacks:self->_callbacks useFramePacing:self->_config.useFramePacing];
        self->_connection = [[Connection alloc] initWithConfig:self->_config renderer:renderer connectionCallbacks:self->_callbacks];
        NSOperationQueue* opQueue = [[NSOperationQueue alloc] init];
        [opQueue addOperation:self->_connection];
    });
}

- (void) stopStream
{
    [_connection terminate];
}

- (BOOL) launchApp:(HttpManager*)hMan receiveSessionUrl:(NSString**)sessionUrl {
    HttpResponse* launchResp = [[HttpResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:launchResp withUrlRequest:[hMan newLaunchOrResumeRequest:@"launch" config:_config]]];
    NSString *gameSession = [launchResp getStringTag:@"gamesession"];
    if (![launchResp isStatusOk]) {
        [_callbacks launchFailed:launchResp.statusMessage];
        Log(LOG_E, @"Failed Launch Response: %@", launchResp.statusMessage);
        return FALSE;
    } else if (gameSession == NULL || [gameSession isEqualToString:@"0"]) {
        [_callbacks launchFailed:NINED_TEXT(@"launch_err_launch", @"Failed to launch app")];
        Log(LOG_E, @"Failed to parse game session");
        return FALSE;
    }
    
    *sessionUrl = [launchResp getStringTag:@"sessionUrl0"];
    return TRUE;
}

- (BOOL) resumeApp:(HttpManager*)hMan receiveSessionUrl:(NSString**)sessionUrl {
    HttpResponse* resumeResp = [[HttpResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:resumeResp withUrlRequest:[hMan newLaunchOrResumeRequest:@"resume" config:_config]]];
    NSString* resume = [resumeResp getStringTag:@"resume"];
    if (![resumeResp isStatusOk]) {
        [_callbacks launchFailed:resumeResp.statusMessage];
        Log(LOG_E, @"Failed Resume Response: %@", resumeResp.statusMessage);
        return FALSE;
    } else if (resume == NULL || [resume isEqualToString:@"0"]) {
        [_callbacks launchFailed:NINED_TEXT(@"launch_err_resume", @"Failed to resume app")];
        Log(LOG_E, @"Failed to parse resume response");
        return FALSE;
    }
    
    *sessionUrl = [resumeResp getStringTag:@"sessionUrl0"];
    return TRUE;
}

- (NSString*) getStatsOverlayText {
    video_stats_t stats;
    
    if (!_connection) {
        return nil;
    }
    
    if (![_connection getVideoStats:&stats]) {
        return nil;
    }
    
    uint32_t rtt, variance;
    NSString* latencyString;
    if (LiGetEstimatedRttInfo(&rtt, &variance)) {
        latencyString = [NSString stringWithFormat:@"%u ms (variance: %u ms)", rtt, variance];
    }
    else {
        latencyString = @"N/A";
    }
    
    NSString* hostProcessingString;
    if (stats.framesWithHostProcessingLatency != 0) {
        hostProcessingString = [NSString stringWithFormat:@"\nHost processing latency min/max/avg: %.1f/%.1f/%.1f ms",
                                stats.minHostProcessingLatency / 10.f,
                                stats.maxHostProcessingLatency / 10.f,
                                (float)stats.totalHostProcessingLatency / stats.framesWithHostProcessingLatency / 10.f];
    }
    else {
        hostProcessingString = @"";
    }
    
    float interval = stats.endTime - stats.startTime;
    return [NSString stringWithFormat:@"Video stream: %dx%d %.2f FPS (Codec: %@)\nFrames dropped by your network connection: %.2f%%\nAverage network latency: %@%@",
            _config.width,
            _config.height,
            stats.totalFrames / interval,
            [_connection getActiveCodecName],
            stats.networkDroppedFrames / interval,
            latencyString,
            hostProcessingString];
}

@end
