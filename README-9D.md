# 9D Mobile cho iPhone / iPad (iOS)

*(English below)*

9D Mobile là bản sửa của **Moonlight iOS** để chơi **Cửu Long Tranh Bá** (9D) trên iPhone/iPad:
PC chạy game và Sunshine, điện thoại nhận hình và gửi thao tác qua mạng LAN.
Từ bản 1.2.0, tên app hiện trên điện thoại là **9D Remote** (mã nguồn, bundle id và tên ghép "9DMobile" giữ nguyên).

- Mã gốc: <https://github.com/moonlight-stream/moonlight-ios>
- Giấy phép: **GNU GPL v3** (xem `LICENSE.txt`). Bản sửa này cũng theo GPL v3: ai nhận app thì có quyền nhận mã nguồn.

## Khác gì so với Moonlight

| Tính năng | Ghi chú |
|---|---|
| Tên app "9D Remote" (trước là "9D Mobile"), bundle id `9D.online.mobile`, bản 1.3.0 | chỉ app iOS; không phát hành bản tvOS |
| Chỉ dùng cho game 9D | xem mục **Khóa chỉ dùng cho 9D** bên dưới |
| Nút phím 9D trên màn hình | kéo thả, đổi cỡ, ẩn/hiện trong Cài đặt |
| Ghép bằng mã QR (`ninedm://pair?...` hoặc `9dm://pair?...`) | nút **Quét QR** ở màn danh sách PC (nhận cả 2 kiểu). App Camera chỉ mở được app với `ninedm://` (Apple bắt tên scheme bắt đầu bằng chữ cái). Khi ghép bằng QR/link app xưng tên "9DMobile" (launcher tự trả lời tên này) |
| Chơi khác mạng (chỉ qua Tailscale) | cài Tailscale trên PC và điện thoại (cùng một tài khoản), quét QR một lần ở nhà. Nếu QR có địa chỉ Tailscale của PC (100.64.x.x–100.127.x.x) thì app lưu nó làm địa chỉ ngoài (external address) của PC; PC đã quen thì quét lại là cập nhật. App vẫn thử địa chỉ LAN trước, sau đó mới tới địa chỉ Tailscale, nên ra ngoài (4G) bật Tailscale là PC vẫn hiện online. Địa chỉ Tailscale đã lưu không bị ExternalIP/STUN ghi đè. PC trả lời qua Tailscale (LocalIP = 100.x) cũng không đè địa chỉ LAN đã lưu, nên về nhà vẫn chơi qua LAN. Không dùng UPnP, IP công khai, STUN hay relay; không đổi Core Data |
| **Chơi ngoài nhà** (từ 1.3.0) | Tailscale nằm sẵn trong app (module Go `ninelink/`, xem `ninelink/README.md`): điện thoại không cần cài app Tailscale, PC vẫn chạy app Tailscale chính thức. Mặc định **tắt**: chưa bật thì không khởi động node, không gửi gì tới Tailscale. Mở ở Cài đặt, ở thanh trên của danh sách PC, hoặc giữ tay vào PC. Bật, đăng nhập cùng tài khoản, chọn PC (app tự chọn PC đã ghép với app, nhận ra theo địa chỉ Tailscale đã lưu rồi tới tên PC; không có thì tự chọn PC Windows duy nhất của tài khoản; các trường hợp khác thì người chơi chọn; đóng màn hình khi chưa có PC thì app hỏi lại); app nhớ PC theo mã node của Tailscale và tự nối lại mỗi lần mở app. LAN luôn được thử trước. Không ghép PC qua đường này. Có nút tắt và đăng xuất (xóa luôn dữ liệu Tailscale trên máy). Tailscale là dịch vụ riêng của Tailscale Inc., không liên kết với 9D Remote |
| Chạm để click | mặc định chạm đúng chỗ ngón tay (chạm tuyệt đối), tắt tay cầm ảo; đổi lại được trong Cài đặt |
| Vào thẳng game | mở app từ biểu tượng → tự vào Cửu Long Tranh Bá trên PC quen |
| Chọn khung game trước mỗi lần mở game | theo `9D-build\tools\launcher\MOBILE-FRAME.md`: **Vừa màn điện thoại** (như cũ: 1080p nếu màn ≥ 1920 điểm ảnh, không thì 720p, 60 FPS, cắt viền cho đầy màn, nút ⛶ bật/tắt) hoặc khung đúng 1024×768 … 1920×1080 (stream đúng cỡ đó, gcmap bit 31, hình hiện trọn, có viền đen, không cắt). Nhớ lựa chọn cuối cho từng PC (dấu ✓). Vào lại game đang chạy thì không hỏi, dùng khung đã mở; không biết khung thì stream 16:9 hiện trọn |
| Bảng chữ trên bàn phím | mở bàn phím thì ẩn nút 9D (cả Camera), hiện dải chữ đã gõ ngay trên bàn phím; Enter / đóng bàn phím là xoá. Chỉ để xem, phím vẫn gửi như cũ |
| Nút Kết thúc / vuốt từ mép trái | menu "9D Remote": Thoát game (đóng trên PC) / Tạm rời / Đổi / mở thêm client (F24, chỉ khi đã kết nối) / Huỷ |

Các công tắc nằm cuối trang **Cài đặt** (bánh răng). Cài đặt không còn mục Độ phân giải, Tốc độ khung hình và Bitrate:
khung game chọn trước mỗi lần mở đã quyết định cả ba.

## Khóa chỉ dùng cho 9D

App iOS chỉ dùng được cho Cửu Long Tranh Bá, không dùng làm Moonlight thường được:

- **Chỉ một ứng dụng**: lưới ứng dụng chỉ hiện mục Sunshine tên "Cửu Long Tranh Bá". Đã bỏ "Xem tất cả ứng dụng",
  "Ẩn/Hiện ứng dụng" và công tắc "Chỉ hiện Cửu Long Tranh Bá" trong Cài đặt (luôn bật). Không còn chuyện PC không có mục 9D
  thì hiện hết ứng dụng: lấy xong danh sách ứng dụng mà PC không có mục 9D thì app báo lỗi (Anh/Việt) và quay về danh sách PC.
- **Tiếp tục / thoát rồi mở**: chỉ "Tiếp tục" được game 9D; ứng dụng khác đang chạy trên PC chỉ có thể "Quit Running App and Start"
  (đóng nó rồi mở game 9D).
- **Kiểm tra cuối**: ngay trước khi mở hoặc tiếp tục, app hỏi lại PC danh sách ứng dụng mới nhất: mã ứng dụng (app id) phải là
  mục tên Cửu Long Tranh Bá; nếu PC đang chạy một ứng dụng (tiếp tục) thì ứng dụng đó cũng phải là game 9D. Mọi đường
  (chạm, giữ, vào thẳng game, phím tắt biểu tượng, link) đều qua bước này. Thêm một chốt chặn cuối khi tạo yêu cầu launch/resume.
- **Chỉ PC ghép bằng QR**: bỏ "Thêm PC bằng địa chỉ IP" (ô dấu +) và tắt tự dò PC trong mạng LAN (mDNS). PC đã lưu vẫn được
  hỏi trạng thái như cũ. Ghép chỉ bằng mã PIN có sẵn trong QR của launcher 9D; bấm vào PC chưa ghép mà không có QR thì app nhắc
  mở launcher 9D → "Chơi trên điện thoại" → **Quét QR**. Nếu PC đổi địa chỉ IP thì quét lại QR (app tự cập nhật địa chỉ).
- PC đã ghép từ trước vẫn dùng bình thường nếu có mục Cửu Long Tranh Bá.
- Launcher 9D (phía PC) chỉ để lại một ứng dụng 9D trong Sunshine (xóa "Desktop" và "Steam Big Picture"); phần này nằm ở launcher,
  không nằm trong repo này.
- Bản tvOS ("Moonlight TV") không có khóa này và không được build/phát hành.

## Tự build (máy Mac)

Cần máy Mac có **Xcode 27** trở lên (mã dùng SDK iOS 27.1).

```bash
git clone --recursive <repo của bạn> moonlight-ios
cd moonlight-ios
git checkout release-1.3      # bản 1.3.0; nhánh 9d-mobile là bản 1.2.0 trở về trước
python3 setup-deps.py          # tải thư viện dựng sẵn (FFmpeg, opus, expat)
open Moonlight.xcodeproj       # chọn scheme "Moonlight", chọn iPhone, bấm Run
```

Chạy thử trên iPhone thật: trong Xcode chọn target **Moonlight** → *Signing & Capabilities* → chọn Team của bạn.

## Đưa lên TestFlight bằng GitHub Actions (cho người mới)

File `.github/workflows/9d-ios.yml`:

- **Mỗi lần push**: build thử cho Simulator iOS (không cần chứng chỉ). Không build tvOS (không phát hành bản tvOS).
  Push mới hủy lần build push cũ của cùng nhánh.
- **Actions → 9D iOS → Run workflow**: build bản Release, ký, tải lên TestFlight. Lần chạy tay không bao giờ bị hủy
  bởi push; chạy tay lần 2 thì chờ lần 1 xong. Chỉ chạy khi đã có đủ 7 secret dưới đây (thiếu thì bỏ qua và báo cảnh báo).
- File `.ipa` đã ký **không** được lưu vào *Artifacts* (repo công khai thì ai cũng tải được). Khi lỗi chỉ lưu log 7 ngày;
  Team ID và tên chủ chứng chỉ trong log đã được che.

Cần tài khoản **Apple Developer Program** (99 USD/năm). Làm lần lượt:

### 1. Lấy Team ID
<https://developer.apple.com/account> → *Membership details* → **Team ID** (10 ký tự). Đây là secret `APPLE_TEAM_ID`.

### 2. Tạo App ID
*Certificates, Identifiers & Profiles* → **Identifiers** → **+** → *App IDs* → *App* →
Bundle ID kiểu **Explicit** = `9D.online.mobile`, mô tả "9D Mobile". Không cần bật thêm Capability nào.

### 3. Tạo chứng chỉ Apple Distribution (file .p12)
Trên Mac:
1. Mở **Keychain Access** → menu *Keychain Access → Certificate Assistant → Request a Certificate From a Certificate Authority…* →
   điền email, chọn *Saved to disk* → được file `.certSigningRequest`.
2. Trang Apple → **Certificates** → **+** → **Apple Distribution** → tải file trên lên → tải về file `.cer` → bấm đúp để thêm vào Keychain.
3. Trong Keychain Access (mục *My Certificates*), chuột phải chứng chỉ "Apple Distribution: …" → **Export** → định dạng `.p12` → đặt mật khẩu.
   Mật khẩu này là secret `IOS_DIST_CERT_PASSWORD`.
4. Đổi file sang base64 (một dòng): `base64 -i chungchi.p12 | pbcopy` → dán vào secret `IOS_DIST_CERT_P12_BASE64`.

### 4. Tạo Provisioning Profile (App Store)
**Profiles** → **+** → *Distribution* → **App Store Connect** → chọn App ID `9D.online.mobile` →
chọn chứng chỉ ở bước 3 → đặt tên (vd. "9D Mobile App Store") → tải file `.mobileprovision`.
`base64 -i 9D_Mobile_App_Store.mobileprovision | pbcopy` → secret `IOS_PROFILE_BASE64`.

### 5. Tạo app trên App Store Connect
<https://appstoreconnect.apple.com> → **Apps** → **+** → *New App* → iOS, tên "9D Remote"
(nếu đã tạo với tên "9D Mobile" thì đổi ở *App Information*), Bundle ID `9D.online.mobile`, SKU tùy ý (vd. `9dmobile`).

### 6. Tạo API key App Store Connect
App Store Connect → **Users and Access** → **Integrations** → **App Store Connect API** → **Team Keys** → **+** →
tên "GitHub", quyền **App Manager** → tải file `AuthKey_XXXXXXXXXX.p8` (**chỉ tải được 1 lần**, cất kỹ).
- **Key ID** (cột Key ID) → secret `ASC_KEY_ID`
- **Issuer ID** (dòng trên bảng) → secret `ASC_ISSUER_ID`
- `base64 -i AuthKey_XXXXXXXXXX.p8 | pbcopy` → secret `ASC_KEY_P8_BASE64`

### 7. Thêm secret vào GitHub
Repo trên GitHub → **Settings** → **Secrets and variables** → **Actions** → **New repository secret**, thêm đủ 7 cái:

| Secret | Lấy ở |
|---|---|
| `APPLE_TEAM_ID` | bước 1 |
| `IOS_DIST_CERT_P12_BASE64` | bước 3 |
| `IOS_DIST_CERT_PASSWORD` | bước 3 |
| `IOS_PROFILE_BASE64` | bước 4 |
| `ASC_KEY_ID` | bước 6 |
| `ASC_ISSUER_ID` | bước 6 |
| `ASC_KEY_P8_BASE64` | bước 6 |

Không bao giờ commit các file `.p12`, `.p8`, `.mobileprovision` vào repo.

### 8. Chạy
**Actions** → **9D iOS** → **Run workflow**. Ô *Build number* để trống = số lần chạy + 1 (mỗi lần tải lên TestFlight phải lớn hơn lần trước).
Khoảng 10–30 phút sau bản build hiện trong App Store Connect → **TestFlight**; thêm người thử ở đó.
App **không** khai `ITSAppUsesNonExemptEncryption` nữa (từ 1.3.0 app có thêm WireGuard/TLS của Tailscale): App Store Connect sẽ hỏi về mã hóa cho từng bản build, chủ app tự trả lời.

### Máy build (runner)
Mặc định dùng runner `macos-26` của GitHub và tự chọn Xcode 27 nếu có (không có thì bước "Select Xcode 27" báo cảnh báo).
Nếu ảnh `macos-26` chưa có Xcode 27, vào **Settings → Secrets and variables → Actions → Variables** tạo biến
`IOS_RUNNER` = nhãn runner khác (vd. `macos-27` khi GitHub có, hoặc máy Mac tự host có Xcode 27).

## Giấy phép GPL v3 và App Store / TestFlight (đọc trước khi phát hành)

- Moonlight là GPL v3. Điều khoản của App Store (giới hạn số máy cài, DRM, điều khoản sử dụng của Apple) bị nhiều người,
  trong đó có FSF, coi là **mâu thuẫn với GPL**: GPL cấm áp thêm hạn chế lên người nhận bản sao. Vì vậy phát hành bản sửa
  của mã GPL lên App Store **mà không có phép của chủ bản quyền** là có rủi ro: chủ bản quyền có thể yêu cầu Apple gỡ app.
- Bản Moonlight trên App Store do chính nhóm Moonlight (chủ bản quyền) đưa lên, nên họ không vướng chuyện này; bản fork thì có.
- Khuyến nghị:
  1. Trước mắt chỉ dùng **TestFlight thử nội bộ** (internal testing, người trong team App Store Connect), không mở công khai.
  2. Trước khi đưa lên App Store hoặc mở TestFlight công khai (public link), **xin phép nhóm Moonlight**
     (<https://github.com/moonlight-stream>) bằng văn bản.
  3. Dù phát hành kiểu nào, luôn công khai mã nguồn của đúng bản đã phát (repo này: nhánh `release-1.3` cho bản 1.3.0, `9d-mobile` cho các bản cũ hơn) kèm giấy phép GPL v3.
- Đây là ghi chú để cân nhắc, không phải tư vấn pháp lý.

---

# 9D Mobile for iPhone / iPad (iOS)

9D Mobile is a modified **Moonlight iOS** for playing **Cửu Long Tranh Bá** (Nine Dragons) on iPhone/iPad:
the PC runs the game and Sunshine, the phone shows the video and sends input over the LAN.
Since 1.2.0 the app is shown on the phone as **9D Remote** (source, bundle id and the "9DMobile" pairing name are unchanged).

- Upstream: <https://github.com/moonlight-stream/moonlight-ios>
- License: **GNU GPL v3** (see `LICENSE.txt`). These changes are GPL v3 as well; whoever receives the app may get the source.

## What is different from Moonlight

- App name "9D Remote" (was "9D Mobile"), bundle id `9D.online.mobile`, version 1.3.0, iOS app only (no tvOS release).
- Works only for the 9D game: see **9D-only lock** below.
- On-screen 9D keys (move, resize, show/hide in Settings).
- QR pairing (`ninedm://pair?...` or `9dm://pair?...`): **Scan QR** button on the PC list (both forms). The Camera app
  can open the app only for `ninedm://` (Apple requires a scheme that starts with a letter). With a QR/link PIN the app
  names itself "9DMobile" (the launcher answers that name by itself).
- **Play away from home** (since 1.3.0): Tailscale is built into the app (Go module `ninelink/`, see `ninelink/README.md`), so
  the phone needs no Tailscale app; the PC runs the official one. **Off by default**: until it is turned on no node is
  started and nothing is sent to Tailscale. Open it from Settings, the navigation bar of the PC list or a PC's long-press
  menu: turn it on, log in with the same account, choose the PC (the one PC that is paired with the app is chosen by itself,
  known by its saved Tailscale address, else by its name; if none is, the only Windows PC of the account; otherwise the
  player chooses; closing the screen without a PC asks first). The app remembers the PC by its Tailscale node id and
  connects again at every launch. Only Windows PCs are listed, and the screen says "Ready" only after a paired PC has
  answered through the connection. LAN addresses are always tried first and a PC is never paired this way. There is an off
  switch and a log out that also deletes the Tailscale data on the device. Tailscale is a separate service by
  Tailscale Inc.; 9D Remote is not affiliated with it.
- With the official Tailscale app on the phone instead: install Tailscale on the PC and the phone (same account) and scan the QR once at
  home. When the QR code has the PC's Tailscale address (100.64/10), the app stores it as the PC's external address
  (re-scanning a known PC updates it). LAN addresses are still polled first and the Tailscale address after them, so on
  4G with Tailscale on the PC still shows online. A stored Tailscale address is never replaced by ExternalIP or STUN.
  A reply over Tailscale (LocalIP = 100.x) never replaces the stored LAN (local) address, so back home the LAN is used.
  No UPnP, public IP, STUN or relay; no Core Data model change.
- Touch: by default a tap clicks where the finger is (absolute touch) and the on-screen gamepad is off; both can be changed in Settings.
- Auto start: opening the app from its icon starts Cửu Long Tranh Bá on the usual PC.
- Game frame chosen before every fresh launch (`9D-build\tools\launcher\MOBILE-FRAME.md`): **Fit the phone screen** (as before:
  1080p when the screen has ≥ 1920 pixels on its long side, else 720p, 60 FPS, cropped to fill, ⛶ key toggles) or an exact
  frame 1024×768 … 1920×1080 (stream of exactly that size, gcmap bit 31, shown whole with black bars, never cropped).
  The last choice per PC is remembered (✓). Resuming a running session does not ask: it reuses the launch frame, or a
  16:9 stream shown whole when the frame is unknown. The PC's fresh state decides, not the cached one: a frame
  picked while the game in fact runs already keeps the session's frame (shown whole unless both are "fit"); a
  resume that finds the game closed launches nothing and goes back to the picker ("The game is no longer running…").
  Launch / resume / Quit game update the cached running app of the PC list right away.
- Typing bar: while the on-screen keyboard is open the 9D keys (Camera pad too) are hidden and a bar right above the
  keyboard shows what was typed; cleared on Enter or when the keyboard closes. Display only: keys are sent as before.
  The row under it has only a Done button, which closes the keyboard (since 1.3.0).
- Exit key / left-edge swipe: "9D Remote" menu: Quit game (close it on the PC) / Leave for now / Switch / open client
  (F24, only once connected) / Cancel.

The switches are at the bottom of **Settings** (gear button). Resolution, Frame Rate and Bitrate are not in Settings any
more: the game frame chosen before a launch sets all three.

## 9D-only lock

The iOS app works only for Cửu Long Tranh Bá; it cannot be used as a general Moonlight client:

- **One app only**: the app grid shows only the Sunshine entry named "Cửu Long Tranh Bá". "View All Apps", "Hide/Show App"
  and the Settings switch "Show only Cửu Long Tranh Bá" are gone (always on). There is no fallback to all apps any more: when
  the fetched app list has no 9D entry, the app shows a message (English/Vietnamese) and goes back to the PC list.
- **Resume / quit and start**: only the 9D game can be resumed; another app running on the PC can only be quit with
  "Quit Running App and Start" (then the 9D game starts).
- **Final check**: right before a launch or resume the app asks the PC for a fresh app list: the app id must be the entry
  named Cửu Long Tranh Bá, and for a resume the PC's current game must be the 9D game too. Every path (tap, long press,
  auto start, home screen shortcut, link) goes through it. The launch/resume request itself has one more backstop.
- **QR-paired PCs only**: no "Add PC by IP address" (+ tile) and no LAN auto-discovery (mDNS). Saved PCs are still polled.
  Pairing works only with the PIN preset in the 9D launcher's QR code; tapping an unpaired PC without a QR shows a short
  message: open the 9D launcher → "Play on your phone" → **Scan QR**. If the PC's IP address changes, scan the QR again (the app
  updates the address).
- PCs paired before keep working if they have the Cửu Long Tranh Bá entry.
- The 9D launcher (PC side) keeps only the 9D app in Sunshine (deletes "Desktop" and "Steam Big Picture"); that part lives in
  the launcher, not in this repository.
- The tvOS target ("Moonlight TV") has no lock and is neither built by CI nor released.

## Building (Mac)

Needs a Mac with **Xcode 27** or newer (the code uses the iOS 27.1 SDK).

```bash
git clone --recursive <your repo> moonlight-ios
cd moonlight-ios
git checkout release-1.3      # 1.3.0; the branch 9d-mobile is 1.2.0 and older
python3 setup-deps.py          # prebuilt FFmpeg, opus, expat
open Moonlight.xcodeproj       # scheme "Moonlight", pick an iPhone, Run
```

On a real iPhone: target **Moonlight** → *Signing & Capabilities* → pick your Team.

## TestFlight with GitHub Actions (beginner steps)

`.github/workflows/9d-ios.yml`:

- **Every push**: unsigned iOS Simulator build. No tvOS build (tvOS is never released). A new push cancels the older push
  run of the same branch.
- **Actions → 9D iOS → Run workflow**: Release archive, signing, TestFlight upload. Manual runs are never cancelled by a
  push; a second manual run waits for the first. Runs only when all 7 secrets below exist (otherwise skipped with a warning).
- The signed `.ipa` is **not** kept under *Artifacts* (anyone can download artifacts of a public repo). On failure only the
  logs are kept (7 days), with the team ID and the certificate owner's name hidden.

You need an **Apple Developer Program** membership (99 USD/year).

1. **Team ID**: <https://developer.apple.com/account> → *Membership details* → Team ID → secret `APPLE_TEAM_ID`.
2. **App ID**: *Certificates, Identifiers & Profiles* → Identifiers → + → App IDs → App → Explicit bundle id
   `9D.online.mobile`. No extra capabilities.
3. **Apple Distribution certificate (.p12)**: Keychain Access → Certificate Assistant → *Request a Certificate From a
   Certificate Authority* (saved to disk) → developer site → Certificates → + → **Apple Distribution** → upload the
   request → download the `.cer` and double-click it → in Keychain Access export the "Apple Distribution: …" certificate as
   `.p12` with a password (secret `IOS_DIST_CERT_PASSWORD`) → `base64 -i cert.p12 | pbcopy` → secret `IOS_DIST_CERT_P12_BASE64`.
4. **Provisioning profile**: Profiles → + → Distribution → **App Store Connect** → App ID `9D.online.mobile` →
   the certificate from step 3 → download → `base64 -i profile.mobileprovision | pbcopy` → secret `IOS_PROFILE_BASE64`.
5. **App record**: <https://appstoreconnect.apple.com> → Apps → + → New App → iOS, name "9D Remote"
   (if it was created as "9D Mobile", rename it under *App Information*), bundle id `9D.online.mobile`, any SKU.
6. **App Store Connect API key**: Users and Access → Integrations → App Store Connect API → Team Keys → + →
   role **App Manager** → download `AuthKey_XXXXXXXXXX.p8` (only once!) → Key ID → secret `ASC_KEY_ID`, Issuer ID →
   secret `ASC_ISSUER_ID`, `base64 -i AuthKey_XXXXXXXXXX.p8 | pbcopy` → secret `ASC_KEY_P8_BASE64`.
7. **GitHub secrets**: repo → Settings → Secrets and variables → Actions → New repository secret (all 7 above).
   Never commit `.p12`, `.p8` or `.mobileprovision` files.
8. **Run**: Actions → 9D iOS → Run workflow. Empty *Build number* = run number + 1 (must grow for every upload).
   The build shows up in App Store Connect → TestFlight after 10–30 minutes.

**Runner**: GitHub's `macos-26` image by default, picking Xcode 27 when installed (a warning is printed otherwise). If it
has no Xcode 27 yet, create the repository variable `IOS_RUNNER` (Settings → Secrets and variables → Actions → Variables)
with another runner label, for example `macos-27` once GitHub offers it, or a self-hosted Mac with Xcode 27.

## GPL v3 and the App Store / TestFlight (read before any release)

- Moonlight is GPL v3. Many, including the FSF, consider the App Store terms (device limits, DRM, Apple's usage rules)
  **incompatible with the GPL**, which forbids adding restrictions for recipients. Shipping a modified GPL app on the
  App Store **without the copyright holders' permission** is therefore a risk: they can ask Apple to remove the app.
- The official Moonlight app is published by the Moonlight team (the copyright holders), so this does not affect them;
  it does affect a fork.
- Recommendation:
  1. For now use **TestFlight internal testing** only (members of the App Store Connect team), no public link.
  2. Before an App Store release or a public TestFlight link, **ask the Moonlight maintainers**
     (<https://github.com/moonlight-stream>) for written permission.
  3. Whatever the channel, always publish the exact source of what was shipped (this repo, branch `release-1.3` for 1.3.0, `9d-mobile` for older versions) with the GPL v3.
- This is a note for planning, not legal advice.
