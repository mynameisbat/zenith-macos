# Zenith 3.2.0 build 10 · RC3 nội bộ

20/12/2026 · macOS 27.3 · Apple Silicon · [Chuẩn bị phân phối](m17.md) · [Lỗi đóng gói và RC2 đã rút](rc2.md)

**Chưa phát hành cho người dùng cuối.** Bản ký ad hoc chỉ để thử nghiệm. Không dùng lại hồ sơ, mã ký hay dSYM của bản RC khác.

## Lỗi âm thanh và hồi quy

- Bản RC2 ghi nhận lỗi ADV-M7-24 khi kiểm tra mức 0 và 0,65. Trong sandbox, chạy đồng thời bốn bài thử âm thanh tái hiện lỗi của cả ADV-M7-22 và ADV-M7-24. ADV-M7-26 đổi trạng thái tắt tiếng qua 80 tác vụ, phát thông báo cho các trình phát dùng chung SettingsStore. Thông báo đó có thể đặt lại âm lượng của test khác ngay trước khi phát.
- Tách bốn kho TestDefaults, không giảm tải, giữ các kiểm tra số lần phát, tên âm thanh, âm lượng và tắt tiếng. Đạt 16 lượt liên tiếp trong sandbox.
- Phát hiện lỗi riêng trong ứng dụng. Trước khi cài đặt thay đổi lần đầu, AudioFeedbackManager khởi tạo mặc định ở 1,0 và bỏ qua mức đã lưu. Test mới mở lại kho cài đặt và kiểm tra mức đầu tiên qua bộ phát giả. Trước sửa sai cả ba mức 0, 0,25 và 0,8. Sau sửa dùng âm lượng đã lưu nếu người gọi không chỉ định, vẫn giữ giá trị tường minh 0,4. Đạt 5 lượt khi chạy chung với bốn ca trước.
- Trong lượt RC2, PhotoPerformanceTests hết giờ khi lệnh build khác giữ khoá SwiftPM. Kiểm tra log xác nhận thông báo chờ cùng thư mục .build. Chạy lại riêng hai test đó trong sandbox đạt 2/2. Không lấy kết quả này thay cho một lượt đầy đủ.

## Kiểm tra gói

Build Release có dSYM được chạy sau khi xin quyền ngoài sandbox do dsymutil bị chặn. Đóng gói, ký ad hoc và xác minh trong sandbox. Giải nén, kiểm tra chữ ký strict/deep, macOS 27.0 trên ứng dụng và adapter, CLI 3.2.0 và smoke test. CDHash `a98b7ae2201853093df5d9ad9daad5fd69792197`.

| Tệp | SHA-256 |
|---|---|
| Zenith-3.2.0-RC3-arm64.zip | `75e0d52125a49d62d918b520a9736c6a46c2e25078d6e0025ca4f7fd85f0032e` |
| Zenith-3.2.0-RC3-dSYM.zip | `1220fe8145368128983490b9901dada13f194131cc882004b9d6d7b30545fca2` |

Xác minh cấu trúc DWARF và UUID sau khi giải nén. Zenith có UUID arm64 `55673FF0-4A28-39A1-8312-672DFC58B5A6`, adapter `68FA9463-DC2F-3FBA-BE78-76B2ED03A33E`. Thử ghép RC3 với dSYM của RC2 bị từ chối. Chỉ giữ dSYM cho nhóm phát triển, có thể chứa đường dẫn nguồn.

## Bộ nhớ

Công cụ PhotoDesktop chỉ chạy ngoài màn hình, dữ liệu tổng hợp, không cấp bộ ghi. Đã thử 20 vòng đóng và giải phóng thành công. Sandbox chặn khởi tạo Instruments. Sau khi xin quyền thử lại bằng cách khởi chạy tiến trình trực tiếp từ Instruments, macOS từ chối cấp task port cho Leaks. Công cụ leaks độc lập trong sandbox bị treo khi thoát, đã dừng tiến trình thử riêng. Lượt ngoài sandbox được cấp quyền báo 0 byte rò rỉ, kèm cảnh báo giới hạn quan sát bộ nhớ. Chưa đủ bằng chứng Allocations và Leaks. D08 còn mở.

## Kết quả cuối

- Sandbox đạt 169/169 test Clean Photos trong 19 suite, 76 mã nghiệm thu tự động, 3.826/4.180 dòng Core (91,53%), 167 khoá tiếng Anh cùng bảy bản dịch. Bộ test cho công cụ kiểm tra, đóng gói và runner đạt 28/28.
- Bộ đóng gói cục bộ kiểm tra phiên bản, dựng và ký trong thư mục tạm trước khi thay bản cũ. Đã mô phỏng lỗi ký, chuyển gói thất bại và khôi phục bản cũ. Đã ký ad hoc một bản dựng lại và đối chiếu toàn bộ nội dung với RC3 đã giải nén, không có khác biệt.
- Sau khi xin quyền chạy riêng ngoài sandbox với HOME và TMPDIR tạm, một lượt hồi quy RC3 đạt 1.779/1.779 test trong 184 suite, 0 bỏ qua, 0 timeout, không chạy lại suite nào. Dùng đúng binary Debug từ đầu đến cuối và không chạy build dùng chung thư mục trong lúc đo. Bộ đo coverage độc lập có cùng danh sách. SHA-256 báo cáo `b8a6ff33724ba574c24638e517674cd9109a19619cd57c81b0939d46608ef0a4`.
- Thử sửa một byte của báo cáo và 1.104 biến thể tổng kết lỗi. Tất cả bị từ chối. Các phép thử âm thanh lặp, Python và coverage không cộng vào tổng Swift.
- `verified.json` công nhận bằng chứng hồi quy và tăng phiên bản. Trạng thái phát hành vẫn là BLOCKED. Chưa có Developer ID Application hợp lệ, chữ ký kèm Hardened Runtime và timestamp, Team ID phân phối, vé notarization, F-AI độc lập, xác nhận nâng cấp và biên bản D01–D09 của gói cuối. Xem [quy trình](../uat-checklist.md).
- Chưa cài đặt hay phân phối. Không thử trên Photos cá nhân, không dọn Trash thật. Bộ ảnh UI M17 được dựng trên RC1, không coi là nghiệm thu giao diện thủ công RC3. Đổi chữ ký cần đo lại trên ứng viên cuối cùng.
