//
//  NineDKeyDefaults.m
//  Moonlight
//
//  9D Mobile: default layout of the on-screen 9D keys (landscape).
//  Values come from the design table: x, y in % of the overlay width/height
//  (top-left corner), s = diameter in % of the overlay height. On a big iPad screen these
//  are % of the layout box instead (see NineDKeyOverlay LAYOUT_MAX_HEIGHT).
//  Same layout and ids as the Android app (NineDKeyDefaults.java).
//

#import "NineDKeyDefaults.h"

#if TARGET_OS_IOS

#include <Limelight.h>
#include <sys/sysctl.h>

// Size of the small menu keys (fraction of the overlay height)
static const CGFloat MENU_KEY_SIZE = 0.08;
// x of the edit key, line spacing of the menu rows, right edge of the menu area (all in %)
static const CGFloat EDIT_X = 24.0;
static const CGFloat MENU_LINE_STEP = 10.0;
static const CGFloat MENU_RIGHT_LIMIT = 91.0;

// Right-hand cluster from layout 4, in units of the overlay (box) height: Attack center
// distance from the right edge and from the top, its size, the skill key size, the inner
// ring (1..5) and outer ring (6..0) radius / first angle / angle step (angles
// counter-clockwise from "right", the keys go clockwise), and the Ctrl / Alt column
// (same values as Android)
static const CGFloat ATTACK_RIGHT = 0.22;
static const CGFloat ATTACK_Y = 0.78;
static const CGFloat ATTACK_SIZE = 0.15;
static const CGFloat SKILL_SIZE = 0.10;
static const CGFloat INNER_RADIUS = 0.16;
static const CGFloat INNER_FIRST_DEG = 225.0;
static const CGFloat INNER_STEP_DEG = 45.0;
static const CGFloat OUTER_RADIUS = 0.285;
static const CGFloat OUTER_FIRST_DEG = 207.0;
static const CGFloat OUTER_STEP_DEG = 36.0;
static const CGFloat MOD_SIZE = 0.09;
static const CGFloat MOD_RIGHT = 0.63;

UIColor *NineDColor(uint32_t rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:alpha];
}

static NSDictionary<NSString *, NSString *> *NineDTextsEnglish(void) {
    return @{
        @"nd_key_esc": @"Close",
        @"nd_key_chat": @"Chat",
        @"nd_key_camera": @"Camera",
        @"nd_key_zoom_in": @"Near",
        @"nd_key_zoom_out": @"Far",
        @"nd_key_pickup": @"Pick up",
        @"nd_key_attack": @"Attack",
        @"nd_key_pk_mode": @"PK/Peace",
        @"nd_key_qinggong": @"Leap",
        @"nd_key_auto": @"Auto",
        @"nd_key_bag": @"Bag",
        @"nd_key_character": @"Char",
        @"nd_key_skills": @"Skills",
        @"nd_key_mastery": @"Mastery",
        @"nd_key_quests": @"Quests",
        @"nd_key_life_skill": @"Life",
        @"nd_key_minimap": @"Minimap",
        @"nd_key_map": @"Map",
        @"nd_key_events": @"Events",
        @"nd_key_auto_set": @"Auto set",
        @"nd_key_auto_run": @"Run auto",
        @"nd_key_auto_config": @"Auto cfg",
        @"nd_key_meditate": @"Meditate",
        @"nd_key_swap_weapon": @"Swap wpn",
        @"nd_key_teleport": @"Teleport",
        @"nd_key_buff": @"Buff",
        @"nd_key_community": @"Social",
        @"nd_key_hide_ui": @"Hide UI",
        @"nd_key_quit_game": @"Quit game",
        @"nd_key_bar_swap": @"Bar swap",
        @"nd_key_keyboard": @"Keys",
        @"nd_key_fill": @"Fill",
        @"nd_key_exit": @"Exit",
        @"nd_key_switch": @"Client",
        // Pill shown while the keys are hidden for the PC's client chooser
        @"nd_show_keys": @"Show keys",

        @"nd_edit_hint": @"Drag a key to move it, drag its corner to resize it",
        @"nd_edit_done": @"Done",
        @"nd_edit_reset": @"Default",
        @"nd_edit_saved": @"Key positions saved",
        // Once, when the new left column replaced keys the user had moved
        @"nd_layout_left_moved": @"Left key column rearranged",
        @"nd_layout_right_moved": @"Attack and skill keys rearranged",
        @"toast_reset_9d_keys_success": @"9D keys reset to default",

        @"title_checkbox_show_9d_keys": @"Show 9D keys",
        @"summary_checkbox_show_9d_keys": @"Show shortcut keys for Cửu Long Tranh Bá (bag, skills, camera…) while streaming",
        @"title_9d_keys_opacity": @"9D key opacity",
        @"nd_no": @"No",
        @"nd_yes": @"Yes",
        @"title_9d_camera_speed": @"Camera speed",
        @"nd_camera_speed_slow": @"Slow",
        @"nd_camera_speed_normal": @"Normal",
        @"nd_camera_speed_fast": @"Fast",

        @"nd_menu_title": @"9D Remote",
        @"nd_quit_switch": @"Switch / open client",
        @"nd_quit_game": @"Quit game (close it on the PC)",
        @"nd_quit_leave": @"Leave for now (keep it running)",
        @"nd_quit_cancel": @"Cancel",
        @"nd_quit_closing": @"Closing the game on the PC…",
        @"nd_quit_not_owner": @"This game was started by another device, so it cannot be closed from here. Close it on the PC.",
        @"nd_quit_failed": @"Could not close the game on the PC: %@",

        // Play straight into the game
        @"title_checkbox_9d_auto_start": @"Open the game directly",
        @"nd_auto_start_not_found": @"Cửu Long Tranh Bá was not found on the PC. Press \"Play on your phone\" in the 9D launcher on the PC",
        @"nd_auto_start_other_running": @"Another app is running on the PC. Tap Cửu Long Tranh Bá to close it and start the game",
        @"nd_fill_on": @"Fill screen: on",
        @"nd_fill_off": @"Fill screen: off",
        @"nd_fill_locked": @"The game frame is always shown whole, never cut off. Choose another frame when you open the game.",

        // Game frame, chosen before each launch (9D-build\tools\launcher\MOBILE-FRAME.md)
        @"frame_title": @"Choose the game frame",
        @"frame_explain": @"The phone shows the PC game's whole frame, nothing cut off. A frame with a different shape than your phone gets black bars. The PC screen switches to the frame while you play and goes back when you quit.",
        @"frame_fit_detail": @"Fit the phone screen: full screen, no bars (game frame in your phone's shape).",
        @"frame_fit": @"Fit the phone screen",
        @"frame_not_running": @"The game is no longer running on the PC. Choose the game frame to start it again.",
        // iPad (NineDText uses "<key>~ipad" on an iPad)
        @"frame_explain~ipad": @"The iPad shows the PC game's whole frame, nothing cut off. A frame with a different shape than your iPad gets black bars. The PC screen switches to the frame while you play and goes back when you quit.",
        @"frame_fit_detail~ipad": @"Fit the iPad screen: full screen, no bars (game frame in your iPad's shape).",
        @"frame_fit~ipad": @"Fit the iPad screen",
        // Next to a frame of the same shape as the screen (iPad picker)
        @"frame_matches_screen": @"same shape as this screen",

        // Text bar above the on-screen keyboard
        @"nd_typing_hint": @"What you type shows here",

        // QR pairing
        @"qr_scan_button": @"Scan QR",
        @"qr_scan_prompt": @"Scan the QR code in the 9D launcher (\"Play on your phone\" button)",
        @"qr_title": @"Pair with PC",
        @"qr_close": @"Close",
        @"qr_invalid": @"Invalid QR code",
        @"qr_unsupported": @"This QR code is not supported, please update the app",
        @"qr_confirm": @"Pair with %@ (%@)?",
        @"qr_pair_ok": @"Pair",
        @"qr_not_found": @"Cannot connect to the PC. The phone and the PC must be on the same Wi-Fi/LAN (not a guest network); check the PC firewall. The first pairing must be done at home.",
        @"qr_timeout": @"Pairing timed out. Press \"New code\" in the launcher and scan again.",
        @"qr_pairing_auto": @"Pairing automatically with the PC…\n\nKeep the 9D launcher open on the PC.",
        @"qr_expired": @"The QR code has expired, press \"New code\" in the launcher and scan again.",
        @"qr_link_confirm": @"Open the pairing code of PC %@ (%@)?\n\nOnly continue if you have just scanned the QR code in your own 9D launcher.",
        @"qr_link_ok": @"Continue",
        @"qr_camera_denied": @"9D Remote needs the camera to scan the QR code. Allow it in Settings.",
        @"qr_open_settings": @"Open Settings",
        @"qr_no_camera": @"This device has no camera.",
        // The camera is not available while other apps share the screen (iPad windows)
        @"qr_camera_multitask": @"Open 9D Remote full screen to scan the QR code.",
        @"pair_session_busy": @"The PC still has an earlier pairing attempt from this phone (it ends by itself after about 5 minutes). Wait a moment, press \"New code\" in the launcher and scan again.",
        @"qr_not_found~ipad": @"Cannot connect to the PC. The iPad and the PC must be on the same Wi-Fi/LAN (not a guest network); check the PC firewall. The first pairing must be done at home.",
        @"pair_session_busy~ipad": @"The PC still has an earlier pairing attempt from this iPad (it ends by itself after about 5 minutes). Wait a moment, press \"New code\" in the launcher and scan again.",

        // Main screens
        @"nd_ok": @"OK",
        @"conn_error_title": @"Connection Error",
        @"pair_pairing_title": @"Pairing",
        @"pair_pairing_msg": @"Type this PIN on the PC: %@\n\n9D launcher → Play on your phone → the \"Pairing without the QR\" row (or the Sunshine web UI). Pairing by the QR code needs no typing.",
        @"pair_failed_title": @"Pairing Failed",
        @"pair_incorrect_pin": @"Incorrect PIN",
        @"searching_pc_title": @"No PC yet: tap Scan QR",
        @"select_host_title": @"Select a PC",
        @"hosts_button": @"PCs",
        @"stream_starting": @"Starting %@…",
        @"stream_tip": @"Tip: swipe from the left edge to leave or quit the game",

        // Only the 9D game, only PCs paired with the launcher's QR code
        @"nd_app_title": @"9D Remote",
        @"nd_only_9d": @"9D Remote can only open Cửu Long Tranh Bá.",
        @"nd_only_9d_other_running": @"Another app is running on the PC. 9D Remote can only open Cửu Long Tranh Bá: close the other app on the PC, then try again.",
        @"nd_only_9d_check_failed": @"Could not check the apps on the PC. Try again.",
        @"nd_pc_no_9d": @"Cửu Long Tranh Bá was not found on this PC. On the PC, open the 9D launcher and press \"Play on your phone\", then try again.",
        @"nd_pair_need_qr": @"This PC is not paired yet. On the PC, open the 9D launcher, press \"Play on your phone\" and scan its QR code with Scan QR.",
        @"nd_add_pc_qr_only": @"To add a PC, open the 9D launcher on it, press \"Play on your phone\" and scan its QR code with Scan QR.",

        // About screen (Settings > About, NineDAboutViewController)
        @"about_title": @"About",
        @"about_version": @"Version %@ (build %@)",
        @"about_gpl_line": @"Modified version of Moonlight (moonlight-stream.org), licensed under the GNU GPL v3",
        @"about_copyright": @"Moonlight © Moonlight Game Streaming Project and contributors",
        @"about_no_warranty": @"This app comes with ABSOLUTELY NO WARRANTY. You can get its full source code and share it under the terms of the GNU GPL v3.",
        @"about_source": @"Source code",
        @"about_privacy": @"Privacy policy",
        @"about_gpl_text": @"GNU GPL v3 licence text",
        @"about_licenses": @"Open source licences",
        @"about_close": @"Close",

        // Connection messages (neutral wording, no third-party product names)
        @"net_test_title": @"Network Test Complete",
        @"net_test_ok": @"This network does not appear to be blocking the connection to your PC. If you still have trouble connecting, check your PC's firewall settings.",
        @"net_test_inconclusive": @"The network test could not be performed because the connection test servers could not be reached. Check your Internet connection or try again later.",
        @"net_test_blocked": @"Your current network connection seems to be blocking the connection to your PC. Streaming may not work while connected to this network.\n\nThe following network ports were blocked:\n%@",
        @"net_blocked": @"Your device's network connection is blocking the connection to your PC. Streaming may not work while connected to this network.",
        @"err_host_start": @"Something went wrong on your PC when starting the stream.\n\nMake sure you don't have any DRM-protected content open on your PC. You can also try restarting your PC.\n\nIf the issue persists, try reinstalling your GPU drivers and the streaming host on your PC (Sunshine).",
        @"err_no_audio_device": @"Missing audio capture device on the PC. Reinstalling the streaming host on your PC (Sunshine) should resolve this error.",
        @"custom_res_title": @"Custom Resolution Selected",
        @"custom_res_msg": @"A custom resolution may not change your PC's display resolution by itself. You may need to set it manually while in game.\n\nResolutions that are not supported by your device or your PC may cause streaming errors.",

        // Buttons, alert titles and errors of the PC list, the stream screen and pairing
        // (NINED_TEXT in Limelight-Prefix.pch keeps the original English text on tvOS)
        @"help_button": @"Help",
        @"conn_help": @"Connection Help",
        @"nd_cancel": @"Cancel",
        @"nd_settings": @"Settings",
        @"conn_failed_title": @"Connection Failed",
        @"conn_interrupted_title": @"Connection Interrupted",
        @"conn_terminated_title": @"Connection Terminated",
        @"conn_terminated_msg": @"The connection was terminated.\n\nError code: %@",
        @"net_error_title": @"Network Error",
        @"err_dns_failed": @"Could not find the PC's address.",
        @"err_no_video": @"No video received from the PC.",
        @"err_check_ports": @"Check your firewall and port forwarding rules for port(s):\n%@",
        @"err_slow_network": @"Your network connection isn't performing well. Choose a smaller game frame (such as 1280x720) when you open the game, or use a faster connection.",
        @"err_frame_conversion": @"Your PC reported a fatal video encoding error.\n\nTry turning off HDR, choosing another game frame or changing your PC's display resolution.",
        @"stream_stage": @"%@ in progress…",
        @"stage_failed": @"%@ failed with error %d",
        @"conn_slow": @"Slow connection to PC\nNext time choose a smaller game frame",
        @"conn_poor": @"Poor connection to PC",
        @"host_offline": @"Offline",
        // Under "Offline" in the menu of a PC
        @"offline_no_lan_address": @"This PC was saved without its home Wi-Fi address, so the app cannot find it at home without Tailscale. At home, open the 9D launcher on the PC, press \"Play on your phone\" and scan its QR code once more with Scan QR. You do not need to remove the PC first.\n\nAway from home, use \"Play away from home\".",
        @"offline_other_network": @"This device and the PC may be on different networks (a second router in the house counts too). \"Play away from home\" works across networks: turn it on and choose your PC.\n\nOn the same Wi-Fi: check that the PC is on and that Local Network is on for 9D Remote in Settings.",
        // iOS itself refused the connection (also after a failed QR scan)
        @"lan_denied": @"iOS does not let 9D Remote reach your PC on the Wi-Fi. Open Settings and turn on Local Network for 9D Remote.",
        @"host_online_paired": @"Online - Paired",
        @"host_online_unpaired": @"Online - Not paired",
        @"host_connecting": @"Connecting",
        @"host_wake": @"Wake PC",
        @"wol_no_mac": @"The PC's MAC address is unknown, so the wake-up request cannot be sent.",
        @"wol_sent": @"Wake-up request sent. It may take a few moments for the PC to wake. If it never wakes up, make sure it is set up for Wake-on-LAN.",
        @"net_test_button": @"Test Network",
        @"host_remove": @"Remove PC",
        @"app_hidden": @"Hidden",
        @"app_running": @"%@ is currently running",
        @"app_launch": @"Start game",
        @"app_resume": @"Resume game",
        @"app_resume_running": @"Resume running app",
        @"app_quit": @"Quit game",
        @"app_quit_and_start": @"Quit running app and start",
        @"app_quit_failed_title": @"Quitting Failed",
        @"app_quit_failed_msg": @"Failed to quit the app. If it was started by another device, quit it from that device.",
        @"err_server": @"Server Error",
        @"err_host_unreachable": @"The PC cannot be reached",
        @"err_cert_missing": @"PC certificate missing",
        @"err_cert_mismatch": @"PC certificate mismatch",
        @"err_cert_invalid": @"PC certificate invalid",
        @"err_bad_url": @"Invalid request address",
        @"pair_err_pin": @"Failed to generate the PIN",
        @"pair_err_xml": @"The PC sent an incomplete answer",
        @"pair_err_client_cert": @"Failed to load this device's certificate or key",
        @"pair_err_init": @"Failed to start pairing",
        @"pair_err_crypto": @"Pairing failed because of an encryption error",
        @"pair_err_invalid_resp": @"Invalid answer from the PC",
        @"pair_err_no_resp": @"No answer from the PC",
        @"pair_err_session_running": @"You cannot pair while a previous session is still running on the PC. Quit any running game or restart the PC, then try pairing again.",
        @"pair_err_declined": @"The PC declined the pairing.",
        @"pair_err_failed": @"Pairing failed",
        @"launch_err_connect": @"Failed to connect to the PC",
        @"launch_err_not_paired": @"This device is not paired with the PC",
        @"launch_err_over_4k": @"Your PC's graphics card cannot stream resolutions over 4K.",
        @"launch_err_launch": @"Failed to start the game",
        @"launch_err_resume": @"Failed to resume the game",

        // Settings screen (titles and choices from the storyboards)
        @"set_resolution": @"Resolution",
        @"set_frame_rate": @"Frame Rate",
        @"set_bitrate": @"Bitrate: %.1f Mbps",
        @"set_video_scaling": @"Video Scaling",
        @"set_touch_mode": @"Touch Mode",
        @"set_onscreen_controls": @"On-Screen Controls",
        @"set_optimize_games": @"Optimize Game Settings",
        @"set_multi_controller": @"Multi-Controller Mode",
        @"set_swap_abxy": @"Swap A/B and X/Y Buttons",
        @"set_audio_on_pc": @"Play Audio on PC",
        @"set_codec": @"Preferred Codec",
        @"set_hdr": @"HDR (Beta)",
        @"set_frame_pacing": @"Frame Pacing Preference",
        @"set_stats_overlay": @"Statistics Overlay",
        @"set_hdr_unsupported": @"Unsupported on this device",
        @"set_res_safe_area": @"Safe Area",
        @"set_res_full": @"Full",
        @"set_res_custom": @"Custom",
        @"set_scale_fit": @"Fit",
        @"set_scale_fill": @"Fill",
        @"set_scale_stretch": @"Stretch",
        @"set_touchpad": @"Touchpad",
        @"set_touchscreen": @"Touchscreen",
        @"set_off": @"Off",
        @"set_auto": @"Auto",
        @"set_simple": @"Simple",
        @"set_full": @"Full",
        @"set_single": @"Single",
        @"set_lowest_latency": @"Lowest Latency",
        @"set_smoothest_video": @"Smoothest Video",
        @"set_res_display": @"Set PC/Game resolution: ",
        @"custom_res_enter": @"Enter Custom Resolution",
        @"custom_res_width": @"Video Width",
        @"custom_res_height": @"Video Height",
    };
}

static NSDictionary<NSString *, NSString *> *NineDTextsVietnamese(void) {
    return @{
        @"nd_key_esc": @"Thoát",
        @"nd_key_chat": @"Chat",
        @"nd_key_camera": @"Camera",
        @"nd_key_zoom_in": @"Gần",
        @"nd_key_zoom_out": @"Xa",
        @"nd_key_pickup": @"Nhặt",
        @"nd_key_attack": @"Đánh",
        @"nd_key_pk_mode": @"Chiến/Hòa",
        @"nd_key_qinggong": @"K.Công",
        @"nd_key_auto": @"Auto",
        @"nd_key_bag": @"Túi",
        @"nd_key_character": @"N.Vật",
        @"nd_key_skills": @"K.Năng",
        @"nd_key_mastery": @"Ngộ ý",
        @"nd_key_quests": @"N.Vụ",
        @"nd_key_life_skill": @"K.N.Sống",
        @"nd_key_minimap": @"B.Đồ nhỏ",
        @"nd_key_map": @"B.Đồ",
        @"nd_key_events": @"S.Kiện",
        @"nd_key_auto_set": @"B.Auto",
        @"nd_key_auto_run": @"Chạy Auto",
        @"nd_key_auto_config": @"C.Đặt Auto",
        @"nd_key_meditate": @"Thiền",
        @"nd_key_swap_weapon": @"Đổi VK",
        @"nd_key_teleport": @"D.Chuyển",
        @"nd_key_buff": @"Buff",
        @"nd_key_community": @"C.Đồng",
        @"nd_key_hide_ui": @"Ẩn UI",
        @"nd_key_quit_game": @"Thoát game",
        @"nd_key_bar_swap": @"Đổi thanh",
        @"nd_key_keyboard": @"Phím",
        @"nd_key_fill": @"Đầy màn",
        @"nd_key_exit": @"Kết thúc",
        @"nd_key_switch": @"Client",
        // Nút nhỏ hiện lúc các phím ẩn đi cho màn chọn client trên PC
        @"nd_show_keys": @"Hiện phím",

        @"nd_edit_hint": @"Kéo để di chuyển, kéo góc để đổi cỡ",
        @"nd_edit_done": @"Xong",
        @"nd_edit_reset": @"Mặc định",
        @"nd_edit_saved": @"Đã lưu vị trí nút",
        // Một lần, khi cột phím trái mới thay chỗ các nút người chơi đã kéo
        @"nd_layout_left_moved": @"Đã xếp lại cột phím trái",
        @"nd_layout_right_moved": @"Đã xếp lại nút đánh và kỹ năng",
        @"toast_reset_9d_keys_success": @"Đã đặt lại nút 9D về mặc định",

        @"title_checkbox_show_9d_keys": @"Hiện nút phím 9D",
        @"summary_checkbox_show_9d_keys": @"Hiện các nút phím tắt Cửu Long Tranh Bá (túi, kỹ năng, xoay camera…) khi chơi",
        @"title_9d_keys_opacity": @"Độ mờ nút 9D",
        @"nd_no": @"Không",
        @"nd_yes": @"Có",
        @"title_9d_camera_speed": @"Tốc độ camera",
        @"nd_camera_speed_slow": @"Chậm",
        @"nd_camera_speed_normal": @"Vừa",
        @"nd_camera_speed_fast": @"Nhanh",

        @"nd_menu_title": @"9D Remote",
        @"nd_quit_switch": @"Đổi / mở thêm client",
        @"nd_quit_game": @"Thoát game (đóng trên PC)",
        @"nd_quit_leave": @"Tạm rời (giữ game chạy)",
        @"nd_quit_cancel": @"Huỷ",
        @"nd_quit_closing": @"Đang đóng game trên PC…",
        @"nd_quit_not_owner": @"Game này do thiết bị khác mở nên không đóng được từ đây. Hãy đóng trên PC.",
        @"nd_quit_failed": @"Không đóng được game trên PC: %@",

        // Vào thẳng game
        @"title_checkbox_9d_auto_start": @"Vào thẳng game",
        @"nd_auto_start_not_found": @"Không thấy Cửu Long Tranh Bá trên PC, hãy bấm \"Chơi trên điện thoại\" trên launcher 9D ở PC",
        @"nd_auto_start_other_running": @"PC đang chạy ứng dụng khác, chạm vào Cửu Long Tranh Bá để đóng nó và vào game",
        @"nd_fill_on": @"Đã bật phủ kín màn",
        @"nd_fill_off": @"Đã tắt phủ kín màn",
        @"nd_fill_locked": @"Khung game luôn hiện trọn, không cắt mất phần nào. Muốn khung khác thì chọn lúc mở game.",

        // Khung game, chọn trước mỗi lần mở game (9D-build\tools\launcher\MOBILE-FRAME.md)
        @"frame_title": @"Chọn khung game",
        @"frame_explain": @"Điện thoại hiện trọn khung game trên PC, không cắt mất phần nào. Khung khác tỉ lệ màn điện thoại sẽ có viền đen. Màn hình PC đổi theo khung khi chơi và trở lại như cũ khi thoát game.",
        @"frame_fit_detail": @"Vừa màn điện thoại: đầy màn, không viền (khung game theo tỉ lệ điện thoại).",
        @"frame_fit": @"Vừa màn điện thoại",
        @"frame_not_running": @"Game không còn chạy trên PC. Chọn khung game để mở lại.",
        // iPad (NineDText dùng "<khóa>~ipad" trên iPad)
        @"frame_explain~ipad": @"iPad hiện trọn khung game trên PC, không cắt mất phần nào. Khung khác tỉ lệ màn iPad sẽ có viền đen. Màn hình PC đổi theo khung khi chơi và trở lại như cũ khi thoát game.",
        @"frame_fit_detail~ipad": @"Vừa màn iPad: đầy màn, không viền (khung game theo tỉ lệ iPad).",
        @"frame_fit~ipad": @"Vừa màn iPad",
        // Cạnh khung cùng tỉ lệ với màn hình (bảng chọn trên iPad)
        @"frame_matches_screen": @"đúng tỉ lệ màn này",

        // Dải chữ phía trên bàn phím ảo
        @"nd_typing_hint": @"Chữ bạn gõ hiện ở đây",

        // Ghép bằng mã QR
        @"qr_scan_button": @"Quét QR",
        @"qr_scan_prompt": @"Quét mã QR trên launcher 9D (nút Chơi trên điện thoại)",
        @"qr_title": @"Ghép với PC",
        @"qr_close": @"Đóng",
        @"qr_invalid": @"Mã QR không hợp lệ",
        @"qr_unsupported": @"Mã QR không hỗ trợ, hãy cập nhật app",
        @"qr_confirm": @"Ghép với %@ (%@)?",
        @"qr_pair_ok": @"Ghép",
        @"qr_not_found": @"Không kết nối được PC. Điện thoại và PC phải chung Wi-Fi/mạng LAN (không dùng mạng khách); kiểm tra tường lửa. Lần ghép đầu tiên phải làm ở nhà.",
        @"qr_timeout": @"Hết thời gian ghép. Bấm \"Tạo mã mới\" trên launcher rồi quét lại.",
        @"qr_pairing_auto": @"Đang ghép tự động với PC…\n\nGiữ launcher 9D mở trên PC.",
        @"qr_expired": @"Mã QR đã hết hạn, bấm \"Tạo mã mới\" trên launcher rồi quét lại.",
        @"qr_link_confirm": @"Mở mã ghép của PC %@ (%@)?\n\nChỉ tiếp tục nếu bạn vừa quét mã QR trên launcher 9D của chính bạn.",
        @"qr_link_ok": @"Tiếp tục",
        @"qr_camera_denied": @"9D Remote cần camera để quét mã QR. Hãy cho phép trong Cài đặt.",
        @"qr_open_settings": @"Mở Cài đặt",
        @"qr_no_camera": @"Thiết bị này không có camera.",
        // Camera không dùng được khi app khác cùng chia màn hình (cửa sổ trên iPad)
        @"qr_camera_multitask": @"Mở 9D Remote toàn màn hình để quét mã QR.",
        @"pair_session_busy": @"PC vẫn còn lượt ghép trước của điện thoại này (tự hết sau khoảng 5 phút). Đợi một lát, bấm \"Tạo mã mới\" trên launcher rồi quét lại.",
        @"qr_not_found~ipad": @"Không kết nối được PC. iPad và PC phải chung Wi-Fi/mạng LAN (không dùng mạng khách); kiểm tra tường lửa. Lần ghép đầu tiên phải làm ở nhà.",
        @"pair_session_busy~ipad": @"PC vẫn còn lượt ghép trước của iPad này (tự hết sau khoảng 5 phút). Đợi một lát, bấm \"Tạo mã mới\" trên launcher rồi quét lại.",

        // Màn hình chính
        @"nd_ok": @"OK",
        @"conn_error_title": @"Lỗi kết nối",
        @"pair_pairing_title": @"Đang ghép",
        @"pair_pairing_msg": @"Nhập mã PIN này trên PC: %@\n\nLauncher 9D → Chơi trên điện thoại → hàng \"Ghép không dùng QR\" (hoặc trang web Sunshine). Ghép bằng mã QR thì không cần nhập.",
        @"pair_failed_title": @"Ghép thất bại",
        @"pair_incorrect_pin": @"Sai mã PIN",
        @"searching_pc_title": @"Chưa có PC: bấm Quét QR",
        @"select_host_title": @"Chọn PC",
        @"hosts_button": @"PC",
        @"stream_starting": @"Đang mở %@…",
        @"stream_tip": @"Mẹo: vuốt từ mép trái để rời hoặc thoát game",

        // Chỉ game 9D, chỉ PC đã ghép bằng mã QR của launcher
        @"nd_app_title": @"9D Remote",
        @"nd_only_9d": @"9D Remote chỉ mở được Cửu Long Tranh Bá.",
        @"nd_only_9d_other_running": @"PC đang chạy ứng dụng khác. 9D Remote chỉ mở được Cửu Long Tranh Bá: hãy đóng ứng dụng kia trên PC rồi thử lại.",
        @"nd_only_9d_check_failed": @"Không kiểm tra được các ứng dụng trên PC. Hãy thử lại.",
        @"nd_pc_no_9d": @"Không thấy Cửu Long Tranh Bá trên PC này. Trên PC, mở launcher 9D và bấm \"Chơi trên điện thoại\" rồi thử lại.",
        @"nd_pair_need_qr": @"PC này chưa được ghép. Trên PC, mở launcher 9D, bấm \"Chơi trên điện thoại\" rồi bấm Quét QR để quét mã.",
        @"nd_add_pc_qr_only": @"Muốn thêm PC, hãy mở launcher 9D trên PC đó, bấm \"Chơi trên điện thoại\" rồi bấm Quét QR để quét mã.",

        // Màn Giới thiệu (Cài đặt > Giới thiệu, NineDAboutViewController)
        @"about_title": @"Giới thiệu",
        @"about_version": @"Phiên bản %@ (bản dựng %@)",
        @"about_gpl_line": @"Bản sửa đổi của Moonlight (moonlight-stream.org), theo giấy phép GNU GPL v3",
        @"about_copyright": @"Moonlight © Moonlight Game Streaming Project và những người đóng góp",
        @"about_no_warranty": @"Ứng dụng này KHÔNG kèm bất kỳ bảo đảm nào. Bạn có thể lấy toàn bộ mã nguồn và chia sẻ lại theo các điều khoản của GNU GPL v3.",
        @"about_source": @"Mã nguồn",
        @"about_privacy": @"Chính sách quyền riêng tư",
        @"about_gpl_text": @"Toàn văn giấy phép GNU GPL v3",
        @"about_licenses": @"Giấy phép mã nguồn mở",
        @"about_close": @"Đóng",

        // Thông báo kết nối (chữ trung tính, không tên sản phẩm của hãng khác)
        @"net_test_title": @"Đã kiểm tra mạng",
        @"net_test_ok": @"Mạng này có vẻ không chặn kết nối tới PC. Nếu vẫn không kết nối được, hãy kiểm tra tường lửa trên PC.",
        @"net_test_inconclusive": @"Không kiểm tra được mạng vì không liên lạc được máy chủ kiểm tra kết nối. Hãy kiểm tra Internet hoặc thử lại sau.",
        @"net_test_blocked": @"Mạng bạn đang dùng có vẻ đang chặn kết nối tới PC. Có thể không chơi được khi dùng mạng này.\n\nCác cổng mạng bị chặn:\n%@",
        @"net_blocked": @"Mạng của thiết bị đang chặn kết nối tới PC. Có thể không chơi được khi dùng mạng này.",
        @"err_host_start": @"PC gặp lỗi khi bắt đầu truyền hình ảnh.\n\nHãy chắc chắn trên PC không mở nội dung có chống sao chép (DRM). Bạn cũng có thể thử khởi động lại PC.\n\nNếu vẫn lỗi, hãy cài lại driver card đồ họa và phần mềm truyền hình ảnh trên PC (Sunshine).",
        @"err_no_audio_device": @"PC thiếu thiết bị thu âm thanh. Cài lại phần mềm truyền hình ảnh trên PC (Sunshine) sẽ hết lỗi này.",
        @"custom_res_title": @"Đã chọn độ phân giải tùy chỉnh",
        @"custom_res_msg": @"Độ phân giải tùy chỉnh có thể không tự đổi độ phân giải màn hình PC. Có thể bạn phải tự đặt trong game.\n\nĐộ phân giải mà thiết bị hoặc PC không hỗ trợ có thể gây lỗi khi chơi.",

        // Nút, tiêu đề thông báo và lỗi của danh sách PC, màn chơi và lúc ghép
        // (NINED_TEXT trong Limelight-Prefix.pch giữ chữ tiếng Anh gốc trên tvOS)
        @"help_button": @"Trợ giúp",
        @"conn_help": @"Trợ giúp kết nối",
        @"nd_cancel": @"Huỷ",
        @"nd_settings": @"Cài đặt",
        @"conn_failed_title": @"Kết nối thất bại",
        @"conn_interrupted_title": @"Mất kết nối",
        @"conn_terminated_title": @"Kết nối bị ngắt",
        @"conn_terminated_msg": @"Kết nối đã bị ngắt.\n\nMã lỗi: %@",
        @"net_error_title": @"Lỗi mạng",
        @"err_dns_failed": @"Không tìm thấy địa chỉ của PC.",
        @"err_no_video": @"Không nhận được hình từ PC.",
        @"err_check_ports": @"Hãy kiểm tra tường lửa và quy tắc chuyển tiếp cổng (port forwarding) cho các cổng:\n%@",
        @"err_slow_network": @"Mạng đang chạy không tốt. Hãy chọn khung game nhỏ hơn (như 1280x720) lúc mở game hoặc dùng mạng nhanh hơn.",
        @"err_frame_conversion": @"PC báo lỗi nghiêm trọng khi mã hóa hình.\n\nHãy thử tắt HDR, chọn khung game khác hoặc đổi độ phân giải màn hình PC.",
        @"stream_stage": @"Đang kết nối: %@…",
        @"stage_failed": @"Bước %@ bị lỗi %d",
        @"conn_slow": @"Kết nối tới PC chậm\nLần sau hãy chọn khung game nhỏ hơn",
        @"conn_poor": @"Kết nối tới PC kém",
        @"host_offline": @"Ngoại tuyến",
        // Dưới chữ "Ngoại tuyến" trong menu của PC
        @"offline_no_lan_address": @"PC này được lưu mà chưa có địa chỉ Wi-Fi nhà, nên ở nhà tắt Tailscale thì app không tìm thấy. Ở nhà, hãy mở launcher 9D trên PC, bấm \"Chơi trên điện thoại\" rồi bấm Quét QR để quét lại mã một lần. Không cần xóa PC.\n\nKhi ra ngoài thì dùng \"Chơi ngoài nhà\".",
        @"offline_other_network": @"Máy này và PC có thể đang ở hai mạng khác nhau (trong nhà có cục phát Wi-Fi thứ hai cũng tính). \"Chơi ngoài nhà\" chơi được khi khác mạng: hãy bật lên và chọn PC của bạn.\n\nNếu đang cùng Wi-Fi: kiểm tra PC đã mở và trong Cài đặt, mục Mạng cục bộ của 9D Remote đang bật.",
        // Chính iOS chặn kết nối (cũng hiện sau khi quét QR không được)
        @"lan_denied": @"iOS đang chặn 9D Remote nối tới PC qua Wi-Fi. Hãy mở Cài đặt và bật Mạng cục bộ cho 9D Remote.",
        @"host_online_paired": @"Trực tuyến - Đã ghép",
        @"host_online_unpaired": @"Trực tuyến - Chưa ghép",
        @"host_connecting": @"Đang kết nối",
        @"host_wake": @"Đánh thức PC",
        @"wol_no_mac": @"Chưa biết địa chỉ MAC của PC nên không gửi được yêu cầu đánh thức.",
        @"wol_sent": @"Đã gửi yêu cầu đánh thức. PC có thể mất một lúc mới bật lên. Nếu PC không bật, hãy kiểm tra PC đã bật Wake-on-LAN chưa.",
        @"net_test_button": @"Kiểm tra mạng",
        @"host_remove": @"Xóa PC",
        @"app_hidden": @"Đã ẩn",
        @"app_running": @"%@ đang chạy",
        @"app_launch": @"Vào game",
        @"app_resume": @"Tiếp tục chơi",
        @"app_resume_running": @"Tiếp tục ứng dụng đang chạy",
        @"app_quit": @"Thoát game",
        @"app_quit_and_start": @"Đóng ứng dụng đang chạy rồi vào game",
        @"app_quit_failed_title": @"Không thoát được",
        @"app_quit_failed_msg": @"Không thoát được ứng dụng. Nếu ứng dụng do thiết bị khác mở, hãy thoát từ thiết bị đó.",
        @"err_server": @"PC báo lỗi",
        @"err_host_unreachable": @"Không liên lạc được PC",
        @"err_cert_missing": @"Thiếu chứng chỉ của PC",
        @"err_cert_mismatch": @"Chứng chỉ của PC không khớp",
        @"err_cert_invalid": @"Chứng chỉ của PC không hợp lệ",
        @"err_bad_url": @"Địa chỉ yêu cầu không hợp lệ",
        @"pair_err_pin": @"Không tạo được mã PIN",
        @"pair_err_xml": @"PC trả lời thiếu thông tin",
        @"pair_err_client_cert": @"Không đọc được chứng chỉ hoặc khóa của thiết bị này",
        @"pair_err_init": @"Không bắt đầu ghép được",
        @"pair_err_crypto": @"Ghép thất bại do lỗi mã hóa",
        @"pair_err_invalid_resp": @"PC trả lời không hợp lệ",
        @"pair_err_no_resp": @"PC không trả lời",
        @"pair_err_session_running": @"Không ghép được khi PC còn phiên chơi trước đang chạy. Hãy thoát game đang chạy hoặc khởi động lại PC rồi ghép lại.",
        @"pair_err_declined": @"PC đã từ chối ghép.",
        @"pair_err_failed": @"Ghép thất bại",
        @"launch_err_connect": @"Không kết nối được PC",
        @"launch_err_not_paired": @"Thiết bị này chưa ghép với PC",
        @"launch_err_over_4k": @"Card đồ họa của PC không truyền được độ phân giải trên 4K.",
        @"launch_err_launch": @"Không mở được game",
        @"launch_err_resume": @"Không tiếp tục được game",

        // Màn Cài đặt (tên mục và lựa chọn trong storyboard)
        @"set_resolution": @"Độ phân giải",
        @"set_frame_rate": @"Tốc độ khung hình",
        @"set_bitrate": @"Tốc độ bit: %.1f Mbps",
        @"set_video_scaling": @"Co giãn hình",
        @"set_touch_mode": @"Kiểu chạm",
        @"set_onscreen_controls": @"Nút tay cầm ảo",
        @"set_optimize_games": @"Tối ưu cài đặt game",
        @"set_multi_controller": @"Nhiều tay cầm",
        @"set_swap_abxy": @"Đổi nút A/B và X/Y",
        @"set_audio_on_pc": @"Phát âm thanh trên PC",
        @"set_codec": @"Chuẩn nén ưu tiên",
        @"set_hdr": @"HDR (thử nghiệm)",
        @"set_frame_pacing": @"Ưu tiên khung hình",
        @"set_stats_overlay": @"Hiện thông số",
        @"set_hdr_unsupported": @"Thiết bị không hỗ trợ",
        @"set_res_safe_area": @"Vùng an toàn",
        @"set_res_full": @"Toàn màn",
        @"set_res_custom": @"Tùy chỉnh",
        @"set_scale_fit": @"Vừa",
        @"set_scale_fill": @"Phủ kín",
        @"set_scale_stretch": @"Kéo giãn",
        @"set_touchpad": @"Bàn di chuột",
        @"set_touchscreen": @"Cảm ứng",
        @"set_off": @"Tắt",
        @"set_auto": @"Tự động",
        @"set_simple": @"Đơn giản",
        @"set_full": @"Đầy đủ",
        @"set_single": @"Một",
        @"set_lowest_latency": @"Ít trễ nhất",
        @"set_smoothest_video": @"Mượt nhất",
        @"set_res_display": @"Độ phân giải PC/game: ",
        @"custom_res_enter": @"Nhập độ phân giải tùy chỉnh",
        @"custom_res_width": @"Chiều rộng",
        @"custom_res_height": @"Chiều cao",
    };
}

NSString *NineDText(NSString *key) {
    static NSDictionary<NSString *, NSString *> *english;
    static NSDictionary<NSString *, NSString *> *localized;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        english = NineDTextsEnglish();
        NSString *lang = [[NSLocale preferredLanguages] firstObject];
        localized = (lang != nil && [lang hasPrefix:@"vi"]) ? NineDTextsVietnamese() : english;
    });

    if (key == nil) {
        return @"";
    }
    // iPad wording first (in the device's language, then English), then the plain text
    NSString *padKey = NineDIsPad() ? [key stringByAppendingString:@"~ipad"] : nil;
    NSString *text = padKey != nil ? localized[padKey] : nil;
    if (text == nil) {
        text = localized[key];
    }
    if (text == nil && padKey != nil) {
        text = english[padKey];
    }
    if (text == nil) {
        text = english[key];
    }
    return text != nil ? text : key;
}

BOOL NineDIsPad(void) {
    static BOOL pad;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Read from the hardware model, not UIDevice (NineDText may run off the main thread)
        NSString *model = [NSProcessInfo processInfo].environment[@"SIMULATOR_MODEL_IDENTIFIER"];
        if (model.length == 0) {
            char machine[64] = {0};
            size_t length = sizeof(machine) - 1;
            if (sysctlbyname("hw.machine", machine, &length, NULL, 0) == 0) {
                model = [NSString stringWithUTF8String:machine];
            }
        }
        pad = [model hasPrefix:@"iPad"];
    });
    return pad;
}

@implementation NineDKeyDefaults

+ (NineDKeySpec *)keyWithId:(NSInteger)keyId labelKey:(NSString *)labelKey hint:(NSString *)hint vk:(int)vk
                       kind:(NineDKeyKind)kind group:(NSInteger)group
                       xPct:(CGFloat)xPct yPct:(CGFloat)yPct sPct:(CGFloat)sPct {
    NSString *label = labelKey.length > 0 ? NineDText(labelKey) : nil;
    return [[NineDKeySpec alloc] initWithId:keyId label:label hint:hint vk:vk kind:kind group:group
                                          x:xPct / 100.0 y:yPct / 100.0 size:sPct / 100.0 modBit:0];
}

+ (NineDKeySpec *)modWithId:(NSInteger)keyId labelKey:(NSString *)labelKey hint:(NSString *)hint vk:(int)vk
                     modBit:(uint8_t)modBit xPct:(CGFloat)xPct yPct:(CGFloat)yPct sPct:(CGFloat)sPct {
    NSString *label = labelKey.length > 0 ? NineDText(labelKey) : nil;
    return [[NineDKeySpec alloc] initWithId:keyId label:label hint:hint vk:vk kind:NineDKeyKindLatchMod
                                      group:NINED_GROUP_ALWAYS
                                          x:xPct / 100.0 y:yPct / 100.0 size:sPct / 100.0 modBit:modBit];
}

// Adds one menu row; rows that do not fit in "columns" keys wrap onto the next line.
// labelKeys use @"" for "no label" (the hint is drawn big).
+ (void)addRowTo:(NSMutableArray<NineDKeySpec *> *)list
          nextId:(NSInteger *)nextId
        nextLine:(NSInteger *)nextLine
       labelKeys:(NSArray<NSString *> *)labelKeys
             vks:(NSArray<NSNumber *> *)vks
           hints:(NSArray<NSString *> *)hints
          startX:(CGFloat)startX
            step:(CGFloat)step
         columns:(NSInteger)columns {
    NSUInteger count = labelKeys.count;
    for (NSUInteger i = 0; i < count; i++) {
        NSInteger index = (NSInteger)i;
        NSInteger line = *nextLine + index / columns;
        [list addObject:[self keyWithId:(*nextId)++
                               labelKey:labelKeys[i]
                                   hint:hints[i]
                                     vk:[vks[i] intValue]
                                   kind:NineDKeyKindTap
                                  group:NINED_GROUP_MENU
                                   xPct:startX + step * (CGFloat)(index % columns)
                                   yPct:1.0 + MENU_LINE_STEP * (CGFloat)line
                                   sPct:MENU_KEY_SIZE * 100.0]];
    }
    *nextLine += ((NSInteger)count + columns - 1) / columns;
}

+ (NSArray<NineDKeySpec *> *)createWithAspect:(CGFloat)aspect {
    return [self createWithAspect:aspect revision:NINED_LAYOUT_REVISION];
}

+ (NSDictionary<NSNumber *, NSArray<NSNumber *> *> *)legacyDefaultsWithAspect:(CGFloat)aspect {
    NSMutableDictionary<NSNumber *, NSArray<NSNumber *> *> *result = [NSMutableDictionary dictionary];
    for (NineDKeySpec *spec in [self createWithAspect:aspect revision:1]) {
        result[@(spec.keyId)] = @[@(spec.x), @(spec.y), @(spec.size)];
    }
    return result;
}

+ (NineDKeyCorner)cornerForKeyId:(NSInteger)keyId {
    if (keyId >= NINED_ID_ESC && keyId <= NINED_ID_ZOOM_OUT) {
        return NineDKeyCornerBottomLeft;
    }
    if ((keyId >= 110 && keyId <= 120) ||
        (keyId >= NINED_ID_OUTER_RING && keyId < NINED_ID_OUTER_RING + 5)) {
        return NineDKeyCornerBottomRight;
    }
    return NineDKeyCornerTopLeft;
}

// Revision 1 = the first layout (Near / Far right of the Camera pad, no Client key, edit
// key always at 24%) and 2 = the layout of 14/12 before the iPad fix: only used to
// recognise saved positions that were never moved
+ (NSArray<NineDKeySpec *> *)createWithAspect:(CGFloat)aspect revision:(NSInteger)revision {
    BOOL legacy = revision <= 1;
    NSMutableArray<NineDKeySpec *> *list = [NSMutableArray array];
    CGFloat a = aspect > 0 ? aspect : 16.0 / 9.0;

    // Width of an 8%-high key in % of the overlay width, and the column step
    // (design: 4.2%, widened so keys do not overlap on squarish screens)
    CGFloat keyW = MENU_KEY_SIZE * 100.0 / a;
    CGFloat step = MAX(4.2, keyW * 1.1);
    // Top line from the left: Client, exit, fill, keyboard, edit, menu
    // (design at 16:9: 4, 9, 14, 19, 24, 29%). On squarish screens (iPad) the steps are
    // wider, so the whole line moves right until the Client key starts at 1%.
    CGFloat topStep = MAX(5.0, step);
    CGFloat editX = EDIT_X;
    if (!legacy && EDIT_X - 4 * topStep < 1.0) {
        editX = 1.0 + 4 * topStep;
    }
    // Design: edit at 24%, menu at 29%, menu keys from 34%. Pushed right when the keys are wider.
    CGFloat menuToggleX = editX + MAX(5.0, step);
    CGFloat menuStartX = MAX(34.0, menuToggleX + step);
    // Columns that fit before the right-hand keys (B / Tab start at 92%)
    NSInteger columns = (NSInteger)floor((MENU_RIGHT_LIMIT - keyW - menuStartX) / step) + 1;
    if (columns < 1) {
        columns = 1;
    }

    // Always visible keys
    [list addObject:[self keyWithId:NINED_ID_EDIT labelKey:nil hint:@"✎" vk:0 kind:NineDKeyKindEditToggle group:NINED_GROUP_ALWAYS xPct:editX yPct:1 sPct:8]];
    [list addObject:[self keyWithId:NINED_ID_MENU labelKey:nil hint:@"☰" vk:0 kind:NineDKeyKindMenuToggle group:NINED_GROUP_ALWAYS xPct:menuToggleX yPct:1 sPct:8]];
    if (legacy) {
        // First layout: Close, Chat and the Camera pad down the left edge, Near / Far
        // right of the pad
        [list addObject:[self keyWithId:NINED_ID_ESC labelKey:@"nd_key_esc" hint:@"Esc" vk:NINED_VK_ESCAPE kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:1 yPct:16 sPct:10]];
        [list addObject:[self keyWithId:NINED_ID_CHAT labelKey:@"nd_key_chat" hint:@"Enter" vk:NINED_VK_RETURN kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:1 yPct:30 sPct:10]];
        [list addObject:[self keyWithId:NINED_ID_CAMERA labelKey:@"nd_key_camera" hint:@"" vk:0 kind:NineDKeyKindCameraStick group:NINED_GROUP_ALWAYS xPct:1 yPct:46 sPct:26]];
        [list addObject:[self keyWithId:NINED_ID_ZOOM_IN labelKey:@"nd_key_zoom_in" hint:@"Home" vk:NINED_VK_HOME kind:NineDKeyKindHold group:NINED_GROUP_ALWAYS xPct:14 yPct:46 sPct:8]];
        [list addObject:[self keyWithId:NINED_ID_ZOOM_OUT labelKey:@"nd_key_zoom_out" hint:@"End" vk:NINED_VK_END kind:NineDKeyKindHold group:NINED_GROUP_ALWAYS xPct:14 yPct:64 sPct:8]];
    }
    else {
        // Left column, top to bottom (user 14/12): Near, Far right above Close and Chat,
        // then the Camera pad. Starts under the top line (1..9%), 1-2.5% gaps, the pad
        // ends at 80%. Near / Far (user 26/12: 8%, before revision 5 9%) are centered on the
        // 10% keys: half the size difference is in % of the height, "/ a" makes it % of the width.
        CGFloat smallSize = revision >= 5 ? 8.0 : 9.0;
        CGFloat smallX = 1.0 + (10.0 - smallSize) / 2.0 / a;
        [list addObject:[self keyWithId:NINED_ID_ZOOM_IN labelKey:@"nd_key_zoom_in" hint:@"Home" vk:NINED_VK_HOME kind:NineDKeyKindHold group:NINED_GROUP_ALWAYS xPct:smallX yPct:11 sPct:smallSize]];
        [list addObject:[self keyWithId:NINED_ID_ZOOM_OUT labelKey:@"nd_key_zoom_out" hint:@"End" vk:NINED_VK_END kind:NineDKeyKindHold group:NINED_GROUP_ALWAYS xPct:smallX yPct:(revision >= 5 ? 20.5 : 21) sPct:smallSize]];
        [list addObject:[self keyWithId:NINED_ID_ESC labelKey:@"nd_key_esc" hint:@"Esc" vk:NINED_VK_ESCAPE kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:1 yPct:31 sPct:10]];
        [list addObject:[self keyWithId:NINED_ID_CHAT labelKey:@"nd_key_chat" hint:@"Enter" vk:NINED_VK_RETURN kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:1 yPct:42.5 sPct:10]];
        [list addObject:[self keyWithId:NINED_ID_CAMERA labelKey:@"nd_key_camera" hint:@"" vk:0 kind:NineDKeyKindCameraStick group:NINED_GROUP_ALWAYS xPct:1 yPct:54 sPct:26]];
    }
    // Right-hand keys. Their x is a % of the width but their size a % of the height, so on
    // squarish screens (iPad 4:3 .. 3:2) they pressed together and overlapped ("4" / "5",
    // "1" / Attack). From revision 3 their distance from the right edge is kept in units of
    // the height there (2 / a of the design distance); phones (a >= 1.7) are unchanged.
    CGFloat rs = (revision >= 3 && a < 1.7) ? 2.0 / a : 1.0;
    CGFloat (^rx)(CGFloat) = ^CGFloat(CGFloat x) {
        return 100.0 - (100.0 - x) * rs;
    };
    if (revision >= 4) {
        // Layout 4 (user 15/12): no Pick up key any more. Attack is the big key, 1..5 make a
        // ring close around it from lower left (1) over the top to upper right (5), 6..0 an
        // outer ring the same way; Ctrl / Alt stand left of 6 / 7. Distances are in units of
        // the height so the rings stay round on any screen shape. Tab and B keep their places.
        // Left edge (% of the width) of a key whose center is "right" heights from the right edge
        CGFloat (^cx)(CGFloat, CGFloat) = ^CGFloat(CGFloat right, CGFloat size) {
            return 100.0 - (right + size / 2.0) * 100.0 / a;
        };
        // Top edge (% of the height) of a key whose center is at "y" heights from the top
        CGFloat (^cy)(CGFloat, CGFloat) = ^CGFloat(CGFloat y, CGFloat size) {
            return (y - size / 2.0) * 100.0;
        };
        [list addObject:[self keyWithId:111 labelKey:@"nd_key_attack" hint:@"A" vk:0x41 kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS
                                   xPct:cx(ATTACK_RIGHT, ATTACK_SIZE) yPct:cy(ATTACK_Y, ATTACK_SIZE) sPct:ATTACK_SIZE * 100.0]];
        // One skill key on a ring around Attack ("deg" counter-clockwise from "right")
        void (^ringKey)(NSInteger, NSInteger, CGFloat, CGFloat) = ^(NSInteger keyId, NSInteger digit, CGFloat radius, CGFloat deg) {
            CGFloat rad = deg * M_PI / 180.0;
            CGFloat right = ATTACK_RIGHT - radius * cos(rad);
            CGFloat y = ATTACK_Y - radius * sin(rad);
            [list addObject:[self keyWithId:keyId labelKey:nil hint:[NSString stringWithFormat:@"%ld", (long)digit]
                                         vk:0x30 + (int)digit kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS
                                       xPct:cx(right, SKILL_SIZE) yPct:cy(y, SKILL_SIZE) sPct:SKILL_SIZE * 100.0]];
        };
        for (NSInteger i = 0; i < 5; i++) {
            // Inner ring: keys 1..5
            ringKey(112 + i, i + 1, INNER_RADIUS, INNER_FIRST_DEG - INNER_STEP_DEG * (CGFloat)i);
        }
        for (NSInteger i = 0; i < 5; i++) {
            // Outer ring: keys 6, 7, 8, 9, 0
            ringKey(NINED_ID_OUTER_RING + i, (i + 6) % 10, OUTER_RADIUS, OUTER_FIRST_DEG - OUTER_STEP_DEG * (CGFloat)i);
        }
        CGFloat y6 = ATTACK_Y - OUTER_RADIUS * sin(OUTER_FIRST_DEG * M_PI / 180.0);
        CGFloat y7 = ATTACK_Y - OUTER_RADIUS * sin((OUTER_FIRST_DEG - OUTER_STEP_DEG) * M_PI / 180.0);
        [list addObject:[self keyWithId:117 labelKey:@"nd_key_pk_mode" hint:@"Tab" vk:NINED_VK_TAB kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:rx(92) yPct:34 sPct:10]];
        [list addObject:[self modWithId:118 labelKey:nil hint:@"Ctrl" vk:NINED_VK_LCONTROL modBit:MODIFIER_CTRL
                                   xPct:cx(MOD_RIGHT, MOD_SIZE) yPct:cy(y6, MOD_SIZE) sPct:MOD_SIZE * 100.0]];
        [list addObject:[self modWithId:119 labelKey:@"nd_key_qinggong" hint:@"Alt" vk:NINED_VK_LMENU modBit:MODIFIER_ALT
                                   xPct:cx(MOD_RIGHT, MOD_SIZE) yPct:cy(y7, MOD_SIZE) sPct:MOD_SIZE * 100.0]];
    }
    else {
        [list addObject:[self keyWithId:110 labelKey:@"nd_key_pickup" hint:@"Space" vk:NINED_VK_SPACE kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:rx(88) yPct:72 sPct:16]];
        [list addObject:[self keyWithId:111 labelKey:@"nd_key_attack" hint:@"A" vk:0x41 kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:rx(80) yPct:82 sPct:13]];
        [list addObject:[self keyWithId:112 labelKey:nil hint:@"1" vk:0x31 kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:rx(73) yPct:84 sPct:11]];
        [list addObject:[self keyWithId:113 labelKey:nil hint:@"2" vk:0x32 kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:rx(73) yPct:68 sPct:11]];
        [list addObject:[self keyWithId:114 labelKey:nil hint:@"3" vk:0x33 kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:rx(79) yPct:60 sPct:11]];
        [list addObject:[self keyWithId:115 labelKey:nil hint:@"4" vk:0x34 kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:rx(86) yPct:52 sPct:11]];
        [list addObject:[self keyWithId:116 labelKey:nil hint:@"5" vk:0x35 kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:rx(92) yPct:52 sPct:11]];
        [list addObject:[self keyWithId:117 labelKey:@"nd_key_pk_mode" hint:@"Tab" vk:NINED_VK_TAB kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:rx(92) yPct:34 sPct:10]];
        [list addObject:[self modWithId:118 labelKey:nil hint:@"Ctrl" vk:NINED_VK_LCONTROL modBit:MODIFIER_CTRL xPct:rx(66) yPct:88 sPct:9]];
        [list addObject:[self modWithId:119 labelKey:@"nd_key_qinggong" hint:@"Alt" vk:NINED_VK_LMENU modBit:MODIFIER_ALT xPct:rx(66) yPct:74 sPct:9]];
    }
    [list addObject:[self keyWithId:120 labelKey:@"nd_key_auto" hint:@"B" vk:0x42 kind:NineDKeyKindTap group:NINED_GROUP_ALWAYS xPct:rx(92) yPct:18 sPct:10]];

    // Keyboard / fill / quit / Client, left of the edit key on the top line
    // (19%, 14%, 9%, 4% at 16:9)
    [list addObject:[self keyWithId:NINED_ID_KEYBOARD labelKey:@"nd_key_keyboard" hint:@"⌨" vk:0 kind:NineDKeyKindKeyboardToggle group:NINED_GROUP_ALWAYS xPct:editX - topStep yPct:1 sPct:8]];
    [list addObject:[self keyWithId:NINED_ID_FILL labelKey:@"nd_key_fill" hint:@"⛶" vk:0 kind:NineDKeyKindFillToggle group:NINED_GROUP_ALWAYS xPct:editX - 2 * topStep yPct:1 sPct:8]];
    [list addObject:[self keyWithId:NINED_ID_EXIT labelKey:@"nd_key_exit" hint:@"⏻" vk:0 kind:NineDKeyKindQuit group:NINED_GROUP_ALWAYS xPct:editX - 3 * topStep yPct:1 sPct:8]];
    if (!legacy) {
        // "Switch / open client" (F24 to the launcher), next to the other system keys
        [list addObject:[self keyWithId:NINED_ID_SWITCH labelKey:@"nd_key_switch" hint:@"⧉" vk:0 kind:NineDKeyKindClientSwitch group:NINED_GROUP_ALWAYS xPct:editX - 4 * topStep yPct:1 sPct:8]];
    }

    // Menu keys (group 1), x = menuStartX + i * step
    NSArray<NSString *> *row1Labels = @[@"nd_key_bag", @"nd_key_character", @"nd_key_skills", @"nd_key_mastery",
                                        @"nd_key_quests", @"nd_key_life_skill", @"nd_key_minimap", @"nd_key_map",
                                        @"", @"nd_key_events"];
    NSArray<NSNumber *> *row1Vks = @[@(0x49), @(0x43), @(0x53), @(0x44), @(0x51), @(0x4C), @(0x4D), @(0x4E), @(NINED_VK_F11), @(0x48)];
    NSArray<NSString *> *row1Hints = @[@"I", @"C", @"S", @"D", @"Q", @"L", @"M", @"N", @"F11", @"H"];

    NSArray<NSString *> *row2Labels = @[@"nd_key_auto_set", @"nd_key_auto_run", @"nd_key_auto_config", @"nd_key_meditate",
                                        @"nd_key_swap_weapon", @"nd_key_teleport", @"nd_key_buff", @"nd_key_community",
                                        @"nd_key_hide_ui", @"nd_key_quit_game"];
    NSArray<NSNumber *> *row2Vks = @[@(0x4B), @(NINED_VK_OEM_6), @(0x4A), @(0x50), @(0x57), @(0x45), @(0x54), @(0x56), @(NINED_VK_F5), @(NINED_VK_F12)];
    NSArray<NSString *> *row2Hints = @[@"K", @"]", @"J", @"P", @"W", @"E", @"T", @"V", @"F5", @"F12"];

    // Row 3: before layout 4 it had 6, 7, 8, 9, 0 (ids 150..154). From layout 4 those are
    // on the outer ring, so only ` and F2 are left (ids 155, 156 as before); the shorter
    // menu also keeps its last line clear of the rings on squarish screens.
    NSArray<NSString *> *row3Labels = @[@"", @"", @"", @"", @"", @"nd_key_bar_swap", @""];
    NSArray<NSNumber *> *row3Vks = @[@(0x36), @(0x37), @(0x38), @(0x39), @(0x30), @(NINED_VK_OEM_3), @(NINED_VK_F2)];
    NSArray<NSString *> *row3Hints = @[@"6", @"7", @"8", @"9", @"0", @"`", @"F2"];
    if (revision >= 4) {
        row3Labels = @[@"nd_key_bar_swap", @""];
        row3Vks = @[@(NINED_VK_OEM_3), @(NINED_VK_F2)];
        row3Hints = @[@"`", @"F2"];
    }

    // Ids stay 130.. in the same order whatever the wrapping (saved positions use them)
    NSInteger nextId = 130;
    NSInteger nextLine = 0;
    [self addRowTo:list nextId:&nextId nextLine:&nextLine labelKeys:row1Labels vks:row1Vks hints:row1Hints
            startX:menuStartX step:step columns:columns];
    [self addRowTo:list nextId:&nextId nextLine:&nextLine labelKeys:row2Labels vks:row2Vks hints:row2Hints
            startX:menuStartX step:step columns:columns];
    if (revision >= 4) {
        nextId = NINED_ID_MENU_ROW3_KEEP;
    }
    [self addRowTo:list nextId:&nextId nextLine:&nextLine labelKeys:row3Labels vks:row3Vks hints:row3Hints
            startX:menuStartX step:step columns:columns];

    return list;
}

@end

#endif
