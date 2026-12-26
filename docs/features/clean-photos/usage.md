# Dọn ảnh và xem lại thư viện trong Zenith

**Bản thử nội bộ M17 (3.2.0 build 10) dành cho macOS 27.0 trở lên trên Apple Silicon.** Thử lần đầu bằng một thư mục chứa bản sao của vài ảnh mẫu. Từ bước **Chuyển vào Thùng rác**, Zenith có thể di chuyển tệp thật. Apple Photos trong bản này chỉ dùng để quét, xem và đối chiếu.

M17 giữ thuật toán nhóm ảnh tương tự phiên bản 3 từ M15. Khi nâng từ bản cũ hơn M15, lần quét đầu có thể chậm hơn do phân tích lại. Nhóm từng bỏ qua ở phiên bản cũ có thể xuất hiện lại. Ba mức Chặt, Vừa và Rộng giữ nguyên ngưỡng. Ảnh đã thu nhỏ hoặc nén lại có thể bị bỏ sót. Hãy xem từng ảnh trước khi đánh dấu.

Khi nâng cấp từ M9, Zenith tạo lại bộ đệm phân tích một lần để có thể xoá chỉ mục theo nguồn qua nhiều phiên Apple Photos. Lần quét đầu có thể lâu hơn. Lịch sử và các nhóm đã bỏ qua vẫn được giữ.

## Quét và chọn bản giữ

1. Vào **Cài đặt → Cleaner → Dọn ảnh**, hoặc gõ **Clean Photos** hay **don anh** trong Zenith Command.
2. Chọn **Hình ảnh** hoặc **Thêm thư mục…**. Có thể chọn nhiều thư mục, kể cả thư mục trên ổ ngoài. Muốn đối chiếu với thư viện hệ thống, chọn thêm **Apple Photos** rồi cấp quyền đọc khi macOS hỏi. Có thể tiếp tục chỉ với thư mục nếu từ chối.
3. Bấm **Quét**. Chọn **Huỷ** để dừng trước khi hoàn tất. Nếu có ảnh chưa xác minh, xem **Tổng quan** và kiểm tra quyền hoặc kết nối ổ đĩa. Zenith không tự tải bản gốc từ iCloud.
4. Mở **Ảnh trùng lặp**. Ảnh phải giống nhau từng byte. Một ảnh đã xuất lại hoặc thay đổi metadata có thể trông giống bản gốc mà vẫn không được xếp chung nhóm.
5. Chọn **So sánh** để xem bản giữ bên trái. Kiểm tra tên, nguồn, đường dẫn và vị trí bản giữ. Nếu ảnh có cả trên máy và trên ổ ngoài, Zenith mặc định giữ bản trên máy. Nhấn **K** để thay bản giữ nếu đủ điều kiện. Ảnh có biểu tượng khoá không thể được chọn để dọn.
6. Chọn từng bản dư hoặc dùng **Chọn thông minh**. Không có ảnh nào được chọn sẵn. **Đối chiếu nguồn** chỉ hiển thị những gì tìm thấy trong phạm vi đã quét. Một mục xuất hiện ở cả hai nơi chưa chứng minh đã có bản sao lưu độc lập.

## Ảnh tương tự

1. Chọn nguồn rồi mở **Ảnh tương tự → Quét**. Nếu trước đó chỉ quét ảnh trùng, chạy lại từ trang này để phân tích hình ảnh trên máy. Hai thư mục khác nhau không được ghép thành nhóm tương tự. Không tự tải bản gốc từ iCloud.
2. Bắt đầu với **Vừa**. Đổi sang **Chặt** để thu hẹp hoặc **Rộng** để xem thêm ứng viên. Đổi mức sẽ bỏ danh sách dọn hiện tại, kể cả khi một số nhóm vẫn giữ nguyên. Ảnh trùng chính xác chỉ có một đại diện trong lượt so tương tự.
3. **Hiện gợi ý** bật hoặc ẩn ngôi sao và lý do. Đọc cảnh báo mất chi tiết vùng sáng hoặc tối trong bối cảnh ảnh. Với ảnh ngược sáng hay chụp đêm, đó có thể là chủ ý. **Có thể là ảnh chụp liên tiếp** chỉ là ước tính từ ảnh và thời gian chụp.
4. Mở **So sánh**. Dùng **Giữ ảnh này** hoặc **K** để đổi bản giữ hợp lệ. Chọn từng ảnh khác bằng vòng tròn hoặc Return. ⌘A và Chọn thông minh không chọn ảnh tương tự. Nếu ảnh bị khoá, không thể dùng gợi ý để bỏ khoá.
5. Dùng **Bỏ qua nhóm** để ẩn nhóm và bỏ lựa chọn. **Hiện lại các nhóm đã bỏ qua** đặt lại toàn bộ danh sách ẩn. Nếu ảnh, thành viên hoặc phiên bản thuật toán thay đổi, nhóm có thể xuất hiện lại.
6. Khi có thông báo **Không phân tích được**, số đi kèm là số mục đã bỏ qua. Nếu không phân tích được ảnh nào, kiểm tra quyền và bản gốc cục bộ. Vẫn có thể xem kết quả ở **Ảnh trùng lặp** khi Vision không hoạt động.

**Ảnh tương tự có thể khác nội dung quan trọng.** Kiểm tra từng ảnh trước khi xác nhận. Một gợi ý không bao giờ tự thêm ảnh vào danh sách dọn.

## Xem ảnh màn hình, ảnh nghi mờ và ảnh dung lượng lớn

Ba trang này chỉ cho xem. Khi chuyển sang một trong ba trang, Zenith bỏ danh sách đang chọn để dọn. Nhấn ảnh hoặc Space để xem nhanh, dùng ← và → để duyệt ảnh trong bộ lọc. Bấm Esc để trở lại. Chỉ các trang nhóm bản sao và ảnh tương tự mới có thao tác chọn dọn.

- **Ảnh màn hình** dùng cờ của Apple Photos hoặc metadata của macOS. Đổi tên tệp không làm mất cờ, nhưng xuất ảnh qua ứng dụng khác có thể làm mất metadata. Một tệp chỉ có tên “Screenshot” chưa đủ để xuất hiện. Chọn **Tất cả**, **Cũ hơn 7 ngày**, **Cũ hơn 30 ngày**, **Cũ hơn 90 ngày** hoặc **Không rõ ngày**. Ảnh đúng 7 ngày không lọt vào bộ lọc cũ hơn 7 ngày. Mốc tính là ngày bắt đầu quét theo lịch địa phương, ưu tiên ngày chụp rồi đến ngày tạo tệp.
- **Ảnh nghi mờ** cần quét riêng từ trang này. Zenith kiểm tra độ nét trên máy và giữ kết quả trong phiên khi bạn chuyển trang. **Không đủ chi tiết** gồm cả ảnh quá nhỏ và vùng màu phẳng. **Không phân tích được** cho biết số ảnh bị bỏ qua, chẳng hạn khi thiếu bản gốc cục bộ. Hãy xem kỹ chủ thể và ý đồ chụp trước khi kết luận ảnh bị mờ.
- **Ảnh dung lượng lớn** ban đầu hiện ảnh từ 10 MB (10.000.000 byte) theo thứ tự lớn nhất trước. Chọn một mốc trong menu hoặc nhập số byte dương vào ô **Tối thiểu (byte)**. Ảnh RAW và các mục được bảo vệ vẫn xem được. Tổng dung lượng chỉ tính các ảnh đang hiển thị, không phải ước tính dung lượng trống sau dọn.

## Duyệt và chuyển vào Thùng rác

Chọn **Xem lại → Duyệt nguồn**. Đọc danh sách từng tệp và bản giữ. Nếu thư viện chưa quét đang tham chiếu tới ảnh trong thư mục, di chuyển ảnh có thể làm mất liên kết này. Hãy giữ tệp khi chưa chắc chắn. Thẻ và thông tin quản lý của từng bản không được hợp nhất.

- **Huỷ**, Esc hoặc Return tại màn hình xác nhận đưa bạn về danh sách duyệt. Muốn thực hiện, bấm **Chuyển vào Thùng rác**. Có thể huỷ trong lúc xác minh trước lệnh đầu tiên.
- Sau khi xử lý, Zenith tự quét lại và bỏ lựa chọn. Mở **Báo cáo dọn ảnh** để xem từng mục. Dung lượng đã xử lý có thể vẫn chiếm chỗ khi tệp còn trong Thùng rác.
- Để khôi phục, mở Thùng rác trong Finder, tìm đúng tệp và dùng **Đặt lại** nếu có. Giữ ổ ngoài kết nối khi tìm tệp của ổ đó. Zenith không tự làm trống Thùng rác.

| Trạng thái | Việc cần làm |
|---|---|
| Đã bỏ qua | Kiểm tra bản giữ, tệp phụ, quyền, danh sách bảo vệ và ổ đĩa. Quét lại nếu cần. |
| Không đọc được danh sách bảo vệ | Bấm **Hiện trong Finder** rồi sửa tệp `whitelist.json`, hoặc chuyển tệp đi chỗ khác nếu không dùng nữa. Zenith không quét và không dọn thư mục cho đến lúc đó. |
| Lỗi | Kiểm tra quyền ghi và khả năng dùng Thùng rác của ổ đĩa. |
| Chưa rõ kết quả | Kiểm tra cả thư mục gốc lẫn Thùng rác trước khi thử lại. Zenith không tự gửi lại lệnh. |
| Ảnh có thể tham chiếu đến tệp này | Giữ nguyên tệp. Tránh di chuyển tệp gốc mà thư viện có thể đang dùng. |
| Không có bản gốc cục bộ | Nếu muốn kiểm tra, chủ động tải ảnh trong Photos rồi quét lại. |
| Bộ nhớ đệm không khả dụng | Có thể tiếp tục quét. Kết quả phân tích của lượt đó chỉ tồn tại trong phiên. |

## Tìm chữ và phân loại ảnh

Mở **Văn bản và mã** rồi bấm **Quét**. Nhập `don hang` để tìm “Đơn hàng” hoặc tìm cụm tiếng Anh, kể cả khi khác hoa thường. Chọn **Tài liệu**, **Hoá đơn**, **Mã QR** hoặc **Mã vạch** để thu hẹp kết quả. Dấu × cạnh nhãn gợi ý cho phép gỡ nhãn trong phiên mà không sửa ảnh. Quét lại, đổi nguồn hoặc đóng cửa sổ sẽ xoá chỉ mục chữ trong bộ nhớ.

Nếu có mục không phân tích được, số lượng hiển thị riêng. Kết quả trống khi đó chưa chứng minh ảnh không có chữ. Zenith không mở liên kết từ mã. Thử nghiệm sandbox chưa xác nhận chất lượng đọc trực tiếp từ ảnh.

## Video

Chọn **Video → Quét**. Mặc định **Video dung lượng lớn** hiển thị tệp từ 100.000.000 byte, kể cả đúng ngưỡng. Có thể đổi số byte. Chọn **Video trùng lặp** trong trang Video để xem các nhóm phim trùng, kể cả nhóm nhỏ hơn ngưỡng. Các mục cùng số nhóm đã được đối chiếu toàn bộ byte gốc trong cùng phạm vi nguồn. Chỉ có ảnh đại diện, không có nút dọn video. Trở về trang ảnh cần quét lại.

## Lọc và đối chiếu

Trong **Bộ lọc ảnh**, chọn nguồn, định dạng, ngày lịch và số byte tối thiểu. Mục phải phù hợp với tất cả điều kiện đang bật. **Đặt lại** bỏ các điều kiện. Chuyển vào trang chỉ xem sẽ bỏ danh sách dọn đang chọn.

Trong **Đối chiếu nguồn**, chọn chiều **Tệp → Apple Photos** để tìm ảnh trong các thư mục mà Zenith chưa thấy trong thư viện. Đảo chiều để tìm ảnh chưa thấy trong thư mục. Kiểm tra thời điểm, các nguồn và số mục đã quét. Nếu bên cần tìm thiếu quyền hoặc bản gốc, kiểm tra **Chưa xác minh** rồi quét lại.

## Lịch sử dọn dẹp

Mở **Lịch sử dọn dẹp** ngay cả khi chưa chọn nguồn để xem 30 lượt gần nhất, mới nhất trước. Mỗi lượt cho biết thời điểm, loại nguồn, số mục đã xử lý trên tổng số mục, tổng byte đã xử lý và số mục bị bỏ qua, lỗi, bị huỷ hoặc chưa rõ kết quả. **Xoá lịch sử** cần xác nhận, chỉ xoá bảng tổng hợp. Muốn khôi phục tệp thì mở Thùng rác.

## Mở từ Island hoặc thả thư mục

- Bấm **Clean Photos** trong nhóm công cụ dọn dẹp của Island để mở lại cùng cửa sổ. Biểu tượng hiển thị tiến trình khi quét.
- Kéo thư mục từ Finder lên Shelf. Thả vào **Clean Photos** để quét riêng các thư mục hợp lệ trong lần thả này. Thả vào vùng lưu tạm để tiếp tục dùng Shelf như trước. Chữ, liên kết web và ảnh không kèm tệp (như ảnh kéo từ Photos) luôn được lưu tạm, dù thả vào vùng nào. Với thư mục đã lưu tạm, chọn **Clean Photos** trong menu chuột phải.
- Hoàn tất hoặc huỷ lượt đang chạy, bỏ các dấu chọn và trở về lưới trước khi thả. Không thả tệp ảnh rời hay gói thư viện Photos.

## Lịch quét và quyền

Nếu lịch đã lưu chứa nguồn trùng, thiếu thông tin thư mục, sai loại nguồn hoặc có số đếm âm, Zenith bỏ qua toàn bộ lịch. Để bật lại, chọn lại các nguồn tin cậy rồi đặt tần suất. Lần quét đầu sẽ tạo mốc thông báo mới.

1. Chọn nguồn và cấp quyền đọc trước. Mở **Cài đặt → Lịch quét** rồi chọn **Hằng ngày** hoặc **Hằng tuần**. Zenith hiển thị lần quét đầu sau 24 giờ hoặc 7 ngày. Lịch chỉ hoạt động khi Zenith đang chạy.
2. Khi thay đổi danh sách, bấm **Dùng các nguồn hiện tại** nếu muốn cập nhật lịch. Thả thư mục lên Shelf không tự thêm nó vào lịch. Đóng cửa sổ để Zenith có thể khôi phục nguồn đã lưu khi đến hạn. Nếu ổ ngoài mất kết nối, gắn lại ổ. Nếu thư mục đã đổi, chọn lại rồi cập nhật lịch.
3. Khi có thêm bản dư trùng chính xác, bấm thông báo của Zenith trong vòng 12 giây để xem lại. Lượt hoàn chỉnh đầu tiên tính mọi bản dư tìm được. Thông báo không kèm tên ảnh. Chọn **Tắt** để ngừng và quên lịch.
4. **Gỡ nguồn** loại nguồn khỏi phiên, lịch và chỉ mục, giữ nguyên ảnh gốc. Dùng nút mở cài đặt hệ thống để thay đổi quyền Apple Photos của macOS.
5. **Bộ đệm phân tích → Xoá bộ đệm** cần xác nhận. Lượt kế tiếp phân tích lại. Lịch sử dọn và danh sách loại trừ được giữ riêng.

## Phím tắt

| Phím | Trong lưới ảnh |
|---|---|
| Space | Mở hoặc đóng xem nhanh |
| ← / → | Chuyển ảnh |
| ↑ / ↓ | Chuyển nhóm |
| K | Đặt bản giữ |
| Return | Chọn hoặc bỏ chọn |
| ⌘A | Chỉ chọn bản dư đủ điều kiện trong Ảnh trùng lặp |
| ⌘Delete | Mở danh sách duyệt |
| Esc | Đóng lớp đang xem |

Khi nhập văn bản, phím thuộc về ô nhập. Trong hộp xác nhận dọn, Return và Esc huỷ xác nhận, Space không thực thi. Bạn phải bấm nút xác nhận để tiếp tục.

Xem [báo cáo kiểm chứng M10](reports/m10.md) để biết giới hạn của bản thử.
