//
//  NineDLink.h
//  Moonlight
//
//  9D Remote P0 "NineLink" (embedded Tailscale, design MOBILE-TAILSCALE-NHUNG-THIET-KE.md
//  sections 4-6): owner of the embedded Tailscale node (Go module ninelink/, linked as
//  Ninelink.xcframework, built by CI with gomobile) and of its loopback stream proxy
//  127.0.0.1:<Sunshine ports> -> PC on the player's tailnet. Mirrors the Android P0
//  (NineLinkP0.java).
//
//  Only in builds with NINELINK_P0 (branch p0-ninelink, iOS target only). P0 test code:
//  the node is started and stopped by hand on the NineLink P0 screen
//  (NineDLinkViewController), there is no idle/lease logic yet.
//
//  Every Ninelink (Go) call runs on ONE serial dispatch queue (they can block for
//  seconds); results and replies come back on the main queue. The proxy state used by
//  the discovery / stream / pairing hooks can be read from any thread.
//
//  Nothing here logs the login URL, keys or the account name: the Go side keeps its own
//  redacted log ring (Logs view).
//

#import <Foundation/Foundation.h>

#if TARGET_OS_IOS && defined(NINELINK_P0)

NS_ASSUME_NONNULL_BEGIN

// The proxy listens here; Moonlight streams to this address (one PC at a time in P0,
// iOS only has 127.0.0.1 for sure)
FOUNDATION_EXPORT NSString *const NineDLinkListenIP;
// Sunshine's default HTTP port (HTTPS = port - 5, RTSP = port + 21, UDP port + 9..11)
FOUNDATION_EXPORT const unsigned short NineDLinkDefaultBasePort;

// Called on the main queue; error is nil on success
typedef void (^NineDLinkResult)(NSString *_Nullable error);

// One status snapshot (see NineDLink fetchStatus:)
@interface NineDLinkStatus : NSObject
// ipn state (NoState, NeedsLogin, NeedsMachineAuth, Stopped, Starting, Running) or
// NotStarted, Initializing, StartFailed, Unknown
@property (nonatomic, copy) NSString *state;
// Login URL, only while the state is NeedsLogin, else "". Never log or store it.
@property (nonatomic, copy) NSString *authURL;
// JSON of Ninelink Self() ("{}" when not Running) and Peers() ("[]")
@property (nonatomic, copy) NSString *selfJson;
@property (nonatomic, copy) NSString *peersJson;
@end

@interface NineDLink : NSObject

// ---- proxy state for the hooks (any thread) ----

// The proxy is open (all its listeners) and was not found broken after the last return
// to the foreground
+ (BOOL)isProxyRunning;
// The PC's Tailscale IPv4 the proxy forwards to, nil when it is not running
+ (nullable NSString *)proxyPeerIp;
+ (unsigned short)proxyBasePort;
// "127.0.0.1:<base port>" while the proxy runs, else nil
+ (nullable NSString *)tunnelAddress;
// YES when addressPort ("a.b.c.d" or "a.b.c.d:port") is the proxy's address while the
// proxy runs (the stream / pairing / discovery go through the tunnel)
+ (BOOL)isTunnelAddress:(nullable NSString *)addressPort;
// YES for any 127.0.0.0/8 address(:port)
+ (BOOL)isLoopbackAddress:(nullable NSString *)addressPort;
// Error of the last proxy (re)start after a return to the foreground, or nil
+ (nullable NSString *)lastProxyError;

// ---- node control (serial queue, result on the main queue) ----

// Starts the node with its state in Application Support/ninelink (excluded from
// backups). If it is not logged in, tsnet starts an interactive login by itself.
+ (void)startWithResult:(nullable NineDLinkResult)result;
// Stops the proxy and the node; the login stays in the state directory
+ (void)stopWithResult:(nullable NineDLinkResult)result;
// Logs out (control removes / expires the node key), stops, deletes the node state files.
// If the node is not running Go still deletes the local state and returns an error
// saying control was not told.
+ (void)logoutWithResult:(nullable NineDLinkResult)result;
// Opens the stream proxy 127.0.0.1:<ports> -> peerIp:<ports> (ports from basePort)
+ (void)startProxyToPeer:(NSString *)peerIp basePort:(unsigned short)basePort result:(nullable NineDLinkResult)result;
+ (void)stopProxyWithResult:(nullable NineDLinkResult)result;

// ---- queries (serial queue, reply on the main queue) ----

+ (void)fetchStatus:(void (^)(NineDLinkStatus *status))reply;
// Disco ping of the proxy's PC (up to ~3 s): JSON {direct, endpoint, derpRegion,
// latencyMs, error}; nil when the proxy is not running
+ (void)fetchPathInfo:(void (^)(NSString *_Nullable json))reply;
// The Go log ring (URLs, keys, long tokens redacted)
+ (void)fetchLogs:(void (^)(NSString *logs))reply;
// JSON {tailscaleVersion, logtailCompiledIn, noLogsNoSupport}
+ (void)fetchBuildInfo:(void (^)(NSString *json))reply;

// NineLink P0 text in the device's language (Vietnamese / English, like NineDText)
+ (NSString *)text:(NSString *)key;

@end

NS_ASSUME_NONNULL_END

#endif
