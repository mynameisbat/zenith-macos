# Yêu cầu và tiêu chí nghiệm thu

[Trang duyệt](README.md) · [Ma trận kiểm thử](traceability.md)

**Quy ước.** CP là yêu cầu tính năng, SAFE là điều kiện bắt buộc ở mọi mốc, NFR là yêu cầu chất lượng. Mã trong bảng dưới là mã chuẩn dùng xuyên suốt. Mỗi dòng là một điều kiện nghiệm thu quan sát được. Các quy tắc an toàn chi tiết nằm trong [data-safety.md](data-safety.md).

Một **mục** là một tài sản PhotoKit hoặc một tệp vật lý đã chuẩn hoá định danh. **Nguồn dọn** gồm hai loại độc lập, Tệp và Apple Photos. Tệp bao gồm các thư mục và ổ được chọn. **Trùng chính xác** yêu cầu cùng dãy byte của bản gốc đã đọc thành công. Một tài sản có thêm dữ liệu riêng có thể trùng phần ảnh gốc nhưng vẫn được bảo vệ. **Chưa xác minh** là trạng thái riêng, không tính là ảnh duy nhất hoặc đủ điều kiện dọn.

## v1.0 · Quét, duyệt và dọn bản sao

| ID | Chức năng | Đạt khi |
|---|---|---|
| CP-001 | Apple Photos | Chỉ hỏi quyền khi người dùng chọn thư viện hệ thống. Quét các ảnh mà PhotoKit cho phép, nêu rõ giới hạn hoặc từ chối. Thư mục vẫn dùng độc lập được. |
| CP-002 | Thư mục | Duyệt đệ quy các thư mục đã chọn. Nhận JPEG, PNG, HEIC, HEIF, TIFF, WebP, RAW đọc được qua ImageIO. Bỏ qua tệp hỏng và ghi số lỗi. |
| CP-003 | Nhiều nguồn | Bật, tắt, thêm, bỏ nhiều gốc cùng Photos. Mỗi tệp vật lý chỉ có một kết quả dù các gốc lồng nhau. |
| CP-004 | Ổ ngoài | Đọc ổ SSD, HDD, USB được chọn. Khi mất kết nối, báo nguồn gián đoạn, không áp dụng kết quả cũ lên ổ mới cùng tên. |
| CP-005 | Trùng chính xác | Nhận ra bản sao đổi tên. Từ chối trùng giả do cùng tên, kích thước, ảnh thu nhỏ hoặc mã băm va chạm. |
| CP-006 | Nhóm | Mỗi nhóm có ít nhất hai định danh khác nhau trong cùng nguồn dọn. Thứ tự ổn định khi đổi thứ tự đọc. |
| CP-007 | Chọn thông minh | Chỉ sau khi bấm, chọn các bản sao đủ điều kiện trong phạm vi hiển thị. Giữ nguyên ảnh khoá, ảnh giữ và các nhóm ngoài phạm vi. |
| CP-008 | Giữ bản | Mỗi nhóm có một bản giữ được chỉ rõ. Đổi bản giữ bỏ chọn bản mới, không tự chọn bản cũ. Chặn lựa chọn làm mất bản cuối. |
| CP-009 | Xem nhanh | Hiện ảnh đúng chiều, tên, nguồn, ngày, số pixel, loại, dung lượng và trạng thái bảo vệ. Thiếu trường nào hiển thị chưa biết. |
| CP-010 | So sánh | Hiện hai ảnh cùng nhóm, bản giữ bên trái. Đổi ảnh bên phải và đổi bản giữ không làm mất ngữ cảnh. |
| CP-011 | Tổng quan | Tách số mục, số nhóm, số bản dư đủ điều kiện, số mục chưa xác minh, tổng byte đã chọn theo nguồn. Không cộng lặp hoặc coi byte chưa biết là 0. |
| CP-012 | Xem lại | Liệt kê mọi mục định dọn theo nguồn và bản được giữ. Bỏ một mục cập nhật tổng và vô hiệu xác nhận cũ. |
| CP-013 | Dọn | Tách thao tác Tệp và Photos. Mỗi lượt có xác nhận đúng nguồn, kiểm tra lại và trả kết quả từng mục. Không có lệnh xoá vĩnh viễn. |
| CP-014 | Vòng đời quét | Hiện giai đoạn và số đã xử lý. Cho phép huỷ, quét lại. Bỏ sự kiện đến trễ, không dọn kết quả của lượt đã huỷ. |
| CP-015 | Quét tăng dần | Lượt sau dùng lại phân tích hợp lệ. Đổi nội dung, phiên bản thuật toán hoặc quyền phải vô hiệu dữ liệu bị ảnh hưởng. |
| CP-016 | Loại trừ | Tôn trọng whitelist, loại trừ của người dùng và cờ bảo vệ tại lúc quét lẫn lúc dọn. Cho biết lý do khoá. |
| CP-017 | Đối chiếu | Có cả hai nguồn thì hiển thị trùng ở hai nơi, chưa thấy bên còn lại và chưa xác minh. Không có thao tác dọn trong màn hình này. |
| CP-018 | Báo cáo | Kết thúc quét hoặc dọn có số thành công, bỏ qua, chưa xác minh, lỗi và lý do. Có thể quét lại, không tự thử lại lệnh ghi. |

Bản đầu chỉ quét ảnh tĩnh. Video đi kèm Live Photo là tài nguyên cần bảo vệ. Không tháo rời thành tệp dọn độc lập. Mở cửa sổ từ Cleaner và Command Palette ở M4 theo CP-301.

## v1.1–v1.2 · Ảnh tương tự và chất lượng

| ID | Chức năng | Đạt khi |
|---|---|---|
| CP-101 | Ảnh tương tự | Gom ảnh theo đặc trưng Vision trong từng nguồn. Loại các cặp đã trùng chính xác và đạt NFR-04. |
| CP-102 | Thay đổi kích thước | Dùng băm cảm nhận để tìm ứng viên khác độ phân giải rồi kiểm tra tương đồng. Không đặt nhãn trùng chính xác. |
| CP-103 | Bản chỉnh sửa | Có thể so sánh ảnh đã xoay, cắt hoặc chỉnh màu, giữ nhãn bảo vệ với tài sản đã chỉnh sửa. |
| CP-104 | Chuỗi chụp | Ưu tiên mã burst của PhotoKit. Khi chỉ có thời gian, cần thêm tương đồng hình ảnh và hiển thị là chuỗi ước tính. |
| CP-105 | Ảnh mờ | Gắn cờ nghi mờ khi đo được tín hiệu hợp lệ. Phân biệt mẫu rung tay với chủ thể rõ trên nền mờ trong tập chuẩn. |
| CP-106 | Ảnh nên giữ | Gợi ý tối đa một bản cho mỗi nhóm đủ dữ liệu, có thể bỏ gợi ý. Không đánh dấu dọn. |
| CP-107 | Khuôn mặt | Dùng điểm chất lượng khi phát hiện khuôn mặt. Không có khuôn mặt thì tính lại trọng số còn lại, không trừ điểm. |
| CP-108 | Phơi sáng | Hiển thị lý do khi mất chi tiết vùng sáng hoặc tối. Không tự chọn ảnh thiếu sáng có chủ đích. |
| CP-109 | Ngưỡng | Có ba mức Chặt, Vừa, Rộng. Đổi mức tái phân nhóm từ dữ liệu hợp lệ và xoá lựa chọn bị ảnh hưởng. |
| CP-110 | Giải thích | Hiện tối đa hai lý do dựa trên tín hiệu thực tế. Không suy diễn khi không có kết quả. |
| CP-111 | Bỏ qua | Ẩn nhóm đã xem qua các lần quét, có cách hiện lại. Thành viên hoặc phiên bản thay đổi thì nhóm xuất hiện lại. |
| CP-112 | Tự giữ | Lựa chọn giữ của người dùng ưu tiên hơn xếp hạng AI trong nhóm hiện tại. Không gỡ khoá an toàn. |

## v1.2–v1.3 · Phân loại, tìm kiếm và video

| ID | Chức năng | Đạt khi |
|---|---|---|
| CP-201 | Ảnh màn hình | Nhận cờ screenshot từ PhotoKit hoặc metadata Spotlight của tệp. Chỉ trùng mẫu tên chưa đủ để kết luận. |
| CP-202 | Tuổi ảnh | Lọc cũ hơn 7, 30, 90 ngày theo lịch địa phương. Hiển thị riêng ảnh thiếu ngày. |
| CP-203 | OCR | Tìm văn bản tiếng Việt và tiếng Anh trong ảnh đã phân tích, không phân biệt hoa thường và dấu. Không ghi nội dung OCR bền vững. |
| CP-204 | Mã QR, barcode | Đánh dấu ảnh có mã, không tự mở liên kết, không ghi giá trị mã vào log. |
| CP-205 | Tài liệu | Gợi ý nhãn tài liệu từ bố cục và văn bản, cho người dùng bỏ nhãn. |
| CP-206 | Hoá đơn | Gợi ý khi có tín hiệu giao dịch và số tiền. Một con số riêng lẻ không đủ. |
| CP-207 | Ảnh lớn | Lọc theo ngưỡng byte tuỳ chọn, mặc định 10 MB, sắp xếp giảm dần. Áp dụng cả ảnh khoá ở chế độ xem. |
| CP-208 | Video lớn | Lọc video độc lập, mặc định 100 MB. Không tính riêng chuyển động của Live Photo. |
| CP-209 | Video trùng | So sánh luồng gốc theo quy tắc trùng chính xác, bảo vệ video có thay đổi hoặc tài nguyên bổ sung. |
| CP-210 | Bộ lọc | Kết hợp ngày, định dạng, nguồn và dung lượng bằng phép giao. Không âm thầm dọn mục bị ẩn. |
| CP-211 | Chưa thấy ở nguồn kia | Lọc riêng từng chiều và hiện bằng chứng phạm vi quét. Không khẳng định thiếu nếu nguồn kia chưa đầy đủ. |
| CP-212 | Lịch sử | Xem thời điểm, loại nguồn, số mục và kết quả từng lượt dọn. Cho phép xoá lịch sử, không ghi tên hoặc ảnh. |

## v1.0 và v1.4 · Tích hợp Zenith

| ID | Chức năng | Đạt khi |
|---|---|---|
| CP-301 | Lối vào | Cleaner và Command Palette mở cùng một cửa sổ. Tìm được theo “Clean Photos”, “dọn ảnh”, “don anh”. Không khởi chạy quét hay xoá. |
| CP-302 | Dynamic Island | Mở cửa sổ, xem tiến trình hiện tại, không tạo bản sao bộ quét. Không hiển thị tên ảnh trên Island. |
| CP-303 | Drop Shelf | Thả thư mục vào hành động Clean Photos để quét chỉ đọc. Hiện rõ nguồn, từ chối gói thư viện và tệp không hợp lệ. |
| CP-304 | Lịch quét | Mặc định tắt. Quét chỉ đọc khi Zenith chạy và nguồn đã được cấp quyền. Không bật hộp thoại quyền nền hoặc chạy chồng lượt. |
| CP-305 | Thông báo | Sau lượt nền hoàn tất, chỉ báo số bản dư mới đã xác minh. Không báo lặp với cùng kết quả. Bấm để xem lại. |
| CP-306 | Bàn phím | Các phím trong đặc tả UX hoạt động đúng phạm vi cửa sổ, không chiếm nhập văn bản hoặc bỏ qua hộp xác nhận. |
| CP-307 | Bộ đệm | Xem dung lượng và xoá chỉ mục phân tích. Lượt sau tính lại, giữ nguyên ảnh và lựa chọn loại trừ. |
| CP-308 | Quyền riêng tư | Xem tình trạng quyền, tháo từng nguồn và xoá chỉ mục liên quan. Thu hồi quyền hệ thống qua System Settings. |

## Điều kiện chất lượng

| ID | Mục tiêu | Ngưỡng bắt buộc khi nghiệm thu |
|---|---|---|
| NFR-01 | Độ đúng bản sao | 100% cặp trùng chuẩn hợp lệ được phát hiện và 0 cặp sai. Tách các mục bị loại, không che lỗi bằng nhãn chưa xác minh. |
| NFR-02 | An toàn và riêng tư | 0 mục ngoài kế hoạch được tác động, 0 byte dữ liệu ảnh gửi tới dịch vụ ngoài. |
| NFR-03 | Độ phủ | 100% yêu cầu đến hạn có ca kiểm thử và bằng chứng đạt. Line coverage phần Core mới ≥ 90%. |
| NFR-04 | AI | Precision ≥ 95%, recall ≥ 85% trên cặp ảnh gắn nhãn độc lập ở mức Vừa. |
| NFR-05 | Huỷ | UI phản hồi trong 500 ms kể từ khi yêu cầu huỷ. Chưa được bắt đầu lượt mới khi công việc cũ chưa dừng an toàn. |
| NFR-06 | Bộ nhớ | Mức tăng RSS đỉnh ≤ 500 MB khi quét 10.000 ảnh mẫu. Đo cả lượt đầu và lượt có cache. |
| NFR-07 | Trải nghiệm | Giao diện co giãn, hai chế độ sáng tối, VoiceOver và đủ tám ngôn ngữ Zenith. |
| NFR-08 | Tương thích | Toàn app yêu cầu macOS 27.0+. SwiftPM, Mach-O, Info.plist và thông tin phát hành khớp nhau. Debug, release và hồi quy đạt trên macOS 27, không thêm phụ thuộc ngoài. |

Các ngưỡng trên là mục tiêu, chưa có kết quả thực nghiệm. [Kế hoạch kiểm thử](test-plan.md) quy định cách đo và cách báo cáo.
