# ADR 002 · Chỉ mục SQLite cục bộ

**Đã duyệt trong M0 ngày 15/12/2026.** Triển khai SQLite ở M3.

## Bối cảnh

Quét hàng nghìn ảnh nhiều lần cần tránh phân tích lại dữ liệu ổn định. Dấu băm, đặc trưng ảnh và ID thư viện vẫn là dữ liệu nhạy cảm. Mất cache không được làm mất ảnh hoặc làm yếu khoá an toàn.

## Quyết định

Dùng SQLite3 có sẵn qua một actor cho chỉ mục riêng của Zenith trong thư mục Caches của người dùng. Chỉ cấp quyền đọc, ghi cho tài khoản hiện hành. Không đồng bộ, không upload, không đưa vào lịch sử clipboard.

| Nhóm dữ liệu | Khoá và vòng đời |
|---|---|
| Nguồn và phiên bản | Khoá cục bộ theo nguồn và mục, thông tin phiên bản và lần cuối thấy trong lượt quét hoàn tất. Không dùng tên file làm khoá. |
| Phân tích | Mã băm, số byte, phiên bản bộ phân tích, đặc trưng và điểm khi các mốc tương ứng bật. Chỉ ghi kết quả hoàn chỉnh. |
| Tạm trong RAM | Đường dẫn hiển thị, thumbnail, nội dung OCR, mã QR, lựa chọn và xác nhận. Giải phóng khi kết thúc phiên hoặc mất quyền. |
| Tuỳ chọn của người dùng | Loại trừ, nguồn đã cho phép quét theo lịch và nhóm bỏ qua được lưu riêng trong vùng cấu hình cục bộ của Zenith. Không lưu danh sách dọn chờ thực thi. |
| Lịch sử từ M9 | Chỉ lưu số lượng, thời gian, loại nguồn và trạng thái. Giới hạn 30 lượt gần nhất, cho xoá riêng. |

Không lưu bản gốc, video, ảnh render hoặc văn bản OCR trong SQLite. Không lưu đường dẫn dạng rõ trong chỉ mục phân tích. Nếu cần ghi nhớ gốc theo lịch thì dùng bookmark cục bộ có thể thu hồi trong cấu hình. Tháo nguồn phải xoá cả bookmark liên quan.

## Khi dữ liệu thay đổi

- Kiểm tra phiên bản schema khi mở. Chỉ mục có thể tạo lại. Khi không đọc được schema hoặc phát hiện hỏng, cô lập cache hỏng, dùng chế độ không cache và tạo lại chỉ mục riêng trong lần mở an toàn tiếp theo. Không sửa dữ liệu Photos hoặc thiết lập bảo vệ.
- Transaction theo lô. Rollback lô dang dở. Chỉ dọn dòng không còn thấy khi lượt quét nguồn đó đầy đủ và thành công. Huỷ, mất ổ hoặc thiếu quyền không chứng minh ảnh đã bị xoá.
- Khi quyền bị thu hồi, lập tức cấm hiển thị dữ liệu cũ và xoá phần chỉ mục không còn được phép. Nếu xoá lỗi, giữ trạng thái cấm sử dụng và báo lỗi.
- Đổi revision thuật toán làm mất hiệu lực phân tích liên quan. Xoá cache chủ động đóng kết nối, xoá cả file phụ thuộc chỉ mục do module sở hữu, khởi tạo lại và kiểm tra số dòng. Không dùng lệnh xoá cả thư mục cha.
- Xác nhận lại dữ liệu gốc ngay trước khi dọn kể cả khi cache trùng hoàn toàn.

Kiểm chứng bằng SQLite tạm, dữ liệu cũ, cache giả mạo, lỗi I/O, huỷ giữa transaction, đổi ổ và đổi quyền. Không dùng database người dùng làm fixture.

## Cập nhật M10 · Gỡ nguồn qua nhiều phiên

Một thư viện Photos hệ thống có thể được mở lại trong phiên mới. Vì mã phiên không bền vững, v2 tách khoá nguồn dùng khi gỡ chỉ mục khỏi khoá ảnh dùng khi tra cứu. Dùng chung một khoá nguồn cho Photos hệ thống và giữ mã phiên trong khoá từng ảnh. Các thư mục vẫn có khoá riêng. Việc chuyển đổi từ v1 làm mới một lần ba bảng phân tích trong giao dịch SQLite. Không xoá bảng lịch sử và nhóm bỏ qua. Đổi lại, lượt quét đầu sau nâng cấp phải tính lại.

Lịch bật chủ động dùng UserDefaults cục bộ với bookmark tối thiểu cho thư mục, hạn quét, khoá nguồn và số bản dư theo dấu băm của từng miền. Bookmark có thể chứa thông tin đường dẫn. Tắt lịch sẽ gỡ bản ghi này. Xoá cache phân tích không tắt lịch. Xem [ca kiểm chứng](../reports/m10.md).
