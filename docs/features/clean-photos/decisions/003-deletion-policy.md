# ADR 003 · Dọn có xác nhận theo từng nguồn

**Đã duyệt trong M0 ngày 15/12/2026.** Adapter ghi thật thuộc M5.

## Bối cảnh

Tệp Finder nằm dưới quyền quản lý của hệ thống tệp. Tài sản [PhotoKit](https://developer.apple.com/documentation/photos/phassetchangerequest) có thể kèm thông tin riêng và liên quan đồng bộ nhiều thiết bị. Hai nơi hiển thị một ảnh không chứng minh có hai bản gốc độc lập.

## Quyết định

Áp dụng toàn bộ [SAFE-01 đến SAFE-18](../data-safety.md). Chỉ tạo kế hoạch cho một nguồn dọn tại một thời điểm. Chỉ các nhóm trùng chính xác có Chọn thông minh. Giữ bản hợp lệ trong chính nguồn đó. Kết quả đối chiếu chỉ đọc. Khoá mọi trường hợp không xác minh được an toàn.

- Tệp gọi FileManager.trashItem trực tiếp qua adapter tiêm được. Không tái sử dụng cơ chế thử lại qua Finder của TrashMover cho ảnh.
- Photos dùng yêu cầu xoá qua PhotoKit sau xác nhận riêng và cảnh báo đồng bộ. Không sửa album, không gộp metadata, không tự xoá vĩnh viễn.
- Không cho Quick Clean hoặc lịch quét truy cập dịch vụ ghi. Không tự áp lại phần còn lại sau khi một nguồn hoàn tất.

## Hệ quả

Có thể phải duyệt nhiều lượt và giữ lại nhiều bản hơn dự đoán. Không bảo đảm hoàn tác xuyên nguồn hoặc chống được mọi thay đổi đồng thời từ ứng dụng khác. M2 phải chứng minh nhóm tài sản nào đủ điều kiện bằng API công khai. Nếu không chứng minh được một nhánh ghi, giữ nhánh đó chỉ đọc và đánh dấu CP-013 chưa đạt cho nhánh ấy. Không dùng ngoại lệ ẩn để báo đạt M5.
