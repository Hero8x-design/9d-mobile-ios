# 9D Mobile cho iPhone / iPad (iOS)

*(English below)*

9D Mobile là bản sửa của **Moonlight iOS** để chơi **Cửu Long Tranh Bá** (9D) trên iPhone/iPad:
PC chạy game và Sunshine, điện thoại nhận hình và gửi thao tác qua mạng LAN.

- Mã gốc: <https://github.com/moonlight-stream/moonlight-ios>
- Giấy phép: **GNU GPL v3** (xem `LICENSE.txt`). Bản sửa này cũng theo GPL v3: ai nhận app thì có quyền nhận mã nguồn.

## Khác gì so với Moonlight

| Tính năng | Ghi chú |
|---|---|
| Tên app "9D Mobile", bundle id `online.ninedragons.mobile`, bản 1.1.0 (build 2) | chỉ app iOS; bản tvOS giữ nguyên |
| Nút phím 9D trên màn hình | kéo thả, đổi cỡ, ẩn/hiện trong Cài đặt |
| Ghép bằng mã QR (`ninedm://pair?...` hoặc `9dm://pair?...`) | nút **Quét QR** ở màn danh sách PC (nhận cả 2 kiểu). App Camera chỉ mở được app với `ninedm://` (Apple bắt tên scheme bắt đầu bằng chữ cái) |
| Ghép tay (không dùng QR) | thêm PC hoặc bấm vào PC chưa ghép → điện thoại hiện mã PIN → gõ mã đó vào hàng PIN của launcher 9D. Chỉ khi ghép bằng QR/link app mới xưng tên "9DMobile" (launcher tự trả lời tên này); ghép tay thì xưng tên máy, để launcher không tự gửi nhầm mã của QR |
| Chạm để click | mặc định chạm đúng chỗ ngón tay (chạm tuyệt đối), tắt tay cầm ảo; đổi lại được trong Cài đặt |
| Vào thẳng game | mở app từ biểu tượng → tự vào Cửu Long Tranh Bá trên PC quen |
| Phủ kín màn | cắt viền cho đầy màn (kể cả tai thỏ), nút ⛶ bật/tắt ngay khi chơi |
| Tự chọn độ phân giải | 1080p nếu màn ≥ 1920 điểm ảnh, không thì 720p, 60 FPS |
| Chỉ hiện Cửu Long Tranh Bá | giữ phím trên PC → **Xem tất cả ứng dụng** để thấy hết |
| Nút Kết thúc / vuốt từ mép trái | hỏi: Thoát game (đóng trên PC) / Tạm rời / Huỷ |

Các công tắc nằm cuối trang **Cài đặt** (bánh răng).

## Tự build (máy Mac)

Cần máy Mac có **Xcode 27** trở lên (mã dùng SDK iOS 27.1).

```bash
git clone --recursive <repo của bạn> moonlight-ios
cd moonlight-ios
git checkout 9d-mobile
python3 setup-deps.py          # tải thư viện dựng sẵn (FFmpeg, opus, expat)
open Moonlight.xcodeproj       # chọn scheme "Moonlight", chọn iPhone, bấm Run
```

Chạy thử trên iPhone thật: trong Xcode chọn target **Moonlight** → *Signing & Capabilities* → chọn Team của bạn.

## Đưa lên TestFlight bằng GitHub Actions (cho người mới)

File `.github/workflows/9d-ios.yml`:

- **Mỗi lần push**: build thử cho Simulator iOS (không cần chứng chỉ), thêm một bản build thử tvOS Simulator để
  bắt lỗi ở các file dùng chung (tải thêm nền tảng tvOS vài GB; tắt bằng biến `NINED_SKIP_TVOS` = `true`).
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
Bundle ID kiểu **Explicit** = `online.ninedragons.mobile`, mô tả "9D Mobile". Không cần bật thêm Capability nào.

### 3. Tạo chứng chỉ Apple Distribution (file .p12)
Trên Mac:
1. Mở **Keychain Access** → menu *Keychain Access → Certificate Assistant → Request a Certificate From a Certificate Authority…* →
   điền email, chọn *Saved to disk* → được file `.certSigningRequest`.
2. Trang Apple → **Certificates** → **+** → **Apple Distribution** → tải file trên lên → tải về file `.cer` → bấm đúp để thêm vào Keychain.
3. Trong Keychain Access (mục *My Certificates*), chuột phải chứng chỉ "Apple Distribution: …" → **Export** → định dạng `.p12` → đặt mật khẩu.
   Mật khẩu này là secret `IOS_DIST_CERT_PASSWORD`.
4. Đổi file sang base64 (một dòng): `base64 -i chungchi.p12 | pbcopy` → dán vào secret `IOS_DIST_CERT_P12_BASE64`.

### 4. Tạo Provisioning Profile (App Store)
**Profiles** → **+** → *Distribution* → **App Store Connect** → chọn App ID `online.ninedragons.mobile` →
chọn chứng chỉ ở bước 3 → đặt tên (vd. "9D Mobile App Store") → tải file `.mobileprovision`.
`base64 -i 9D_Mobile_App_Store.mobileprovision | pbcopy` → secret `IOS_PROFILE_BASE64`.

### 5. Tạo app trên App Store Connect
<https://appstoreconnect.apple.com> → **Apps** → **+** → *New App* → iOS, tên "9D Mobile",
Bundle ID `online.ninedragons.mobile`, SKU tùy ý (vd. `9dmobile`).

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
Lần đầu Apple có thể hỏi về mã hóa (app đã khai `ITSAppUsesNonExemptEncryption = NO`).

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
  3. Dù phát hành kiểu nào, luôn công khai mã nguồn của đúng bản đã phát (repo này, nhánh `9d-mobile`) kèm giấy phép GPL v3.
- Đây là ghi chú để cân nhắc, không phải tư vấn pháp lý.

---

# 9D Mobile for iPhone / iPad (iOS)

9D Mobile is a modified **Moonlight iOS** for playing **Cửu Long Tranh Bá** (Nine Dragons) on iPhone/iPad:
the PC runs the game and Sunshine, the phone shows the video and sends input over the LAN.

- Upstream: <https://github.com/moonlight-stream/moonlight-ios>
- License: **GNU GPL v3** (see `LICENSE.txt`). These changes are GPL v3 as well; whoever receives the app may get the source.

## What is different from Moonlight

- App name "9D Mobile", bundle id `online.ninedragons.mobile`, version 1.1.0 (build 2), iOS app only (tvOS unchanged).
- On-screen 9D keys (move, resize, show/hide in Settings).
- QR pairing (`ninedm://pair?...` or `9dm://pair?...`): **Scan QR** button on the PC list (both forms). The Camera app
  can open the app only for `ninedm://` (Apple requires a scheme that starts with a letter).
- Manual pairing (no QR): add the PC or tap an unpaired PC → the phone shows a PIN → type it in the 9D launcher's PIN row.
  The app names itself "9DMobile" only when it pairs with a QR/link PIN (the launcher answers that name by itself);
  a manual pairing sends the device name, so the launcher never sends it the QR's PIN by mistake.
- Touch: by default a tap clicks where the finger is (absolute touch) and the on-screen gamepad is off; both can be changed in Settings.
- Auto start: opening the app from its icon starts Cửu Long Tranh Bá on the usual PC.
- Fill screen (crop to fill, also under the notch), toggled live with the ⛶ key.
- Automatic resolution: 1080p when the screen has ≥ 1920 pixels on its long side, else 720p, 60 FPS.
- Show only Cửu Long Tranh Bá: long-press the PC → **View All Apps** to see everything.
- Exit key / left-edge swipe: Quit game (close it on the PC) / Leave for now / Cancel.

The switches are at the bottom of **Settings** (gear button).

## Building (Mac)

Needs a Mac with **Xcode 27** or newer (the code uses the iOS 27.1 SDK).

```bash
git clone --recursive <your repo> moonlight-ios
cd moonlight-ios
git checkout 9d-mobile
python3 setup-deps.py          # prebuilt FFmpeg, opus, expat
open Moonlight.xcodeproj       # scheme "Moonlight", pick an iPhone, Run
```

On a real iPhone: target **Moonlight** → *Signing & Capabilities* → pick your Team.

## TestFlight with GitHub Actions (beginner steps)

`.github/workflows/9d-ios.yml`:

- **Every push**: unsigned iOS Simulator build, plus a tvOS Simulator build that checks the shared files (downloads the
  tvOS platform, several GB; skip it with the variable `NINED_SKIP_TVOS` = `true`). A new push cancels the older push run
  of the same branch.
- **Actions → 9D iOS → Run workflow**: Release archive, signing, TestFlight upload. Manual runs are never cancelled by a
  push; a second manual run waits for the first. Runs only when all 7 secrets below exist (otherwise skipped with a warning).
- The signed `.ipa` is **not** kept under *Artifacts* (anyone can download artifacts of a public repo). On failure only the
  logs are kept (7 days), with the team ID and the certificate owner's name hidden.

You need an **Apple Developer Program** membership (99 USD/year).

1. **Team ID**: <https://developer.apple.com/account> → *Membership details* → Team ID → secret `APPLE_TEAM_ID`.
2. **App ID**: *Certificates, Identifiers & Profiles* → Identifiers → + → App IDs → App → Explicit bundle id
   `online.ninedragons.mobile`. No extra capabilities.
3. **Apple Distribution certificate (.p12)**: Keychain Access → Certificate Assistant → *Request a Certificate From a
   Certificate Authority* (saved to disk) → developer site → Certificates → + → **Apple Distribution** → upload the
   request → download the `.cer` and double-click it → in Keychain Access export the "Apple Distribution: …" certificate as
   `.p12` with a password (secret `IOS_DIST_CERT_PASSWORD`) → `base64 -i cert.p12 | pbcopy` → secret `IOS_DIST_CERT_P12_BASE64`.
4. **Provisioning profile**: Profiles → + → Distribution → **App Store Connect** → App ID `online.ninedragons.mobile` →
   the certificate from step 3 → download → `base64 -i profile.mobileprovision | pbcopy` → secret `IOS_PROFILE_BASE64`.
5. **App record**: <https://appstoreconnect.apple.com> → Apps → + → New App → iOS, name "9D Mobile",
   bundle id `online.ninedragons.mobile`, any SKU.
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
  3. Whatever the channel, always publish the exact source of what was shipped (this repo, branch `9d-mobile`) with the GPL v3.
- This is a note for planning, not legal advice.
