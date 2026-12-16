# MXKey Mini for Mac – thay thế app Logi Options+

App menu bar nhỏ gọn cho macOS. App thay cho Logi Options+ khi dùng bàn phím **Logitech MX Keys Mini for Mac**: gán lại hàng phím F, chỉnh đèn nền, xem pin, bật/tắt Fn Lock và hiện thông báo Caps Lock. Khi chạy nền app chiếm khoảng 13 MB RAM. Logi Options+ thường chiếm vài trăm MB.

> [!IMPORTANT]
> - App làm ra **cho mục đích cá nhân**, không có bảo hành hay hỗ trợ chính thức.
> - Chỉ chạy với **Logitech MX Keys Mini for Mac** (Bluetooth, VID `046D`, PID `B36A`). Bàn phím Logitech khác chưa chắc tương thích và cần phát triển thêm.
> - Giao diện app là **tiếng Việt**.

<p align="center">
  <img src="docs/screenshots/menu.png" width="420" alt="Bảng điều khiển trên menu bar">
</p>

## Tính năng

- **Gán lại 11 phím chức năng**: F4–F12, phím âm lượng không in tên và phím trăng. Mỗi phím có các lựa chọn sau:
  - đèn nền phím, Dictation, Mission Control, chụp vùng màn hình, Launchpad;
  - Play/Pause, Mute, tăng/giảm âm lượng;
  - phím F thường, mở một app, phím tắt tuỳ chọn, không làm gì.
  - Phím trăng chỉ có 3 lựa chọn: Ngủ, Khóa màn hình, Không làm gì.
  - Phím nào giữ chức năng gốc thì để firmware bàn phím tự xử lý, app không can thiệp.
- **Fn Lock**: bật thì hàng phím gửi F1–F12 mà không cần giữ Fn. Bật/tắt bằng `fn + Esc`, trên menu bar hoặc trong Cài đặt.
- **Đèn nền**: 8 mức (0–7), thời gian đèn sáng sau khi rời tay, chế độ tiết kiệm pin tự tắt đèn khi pin yếu. Mỗi lần đổi mức đèn, app hiện popup giống HUD âm lượng của macOS.
- **Pin**: % pin hiện trên menu bar. App thông báo khi pin yếu, khi bắt đầu sạc, khi sạc tới 80% và khi sạc đầy.
- **Caps Lock HUD**: popup "Caps Lock: Bật/Tắt" mỗi lần bấm Caps Lock.
- **Chạy nền liên tục**: tự mở khi đăng nhập. Có thể ẩn icon menu bar; khi icon bị ẩn, mở lại app sẽ hiện cửa sổ Cài đặt. Trong lúc ẩn, app vẫn thông báo khi gặp lỗi hoặc khi bàn phím mất kết nối.

## Ảnh chụp màn hình

| Phím | Đèn nền |
|---|---|
| ![Tab Phím](docs/screenshots/settings-keys.png) | ![Tab Đèn nền](docs/screenshots/settings-backlight.png) |
| **Pin** | **Chung** |
| ![Tab Pin](docs/screenshots/settings-battery.png) | ![Tab Chung](docs/screenshots/settings-general.png) |

| Menu bar (Fn Lock bật) | HUD mức đèn nền | Caps Lock HUD | Icon menu bar |
|---|---|---|---|
| ![Menu Fn Lock](docs/screenshots/menu-fnlock-on.png) | ![Level HUD](docs/screenshots/level-hud-dark.png) | ![Caps Lock HUD](docs/screenshots/caps-lock-hud.png) | ![Menu bar](docs/screenshots/menubar-dark.png) |

## Cài đặt bằng file DMG (không cần build)

1. Tải `MXKey-Mini.dmg` ở mục [Releases](../../releases/latest).
2. Mở file DMG rồi kéo **MXKey Mini** vào thư mục **Applications**. App chỉ tự chạy khi đăng nhập nếu nằm trong `/Applications`.
3. App không được ký bằng chứng chỉ Apple Developer, nên lần mở đầu tiên macOS sẽ chặn. Có 2 cách mở:
   - System Settings > Privacy & Security, kéo xuống mục bảo mật, bấm **Open Anyway**; hoặc
   - chạy lệnh dưới đây trong Terminal:

     ```bash
     xattr -dr com.apple.quarantine "/Applications/MXKey Mini.app"
     ```

4. Cấp 2 quyền trong System Settings > Privacy & Security:
   - **Input Monitoring**: để đọc và ghi lệnh tới bàn phím;
   - **Accessibility**: để gửi phím âm lượng, phím tắt và chạy Caps Lock HUD.
5. Nên gỡ Logi Options+. Nếu cả hai app cùng chạy, một phím có thể bị xử lý 2 lần.

Yêu cầu: macOS 15 trở lên, máy Mac Apple Silicon. Bản DMG chỉ build cho `arm64`. Máy Intel cần tự build.

## Tự build từ mã nguồn

Cần macOS 15+ và Swift 6.1 (Xcode hoặc Command Line Tools: `xcode-select --install`).

```bash
git clone https://github.com/carterariane20/MXKey-Mini-for-mac-thay-the-app-Logi-option.git
cd MXKey-Mini-for-mac-thay-the-app-Logi-option
./build.sh --open
```

`build.sh` build bản release và cài vào `/Applications/MXKey Mini.app`.

**Ký app**: nếu keychain có chứng chỉ ký code tên `MXKey Mini Local Signing`, hoặc bạn đặt biến `SIGN_IDENTITY`, script sẽ ký bằng chứng chỉ đó. Nếu không, app được ký ad hoc. Khi ký ad hoc, mỗi lần build lại macOS có thể đòi cấp lại quyền Input Monitoring và Accessibility. Để giữ quyền qua các lần build, hãy tạo một chứng chỉ tự ký: mở Keychain Access > Certificate Assistant > Create a Certificate, chọn loại Code Signing.

Nếu muốn dùng bundle id riêng, đổi `com.huytam.mxkeymini` trong `Info.plist.in` và `build.sh`.

Đóng gói DMG từ bản đã cài (tạo `dist/MXKey-Mini.dmg`):

```bash
tools/make_dmg.sh
```

Chạy unit test:

```bash
swift test --scratch-path ~/Library/Developer/MXKeyMini/test-build
```

CLI `mxkey-probe` dùng để xem feature HID++ và CID của bàn phím:

```bash
swift run --scratch-path ~/Library/Developer/MXKeyMini/build mxkey-probe
```

## Cách hoạt động

App nói chuyện thẳng với bàn phím qua giao thức **HID++ 2.0** của Logitech, bằng IOKit HID trên Bluetooth. App không cần driver hay thành phần nào của Logitech.

| Feature HID++ | Dùng cho |
|---|---|
| `0x1B04` Reprog Controls | Chuyển (divert) các phím đã gán lại sang app |
| `0x1982` Backlight | Mức đèn nền, thời gian sáng, tiết kiệm pin |
| `0x40A3` Fn Inversion | Fn Lock |
| `0x1004` Unified Battery | % pin, trạng thái sạc |

Cấu trúc mã nguồn:

| Thư mục | Nội dung |
|---|---|
| `Sources/MXKeyKit` | Logic thuần: gói tin HID++, bảng gán phím, quy tắc pin và thông báo. Có unit test. |
| `Sources/MXKeyHID` | Đọc/ghi thiết bị qua IOKit HID |
| `Sources/MXKeyMini` | App: menu bar, cửa sổ Cài đặt, hành động phím, các HUD |
| `Sources/mxkey-probe` | CLI kiểm tra bàn phím |
| `Tests/MXKeyKitTests` | Unit test (Swift Testing) |

## Lịch sử phiên bản

Bản mới nhất: **0.4**. Tải ở mục [Releases](../../releases/latest).

- **0.4** (16/12/2026): rút gọn mã nguồn (bỏ code không dùng, gộp các đoạn lặp). Tính năng và giao diện giữ nguyên.
- **0.3** (08/12/2026): sửa lỗi thỉnh thoảng báo "Có phím không gán được" dù phím vẫn chạy bình thường (khi bàn phím đang ngủ, mất kết nối BLE tạm thời hoặc đang gõ ô mật khẩu).
- **0.2** (01/12/2026): bỏ viền mảnh quanh popup (HUD) đèn nền và Caps Lock.
- **0.1** (01/12/2026): bản đầu tiên.

## Giấy phép

[MIT](LICENSE)
