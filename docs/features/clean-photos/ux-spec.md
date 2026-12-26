# Giao diện và tương tác

[Trang duyệt](README.md) · [Quy tắc an toàn](data-safety.md)

## Cửa sổ

Mở **Clean Photos** từ Settings → Cleaner hoặc Zenith Command. Tái sử dụng cửa sổ đã mở, đặt trước ứng dụng khác theo cơ chế accessory hiện tại. Kích thước ban đầu 1.080 × 720 pt, thu nhỏ đến 760 × 520 pt. Dùng SwiftUI trong AppKit, màu hệ thống và Liquid Glass cho thanh công cụ. Hỗ trợ sáng, tối, tăng tương phản và giảm chuyển động.

| Vùng | v1.0 | Mốc tiếp theo |
|---|---|---|
| Thanh bên | Tổng quan, Ảnh trùng lặp, Apple Photos, Pictures, Thêm thư mục, Đối chiếu nguồn | Ảnh tương tự, ảnh bị mờ, màn hình, ảnh và video lớn, lịch sử, cài đặt |
| Thanh trên | Tiêu đề, số nhóm, số mục, dung lượng, Quét hoặc Huỷ | Lọc, tìm kiếm và mức tương đồng |
| Nội dung | Lưới ảnh theo nhóm, xem nhanh, so sánh từng cặp | Lý do AI, nhãn, bỏ qua nhóm |
| Thanh dưới | Chọn thông minh, số mục và dung lượng theo nguồn, Xem lại | Điều khiển thủ công cho ảnh gần giống |

Lưới mặc định ba cột tại kích thước ban đầu, giảm còn hai khi thiếu chỗ. Thu gọn thanh bên thành bộ chọn nguồn và danh mục khi vùng nội dung hẹp hơn 560 pt. Chi tiết dài xuống dòng hoặc rút gọn giữa và có cách xem đầy đủ. Không xếp nút dọn trực tiếp lên thumbnail. Nút Xem lại luôn thấy, vô hiệu khi tập chọn rỗng. Mục chưa triển khai không xuất hiện.

## Hành trình chính

1. **Chọn nguồn.** Lần đầu chưa có nguồn bật. Pictures là lối chọn nhanh tới thư mục. Thêm thư mục mở NSOpenPanel cho chọn nhiều gốc và ổ ngoài. Bật Photos mới kiểm tra quyền. Không hiển thị danh sách ảnh riêng tư trước khi người dùng quét.
2. **Quét.** Hiện giai đoạn, số mục đã đọc, nguồn hiện hành và Huỷ. Chỉ hiển thị phần trăm khi có mẫu số thật. Trong lúc quét, khoá thao tác dọn và ngăn chạy trùng.
3. **Duyệt.** Tổng quan tách mục trùng, chưa xác minh và được bảo vệ. Mở nhóm để xem ảnh, tên, dung lượng, đường dẫn hoặc nguồn, thời điểm và nhãn giữ. Nhấn thumbnail để xem nhanh. Dấu chọn chỉ thể hiện ý định dọn. Khoá kèm lý do, không dùng màu làm dấu hiệu duy nhất.
4. **So sánh.** Bên trái là bản giữ, bên phải là ứng viên trong cùng nhóm. Chuyển ứng viên qua dải thumbnail. Đổi ảnh giữ cập nhật cả lưới và lựa chọn. Trở về đúng nhóm và vị trí trước đó. Nếu ảnh mất khi xem, hiện trạng thái không còn sẵn có, không thay bằng ảnh khác cùng tên.
5. **Chọn.** Mặc định rỗng, không kế thừa lựa chọn từ bản mô phỏng. Chọn thông minh chỉ áp dụng bản sao chính xác trong danh mục đang hiển thị, có Bỏ chọn. Nếu bộ lọc hoặc đổi nguồn làm ẩn lựa chọn thì báo số mục đã bỏ chọn. Màn hình đối chiếu không hiện thao tác chọn hoặc dọn.
6. **Xem lại.** Hiện hai phần “Tệp” và “Apple Photos” nếu có, mỗi phần có danh sách đầy đủ, bản giữ, tổng dung lượng và nút riêng. Cho bỏ chọn trước khi xác nhận. Không gộp thành một thao tác. Báo trước việc hoàn tất một nguồn sẽ làm mới kết quả và cần duyệt lại phần còn lại.
7. **Thực hiện.** Khoá nút sau lần bấm đầu, cho phép huỷ trước khi gửi lệnh ghi. Khi đã gửi, không hiển thị nút hứa hoàn tác hay dừng một thay đổi đã giao cho hệ thống.
8. **Kết quả.** Nêu số đã xử lý, bị bỏ qua, thất bại, chưa rõ và lý do theo nguồn. Hiện hướng dẫn xem Trash hoặc Đã xoá gần đây khi phù hợp. Báo cáo tồn tại sau khi tự quét lại. Không tự gửi lại thao tác lỗi.

## Nội dung xác nhận mẫu

| Nguồn | Tiêu đề, thông tin và hành động |
|---|---|
| Tệp | “Chuyển 3 ảnh vào Thùng rác?” · “3 ảnh đã chọn có tổng dung lượng 12 MB. Các bản giữ được liệt kê bên dưới.” · Huỷ / Chuyển vào Thùng rác |
| Apple Photos | “Xoá 2 ảnh khỏi Apple Photos?” · “Nếu bật Ảnh iCloud, thay đổi này cũng áp dụng trên các thiết bị đồng bộ. Album, chú thích và thay đổi riêng của ảnh sẽ không được hợp nhất.” · Huỷ / Xoá khỏi Photos |

Trong M5, Esc, Return và Enter ở bước xác nhận quay lại màn hình duyệt. Nút dọn không nhận phím mặc định. Màn hình tệp nhắc về thẻ và thư viện chưa đọc. Tài sản Photos hệ thống vẫn khoá theo ADR 003. Khi gửi lệnh đầu tiên, nút Huỷ biến mất. Sau lượt dọn, thanh kết quả ghi số mục theo trạng thái. Nút Báo cáo dọn ảnh hiện danh sách từng đích. Có thể đóng báo cáo mà không thay đổi kết quả quét.

Huỷ là hành động an toàn mặc định. Tên và đường dẫn có thể hiện trong cửa sổ duyệt cục bộ. Không đưa vào thông báo màn hình khoá. Không khẳng định đã giải phóng dung lượng ngay.

## Các trạng thái cần chụp và kiểm tra

| Trạng thái | Phản hồi và lối ra |
|---|---|
| Chưa có nguồn | Chọn Apple Photos hoặc Thêm thư mục. Quét bị vô hiệu. |
| Chờ quyền, từ chối, hạn chế | Chỉ xin quyền một lần theo thao tác. Hiện hướng dẫn mở System Settings, bỏ nguồn hoặc tiếp tục quét phần được phép. |
| Đang liệt kê, đang phân tích | Tiến trình và nút Huỷ. Khi huỷ hiện “Đang dừng…” trong 500 ms rồi “Đã huỷ”, cho quét lại sau khi dừng. |
| Không có ảnh, không có bản trùng | Phân biệt hai thông báo. Hiện số đã đọc và nút đổi nguồn. |
| Có kết quả, có lỗi một phần | Hiện đồng thời nhóm hợp lệ và số chưa xác minh. Có chi tiết lỗi và Quét lại. |
| Mất quyền, mất ổ, ảnh thay đổi | Xoá lựa chọn bị ảnh hưởng, giữ lý do. Không sử dụng thumbnail cache khi quyền đã mất. |
| Chỉ đọc chéo nguồn | Các nhóm có cả hai, chỉ tìm thấy một phía trong phạm vi quét, chưa xác minh. Khi thiếu nguồn thứ hai hiện lối chọn nguồn. |
| Duyệt, xác nhận, đang dọn | Có đường quay lại trước khi ghi. Không gửi lặp. Hộp thoại hệ thống có thể xuất hiện sau khi đồng ý trong Zenith. |
| Thành công, huỷ, lỗi, thành công một phần | Thống kê riêng, không đánh đồng huỷ với thất bại hoặc thành công. Hiện Quét lại khi dữ liệu cũ. |

## Bàn phím và trợ năng

| Phím | Trong lưới hoặc so sánh |
|---|---|
| Space | Mở hoặc đóng xem nhanh |
| ← / → | Chuyển ảnh trong nhóm |
| ↑ / ↓ | Chuyển nhóm và đặt tiêu điểm ở ảnh đầu |
| K | Đặt bản giữ khi hợp lệ |
| Return | Đảo trạng thái chọn của mục có tiêu điểm |
| ⌘A | Chỉ chọn bản sao chính xác đủ điều kiện trong phạm vi hiển thị |
| ⌘Delete | Mở Xem lại, không gửi lệnh ghi |
| Esc | Đóng lớp trên cùng hoặc huỷ hộp thoại |

Chỉ xử lý phím khi cửa sổ đang hoạt động, không can thiệp nhập văn bản, menu, trình chọn file hay hộp thoại khác. Thứ tự focus đi từ nguồn tới lưới rồi thanh dưới. Đóng preview trả focus về ảnh cũ. VoiceOver đọc tên, nguồn, số thứ tự, trạng thái chọn, lý do giữ hoặc khoá, phản hồi sau đổi chọn và trạng thái cuối. Không đọc từng khối dữ liệu.

Dịch toàn bộ chuỗi và mô tả quyền sang en, vi, de, es, fr, ja, ko, zh-Hans theo cơ chế Localization của Zenith. Kiểm tra số ít, số nhiều, định dạng ngày và số, nhãn dài và đường dẫn Unicode. Ảnh nghiệm thu và ảnh demo chỉ dùng fixture, không mở nguồn thật.

## Giao diện bản thử M7

- Thanh bên và menu cửa sổ nhỏ có **Ảnh tương tự**. Người dùng chủ động bấm **Quét** từ trang này. Nếu đã có kết quả quét chính xác, trang mời quét bổ sung. Không tự khởi động Vision khi mở cửa sổ.
- Trong lúc phân tích, hiện tiến độ theo số mục và cho phép huỷ. Nếu phân tích thất bại, báo số mục bỏ qua. Tách trạng thái không thể phân tích toàn bộ khỏi trạng thái không có nhóm cần xem. Kết quả trùng chính xác vẫn xem được nếu có.
- Chọn **Chặt / Vừa / Rộng** bằng bộ chọn phân đoạn, mặc định **Vừa**. Hiện nhãn chuỗi khi đủ bằng chứng. Mỗi nhóm có **So sánh** và **Bỏ qua nhóm**. Khi có nhóm bị ẩn trong lượt quét, cho phép hiện lại toàn bộ danh sách bỏ qua.
- Ngôi sao đánh dấu khuyến nghị và lý do. Khiên biểu thị bản giữ có hiệu lực. **Hiện gợi ý** chỉ điều khiển việc trình bày khuyến nghị. **Giữ ảnh này** và K thay đổi bản giữ. Không dùng ngôi sao làm quyền dọn. Không áp dụng ⌘A trên trang này.
- Khi đổi mức, ẩn hoặc hiện lại nhóm, làm mới lưới và bỏ tập chọn. Ưu tiên bản giữ tay của đúng nhóm trong cùng phiên. Cả bước duyệt và xác nhận đều nhắc người dùng rằng nội dung hai ảnh khác nhau.

## Giao diện M8

- Menu điều hướng và thanh bên có ba trang mới. Tiêu đề trang hiển thị số ảnh và tổng số byte đã biết trong kết quả lọc. Nhãn Chỉ xem luôn hiện ở thanh lọc và trong preview.
- Ảnh màn hình có bộ lọc tuổi và mục Không rõ ngày. Ảnh dung lượng lớn có ô nhập byte, ngưỡng mặc định 10 MB và các mốc nhanh 5, 10, 25, 50, 100 MB. Đổi bộ lọc không quét lại và đưa tiêu điểm về ảnh đầu tiên.
- Ảnh nghi mờ mời quét nếu lượt hiện tại chưa phân tích độ nét. Có tiến độ và nút huỷ. Các mục thiếu chi tiết và lỗi đọc được đếm riêng. Phân biệt không có ảnh nghi mờ với không đánh giá được toàn bộ.
- Lưới hiện thumbnail, nhãn, kích thước, ngày, vị trí và lý do bảo vệ. Dùng Space để mở hoặc đóng, ← → để đổi ảnh, Esc để đóng preview. Không dùng Return, K, ⌘A hay ⌘Delete để đánh dấu hoặc dọn từ các trang này.

## Giao diện M9

- **Văn bản và mã** chỉ yêu cầu Vision khi bấm Quét trên trang. Sau quét có ô tìm, bộ chọn Tất cả, Tài liệu, Hoá đơn, Mã QR và Mã vạch. Các nhãn gợi ý có nút gỡ. Đếm riêng mục không phân tích được. Cửa sổ không chặn phím tắt chỉnh sửa khi con trỏ đang trong ô nhập.
- **Video** cho chuyển giữa video lớn và nhóm trùng. Hiện dung lượng và số nhóm, giữ các bản trong cùng nhóm cạnh nhau. Chỉ cho xem trước. Quét ảnh tiếp theo bắt đầu từ danh mục trống.
- **Bộ lọc ảnh** có lựa chọn nguồn, định dạng, ngày và ngưỡng byte, kèm nút đặt lại. Đổi trang huỷ lựa chọn dọn cũ. Không có lệnh dọn mục bị ẩn.
- **Đối chiếu nguồn** hiển thị thời điểm, số mục từng nguồn, trạng thái đầy đủ và chiều tìm. Khi đích không đầy đủ, thay danh sách chưa thấy bằng cảnh báo và hiển thị phần chưa xác minh.
- **Lịch sử dọn dẹp** có thể mở khi chưa chọn nguồn. Mới nhất trước, có trạng thái trống, lỗi đọc ghi và hộp xác nhận xoá lịch sử.

## M10 · Điều khiển trong ứng dụng

- Công cụ Clean Photos trên Island dùng lại biểu tượng để hiển thị số đã xử lý và tiến trình. Chạm khi đang quét mở cùng cửa sổ. Khi kéo thư mục, vùng **Clean Photos** nằm cạnh hướng dẫn lưu tạm của Shelf. Chỉ vùng riêng này hoặc menu của thư mục mới chuyển sang quét. Chữ, liên kết web và ảnh không kèm tệp thả vào vùng này được lưu tạm như ở vùng bên cạnh.
- **Cài đặt** có bộ chọn lịch Tắt, Hằng ngày, Hằng tuần. Hiển thị lượt tiếp theo theo giờ địa phương, nút cập nhật nguồn, trạng thái quyền và ký hiệu lịch của từng nguồn. Khi ổ rời bị ngắt, báo không khả dụng. Xoá bộ đệm cần xác nhận.
- Khi có thêm bản dư, hiện bảng không lấy tiêu điểm ở góc trên bên phải màn hình chính trong 12 giây. Nút dẫn đến danh sách trùng chính xác của đúng phiên. Không hiện tên hay đường dẫn.
- Xử lý phím trong cửa sổ đang nhận bàn phím, nhường cho ô nhập và sheet. Space mở hoặc đóng xem nhanh. Khi đã tới xác nhận dọn, Return và Esc quay lại màn duyệt, Space không gửi lệnh. Không đăng ký phím nóng toàn hệ thống.
