//
//  NineDLink.h
//  Moonlight
//
//  9D Remote "Play away from home": owner of the embedded Tailscale node (Go module
//  ninelink/, linked as Ninelink.xcframework, built by CI with gomobile) and of its
//  loopback stream proxy 127.0.0.1:<Sunshine ports> -> PC on the player's own tailnet.
//
//  Only in builds with NINED_LINK (iOS target). Off until the player turns it on
//  (NineDLinkViewController): before that nothing is started and nothing is sent to
//  Tailscale. While it is on, the node starts with the app and the proxy to the chosen PC
//  is opened again after each launch and each return to the foreground. LAN addresses are
//  always tried before the proxy (DiscoveryWorker), and a PC is never paired through it.
//
//  Every Ninelink (Go) call runs on ONE serial dispatch queue (they can block for
//  seconds); results and replies come back on the main queue. The proxy state used by
//  the discovery / stream / pairing hooks can be read from any thread.
//
//  Nothing here logs the login URL, keys or the account name: the Go side keeps its own
//  redacted log ring (in memory only).
//

#import <Foundation/Foundation.h>

#if TARGET_OS_IOS && defined(NINED_LINK)

NS_ASSUME_NONNULL_BEGIN

// The proxy listens here; Moonlight streams to this address (one PC at a time, iOS only
// has 127.0.0.1 for sure)
FOUNDATION_EXPORT NSString *const NineDLinkListenIP;
// Sunshine's default HTTP port (HTTPS = port - 5, RTSP = port + 21, UDP port + 9..11)
FOUNDATION_EXPORT const unsigned short NineDLinkDefaultBasePort;

// Called on the main queue; error (player-readable) is nil on success
typedef void (^NineDLinkResult)(NSString *_Nullable error);

// Who answers at the other end of the open proxy (see NineDLink checkPc:)
typedef NS_ENUM(NSInteger, NineDLinkPcCheck) {
    NineDLinkPcNoAnswer,    // no streaming software (Sunshine) answered
    NineDLinkPcNotPaired,   // it answered, but that PC is not paired with this app
    NineDLinkPcReady,       // a PC paired with this app answered
};

// How a PC of the account is known to be a PC paired with this app
typedef NS_ENUM(NSInteger, NineDLinkPcMatch) {
    NineDLinkPcMatchNone,
    NineDLinkPcMatchName,       // same name as a paired PC (upper / lower case ignored)
    NineDLinkPcMatchAddress,    // its Tailscale address is saved with a paired PC (QR code)
};

// One PC of the account's list (NineDLinkStatus pcs)
@interface NineDLinkPc : NSObject
@property (nonatomic, copy) NSString *pcId;     // Tailscale's stable node id
@property (nonatomic, copy) NSString *name;
@property (nonatomic) BOOL windows;             // NO = Tailscale does not know its system yet
@property (nonatomic) BOOL online;
@property (nonatomic) BOOL expired;
@property (nonatomic, copy) NSArray<NSString *> *ips;   // Tailscale addresses, never shown
@property (nonatomic) NineDLinkPcMatch match;
@end

// One status snapshot (see NineDLink fetchStatus:)
@interface NineDLinkStatus : NSObject
// ipn state (NoState, NeedsLogin, NeedsMachineAuth, Stopped, Starting, Running) or
// NotStarted, Initializing, StartFailed, Unknown
@property (nonatomic, copy) NSString *state;
// Login URL, only while the state is NeedsLogin, else "". Never log or store it.
@property (nonatomic, copy) NSString *authURL;
// JSON of Ninelink Self() ("{}" when not Running)
@property (nonatomic, copy) NSString *selfJson;
// The PCs of the account that can be chosen (empty when not Running): the ones paired with
// this app first, then online ones. Only Windows (the game and the 9D launcher run nowhere
// else; an empty system name is kept, Tailscale may not know it yet), and not devices of
// people this account only shares something with.
@property (nonatomic, copy) NSArray<NineDLinkPc *> *pcs;
@end

@interface NineDLink : NSObject

// ---- settings (any thread) ----

// The player turned "Play away from home" on (remembered across launches)
+ (BOOL)isEnabled;
// Tailscale data of an earlier start is on this device
+ (BOOL)hasLocalData;
// The chosen PC: Tailscale's stable node id (not the IP address, which may change), its
// name for the screen, and Sunshine's HTTP port
+ (nullable NSString *)chosenPcId;
+ (nullable NSString *)chosenPcName;
+ (unsigned short)basePort;
// YES when port and the ports derived from it can be used
+ (BOOL)isValidBasePort:(NSInteger)port;

// "9d-remote-<model>-<4 random characters>": this device's name in the Tailscale account
+ (NSString *)hostname;

// ---- proxy state for the hooks (any thread) ----

// The proxy is open (all its listeners)
+ (BOOL)isProxyRunning;
// The proxy is being opened (node starting, waiting for the network...)
+ (BOOL)isProxyOpening;
// "127.0.0.1:<base port>" while the proxy runs, else nil
+ (nullable NSString *)tunnelAddress;
// YES for any 127.0.0.0/8 address(:port): on iOS that can only be the proxy, running or not
+ (BOOL)isLoopbackAddress:(nullable NSString *)addressPort;
// A PC paired with this app answered through the open proxy (DiscoveryWorker): remembers, in
// memory only, that the Tailscale address behind the proxy is this PC
+ (void)notePairedPcAnswered:(NSString *)uuid;
// YES when that paired PC was the last one to answer at this Tailscale address (a bare IPv4)
+ (BOOL)pairedPc:(NSString *)uuid answeredAtTailscaleIp:(NSString *)ip;
// Why the proxy could not be opened (player-readable), or nil
+ (nullable NSString *)lastProxyError;
// No PC is chosen and the app is still finding out whether it can choose one by itself (about
// 5 seconds after the login). NO once it is clear that the player has to choose.
+ (BOOL)isChoosingPc;

// ---- control (main thread, result on the main queue) ----

// App launch: starts the node and opens the proxy again if the player left the feature on.
// Does nothing at all (no Tailscale code runs) when it is off.
+ (void)resumeIfEnabled;
// Turns the feature on: starts the node with its state in Application Support/ninelink
// (excluded from backups). If it is not logged in, tsnet asks for a login by itself.
+ (void)turnOnWithResult:(nullable NineDLinkResult)result;
// Turns it off: closes the proxy and stops the node. The login and the chosen PC are kept.
+ (void)turnOffWithResult:(nullable NineDLinkResult)result;
// Turns it off, tells Tailscale to log this device out (when the node is running), then
// deletes the node's local state and forgets the chosen PC. The error says when Tailscale
// could not be told; the local state is deleted in any case.
+ (void)logoutWithResult:(nullable NineDLinkResult)result;
// Remembers this PC and opens the proxy to it. Also done by itself while the feature is on, no
// PC is chosen and it is clear which one it is: the account's PC that is paired with this app,
// or its only PC (startAutoChooseOnQueue in NineDLink.m)
+ (void)choosePcWithId:(NSString *)pcId name:(NSString *)name;
// Another Sunshine HTTP port; the proxy is opened again on it
+ (void)setBasePort:(unsigned short)port;

// ---- queries (serial queue, reply on the main queue) ----

+ (void)fetchStatus:(void (^)(NineDLinkStatus *status))reply;
// Disco ping of the proxy's PC (up to ~3 s): JSON {direct, endpoint, derpRegion,
// latencyMs, error}; nil when the proxy is not running
+ (void)fetchPathInfo:(void (^)(NSString *_Nullable json))reply;
// Asks the PC through the open proxy for its serverinfo (up to ~5 s, background queue). code:
// the NSURLError code (or HTTP status) of a missing answer, for the support line; else 0
+ (void)checkPc:(void (^)(NineDLinkPcCheck result, NSInteger code))reply;
// The Go log ring (URLs, keys, long tokens redacted)
+ (void)fetchLogs:(void (^)(NSString *logs))reply;
// JSON {tailscaleVersion, logtailCompiledIn, noLogsNoSupport}
+ (void)fetchBuildInfo:(void (^)(NSString *json))reply;

// "Play away from home" text in the device's language (Vietnamese / English, like NineDText)
+ (NSString *)text:(NSString *)key;

@end

NS_ASSUME_NONNULL_END

#endif
