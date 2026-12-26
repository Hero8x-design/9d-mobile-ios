//
//  DiscoveryManager.h
//  Moonlight
//
//  Created by Diego Waxemberg on 1/1/15.
//  Copyright (c) 2015 Moonlight Stream. All rights reserved.
//

#import "MDNSManager.h"
#import "TemporaryHost.h"

@protocol DiscoveryCallback <NSObject>

- (void) updateAllHosts:(NSArray*)hosts;

@end

@interface DiscoveryManager : NSObject <MDNSCallback>

- (id) initWithHosts:(NSArray*)hosts andCallback:(id<DiscoveryCallback>) callback;
- (void) startDiscovery;
- (void) stopDiscovery;
- (void) stopDiscoveryBlocking;
- (void) resetDiscoveryState;
- (BOOL) addHostToDiscovery:(TemporaryHost*)host;
- (void) removeHostFromDiscovery:(TemporaryHost*)host;
- (void) pauseDiscoveryForHost:(TemporaryHost *)host;
- (void) resumeDiscoveryForHost:(TemporaryHost *)host;
- (void) discoverHost:(NSString*)hostAddress withCallback:(void (^)(TemporaryHost*, NSString*))callback;
// 9D Mobile: blocking serverinfo at hostAddress; returns the PC already in the list
// (address updated) or adds it (isNew = YES). nil when the PC does not answer.
// tailscaleAddress (optional, 100.64/10 from the same QR code) becomes the PC's
// external address, polled after its LAN addresses, to reach it away from home.
// lanAddresses (optional, "ip:port" from the same QR code): when the PC answered on its
// Tailscale address, one of them becomes its local address, which that answer does not tell.
- (TemporaryHost*) nineDFindOrAddHost:(NSString*)hostAddress
                     tailscaleAddress:(NSString*)tailscaleAddress
                         lanAddresses:(NSArray<NSString*>*)lanAddresses
                                isNew:(BOOL*)isNew;

@end
