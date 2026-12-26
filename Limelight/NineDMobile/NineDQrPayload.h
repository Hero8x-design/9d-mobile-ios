//
//  NineDQrPayload.h
//  Moonlight
//
//  9D Mobile: pairing data from the QR code shown by the 9D launcher (contract v1):
//    ninedm://pair?v=1&h=<ip1>[,<ip2>,<ip3>]&p=<httpPort>&pin=<4 digits>&n=<url-escaped PC name>
//  Same rules as the Android QrPayload.java. The older launcher text "9dm://pair?..." is
//  accepted too. Only "ninedm" is registered in Info.plist (a scheme must start with a letter).
//

#import <Foundation/Foundation.h>

#if TARGET_OS_IOS

FOUNDATION_EXPORT NSString *const NineDQrScheme;        // "ninedm" (launcher QR text, registered URL scheme)
FOUNDATION_EXPORT NSString *const NineDQrLegacyScheme;  // "9dm" (older launcher QR text, still accepted)
FOUNDATION_EXPORT const int NineDQrDefaultPort;         // 47989

typedef NS_ENUM(NSInteger, NineDQrError) {
    NineDQrErrorNone = 0,
    // Not a 9D Mobile pairing code, or a field is broken
    NineDQrErrorInvalid,
    // A newer launcher made it ("v" is not 1): the app must be updated
    NineDQrErrorUnsupportedVersion,
};

@interface NineDQrPayload : NSObject

// Hosts in the launcher's order (best first), 1..3 LAN IPv4 literals
@property (nonatomic, readonly, copy) NSArray<NSString *> *hosts;
@property (nonatomic, readonly) int port;
@property (nonatomic, readonly, copy) NSString *pin;
// For display only; never empty (falls back to the first host)
@property (nonatomic, readonly, copy) NSString *pcName;

// nil when the text is not a valid code; error (optional) tells why
+ (instancetype)parse:(NSString *)raw error:(NineDQrError *)error;

// True when the text starts with "ninedm:" or "9dm:" (case-insensitive); no other checks
+ (BOOL)hasPairingScheme:(NSString *)text;

// True for a dotted IPv4 literal in 10/8, 172.16/12, 192.168/16, 100.64/10 or 169.254/16
+ (BOOL)isLanIPv4:(NSString *)host;

// All hosts joined for display, e.g. "192.168.1.23, 10.0.0.5"
- (NSString *)hostsForDisplay;

// Address string for a host as Moonlight stores it ("ip" or "ip:port")
- (NSString *)addressForHost:(NSString *)host;

// addressForHost: of the first host in Tailscale's 100.64/10 range other than
// answeredHost (the host the PC answered on); answeredHost itself when it is the only
// Tailscale host of the code; nil when the code has none
- (NSString *)tailscaleAddressForAnsweredHost:(NSString *)answeredHost;

// "ip:port" of the code's private LAN hosts (10/8, 172.16/12, 192.168/16), best first;
// empty when it has none
- (NSArray<NSString *> *)lanAddresses;

@end

#endif
