<div align="center">

<img src="docs/images/icon.png" width="112" alt="Biểu tượng ứng dụng Clipwise">

# Clipwise: quản lý clipboard cho Mac

**Ứng dụng miễn phí, mã nguồn mở, lưu lịch sử copy paste trên macOS và tìm được cả chữ trong ảnh chụp màn hình.**

[![Bản mới nhất](https://img.shields.io/github/v/release/dungnguyenv/Clipwise?label=release)](https://github.com/dungnguyenv/Clipwise/releases/latest)
[![macOS 14 trở lên](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)](#yêu-cầu)
[![Giấy phép MIT](https://img.shields.io/github/license/dungnguyenv/Clipwise)](LICENSE)

[**Tải cho Mac**](https://github.com/dungnguyenv/Clipwise/releases/latest) · [Cài đặt](#cài-đặt) · [Câu hỏi thường gặp](#câu-hỏi-thường-gặp) · [English](README.md)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/history-dark.png">
  <img src="docs/images/history-light.png" width="800" alt="Lịch sử clipboard của Clipwise trên macOS, gồm văn bản, liên kết và hình ảnh, kèm ô xem trước ảnh đang chọn">
</picture>

</div>

Clipwise là ứng dụng quản lý clipboard nằm trên thanh menu của máy Mac. Ứng dụng nhớ văn bản, hình ảnh và tệp bạn đã copy, để bạn tìm lại và dán bằng bàn phím. Clipwise được viết bằng Swift, không dùng thư viện bên thứ ba, và lịch sử chỉ nằm trên máy của bạn.

## Tính năng

- **Lịch sử clipboard:** lưu văn bản, liên kết, hình ảnh và tệp, từ 10 đến 1.000 mục. Copy lại cùng một nội dung không tạo mục trùng.
- **Tìm chữ trong ảnh:** tìm ảnh chụp màn hình theo chữ bên trong, bằng tiếng Việt hoặc tiếng Anh, và copy phần chữ đó ra.
- **Tìm kiếm nhanh:** gõ là lọc ngay, có chế độ chính xác, gần đúng và regex.
- **Dán bằng bàn phím:** nhấn `⌘⇧V` để mở lịch sử ngay tại con trỏ, chọn một mục rồi nhấn `Return`.
- **Bảo vệ mật khẩu và API key:** ẩn văn bản trông giống thông tin bí mật và có thể tự xóa sau một thời gian.
- **Trình sửa có sẵn:** sửa văn bản, hoặc cắt, ghi chú và che thông tin trên ảnh trước khi dán.
- **Ghim mục hay dùng:** giữ những gì bạn dùng nhiều ở đầu danh sách.
- **Xem trước:** rê chuột hoặc chọn một mục để xem đầy đủ nội dung.
- **Bỏ qua ứng dụng:** chọn những ứng dụng mà Clipwise không bao giờ lưu. Các trình quản lý mật khẩu phổ biến đã có sẵn trong danh sách.
- **Giao diện sáng và tối:** theo cài đặt của hệ thống.

### Tìm ảnh chụp màn hình theo chữ bên trong

Khi bạn tìm một từ, Clipwise tìm cả trong những ảnh đã copy. Bạn có thể gõ không dấu: `hoa don` vẫn tìm ra ảnh có chữ "Hóa đơn". Nhấp chuột phải vào ảnh và chọn **Copy Text from Image** để lấy phần chữ. Việc nhận dạng chữ (OCR) chạy ngay trên máy bằng Vision của Apple và có thể tắt trong Settings.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/search-vi-dark.png">
  <img src="docs/images/search-vi-light.png" width="720" alt="Tìm từ hóa đơn trong lịch sử clipboard ra được ảnh chụp có chữ hóa đơn">
</picture>

### Sửa và ghi chú trước khi dán

Nhấn `⌘E` để mở mục đang chọn trong trình sửa. Với ảnh, bạn có thể cắt, xoay, đổi kích thước, thêm mũi tên, hình khối, chữ, tô sáng, hoặc làm mờ phần riêng tư. Bạn có thể lưu đè lên bản gốc hoặc lưu thành bản sao.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/editor-dark.png">
  <img src="docs/images/editor-light.png" width="720" alt="Trình sửa ảnh của Clipwise với mũi tên, phần tô sáng và số tài khoản đã được làm mờ">
</picture>

## Quyền riêng tư

- **Chỉ nằm trên máy:** Clipwise không có tài khoản, không thu thập số liệu, không đồng bộ và không chứa mã kết nối mạng.
- **Ẩn thông tin bí mật:** văn bản trông giống mật khẩu, API key, token hoặc khóa riêng tư hiện thành `••••••••` và không xuất hiện khi tìm kiếm. Ảnh có khóa riêng tư hoặc loại API key đã biết cũng được ẩn.
- **Tự xóa thông tin bí mật:** xóa các mục bí mật không ghim sau 1, 5, 15 phút hoặc 1 giờ. Mặc định tính năng này tắt.
- **Bỏ qua trình quản lý mật khẩu:** Clipwise không lưu nội dung được ứng dụng đánh dấu là cần giấu, hay bất cứ thứ gì copy trong ứng dụng đã bỏ qua.

Clipwise nhận diện theo mẫu nên có thể bỏ sót hoặc ẩn nhầm. Mật khẩu thông thường trong ảnh chụp màn hình không được nhận diện. Bạn có thể nhấp chuột phải vào một mục để đánh dấu là nhạy cảm hoặc không. Clipwise không mã hóa tệp lịch sử trên máy.

## Yêu cầu

- macOS 14 Sonoma trở lên. Tính năng đọc chữ trong ảnh chưa được thử trên máy Mac dùng chip Intel.
- Quyền điều khiển ứng dụng khác, chỉ dùng để nhấn `⌘V` thay bạn. Nếu không cấp quyền, bạn chọn một mục rồi tự nhấn `⌘V`.

## Cài đặt

1. Tải tệp `.dmg` từ [bản phát hành mới nhất](https://github.com/dungnguyenv/Clipwise/releases/latest).
2. Mở tệp và kéo **Clipwise** vào **Applications**.
3. Mở Clipwise. Ứng dụng chưa được Apple công chứng (notarize) nên macOS sẽ chặn ở lần mở đầu tiên. Vào **System Settings → Privacy & Security**, cuộn xuống, bấm **Open Anyway** rồi xác nhận.
4. Cho phép Clipwise dán, trong **System Settings → Privacy & Security**:

   | Phiên bản macOS | Nơi cấp quyền |
   |---|---|
   | 27.3 trở lên | **System & App Protection Override** → **+** → Clipwise → **Override System Protections** |
   | 27.0 đến 27.2 | **Device Control and Data Access** |
   | 26 trở về trước | **Accessibility** |

Mỗi bản phát hành đều kèm mã SHA-256 để đối chiếu. Nếu không muốn chạy bản tải về chưa được công chứng, bạn có thể [tự build từ mã nguồn](README.md#build-from-source).

## Phím tắt

| Phím tắt | Tác dụng |
|---|---|
| `⌘⇧V` | Mở lịch sử clipboard tại con trỏ |
| `⌘⇧C` | Mở hoặc đóng lịch sử clipboard dưới biểu tượng trên thanh menu |
| Gõ chữ | Tìm kiếm |
| `↑` `↓` | Di chuyển giữa các mục |
| `Return` | Dán mục đang chọn |
| `⌘E` | Sửa mục đang chọn |
| `⌘P` | Ghim hoặc bỏ ghim mục đang chọn |
| `⌫` | Xóa mục đang chọn, trừ khi mục đó đã ghim hoặc ô tìm kiếm đang có chữ |
| `Esc` | Đóng |

Nhấp chuột phải vào một mục để ghim, copy, xóa, sửa, hoặc đổi việc ẩn hay hiện nội dung.

## Câu hỏi thường gặp

### Làm sao xem lịch sử copy paste trên Mac?

Cài Clipwise rồi nhấn `⌘⇧V` trong bất kỳ ứng dụng nào. Những gì bạn copy khi Clipwise đang chạy sẽ hiện ở đó, mới nhất trước, các mục đã ghim nằm trên cùng. Clipwise không lấy lại được những gì bạn copy trước khi cài.

### Clipwise có miễn phí không?

Có. Clipwise miễn phí, mã nguồn mở theo giấy phép MIT và không có bản trả phí.

### Clipwise có tìm được chữ trong ảnh chụp màn hình không?

Có, khi ảnh đã được copy vào clipboard. Để đưa ảnh chụp thẳng vào clipboard, giữ thêm phím `Control` khi chụp, ví dụ `⌃⇧⌘4`. Ảnh đầu tiên có thể mất một phút hoặc hơn để macOS chuẩn bị phần nhận dạng chữ.

### Clipwise có gửi nội dung clipboard của tôi đi đâu không?

Không. Lịch sử được lưu trên máy của bạn, và việc nhận dạng chữ cũng chạy trên máy.

### Vì sao macOS cảnh báo khi mở ứng dụng?

Việc công chứng cần tài khoản Apple Developer trả phí mà dự án chưa có. Mã nguồn được công khai để bạn kiểm tra hoặc tự build.

### Sau khi cập nhật, Clipwise không dán được nữa. Phải làm gì?

Có thể macOS không nhận ra bản mới. Trong mục cài đặt nêu ở phần [Cài đặt](#cài-đặt), xóa Clipwise rồi thêm lại. Từ bản 1.1.0, ứng dụng được ký bằng một chứng chỉ cố định nên các bản cập nhật sau nhiều khả năng giữ được quyền này.

## Góp ý

Bạn gặp lỗi hoặc muốn có thêm tính năng? [Tạo issue](https://github.com/dungnguyenv/Clipwise/issues) bằng tiếng Việt hoặc tiếng Anh. Hãy xóa thông tin riêng tư khỏi ảnh chụp trước khi gửi.

## Giấy phép

[MIT](LICENSE) © 2026 Dũng Nguyễn. Lấy cảm hứng từ [Maccy](https://maccy.app/).
