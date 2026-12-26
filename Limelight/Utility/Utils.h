//
//  Utils.h
//  Moonlight
//
//  Created by Diego Waxemberg on 10/20/14.
//  Copyright (c) 2014 Moonlight Stream. All rights reserved.
//

@interface Utils : NSObject

typedef NS_ENUM(int, PairState) {
    PairStateUnknown,
    PairStateUnpaired,
    PairStatePaired
};

typedef NS_ENUM(int, State) {
    StateUnknown,
    StateOffline,
    StateOnline
};

+ (NSData*) randomBytes:(NSInteger)length;
+ (NSString*) bytesToHex:(NSData*)data;
+ (NSData*) hexToBytes:(NSString*) hex;
+ (void) addHelpOptionToDialog:(UIAlertController*)dialog;
+ (BOOL) isActiveNetworkVPN;
+ (BOOL) parseAddressPortString:(NSString*)addressPort address:(NSRange*)address port:(NSRange*)port;
+ (NSString*) addressPortStringToAddress:(NSString*)addressPort;
+ (unsigned short) addressPortStringToPort:(NSString*)addressPort;
+ (NSString*) addressAndPortToAddressPortString:(NSString*)address port:(unsigned short)port;
// 9D Mobile: YES for an IPv4 address ("ip" or "ip:port") in 100.64.0.0/10 (Tailscale)
+ (BOOL) isTailscaleAddress:(NSString*)addressPort;
// 9D Mobile: YES for an IPv4 address ("ip" or "ip:port") in 10/8, 172.16/12 or 192.168/16
// (not 169.254/16, which changes, and not Tailscale's 100.64/10)
+ (BOOL) isPrivateLanAddress:(NSString*)addressPort;
#if TARGET_OS_IOS
// 9D Mobile: YES when iOS itself refuses connections to this address because the Local
// Network permission is off. Blocks up to 1 second, call off the main thread.
+ (BOOL) isLocalNetworkDeniedForAddress:(NSString*)addressPort;
#endif
+ (CGSize) getDisplayResolutionForWindow:(UIWindow*)window safeArea:(BOOL)safeArea;

#if !TARGET_OS_TV
+ (void) launchUrl:(NSString*)urlString;
#endif

@end

@interface NSString (NSStringWithTrim)

- (NSString*) trim;

@end
