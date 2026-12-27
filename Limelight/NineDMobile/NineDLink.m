//
//  NineDLink.m
//  Moonlight
//
//  9D Remote "Play away from home" (see NineDLink.h).
//

#import "NineDLink.h"

#if TARGET_OS_IOS && defined(NINED_LINK)

#import <UIKit/UIKit.h>
#import <Network/Network.h>
#import <os/lock.h>
#import <sys/utsname.h>
#import <Ninelink/Ninelink.h>

#import "DataManager.h"
#import "HttpManager.h"
#import "HttpRequest.h"
#import "ServerInfoResponse.h"
#import "TemporaryHost.h"
#import "Utils.h"

NSString *const NineDLinkListenIP = @"127.0.0.1";
const unsigned short NineDLinkDefaultBasePort = 47989;

// Standard NSUserDefaults. The peer id is Tailscale's stable node id, no key or account.
static NSString *const NineDLinkEnabledKey = @"9d_away_on";
static NSString *const NineDLinkPcIdKey = @"9d_away_pc_id";
static NSString *const NineDLinkPcNameKey = @"9d_away_pc_name";
static NSString *const NineDLinkPortKey = @"9d_away_port";
static NSString *const NineDLinkHostSuffixKey = @"9d_away_host_suffix";
// Network changes come in bursts: one SetDefaultInterface + Rebind per burst
static const int64_t NINED_LINK_NET_DEBOUNCE_NS = 500 * NSEC_PER_MSEC;
// After a launch or a return to the foreground the node needs a few seconds (more on a weak
// mobile network) to be Running before the proxy can be opened: checked once a second, up
// to this many times. Later network changes and the screen try again.
static const int NINED_LINK_OPEN_RETRIES = 60;
// Running, but the PC is not in the device list yet or the proxy does not open
static const int NINED_LINK_OPEN_MISSES = 8;
// Still logged out after this many tries: only a login on the screen helps, and the screen's
// status poll opens the proxy then
static const int NINED_LINK_LOGIN_TRIES = 5;
// The screen's status poll tries again this long after a failed attempt
static const NSTimeInterval NINED_LINK_RETRY_AFTER = 10.0;

// No PC chosen yet: the device list is read once a second and must be the same this many
// times in a row (5 seconds) before a PC is chosen, so an incomplete first list or a second PC
// that is just being added does not lead to a wrong choice
static const int NINED_LINK_AUTO_STABLE = 6;
// Given up after this many reads; the next launch, return to the foreground, network change or
// status poll of the screen starts again
static const int NINED_LINK_AUTO_TRIES = 60;

@implementation NineDLinkPc
@end

@implementation NineDLinkStatus
@end

// ---- proxy state read by the hooks (any thread, under sLock) ----
static os_unfair_lock sLock = OS_UNFAIR_LOCK_INIT;
static BOOL sProxyRunning;
static BOOL sProxyOpening;
static NSString *sProxyPeer;        // Tailscale IPv4 of the PC
static unsigned short sProxyPort;
static NSString *sProxyError;
static BOOL sChoosingPc;            // see isChoosingPc
static NSString *sAnsweredPeer;     // see notePairedPcAnswered
static NSString *sAnsweredUuid;

// ---- touched only on the serial queue ----
static BOOL sNodeWanted;            // turned on and not turned off since
static NSUInteger sProxyGeneration; // bumped on every proxy change, cancels stale retries
static NSTimeInterval sLastFailure; // uptime of the last failed attempt, 0 = none
static nw_path_monitor_t sPathMonitor;
static NSString *sDefaultIfName;
static NSUInteger sAutoGeneration;  // bumped on every start / stop, cancels stale steps
static BOOL sAutoActive;            // looking for the account's PC to choose
static NSString *sAutoList;         // the device list read last, nil = none
static int sAutoSame;               // reads in a row with that list
static BOOL sAutoLeftToPlayer;      // a settled list gave no choice (until turned off)
static NSUInteger sNetGeneration;
static BOOL sFirstPathUpdate;

static dispatch_queue_t NineDLinkQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create("online.ninedragons.away", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static void NineDLinkPost(NineDLinkResult result, NSString *error) {
    if (result != nil) {
        dispatch_async(dispatch_get_main_queue(), ^{
            result(error);
        });
    }
}

static void NineDLinkSetProxyState(BOOL running, BOOL opening, NSString *peer, unsigned short port, NSString *error) {
    os_unfair_lock_lock(&sLock);
    sProxyRunning = running;
    sProxyOpening = opening;
    sProxyPeer = running ? [peer copy] : nil;
    sProxyPort = running ? port : 0;
    sProxyError = [error copy];
    os_unfair_lock_unlock(&sLock);
}

static void NineDLinkSetChoosing(BOOL choosing) {
    os_unfair_lock_lock(&sLock);
    sChoosingPc = choosing;
    os_unfair_lock_unlock(&sLock);
}

// ---- texts (Vietnamese / English, same rule as NineDText) ----

static NSDictionary<NSString *, NSString *> *NineDLinkTextsEnglish(void) {
    return @{
        @"title": @"Play away from home",
        @"intro": @"Play on your own PC at home while you are on mobile data or another Wi-Fi. At home you do not need this: the app always uses your own Wi-Fi first.",
        @"steps": @"1. On the PC: install the official Tailscale app and log in. Leave the PC on.\n2. Here: turn on \"Play away from home\" and log in to Tailscale with the same account.\n3. Wait for \"Ready\". The app chooses the PC you have paired; if it cannot tell which one that is, choose your PC in the list. Then go back and start the game as usual.",
        @"pair_first": @"The PC must already be paired with 9D Remote. Do that once at home, on the same Wi-Fi: \"Scan QR\" on the PC list.",
        @"switch": @"Play away from home",
        @"st_off": @"Off. While it is off, nothing is sent to Tailscale.",
        @"st_starting": @"Connecting to Tailscale…",
        @"st_starting_slow": @"Still connecting to Tailscale… This takes longer than usual: check the internet connection, or try another network.",
        @"st_stopping": @"Please wait…",
        @"st_needs_login": @"On. Next step: log in to Tailscale.",
        @"st_machine_auth": @"Waiting for this device to be approved in the admin console of your Tailscale account.",
        @"st_failed": @"Tailscale could not start. Check the internet connection, then turn this off and on again.",
        @"st_looking": @"Logged in. Looking for the PC you have paired…",
        @"st_choose": @"Logged in. Next step: choose your PC below.",
        @"st_pc_opening": @"Connecting to %@…",
        @"st_pc_ready": @"Ready: %@. Go back and start the game as usual.",
        @"st_pc_offline": @"%@ is not online in Tailscale. Turn the PC on and check that its Tailscale app is logged in.",
        @"st_pc_not_paired": @"%@ answers, but it is not paired with 9D Remote yet. Pair it once at home, on the same Wi-Fi: \"Scan QR\" on the PC list.",
        @"st_pc_no_answer": @"%@ is in your Tailscale account, but the streaming software on it (Sunshine) does not answer. On the PC, open the 9D launcher and press \"Play on your phone\".",
        @"st_pc_no_path": @"No connection to %@ through Tailscale yet. Check that the PC is on and not asleep, and check the internet connection on both sides.",
        @"st_pc_error": @"Cannot connect to %@. %@",
        // After one of the problems above, when another PC of the list is marked as paired
        @"st_pc_other": @"If you want the PC marked \"paired with this app\" (%@), choose it in the list below.",
        // Small line for support while it is not ready (no account, address or link in it)
        @"dt_line": @"Details: %@",
        @"dt_node": @"Tailscale %@",
        @"dt_no_pc": @"no PC chosen (%@ in the account, %@ paired)",
        @"dt_paired": @"paired PC chosen",
        @"dt_not_paired": @"chosen PC is not a known paired PC",
        @"dt_pc_gone": @"chosen PC is not in the list",
        @"dt_pc_online": @"PC online",
        @"dt_pc_offline": @"PC offline",
        @"dt_link_open": @"link open",
        @"dt_link_opening": @"link opening",
        @"dt_link_closed": @"link closed",
        @"dt_wait": @"PC not asked yet",
        @"dt_ready": @"PC answers",
        @"dt_answers_unpaired": @"PC answers, not paired",
        @"dt_no_answer": @"PC does not answer (%@)",
        @"dt_direct": @"direct %@ ms",
        @"dt_relay": @"relay %@ ms",
        @"dt_no_path": @"no path",
        @"data_notice": @"When you turn this on, Tailscale Inc. (another company) receives: your Tailscale account details (such as name and email), this device's name, model and iOS version, its IP addresses and connection data. Tailscale needs them to connect this device to your PC. While this is off, nothing is sent.",
        @"step_login": @"Step 2: log in to Tailscale",
        @"login": @"Log in to Tailscale",
        @"login_on": @"Turn on and log in to Tailscale",
        @"login_wait": @"Getting the login page…",
        @"login_hint": @"Log in on the page that opens. It closes by itself when you are done. You can also log in with another device: open this link there or scan this QR code.",
        @"login_warning": @"Do not share this link or QR code: whoever opens it first adds this device to their own Tailscale account.",
        @"login_captured": @"The screen is being recorded, mirrored or shown over AirPlay, so the login link and QR code are hidden. Stop that to see them, or use the login button above.",
        @"account": @"Account: %@",
        @"self_host": @"This device's name: %@",
        @"logout": @"Log out of Tailscale",
        @"logout_confirm": @"Log this device out of Tailscale, turn \"Play away from home\" off and delete its Tailscale data from this device? Next time you have to log in again.",
        @"logout_done": @"Logged out. The Tailscale data was deleted from this device.",
        @"logout_local": @"The Tailscale data was deleted from this device. Tailscale could not be told, so this device may still be in the device list of your Tailscale account; you can remove it there.",
        @"cancel": @"Cancel",
        @"close": @"Close",
        @"ok": @"OK",
        @"step_pc": @"Step 3: choose your PC",
        @"pc_title": @"Choose your PC",
        @"no_pc_title": @"No PC chosen yet",
        @"no_pc_message": @"\"Play away from home\" will not work until you choose your PC.",
        @"no_pc_choose": @"Choose PC",
        @"no_pc_close": @"Close anyway",
        @"peers_login_first": @"Your PCs are listed here after you log in.",
        @"peers_none": @"No Windows PC found in this Tailscale account. Install the Tailscale app on the PC and log in there with the same account.",
        @"online": @"online",
        @"offline": @"offline",
        @"pc_paired": @"paired with this app",
        @"key_expired": @"login expired, log in again on the PC",
        @"path_direct": @"Connection: direct, %@ ms",
        @"path_relay": @"Connection: through a Tailscale relay (may be slower), %@ ms",
        @"about_ts": @"Tailscale is a separate service by Tailscale Inc., with its own account, terms and privacy policy. 9D Remote is not affiliated with Tailscale Inc. and never sees your Tailscale password.\n\nWhile this is on, this device is in your Tailscale account as \"%@\". When you play through it, the picture, sound and your key presses are encrypted all the way between your PC and this device. If the two cannot connect directly, the encrypted data goes through a Tailscale relay, which cannot read it.",
        @"get_ts": @"Get Tailscale for the PC",
        @"ts_terms": @"Tailscale terms",
        @"ts_privacy": @"Tailscale privacy policy",
        @"advanced": @"Advanced",
        @"base_port": @"Port of the PC (Sunshine):",
        @"bad_port": @"This port cannot be used",
        @"logs": @"Technical log",
        @"logs_note": @"Kept only in memory on this device, never sent.",
        @"build": @"Tailscale client %@",
        @"pair_blocked": @"This PC is not paired yet, and \"Play away from home\" cannot pair a PC. Pair it at home, on the same Wi-Fi as the PC.",
        // The QR code of a PC that is already paired was scanned, but the PC cannot be reached
        @"qr_paired": @"This PC is already paired with 9D Remote, but it does not answer now.\n\nAway from home you do not need to scan again: open \"Play away from home\", turn it on, check that this PC is the one chosen there, wait for \"Ready\", then tap the PC in the list.\n\nAt home: check that the PC is on and on the same Wi-Fi.",
        @"qr_paired_open": @"Open \"Play away from home\"",
        @"err_not_found": @"This PC is no longer in your Tailscale account.",
        @"err_timeout": @"Tailscale does not answer. Check the internet connection.",
        @"err_login": @"Log in to Tailscale again.",
        @"err_ports": @"Another app on this device is using the ports. Close it and try again.",
        @"err_open": @"Please try again.",
        @"err_storage": @"Cannot save data on this device. Check the free space.",
    };
}

static NSDictionary<NSString *, NSString *> *NineDLinkTextsVietnamese(void) {
    return @{
        @"title": @"Chơi ngoài nhà",
        @"intro": @"Chơi trên PC ở nhà của bạn khi đang dùng 4G/5G hoặc Wi-Fi khác. Ở nhà thì không cần: app luôn dùng Wi-Fi nhà trước.",
        @"steps": @"1. Trên PC: cài app Tailscale chính thức và đăng nhập. Để PC mở.\n2. Ở đây: bật \"Chơi ngoài nhà\" và đăng nhập Tailscale bằng cùng tài khoản.\n3. Chờ hiện \"Đã sẵn sàng\". App tự chọn PC bạn đã ghép; nếu app không biết là PC nào thì bạn chọn trong danh sách. Sau đó quay lại và vào game như bình thường.",
        @"pair_first": @"PC phải được ghép với 9D Remote từ trước. Chỉ cần ghép một lần ở nhà, cùng Wi-Fi: nút \"Quét QR\" ở danh sách PC.",
        @"switch": @"Chơi ngoài nhà",
        @"st_off": @"Đang tắt. Khi tắt, app không gửi gì tới Tailscale.",
        @"st_starting": @"Đang kết nối Tailscale…",
        @"st_starting_slow": @"Vẫn đang kết nối Tailscale… Lâu hơn bình thường: hãy kiểm tra mạng hoặc thử mạng khác.",
        @"st_stopping": @"Chờ một chút…",
        @"st_needs_login": @"Đã bật. Bước tiếp theo: đăng nhập Tailscale.",
        @"st_machine_auth": @"Đang chờ duyệt máy này trong trang quản trị tài khoản Tailscale của bạn.",
        @"st_failed": @"Không khởi động được Tailscale. Kiểm tra mạng rồi tắt và bật lại.",
        @"st_looking": @"Đã đăng nhập. Đang tìm PC bạn đã ghép…",
        @"st_choose": @"Đã đăng nhập. Bước tiếp theo: chọn PC bên dưới.",
        @"st_pc_opening": @"Đang nối tới %@…",
        @"st_pc_ready": @"Đã sẵn sàng: %@. Quay lại và vào game như bình thường.",
        @"st_pc_offline": @"%@ không trực tuyến trên Tailscale. Hãy mở PC và kiểm tra app Tailscale trên PC đã đăng nhập.",
        @"st_pc_not_paired": @"%@ có trả lời nhưng chưa được ghép với 9D Remote. Hãy ghép một lần ở nhà, cùng Wi-Fi: nút \"Quét QR\" ở danh sách PC.",
        @"st_pc_no_answer": @"%@ có trong tài khoản Tailscale của bạn nhưng phần mềm phát hình trên đó (Sunshine) không trả lời. Trên PC, hãy mở launcher 9D và bấm \"Chơi trên điện thoại\".",
        @"st_pc_no_path": @"Chưa nối được tới %@ qua Tailscale. Kiểm tra PC đang mở và không ngủ, và kiểm tra mạng ở cả hai bên.",
        @"st_pc_error": @"Không nối được tới %@. %@",
        // Đi sau một trong các câu trên, khi trong danh sách có PC khác được ghi là đã ghép
        @"st_pc_other": @"Nếu muốn dùng PC có chữ \"đã ghép với app\" (%@), hãy chọn PC đó trong danh sách bên dưới.",
        // Dòng nhỏ để hỗ trợ khi chưa sẵn sàng (không có tài khoản, địa chỉ hay link)
        @"dt_line": @"Chi tiết: %@",
        @"dt_node": @"Tailscale %@",
        @"dt_no_pc": @"chưa chọn PC (tài khoản có %@, đã ghép %@)",
        @"dt_paired": @"đã chọn PC đã ghép",
        @"dt_not_paired": @"PC đang chọn chưa rõ là PC đã ghép",
        @"dt_pc_gone": @"PC đang chọn không có trong danh sách",
        @"dt_pc_online": @"PC trực tuyến",
        @"dt_pc_offline": @"PC ngoại tuyến",
        @"dt_link_open": @"đường nối đã mở",
        @"dt_link_opening": @"đang mở đường nối",
        @"dt_link_closed": @"đường nối chưa mở",
        @"dt_wait": @"chưa hỏi được PC",
        @"dt_ready": @"PC có trả lời",
        @"dt_answers_unpaired": @"PC trả lời, chưa ghép",
        @"dt_no_answer": @"PC không trả lời (%@)",
        @"dt_direct": @"trực tiếp %@ ms",
        @"dt_relay": @"chuyển tiếp %@ ms",
        @"dt_no_path": @"chưa có đường tới PC",
        @"data_notice": @"Khi bạn bật tính năng này, Tailscale Inc. (một công ty khác) nhận được: thông tin tài khoản Tailscale của bạn (như tên, email), tên, đời máy và phiên bản iOS của máy này, địa chỉ IP và dữ liệu kết nối. Tailscale cần các thông tin đó để nối máy này với PC của bạn. Khi tắt thì không gửi gì.",
        @"step_login": @"Bước 2: đăng nhập Tailscale",
        @"login": @"Đăng nhập Tailscale",
        @"login_on": @"Bật và đăng nhập Tailscale",
        @"login_wait": @"Đang lấy trang đăng nhập…",
        @"login_hint": @"Đăng nhập trên trang vừa mở. Xong thì trang tự đóng. Cũng có thể đăng nhập bằng máy khác: mở link này hoặc quét mã QR này trên máy đó.",
        @"login_warning": @"Không chia sẻ link hay mã QR này: ai mở trước thì máy này vào tài khoản Tailscale của người đó.",
        @"login_captured": @"Màn hình đang bị quay, chiếu hoặc phát AirPlay nên link và mã QR đăng nhập bị ẩn. Tắt đi để xem, hoặc bấm nút đăng nhập ở trên.",
        @"account": @"Tài khoản: %@",
        @"self_host": @"Tên của máy này: %@",
        @"logout": @"Đăng xuất Tailscale",
        @"logout_confirm": @"Đăng xuất máy này khỏi Tailscale, tắt \"Chơi ngoài nhà\" và xóa dữ liệu Tailscale trên máy này? Lần sau phải đăng nhập lại.",
        @"logout_done": @"Đã đăng xuất. Dữ liệu Tailscale trên máy này đã được xóa.",
        @"logout_local": @"Đã xóa dữ liệu Tailscale trên máy này. Chưa báo được cho Tailscale nên máy này có thể vẫn còn trong danh sách thiết bị của tài khoản Tailscale; bạn có thể xóa ở đó.",
        @"cancel": @"Hủy",
        @"close": @"Đóng",
        @"ok": @"OK",
        @"step_pc": @"Bước 3: chọn PC của bạn",
        @"pc_title": @"Chọn PC của bạn",
        @"no_pc_title": @"Chưa chọn PC",
        @"no_pc_message": @"\"Chơi ngoài nhà\" chưa dùng được cho tới khi bạn chọn PC.",
        @"no_pc_choose": @"Chọn PC",
        @"no_pc_close": @"Vẫn đóng",
        @"peers_login_first": @"Đăng nhập xong, PC của bạn sẽ hiện ở đây.",
        @"peers_none": @"Không thấy PC Windows nào trong tài khoản Tailscale này. Hãy cài app Tailscale trên PC và đăng nhập cùng tài khoản.",
        @"online": @"trực tuyến",
        @"offline": @"ngoại tuyến",
        @"pc_paired": @"đã ghép với app",
        @"key_expired": @"hết hạn đăng nhập, hãy đăng nhập lại trên PC",
        @"path_direct": @"Kết nối: trực tiếp, %@ ms",
        @"path_relay": @"Kết nối: qua máy chuyển tiếp của Tailscale (có thể chậm hơn), %@ ms",
        @"about_ts": @"Tailscale là dịch vụ riêng của Tailscale Inc., có tài khoản, điều khoản và chính sách quyền riêng tư riêng. 9D Remote không liên kết với Tailscale Inc. và không bao giờ thấy mật khẩu Tailscale của bạn.\n\nKhi bật, máy này nằm trong tài khoản Tailscale của bạn với tên \"%@\". Khi bạn chơi qua tính năng này, hình, tiếng và phím bạn bấm được mã hóa suốt đường giữa PC của bạn và máy này. Nếu hai máy không nối thẳng được với nhau, dữ liệu đã mã hóa đi qua máy chuyển tiếp của Tailscale; máy đó không đọc được.",
        @"get_ts": @"Tải Tailscale cho PC",
        @"ts_terms": @"Điều khoản của Tailscale",
        @"ts_privacy": @"Chính sách quyền riêng tư của Tailscale",
        @"advanced": @"Nâng cao",
        @"base_port": @"Cổng của PC (Sunshine):",
        @"bad_port": @"Không dùng được cổng này",
        @"logs": @"Nhật ký kỹ thuật",
        @"logs_note": @"Chỉ nằm trong bộ nhớ của máy này, không gửi đi đâu.",
        @"build": @"Bản Tailscale trong app: %@",
        @"pair_blocked": @"PC này chưa được ghép, và \"Chơi ngoài nhà\" không ghép được PC. Hãy ghép ở nhà, cùng Wi-Fi với PC.",
        // Quét mã QR của PC đã ghép rồi nhưng không nối được tới PC
        @"qr_paired": @"PC này đã được ghép với 9D Remote rồi, nhưng hiện không trả lời.\n\nKhi ở ngoài thì không cần quét lại: hãy mở \"Chơi ngoài nhà\", bật lên, kiểm tra đã chọn đúng PC này, chờ hiện \"Đã sẵn sàng\" rồi bấm vào PC trong danh sách.\n\nKhi ở nhà: kiểm tra PC đang mở và cùng Wi-Fi.",
        @"qr_paired_open": @"Mở \"Chơi ngoài nhà\"",
        @"err_not_found": @"PC này không còn trong tài khoản Tailscale của bạn.",
        @"err_timeout": @"Tailscale không trả lời. Hãy kiểm tra mạng.",
        @"err_login": @"Hãy đăng nhập lại Tailscale.",
        @"err_ports": @"Một app khác trên máy này đang dùng các cổng cần thiết. Hãy đóng app đó rồi thử lại.",
        @"err_open": @"Hãy thử lại.",
        @"err_storage": @"Không lưu được dữ liệu trên máy này. Hãy kiểm tra dung lượng trống.",
    };
}

@interface NineDLink ()
+ (NSString *)startNodeOnQueue;
+ (void)handleWillEnterForeground;
+ (void)openProxyOnQueue;
+ (void)openProxyStepOnQueue:(NSUInteger)generation attempt:(int)attempt misses:(int)misses;
+ (void)closeProxyOnQueue:(BOOL)reopening;
+ (NSArray<NineDLinkPc *> *)pcsFromPeersJson:(NSString *)peersJson;
+ (void)startAutoChooseOnQueue:(BOOL)restart;
+ (void)autoChooseStepOnQueue:(NSUInteger)generation attempt:(int)attempt;
+ (void)startPathMonitorOnQueue;
+ (void)stopPathMonitorOnQueue;
@end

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

// ---- settings ----

+ (BOOL)isEnabled {
    // Off when it was never set
    return [[NSUserDefaults standardUserDefaults] boolForKey:NineDLinkEnabledKey];
}

+ (NSString *)chosenPcId {
    NSString *pcId = [[NSUserDefaults standardUserDefaults] stringForKey:NineDLinkPcIdKey];
    return pcId.length > 0 ? pcId : nil;
}

+ (NSString *)chosenPcName {
    NSString *name = [[NSUserDefaults standardUserDefaults] stringForKey:NineDLinkPcNameKey];
    return name.length > 0 ? name : nil;
}

+ (unsigned short)basePort {
    NSInteger port = [[NSUserDefaults standardUserDefaults] integerForKey:NineDLinkPortKey];
    return [self isValidBasePort:port] ? (unsigned short)port : NineDLinkDefaultBasePort;
}

+ (BOOL)isValidBasePort:(NSInteger)port {
    // HTTPS is port - 5 and RTSP port + 21: all must stay in range, and iOS does not let
    // an app listen below 1024
    return port - 5 >= 1024 && port + 21 <= 65535;
}

// No game account in the name; the suffix tells the player's devices apart in the
// Tailscale admin console
+ (NSString *)hostname {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    NSString *suffix = nil;
    @synchronized (self) {
        suffix = [defaults stringForKey:NineDLinkHostSuffixKey];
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
    return [NSString stringWithFormat:@"9d-remote-%@-%@", clean, suffix];
}

// ---- proxy state for the hooks ----

+ (BOOL)isProxyRunning {
    os_unfair_lock_lock(&sLock);
    BOOL running = sProxyRunning;
    os_unfair_lock_unlock(&sLock);
    return running;
}

+ (BOOL)isProxyOpening {
    os_unfair_lock_lock(&sLock);
    BOOL opening = sProxyOpening;
    os_unfair_lock_unlock(&sLock);
    return opening;
}

+ (NSString *)lastProxyError {
    os_unfair_lock_lock(&sLock);
    NSString *error = sProxyError;
    os_unfair_lock_unlock(&sLock);
    return error;
}

+ (NSString *)tunnelAddress {
    os_unfair_lock_lock(&sLock);
    unsigned short port = sProxyRunning ? sProxyPort : 0;
    os_unfair_lock_unlock(&sLock);
    if (port == 0) {
        return nil;
    }
    return [Utils addressAndPortToAddressPortString:NineDLinkListenIP port:port];
}

+ (BOOL)isLoopbackAddress:(NSString *)addressPort {
    if (addressPort.length == 0) {
        return NO;
    }
    return [[Utils addressPortStringToAddress:addressPort] hasPrefix:@"127."];
}

+ (void)notePairedPcAnswered:(NSString *)uuid {
    NSString *copy = [uuid copy];
    os_unfair_lock_lock(&sLock);
    if (sProxyRunning && sProxyPeer != nil && copy.length > 0) {
        sAnsweredPeer = sProxyPeer;
        sAnsweredUuid = copy;
    }
    os_unfair_lock_unlock(&sLock);
}

+ (BOOL)pairedPc:(NSString *)uuid answeredAtTailscaleIp:(NSString *)ip {
    os_unfair_lock_lock(&sLock);
    NSString *peer = sAnsweredPeer;
    NSString *peerUuid = sAnsweredUuid;
    os_unfair_lock_unlock(&sLock);
    return peer != nil && [peer isEqualToString:ip] && [peerUuid isEqualToString:uuid];
}

+ (BOOL)isChoosingPc {
    os_unfair_lock_lock(&sLock);
    BOOL choosing = sChoosingPc;
    os_unfair_lock_unlock(&sLock);
    return choosing;
}

// ---- state directory ----

+ (NSURL *)stateDirURL {
    NSURL *base = [[[NSFileManager defaultManager] URLsForDirectory:NSApplicationSupportDirectory
                                                          inDomains:NSUserDomainMask] firstObject];
    return [base URLByAppendingPathComponent:@"ninelink" isDirectory:YES];
}

+ (BOOL)hasLocalData {
    NSString *path = [self stateDirURL].path;
    return path != nil && [[NSFileManager defaultManager] fileExistsAtPath:path];
}

// Application Support/ninelink: created with file protection "until first unlock" (the
// default class, written out so it stays that way) and excluded from iCloud / iTunes
// backups, so the node key is never copied to another device. Queue only. nil on failure.
+ (NSString *)prepareStateDir {
    NSURL *dir = [self stateDirURL];
    if (dir == nil) {
        return nil;
    }
    NSError *err = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtURL:dir
                                  withIntermediateDirectories:YES
                                                   attributes:@{NSFileProtectionKey: NSFileProtectionCompleteUntilFirstUserAuthentication}
                                                        error:&err]) {
        Log(LOG_W, @"9D away: no state directory: %@", err.localizedDescription);
        return nil;
    }
    // Set on every start: restoring a backup or moving the app may drop it. It covers
    // the directory's contents (tailscaled.state).
    if (![dir setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:&err]) {
        Log(LOG_W, @"9D away: state directory not excluded from backups: %@", err.localizedDescription);
        return nil;
    }
    return dir.path;
}

// ---- control ----

+ (void)resumeIfEnabled {
    if (![self isEnabled]) {
        return;
    }
    Log(LOG_I, @"9D away: on, starting");
    [self turnOnWithResult:nil];
}

+ (void)turnOnWithResult:(NineDLinkResult)result {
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
    [[NSUserDefaults standardUserDefaults] setBool:YES forKey:NineDLinkEnabledKey];
    if ([self chosenPcId] != nil) {
        // From now on discovery waits a little for the proxy (DiscoveryWorker
        // tryTunnelAfterOpening) instead of showing the PC as offline
        NineDLinkSetProxyState(NO, YES, nil, 0, nil);
    }
    dispatch_async(NineDLinkQueue(), ^{
        NSString *error = [NineDLink startNodeOnQueue];
        if (error == nil) {
            sNodeWanted = YES;
            [NineDLink startPathMonitorOnQueue];
        }
        [NineDLink openProxyOnQueue]; // only clears the state when the node did not start
        [NineDLink startAutoChooseOnQueue:YES];
        NineDLinkPost(result, error);
    });
}

// Queue only. Start is a no-op while the node is initializing or started; after
// StartFailed it closes the failed node and starts a new one (Go side).
+ (NSString *)startNodeOnQueue {
    NSString *dir = [self prepareStateDir];
    if (dir == nil) {
        return [self text:@"err_storage"];
    }
    NSError *err = nil;
    if (!NinelinkStart(dir, [self hostname], &err)) {
        Log(LOG_W, @"9D away: start failed: %@", err.localizedDescription);
        return [self text:@"st_failed"];
    }
    return nil;
}

// Queue only: proxy closed, node stopped, network monitor off
+ (void)stopNodeOnQueue {
    [self closeProxyOnQueue:NO];
    NinelinkStop();
    sNodeWanted = NO;
    sAutoLeftToPlayer = NO; // the next login may be another account
    [self startAutoChooseOnQueue:YES]; // not wanted any more: only stops it
    [self stopPathMonitorOnQueue];
}

+ (void)turnOffWithResult:(NineDLinkResult)result {
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:NineDLinkEnabledKey];
    dispatch_async(NineDLinkQueue(), ^{
        [NineDLink stopNodeOnQueue];
        NineDLinkPost(result, nil);
    });
}

+ (void)logoutWithResult:(NineDLinkResult)result {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setBool:NO forKey:NineDLinkEnabledKey];
    [defaults removeObjectForKey:NineDLinkPcIdKey];
    [defaults removeObjectForKey:NineDLinkPcNameKey];
    os_unfair_lock_lock(&sLock);
    sAnsweredPeer = nil;
    sAnsweredUuid = nil;
    os_unfair_lock_unlock(&sLock);
    dispatch_async(NineDLinkQueue(), ^{
        NSURL *dir = [NineDLink stateDirURL];
        NSFileManager *fm = [NSFileManager defaultManager];
        BOOL hadState = dir.path != nil && [fm fileExistsAtPath:dir.path];
        [NineDLink closeProxyOnQueue:NO];
        BOOL told = NO;
        if (![NinelinkState() isEqualToString:@"NotStarted"]) {
            NSError *err = nil;
            told = NinelinkLogout(&err);
            if (!told) {
                Log(LOG_W, @"9D away: logout was not confirmed");
            }
        }
        [NineDLink stopNodeOnQueue];
        // Also covers a node that did not run in this launch (Go only knows the directory
        // of the last start)
        NSError *err = nil;
        if (hadState && [fm fileExistsAtPath:dir.path] && ![fm removeItemAtURL:dir error:&err]) {
            Log(LOG_W, @"9D away: state directory not deleted: %@", err.localizedDescription);
            NineDLinkPost(result, [NineDLink text:@"err_storage"]);
            return;
        }
        NineDLinkPost(result, told || !hadState ? nil : [NineDLink text:@"logout_local"]);
    });
}

+ (void)choosePcWithId:(NSString *)pcId name:(NSString *)name {
    if (pcId.length == 0) {
        return;
    }
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:pcId forKey:NineDLinkPcIdKey];
    [defaults setObject:(name.length > 0 ? name : @"PC") forKey:NineDLinkPcNameKey];
    // At once: the proxy still open to the PC chosen before must not pass for this one
    NineDLinkSetProxyState(NO, YES, nil, 0, nil);
    dispatch_async(NineDLinkQueue(), ^{
        [NineDLink openProxyOnQueue];
    });
}

+ (void)setBasePort:(unsigned short)port {
    [[NSUserDefaults standardUserDefaults] setInteger:port forKey:NineDLinkPortKey];
    dispatch_async(NineDLinkQueue(), ^{
        [NineDLink openProxyOnQueue];
    });
}

// ---- proxy ----

// Queue only. reopening: the hooks see "being opened" during the close too (it can take a
// moment) instead of "closed".
+ (void)closeProxyOnQueue:(BOOL)reopening {
    sProxyGeneration++;
    sLastFailure = 0;
    NineDLinkSetProxyState(NO, reopening, nil, 0, nil);
    NinelinkStopProxy();
}

// Queue only. (Re)opens the proxy to the chosen PC, waiting for the node if needed.
+ (void)openProxyOnQueue {
    BOOL open = sNodeWanted && [self chosenPcId] != nil;
    [self closeProxyOnQueue:open];
    if (!open) {
        return;
    }
    [self openProxyStepOnQueue:sProxyGeneration attempt:0 misses:0];
}

// Queue only. The chosen PC's Tailscale IPv4 now, looked up by its stable node id among the
// devices of the player's tailnet; nil when it is not there.
+ (NSString *)chosenPcAddressOnQueue {
    NSString *pcId = [self chosenPcId];
    NSData *data = [NinelinkPeers() dataUsingEncoding:NSUTF8StringEncoding];
    NSArray *peers = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (pcId == nil || ![peers isKindOfClass:[NSArray class]]) {
        return nil;
    }
    for (NSDictionary *peer in peers) {
        if (![peer isKindOfClass:[NSDictionary class]] || ![pcId isEqual:peer[@"id"]]) {
            continue;
        }
        NSArray *ips = peer[@"ips"];
        if (![ips isKindOfClass:[NSArray class]]) {
            return nil;
        }
        for (NSString *ip in ips) {
            if ([ip isKindOfClass:[NSString class]] && [Utils isTailscaleAddress:ip]) {
                return ip;
            }
        }
        return nil;
    }
    return nil;
}

// Queue only. One try; reschedules itself once a second until the proxy is open, something
// newer replaced it (generation) or the tries are used up.
+ (void)openProxyStepOnQueue:(NSUInteger)generation attempt:(int)attempt misses:(int)misses {
    if (generation != sProxyGeneration || !sNodeWanted) {
        return;
    }
    NSString *error = nil;
    BOOL loggedOut = NO;
    NSString *state = NinelinkState();
    if ([state isEqualToString:@"Running"]) {
        misses++;
        NSString *address = [self chosenPcAddressOnQueue];
        unsigned short port = [self basePort];
        NSError *err = nil;
        if (address == nil) {
            error = [self text:@"err_not_found"];
        }
        else if (NinelinkStartProxy(NineDLinkListenIP, address, (long)port, &err)) {
            sLastFailure = 0;
            NineDLinkSetProxyState(YES, NO, address, port, nil);
            Log(LOG_I, @"9D away: connection to the PC open (base port %u)", (unsigned int)port);
            return;
        }
        else {
            NSString *detail = err.localizedDescription ?: @"";
            Log(LOG_W, @"9D away: connection not open: %@", detail);
            error = [self text:([detail containsString:@"listen "] ? @"err_ports" : @"err_open")];
        }
    }
    else if ([state isEqualToString:@"NeedsLogin"] || [state isEqualToString:@"NeedsMachineAuth"]) {
        error = [self text:@"err_login"];
        loggedOut = [state isEqualToString:@"NeedsLogin"] && attempt + 1 >= NINED_LINK_LOGIN_TRIES;
    }
    else {
        error = [self text:@"err_timeout"];
        if (attempt % 5 == 4 && ([state isEqualToString:@"NotStarted"] || [state isEqualToString:@"StartFailed"])) {
            [self startNodeOnQueue];
        }
    }

    if (loggedOut || attempt + 1 >= NINED_LINK_OPEN_RETRIES || misses >= NINED_LINK_OPEN_MISSES) {
        // 0 after a missing login: the screen's poll may open it right after the login
        sLastFailure = loggedOut ? 0 : [NSProcessInfo processInfo].systemUptime;
        NineDLinkSetProxyState(NO, NO, nil, 0, error);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC), NineDLinkQueue(), ^{
        [NineDLink openProxyStepOnQueue:generation attempt:attempt + 1 misses:misses];
    });
}

// Queue only. Opens the proxy again when it should be open but is not (it failed a while
// ago, or one of its sockets died) or when the PC got another Tailscale address (every dial
// to the old one is refused). Called by the screen's poll and on network changes.
+ (void)healProxyOnQueue:(BOOL)now {
    if (!sNodeWanted || [self chosenPcId] == nil || [self isProxyOpening]) {
        return;
    }
    if ([self isProxyRunning]) {
        NSString *address = [self chosenPcAddressOnQueue];
        os_unfair_lock_lock(&sLock);
        NSString *peer = sProxyPeer;
        os_unfair_lock_unlock(&sLock);
        // No address (a slow status call) is no reason to cut a proxy that may be in use
        BOOL moved = address != nil && peer != nil && ![address isEqualToString:peer];
        if (!moved && NinelinkProxyAlive()) {
            return;
        }
    }
    else if (!now && sLastFailure > 0 &&
             [NSProcessInfo processInfo].systemUptime - sLastFailure < NINED_LINK_RETRY_AFTER) {
        return;
    }
    [self openProxyOnQueue];
}

// ---- the account's PCs; the paired one is chosen by itself ----

static NSArray *NineDLinkPeerArray(NSString *peersJson) {
    NSData *data = [peersJson dataUsingEncoding:NSUTF8StringEncoding];
    NSArray *peers = data != nil ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [peers isKindOfClass:[NSArray class]] ? peers : @[];
}

static NSString *NineDLinkPeerString(NSDictionary *peer, NSString *key) {
    id value = peer[key];
    return [value isKindOfClass:[NSString class]] ? value : @"";
}

static BOOL NineDLinkPeerBool(NSDictionary *peer, NSString *key) {
    id value = peer[key];
    return [value respondsToSelector:@selector(boolValue)] && [value boolValue];
}

// Marks the PCs that are paired with this app. For each paired PC of the app's own list: the
// account's PC with one of its saved Tailscale addresses, else the one with its name.
static void NineDLinkMarkPaired(NSArray<NineDLinkPc *> *pcs, NSArray<TemporaryHost *> *hosts) {
    for (TemporaryHost *host in hosts) {
        if (host.pairState != PairStatePaired) {
            continue;
        }
        BOOL found = NO;
        for (NSString *saved in @[host.externalAddress ?: @"", host.address ?: @"", host.localAddress ?: @""]) {
            if (![Utils isTailscaleAddress:saved]) {
                continue;
            }
            NSString *ip = [Utils addressPortStringToAddress:saved];
            for (NineDLinkPc *pc in pcs) {
                if ([pc.ips containsObject:ip]) {
                    pc.match = NineDLinkPcMatchAddress;
                    found = YES;
                }
            }
        }
        NSString *name = [host.name trim];
        if (found || name.length == 0) {
            continue;
        }
        for (NineDLinkPc *pc in pcs) {
            if (pc.match == NineDLinkPcMatchNone && [pc.name caseInsensitiveCompare:name] == NSOrderedSame) {
                pc.match = NineDLinkPcMatchName;
            }
        }
    }
}

// The PC to choose without asking: the only one that is paired (by address or name, see
// NineDLinkMarkPaired), else the account's only one. nil when there are several, or when that
// PC is not known to run Windows or its login expired: then the player chooses.
static NineDLinkPc *NineDLinkPcToChoose(NSArray<NineDLinkPc *> *pcs) {
    NineDLinkPc *choice = nil;
    for (NineDLinkPc *pc in pcs) {
        if (pc.match == NineDLinkPcMatchNone) {
            continue;
        }
        if (choice != nil) {
            return nil;
        }
        choice = pc;
    }
    if (choice == nil && pcs.count == 1) {
        choice = pcs[0];
    }
    return choice.windows && !choice.expired ? choice : nil;
}

// Queue only (reads the app's saved PCs)
+ (NSArray<NineDLinkPc *> *)pcsFromPeersJson:(NSString *)peersJson {
    NSMutableArray<NineDLinkPc *> *pcs = [NSMutableArray array];
    for (NSDictionary *p in NineDLinkPeerArray(peersJson)) {
        if (![p isKindOfClass:[NSDictionary class]] || NineDLinkPeerBool(p, @"sharee")) {
            continue;
        }
        NSString *os = NineDLinkPeerString(p, @"os").lowercaseString;
        if (os.length > 0 && ![os isEqualToString:@"windows"]) {
            continue;
        }
        NineDLinkPc *pc = [[NineDLinkPc alloc] init];
        pc.pcId = NineDLinkPeerString(p, @"id");
        if (pc.pcId.length == 0) {
            continue;
        }
        NSString *name = NineDLinkPeerString(p, @"hostName");
        pc.name = name.length > 0 ? name : @"PC";
        pc.windows = os.length > 0;
        pc.online = NineDLinkPeerBool(p, @"online");
        pc.expired = NineDLinkPeerBool(p, @"expired");
        NSMutableArray<NSString *> *ips = [NSMutableArray array];
        NSArray *peerIps = p[@"ips"];
        if ([peerIps isKindOfClass:[NSArray class]]) {
            for (NSString *ip in peerIps) {
                if ([ip isKindOfClass:[NSString class]]) {
                    [ips addObject:ip];
                }
            }
        }
        pc.ips = ips;
        [pcs addObject:pc];
    }
    if (pcs.count > 0) {
        NineDLinkMarkPaired(pcs, [[[DataManager alloc] init] getHosts]);
    }
    [pcs sortUsingComparator:^NSComparisonResult(NineDLinkPc *a, NineDLinkPc *b) {
        BOOL aPaired = a.match != NineDLinkPcMatchNone, bPaired = b.match != NineDLinkPcMatchNone;
        if (aPaired != bPaired) {
            return aPaired ? NSOrderedAscending : NSOrderedDescending;
        }
        if (a.online != b.online) {
            return a.online ? NSOrderedAscending : NSOrderedDescending;
        }
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    return pcs;
}

// Queue only. Starts looking for the PC to choose when the feature is on and no PC is
// chosen. restart: begins counting again (or stops, when there is nothing to look for).
+ (void)startAutoChooseOnQueue:(BOOL)restart {
    if (sAutoActive && !restart) {
        return;
    }
    sAutoGeneration++;
    sAutoList = nil;
    sAutoSame = 0;
    sAutoActive = sNodeWanted && [self isEnabled] && [self chosenPcId] == nil;
    NineDLinkSetChoosing(sAutoActive && !sAutoLeftToPlayer);
    if (sAutoActive) {
        [self autoChooseStepOnQueue:sAutoGeneration attempt:0];
    }
}

// Queue only. One read of the device list; reschedules itself once a second.
+ (void)autoChooseStepOnQueue:(NSUInteger)generation attempt:(int)attempt {
    if (generation != sAutoGeneration) {
        return;
    }
    if (!sNodeWanted || ![self isEnabled] || [self chosenPcId] != nil || attempt >= NINED_LINK_AUTO_TRIES) {
        sAutoActive = NO;
        NineDLinkSetChoosing(NO);
        return;
    }
    NSString *state = NinelinkState();
    if ([state isEqualToString:@"Running"]) {
        NSString *json = NinelinkPeers();
        // Every device counts here, not only the PCs: the whole list must have settled
        NSMutableString *list = [NSMutableString string];
        for (NSDictionary *p in NineDLinkPeerArray(json)) {
            if ([p isKindOfClass:[NSDictionary class]]) {
                [list appendFormat:@"%@ %@\n", NineDLinkPeerString(p, @"id"), NineDLinkPeerString(p, @"os")];
            }
        }
        sAutoSame = [list isEqualToString:sAutoList] ? sAutoSame + 1 : 1;
        sAutoList = list;
        BOOL settled = sAutoSame >= NINED_LINK_AUTO_STABLE;
        NineDLinkPc *pc = settled ? NineDLinkPcToChoose([self pcsFromPeersJson:json]) : nil;
        if (settled && pc == nil) {
            // The player is asked now; the search goes on in case the list changes
            sAutoLeftToPlayer = YES;
            NineDLinkSetChoosing(NO);
        }
        if (pc != nil) {
            sAutoActive = NO;
            // On the main thread, like a tap, the switch and the log out: checked again
            // there, so none of them is ever overridden
            dispatch_async(dispatch_get_main_queue(), ^{
                if ([NineDLink isEnabled] && [NineDLink chosenPcId] == nil) {
                    Log(LOG_I, @"9D away: PC chosen by itself (match %d)", (int)pc.match);
                    [NineDLink choosePcWithId:pc.pcId name:pc.name];
                }
                NineDLinkSetChoosing(NO); // after the choice: never "no PC chosen" in between
            });
            return;
        }
    }
    else {
        sAutoList = nil;
        sAutoSame = 0;
        if ([state isEqualToString:@"NeedsLogin"] && attempt + 1 >= NINED_LINK_LOGIN_TRIES) {
            sAutoActive = NO; // the screen's poll starts it again after the login
            NineDLinkSetChoosing(NO);
            return;
        }
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)NSEC_PER_SEC), NineDLinkQueue(), ^{
        [NineDLink autoChooseStepOnQueue:generation attempt:attempt + 1];
    });
}

// ---- return to the foreground ----

+ (void)handleWillEnterForeground {
    if (![self isEnabled]) {
        return;
    }
    if ([self chosenPcId] != nil) {
        // At once, not after the queue: a PC tapped right now waits for the new proxy
        // (MainFrameViewController hostClicked) instead of using the old dead one
        NineDLinkSetProxyState(NO, YES, nil, 0, nil);
    }
    dispatch_async(NineDLinkQueue(), ^{
        NSString *state = NinelinkState();
        if (![NineDLink isEnabled]) {
            // Turned off meanwhile: the block queued by turnOff / logout does the rest
            NineDLinkSetProxyState(NO, NO, nil, 0, nil);
            return;
        }
        if (!sNodeWanted || [state isEqualToString:@"NotStarted"] || [state isEqualToString:@"StartFailed"]) {
            // The node is gone or failed (e.g. no network when it last started): start it
            // again on the same state directory (the login is kept there)
            if ([NineDLink startNodeOnQueue] == nil) {
                sNodeWanted = YES;
                [NineDLink startPathMonitorOnQueue];
            }
        }
        else {
            // iOS may have reclaimed the UDP sockets while suspended even though the network
            // did not change; a plain Rebind would then only re-STUN (netmon sees no change).
            // ForceRebind always rebinds magicsock's sockets, re-STUNs and finds the paths again.
            NinelinkForceRebind();
        }
        // The stream always ended when the app went to the background (see
        // StreamFrameViewController applicationDidEnterBackground), so reopening the
        // proxy cuts nothing in use. Its listening sockets may be dead without saying so.
        [NineDLink openProxyOnQueue];
        [NineDLink startAutoChooseOnQueue:YES];
    });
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
        if (sPathMonitor == nil) {
            return; // cancelled, this update was still queued
        }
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
                [NineDLink healProxyOnQueue:YES];
                [NineDLink startAutoChooseOnQueue:NO];
            }
        });
    });
    sPathMonitor = monitor;
    nw_path_monitor_start(monitor);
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
        status.state = NinelinkState() ?: @"Unknown";
        BOOL running = [status.state isEqualToString:@"Running"];
        status.authURL = ([status.state isEqualToString:@"NeedsLogin"] ? NinelinkAuthURL() : nil) ?: @"";
        status.selfJson = (running ? NinelinkSelf() : nil) ?: @"{}";
        status.pcs = running ? [NineDLink pcsFromPeersJson:NinelinkPeers()] : @[];
        if (running) {
            [NineDLink healProxyOnQueue:NO];
            [NineDLink startAutoChooseOnQueue:NO];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            reply(status);
        });
    });
}

+ (void)fetchPathInfo:(void (^)(NSString *))reply {
    dispatch_async(NineDLinkQueue(), ^{
        os_unfair_lock_lock(&sLock);
        NSString *peer = sProxyRunning ? sProxyPeer : nil;
        os_unfair_lock_unlock(&sLock);
        NSString *json = peer != nil ? NinelinkPathInfo(peer) : nil; // blocks up to ~3 s
        dispatch_async(dispatch_get_main_queue(), ^{
            reply(json);
        });
    });
}

// Not on the serial queue: the request goes through the proxy, which has its own Go threads.
// Plain serverinfo is enough to know which PC answers; whether it is paired is in the saved
// PC (kept up to date by discovery).
+ (void)checkPc:(void (^)(NineDLinkPcCheck, NSInteger))reply {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NineDLinkPcCheck result = NineDLinkPcNoAnswer;
        NSInteger code = 0;
        NSString *address = [NineDLink tunnelAddress];
        if (address != nil) {
            HttpManager *hMan = [[HttpManager alloc] initWithAddress:address httpsPort:0 serverCert:nil useTrueUid:NO];
            ServerInfoResponse *response = [[ServerInfoResponse alloc] init];
            [hMan executeRequestSynchronously:[HttpRequest requestForResponse:response
                                                               withUrlRequest:[hMan newHttpServerInfoRequest:false]]]; // 5 s
            code = [response isStatusOk] ? 0 : response.statusCode;
            NSString *uuid = [response isStatusOk] ? [[response getStringTag:TAG_UNIQUE_ID] trim] : nil;
            if (uuid.length > 0) {
                result = NineDLinkPcNotPaired;
                for (TemporaryHost *host in [[[DataManager alloc] init] getHosts]) {
                    if ([uuid isEqualToString:host.uuid] && host.pairState == PairStatePaired) {
                        result = NineDLinkPcReady;
                        break;
                    }
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            reply(result, code);
        });
    });
}

+ (void)fetchLogs:(void (^)(NSString *))reply {
    dispatch_async(NineDLinkQueue(), ^{
        // "ninelink" is only the name of the Go module
        NSString *logs = [NinelinkLogs() stringByReplacingOccurrencesOfString:@"ninelink" withString:@"9d-remote"];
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
