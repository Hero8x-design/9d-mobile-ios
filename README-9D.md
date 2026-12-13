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

- **Mỗi lần push**: build thử cho Simulator (không cần chứng chỉ).
- **Actions → 9D iOS → Run workflow**: build bản Release, ký, tải lên TestFlight và lưu file `.ipa`
  trong mục *Artifacts* 14 ngày. Chỉ chạy khi đã có đủ 7 secret dưới đây (thiếu thì bỏ qua và báo cảnh báo).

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
Mặc định dùng runner `macos-26` của GitHub và tự chọn Xcode 27 nếu có. Nếu GitHub chưa có Xcode 27,
vào **Settings → Secrets and variables → Actions → Variables** tạo biến `IOS_RUNNER` = nhãn runner khác
(vd. máy Mac tự host có Xcode 27).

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

- **Every push**: unsigned Simulator build.
- **Actions → 9D iOS → Run workflow**: Release archive, signing, TestFlight upload, and the `.ipa`
  kept 14 days under *Artifacts*. Runs only when all 7 secrets below exist (otherwise skipped with a warning).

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

**Runner**: GitHub's `macos-26` image by default, picking Xcode 27 when installed. If it has no Xcode 27 yet, create the
repository variable `IOS_RUNNER` (Settings → Secrets and variables → Actions → Variables) with another runner label,
for example a self-hosted Mac with Xcode 27.
