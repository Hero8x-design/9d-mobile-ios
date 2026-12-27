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
// 9D Remote: the saved, paired PCs a QR code belongs to, online ones first (more than one only
// when an old record of a reinstalled PC is still there). codeHosts: the code's IPv4 addresses.
// A PC matches when one of them is its saved Tailscale address, or the Tailscale address at
// which it answered through "Play away from home". Never by name or LAN address.
- (NSArray<TemporaryHost*>*) nineDSavedPcsForCodeHosts:(NSArray<NSString*>*)codeHosts;
// Blocking. Looks for those PCs: first at the code's addresses (all at once, 2 s when "Play away
// from home" can be used, else 6 s), then through its tunnel. Returns the PC that answered
// through the tunnel (online, ready to be opened like with a tap; lanAddresses as above).
// Else nil, and answeredAddress is the address of the code to go on with as usual, if any.
// The code's PIN is not passed on: nothing is ever paired through the tunnel.
- (TemporaryHost*) nineDFindSavedPcs:(NSArray<TemporaryHost*>*)pcs
                         atAddresses:(NSArray<NSString*>*)addresses
                        lanAddresses:(NSArray<NSString*>*)lanAddresses
                     answeredAddress:(NSString**)answeredAddress;

@end
