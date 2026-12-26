# Chính sách an toàn dữ liệu

[Trang duyệt](README.md) · [Ca thử đối kháng](test-plan.md) · [Quyết định 003](decisions/003-deletion-policy.md)

Mọi đường vào gồm nút, phím tắt, Command Palette, Island và lịch quét đều tuân thủ cùng chính sách. Kiểm tra được thực thi trong Core kể cả khi UI bị bỏ qua.

## Điều kiện bắt buộc

| ID | Quy tắc | Bằng chứng cần thấy |
|---|---|---|
| SAFE-01 | Chỉ dọn sau thao tác chủ động | Mở trang, quét, lập chỉ mục, lịch và nhận thông báo tạo 0 lệnh ghi ảnh. |
| SAFE-02 | Khởi tạo không chọn | Lần đầu, quét lại, đổi nguồn, khôi phục từ cache hoặc mở lại sau thoát đều có tập chọn rỗng. |
| SAFE-03 | Chọn thông minh chỉ cho trùng chính xác | Chặn cả nút và phím tắt trên nhóm gần giống, ảnh mờ, tài liệu, kết quả chéo nguồn hoặc chưa xác minh. |
| SAFE-04 | Luôn còn bản hợp lệ | Mọi nhóm bị tác động còn một mục khác đích, cùng nguồn, đọc được và được kiểm tra lại. Chặn chọn cả nhóm, kể cả qua nhiều danh mục. Mặc định, bản giữ nằm trên ổ của máy trước ổ ngoài. |
| SAFE-05 | Xác nhận có phạm vi | Chỉ chấp nhận đồng ý rõ ràng cho đúng nguồn và đúng kế hoạch. Huỷ, đóng, đổi lựa chọn, xác nhận cũ hoặc nhấn đúp không phát thêm lệnh. |
| SAFE-06 | Chỉ chuyển tệp vào Trash | Gọi FileManager.trashItem. Từ chối hoặc không hỗ trợ Trash là thất bại. Không gọi removeItem, Finder hay lệnh shell thay thế. |
| SAFE-07 | Chỉ dùng PhotoKit để thay đổi thư viện | Chỉ gọi yêu cầu xoá tài sản đã kiểm tra qua performChanges. Không sửa file gốc qua đường dẫn, không dọn album Đã xoá gần đây. |
| SAFE-08 | Không quét bên trong thư viện | Bỏ qua .photoslibrary, kể cả chữ hoa khác nhau, chọn trực tiếp, chọn thư mục con, đi qua đường dẫn khác hoặc duyệt từ thư mục cha. |
| SAFE-09 | Chỉ dùng dữ liệu cục bộ | Tắt network access cho PhotoKit ở cả thumbnail và bản gốc. Bỏ qua placeholder đám mây chưa có dữ liệu cục bộ trước khi mở. |
| SAFE-10 | Xác minh lại khi ghi | Kiểm tra lại định danh, phiên bản, quyền, điều kiện bảo vệ và nội dung gốc của từng đích và bản giữ. Với nhóm trùng chính xác, so lại byte giữa hai bản. Từ chối nếu thay đổi dù tên, ngày và kích thước trùng. |
| SAFE-11 | Bảo vệ đường dẫn | Chặn liên kết tượng trưng ở mọi cấp, tệp nhiều hard link, alias, gói ứng dụng, gốc ngoài phạm vi, đường dẫn hệ thống và volume thay thế. |
| SAFE-12 | Bảo vệ tài sản đặc biệt | Mặc định chỉ xem Favorites, RAW, Live Photos, ảnh đã sửa, ảnh burst phức hợp, mục có sidecar (`IMG_1.xmp` hoặc `IMG_1.JPG.xmp`), tài sản ẩn, chia sẻ hoặc tham chiếu không an toàn. Không có nút bỏ bảo vệ trong v1. |
| SAFE-13 | Áp dụng whitelist hiện hành | Dùng CleanerWhitelistService.protectsRemoval(of:) và loại trừ người dùng trước khi liệt kê ứng viên và trước khi ghi. Có tệp whitelist mà không đọc được thì coi như mọi mục đều được bảo vệ: không quét, không dọn, và báo rõ tệp nào cần sửa. |
| SAFE-14 | Đối chiếu chéo nguồn chỉ đọc | Không dùng bản giữ thuộc nguồn dọn còn lại. Không tạo kế hoạch từ kết quả đối chiếu. |
| SAFE-15 | Tách đường dọn hệ thống | Quick Clean, System Cleaner và lịch quét không nhận kế hoạch dọn ảnh. Không mở rộng danh sách đường dẫn được phép xoá của System Cleaner. |
| SAFE-16 | Hạch toán từng mục | Mỗi đích có đúng một kết quả cuối. Không báo thành công khi chưa có bằng chứng. Không cộng phần thất bại vào byte đã xử lý. |
| SAFE-17 | Giữ riêng tư | Không ghi ảnh, OCR, QR, tên tệp, đường dẫn, ID Photos, dấu băm hay đặc trưng ảnh vào telemetry, thông báo hệ thống hoặc log lỗi. |
| SAFE-18 | Không chắc chắn thì dừng | Chưa chứng minh được quyền, nguồn, tính độc lập, tính toàn vẹn hay bản giữ thì khoá mục và nêu lý do. Không thử lại thao tác ghi tự động. |

## Thứ tự xử lý một lượt

1. **Chọn.** Loại mục bị khoá khỏi các đích. Chuẩn hoá định danh trên toàn bộ lựa chọn. Bản giữ có khoá vẫn có thể làm bằng chứng khi là bản gốc độc lập, đọc được và có nội dung tương ứng. Không dựa vào ảnh tham chiếu chưa rõ nguồn.
2. **Xem lại.** Hiển thị đầy đủ đích và nơi lưu bản giữ trong nhóm. Khi đổi nguồn hoặc bộ lọc ảnh hưởng đến lựa chọn, xoá lựa chọn bị ẩn, huỷ bản duyệt và cập nhật tổng. Không có nút dọn tất cả nguồn cùng lúc.
3. **Xác nhận.** Chụp kế hoạch bất biến cho một nguồn. Tách xác nhận trong Zenith khỏi hộp thoại hệ thống. Bất kỳ từ chối nào đều ngừng thao tác tương ứng. Không cho phép xác nhận tự động bằng timer hay phím mặc định.
4. **Kiểm tra cuối.** Ràng buộc từng đích với định danh và phiên bản đã duyệt. Nếu bản giữ mất, khoá cả nhóm còn lại. Nếu một đích đổi, bỏ qua đích đó. Thay đổi quyền hoặc phạm vi nguồn thì dừng phần nguồn bị ảnh hưởng. Không tự đổi sang bản giữ khác sau khi người dùng đã duyệt.
5. **Ghi.** Tuần tự với tệp. Với Photos dùng một giao dịch cho các đích cùng nguồn còn hợp lệ sau kiểm tra, xác minh lại danh sách ID ngay trước khi gửi. Nếu tình trạng thay đổi khiến danh sách đã duyệt không còn đúng, không thêm mục thay thế. Không chuyển sang phương thức khác khi thất bại.
6. **Đối soát.** Phân loại thành công, đã bỏ qua, người dùng huỷ, lỗi và chưa rõ kết quả. Nếu không biết một giao dịch đã hoàn thành chưa, yêu cầu quét lại, không gửi lặp. Không hứa hoàn tác cho nhiều nguồn. Phiên sau không phục hồi lệnh đang dở.

## Những giới hạn phải làm rõ trước M5

**Tệp.** Đối chiếu volume và định danh tệp khi mở, không theo symlink, kiểm tra cả thư mục cha và trạng thái sau khi đọc. Kiểm tra lại ngay trước khi chuyển vào Trash, phối hợp truy cập tệp khi có thể. Kiểm tra đường dẫn và thao tác Trash không phải một giao dịch nguyên tử. Phải thử thay tệp ở các điểm chuyển tiếp. Khi không thể ràng buộc đúng đích, từ chối ghi và ghi rõ giới hạn trong báo cáo.

**Photos.** Một mục trên giao diện Photos có thể [tham chiếu tới tệp bên ngoài](https://support.apple.com/en-euro/guide/photos/pht1ed9b966d/12.0/mac/27). Không suy ra “đã sao lưu” từ hai kết quả, tên file, hash hay thumbnail. Không coi quyền xoá là bằng chứng về quyền sở hữu hoặc phạm vi chia sẻ. Nếu phát hiện hoặc nghi ngờ liên hệ tham chiếu mà chưa chứng minh độc lập, chặn cả đích liên quan trong Finder. Không quét thư viện ngoài quyền đã cấp. Trong chế độ chỉ thư mục, nêu rõ không thể kiểm tra các liên kết của thư viện chưa được phép đọc. M2 phải ghi những trường hợp còn mơ hồ và kiểm tra bằng thư viện tách biệt trước khi cho ghi.

**Metadata.** Cùng dãy byte ảnh không đảm bảo hai mục có cùng album, chú thích, tag hoặc lịch sử. Cảnh báo điều này trong bước duyệt. Trạng thái bảo vệ không xác định hoặc có tài nguyên phụ chưa được phân loại thì khoá. Không mô phỏng chức năng Merge của Photos.

**Đồng bộ.** Không cho phép tải bản gốc tự động. Đây là giới hạn của quá trình quét. [Thay đổi qua iCloud Photos](https://support.apple.com/guide/icloud/delete-and-recover-photos-and-videos-mm08b49040b5/icloud) vẫn có thể lan sang thiết bị khác sau khi xác nhận. Không cam kết số ngày khôi phục hay dung lượng sẽ trống ngay.

## Sau v1.0

Từ M7, ảnh tương tự chỉ được đánh dấu bằng tay và vẫn cần bản giữ trong nhóm. Danh mục đơn lẻ như ảnh mờ, ảnh lớn, screenshot và hoá đơn chỉ phân loại, xem và lọc. Chỉ cho phép dọn khi mục thuộc một nhóm có bản giữ hợp lệ và người dùng duyệt trong nhóm đó. Dọn bản duy nhất sẽ cần đặc tả và phê duyệt thay đổi SAFE-04 riêng.

## Kiểm tra riêng cho ảnh tương tự ở M7

Không dùng kết quả Vision, pHash, điểm chất lượng hoặc cache để cấp quyền ghi. Nhóm tương tự yêu cầu cùng gốc, mỗi mục có SHA-256 từ lượt đọc hiện tại. Chỉ nhận đích được chọn tay trong nhóm đang hiển thị. Không có nút chọn hàng loạt. Khoá bảo vệ, liên kết Photos chưa xác minh và danh sách trắng tiếp tục có hiệu lực. Trang đối chiếu chỉ xem.

Kế hoạch cho ảnh tương tự có hai mã băm 32 byte riêng. Khi ghi, kiểm tra lại phiên bản, độ dài và SHA-256 của cả hai ảnh, sau đó kiểm tra liên kết đường dẫn lần cuối với cả hai descriptor còn mở. Với nhóm chính xác, vẫn kiểm tra từng byte bằng nhau và SHA-256. Chỉ dùng Trash cho tệp. Quyền ghi Apple Photos hệ thống tiếp tục bị khoá. Kiểm thử thư viện dùng nguồn giả và bộ ghi giả.

## Ba trang chỉ xem ở M8

Các trang ảnh màn hình, ảnh nghi mờ và ảnh dung lượng lớn dùng danh sách riêng. Mở trang sẽ bỏ lựa chọn và kế hoạch cũ, làm trống nhóm đang duyệt và chính sách chọn. Không có Smart Select, Keep, nút duyệt hay xác nhận. Lệnh chọn và tạo kế hoạch trong Core vẫn kiểm tra loại trang. File RAW, ảnh yêu thích và tài sản khoá có thể xuất hiện để xem thông tin.

Chỉ dùng cờ screenshot, kích thước và độ nét để phân loại. Một ảnh không có bản gốc cục bộ có thể vẫn có metadata để hiển thị. Khi quét độ nét, không phân tích ảnh chưa xác minh bản gốc chỉ vì đã có preview. Dữ liệu thumbnail không được ghi vào database.

## M9 · Phạm vi dữ liệu mới

- Quét mặc định không gọi OCR. Văn bản chuẩn hoá, từ khoá tìm và nhãn chỉ ở trong phiên. Đóng cửa sổ, thay nguồn hoặc quét lại sẽ bỏ các giá trị này. Kiểm tra lại tập ID được phép khi quyền Photos giới hạn thay đổi, kể cả khi trạng thái vẫn là limited. Mã không dẫn tới hành động mở URL. Không lưu payload hoặc văn bản vào SQLite hay chẩn đoán.
- Trang video, bộ lọc, nội dung và lịch sử không có quyền tạo kế hoạch dọn. Video dùng cùng quy tắc mở tệp cục bộ, kiểm tra liên kết, whitelist, phiên bản và ổ đĩa. AVFoundation được cấu hình chặn tham chiếu ngoài. PhotoKit tắt mạng cho luồng gốc và ảnh đại diện. Bản gốc chỉ trên mây không đóng góp vào danh sách video lớn cục bộ.
- Bảng `cleanup_history` trong `Application Support/Zenith/CleanPhotos/Reviews/index.sqlite` chỉ chứa thời điểm, cờ thư mục hoặc thư viện, số mục, các số đếm kết quả và tổng byte đã xử lý. Không có ID gốc, tên, đường dẫn hoặc ảnh. Xoá lịch sử là thao tác riêng có xác nhận, không thay đổi nhãn bỏ qua hoặc ảnh gốc. Huỷ trước khi duyệt không tạo dòng lịch sử.

## M10 · Lịch và thu hồi quyền

Lịch tắt mặc định. Cần quyền đầy đủ của các nguồn đã chọn tại lúc bật và lúc quét. Không xin quyền PhotoKit khi chạy nền. Bookmark tối thiểu có thể chứa thông tin đường dẫn cục bộ. Khi khôi phục, không hiện giao diện hoặc tự gắn ổ, kiểm tra lại định danh nguồn, hoãn nếu bookmark cũ hoặc ổ mất kết nối. Nguồn người dùng thêm sau không tự gia nhập lịch. Không chạy OCR, phân tích hình ảnh tương tự, video, Smart Select hay thao tác dọn từ lịch.

Thông báo dùng bảng tạm trong Zenith, chỉ chứa số bản dư mới. Kiểm tra mã phiên khi mở. Không ghi vào lịch sử thông báo của hệ thống. Gỡ nguồn huỷ kết quả xem, dấu chọn và thông tin xác nhận, bỏ nguồn khỏi lịch rồi xoá các dòng phân tích trùng, tương tự và độ nét của nguồn. Thu hồi quyền hệ thống do người dùng thực hiện trong Cài đặt hệ thống.

Chỉ mục v1 không thể phân biệt khoá băm của phiên Photos cũ với khoá thư mục. Khi mở lần đầu, v2 làm trống ba bảng dẫn xuất trong một giao dịch, giữ nguyên lịch sử và các nhóm đã bỏ qua. Bật SQLite secure_delete cho kết nối. Xoá bộ đệm có xác nhận chỉ tác động đến tệp SQLite thuộc chỉ mục phân tích và tệp phụ đã kiểm tra chủ sở hữu và liên kết. Không cam kết xoá vật lý trên ổ hay bản sao lưu.
