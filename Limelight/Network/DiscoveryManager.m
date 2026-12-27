//
//  DiscoveryManager.m
//  Moonlight
//
//  Created by Diego Waxemberg on 1/1/15.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "DiscoveryManager.h"
#import "CryptoManager.h"
#import "HttpManager.h"
#import "Utils.h"
#import "DataManager.h"
#import "DiscoveryWorker.h"
#import "ServerInfoResponse.h"
#if TARGET_OS_IOS && defined(NINED_LINK)
#import "NineDLink.h"
#endif

#include <Limelight.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <netdb.h>

// 9D Remote: QR code of a saved PC (nineDFindSavedPcs). How long the code's own addresses are
// asked before the "Play away from home" tunnel, and when there is no tunnel to ask
static const NSTimeInterval NINED_SAVED_PC_LAN_FIRST = 2.0;
static const NSTimeInterval NINED_SAVED_PC_LAN_ONLY = 6.0;
#if TARGET_OS_IOS && defined(NINED_LINK)
// Longest wait for a tunnel that is still being opened; no new request starts after it
static const NSTimeInterval NINED_SAVED_PC_TUNNEL_WAIT = 10.0;
#endif

@implementation DiscoveryManager {
    NSMutableArray* _hostQueue;
    NSMutableSet* _pausedHosts;
    id<DiscoveryCallback> _callback;
    MDNSManager* _mdnsMan;
    NSOperationQueue* _opQueue;
    NSData* _cert;
    BOOL shouldDiscover;
}

- (id)initWithHosts:(NSArray *)hosts andCallback:(id<DiscoveryCallback>)callback {
    self = [super init];
    
    // Using addHostToDiscovery ensures no duplicates
    // will make it into the list from the database
    _callback = callback;
    shouldDiscover = NO;
    _hostQueue = [NSMutableArray array];
    _pausedHosts = [NSMutableSet set];
    for (TemporaryHost* host in hosts)
    {
        [self addHostToDiscovery:host];
    }
    [_callback updateAllHosts:_hostQueue];
    
    _opQueue = [[NSOperationQueue alloc] init];
    _mdnsMan = [[MDNSManager alloc] initWithCallback:self];
    [CryptoManager generateKeyPairUsingSSL];
    _cert = [CryptoManager readCertFromFile];
    return self;
}

+ (BOOL) isAddressLAN:(in_addr_t)addr {
    addr = htonl(addr);
    
    // 10.0.0.0/8
    if ((addr & 0xFF000000) == 0x0A000000) {
        return YES;
    }
    // 172.16.0.0/12
    else if ((addr & 0xFFF00000) == 0xAC100000) {
        return YES;
    }
    // 192.168.0.0/16
    else if ((addr & 0xFFFF0000) == 0xC0A80000) {
        return YES;
    }
    // 169.254.0.0/16
    else if ((addr & 0xFFFF0000) == 0xA9FE0000) {
        return YES;
    }
    // 100.64.0.0/10 - RFC6598 official CGN address (shouldn't see this in a LAN)
    else if ((addr & 0xFFC00000) == 0x64400000) {
        return YES;
    }
    
    return NO;
}

// This ensures that only RFC 1918 IPv4 addresses can be passed to
// the Add PC dialog. This is required to comply with Apple App Store
// Guideline 4.2.7a.
+ (BOOL) isProhibitedAddress:(NSString*)address {
#ifdef ENABLE_APP_STORE_RESTRICTIONS
    struct addrinfo hints;
    struct addrinfo* result;
    int err;
    
    // We're explicitly using AF_INET here because we don't want to
    // ever receive a synthesized IPv6 address here, even on NAT64.
    // IPv6 addresses are not restricted here because we cannot easily
    // tell whether they are local or not.
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_INET;
    err = getaddrinfo([address UTF8String], NULL, &hints, &result);
    if (err != 0 || result == NULL) {
        Log(LOG_W, @"getaddrinfo(%@) failed: %d", address, err);
        return NO;
    }
    
    if (result->ai_family != AF_INET) {
        // This should never happen due to our hints
        assert(result->ai_family == AF_INET);
        Log(LOG_W, @"Unexpected address family: %d", result->ai_family);
        freeaddrinfo(result);
        return NO;
    }
    
    BOOL ret = ![DiscoveryManager isAddressLAN:((struct sockaddr_in*)result->ai_addr)->sin_addr.s_addr];
    freeaddrinfo(result);

    return ret;
#else
    return NO;
#endif
}

- (ServerInfoResponse*) getServerInfoResponseForAddress:(NSString*)address {
    HttpManager* hMan = [[HttpManager alloc] initWithAddress:address httpsPort:0 serverCert:nil];
    ServerInfoResponse* serverInfoResponse = [[ServerInfoResponse alloc] init];
    [hMan executeRequestSynchronously:[HttpRequest requestForResponse:serverInfoResponse withUrlRequest:[hMan newServerInfoRequest:false] fallbackError:401 fallbackRequest:[hMan newHttpServerInfoRequest]]];
    return serverInfoResponse;
}

- (void) discoverHost:(NSString *)hostAddress withCallback:(void (^)(TemporaryHost *, NSString*))callback {
    BOOL prohibitedAddress = [DiscoveryManager isProhibitedAddress:hostAddress];
    NSString* prohibitedAddressMessage = [NSString stringWithFormat: @"Moonlight only supports adding PCs on your local network on %s.",
    #if TARGET_OS_TV
                                   "tvOS"
    #else
                                   "iOS"
    #endif
                             ];
    ServerInfoResponse* serverInfoResponse = [self getServerInfoResponseForAddress:hostAddress];
    
    TemporaryHost* host = nil;
    if ([serverInfoResponse isStatusOk]) {
        host = [[TemporaryHost alloc] init];
        host.activeAddress = host.address = hostAddress;
        host.state = StateOnline;
        [serverInfoResponse populateHost:host];
        
        // Check if this is a new PC
        if (![self getHostInDiscovery:host.uuid]) {
            // Enforce LAN restriction for App Store Guideline 4.2.7a
            if ([DiscoveryManager isProhibitedAddress:hostAddress]) {
                // We have a prohibited address. This might be because the user specified their WAN address
                // instead of their LAN address. If that's the case, we'll try their LAN address and if we
                // can reach it through that address, we'll allow it.
                ServerInfoResponse* lanInfo = [self getServerInfoResponseForAddress:host.localAddress];
                if ([lanInfo isStatusOk]) {
                    TemporaryHost* lanHost = [[TemporaryHost alloc] init];
                    [lanInfo populateHost:lanHost];
                    
                    if (![lanHost.uuid isEqualToString:host.uuid]) {
                        // This is a different host, so it's prohibited
                        prohibitedAddress = YES;
                    }
                    else {
                        // This is the same host that is reachable on the LAN
                        prohibitedAddress = NO;
                    }
                }
                else {
                    // LAN request failed, so it's a prohibited address
                    prohibitedAddress = YES;
                }
            }
            else {
                // It's an RFC 1918 IPv4 address or IPv6 address which counts as LAN
                prohibitedAddress = NO;
            }
            
            if (prohibitedAddress) {
                callback(nil, prohibitedAddressMessage);
                return;
            }
            else if ([DiscoveryManager isAddressLAN:inet_addr([hostAddress UTF8String])]) {
                // Don't send a STUN request if we're connected to a VPN. We'll likely get the VPN
                // gateway's external address rather than the external address of the LAN.
                if (![Utils isActiveNetworkVPN]) {
                    // This host was discovered over a permissible LAN address, so we can update our
                    // external address for this host.
                    struct in_addr wanAddr;
                    int err = LiFindExternalAddressIP4("stun.moonlight-stream.org", 3478, &wanAddr.s_addr);
                    if (err == 0) {
                        char addrStr[INET_ADDRSTRLEN];
                        inet_ntop(AF_INET, &wanAddr, addrStr, sizeof(addrStr));
                        host.externalAddress = [NSString stringWithFormat: @"%s", addrStr];
                    }
                }
            }
        }
        
        if (![self addHostToDiscovery:host]) {
            callback(nil, @"Host information updated");
        } else {
            callback(host, nil);
        }
    } else if (!prohibitedAddress) {
        callback(nil, @"Could not connect to host.\n\nIf you're hosting using GeForce Experience, make sure you've enabled the toggle on the SHIELD tab.\n\nIf you're hosting using Sunshine, ensure it is running properly. If you're using a non-default port, you will need to include that here.");
    } else {
        callback(nil, prohibitedAddressMessage);
    }
}

// 9D Mobile: QR pairing. Blocking (call off the main thread). The address is a LAN IPv4
// literal checked by NineDQrPayload, so the App Store LAN rule is already met.
- (TemporaryHost*) nineDFindOrAddHost:(NSString*)hostAddress
                     tailscaleAddress:(NSString*)tailscaleAddress
                         lanAddresses:(NSArray<NSString*>*)lanAddresses
                                isNew:(BOOL*)isNew {
    if (isNew != NULL) {
        *isNew = NO;
    }

    ServerInfoResponse* serverInfoResponse = [self getServerInfoResponseForAddress:hostAddress];
    if (![serverInfoResponse isStatusOk]) {
        return nil;
    }

    TemporaryHost* host = [[TemporaryHost alloc] init];
    host.activeAddress = host.address = hostAddress;
    host.state = StateOnline;
    [serverInfoResponse populateHost:host];
    if (host.uuid.length == 0) {
        return nil;
    }

    // The PC's Tailscale address (if the QR code has one) is kept as its external address:
    // discovery polls it after the LAN addresses, so the PC still answers away from home
    // when Tailscale runs on both devices. Set before the host is shared with a worker.
    if ([Utils isTailscaleAddress:tailscaleAddress]) {
        host.externalAddress = tailscaleAddress;
    }

    TemporaryHost* existingHost = [self getHostInDiscovery:host.uuid];
    NSString* oldExternalAddress = existingHost.externalAddress;
    NSString* oldLocalAddress = existingHost.localAddress;

    // The PC answered on its Tailscale (or a 169.254.x) address: its reply names only that one,
    // so without this the PC would have no LAN address and could not be found at home once
    // Tailscale is off. The code lists the PC's LAN addresses as they are now: keep the saved
    // one if it is among them, else take the first. Another machine at that address is never
    // mistaken for this PC (discovery compares the uuid), and the first real answer on the LAN
    // replaces it (ServerInfoResponse populateHost).
    if (lanAddresses.count > 0 && ![Utils isPrivateLanAddress:hostAddress]) {
        host.localAddress = [self nineDLanAddressOfCode:lanAddresses savedAddress:oldLocalAddress];
    }

    DataManager* dataManager = [[DataManager alloc] init];
    if ([self addHostToDiscovery:host]) {
        if (isNew != NULL) {
            *isNew = YES;
        }
        // At once, with all its addresses: its discovery worker saves it only after another answer
        [dataManager updateHost:host];
        return host;
    }

    // Known PC: addHostToDiscovery updated its address, keep its stored pair state
    existingHost = [self getHostInDiscovery:host.uuid];
    BOOL newExternal = [Utils isTailscaleAddress:host.externalAddress] && ![host.externalAddress isEqualToString:oldExternalAddress];
    BOOL newLocal = host.localAddress != nil && ![host.localAddress isEqualToString:oldLocalAddress];
    if (existingHost != nil && (newExternal || newLocal)) {
        // Save the new address now: it is needed when the phone is next away from home (or
        // back there), and the PC's discovery worker may not get an answer to save it before
        [dataManager updateHost:existingHost];
    }
    return existingHost;
}

// The LAN address to keep for a PC: the saved one if the code still lists it, else the code's first
- (NSString*) nineDLanAddressOfCode:(NSArray<NSString*>*)lanAddresses savedAddress:(NSString*)savedAddress {
    NSString* savedIp = savedAddress != nil ? [Utils addressPortStringToAddress:savedAddress] : nil;
    for (NSString* candidate in lanAddresses) {
        if (savedIp != nil && [[Utils addressPortStringToAddress:candidate] isEqualToString:savedIp]) {
            return candidate;
        }
    }
    return lanAddresses.firstObject;
}

- (NSArray<TemporaryHost*>*) nineDSavedPcsForCodeHosts:(NSArray<NSString*>*)codeHosts {
    NSMutableSet<NSString*>* codeIps = [NSMutableSet set];
    for (NSString* ip in codeHosts) {
        if ([Utils isTailscaleAddress:ip]) {
            [codeIps addObject:ip];
        }
    }
    NSMutableArray<TemporaryHost*>* online = [NSMutableArray array];
    NSMutableArray<TemporaryHost*>* others = [NSMutableArray array];
    if (codeIps.count == 0) {
        return online;
    }
    @synchronized (_hostQueue) {
        for (TemporaryHost* host in _hostQueue) {
            if (host.pairState != PairStatePaired || host.uuid.length == 0) {
                continue;
            }
            BOOL match = NO;
            for (NSString* saved in @[host.externalAddress ?: @"", host.address ?: @"", host.localAddress ?: @""]) {
                if ([Utils isTailscaleAddress:saved] && [codeIps containsObject:[Utils addressPortStringToAddress:saved]]) {
                    match = YES;
                }
            }
#if TARGET_OS_IOS && defined(NINED_LINK)
            for (NSString* ip in codeIps) {
                if ([NineDLink pairedPc:host.uuid answeredAtTailscaleIp:ip]) {
                    match = YES;
                }
            }
#endif
            if (match) {
                [(host.state == StateOnline ? online : others) addObject:host];
            }
        }
    }
    [online addObjectsFromArray:others];
    return online;
}

- (TemporaryHost*) nineDFindSavedPcs:(NSArray<TemporaryHost*>*)pcs
                         atAddresses:(NSArray<NSString*>*)addresses
                        lanAddresses:(NSArray<NSString*>*)lanAddresses
                     answeredAddress:(NSString**)answeredAddress {
    *answeredAddress = nil;
    BOOL useTunnel = NO;
#if TARGET_OS_IOS && defined(NINED_LINK)
    useTunnel = [NineDLink isEnabled] && ([NineDLink chosenPcId] != nil || [NineDLink isChoosingPc]);
#endif

    // The code's own addresses, all at the same time: at home the LAN answers at once
    NSTimeInterval start = [NSProcessInfo processInfo].systemUptime;
    NSTimeInterval limit = start + (useTunnel ? NINED_SAVED_PC_LAN_FIRST : NINED_SAVED_PC_LAN_ONLY);
    NSMutableDictionary<NSString*, NSString*>* answers = [NSMutableDictionary dictionary]; // address -> uuid
    for (NSString* address in addresses) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
            while (YES) {
                ServerInfoResponse* response = [self getServerInfoResponseForAddress:address];
                NSString* uuid = [response isStatusOk] ? [[response getStringTag:TAG_UNIQUE_ID] trim] : nil;
                if (uuid.length > 0) {
                    @synchronized (answers) {
                        answers[address] = uuid;
                    }
                    return;
                }
                // Refused at once (network just changing): again a second later
                if ([NSProcessInfo processInfo].systemUptime + 1 >= limit) {
                    return;
                }
                [NSThread sleepForTimeInterval:1];
            }
        });
    }
    // The first address in the given order where one of the PCs answered, nil if none;
    // another machine: the first address where a PC with another uuid answered
    NSString* (^answered)(BOOL) = ^NSString*(BOOL anotherMachine) {
        @synchronized (answers) {
            for (NSString* address in addresses) {
                NSString* uuid = answers[address];
                if (uuid == nil) {
                    continue;
                }
                BOOL ours = NO;
                for (TemporaryHost* pc in pcs) {
                    ours = ours || [uuid isEqualToString:pc.uuid];
                }
                if (ours != anotherMachine) {
                    return address;
                }
            }
        }
        return nil;
    };
    while (YES) {
        NSTimeInterval now = [NSProcessInfo processInfo].systemUptime;
        BOOL all;
        @synchronized (answers) {
            all = answers.count >= addresses.count;
        }
        NSString* address = answered(NO);
        // An answer over the Tailscale app gives the LAN one second to answer too
        if (address != nil && (all || now >= start + 1 || [Utils isPrivateLanAddress:address])) {
            *answeredAddress = address;
            return nil;
        }
        if (all || now >= limit) {
            break;
        }
        [NSThread sleepForTimeInterval:0.05];
    }

#if TARGET_OS_IOS && defined(NINED_LINK)
    if (useTunnel) {
        // Their discovery workers must not call them offline meanwhile
        for (TemporaryHost* pc in pcs) {
            [self pauseDiscoveryForHost:pc];
        }
        TemporaryHost* found = [self nineDAskTunnelForPcs:pcs];
        // The tunnel ends at the player's own Tailscale PC, and Sunshine says "paired" only over
        // HTTPS (pinned certificate): this is the real PC. An answer on the tunnel never tells the
        // LAN address, and the saved one may be out of date (DHCP): keep the code's, by the same
        // rule as in nineDFindOrAddHost
        if (found.pairState == PairStatePaired && lanAddresses.count > 0) {
            NSString* lanAddress = [self nineDLanAddressOfCode:lanAddresses savedAddress:found.localAddress];
            if (![lanAddress isEqualToString:found.localAddress]) {
                found.localAddress = lanAddress;
                [[[DataManager alloc] init] updateHost:found];
            }
        }
        for (TemporaryHost* pc in pcs) {
            [self resumeDiscoveryForHost:pc];
        }
        if (found != nil) {
            return found;
        }
    }
#endif

    // Late answer of the PC, or another one at the code's address (the PC's streaming software was
    // installed again and has a new uuid): the usual way, which asks before it pairs
    *answeredAddress = answered(NO) ?: answered(YES);
    return nil;
}

#if TARGET_OS_IOS && defined(NINED_LINK)
// Which of these PCs answers through the "Play away from home" tunnel (the uuid is compared)
- (TemporaryHost*) nineDAskTunnelForPcs:(NSArray<TemporaryHost*>*)pcs {
    NSTimeInterval deadline = [NSProcessInfo processInfo].systemUptime + NINED_SAVED_PC_TUNNEL_WAIT;
    NSString* tunnel = [NineDLink tunnelAddress];
    while (tunnel == nil && ([NineDLink isProxyOpening] || [NineDLink isChoosingPc]) &&
           [NSProcessInfo processInfo].systemUptime < deadline) {
        [NSThread sleepForTimeInterval:0.2];
        tunnel = [NineDLink tunnelAddress];
    }
    if (tunnel == nil) {
        return nil;
    }
    // The first request through a new tunnel also sets up the path to the PC and may time out
    for (int i = 0; i < 3; i++) {
        for (TemporaryHost* pc in pcs) {
            if ([[[DiscoveryWorker alloc] initWithHost:pc] tryAddress:tunnel]) {
                pc.state = StateOnline;
                return pc;
            }
            if ([NSProcessInfo processInfo].systemUptime >= deadline) {
                return nil;
            }
        }
    }
    return nil;
}
#endif

- (void) resetDiscoveryState {
    // Allow us to rediscover hosts that were already found before
    [_mdnsMan forgetHosts];
}

- (void) startDiscovery {
    if (shouldDiscover) {
        return;
    }
    
    Log(LOG_I, @"Starting discovery");
    shouldDiscover = YES;
#if TARGET_OS_IOS
    // 9D Mobile: no LAN (mDNS) auto-discovery, PCs are added only with the 9D launcher's
    // QR code. The saved PCs below are still polled. mDNS still browses (browseOnly, no PC
    // is ever added) so iOS asks for Local Network access when the PC list opens instead
    // of failing the first QR scan's serverinfo request.
    _mdnsMan.browseOnly = YES;
#endif
    [_mdnsMan searchForHosts];

    @synchronized (_hostQueue) {
        for (TemporaryHost* host in _hostQueue) {
            if (![_pausedHosts containsObject:host]) {
                [_opQueue addOperation:[self createWorkerForHost:host]];
            }
        }
    }
}

- (void) stopDiscovery {
    if (!shouldDiscover) {
        return;
    }
    
    Log(LOG_I, @"Stopping discovery");
    shouldDiscover = NO;
    [_mdnsMan stopSearching];
    [_opQueue cancelAllOperations];
}

- (void) stopDiscoveryBlocking {
    Log(LOG_I, @"Stopping discovery and waiting for workers to stop");
    
    if (shouldDiscover) {
        shouldDiscover = NO;
        [_mdnsMan stopSearching];
        [_opQueue cancelAllOperations];
    }
    
    // Ensure we always wait, just in case discovery
    // was stopped already but in an async manner that
    // left operations in progress.
    [_opQueue waitUntilAllOperationsAreFinished];
    
    Log(LOG_I, @"All discovery workers stopped");
}

- (BOOL) addHostToDiscovery:(TemporaryHost *)host {
    if (host.uuid.length == 0) {
        return NO;
    }
    
    TemporaryHost *existingHost = [self getHostInDiscovery:host.uuid];
    if (existingHost != nil) {
        // NB: Our logic here depends on the fact that we never propagate
        // the entire TemporaryHost to existingHost. In particular, when mDNS
        // discovers a PC and we poll it, we will do so over HTTP which will
        // not have accurate pair state. The fields explicitly copied below
        // are accurate though.
        
        // Update address of existing host
        if (host.address != nil) {
            existingHost.address = host.address;
        }
        if (host.localAddress != nil) {
            existingHost.localAddress = host.localAddress;
        }
        if (host.ipv6Address != nil) {
            existingHost.ipv6Address = host.ipv6Address;
        }
        // 9D Mobile: a Tailscale external address (from the 9D QR code) is only replaced
        // by another Tailscale address, never by a WAN address from ExternalIP or STUN
        if (host.externalAddress != nil &&
            (![Utils isTailscaleAddress:existingHost.externalAddress] || [Utils isTailscaleAddress:host.externalAddress])) {
            existingHost.externalAddress = host.externalAddress;
        }
        existingHost.activeAddress = host.activeAddress;
        existingHost.state = host.state;
        return NO;
    }
    else {
        @synchronized (_hostQueue) {
            [_hostQueue addObject:host];
            if (shouldDiscover) {
                [_opQueue addOperation:[self createWorkerForHost:host]];
            }
        }
        return YES;
    }
}

- (void) removeHostFromDiscovery:(TemporaryHost *)host {
    @synchronized (_hostQueue) {
        for (DiscoveryWorker* worker in [_opQueue operations]) {
            if ([worker getHost] == host) {
                [worker cancel];
            }
        }
        
        [_hostQueue removeObject:host];
        [_pausedHosts removeObject:host];
    }
}

- (void) pauseDiscoveryForHost:(TemporaryHost *)host {
    @synchronized (_hostQueue) {
        // Stop any worker for the host
        for (DiscoveryWorker* worker in [_opQueue operations]) {
            if ([worker getHost] == host) {
                [worker cancel];
            }
        }
        
        // Add it to the paused hosts list
        [_pausedHosts addObject:host];
    }
}

- (void) resumeDiscoveryForHost:(TemporaryHost *)host {
    @synchronized (_hostQueue) {
        // Remove it from the paused hosts list
        [_pausedHosts removeObject:host];
        
        // Start discovery again
        if (shouldDiscover) {
            [_opQueue addOperation:[self createWorkerForHost:host]];
        }
    }
}

// Override from MDNSCallback - called in a worker thread
- (void)updateHost:(TemporaryHost*)host {
#if TARGET_OS_IOS
    // 9D Mobile: mDNS only browses on iOS (browseOnly); ignore any result anyway
    Log(LOG_D, @"Ignoring host found through MDNS: %@", host.name);
#else
    // Discover the hosts before adding to eliminate duplicates
    Log(LOG_D, @"Found host through MDNS: %@:", host.name);
    // Since this is on a background thread, we do not need to use the opQueue
    DiscoveryWorker* worker = (DiscoveryWorker*)[self createWorkerForHost:host];
    [worker discoverHost];
    if ([self addHostToDiscovery:host]) {
        Log(LOG_I, @"Found new host through MDNS: %@:", host.name);
        @synchronized (_hostQueue) {
            [_callback updateAllHosts:_hostQueue];
        }
    } else {
        Log(LOG_D, @"Found existing host through MDNS: %@", host.name);
    }
#endif
}

- (TemporaryHost*) getHostInDiscovery:(NSString*)uuidString {
    @synchronized (_hostQueue) {
        for (TemporaryHost* discoveredHost in _hostQueue) {
            if (discoveredHost.uuid.length > 0 && [discoveredHost.uuid isEqualToString:uuidString]) {
                return discoveredHost;
            }
        }
    }
    return nil;
}

- (NSOperation*) createWorkerForHost:(TemporaryHost*)host {
    DiscoveryWorker* worker = [[DiscoveryWorker alloc] initWithHost:host];
    return worker;
}

@end
