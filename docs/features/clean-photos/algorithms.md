# Thuật toán và phương pháp đánh giá

[Kiến trúc](architecture.md) · [An toàn](data-safety.md) · [Bộ dữ liệu](test-plan.md)

## 1. Chuẩn hoá và phân loại đầu vào

- Tệp dùng định danh volume và định danh tài nguyên trên volume. Nếu không ổn định, chỉ dùng định danh tạm trong phiên, không tái sử dụng cache giữa các lượt và không ghi khi thiếu khả năng xác minh. Liên kết cứng được loại trước khi nhóm. Các gốc lồng nhau cùng trỏ tới một tệp được hợp nhất.
- Photos dùng ngữ cảnh thư viện và localIdentifier. Bỏ dữ liệu cũ khi đổi thư viện. Đọc đúng [tài nguyên ảnh gốc](https://developer.apple.com/documentation/photos/phassetresourcetype), không dùng ảnh đại diện hoặc bản render hiện tại để kết luận trùng. Thư viện có nhiều tài nguyên không rõ quan hệ thì chỉ xem.
- Kiểm tra định dạng thực và khả năng giải mã thumbnail bằng ImageIO. Từ chối tệp rỗng, giả đuôi, mất dữ liệu hoặc bị lỗi trong lúc giải mã. Gắn cờ RAW, dữ liệu ghép và tệp phụ cùng tên gốc như XMP, AAE hoặc phần MOV của Live Photo. Nhận cả hai cách đặt tên: bỏ đuôi ảnh (`IMG_1.xmp`) và giữ nguyên tên ảnh như darktable, digiKam (`IMG_1.JPG.xmp`). Dùng cùng một quy tắc khi quét và khi kiểm tra ngay trước lúc chuyển vào Trash. Không di chuyển tệp phụ tự động.
- Phiên bản tệp gồm định danh, số byte, thời điểm thay đổi nội dung và metadata với độ phân giải hệ thống cung cấp. Photos dùng thời điểm chỉnh sửa, tập tài nguyên, cờ bảo vệ và phiên bản thuật toán. Thiếu dấu hiệu tin cậy thì không dùng lại kết quả. Dấu hiệu này không thay thế xác minh byte.

## 2. Trùng chính xác

1. Chia tập theo loại tài nguyên và phạm vi Tệp hoặc Photos. Lọc các kích thước khác nhau đã biết. Khi có mục chưa biết kích thước, vẫn phải xét nó với mọi kích thước phù hợp sau khi đọc. Không loại sớm một tệp vì nó là tệp duy nhất có kích thước đã biết.
2. Đọc theo khối, mặc định 1 MiB cho FileHandle. Cập nhật [SHA-256 theo luồng](https://developer.apple.com/documentation/cryptokit/hashfunction/update%28data%3A%29), đếm byte với số nguyên 64 bit, kiểm tra huỷ ở mỗi khối. PhotoKit dùng khối callback theo thứ tự và chỉ chốt sau callback hoàn tất thành công. Bỏ kết quả đọc ngắn, lỗi giữa chừng hoặc nguồn bị thay.
3. Lập bảng theo cặp số byte và SHA-256. Cache hợp lệ có thể giảm lượt tính băm. Khi có từ hai ứng viên, so byte nguyên bản theo luồng với đại diện từng lớp để tách cả trường hợp va chạm. Không phụ thuộc biên các khối trùng nhau. Nếu không thể so toàn bộ trong giới hạn tài nguyên, đưa vào chưa xác minh. Không ghi bản gốc ra đĩa tạm.
4. Với từng lớp, tạo nhóm khi có ít nhất hai mục cùng nguồn dọn. Khi cả hai nguồn tham gia, tạo thêm kết quả đối chiếu chỉ đọc. Mỗi bên phải tự có bản giữ nếu dọn.
5. Bản giữ mặc định theo thứ tự ưu tiên giảm dần gồm bản người dùng chỉ định, bản đủ điều kiện làm chứng, bản trên ổ của máy, bản được bảo vệ, bản có ngày tạo cũ nhất, sau đó định danh tăng dần. Ổ của máy là ổ chứa thư mục người dùng hoặc ổ gắn trong không tháo được. Ổ USB, thẻ nhớ, ảnh đĩa và máy chủ có thể mất kết nối, nên bản cuối cùng trên máy không bị đề nghị dọn chỉ vì ở đó có bản cũ hơn. Ngày không biết xếp sau ngày đã biết. Nếu không có bản giữ hợp lệ, cả nhóm chỉ xem. Các bản được bảo vệ khác luôn bị khoá.
6. Sắp xếp nhóm theo tổng byte dư đủ điều kiện giảm dần rồi định danh tăng dần. Mã nhóm ổn định theo loại, nguồn, danh sách ID và phiên bản thành viên đã sắp. Không dùng chỉ số vị trí trong lưới làm định danh.
7. Khi ghi, đọc mới đích và bản giữ, kiểm tra phiên bản, so lại băm với lúc duyệt và xác minh byte với nhau. Không tin cờ “đã xác minh” trong SQLite. Quy tắc này áp dụng cả khi chỉ có một đích còn lại.

Bình thường lập bảng tuyến tính theo số mục, cộng chi phí đọc byte và sắp xếp. Nhóm n bản thực sự giống nhau cần n−1 phép so với đại diện ở bước xác minh. Nếu nguồn cung cấp dữ liệu nhanh hơn phía so sánh, giữ hàng đợi hữu hạn, huỷ yêu cầu khi vượt giới hạn và báo chưa xác minh. Không bỏ khối rồi kết luận hai luồng bằng nhau.

### Ví dụ nghiệm thu

| Dữ liệu | Nhóm dọn | Đối chiếu |
|---|---|---|
| A, B trong hai thư mục, C trong Photos, mỗi bản 4 MB giống hệt | Một nhóm A/B. Chỉ một đích 4 MB khi không có khoá. | Cặp liên nguồn chỉ xem, tổng ba mục 12 MB. |
| A trong Finder và C trong Photos giống hệt | Không có nhóm dọn | Có ở cả hai nơi. |
| A và B khác byte nhưng fake hasher trả cùng kết quả | Không gộp A/B | Không ghi nhận khớp. |
| C chỉ có thumbnail cục bộ, không đối chiếu được | C không đủ điều kiện | Hiện chưa xác minh. Không khẳng định A chỉ có ở Finder. |

## 3. Đối chiếu và thống kê

Chỉ dùng quan hệ trùng chính xác để xác nhận “Có ở cả hai”. Ghép theo lớp byte, không nhân số cặp khi một bên có nhiều bản sao. Với mục không khớp, nếu bên kia còn gốc chưa quét xong, quyền hạn chế hay tài nguyên chưa xác minh có thể khớp, trả về “Chưa xác minh”. Chỉ sau khi so hết phạm vi mới kết luận “Chưa thấy trong phạm vi đã quét”. CP-211 bổ sung bộ lọc hai chiều và chi tiết độ đầy đủ.

Tính tổng theo tập định danh duy nhất. Dung lượng dư là tổng byte các đích đủ điều kiện sau khi trừ bản giữ và mục khoá. Dung lượng đã chọn là tổng các đích hiện hành. Nếu có kích thước thiếu, hiển thị tổng đã biết và số chưa biết riêng. Dùng byte thập phân cho bộ lọc và báo cáo. Không tính số byte logic là dung lượng vật lý được giải phóng.

## 4. Tương đồng và chất lượng sau v1.0

Thông số dưới đây là **điểm khởi đầu để hiệu chỉnh**, phải ghi cấu hình đã đo ở M7/M8. Tất cả các nhánh này chỉ tạo gợi ý.

- Chuẩn hoá hướng EXIF, tỉ lệ và không gian màu. Tạo thumbnail cạnh dài tối đa 512 px. Tính pHash 64 bit từ ảnh xám 32 × 32 qua DCT tần số thấp. Dùng khoảng cách Hamming để đề cử, không kết luận trùng byte.
- Lấy ứng viên từ hợp của cùng mã burst, ảnh liền kề trong 5 giây và các cụm lân cận pHash theo dải bit. Dùng 9 dải rời nhau (8 dải 7 bit và dải trên cùng 8 bit) và chặn cụm quá lớn bằng cách giữ tối đa 64 ứng viên gần nhất theo Hamming, sau đó thời gian và ID. Dùng cửa sổ tìm kiếm nhị phân cho dải phổ biến, không quét toàn bộ từng cặp. Ghi tỉ lệ bỏ sót ở bước tạo ứng viên riêng.
- So [Vision Feature Print](https://developer.apple.com/documentation/vision/vngenerateimagefeatureprintrequest) cùng phiên bản. Không trộn khoảng cách khác revision. Xếp nhóm theo đại diện cố định, mọi thành viên phải qua ngưỡng với đại diện. Nếu A gần B và B gần C nhưng A xa C, không tự gộp cả ba theo bắc cầu.
- Trên tập hiệu chỉnh tách biệt, chọn ngưỡng Chặt, Vừa, Rộng theo thứ tự khoảng cách tăng dần. Chặt ưu tiên precision ≥ 98%, Vừa tối đa recall khi precision ≥ 95%, Rộng tối đa recall khi precision ≥ 90%. Chốt và lưu theo revision trước khi đo tập kiểm định. Không công bố khi mức Vừa không đạt NFR-04.
- Độ nét dùng phương sai Laplacian trên ảnh xám cùng cỡ qua [Accelerate](https://developer.apple.com/documentation/accelerate/convolution). So toàn ảnh với vùng chủ thể, tránh kết luận từ nền trơn. Histogram 256 mức đo tỉ lệ pixel vùng 0–4 và 251–255. Thiếu chủ thể hoặc độ tương phản không đủ để đo thì hạ độ tin cậy, không tự chọn dọn.
- Điểm gợi ý ban đầu gồm [thẩm mỹ](https://developer.apple.com/documentation/vision/calculateimageaestheticsscoresrequest) 35%, nét 25%, [khuôn mặt](https://developer.apple.com/documentation/vision/detectfacecapturequalityrequest) 20%, độ phân giải 10%, phơi sáng 10%. Chuẩn hoá mỗi tín hiệu về 0–1 theo tập hiệu chỉnh. Nhiều mặt lấy trung vị. Tín hiệu thiếu bỏ trọng số và chia lại theo tổng còn lại. Không có tín hiệu phân biệt thì không đưa ra lý do giả. Điểm bằng nhau ưu tiên ngày tạo cũ hơn rồi ID. Không nhận diện danh tính.
- Lưu lựa chọn bỏ qua theo chữ ký nhóm. Mục bị sửa, thay đổi thành viên hoặc revision làm mất hiệu lực. Chọn giữ thủ công luôn ưu tiên. Khi người dùng đánh dấu ảnh gần giống, kiểm tra phiên bản và băm riêng từng ảnh khi ghi, xác minh bản giữ còn nguyên. Không áp dụng điều kiện hai ảnh phải giống byte cho quan hệ gần giống.

## 5. Phân loại sau v1.0

Cờ screenshot từ [PhotoKit](https://developer.apple.com/documentation/photos/phassetmediasubtype) hoặc metadata hệ thống. Tuổi tính bằng ngày lịch giữa ngày chụp và ngày quét, dùng ngày tạo nếu thiếu ngày chụp. “Cũ hơn 7 ngày” loại đúng ngày thứ 7. Ngưỡng ảnh và video lớn tính cả giá trị bằng ngưỡng.

OCR chỉ chạy theo yêu cầu, tìm trên bản chuẩn hoá Unicode, gấp hoa thường, dấu và đ/Đ. Giữ văn bản trong phiên. Barcode chỉ gắn cờ hiện diện. Văn bản thành nhiều dòng có bố cục trang là ứng viên tài liệu. Hoá đơn cần từ khoá giao dịch kèm số tiền và dấu hiệu ngày hoặc người bán. Không dùng OCR hay nhận diện đối tượng để quyết định xoá. Video độc lập qua quy trình xác minh byte như ảnh, không dùng frame đại diện.

## Thông số đang thử nghiệm ở M7

- Phiên bản thuật toán 1, Vision Feature Print revision 2, 768 Float. Chọn giá trị pHash nhỏ nhất trong bốn góc quay bội 90° để định hướng đầu vào đặc trưng. Chấm chất lượng trên ảnh đúng hướng ban đầu. Mẫu xám đồng nhất có pHash 0. Không dùng pHash thay Vision khi thiếu đặc trưng.
- Mỗi ảnh thuộc về gốc đầu tiên theo thứ tự khoá nguồn. Mỗi SHA-256 mới đọc chỉ đóng góp một đại diện trong gốc. Hợp ứng viên từ burst, thời gian chụp và 9 dải pHash. Dải đông dùng cửa sổ tối đa 64 mục quanh vị trí tìm nhị phân. Xếp theo burst, Hamming, chênh lệch thời gian và ID, giữ tối đa 64 đối tác. Phép tìm gần đúng có thể bỏ sót cặp, nhất là ở cụm đông.
- Khoảng cách Euclid dùng Accelerate. Ngưỡng Chặt 0,24, Vừa 0,38 và Rộng 0,54 **chưa được hiệu chỉnh trên F-AI**. Duyệt theo ID ổn định, chỉ nhận thành viên đủ gần đại diện đầu tiên. Mỗi ảnh thuộc nhiều nhất một nhóm ở mỗi mức. Khi mở ngưỡng, thành viên có thể chuyển nhóm.
- Chuỗi ước tính cần thời gian chụp PhotoKit hoặc EXIF trong 5 giây so với đại diện cùng bằng chứng hình ảnh. Không suy từ giờ tạo tệp. Khi EXIF thiếu múi giờ, so theo giờ ghi trên máy ảnh. Mã burst chung ưu tiên hơn ước tính.
- Chuẩn hoá thẩm mỹ từ −1…1 về 0…1, khuôn mặt lấy trung vị, độ phân giải bằng căn bậc hai của tỷ số pixel so với 48 MP và chặn ở 1. Điểm phơi sáng là phần pixel ngoài hai vùng cắt trên mẫu xám 256 × 256. Cảnh báo nếu từng vùng chiếm ít nhất 5%. Tính lại trọng số 35/20/10/10 theo tín hiệu sẵn có. Chưa đưa độ nét M8 vào. Chỉ nêu tối đa hai ưu điểm có số đo vượt mọi ảnh còn lại.

## Tham số bản thử M8

- CP-105 dùng thumbnail tối đa 512 px. Yêu cầu cạnh ngắn tối thiểu 96 px và cạnh dài tối thiểu 192 px. Chuẩn hoá cạnh dài về 256 px, giữ tỷ lệ, làm tròn xuống số chẵn và yêu cầu cạnh ngắn sau chuẩn hoá ≥ 64 px. Chuyển xám 8 bit, tính Laplacian bốn láng giềng bằng Accelerate vDSP, loại khung biên 1 px. Đo phương sai trên toàn ảnh và lưới 4 × 4. Chỉ xét ô có phương sai độ sáng ≥ 144. Nếu phương sai Laplacian lớn nhất trong các ô này dưới 1, coi là thiếu tín hiệu.
- Gọi V là phương sai toàn ảnh, D là phương sai lớn nhất của ô đủ tương phản. Chỉ gắn cờ nghi mờ khi V < 80 và D < 160. Đây là phép đo vùng có chi tiết, không xác định danh tính hay phân đoạn chân dung. Độ nét dùng trong gợi ý giữ là min(1, max(V, D / 2) / 320). Trọng số thẩm mỹ, nét, mặt, độ phân giải và phơi sáng lần lượt 35/25/20/10/10, chia lại theo các tín hiệu có sẵn. Ngưỡng tạm dựa trên ảnh dựng, chưa hiệu chỉnh trên bộ ảnh thực được gắn nhãn.
- CP-201 lấy cờ photoScreenshot của PhotoKit. Với tệp, đọc thuộc tính Spotlight kMDItemIsScreenCapture từ descriptor đã kiểm tra nếu có, nếu thiếu thì truy vấn Spotlight theo URL trong phạm vi quét. Không phân loại theo tên. CP-202 dùng đầu ngày địa phương, trừ số ngày bằng Calendar rồi so sánh nghiêm ngặt. Nhóm thiếu ngày tách riêng. CP-207 so sánh số byte gốc theo ngưỡng bao gồm cả điểm biên, bỏ mục thiếu dung lượng. Sắp theo byte giảm dần, ngày mới trước và ID ổn định.

## M9 · Quy tắc phân loại và đối chiếu

1. Đọc danh sách mã ngôn ngữ từ yêu cầu Vision ở mức accurate. Chọn tiếng Việt và tiếng Anh theo mã ngôn ngữ mà máy trả về. Gấp hoa thường, dấu và độ rộng Unicode, thay đ bằng d, gộp khoảng trắng, tìm chuỗi con. QR và các mã còn lại có hai nhãn hiện diện riêng.
2. Tài liệu cần ít nhất ba dòng có chữ rộng từ 15% khung hình và khoảng cách giữa tâm dòng cao nhất với thấp nhất từ 20% chiều cao. Hoá đơn cần từ khoá giao dịch, biểu thức số tiền, thêm ngày hoặc từ chỉ người bán. Đây là gợi ý có thể gỡ trong phiên. Chưa đo độ chính xác trên ảnh đời thực.
3. Thư mục nhận MOV, MP4 và M4V có header phù hợp và track hình. Bỏ MOV cùng tên gốc với ảnh trong cùng thư mục và video có metadata định danh nội dung QuickTime. Cách lọc thận trọng có thể bỏ sót phim độc lập. Apple Photos loại tài nguyên pairedVideo. Ngưỡng lớn tính bằng byte thập phân, mặc định 100.000.000. Ngưỡng không ảnh hưởng nhóm trùng.
4. Băm SHA-256 theo luồng và đối chiếu lại từng byte khi trùng mã băm. Không gộp video với ảnh hay ghép nhóm dọn giữa thư viện và tệp. Ảnh đại diện chỉ phục vụ xem trước.
5. Bộ lọc lấy giao của ngày lịch theo múi giờ hiện tại, định dạng UTI, tư cách thành viên nguồn và số byte tối thiểu. Mục thiếu metadata bắt buộc bị loại khỏi kết quả lọc. Chỉ hiển thị chưa thấy theo một chiều khi phía đích đủ phạm vi và bản nguồn đọc được.

## M10 · Bản dư mới theo lịch

Chỉ đối chiếu lượt quét chính xác hoàn thành, không có lỗi hoặc ảnh chưa xác minh. Mỗi nhóm phải có cùng cặp SHA-256 và kích thước dương đã xác minh ở tất cả thành viên. Khoá thống kê là giá trị băm phân biệt miền tệp và miền Apple Photos. Với mỗi khoá, cộng số thành viên trừ một. Tổng thông báo là tổng của `max(0, hiện tại − trước đó)` theo từng khoá. Lượt hợp lệ đầu tiên so với 0. Lưu mốc mới kể cả khi số lượng giảm. Huỷ hoặc kết quả một phần không thay mốc.

Thay bản giữ hoặc đổi thứ tự không sinh thông báo. Đổi danh sách nguồn chỉ giữ mốc của miền còn được chọn. Cơ chế này phát hiện tăng số lượng, không nhận ra việc thay một bản bằng một bản khác có cùng byte khi số lượng giữ nguyên. Tắt lịch xoá toàn bộ mốc.

## M15 · Tìm ứng viên phiên bản 3

Tám bit khác nhau chỉ có thể làm thay đổi tối đa tám dải. Hai mã cách nhau tối đa tám bit vì thế có ít nhất một dải chung trước khi giới hạn cửa sổ. Thứ tự thời gian và tìm kiếm nhị phân dùng cùng cặp khoá gồm thời điểm và vị trí trong danh sách đã sắp xếp theo ID. Điều này giúp lấy được các ảnh lân cận khi nhiều tài nguyên trùng thời điểm. Trần 64 và ngưỡng vector vẫn áp dụng. Khi đổi cách chia dải, các cặp khác hơn tám bit có thể thay đổi tư cách ứng viên. Không bảo đảm recall trên thư viện lớn.

Bộ đo đánh giá khả năng tìm ứng viên bằng cách chạy lại cùng chỉ mục trên một thư mục có SHA-256 duy nhất. Đếm cặp dương vắng mặt sau cửa sổ và xếp hạng, trước khi loại ảnh đã gán nhóm. Thành viên cùng nhóm có thể được nối qua đại diện, vì thế số cặp vắng mặt ở bước này không nhất thiết bằng FN. Độ chính xác và độ bao phủ cuối lấy từ các nhóm đầu ra.
