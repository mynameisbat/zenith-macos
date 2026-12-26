# Kiến trúc và hợp đồng dữ liệu

[Trang duyệt](README.md) · [Quy tắc ghi](data-safety.md) · [Thuật toán](algorithms.md)

## Ranh giới module

SwiftPM với manifest tools 6.2, SDK macOS 27 và Xcode 27+, macOS 27.0+. M1 có các kiểu miền trong PhotoModels.swift và năm giao thức PhotoSource, PhotoAccess, PhotoIndexStore, PhotoRemovalService và PhotoClock trong PhotoInterfaces.swift. M2 triển khai FolderPhotoSource, PhotosLibrarySource, SystemPhotoLibraryClient và PhotoScanCoordinator cho luồng chỉ đọc. Chỉ số phiên bản tài nguyên Photos chưa đủ để dùng làm bằng chứng cho cache hoặc thao tác ghi. Xem [bảng khả năng](reports/m2.md). Trạng thái đọc trong M1 do PhotoReadError và PhotoAnalysis biểu diễn. Phiên bản thuật toán nằm trong khoá tra cứu chỉ mục.

Ở [M3](reports/m3.md), PhotoScanCoordinator.indexed() mở SQLitePhotoIndex trong Caches/Zenith/CleanPhotos. Truyền directory riêng khi thử nghiệm. Khởi tạo PhotoScanCoordinator() trực tiếp để quét không lưu chỉ mục. Lỗi mở hoặc ghi cache được phản ánh qua duplicates.cacheFailed. Ở [M4](reports/m4.md), PhotoCleanerModel khởi tạo bộ điều phối có chỉ mục ngoài MainActor khi bắt đầu quét. Nếu mở cache thất bại, cửa sổ báo kết quả chỉ dùng trong phiên.

PhotoCleanerWindowController dùng chung cho Cleaner và Zenith Command. NSWindow không khôi phục phiên trước. Mỗi model nhận dữ liệu từ PhotoSource, đặt lại mã phiên khi mất hiệu lực và chỉ nhận ảnh đúng định danh của phiên hiện hành. PhotoAsset.Details mang kích thước pixel, định dạng và đường dẫn hiển thị trong RAM. Với thư mục, lấy metadata từ cùng descriptor đã kiểm tra. Bản xem nhanh dùng ImageIO có xử lý hướng ảnh.

PhotoSelectionPolicy quản lý duy nhất một bản giữ trong mỗi nhóm đủ bằng chứng. Mục bị khoá, chưa xác minh, thiếu phân tích hoặc thuộc nhiều nhóm không trở thành đích. Danh sách xem lại chia theo PhotoRemovalScope. Thay đổi lựa chọn làm mất hiệu lực bước xác nhận đang mở. Chỉ cửa sổ Clean Photos dùng PhotoCleanerModel.interactive() để cấp adapter ghi. Model mặc định và dịch vụ quét không có quyền ghi. Khi quay lại cửa sổ, kiểm tra quyền và metadata tệp của mục tiêu cùng bản giữ. Bước này không thay thế xác minh byte mới của M5.

Trong [M5](reports/m5.md), PhotoCleanerModel tạo PhotoCleanupPlan cho một nguồn, gắn với mã phiên, mã duyệt, đích, bản giữ và SHA-256. MainActor kiểm tra lại tập chọn rồi tiêu thụ mã trước lần chờ đầu tiên. Actor ApprovedPhotoRemoval nhận một kế hoạch duy nhất. PhotoSubmissionGate đồng bộ nút Huỷ với thời điểm bắt đầu ghi, không giữ khoá trong khi đọc tệp hay chờ hệ thống. Đóng cửa sổ huỷ công việc còn chờ và loại callback phiên cũ.

PhotoSafetyValidator lấy vị trí từ FolderPhotoSource. NSFileCoordinator phối hợp đọc bản giữ và di chuyển đích. Sau đối chiếu byte, kiểm tra đường dẫn với descriptor đang giữ và gửi lần lượt qua FileManager.trashItem. Khi kết quả không rõ hoặc hệ thống huỷ, ngừng gửi lệnh tiếp. Ở nhánh Photos, bộ kiểm tra đọc lại tài nguyên gốc và xác thực lại tập ID trước khi gửi một giao dịch. NativePhotoKitDriver chỉ nhận danh sách do SystemPhotoLibraryClient chứng thực. Chính sách hiện đánh dấu mọi tài sản Photos hệ thống chưa xác minh nên không thể tạo danh sách này.

PhotoCleanupResult giữ kết quả theo ID và thông tin hiển thị cục bộ đến khi đóng báo cáo, thay bằng báo cáo mới hoặc đóng cửa sổ. Sau thực thi, tự quét lại một lượt với lựa chọn trống. Không ghi mục chờ xử lý vào SQLite.

Sau khi liệt kê, DuplicateDetector đo các mục chưa biết số byte và đọc gốc Photos cục bộ, sau đó lọc ứng viên và xác minh từng lớp bằng hai luồng. PhotoScanResult.duplicates chứa nhóm theo phạm vi, phân tích SHA-256 và số liệu. PhotoSourceComparison chỉ chứa định danh khớp, chưa thấy và chưa xác minh. Ảnh Photos thật vẫn mang cờ bảo vệ của M2. Không dùng lại băm Photos qua các phiên hoặc bỏ qua bước xác minh tính cục bộ.

- **ZenithCore/Features/PhotoCleaner** chứa kiểu dữ liệu, điều phối, bộ phân tích, chính sách, SQLite và các adapter hệ thống. Core có thể chạy với fake mà không cần cửa sổ, quyền máy thật hoặc thư viện thật.
- **ZenithUI** giữ một window controller cho Clean Photos, các view SwiftUI và hộp thoại AppKit. Chỉ tạo model khi mở công cụ hoặc có lịch hợp lệ. Dùng `@Observable` trên MainActor. View chỉ gửi ý định, không trực tiếp truy cập hệ thống tệp hay yêu cầu xoá.
- **ZenithCoreTests** thay thế nguồn, đồng hồ, cache, dịch vụ quyền và nơi ghi bằng fake có ghi lại lời gọi. Fixture thật chỉ ở thư mục tạm do test sở hữu. Tách chạy UI cần WindowServer khỏi test logic.
- Nguồn thư mục M2 cấp descriptor đã kiểm tra cho ImageIO qua CGDataProvider để tránh mở lại theo đường dẫn. Fake dùng ImageThumbnailService. Các mốc tiếp theo tận dụng VisionEngineService cho OCR và barcode, CleanerWhitelistService cho bảo vệ đường dẫn, PhotoInspector cho bước xác nhận theo nguồn. Không đưa ảnh vào CleanupToolModel dùng chung vì model đó không biểu diễn bản giữ, phạm vi nguồn và thao tác chỉ đọc.

## Luồng xử lý

1. Từ lựa chọn nguồn, tạo yêu cầu quét bất biến kèm mã lượt, phạm vi cho phép và chế độ thủ công hoặc theo lịch. Chỉ thao tác của người dùng mới có thể kích hoạt hộp thoại quyền.
2. Nguồn liệt kê metadata. Điều phối viên chuẩn hoá định danh và lọc mục loại trừ trước khi đọc dữ liệu lớn. Ghi nhận lỗi theo nguồn.
3. Tra chỉ mục theo định danh, phiên bản và thuật toán. Xử lý ứng viên theo [quy tắc so sánh](algorithms.md). Tách nhóm trong từng nguồn dọn và báo cáo chéo nguồn.
4. Khi lượt quét kết thúc, công bố ảnh chụp trạng thái kết quả bất biến. Khi còn lỗi, chỉ cho dọn các nhóm đã xác minh đầy đủ trong phạm vi nguồn hoàn tất. Nhóm liên quan tới gốc bị mất quyền hoặc gián đoạn bị khoá.
5. Model quản lý bản giữ và lựa chọn của người dùng. Từ kết quả hiện hành tạo kế hoạch cho **một** nguồn. Sau xác nhận, kiểm tra lại trên nguồn sống và chuyển kết quả từng mục về UI.
6. Sau lượt ghi, huỷ kế hoạch, xoá lựa chọn, vô hiệu dữ liệu cũ và quét lại các nguồn đã chọn. Giữ báo cáo riêng dù lần quét lại bị lỗi. Không tự thực thi lệnh đã huỷ hoặc lệnh của nguồn thứ hai.

## Kiểu dữ liệu mang ý nghĩa nghiệp vụ

| Kiểu | Nội dung và bất biến |
|---|---|
| PhotoSourceID | Phân biệt thư viện hệ thống và từng gốc do người dùng chọn. Nhận diện ổ độc lập với tên mount. |
| PhotoAsset | Định danh mục, các gốc chứa nó, phiên bản, loại media, kích thước khả dụng, metadata hiển thị, khả năng đọc và lý do bảo vệ. Đối tượng PhotoKit không truyền sang view. |
| PhotoAnalysis | Dấu băm và số byte đã đọc, phiên bản thuật toán, đặc trưng và điểm chất lượng nếu có. Phân biệt chưa phân tích, thành công, chưa xác minh và lỗi. |
| PhotoGroup | Loại quan hệ, phạm vi nguồn dọn, tập thành viên duy nhất, bản giữ và lý do phân nhóm. Kết quả chéo nguồn dùng kiểu chỉ đọc riêng. |
| PhotoScanProgress | Mã lượt, giai đoạn, số đã kiểm tra, tổng nếu biết, số bỏ qua và lỗi. Có đúng một trạng thái kết thúc. |
| PhotoCleanupPlan | Mã lượt, mã kế hoạch dùng một lần, nguồn, các định danh đích kèm phiên bản, bản giữ tương ứng, bằng chứng và tổng hiển thị đã duyệt. |
| PhotoCleanupResult | Kết quả theo từng đích, số byte logic thành công nếu biết, nguyên nhân bỏ qua, lỗi hoặc chưa rõ kết quả. Không suy ra dung lượng trống thực tế. |

Một mục có thể hiện ở nhiều danh mục nhưng có đúng một trạng thái chọn trong một lượt. Tập bản giữ và tập đích không giao nhau trên toàn bộ kế hoạch. Tất cả giá trị truyền giữa actor là Sendable.

## Hợp đồng và mô phỏng

| Thành phần | Đầu vào → đầu ra | Điều kiện khi lỗi |
|---|---|---|
| PhotoSource | Trạng thái quyền, gốc → luồng PhotoAsset. Một ID → metadata mới, thumbnail theo cỡ hoặc luồng byte gốc | Phân biệt bị từ chối, ngoại tuyến, lỗi đọc và huỷ. Không yêu cầu mạng. |
| FolderPhotoSource | URL gốc → tệp nằm trong biên đã xác minh | Không đi qua liên kết, package, mục ẩn hoặc sang volume chưa chọn. Lỗi một nhánh không dừng nguồn khác. |
| PhotosLibrarySource | Thư viện hệ thống → danh sách PHAsset được cấp quyền, tài nguyên gốc qua PHAssetResourceManager | Thư viện bị thay, quyền hạn chế, dữ liệu chỉ có trên đám mây hoặc tài sản thiếu thông tin phải được phản ánh trong kết quả. |
| PhotoIndexStore | Định danh và phiên bản → tra, cập nhật, vô hiệu theo nguồn hoặc xoá cache | Lỗi SQLite cho phép quét lại không cache. Nếu mất thông tin bảo vệ do lỗi lưu trữ thì vô hiệu thao tác ghi. |
| PhotoScanCoordinator | Yêu cầu → AsyncStream tiến trình và kết quả cuối, hỗ trợ huỷ theo mã lượt | Chỉ một lượt. Bỏ qua callback cũ, chuyển huỷ xuống tác vụ con và PhotoKit. |
| DuplicateDetector | Ứng viên, bộ đọc gốc → các lớp byte giống nhau, cặp chéo nguồn, mục chưa xác minh | Băm trùng vẫn cần kiểm tra byte. Không tin tệp thay đổi trong lúc đọc. |
| SimilarityDetector | Thumbnail và cấu hình → nhóm gợi ý với bằng chứng | Lỗi Vision không thay đổi phân loại trùng chính xác. |
| PhotoQualityAnalyzer | Thumbnail đã định hướng → các tín hiệu hợp lệ, điểm, lý do | Thiếu dữ liệu thì bỏ tín hiệu, không tạo điểm giả. |
| PhotoSelectionPolicy | Kết quả, ý định người dùng → bản giữ, tập chọn hoặc lý do từ chối | Mặc định rỗng, chặn lựa chọn không hợp lệ kể cả từ phím tắt. |
| PhotoSafetyValidator | Kế hoạch đã xác nhận và nguồn hiện tại → đích được phép, lý do từ chối | Dữ liệu không chắc chắn bị chặn. Kiểm tra lại trước từng thao tác. |
| PhotoRemovalService | Đích vừa qua kiểm tra → kết quả theo nguồn | Tệp dùng Trash, tài sản dùng PhotoKit. Không có phương án xoá thẳng hoặc nâng quyền. |
| PhotoCleanerModel | Sự kiện UI → trạng thái cửa sổ, yêu cầu quét, giao diện duyệt và báo cáo | Không nhận xác nhận cũ, không phát hai lệnh từ nhấn đúp. |

Mọi adapter hệ thống có thể tiêm từ điểm khởi tạo ứng dụng. Luồng nền chỉ nhận phần đọc của PhotoSource và bộ lập chỉ mục, không nhận PhotoRemovalService. Không lưu lệnh dọn chờ thực thi.

## Quyền và khả năng tương thích

- Bổ sung [NSPhotoLibraryUsageDescription](https://developer.apple.com/documentation/bundleresources/information-property-list/nsphotolibraryusagedescription) ở Info.plist do script đóng gói tạo, kèm bản dịch. Không gọi API yêu cầu quyền nếu chạy binary không có mô tả quyền. Hướng dẫn mở bản app đã đóng gói, vẫn cho quét thư mục.
- Dùng quyền PhotoKit readWrite cho nguồn cần đọc thư viện. Nếu chỉ thấy một phần dữ liệu, hiển thị phạm vi, không suy ra thư viện đã quét đủ. Xác minh quyền lại khi ứng dụng hoạt động trở lại, khi có thay đổi và trước ghi.
- SDK đánh dấu [PHAssetResource.dataSize](https://developer.apple.com/documentation/photos/phassetresource/datasize-5lxva) từ macOS 27 và giá trị có thể thiếu. Dùng kích thước khi có để giảm số lần đọc. Khi thiếu, đếm số byte nhận được sau khi đọc thành công. Dùng filename nếu có, nếu thiếu thì hiện nhãn tạm theo phiên. Không dùng KVC khoá riêng hoặc đọc cơ sở dữ liệu Photos.
- Không tự mở thư viện ngoài thư viện hệ thống. Không dùng đường dẫn nội bộ Photos. Hồ sơ khả năng API ở M2 phải chứng minh trường hợp nào có thể nhận diện tham chiếu, chia sẻ và tài sản đặc biệt bằng API công khai. Trường hợp chưa xác định giữ chế độ chỉ đọc.

## Tài nguyên và vòng đời

- Actor điều phối sở hữu mã lượt. Tối đa bốn lượt đọc nội dung đồng thời cho cả hai nguồn, kể cả hai phía của phép so sánh, và hai phân tích Vision. Xử lý từng lô có giới hạn, không tạo trước một Task cho từng ảnh. Ghép cặp đọc phải đặt chỗ cả hai luồng cùng lúc để tránh chờ lẫn nhau.
- Không đọc file, băm, giải mã hay chạy SQL trên MainActor. Cập nhật tiến trình tối đa 10 lần mỗi giây, gửi ngay trạng thái cuối. Hàng đợi có giới hạn, callback sau khi huỷ không được làm hiện lại ảnh.
- Khi huỷ, ngừng cấp tác vụ mới, huỷ các yêu cầu PhotoKit đang chờ, đóng handle, bỏ phần kết quả chưa hoàn tất. Chỉ cache phân tích từng mục đã hoàn chỉnh. Không công bố danh sách có thể dọn từ lượt huỷ.
- Đóng cửa sổ đang quét thủ công sẽ huỷ quét và giải phóng ảnh xem trước. Khi đang ghi, giữ model đến khi có kết quả, không gửi lại lệnh khi mở lại. Quét nền đã bật có vòng đời riêng.
- Command Palette hiện lấy danh mục từ IslandTool. M4 thêm một giá trị IslandTool cho Clean Photos và đăng ký riêng trong CommandPaletteCatalog như các lệnh ngoài nhóm. Cập nhật các switch, kiểm tra tính duy nhất và thứ tự gợi ý. M10 dùng lại hành động cho Island, không thêm mục trùng, không làm tràn lưới hiện tại.
- Lưu trữ và phục hồi sau lỗi theo [quyết định 002](decisions/002-photo-storage.md).

## Luồng M7 trong bản thử

`PhotoCleanerModel` yêu cầu thêm phân tích khi quét từ trang tương tự. `PhotoScanCoordinator` hoàn thành phân loại chính xác trước. `SimilarityDetector` đọc lại SHA-256 theo luồng, kiểm tra phiên bản, dùng đặc trưng hợp lệ từ SQLite hoặc yêu cầu thumbnail tối đa 512 px. Mỗi thời điểm chỉ phân tích một ảnh. Bộ trích xuất được tiêm qua closure để test không cần mô hình Vision. Kiểm tra lại quyền thư viện trước khi trả kết quả, huỷ kết quả nếu phát hiện thu hồi.

`VisualReport` chỉ giữ nhóm ở ba mức, lý do, cảnh báo, các chữ ký đã ẩn, số mục bỏ qua và bằng chứng SHA-256 trong phiên. Ảnh và vector không được đưa lên MainActor. Khi đổi mức, dựng lại chính sách chọn và xoá lựa chọn cũ, phục hồi bản giữ tay theo đúng ID nhóm. Xác nhận có hiệu lực cho một kế hoạch trong một phiên.

`PhotoVisualIndex` lưu đặc trưng theo nguồn, tài sản, phiên bản và SHA-256 mới đọc. Khoá nguồn và định danh đều đã băm. Bảng visual được bổ sung khi mở chỉ mục v1. Lượt quét đủ cập nhật dấu hiện diện cả với ảnh chỉ xuất hiện một lần. Quyền giới hạn và mục không đủ làm bản giữ không ghi đặc trưng. `PhotoReviewStore` dùng một SQLite riêng tại Application Support/Zenith/CleanPhotos/Reviews trong ứng dụng. Chỉ lưu chữ ký nhóm, không lưu lựa chọn, dữ liệu khuôn mặt riêng lẻ hoặc xác nhận.

## Luồng M8

`PhotoKitDriver` và `FolderPhotoSource` truyền cờ ảnh màn hình qua `PhotoAsset.Details`. Nhận biết theo metadata ngay khi liệt kê. Bộ lọc tuổi và dung lượng chỉ dùng dữ liệu của lượt quét hiện tại. `PhotoScanCoordinator` ghi giờ bắt đầu từ đồng hồ có thể thay bằng fake, `PhotoCleanerModel` nhận Calendar để kiểm thử ranh giới ngày.

`PhotoBlurDetector` chỉ chạy khi người dùng quét từ Ảnh nghi mờ. Sau bước xác minh bản gốc, đọc lần lượt từng thumbnail tối đa 512 px, kiểm tra lại phiên bản, quyền và các cờ bảo vệ. `PhotoSharpness` dùng Accelerate và Core Graphics trên máy, không phụ thuộc vào Vision. Đổi quyền Photos trong khi phân tích có thể làm huỷ kết quả để tránh trả về dữ liệu đã mất quyền. `PhotoBlurReport` giữ ID ảnh nghi mờ và số lượng mục không đo được. Đóng cửa sổ hoặc đổi nguồn sẽ bỏ báo cáo.

`PhotoFocusIndex` lưu một trong ba kết luận cho mục đủ điều kiện trong bảng SQLite focus. Bảng được tạo khi mở chỉ mục hiện có. Dùng khoá đã băm, phiên bản tài sản và thuật toán. Không lưu ảnh, đường dẫn hay điểm vùng. Không dùng cache cho nguồn bị giới hạn hoặc ảnh chưa đủ điều kiện làm bản giữ. Cập nhật dấu hiện diện trong transaction hiện có, bỏ hàng cũ khi quét đủ nguồn và xoá khi thu hồi nguồn. Đổi phiên bản SimilarityDetector từ 1 lên 2 để không tái sử dụng điểm đã thiếu độ nét. Chữ ký bỏ qua của nhóm tương tự cũng thay đổi theo phiên bản.

## M9 · Tổ chức nội dung và video

- `PhotoCleanerModel` quyết định loại quét theo trang. `PhotoScanCoordinator` chỉ gọi `PhotoContentAnalyzer` trong lượt quét Văn bản và mã. Sau khi xác minh nguồn, bộ phân tích đọc từng ảnh thu nhỏ tối đa 1.600 px, gọi `VisionEngineService.analyze` một lần cho cả chữ và mã, kiểm tra lại metadata và quyền. Chỉ trả về chuỗi tìm kiếm chuẩn hoá và tập nhãn. Không ghi kết quả vào `PhotoIndexStore`.
- `PhotoSource.videoAssets()` tách luồng phim khỏi quét ảnh thường. `FolderPhotoSource` lọc tệp và xác minh track bằng AVFoundation. `PhotosLibrarySource` lấy ID video, dùng một tài nguyên gốc loại video duy nhất. `DuplicateDetector` xử lý từng loại riêng. Quét video không đọc hay thay thế cache ảnh. Khi chuyển giữa ảnh và video, model huỷ kết quả cũ vì các adapter chỉ giữ một danh mục tệp đang có hiệu lực.
- `PhotoCatalogFilter` kiểm tra từng điều kiện trên cùng một mục. `PhotoSourceComparison` ghi số mục theo nguồn và mức đầy đủ của hai phía. Phạm vi tệp gộp các thư mục đã chọn. Tệp nằm trong hai gốc lồng nhau có thể đóng góp vào số đếm của cả hai gốc nhưng có một ID duy nhất trong kết quả.
- `PhotoHistoryStore` dùng cùng SQLite riêng cho đánh giá, tách khỏi cache phân tích. Sau thao tác được xác nhận, `PhotoHistoryEntry` nhận các số tổng hợp từ `PhotoCleanupResult`. Thêm một dòng và giới hạn 30 dòng trong một giao dịch. Không gửi lại lệnh dọn khi lưu lịch sử lỗi.

## M10 · Tích hợp trong Zenith

- Island, Cleaner và Command Palette dùng chung `PhotoCleanerWindowController`. Palette lấy hành động qua nhóm công cụ Island, bỏ đăng ký rời của M4. Controller quan sát trạng thái và tiến trình để phát `PhotoActivity` gồm số đã xử lý, tổng nếu biết và cờ đang phân tích.
- `AppComposition` khởi động một Task kiểm tra hạn mỗi 60 giây trong tiến trình Zenith và huỷ nó khi thoát. Nếu không có lịch hoặc cửa sổ thì không tạo model. Một lượt đến hạn dùng cùng model và coordinator. Khi cửa sổ đang duyệt kết quả, có dấu chọn, báo cáo hoặc thao tác khác thì hoãn.
- `PhotoAutomation` dùng thời gian truyền vào để kiểm thử lịch, chỉ ghi UserDefaults trong cấu hình tương tác hoặc miền thử riêng. Mỗi lịch chứa chu kỳ, hạn kế tiếp, danh sách nguồn, bookmark thư mục và mốc số bản dư. Bản ghi tắt được loại bỏ.
- Vùng thả Shelf xác định bằng bounds AppKit trong đúng cửa sổ. Thả vào Clean Photos mở cửa sổ không tự phục hồi lịch để tránh hai tác vụ tranh quyền chọn nguồn. Model lọc đầu vào, gộp thư mục trùng định danh và chỉ chạy quét chính xác với nguồn hợp lệ.
- `PhotoIndexStore` cung cấp số byte, thao tác xoá cache và huỷ chỉ mục từng nguồn. SQLite v2 lưu khoá nguồn Apple Photos ổn định, định danh từng ảnh vẫn chứa phiên. Cơ sở dữ liệu review độc lập lưu lịch sử và nhóm bỏ qua.

## M12 · Ổn định Vision và hồi quy

VisionConcurrencyLimiter dùng actor quản lý hàng đợi FIFO. VisionEngineService chạy suy luận đồng bộ trên DispatchQueue với autoreleasepool. Khi huỷ, gỡ yêu cầu chờ, kiểm tra trước khi chạy và loại kết quả muộn. Chỉ trả lượt khi suy luận đã kết thúc. Backend chụp cung cấp ID màn hình chính để mô phỏng không cần WindowServer.

## M13 · Lịch quét và kiểm tra hồi quy

PhotoAutomation xác thực bản ghi UserDefaults trước khi khôi phục. Mỗi nguồn dùng một khoá duy nhất. Khoá thư viện hệ thống dùng chung với chỉ mục và không mang bookmark. Thư mục phải có khoá 32 byte khác khoá thư viện cùng bookmark có dữ liệu. Lúc phân giải, đối chiếu danh tính thư mục như trước. Lịch không hợp lệ giữ trạng thái tắt trong bộ nhớ. Chỉ cấu hình lại khi người dùng chủ động chọn nguồn. Không thay định dạng lưu trữ hay di chuyển dữ liệu.
