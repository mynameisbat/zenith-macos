# Zenith 3.2.0 build 10 · RC2 nội bộ

20/12/2026 · macOS 27.3 · arm64 · [Bản RC1 và các điều kiện còn thiếu](m17.md)

## Chặn gói có binary cũ

Trong thư mục Release mặc định, `Zenith --version` trả 3.1.0 sau lần tạo dSYM thất bại ở M17. Bản thử RC1 phát hành nội bộ từ thư mục tạm riêng đã được xác minh đúng 3.2.0. Test mới dựng tình huống 3.1.0 còn sót với mã nguồn 3.2.0 và ghi nhận script vẫn thành công, đóng dấu 3.2.0 lên plist. Test bổ sung tái hiện việc mất bản cục bộ trước khi phát hiện lỗi phiên bản.

Script giờ từ chối sai phiên bản trước khi thay bản cục bộ và trước khi đóng gói. Hai test trong `Tests/PhotoCleanerUI/test_photo_symbols.py` kiểm tra gói cũ, bảo toàn ứng dụng thử và đối chiếu UUID theo kiến trúc. Luồng tạo gói và kiểm tra dSYM được đưa vào CI. Không dùng trình đóng gói để thay ứng dụng gốc trên máy này.

## Chẩn đoán crash

Sau khi xin quyền, build Release ngoài sandbox với thông tin debug thành công. Đóng gói trong sandbox, ký ad hoc và giải nén lại cả hai tệp ZIP. Phiên bản CLI đúng 3.2.0, qua smoke test, chữ ký deep/strict và deployment target 27.0. Kiểm tra cả UUID và cấu trúc DWARF bằng `scripts/verify_release_symbols.py`. Không dùng dSYM của bản này để phân tích RC1.

| Thành phần | UUID arm64 |
|---|---|
| Zenith | `42E2F184-A379-3077-87FF-076E7D7F7665` |
| libZenithNowPlayingAdapter.dylib | `68FA9463-DC2F-3FBA-BE78-76B2ED03A33E` |

| Tệp | SHA-256 |
|---|---|
| Zenith-3.2.0-RC2-arm64.zip | `cfe0f404256575d82f2f7dd246d16e3a261835860475d2f89e7d577cf40483b4` |
| Zenith-3.2.0-RC2-dSYM.zip | `809dc4cb686110b61335d30682fce8ea8e055bad38ea00b41b05746099418b9a` |

Giữ dSYM riêng cho người bảo trì. Tệp có thể chứa tên hàm và đường dẫn nguồn. Không kèm dSYM trong gói cho người dùng.

## RC2 đã rút

Bản này chỉ là bước trung gian. Không phân phối RC2. Phép thử ADV-M7-24 thất bại khi bốn test cùng dùng cài đặt chung. PhotoPerformanceTests cũng hết giờ khi SwiftPM chờ khoá do tiến trình build khác giữ. Mã thoát của lượt chạy không đạt, không sử dụng các kết quả ghép để công nhận hồi quy. Xem [RC3](rc3.md) để biết sửa lỗi âm lượng, kiểm tra lại và gói thay thế.
