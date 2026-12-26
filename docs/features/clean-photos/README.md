# Zenith Clean Photos · Đặc tả M0

**Bản 0.1 · 15/12/2026 · Chủ dự án đã duyệt M0**

Mục tiêu của v1.0 là giúp người dùng Mac trả lời hai câu hỏi trước khi dọn ảnh. Những mục nào thực sự có cùng nội dung gốc? Sau khi dọn, bản nào vẫn còn ở đâu?

**Cập nhật nền tảng.** Chủ dự án đã chọn macOS 27.0 trở lên cho toàn bộ Zenith. [Đánh giá nâng cấp và refactor](macos-27.md) tách các thay đổi bắt buộc khỏi các cải tiến tuỳ chọn. Đã áp dụng cấu hình trong M1.

[Báo cáo M1](reports/m1.md) ghi kết quả kiểm tra nền tảng, dữ liệu và các dịch vụ giả. [Báo cáo M2](reports/m2.md) mô tả bộ quét chỉ đọc trong Core, bảng khả năng PhotoKit và giới hạn kiểm thử. M2 đã được duyệt. [Báo cáo M3](reports/m3.md) ghi kết quả phát hiện trùng chính xác, đối chiếu hai nguồn và quét lại với SQLite. M3 đã được duyệt. [Báo cáo M4](reports/m4.md) ghi kiểm thử giao diện và lựa chọn. M4 đã được duyệt. [Báo cáo M5](reports/m5.md) ghi phạm vi dọn tệp và lý do vẫn khoá thao tác ghi trong Apple Photos.

M7 đã được duyệt. Bản thử M8 bổ sung **Ảnh màn hình**, **Ảnh nghi mờ** và **Ảnh dung lượng lớn**. [Hướng dẫn dùng thử](usage.md) · [Kiểm chứng M8](reports/m8.md) · [Kết quả M7](reports/m7.md). Apple Photos hệ thống vẫn chỉ cho đọc. Việc duyệt M7 không thay thế kiểm định mô hình Vision trên bộ F-AI.

**M8 đã được duyệt.** [Bản thử M9](reports/m9.md) thêm tìm chữ, mã, gợi ý tài liệu và hoá đơn, video, bộ lọc kết hợp, đối chiếu hai chiều và lịch sử. Bản thử không mở rộng quyền dọn. Xem [hướng dẫn sử dụng](usage.md) và [phạm vi kiểm tra tự động](traceability.md).

**M9 đã được duyệt.** [Bản thử M10](reports/m10.md) tích hợp Clean Photos vào Island và Drop Shelf. Trong **Cài đặt**, bạn có thể bật quét định kỳ, xem quyền từng nguồn và xoá bộ đệm. Lịch mặc định tắt. Tất cả thao tác dọn vẫn cần người dùng duyệt.

**M10 đã được duyệt.** M11 kiểm tra khả năng phát hành. [Báo cáo M11](reports/m11.md) · [Tiêu chí](m11.md) · [Checklist trên máy thử](uat-checklist.md). Chưa phát hành công khai.

## Dùng thử Clean Photos

Chọn **Văn bản và mã → Quét** khi cần OCR. Nhập `don hang` để tìm “Đơn hàng”. Chọn **Video → Quét** để kiểm tra tệp phim độc lập. Quét ảnh thông thường không chạy hai tác vụ này. Trong **Lịch sử dọn dẹp**, chỉ số liệu tổng hợp của 30 lượt gần nhất được lưu trên máy.

Sau khi quét, mở **Ảnh màn hình** để lọc theo ngày hoặc **Ảnh dung lượng lớn** để thay ngưỡng byte. Muốn kiểm tra độ nét, bấm **Quét** từ **Ảnh nghi mờ**. Cả ba trang chỉ cho xem và lọc. Không có thao tác chọn dọn ở đây.

Để so ảnh gần giống, chọn **Ảnh tương tự** trước khi bấm **Quét**. Nếu vừa quét bản sao chính xác, chọn trang này rồi quét lại. Chỉ ảnh do bạn tự đánh dấu mới vào danh sách duyệt. Các bước sau mô tả luồng tìm bản sao chính xác.

1. Trong bản build mới, mở **Cài đặt → Cleaner → Dọn ảnh** hoặc gõ “Clean Photos”, “dọn ảnh” hay “don anh” trong Zenith Command. Cửa sổ đang mở sẽ được đưa lên trước.
2. Chọn **Hình ảnh**, **Thêm thư mục…** hoặc **Apple Photos** rồi bấm **Quét**. Để thử Photos, dùng app đã đóng gói có mô tả quyền. Mở cửa sổ không tự quét.
3. Trong **Ảnh trùng lặp**, nhấn ảnh để xem nhanh. Dùng **So sánh** để xem bản giữ ở bên trái và chọn ứng viên bên phải. Nhấn K để đổi bản giữ nếu đủ điều kiện.
4. Chọn từng bản sao hoặc bấm **Chọn thông minh**. Dùng **Xem lại** để kiểm tra tổng dung lượng và ảnh được giữ theo từng nguồn. **Duyệt nguồn** mở bước xác nhận riêng. Esc hoặc Return quay lại mà không gửi lệnh.
5. **Chuyển vào Thùng rác** là thao tác thật trong cửa sổ Zenith. Chỉ thử trên thư mục mẫu. Kiểm tra kỹ đường dẫn và bản giữ, nhất là nếu thư viện Photos chưa quét có thể tham chiếu tới tệp. Huỷ được trong lúc xác minh trước khi gửi lệnh đầu tiên. Không có nút xoá vĩnh viễn.
6. Mở **Báo cáo dọn ảnh** để xem kết quả từng mục. Nếu chưa rõ kết quả, kiểm tra nguồn và Thùng rác trước khi quyết định thử lại. Muốn khôi phục tệp, mở Thùng rác trong Finder. Zenith tự quét lại nhưng không tự dọn tiếp. Dung lượng báo cáo là tổng byte đã xử lý.
7. **Đối chiếu nguồn** chỉ cho xem. Chuyển khỏi lưới, quét lại, đổi nguồn hoặc đóng cửa sổ sẽ bỏ lựa chọn. Ảnh chưa chứng minh được quyền sở hữu độc lập vẫn bị khoá, kể cả ảnh Photos hệ thống hiện tại.

## Đặc tả đã duyệt

1. [Yêu cầu và nghiệm thu](requirements.md) xác định 50 tính năng, các mốc phát hành và chỉ tiêu chất lượng.
2. [Luồng giao diện](ux-spec.md) đi từ chọn nguồn đến xem kết quả, gồm cách xử lý khi người dùng đổi ý.
3. [An toàn dữ liệu](data-safety.md) quy định khi nào Zenith phải từ chối thao tác, kể cả khi người dùng đã bấm xác nhận.
4. [Ca kiểm thử](test-plan.md) và [ma trận truy vết](traceability.md) cho biết cách kiểm chứng từng yêu cầu. [Công việc và báo cáo M0](tasks.md) ghi trạng thái thực tế.

## Các tình huống cần bảo vệ

| Tình huống | Hành vi đề xuất |
|---|---|
| Một ảnh trong Pictures, một ảnh giống hệt trong Photos | Đối chiếu chỉ đọc. Không chọn xoá ở cả hai phía dựa trên cặp này. |
| Hai bản nằm ở hai thư mục được chọn, thêm một bản trong Photos | Hai bản tệp có thể tạo nhóm riêng. Phải giữ một bản tệp, không lấy bản trong Photos làm bằng chứng an toàn thay thế. |
| Photos hiển thị ảnh xem trước nhưng thiếu bản gốc trên Mac | Đếm vào “Chưa xác minh”. Không tải ngầm, không kết luận ảnh bị thiếu bên kia. |
| Có cả ảnh trong Photos và tệp cần dọn | Mỗi lượt chỉ thực hiện một nguồn đã duyệt. Quét lại sau lượt đó, không tự thực hiện nguồn còn lại. |
| Không phân biệt chắc chắn ảnh được quản lý độc lập với ảnh tham chiếu hoặc chia sẻ | Chỉ xem mục liên quan. M2 phải ghi rõ khả năng của API trên macOS 27. Không mở quyền ghi cho trường hợp chưa chứng minh được an toàn. |

**Khác biệt với bản mô phỏng.** Khi mở lần đầu chưa có ảnh được đánh dấu, kể cả ảnh trùng. “Chọn thông minh” chỉ dùng cho bản sao trùng chính xác. AI, phân loại và lịch quét xuất hiện dần theo mốc. Cần phân biệt dung lượng mục đã chọn với dung lượng thực tế được giải phóng.

## Đọc để triển khai

- [Kiến trúc và hợp đồng giữa các thành phần](architecture.md)
- [Thuật toán, ví dụ và cách hiệu chỉnh](algorithms.md)
- Quyết định [001 · Framework native](decisions/001-native-frameworks.md), [002 · Lưu trữ](decisions/002-photo-storage.md), [003 · Chính sách dọn](decisions/003-deletion-policy.md)

Khi các yêu cầu xung đột, áp dụng [quy tắc an toàn](data-safety.md) trước. Ghi thay đổi phạm vi, lý do và những test chịu ảnh hưởng vào bản sửa đổi để duyệt. Không nới quy tắc để đạt chỉ số hiệu năng.

## Cơ sở nghiên cứu

- [Apple Photos](https://support.apple.com/vi-vn/guide/photos/pht5a3157c1d/mac) có chức năng hợp nhất trong thư viện. Zenith v1.0 chỉ xử lý bản sao và không hứa hợp nhất album, chú thích hay lịch sử sửa ảnh.
- [PhotoSweeper](https://overmacs.com/) gợi ý cách khoá ảnh và so sánh cạnh nhau. [FolioSort](https://www.foliosort.app/features/apple-photos) minh hoạ nhu cầu đối chiếu thư mục với thư viện. Zenith tách các cặp khác nguồn khỏi lệnh dọn.
- [Apple về tệp tham chiếu](https://support.apple.com/en-euro/guide/photos/pht1ed9b966d/12.0/mac/27) giải thích vì sao một ảnh xuất hiện ở hai nơi có thể chỉ có một tệp gốc. [Apple về iCloud](https://support.apple.com/guide/icloud/delete-and-recover-photos-and-videos-mm08b49040b5/icloud) nêu ảnh hưởng của thao tác xoá trên thiết bị đồng bộ và thư viện chia sẻ.

Đây là đối chiếu tài liệu công khai, SDK và mã Zenith hiện có. Chưa thử thay đổi thư viện Photos trên máy thật.

## M12 · Ổn định Vision và hồi quy

M11 đã được duyệt. Xem [phạm vi M12](m12.md) và [kết quả kiểm thử M12](reports/m12.md). RC1 chỉ dùng nội bộ.

## M13 · Lịch quét và kiểm tra hồi quy

M12 đã được duyệt. [M13](m13.md) kiểm tra tính hợp lệ của lịch quét đã lưu và số test thực chạy. Xem [báo cáo M13](reports/m13.md).

## M14 · Đường dẫn và nghiệm thu cục bộ

M13 đã được duyệt. [Phạm vi M14](m14.md) và [kết quả kiểm chứng M14](reports/m14.md) ghi nhận sửa lỗi bảo vệ đường dẫn, vòng đời cửa sổ và phần đo Instruments còn mở.

## M15 · Đánh giá ảnh tương tự

M14 đã được duyệt. [M15](m15.md) sửa bước tìm ứng viên và bổ sung bộ đo AI. [Kết quả M15](reports/m15.md) tách cấu hình thử 192 px khỏi ứng dụng.

## M16 · Chuẩn bị phát hành

M15 đã được duyệt. [M16](m16.md) đo lại ảnh dọc và ngang, sửa cách lấy cổng do hệ điều hành cấp và bổ sung [kiểm tra trước phát hành](uat-checklist.md). [Báo cáo M16](reports/m16.md) ghi kết quả trên dữ liệu mẫu. RC1 chỉ dùng nội bộ.

## M17 · Hồi quy một lượt

M16 đã được duyệt. [M17](m17.md) bổ sung xác minh hồ sơ hồi quy cho gói thử. Xem [cách chạy và hồ sơ mới](uat-checklist.md) và [kết quả M17](reports/m17.md).

## Sau M17 · RC3

Xem [RC3](reports/rc3.md) về sửa âm lượng, giữ ứng dụng cũ khi đóng gói lỗi, xác minh dSYM và hồi quy 1.779 test. Bản thử nội bộ thay thế RC2.
