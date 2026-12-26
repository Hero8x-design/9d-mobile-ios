//
//  NineDLink.m
//  Moonlight
//
//  9D Remote P0 "NineLink" (see NineDLink.h). Mirrors the Android P0 (NineLinkP0.java).
//

#import "NineDLink.h"

#if TARGET_OS_IOS && defined(NINELINK_P0)

#import <UIKit/UIKit.h>
#import <Network/Network.h>
#import <os/lock.h>
#import <sys/utsname.h>
#import <Ninelink/Ninelink.h>

#import "Utils.h"

NSString *const NineDLinkListenIP = @"127.0.0.1";
const unsigned short NineDLinkDefaultBasePort = 47989;

static NSString *const NineDLinkHostSuffixKey = @"NineLinkP0HostSuffix";
// Network changes come in bursts: one SetDefaultInterface + Rebind per burst
static const int64_t NINED_LINK_NET_DEBOUNCE_NS = 500 * NSEC_PER_MSEC;
// After a return to the foreground the node may need a few seconds to be Running again
// before the proxy can be reopened (checked once a second, up to this many times)
static const int NINED_LINK_PROXY_RETRIES = 20;

@implementation NineDLinkStatus
@end

// ---- proxy state read by the hooks (any thread, under sLock) ----
static os_unfair_lock sLock = OS_UNFAIR_LOCK_INIT;
static BOOL sProxyRunning;
static NSString *sProxyPeer;
static unsigned short sProxyPort;
static NSString *sProxyError;

// ---- touched only on the serial queue ----
static BOOL sNodeWanted;            // started on the P0 screen and not stopped since
static NSString *sWantedPeer;       // proxy the tester opened (kept across foreground restarts)
static unsigned short sWantedPort;
static NSUInteger sProxyGeneration; // bumped on every proxy change, cancels stale retries
static nw_path_monitor_t sPathMonitor;
static NSString *sDefaultIfName;
static NSUInteger sNetGeneration;
static BOOL sFirstPathUpdate;

static dispatch_queue_t NineDLinkQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("online.ninedragons.ninelink", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static NSString *NineDLinkErrorText(NSError *error) {
    NSString *text = error.localizedDescription;
    return text.length > 0 ? text : @"error";
}

static void NineDLinkPost(NineDLinkResult result, NSString *error) {
    if (result != nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            result(error);
        });
    }
}

static void NineDLinkSetProxyState(BOOL running, NSString *peer, unsigned short port, NSString *error) {
    os_unfair_lock_lock(&sLock);
    sProxyRunning = running;
    sProxyPeer = running ? [peer copy] : nil;
    sProxyPort = running ? port : 0;
    sProxyError = [error copy];
    os_unfair_lock_unlock(&sLock);
}

// ---- texts (Vietnamese / English, same rule as NineDText) ----

static NSDictionary<NSString *, NSString *> *NineDLinkTextsEnglish(void) {
    return @{
        @"title": @"NineLink P0",
        @"menu": @"NineLink P0 (play away from home)",
        @"p0_note": @"P0 test build, not for release. Logs this phone into your own Tailscale account inside the app (no VPN). The PC must run the official Tailscale app with the same account.",
        @"state": @"State: %@ (%@)",
        @"st_not_started": @"node off",
        @"st_starting": @"starting",
        @"st_needs_login": @"login needed",
        @"st_machine_auth": @"waiting for device approval in the Tailscale admin console",
        @"st_stopped": @"stopped",
        @"st_running": @"ready",
        @"st_failed": @"start failed (see Logs)",
        @"st_unknown": @"unknown",
        @"start": @"Start node",
        @"stop": @"Stop node",
        @"login": @"Log in to Tailscale",
        @"login_hint": @"Log in in the browser; it closes by itself when the login is done (or tap Done). You can also open this link or scan this QR code on another device:",
        @"login_warning": @"Do not share this link or QR code: whoever opens it first adds this phone to their Tailscale account.",
        @"login_captured": @"The screen is being recorded, mirrored or AirPlayed, so the login link and QR code are hidden. Stop it to see them, or use \"Log in to Tailscale\" above.",
        @"account": @"Account: %@",
        @"account_none": @"(not logged in)",
        @"tailnet": @"Tailnet: %@",
        @"self_ip": @"This phone: %@",
        @"self_host": @"Device name: %@",
        @"key_expiry": @"Key expires: %@",
        @"logout": @"Log out",
        @"logout_confirm": @"Log this phone out of Tailscale and delete its node key? You will have to log in again.",
        @"cancel": @"Cancel",
        @"close": @"Close",
        @"ok": @"OK",
        @"peers": @"Devices in this Tailscale account (tap the PC to connect)",
        @"peers_none": @"No devices yet",
        @"online": @"online",
        @"offline": @"offline",
        @"key_expired": @"key expired",
        @"shared": @"shared device",
        @"base_port": @"Sunshine HTTP port:",
        @"bad_port": @"Invalid port",
        @"proxy_on": @"Tunnel: %@ → %@ (port %u) running",
        @"proxy_off": @"Tunnel: off",
        @"proxy_lost": @"Tunnel lost after returning to the app: %@",
        @"proxy_stop": @"Stop tunnel",
        @"proxy_hint": @"While the tunnel runs, a saved PC that is not reachable on Wi-Fi or Tailscale shows up online through it. Go back to the PC list and start the game as usual. The tunnel is reopened each time you come back to the app.",
        @"path_direct": @"Path: direct (%@), %@ ms",
        @"path_relay": @"Path: relay (DERP %@), %@ ms",
        @"path_unknown": @"Path: unknown (%@)",
        @"logs": @"Logs",
        @"build": @"Tailscale %@ · log upload compiled in: %@",
        @"error": @"Error: %@",
        @"pair_blocked": @"Pairing through the tunnel is not allowed. Pair at home, on the same Wi-Fi as the PC.",
    };
}

static NSDictionary<NSString *, NSString *> *NineDLinkTextsVietnamese(void) {
    return @{
        @"title": @"NineLink P0",
        @"menu": @"NineLink P0 (chơi ngoài nhà)",
        @"p0_note": @"Bản thử P0, không phát hành. Đăng nhập điện thoại này vào tài khoản Tailscale của chính bạn ngay trong app (không dùng VPN). PC phải chạy app Tailscale chính thức cùng tài khoản.",
        @"state": @"Trạng thái: %@ (%@)",
        @"st_not_started": @"node đang tắt",
        @"st_starting": @"đang khởi động",
        @"st_needs_login": @"cần đăng nhập",
        @"st_machine_auth": @"chờ duyệt thiết bị trong trang quản trị Tailscale",
        @"st_stopped": @"đã dừng",
        @"st_running": @"đã sẵn sàng",
        @"st_failed": @"khởi động lỗi (xem Nhật ký)",
        @"st_unknown": @"chưa rõ",
        @"start": @"Bật node",
        @"stop": @"Tắt node",
        @"login": @"Đăng nhập Tailscale",
        @"login_hint": @"Đăng nhập trên trình duyệt; đăng nhập xong trình duyệt tự đóng (hoặc bấm Xong). Cũng có thể mở link hoặc quét mã QR này trên máy khác:",
        @"login_warning": @"Không chia sẻ link/mã QR này: ai mở trước thì điện thoại này vào tài khoản Tailscale của người đó.",
        @"login_captured": @"Màn hình đang bị quay, chiếu hoặc phát AirPlay nên link và mã QR đăng nhập bị ẩn. Tắt đi để xem, hoặc bấm \"Đăng nhập Tailscale\" ở trên.",
        @"account": @"Tài khoản: %@",
        @"account_none": @"(chưa đăng nhập)",
        @"tailnet": @"Tailnet: %@",
        @"self_ip": @"Điện thoại này: %@",
        @"self_host": @"Tên thiết bị: %@",
        @"key_expiry": @"Khóa hết hạn: %@",
        @"logout": @"Đăng xuất",
        @"logout_confirm": @"Đăng xuất điện thoại này khỏi Tailscale và xóa khóa node? Lần sau phải đăng nhập lại.",
        @"cancel": @"Hủy",
        @"close": @"Đóng",
        @"ok": @"OK",
        @"peers": @"Máy trong tài khoản Tailscale này (chạm vào PC để nối)",
        @"peers_none": @"Chưa thấy máy nào",
        @"online": @"trực tuyến",
        @"offline": @"ngoại tuyến",
        @"key_expired": @"khóa hết hạn",
        @"shared": @"máy được chia sẻ",
        @"base_port": @"Cổng HTTP Sunshine:",
        @"bad_port": @"Cổng không hợp lệ",
        @"proxy_on": @"Đường hầm: %@ → %@ (cổng %u) đang chạy",
        @"proxy_off": @"Đường hầm: tắt",
        @"proxy_lost": @"Mất đường hầm sau khi quay lại app: %@",
        @"proxy_stop": @"Tắt đường hầm",
        @"proxy_hint": @"Khi đường hầm chạy, PC đã lưu mà không tới được qua Wi-Fi hay Tailscale sẽ hiện trực tuyến qua đường hầm. Quay lại danh sách PC và vào game như bình thường. Mỗi lần quay lại app, đường hầm được mở lại.",
        @"path_direct": @"Đường đi: trực tiếp (%@), %@ ms",
        @"path_relay": @"Đường đi: qua máy chuyển tiếp (DERP %@), %@ ms",
        @"path_unknown": @"Đường đi: chưa rõ (%@)",
        @"logs": @"Nhật ký",
        @"build": @"Tailscale %@ · có mã gửi log: %@",
        @"error": @"Lỗi: %@",
        @"pair_blocked": @"Không ghép máy qua đường hầm. Hãy ghép ở nhà, cùng Wi-Fi với PC.",
    };
}

@implementation NineDLink

+ (NSString *)text:(NSString *)key {
    static NSDictionary<NSString *, NSString *> *english;
    static NSDictionary<NSString *, NSString *> *localized;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        english = NineDLinkTextsEnglish();
        NSString *lang = [[NSLocale preferredLanguages] firstObject];
        localized = (lang != nil && [lang hasPrefix:@"vi"]) ? NineDLinkTextsVietnamese() : english;
    });
    if (key == nil) {
        return @"";
    }
    return localized[key] ?: english[key] ?: key;
}

// ---- proxy state for the hooks ----

+ (BOOL)isProxyRunning {
    os_unfair_lock_lock(&sLock);
    BOOL running = sProxyRunning;
    os_unfair_lock_unlock(&sLock);
    return running;
}

+ (NSString *)proxyPeerIp {
    os_unfair_lock_lock(&sLock);
    NSString *peer = sProxyRunning ? sProxyPeer : nil;
    os_unfair_lock_unlock(&sLock);
    return peer;
}

+ (unsigned short)proxyBasePort {
    os_unfair_lock_lock(&sLock);
    unsigned short port = sProxyRunning ? sProxyPort : 0;
    os_unfair_lock_unlock(&sLock);
    return port;
}

+ (NSString *)lastProxyError {
    os_unfair_lock_lock(&sLock);
    NSString *error = sProxyError;
    os_unfair_lock_unlock(&sLock);
    return error;
}

+ (NSString *)tunnelAddress {
    unsigned short port = [self proxyBasePort];
    if (port == 0) {
        return nil;
    }
    return [Utils addressAndPortToAddressPortString:NineDLinkListenIP port:port];
}

+ (BOOL)isTunnelAddress:(NSString *)addressPort {
    if (addressPort.length == 0 || ![self isProxyRunning]) {
        return NO;
    }
    return [[Utils addressPortStringToAddress:addressPort] isEqualToString:NineDLinkListenIP];
}

+ (BOOL)isLoopbackAddress:(NSString *)addressPort {
    if (addressPort.length == 0) {
        return NO;
    }
    return [[Utils addressPortStringToAddress:addressPort] hasPrefix:@"127."];
}

// ---- setup ----

+ (void)setupOnce {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // iOS suspends the app's sockets in the background (listening sockets may even be
        // reclaimed) and the stream always ends there: rebind the node and reopen the
        // proxy when the app comes back
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillEnterForegroundNotification
                                                          object:nil
                                                           queue:nil
                                                      usingBlock:^(NSNotification *note) {
            [NineDLink handleWillEnterForeground];
        }];
    });
}

// Application Support/ninelink: created with file protection "until first unlock" (the
// default class, written out so it stays that way) and excluded from iCloud / iTunes
// backups, so the node key is never copied to another device (design 5.2). Queue only.
+ (NSString *)prepareStateDir:(NSString **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSURL *base = [[fm URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask] firstObject];
    if (base == nil) {
        *error = @"no Application Support directory";
        return nil;
    }
    NSURL *dir = [base URLByAppendingPathComponent:@"ninelink" isDirectory:YES];
    NSError *err = nil;
    if (![fm createDirectoryAtURL:dir
      withIntermediateDirectories:YES
                       attributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication}
                            error:&err]) {
        *error = NineDLinkErrorText(err);
        return nil;
    }
    // Set on every start: restoring a backup or moving the app may drop it. It covers
    // the directory's contents (tailscaled.state).
    if (![dir setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:&err]) {
        *error = NineDLinkErrorText(err);
        return nil;
    }
    return dir.path;
}

// "9d-remote-p0-<model>-<4 random chars>": no game account in it; the suffix tells
// old / new devices apart in the Tailscale admin console
+ (NSString *)hostname {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *suffix = [defaults stringForKey:NineDLinkHostSuffixKey];
    if (suffix.length != 4) {
        static const char alphabet[] = "abcdefghijkmnpqrstuvwxyz23456789";
        char buf[5];
        for (int i = 0; i < 4; i++) {
            buf[i] = alphabet[arc4random_uniform((uint32_t)(sizeof(alphabet) - 1))];
        }
        buf[4] = 0;
        suffix = [NSString stringWithUTF8String:buf];
        [defaults setObject:suffix forKey:NineDLinkHostSuffixKey];
    }

    // Hardware model ("iPhone15,2" -> "iphone15-2"); the simulator reports its own model
    NSString *model = [[NSProcessInfo processInfo] environment][@"SIMULATOR_MODEL_IDENTIFIER"];
    if (model.length == 0) {
        struct utsname name;
        if (uname(&name) == 0) {
            model = [NSString stringWithUTF8String:name.machine];
        }
    }
    NSMutableString *clean = [NSMutableString string];
    BOOL dash = NO;
    for (NSUInteger i = 0; i < model.length && clean.length < 24; i++) {
        unichar c = [model characterAtIndex:i];
        if (c >= 'A' && c <= 'Z') {
            c = c - 'A' + 'a';
        }
        if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) {
            [clean appendFormat:@"%C", c];
            dash = NO;
        }
        else if (!dash && clean.length > 0) {
            [clean appendString:@"-"];
            dash = YES;
        }
    }
    while ([clean hasSuffix:@"-"]) {
        [clean deleteCharactersInRange:NSMakeRange(clean.length - 1, 1)];
    }
    if (clean.length == 0) {
        [clean setString:@"ios"];
    }
    return [NSString stringWithFormat:@"9d-remote-p0-%@-%@", clean, suffix];
}

// ---- node control ----

+ (void)startWithResult:(NineDLinkResult)result {
    [self setupOnce];
    dispatch_async(NineDLinkQueue(), ^{
        NSString *error = [NineDLink startNodeOnQueue];
        if (error == nil) {
            sNodeWanted = YES;
            [NineDLink startPathMonitorOnQueue];
        }
        NineDLinkPost(result, error);
    });
}

// Queue only. Start is a no-op while the node is initializing or started; after
// StartFailed it closes the failed node and starts a new one (Go side).
+ (NSString *)startNodeOnQueue {
    NSString *error = nil;
    NSString *dir = [self prepareStateDir:&error];
    if (dir == nil) {
        return error;
    }
    NSError *err = nil;
    if (!NinelinkStart(dir, [self hostname], &err)) {
        return NineDLinkErrorText(err);
    }
    return nil;
}

+ (void)stopWithResult:(NineDLinkResult)result {
    dispatch_async(NineDLinkQueue(), ^{
        [NineDLink clearProxyOnQueue];
        NinelinkStop();
        sNodeWanted = NO;
        [NineDLink stopPathMonitorOnQueue];
        NineDLinkPost(result, nil);
    });
}

+ (void)logoutWithResult:(NineDLinkResult)result {
    dispatch_async(NineDLinkQueue(), ^{
        NSString *error = nil;
        [NineDLink clearProxyOnQueue];
        NSError *err = nil;
        if (!NinelinkLogout(&err)) {
            error = NineDLinkErrorText(err);
            NinelinkStop();
        }
        sNodeWanted = NO;
        [NineDLink stopPathMonitorOnQueue];
        NineDLinkPost(result, error);
    });
}

+ (void)startProxyToPeer:(NSString *)peerIp basePort:(unsigned short)basePort result:(NineDLinkResult)result {
    NSString *peer = [peerIp copy];
    dispatch_async(NineDLinkQueue(), ^{
        [NineDLink clearProxyOnQueue];
        NSError *err = nil;
        NSString *error = nil;
        if (NinelinkStartProxy(NineDLinkListenIP, peer, (long)basePort, &err)) {
            sWantedPeer = peer;
            sWantedPort = basePort;
            NineDLinkSetProxyState(YES, peer, basePort, nil);
            Log(LOG_I, @"NineLink: tunnel open on %@ (base port %u)", NineDLinkListenIP, basePort);
        }
        else {
            error = NineDLinkErrorText(err);
        }
        NineDLinkPost(result, error);
    });
}

+ (void)stopProxyWithResult:(NineDLinkResult)result {
    dispatch_async(NineDLinkQueue(), ^{
        [NineDLink clearProxyOnQueue];
        NineDLinkPost(result, nil);
    });
}

// Queue only
+ (void)clearProxyOnQueue {
    sProxyGeneration++;
    sWantedPeer = nil;
    sWantedPort = 0;
    NineDLinkSetProxyState(NO, nil, 0, nil);
    NinelinkStopProxy();
}

// ---- return to the foreground ----

+ (void)handleWillEnterForeground {
    dispatch_async(NineDLinkQueue(), ^{
        if (!sNodeWanted) {
            return;
        }
        NSString *state = NinelinkState();
        if ([state isEqualToString:@"NotStarted"] || [state isEqualToString:@"StartFailed"]) {
            // The node is gone or failed (e.g. no network when it last started): start it
            // again on the same state directory (the login is kept there)
            NSString *error = [NineDLink startNodeOnQueue];
            if (error != nil) {
                Log(LOG_W, @"NineLink: node restart after foreground failed");
            }
        }
        else {
            // iOS may have reclaimed the UDP sockets while suspended even though the network
            // did not change; a plain Rebind would then only re-STUN (netmon sees no change).
            // ForceRebind always rebinds magicsock's sockets, re-STUNs and finds the paths again.
            NinelinkForceRebind();
        }
        if (sWantedPeer != nil) {
            // The stream always ended when the app went to the background (see
            // StreamFrameViewController applicationDidEnterBackground), so reopening the
            // proxy cuts nothing in use. Hooks stop using it until it is open again.
            BOOL wasAlive = NinelinkProxyAlive();
            Log(LOG_I, @"NineLink: back in the foreground, tunnel %@; reopening it", wasAlive ? @"looked alive" : @"was broken");
            NineDLinkSetProxyState(NO, nil, 0, nil);
            sProxyGeneration++;
            [NineDLink reopenProxyOnQueue:sProxyGeneration attempt:0];
        }
    });
}

// Queue only. Waits (rescheduling itself) until the node is Running, then reopens the
// proxy the tester had opened.
+ (void)reopenProxyOnQueue:(NSUInteger)generation attempt:(int)attempt {
    if (generation != sProxyGeneration || sWantedPeer == nil || !sNodeWanted) {
        return; // the proxy was changed or closed meanwhile
    }
    NSString *state = NinelinkState();
    if (![state isEqualToString:@"Running"]) {
        if (attempt + 1 < NINED_LINK_PROXY_RETRIES) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC), NineDLinkQueue(), ^{
                [NineDLink reopenProxyOnQueue:generation attempt:attempt + 1];
            });
        }
        else {
            NineDLinkSetProxyState(NO, nil, 0, [NSString stringWithFormat:@"node %@", state]);
        }
        return;
    }
    NSError *err = nil;
    BOOL ok = NinelinkRestartProxies(&err);
    if (!ok) {
        // Nothing left to restart (the node was started again, which closed its
        // proxies) or the old one could not be reopened: open it from scratch
        err = nil;
        ok = NinelinkStartProxy(NineDLinkListenIP, sWantedPeer, (long)sWantedPort, &err);
    }
    if (ok) {
        NineDLinkSetProxyState(YES, sWantedPeer, sWantedPort, nil);
        Log(LOG_I, @"NineLink: tunnel reopened");
    }
    else {
        NineDLinkSetProxyState(NO, nil, 0, NineDLinkErrorText(err));
        Log(LOG_W, @"NineLink: tunnel could not be reopened");
    }
}

// ---- network changes (NWPathMonitor, like the Tailscale iOS app) ----

// Queue only. Tells netmon the interface of the current default path (Wi-Fi, cellular or
// wired; never a VPN tunnel or loopback) and rebinds after a change.
+ (void)startPathMonitorOnQueue {
    if (sPathMonitor != nil) {
        return;
    }
    nw_path_monitor_t monitor = nw_path_monitor_create();
    nw_path_monitor_set_queue(monitor, NineDLinkQueue());
    sFirstPathUpdate = YES;
    nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) {
        __block NSString *name = nil;
        if (nw_path_get_status(path) == nw_path_status_satisfied) {
            nw_path_enumerate_interfaces(path, ^bool(nw_interface_t iface) {
                nw_interface_type_t type = nw_interface_get_type(iface);
                if (type == nw_interface_type_wifi || type == nw_interface_type_cellular || type == nw_interface_type_wired) {
                    const char *ifName = nw_interface_get_name(iface);
                    if (ifName != NULL) {
                        name = [NSString stringWithUTF8String:ifName];
                        return false; // stop at the first (preferred) one
                    }
                }
                return true;
            });
        }
        BOOL first = sFirstPathUpdate;
        sFirstPathUpdate = NO;
        if (name.length > 0) {
            NinelinkSetDefaultInterface(name);
        }
        if (first || (name == sDefaultIfName || [name isEqualToString:sDefaultIfName])) {
            sDefaultIfName = name;
            return;
        }
        sDefaultIfName = name;
        // Debounced Rebind (a network change fires several updates)
        NSUInteger generation = ++sNetGeneration;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NINED_LINK_NET_DEBOUNCE_NS), NineDLinkQueue(), ^{
            if (generation == sNetGeneration && sNodeWanted) {
                NinelinkRebind();
            }
        });
    });
    nw_path_monitor_start(monitor);
    sPathMonitor = monitor;
}

+ (void)stopPathMonitorOnQueue {
    if (sPathMonitor != nil) {
        nw_path_monitor_cancel(sPathMonitor);
        sPathMonitor = nil;
    }
    sNetGeneration++;
    sDefaultIfName = nil;
}

// ---- queries ----

+ (void)fetchStatus:(void (^)(NineDLinkStatus *))reply {
    dispatch_async(NineDLinkQueue(), ^{
        NineDLinkStatus *status = [[NineDLinkStatus alloc] init];
        status.state = NinelinkState();
        BOOL running = [status.state isEqualToString:@"Running"];
        status.authURL = [status.state isEqualToString:@"NeedsLogin"] ? NinelinkAuthURL() : @"";
        status.selfJson = running ? NinelinkSelf() : @"{}";
        status.peersJson = running ? NinelinkPeers() : @"[]";
        dispatch_async(dispatch_get_main_queue(), ^{
            reply(status);
        });
    });
}

+ (void)fetchPathInfo:(void (^)(NSString *))reply {
    dispatch_async(NineDLinkQueue(), ^{
        NSString *peer = [NineDLink proxyPeerIp];
        NSString *json = peer != nil ? NinelinkPathInfo(peer) : nil; // blocks up to ~3 s
        dispatch_async(dispatch_get_main_queue(), ^{
            reply(json);
        });
    });
}

+ (void)fetchLogs:(void (^)(NSString *))reply {
    dispatch_async(NineDLinkQueue(), ^{
        NSString *logs = NinelinkLogs();
        dispatch_async(dispatch_get_main_queue(), ^{
            reply(logs ?: @"");
        });
    });
}

+ (void)fetchBuildInfo:(void (^)(NSString *))reply {
    dispatch_async(NineDLinkQueue(), ^{
        NSString *json = NinelinkBuildInfo();
        dispatch_async(dispatch_get_main_queue(), ^{
            reply(json ?: @"{}");
        });
    });
}

@end

#endif
