//
//  DiscoveryWorker.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/2/15.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "DiscoveryWorker.h"
#import "Utils.h"
#import "HttpManager.h"
#import "ServerInfoResponse.h"
#import "HttpRequest.h"
#import "DataManager.h"
#if TARGET_OS_IOS && defined(NINED_LINK)
#import "NineDLink.h"
#endif

@implementation DiscoveryWorker {
    TemporaryHost* _host;
}

static const float POLL_RATE = 2.0f; // Poll every 2 seconds
#if TARGET_OS_IOS
// A LAN address that fails faster than this was refused: maybe by iOS itself
static const NSTimeInterval REFUSED_AT_ONCE = 1.0;
#endif
#if TARGET_OS_IOS && defined(NINED_LINK)
// Longest wait in one pass for the "Play away from home" tunnel that is still being opened
static const NSTimeInterval TUNNEL_OPEN_WAIT = 10.0;
// The first request through a new tunnel also sets up the path to the PC and may time out
static const int TUNNEL_FIRST_TRIES = 3;
#endif

- (id) initWithHost:(TemporaryHost*)host {
    self = [super init];
    _host = host;
    return self;
}

- (TemporaryHost*) getHost {
    return _host;
}

- (void)main {
    while (!self.cancelled) {
        [self discoverHost];
        if (!self.cancelled) {
            [NSThread sleepForTimeInterval:POLL_RATE];
        }
    }
}

- (NSArray*) getHostAddressList {
    NSMutableArray *array = [[NSMutableArray alloc] initWithCapacity:3];

    if (_host.localAddress != nil) {
        [array addObject:_host.localAddress];
    }
    if (_host.address != nil) {
        [array addObject:_host.address];
    }
    if (_host.externalAddress != nil) {
        [array addObject:_host.externalAddress];
    }
    if (_host.ipv6Address != nil) {
        [array addObject:_host.ipv6Address];
    }
    
    // Remove duplicate addresses from the list.
    // This is done using an array rather than a set
    // to preserve insertion order of addresses.
    for (int i = 0; i < [array count]; i++) {
        NSString *addr1 = [array objectAtIndex:i];
        
        for (int j = 1; j < [array count]; j++) {
            if (i == j) {
                continue;
            }
            
            NSString *addr2 = [array objectAtIndex:j];
            
            // "ip" is the same as "ip:47989"
            if ([addr1 isEqualToString:addr2] ||
                ([Utils addressPortStringToPort:addr1] == [Utils addressPortStringToPort:addr2] &&
                 [[Utils addressPortStringToAddress:addr1] isEqualToString:[Utils addressPortStringToAddress:addr2]])) {
                // Remove the last address
                [array removeObjectAtIndex:j];
                
                // Begin searching again from the start
                i = -1;
                break;
            }
        }
    }

#if TARGET_OS_IOS && defined(NINED_LINK)
    // 9D Remote "Play away from home": the 127.0.0.1 proxy into the tailnet, polled LAST,
    // i.e. only after the local, manual, external (Tailscale app) and IPv6 addresses failed,
    // and only for a PC already saved with a uuid: checkResponse then rejects an answer
    // from another PC, so a tunnel opened to another PC is never mistaken for this one.
    // Never added for a PC being added (no uuid yet). Not stored (activeAddress only).
    if (_host.uuid.length > 0) {
        NSString *tunnel = [NineDLink tunnelAddress];
        if (tunnel != nil && ![array containsObject:tunnel]) {
            [array addObject:tunnel];
        }
    }
#endif

    return array;
}

- (void) discoverHost {
    BOOL receivedResponse = NO;
    NSArray *addresses = [self getHostAddressList];
#if TARGET_OS_IOS
    NSString *refusedLanAddress = nil;
#endif
    
    Log(LOG_D, @"%@ has %d unique addresses", _host.name, [addresses count]);
    
    // Give the PC 2 tries to respond before declaring it offline if we've seen it before.
    // If this is an unknown PC, update the status after 1 attempt to get the UI refreshed quickly.
    for (int i = 0; i < (_host.state == StateUnknown ? 1 : 2); i++) {
        for (NSString *address in addresses) {
            if (self.cancelled) {
                // Get out without updating the status because
                // it might not have finished checking the various
                // addresses
                return;
            }
            
#if TARGET_OS_IOS
            NSTimeInterval started = [NSProcessInfo processInfo].systemUptime;
#endif
            receivedResponse = [self tryAddress:address];
            if (receivedResponse) {
                break;
            }
#if TARGET_OS_IOS
            if ([Utils isPrivateLanAddress:address] &&
                [NSProcessInfo processInfo].systemUptime - started < REFUSED_AT_ONCE) {
                refusedLanAddress = address;
            }
#endif
        }
        
        if (receivedResponse) {
            Log(LOG_D, @"Received serverinfo response on try %d", i);
            break;
        }
    }

#if TARGET_OS_IOS && defined(NINED_LINK)
    if (!receivedResponse) {
        receivedResponse = [self tryTunnelAfterOpening:addresses];
        if (!receivedResponse && self.cancelled) {
            return; // not finished, as above
        }
    }
#endif

#if TARGET_OS_IOS
    // Offline although nothing timed out on the LAN: the Local Network permission may be off.
    // The menu of the PC then says so (MainFrameViewController hostLongClicked).
    _host.nineDLanDenied = !receivedResponse && refusedLanAddress != nil && !self.cancelled &&
        [Utils isLocalNetworkDeniedForAddress:refusedLanAddress];
#endif

    _host.state = receivedResponse ? StateOnline : StateOffline;
    if (receivedResponse) {
        Log(LOG_D, @"Received response from: %@\n{\n\t address:%@ \n\t localAddress:%@ \n\t externalAddress:%@ \n\t ipv6Address:%@ \n\t uuid:%@ \n\t mac:%@ \n\t pairState:%d \n\t online:%d \n\t activeAddress:%@ \n}", _host.name, _host.address, _host.localAddress, _host.externalAddress, _host.ipv6Address, _host.uuid, _host.mac, _host.pairState, _host.state, _host.activeAddress);
    }
}

// Asks one address for its serverinfo. YES when this PC answered there; the host and its
// database record are then updated.
- (BOOL) tryAddress:(NSString*)address {
    ServerInfoResponse* serverInfoResp = [self requestInfoAtAddress:address cert:_host.serverCert];
    if (![self checkResponse:serverInfoResp]) {
        return NO;
    }
#if TARGET_OS_IOS && defined(NINED_LINK)
    NSString *savedLocal = _host.localAddress;
    NSString *savedExternal = _host.externalAddress;
    NSString *savedAddress = _host.address;
    NSString *savedIpv6 = _host.ipv6Address;
#endif
    _host.activeAddress = address;
    [serverInfoResp populateHost:_host];
#if TARGET_OS_IOS && defined(NINED_LINK)
    // 9D Remote: an answer through the tunnel must never make 127.0.0.1 a
    // stored address of the PC (populateHost already ignores a 127.x or
    // 100.64/10 LocalIP; this also covers any other field)
    if ([NineDLink isLoopbackAddress:address]) {
        if ([NineDLink isLoopbackAddress:_host.localAddress]) {
            _host.localAddress = savedLocal;
        }
        if ([NineDLink isLoopbackAddress:_host.externalAddress]) {
            _host.externalAddress = savedExternal;
        }
        if ([NineDLink isLoopbackAddress:_host.address]) {
            _host.address = savedAddress;
        }
        if ([NineDLink isLoopbackAddress:_host.ipv6Address]) {
            _host.ipv6Address = savedIpv6;
        }
        if (_host.pairState == PairStatePaired) {
            [NineDLink notePairedPcAnswered:_host.uuid];
        }
        Log(LOG_D, @"%@ answered through the away-from-home tunnel", _host.name);
    }
#endif

    // Update the database using the response
    DataManager *dataManager = [[DataManager alloc] init];
    [dataManager updateHost:_host];
    return YES;
}

#if TARGET_OS_IOS && defined(NINED_LINK)
// 9D Remote "Play away from home": every other address failed. After a launch or a return to
// the foreground the tunnel needs a few seconds to open, longer than it takes the LAN
// addresses to fail, and it was not in this pass's address list then. Wait for it (up to
// TUNNEL_OPEN_WAIT) instead of showing the PC as offline, which would also cancel the
// automatic start of the game. A PC already shown as offline is simply polled again.
- (BOOL) tryTunnelAfterOpening:(NSArray*)triedAddresses {
    if (_host.uuid.length == 0) {
        return NO;
    }
    BOOL mayWait = _host.state != StateOffline;
    BOOL waited = NO;
    NSTimeInterval deadline = [NSProcessInfo processInfo].systemUptime + TUNNEL_OPEN_WAIT;
    NSString *tunnel = nil;
    while (!self.cancelled) {
        tunnel = [NineDLink tunnelAddress];
        if (tunnel != nil || !mayWait || ![NineDLink isProxyOpening] ||
            [NSProcessInfo processInfo].systemUptime >= deadline) {
            break;
        }
        waited = YES;
        [NSThread sleepForTimeInterval:0.2];
    }
    if (tunnel == nil || (!waited && [triedAddresses containsObject:tunnel])) {
        return NO;
    }
    for (int i = 0; i < TUNNEL_FIRST_TRIES && !self.cancelled; i++) {
        if ([self tryAddress:tunnel]) {
            Log(LOG_I, @"%@ found through the tunnel after it opened", _host.name);
            return YES;
        }
    }
    return NO;
}
#endif

- (ServerInfoResponse*) requestInfoAtAddress:(NSString*)address cert:(NSData*)cert {
    // Use the placeholder UID for initial discovery, then switch to the real
    // client UID after identifying a non-GFE host.
    BOOL useTrueUid = _host.uuid.length > 0 && !_host.isNvidiaServerSoftware;
    HttpManager* hMan = [[HttpManager alloc] initWithAddress:address
                                                  httpsPort:0
                                                 serverCert:cert
                                                 useTrueUid:useTrueUid];
    bool fastFail = true;
#if TARGET_OS_IOS
    // 9D Mobile: a LAN address answers fast or not at all, so away from home it must not
    // hold up the addresses after it
    hMan.shortFirstRequest = [Utils isPrivateLanAddress:address];
#if defined(NINED_LINK)
    if ([NineDLink isLoopbackAddress:address]) {
        // The tunnel may go through a slow relay, and nothing comes after it
        fastFail = false;
    }
    else if ([NineDLink tunnelAddress] != nil) {
        // The tunnel is still to come: every earlier address gets the short timeout
        hMan.shortFirstRequest = YES;
    }
#endif
#endif
    ServerInfoResponse* response = [[ServerInfoResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:response
                                                       withUrlRequest:[hMan newServerInfoRequest:fastFail]
                                       fallbackError:401 fallbackRequest:[hMan newHttpServerInfoRequest]]];
    return response;
}

- (BOOL) checkResponse:(ServerInfoResponse*)response {
    if ([response isStatusOk]) {
        // If the response is from a different host then do not update this host
        if ((_host.uuid == nil || [[response getStringTag:TAG_UNIQUE_ID] isEqualToString:_host.uuid])) {
            return YES;
        } else {
            Log(LOG_I, @"Received response from incorrect host: %@ expected: %@", [response getStringTag:TAG_UNIQUE_ID], _host.uuid);
        }
    }
    return NO;
}

@end
