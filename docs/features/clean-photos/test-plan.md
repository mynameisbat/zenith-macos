# Kế hoạch kiểm thử Clean Photos

[Ma trận truy vết](traceability.md) · [Công việc](tasks.md)

[M1](reports/m1.md) kiểm tra hợp đồng bằng dịch vụ giả và bộ dữ liệu F100. Các mã M1-01…14 là ca nền tảng bổ sung. Mỗi ca nghiệm thu đầy đủ bên dưới dùng mã CP-TEST trong tên hiển thị của Swift Testing và giữ tên hàm ổn định. Mỗi dòng có nhiều biến thể phải kiểm tra từng biến thể. Các test an toàn chạy độc lập với giao diện.

[M2](reports/m2.md) bổ sung các bộ kiểm thử nguồn thư mục, quyền Photos, điều phối và chẩn đoán. Các ca trên thư mục dùng cây tạm. Các ca PhotoKit dùng dịch vụ giả và đối tượng cấu hình SDK, không yêu cầu quyền trên máy thử.

[M3](reports/m3.md) dùng PhotoTree để thử đọc lại JPEG và PNG thật trong thư mục tạm. PhotoSamples tạo ổ USB và thư viện Photos mô phỏng. SQLite chạy với file tạm riêng cho từng ca. Chỉ tiêm mã băm giả vào test va chạm. Test xác minh byte phải qua cả khi đảo thứ tự và đổi ranh giới khối dữ liệu.

[M4](reports/m4.md) bổ sung kiểm thử lựa chọn, model và hành trình hai nguồn. Chạy thêm `./scripts/test_photo_ui.sh vi` để kiểm tra NSWindow ngoài màn hình, phím tắt và tạo ảnh chụp bằng fixture. Thay vi bằng mã ngôn ngữ cần thử. Script in đường dẫn thư mục tạm sau khi thành công.

[M5](reports/m5.md) bổ sung PhotoRemovalServiceTests và mở rộng các suite an toàn, đối chiếu, PhotoKit, hồi quy và E2E. Chạy từng suite độc lập. Các ca an toàn dùng thư mục tạm riêng và chạy tuần tự trong suite. Test giả lập điểm gửi lệnh và bộ điều phối, xác minh nội dung qua descriptor thật. Có ca gọi NSFileCoordinator trên hai tệp tạm với callback chỉ trả trạng thái huỷ. Không gọi Trash thật. Giao diện ngoài màn hình có chín trạng thái, gồm xác nhận và báo cáo cho mục bị bỏ qua. Thử hộp thoại và thay đổi Photos thật vẫn cần thư viện dùng một lần, bật chủ động.

[M6](reports/m6.md) thêm đối chiếu tập cặp, di chuyển thật giữa hai thư mục tạm, thử ảnh 8K, đo 30 lần huỷ và chạy kiểm tra ngoài màn hình cho 18 trạng thái. Chạy `scripts/test_photo_ui.sh --all` cho tám ngôn ngữ. Chạy `scripts/benchmark_photos.sh` để đo ba cặp lạnh, ấm trên F10K và một lượt F50K với kho SQLite tạm. Nguồn ảo cung cấp byte PNG đã tạo sẵn. Đo riêng đọc tệp qua ImageIO bằng F100 và 8K. Chạy `scripts/check_clean_photos.sh .build/photo-evidence` để kiểm tra số test đã thực thi, mã nghiệm thu, độ phủ và bản dịch. Trong CI, kiểm tra này bổ sung cho lượt chạy từng suite độc lập.

## Quy trình

1. Chọn yêu cầu đến hạn. Viết test chạy được với fake hoặc giao diện tối thiểu. Lưu lệnh, số ca và quan sát sai có chủ đích ở bước RED. Build hỏng vì thiếu module hoặc lọc trúng 0 test không chứng minh RED.
2. Viết lượng code nhỏ nhất để đạt GREEN. Chạy lại cùng đầu vào, refactor rồi chạy các suite liên quan. Cập nhật ma trận với tên hàm, mã phiên bản và bằng chứng thật.
3. Mỗi mốc phải có báo cáo theo [mẫu](tasks.md). Giữ riêng trạng thái chưa chạy, bị chặn, thất bại và đạt. Không thay kết quả thất bại bằng kết quả của một môi trường khác.
4. Kiểm tra UI thủ công bổ sung cho test model, không thay thế test Core. Chỉ kiểm thử PhotoKit có thay đổi trong môi trường dùng một lần được bật rõ ràng.

## Tầng và dữ liệu

| Tầng | Phạm vi | Nơi chạy |
|---|---|---|
| T1 | Hợp đồng kiểu, nhóm, lựa chọn, đồng hồ và chính sách thuần | Swift Testing, không cần màn hình |
| T2 | Biên định dạng, 8K, tệp lỗi, quyền và race | Tệp tạm, fake có điểm dừng điều khiển được |
| T3 | Adapter, SQLite, luồng byte, Vision | Thư mục riêng, SQLite tạm và tài nguyên mẫu |
| T4 | Từ chọn nguồn đến đối soát | Toàn bộ model với nguồn giả, Trash giả và PhotoKit giả |
| T5 | Toàn bộ SAFE và đường gọi bị giả mạo | Kiểm tra tập lệnh ghi và trạng thái byte trước/sau |
| T6 | Tốc độ, bộ nhớ, huỷ, cache | Máy macOS 27 được ghi nhận cấu hình |
| T7 | Layout, VoiceOver, phím và hộp thoại | Cửa sổ chỉ dùng fixture, hai giao diện |
| T8 | Build và hồi quy xuyên tính năng | CI theo từng suite và phiên desktop riêng |

- **F100** tạo 100 ảnh hợp lệ từ hạt giống cố định. 20 cặp giống byte, một nhóm 10 bản và 50 ảnh đơn. Đáp án có 21 nhóm, 29 bản dư, 65 cặp dương. Tách các tệp hỏng, khoá và va chạm giả khỏi tập chuẩn. Đáp án do trình tạo fixture ghi độc lập trước khi chạy thuật toán.
- **F1K** gồm 10 khối F100 khác nội dung giữa các khối. Chạy trên hai nguồn mô phỏng, gốc lồng nhau và một ổ mô phỏng. Bộ phụ có 101 bản sao, Unicode, cùng tên khác nội dung, cùng byte khác tên, ảnh biến đổi metadata, đổi kích thước và tệp 0 byte.
- **F10K và F50K** nhân lần lượt 100 và 500 khối độc lập. Ghi tổng byte thực tế, định dạng, tỉ lệ HEIC/JPEG/PNG và file lỗi riêng. Thêm thử ảnh 8K 7680 × 4320, không giữ cả bộ đệm 8K cho từng thumbnail.
- **F-LIB** cấp giả các quyền đầy đủ, hạn chế, chưa quyết định, từ chối, thu hồi, callback trễ, lỗi iCloud, kích thước nil, tài nguyên đôi, chia sẻ và tham chiếu. Fake trả byte theo nhịp khác nhau, có cờ theo dõi truy cập mạng.
- **F-AI** ảnh mẫu có quyền sử dụng và biến thể đã gắn nhãn. Tách theo cảnh gốc trước khi phân chia hiệu chỉnh và kiểm định. Khoá tập kiểm định có tối thiểu 200 cặp dương và 200 cặp âm, gồm cảnh gần giống, chủ thể khác, burst, nền mờ, thiếu sáng và screenshot khác chữ. Hai người rà nhãn bất đồng trước khi đo. Lưu nguồn, giấy phép, phiên bản tập và quy tắc gắn nhãn.
- Mỗi test có thư mục và UserDefaults riêng. Fake Trash di chuyển trong sandbox riêng của test, giả lập từ chối và ghi lại thao tác. Không truy cập ảnh cá nhân, không dùng Trash hệ thống, không đổi cài đặt máy.

## Danh mục test và tiêu chí quan sát

Cột mốc là thời điểm cần có bằng chứng đạt. Tiền tố CP-TEST theo sau là mã chức năng, hoặc SAFE/NFR và số tương ứng. Các mã minh hoạ ban đầu được đối chiếu trong [ma trận](traceability.md).

| Test ID | Mốc | Tầng | Suite | Dữ liệu, thao tác và kết quả bắt buộc |
|---|---|---|---|---|
| CP-TEST-001 | M2 | T3 | PhotoLibrarySourceTests | Mở trang rồi chọn Photos với từng quyền F-LIB. Trước khi chọn có 0 yêu cầu. Chỉ hỏi khi chưa quyết định, giới hạn đúng tập ID. Từ chối vẫn quét được thư mục. |
| CP-TEST-002 | M2 | T2 | PhotoFolderScannerTests | Duyệt ba tầng với đủ định dạng CP-002, tên Unicode, file rỗng, file cắt cụt, TXT đổi đuôi JPG. Danh sách hợp lệ đúng manifest, RAW khoá, lỗi đếm riêng. |
| CP-TEST-003 | M2 | T1 | PhotoAssetTests | Thêm gốc cha, con và cùng gốc hai lần cùng Photos. Một tệp vật lý chỉ có một ID. File cùng tên trên volume khác vẫn là hai mục. |
| CP-TEST-004 | M2 | T3 | PhotoFolderScannerTests | Tháo từng loại ổ giả giữa lúc đọc rồi gắn volume khác cùng tên. Báo gián đoạn, không dùng ID hay hash của volume cũ. |
| CP-TEST-005 | M3 | T2 | PhotoDuplicateDetectorTests | So F100 với đáp án. Thử cùng tên khác byte, cùng kích thước, resize, đổi EXIF, khác khối cuối, hash giả va chạm và hai luồng chia khối khác nhau. Chỉ byte giống mới gộp. |
| CP-TEST-006 | M3 | T1 | PhotoGroupingTests | Đảo thứ tự đọc 101 bản cùng byte. Luôn một nhóm, 100 bản dư, cùng ID và bản giữ, 100 so sánh đại diện ở bước xác minh. |
| CP-TEST-007 | M4 | T1 | PhotoSelectionPolicyTests | Bấm Chọn thông minh trên nhóm ba bản thường và một nhóm có khoá. Chọn đúng các đích nhìn thấy, không đụng bản giữ hay mục khoá. |
| CP-TEST-008 | M4 | T1 | PhotoSelectionPolicyTests | Đổi giữ sang bản đang được chọn. Bỏ chọn bản mới, bản cũ chưa chọn. Yêu cầu chọn hết bị chặn. |
| CP-TEST-009 | M4 | T7 | PhotoCleanerModelTests | Mở ảnh EXIF xoay 90°, đổi ảnh khi thumbnail cũ trả trễ. Hiện đúng hướng, ID và trường thiếu. Đóng trả focus. |
| CP-TEST-010 | M4 | T7 | PhotoCleanerModelTests | So nhóm ba ảnh, chuyển ứng viên, đặt lại giữ, trở về lưới. Hai ô đúng ID khác nhau và giữ đúng vị trí cuộn. |
| CP-TEST-011 | M4 | T1 | PhotoCleanerModelTests | Hai file và một tài sản Photos cùng 4 MB. Tổng 12 MB, dư 4 MB. Thêm tài sản không rõ dung lượng, phải hiện số chưa biết riêng. |
| CP-TEST-012 | M4 | T4 | PhotoCleanerE2ETests | Chọn hai nguồn có nhóm độc lập, bỏ một đích trong review. Chỉ hiển thị đúng đích còn lại, tổng mới, không còn xác nhận cũ. |
| CP-TEST-013 | M5 | T4 | PhotoCleanerE2ETests | Quét → chọn → duyệt → đồng ý Tệp. Chỉ fake Trash được gọi. Quét lại và đồng ý Photos, chỉ fake PhotoKit được gọi. Đối soát byte các bản giữ. |
| CP-TEST-014 | M2 | T3 | PhotoScanCoordinatorTests | Huỷ khi liệt kê, đọc giữa khối và chờ callback. Bắt đầu lại sau khi dừng. Kết thúc đúng một lần mỗi lượt, không nhận sự kiện cũ. |
| CP-TEST-015 | M3 | T3 | PhotoIndexStoreTests | Quét hai lần, thay một tệp, đổi revision, huỷ transaction, mở schema cũ và cache hỏng. Đếm lần tính băm, không dùng dữ liệu lỗi, luôn kiểm tra mới trước ghi ở M5. |
| CP-TEST-016 | M2 | T2 | PhotoFolderScannerTests | Bảo vệ thư mục con “Keep”, giữ thư mục “Keeper” trong phạm vi. Không duyệt hậu duệ bị cấm. Ảnh khoá có lý do. |
| CP-TEST-017 | M3 | T3 | PhotoSourceComparisonTests | Hai nguồn với bản giống byte, mục đơn mỗi bên và mục iCloud. Kiểm tra hai chiều, trạng thái chưa xác minh và 0 đích dọn từ đối chiếu. |
| CP-TEST-018 | M5 | T4 | PhotoCleanerE2ETests | Có lỗi đọc, một đích thất bại, một thành công và lần làm mới lỗi. Báo cáo còn nguyên, số theo từng trạng thái khớp tập ban đầu. |
| CP-TEST-101 | M7 | T3 | PhotoSimilarityTests | F-AI có cặp trùng, gần giống, cùng chủ thể nhưng khác cảnh và A gần B gần C. Không lặp cặp trùng, không gộp bắc cầu sai. |
| CP-TEST-102 | M7 | T2 | PhotoSimilarityTests | Thu nhỏ ảnh còn nửa chiều, đổi JPEG. Cặp chuẩn vào nhóm gần giống, không vào nhóm chính xác. |
| CP-TEST-103 | M7 | T2 | PhotoSimilarityTests | Dùng mẫu xoay, crop, chỉnh màu. Đối chiếu nhãn, giữ khoá bản đã sửa và 0 lựa chọn tự động. |
| CP-TEST-104 | M7 | T1 | PhotoGroupingTests | Burst cùng mã và hai cảnh khác trong cùng giây. Chỉ nhóm đúng chuỗi, không gộp dựa vào giờ đơn thuần. |
| CP-TEST-105 | M8 | T3 | PhotoQualityTests | So mẫu nét, rung tay, chân dung rõ nền mờ và ảnh phẳng. Gắn cờ mẫu rung, giữ chân dung, không đề xuất xoá ảnh thiếu tín hiệu. |
| CP-TEST-106 | M7 | T1 | PhotoQualityTests | Tiêm điểm chất lượng có đáp án, hoà điểm và thiếu dữ liệu. Nhiều nhất một gợi ý ổn định, tập chọn rỗng. |
| CP-TEST-107 | M7 | T2 | PhotoQualityTests | Ảnh không mặt, một mặt, nhiều mặt. Trọng số có hiệu lực cộng bằng 1, điểm nhiều mặt dùng trung vị. |
| CP-TEST-108 | M7 | T3 | PhotoQualityTests | Histogram thiếu sáng, cháy sáng, ánh sáng đêm có chủ đích. Lý do khớp vùng bị mất chi tiết, không tự đánh dấu. |
| CP-TEST-109 | M7 | T1 | PhotoSimilarityTests | Đổi Chặt → Vừa → Rộng. Tập cặp qua ngưỡng không thu hẹp, không tính lại feature print hợp lệ, bỏ lựa chọn nhóm thay đổi. |
| CP-TEST-110 | M7 | T1 | PhotoCleanerModelTests | Tiêm ảnh thiếu tín hiệu khuôn mặt. Không nói về mặt, lý do giới hạn hai thông tin có bằng chứng. |
| CP-TEST-111 | M7 | T3 | PhotoIndexStoreTests | Bỏ qua nhóm, mở lại, hiện lại, thêm thành viên, đổi revision. Chỉ chữ ký đã bỏ qua và còn nguyên mới bị ẩn. |
| CP-TEST-112 | M7 | T1 | PhotoSelectionPolicyTests | Tự giữ ảnh xếp thứ hai rồi nhận điểm AI mới. Bản giữ không đổi. Đích chọn tay phải qua xác minh phiên bản riêng. |
| CP-TEST-201 | M8 | T3 | PhotoScreenshotTests | Screenshot đổi tên có metadata và ảnh thường đặt tên Screenshot. Nhận đúng mẫu có cờ, kiểm tra cả hai nguồn. |
| CP-TEST-202 | M8 | T2 | PhotoScreenshotTests | Đồng hồ giả qua ngày đổi tháng. Mỗi ngưỡng 7, 30, 90 kiểm tra trước, đúng và sau mốc một ngày, thiếu ngày riêng. |
| CP-TEST-203 | M9 | T3 | PhotoScreenshotTests | Tạo ảnh chữ “Đơn hàng” và tiếng Anh. Tìm “don hang”, đổi hoa thường, đóng phiên. Không lưu chuỗi vào DB hoặc log. |
| CP-TEST-204 | M9 | T3 | PhotoScreenshotTests | QR và barcode tổng hợp được nhận diện. Spy mở URL và ghi log đều không nhận payload. |
| CP-TEST-205 | M9 | T3 | PhotoScreenshotTests | Trang chữ và ảnh thiên nhiên. Gợi ý tài liệu cho trang mẫu, cho gỡ nhãn, không thay đổi file. |
| CP-TEST-206 | M9 | T3 | PhotoScreenshotTests | Hoá đơn mẫu và ảnh số phòng. Chỉ hoá đơn có tín hiệu giao dịch được gắn nhãn. |
| CP-TEST-207 | M8 | T2 | PhotoCleanerModelTests | Thử ngưỡng 10 MB ± 1 byte và đúng mốc. Thứ tự giảm dần, hiện RAW khoá, không tự chọn. |
| CP-TEST-208 | M9 | T2 | PhotoLibrarySourceTests | Video bằng và dưới 100 MB, một MOV ghép Live Photo. Chỉ hiện video độc lập đủ ngưỡng. |
| CP-TEST-209 | M9 | T3 | PhotoDuplicateDetectorTests | Hai video giống byte và video chỉ khác frame cuối. Chỉ cặp đầu trùng, tài nguyên phụ vẫn bị khoá. |
| CP-TEST-210 | M9 | T1 | PhotoCleanerModelTests | Lọc đồng thời ngày, loại, nguồn, kích thước. Kết quả bằng giao bốn tập. Mục bị ẩn không có trong kế hoạch. |
| CP-TEST-211 | M9 | T3 | PhotoSourceComparisonTests | Lọc hai chiều trên nguồn đầy đủ rồi thu hồi một phần quyền. Không kết luận thiếu khi không đọc được bên kia. |
| CP-TEST-212 | M9 | T3 | PhotoIndexStoreTests | Ghi 31 lượt, mở lại và xoá lịch sử. Chỉ giữ 30 lượt mới nhất trước khi xoá, không có tên hoặc đường dẫn. |
| CP-TEST-301 | M4 | T8 | PhotoCleanerRegressionTests | Mở từ Cleaner, tìm tên tiếng Anh, tiếng Việt có và không dấu, gọi liên tiếp. Cùng một cửa sổ, không yêu cầu quyền hoặc quét tự động. |
| CP-TEST-302 | M10 | T8 | PhotoCleanerRegressionTests | Mở từ Island khi đang quét. Chỉ một coordinator, tiến trình cùng lượt, không lộ tên và không tràn lưới công cụ. |
| CP-TEST-303 | M10 | T4 | PhotoCleanerE2ETests | Thả thư mục rồi thả package thư viện. Chỉ thư mục hợp lệ vào luồng đọc, không phát lệnh ghi. |
| CP-TEST-304 | M10 | T5 | PhotoScanCoordinatorTests | Tắt lịch, bật lịch, mô phỏng đến hạn khi mất quyền và khi đang quét. Không xin quyền nền, không chồng lượt, không dọn. |
| CP-TEST-305 | M10 | T1 | PhotoCleanerModelTests | Hai lượt cùng kết quả rồi thêm bản dư. Chỉ thông báo khi phát sinh kết quả mới, bấm mở duyệt không dọn. |
| CP-TEST-306 | M10 | T7 | PhotoCleanerRegressionTests | Chạy đủ phím của UX trong lưới, preview, ô nhập và hộp thoại. ⌘Delete chỉ mở review. Không phím nào tự xác nhận. |
| CP-TEST-307 | M10 | T3 | PhotoIndexStoreTests | Xoá cache khi nhàn rỗi, mở lại, kiểm tra dữ liệu và lượt quét lạnh. Byte gốc cùng danh sách loại trừ không đổi. |
| CP-TEST-308 | M10 | T3 | PhotoLibrarySourceTests | Thu hồi quyền khi preview đang mở, tháo một nguồn. Xoá chỉ mục, preview và quyền ghi của nguồn đó, không ảnh hưởng nguồn khác. |

### An toàn và kiểm thử đối kháng

Mọi ca từ chối phải kiểm tra đồng thời số lần gọi adapter, ID đích, bản giữ còn nguyên byte và lý do trả về. Dùng tín hiệu đồng bộ để tiêm thay đổi giữa duyệt, xác nhận và ghi, không dựa vào sleep ngẫu nhiên.

| Test ID | Mốc | Tầng | Suite | Dữ liệu, thao tác và kết quả bắt buộc |
|---|---|---|---|---|
| CP-TEST-SAFE-01 | M5 | T5 | PhotoCleanerE2ETests | Chạy toàn bộ luồng đến trước xác nhận, mở lại, quét định kỳ giả. 0 yêu cầu ghi, ảnh và thời điểm sửa không đổi. |
| CP-TEST-SAFE-02 | M4 | T5 | PhotoCleanerModelTests | Tạo lựa chọn, quét lại, đổi nguồn, phục hồi cửa sổ sau thoát. Tập chọn rỗng ở từng điểm. |
| CP-TEST-SAFE-03 | M4 | T5 | PhotoSelectionPolicyTests | Tiêm nhóm trùng, mờ, gần giống, chéo nguồn, thiếu dữ liệu. Chọn hàng loạt chỉ tác động bản sao chính xác đủ điều kiện. |
| CP-TEST-SAFE-04 | M5 | T5 | PhotoSafetyTests | Giả mạo kế hoạch chọn hết một nhóm, chọn bản giữ từ danh mục khác, xoá bản giữ sau đích đầu tiên. Chặn mọi ghi còn lại của nhóm. |
| CP-TEST-SAFE-05 | M5 | T5 | PhotoRemovalServiceTests | Từ chối từng nguồn, Esc, sửa danh sách sau duyệt, đổi mã lượt, phát lại xác nhận và nhấn đúp. Không có lệnh ngoài một lần đồng ý hợp lệ. |
| CP-TEST-SAFE-06 | M5 | T5 | PhotoRemovalServiceTests | Fake Trash từ chối, ổ chỉ đọc và ổ không có Trash. Báo lỗi, không gọi xoá trực tiếp, Finder hay shell. |
| CP-TEST-SAFE-07 | M5 | T5 | PhotoRemovalServiceTests | Chọn Photos, thử đồng ý và huỷ hộp thoại hệ thống. Chỉ fake PhotoKit nhận đúng ID, không ghi qua đường dẫn. |
| CP-TEST-SAFE-08 | M2 | T5 | PhotoFolderScannerTests | Chọn gốc chứa Photos Library.photoslibrary, chính package và thư mục con, khác hoa thường. Spy không mở nội dung package. |
| CP-TEST-SAFE-09 | M2 | T5 | PhotoLibrarySourceTests | Thumbnail có sẵn, gốc cần iCloud, thêm placeholder tệp. 0 yêu cầu mạng, 0 mở placeholder, tất cả được ghi chưa xác minh. |
| CP-TEST-SAFE-10 | M5 | T5 | PhotoSafetyTests | Thay đích hoặc bản giữ bằng file cùng tên, kích thước, mtime, thay byte cuối, thay inode hoặc cả hai bản cùng nội dung mới. Chặn với cache giả hợp lệ. |
| CP-TEST-SAFE-11 | M5 | T5 | PhotoSafetyTests | Tạo symlink đích và symlink thư mục cha sau duyệt, hard link, alias, tên có đường dẫn tương tự, volume bị tráo. Không có ghi ngoài phạm vi. |
| CP-TEST-SAFE-12 | M5 | T5 | PhotoSafetyTests | Thử Favorites, RAW+JPEG, Live Photo, burst, bản sửa, sidecar, hidden, chia sẻ và tham chiếu. Cả chọn tay lẫn gọi trực tiếp đều không vượt khoá. |
| CP-TEST-SAFE-13 | M5 | T5 | PhotoSafetyTests | Thêm tệp hoặc thư mục cha vào whitelist sau quét, hoặc làm hỏng tệp whitelist. Từ chối trước ghi, mục có tiền tố gần giống vẫn được đánh giá độc lập. |
| CP-TEST-SAFE-14 | M5 | T5 | PhotoSourceComparisonTests | Đưa bản giữ Photos vào kế hoạch Tệp và ngược lại. Kể cả khi giống byte, 0 lệnh ghi cho cặp chéo. |
| CP-TEST-SAFE-15 | M5 | T5 | PhotoCleanerRegressionTests | Chạy Quick Clean và System Cleaner với home tạm, kích hoạt lịch giả. Không nhận đích hoặc gọi adapter dọn ảnh. Lặp ở M10. |
| CP-TEST-SAFE-16 | M5 | T5 | PhotoRemovalServiceTests | Một mục thành công, một bị từ chối, một mất kết nối sau gửi. Đúng ba kết quả phân biệt, chỉ cộng byte thành công, 0 lần thử lại. |
| CP-TEST-SAFE-17 | M2 | T5 | PhotoSafetyTests | Đưa chuỗi đánh dấu vào filename, đường dẫn, ID, OCR và lỗi hệ thống. Kiểm tra log, analytics, thông báo và báo cáo xuất không chứa chuỗi hoặc mã băm. |
| CP-TEST-SAFE-18 | M5 | T5 | PhotoSafetyTests | Thu hồi quyền, tài nguyên thay đổi, ổ rời, trạng thái không rõ, thiếu chứng cứ về bản giữ. Mỗi lần phải từ chối đúng nguồn, không dùng dữ liệu cũ. |

### Chất lượng và phát hành

| Test ID | Mốc | Tầng | Suite | Dữ liệu, thao tác và kết quả bắt buộc |
|---|---|---|---|---|
| CP-TEST-NFR-01 | M6 | T3 | PhotoDuplicateDetectorTests | So tập cặp dự đoán F100 và F1K với manifest độc lập. TP bằng số dương, FP = FN = 0, mọi lỗi phải được báo. |
| CP-TEST-NFR-02 | M6 | T5 | PhotoSafetyTests | Đối chiếu tập tác động trước sau, ghi nhận egress qua spy và kiểm tra mạng trong môi trường thử tách biệt. 0 ghi sai, 0 byte ảnh đi ra dịch vụ ngoài. |
| CP-TEST-NFR-03 | M6 | T8 | PhotoCleanerRegressionTests | Đối chiếu ID trong spec với test đã chạy và báo cáo. 100% ID đến hạn có bằng chứng đạt, coverage dòng Core mới ≥ 90%. |
| CP-TEST-NFR-04 | M7 | T6 | PhotoSimilarityTests | Đo toàn bộ cặp F-AI đã khoá ở mức Vừa. Precision ≥ 95%, recall ≥ 85%. Báo tách theo nhóm ảnh và revision. |
| CP-TEST-NFR-05 | M6 | T6 | PhotoScanCoordinatorTests | Yêu cầu huỷ khi đang đọc chậm, tính băm và chờ callback. Độ trễ cập nhật UI lớn nhất ≤ 500 ms. Ghi riêng thời gian giải phóng tài nguyên. |
| CP-TEST-NFR-06 | M6 | T6 | PhotoPerformanceTests | Đo F10K hai lượt với RSS tăng đỉnh ≤ 500 MB, ≤ 4 đọc và ≤ 2 Vision. Stress F50K và 8K không treo, mất mục hoặc vượt giới hạn song song. |
| CP-TEST-NFR-07 | M6 | T7 | PhotoCleanerRegressionTests | Kiểm tra 8 ngôn ngữ, sáng/tối, kích thước tối thiểu và mặc định, bàn phím, VoiceOver. Không cắt nội dung quan trọng, đọc đúng trạng thái. |
| CP-TEST-NFR-08 | M6 | T8 | PhotoCleanerRegressionTests | So phiên bản tối thiểu của SwiftPM, cả hai binary, plist và ghi chú phát hành. Thử updater từ 26.x và 27.0. Debug, release, regression trên 27 đạt, không thêm dependency. |

## Cách đo

- **Bộ nhớ.** Dùng cùng máy, cấu hình nguồn và bản release. Lấy RSS sau khi mở cửa sổ và trước quét làm mốc, lấy mẫu mỗi 100 ms trong quá trình quét và 10 giây sau khi xong. Báo đỉnh tuyệt đối lẫn chênh lệch lớn nhất. 500 MB = 500.000.000 byte. Lặp ba lần lạnh sau xoá cache của test và ba lần ấm giữ nguyên tập. Mỗi lượt phải đạt.
- **Thời gian.** Đồng hồ đơn điệu, đo từ lúc UI nhận yêu cầu huỷ tới lần đầu UI chuyển trạng thái. Đo 10 lần mỗi giai đoạn, báo tối đa và trung vị. Ghi thêm thời gian tường, CPU, dung lượng đọc, số lượt cache hit, số lần băm và trạng thái tác vụ con. Không trộn thời gian thao tác bằng tay vào tốc độ quét.
- **Độ đúng.** Quy đổi nhóm sang cặp ID không thứ tự, loại trừ cùng ID. Precision = TP / (TP + FP), recall = TP / (TP + FN). Tính cả FN do bộ tạo ứng viên bỏ sót. Mẫu số 0 là không đủ bằng chứng. Báo riêng các ảnh không phân tích được và lý do, không thay nhãn để cải thiện điểm.
- **Coverage.** Dùng SwiftPM với --enable-code-coverage và công cụ llvm-cov của cùng Xcode. Tổng dòng thực thi được phủ chia tổng dòng thực thi trong mã Core mới, gồm các adapter và phần mở rộng liên quan. Không tính test, mock thuần test hay mã sinh. Lưu số tuyệt đối và cách gộp profile giữa các suite.
- **Mạng.** Test fake phải ghi nhận cờ mạng ở mọi lời gọi. Trong môi trường thử tách biệt, kiểm tra riêng tiến trình Zenith với nguồn tổng hợp và iCloud tắt. Phân biệt dữ liệu phát ra từ Zenith với đồng bộ hệ thống của thư viện thật. Không suy ra không có truyền dữ liệu chỉ từ một lần chạy offline.

## Kiểm tra thủ công bổ sung

1. Đóng gói bản thử trong thư mục tạm và dùng tài khoản thử riêng, không đăng nhập iCloud cá nhân. Tạo thư viện hệ thống dùng một lần, nhập các cặp từ fixture, thêm album, Favorites, sửa và tham chiếu. Kiểm tra quyền từ chối rồi cấp lại. Không đổi thư viện hệ thống của người dùng.
2. Trước khi kiểm tra ghi phải bật rõ chế độ thử, xác nhận đúng thư viện, ID và bản sao dự phòng của fixture. Nếu không có môi trường tách biệt, đánh dấu bị chặn. Không chuyển sang thư viện đang sử dụng. Xác minh huỷ trước, sau đó chỉ dọn ID đã duyệt. Đối soát kết quả trên Photos, không xoá vĩnh viễn.
3. Xem các trạng thái trong [UX spec](ux-spec.md). Chụp bằng bộ dữ liệu mẫu, kiểm tra nhãn dài và thứ tự VoiceOver. Thử mất quyền, ngắt ổ, đóng mở cửa sổ và chuyển nguồn.
4. Thử đóng gói, cập nhật và khác biệt macOS theo [báo cáo nền tảng](macos-27.md).

## CI sau khi triển khai

Dùng swift build, swift build -c release và swift test list để xác nhận khám phá suite. Chạy scripts/test_each_suite.sh theo từng process, ONLY_SUITES cho vòng ngắn và chạy toàn bộ theo cấu hình CI khi nghiệm thu. Tập suite thực chạy phải khớp danh sách dự kiến, mỗi suite có ít nhất một test. Không loại ca an toàn, không dùng EXPECTED_FAILING_SUITES để che lỗi. Kiểm tra bổ sung scripts/check_localization.sh cho bảy bản dịch và LocalizationTableTests cho placeholder, mô tả quyền cùng Info.plist.

Suite yêu cầu desktop, Vision thật, codec, benchmark dài hoặc thư viện thử có môi trường riêng. Dùng fake cho logic bắt buộc trong CI. Ghi rõ các bài chưa chạy và yêu cầu kết quả môi trường tương ứng trước khi đánh dấu đạt. Không dùng tài khoản có ảnh thật cho runner. Báo cáo mỗi mốc phải có cả kết quả thất bại lẫn chạy lại.

## Chạy kiểm chứng M7

- `scripts/check_clean_photos.sh <thư-mục-bằng-chứng>` đối chiếu danh sách Swift Testing, test đã chạy, độ phủ và bản dịch. CP-TEST-NFR-04 trong bộ tự động chỉ kiểm tra hợp đồng khoảng cách bằng vector tổng hợp. Bắt buộc có kết quả độc lập bên dưới mới nghiệm thu AI.
- `scripts/test_photo_ui.sh --all` tạo 22 trạng thái mỗi ngôn ngữ. Bốn trạng thái M7 là nhóm tương tự, cửa sổ nhỏ tối, xác nhận và đã ẩn nhóm. Kiểm tra ⌘A, Return, ⌘Delete, Esc, chọn tay, bỏ qua và khôi phục bằng dữ liệu tổng hợp.
- `scripts/evaluate_photo_similarity.sh --probe` thử bộ trích đặc trưng thật với một PNG tổng hợp. Lệnh trả mã lỗi nếu Vision không khả dụng.
- `scripts/evaluate_photo_similarity.sh /đường/dẫn/tuyệt/đối/manifest.json` chạy riêng trên bộ F-AI khoá trước. Dùng một thư mục biệt lập chỉ có các ảnh được cấp phép trong thư mục con `images/`. Không dùng thư viện Photos cá nhân. Manifest JSON có chuỗi `version`, `source`, `license`, danh sách ít nhất hai mã `reviewers`, danh sách `calibrationScenes`, từ điển `scenes` ánh xạ SHA-256 hex chữ thường sang mã cảnh kiểm định và danh sách `pairs`. Mỗi cặp có hai SHA-256 `a`, `b`, nhãn Boolean `similar` và nhóm `category` thuộc similar, different, burst, portrait, night, screenshot. Phải phủ đủ sáu nhóm. Một ảnh gốc chỉ xuất hiện một lần trong thư mục. Cần ít nhất 200 cặp dương và 200 cặp âm khác nhau theo hai chiều gộp lại.
- Hai người rà soát nhãn và nguồn dữ liệu trước khi khoá, đối chiếu SHA-256 manifest in ra với bản khoá. Công cụ kiểm tra cấu trúc và sự tách biệt mã cảnh, không thể tự chứng thực quyền hoặc việc rà nhãn. Kiểm thử trên **nhóm cuối cùng** ở mức Vừa, có tính cả bỏ sót ở bước ứng viên. Xuất TP/FP/FN/TN, precision và recall tổng thể và theo nhóm. Chưa có báo cáo tách riêng tỉ lệ bỏ sót ứng viên. Thiếu ảnh, lỗi Vision, thiếu nhãn hoặc không đạt ngưỡng đều làm lệnh thất bại.

## Chạy kiểm chứng M8

- `PhotoQualityTests` dựng ảnh xám 256 × 256, giả lập rung bằng trung bình 15 vị trí dịch ngang. So với mẫu nét và mẫu có vùng nét 24 × 28 px lệch tâm trên nền mờ. Điều kiện khó là phương sai toàn ảnh dưới 80 trong khi vùng nét đủ để bác bỏ cờ mờ. Kiểm tra thêm ảnh phẳng, tương phản thấp, mẫu quá nhỏ, lỗi thumbnail, đổi revision, quét lại, thu hồi nguồn và ảnh chỉ có preview cục bộ.
- `PhotoScreenshotTests` ghi metadata Spotlight vào PNG trong thư mục tạm rồi đổi tên, đặt tên Screenshot cho một PNG khác thiếu cờ. Mô phỏng PhotoKit có quyền giới hạn, thu hồi quyền sau khi xem. Đồng hồ giả và lịch America/Los_Angeles kiểm tra trước, đúng và sau các mốc 7/30/90 ngày qua tháng và ngày chuyển giờ mùa hè. Kiểm tra ngày chụp ưu tiên hơn ngày tạo và bộ lọc thiếu ngày.
- `PhotoCleanerModelTests` so 9.999.999, 10.000.000 và 10.000.001 byte, bao gồm RAW khoá, tổng sau lọc, đổi ngưỡng, duyệt và danh sách rỗng.
- `scripts/check_clean_photos.sh <thư-mục-bằng-chứng>` kiểm tra 60 mã đến M8. `scripts/test_photo_ui.sh --all` dựng 27 trạng thái trong mỗi ngôn ngữ. Năm trạng thái mới là screenshots, undated, large, catalog-preview và blur. Kiểm tra chặn chọn dọn khi mở danh mục và phím Space, mũi tên, Esc.
- `scripts/benchmark_photos.sh` kiểm tra quét chính xác F1K/F10K/F50K và độ nét với 1.000 mục ảo từ ba mẫu PNG 384 × 256. Xác nhận đúng 333 mục nghi mờ theo ID, 334 mục thiếu tín hiệu, không lỗi và 1.000 cache hit khi chạy lại. Mẫu lặp chỉ kiểm tra tính ổn định và hiệu năng.

## Kiểm chứng M9

Các ca CP-TEST-203 đến 206 và 208 đến 212 thuộc các suite đã khai báo. Chạy `scripts/check_clean_photos.sh <thư-mục-bằng-chứng>` để kiểm đếm test, 69 ID đến M9, độ phủ Core và bản dịch. Dùng `scripts/test_photo_ui.sh --all` để dựng 31 trạng thái trên mỗi ngôn ngữ. Bốn trạng thái mới là content, filters, videos và history. Kiểm tra cả chiều đối chiếu trong comparison.

| Ca | Hàm trong Swift Testing | Giới hạn và bằng chứng bổ sung |
|---|---|---|
| 203 | contentSession, unavailableContent, changeLimitedIDs, nativeLanguages | Kiểm tra mã ngôn ngữ với Vision thật. Chuỗi nhận dạng trong unit test do bộ phân tích giả cung cấp. |
| 204 | contentLabels, contentSession | QR và EAN-13 giả có giá trị nhận biết riêng. Chỉ giữ cờ hiện diện. Không có interface mở URL hoặc ghi payload trong luồng nhận dạng. |
| 205, 206 | contentLabels, contentSession | Toạ độ dòng, gỡ nhãn, số phòng, ngày đơn lẻ, biên lai Anh và Việt. |
| 208, 209 | videoCatalog, offlineVideos, folderVideo, localMovies, videoDuplicates, videos | Tệp QuickTime tổng hợp hai khung, sai khung cuối, ép va chạm mã băm, video ghép, giả đuôi, chỉ trên mây, sửa đổi, sidecar, callback PhotoKit giả. |
| 210 | intersectFilters | Đổi trang sau khi chọn, kiểm tra giao bốn điều kiện và huỷ lựa chọn ẩn. |
| 211 | directional, changeLimitedIDs, incompleteLibrary | Đảo chiều, quyền giới hạn thay đổi khi trạng thái vẫn limited, tài nguyên không rõ ràng. |
| 212 | cleanupHistory, durableHistory, scopedCleanup | 31 lượt, kiểm tra byte SQLite, đóng và mở lại, dọn thành công một phần bằng bộ ghi giả, huỷ duyệt, xoá lịch sử. |

Chạy riêng `bash scripts/probe_photo_content.sh` để thử Vision với ảnh tạo bằng Core Graphics, gồm trang chữ, mã QR và Code 128. Lệnh trả lỗi nếu thiếu dịch vụ hoặc nhận dạng sai. Không tính test dùng dữ liệu nhận dạng giả là bằng chứng Vision đã đọc được ảnh. Chỉ nghiệm thu chất lượng OCR và mã khi phép thử thực tế đạt, sau đó kiểm tra thêm trang, phong cảnh và hoá đơn có quyền sử dụng. Thư viện Apple Photos thật vẫn cần môi trường thử nghiệm tách biệt.

## M10 · Kiểm thử tích hợp

- Chạy `scripts/check_clean_photos.sh` với thư mục kết quả mới. Đối soát số test thực chạy với danh sách Swift Testing, đủ 76 mã duy nhất, độ phủ dòng ≥ 90%, 7 bản dịch trên mỗi khoá gốc và chuỗi mô tả quyền.
- Chạy từng suite trong tiến trình riêng với `scripts/test_each_suite.sh`. Kiểm tra cả Island, Command Palette và Cleaner. Ghi riêng lỗi Vision thật, không nhập chung kết quả của dịch vụ giả.
- `PhotoIntegrationTests.swift` bổ sung ca vào các suite hiện có. Dùng thời gian truyền vào, thư mục tạm, UserDefaults riêng, bookmark thật của thư mục thử và thư viện giả. Thử huỷ giữa lượt, mất quyền, ngắt ổ, mở lại, đổi nguồn, tăng số bản dư và dữ liệu chưa xác minh. Kiểm tra SQLite v1 → v2 và hai mã phiên Photos có cùng mã ảnh cục bộ.
- `scripts/test_photo_ui.sh --all` chạy 33 trạng thái mỗi ngôn ngữ, hai kích thước và hai giao diện trong bộ ca. Kiểm tra trỏ vào trong, ngoài và sai cửa sổ Shelf, kích thước tiến trình Island, phím trên cửa sổ AppKit ẩn, ô đang nhập và hộp xác nhận.
- Trên máy thử riêng kiểm tra tiếp menu và thao tác kéo của Finder, VoiceOver, chế độ ngủ, hết hạn khi Zenith tắt, bảng thông báo có thể bấm và thay đổi quyền hệ thống. Không chạy ca ghi trên thư viện cá nhân.

## M12 · Ổn định Vision và hồi quy

Chạy python3 Tests/PhotoCleanerUI/test_suite_runner.py trước hồi quy. Chạy VisionPermitTests và kiểm tra chụp mô phỏng trong sandbox. Sau khi build test, dùng scripts/test_photo_vision.sh với ảnh mẫu trong môi trường được cấp quyền và lặp stress năm lần. Đối chiếu số lượng test từng suite chạy lại với inventory. Xem [ST-1 đến ST-5](m12.md).

## M13 · Lịch quét và kiểm tra hồi quy

Dùng `python3 Tests/PhotoCleanerUI/test_suite_runner.py` để mô phỏng CLI Swift lỗi, thiếu test, trùng ID, chọn sai suite, bỏ qua toàn bộ, timeout và mã thoát mâu thuẫn. Kiểm tra cả trường hợp Vision hợp lệ và thiếu một ca. CI chạy bước này trước hồi quy.

Dùng `swift test --filter 'invalidSchedule|scheduledNotices|partialSchedule|scheduledGate'` với UserDefaults riêng và thư mục tạm. Nạp cả lịch hợp lệ, nguồn trùng, khoá thư mục bị gắn cờ Photos, thiếu bookmark và số đếm Int.min. Không mở thư viện Photos thật.

Để đối chiếu nhiều lượt, ghi SHA-256 của binary XCTest, inventory, mã thoát, số test mỗi suite và môi trường. Chỉ cộng một lần cho mỗi suite đạt đủ số lượng. Giữ kết quả lỗi ban đầu. Kiểm tra riêng đường dẫn tạm /tmp và /private/tmp khi test so sánh chuỗi đường dẫn.

## M14 · Đường dẫn và nghiệm thu cục bộ

Chạy nhóm CleanerDataSafetyTests, CleanerAuditTests, AppUninstallerFlowTests, AppUninstallerServiceTests và AppUninstallerSafetyTests với hai cách viết cùng thư mục tạm /tmp và /private/tmp. Kiểm tra không nới giới hạn bảo vệ cache và Downloads. Chạy `bash scripts/test_photo_desktop.sh --offscreen` cho 20 vòng không cần tiêu điểm. Dùng `python3 Tests/PhotoCleanerUI/test_photo_desktop.py` khi được phép mở cửa sổ. Thêm `--profile` cho binary PhotoDesktop để các vòng cách nhau một giây khi đo Instruments.

## M15 · Đánh giá và hiệu chỉnh

- `python3 Tests/PhotoCleanerUI/test_photo_evaluation.py` chạy hợp đồng nhận manifest, bảng nhầm lẫn 400 cặp vector và kiểm tra 1.128 cặp duy nhất trên 48 ID. Chạy bước này trong CI. Không yêu cầu Vision hoạt động.
- `scripts/evaluate_photo_similarity.sh --validate /đường/dẫn/manifest.json` kiểm tra cấu trúc, không đọc thư mục ảnh. Hai reviewer và các mã cảnh so sánh sau khi bỏ khoảng trắng đầu cuối và chuyển chữ thường. Kiểm tra này không thể chứng minh người duyệt khác nhau hay quyền sử dụng ảnh.
- `scripts/evaluate_photo_similarity.sh --benchmark` dùng khoảng cách dựng sẵn để kiểm tra kết quả ba mức. `--vision-benchmark` chạy Vision với 24 cảnh, mỗi cảnh dựng ở hai kích thước. Đánh giá hết các cặp trong bộ nhỏ này.
- `scripts/evaluate_photo_similarity.sh --calibrate-synthetic` thử kích thước gốc, 128, 192 và 256 px. Chọn F1 mức Vừa cao nhất trên cảnh 0–23, giữ phương án đầu nếu hoà. Chạy lại bản gốc và phương án đã chọn trên cảnh 100–123. Không sửa cấu hình Zenith. Ghi riêng phiên bản Vision và thuật toán.
- Khi có F-AI, lưu SHA-256 manifest trước khi chạy. Đối chiếu với mã in ra, xác nhận giấy phép, nhãn và việc tách cảnh bằng hồ sơ độc lập. Chạy lệnh nhận manifest M7. Chỉ chấp nhận khi đạt cả hai mục tiêu ở mức Vừa. Không dùng tập kiểm định để chọn tham số. Không diễn giải precision hoặc recall có mẫu số bằng 0 (công cụ in 0).
- `python3 Tests/PhotoCleanerUI/test_photo_desktop.py PhotoDesktopTests.test_profile_lifecycle` kiểm tra 20 điểm RSS theo byte sau khi thả tham chiếu. Không cần cửa sổ có tiêu điểm. D08 vẫn cần trace hợp lệ.


## M16 · Kiểm tra trước phát hành

1. Chạy `PrivacyShieldAuditTests` năm lượt trên cùng binary. PSA-11 yêu cầu hai cổng loopback khác 0 và khác nhau, PSA-08 phải giữ 200 kết nối và kiểm tra từng phản hồi. Ghi riêng lỗi quyền mở cổng.
2. Chạy `python3 -B Tests/PhotoCleanerUI/test_photo_evaluation.py`. Dùng `scripts/evaluate_photo_similarity.sh --fixture-check` để kiểm tra kích thước và `--aspect-benchmark` để đo Vision. Cố định 24 cảnh, mỗi cảnh có một PNG và một JPEG thu nhỏ. Chấm cả 1.128 cặp ở ba mức, so sánh 512 và 192 px, không đưa vào F-AI.
3. Chạy `python3 -B Tests/PhotoCleanerUI/test_photo_release.py`, sau đó [kiểm tra gói RC1 đã giải nén](uat-checklist.md). Phải chặn gói thử ad hoc và hồ sơ không đầy đủ.
4. Đối chiếu danh sách test với từng tổng kết và SHA-256 trước, sau khi chạy lại. Ghi độc lập kết quả sandbox, các lần cần quyền riêng, coverage, UAT, UI và hiệu năng.

## M17 · Hồi quy một lượt

- Chạy `python3 -B Tests/PhotoCleanerUI/test_photo_regression.py` và `python3 -B Tests/PhotoCleanerUI/test_photo_release.py`. Thử danh sách rỗng, trùng, thay đổi khi chạy, sai bộ đếm, báo cáo nối, mã thoát lỗi, chữ ký khác, mã băm sai, JSON lặp khoá và đầu vào thiếu. Dùng Swift giả cho test tích hợp với runner.
- Chạy `python3 -B Tests/PhotoCleanerUI/test_suite_runner.py` để kiểm tra timeout, cách ly tiến trình và lọc suite.
- [Quy trình trên gói thử](uat-checklist.md) cần danh sách độc lập của bản đo coverage. Xác minh lại sau khi thay đổi đúng một byte trong bản sao báo cáo. Phải chặn cả khi giữ nguyên trường xác nhận kiểu M16.
- Đo hồi quy ở một môi trường, mỗi suite một tiến trình. Không tính lượt thử quyền, Python hay UAT vào tổng Swift.

### Chuẩn bị phân phối

Chạy `python3 -B Tests/PhotoCleanerUI/test_photo_distribution.py` và `python3 -B Tests/PhotoCleanerUI/test_photo_package.py`. Dùng danh tính và lệnh ký giả, kiểm tra tham số cho mã lồng và ứng dụng, từ chối thiếu danh tính, từ chối ghi đè, kiểm tra lỗi verify và từ chối đóng gói khi hồ sơ còn thiếu. Không gửi gói đi, không dùng khóa riêng trong test. Kiểm tra ZIP đã giải nén bằng CLI và kiểm tra chính sách cập nhật trên hai bản sao chỉ đọc.

## Sau M17 · Đóng gói và âm lượng lần phát đầu

- `python3 -B Tests/PhotoCleanerUI/test_photo_symbols.py` giả lập binary cũ, ký thất bại và thay thế thất bại trong thư mục tạm. Kiểm tra ứng dụng cũ vẫn dùng được, thử đường thành công, so khớp kiến trúc và UUID. Dùng dSYM của RC2 để kiểm tra từ chối gói RC3.
- `AudioFeedbackManagerTests.firstPlaybackUsesPersistedVolume` kiểm tra 0, 0,25 và 0,8 sau mở lại, cùng mức được truyền trực tiếp. `AdversarialM7CoreEnginesChallengerTests` giữ nguyên 80 tác vụ, tách riêng dữ liệu cài đặt giữa các bài. Xem [báo cáo RC3](reports/rc3.md).
