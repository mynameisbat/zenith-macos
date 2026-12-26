# Nâng toàn bộ Zenith lên macOS 27.0

**Đánh giá M0 · 15/12/2026.** Chủ dự án đã chọn mức tối thiểu 27.0 cho ứng dụng, đồng thời yêu cầu chờ duyệt M0 mới đổi cấu hình repository. Kết quả dưới đây dùng bản sao tạm, không thay Zenith.app đang có. Phân biệt thay đổi bắt buộc của bản phát hành với các đề xuất refactor cần được duyệt riêng.

**Cập nhật sau duyệt.** [Báo cáo M1](reports/m1.md) ghi kết quả trên cấu hình thật của repository. Các phép thử M0 dưới đây chỉ là mốc so sánh ban đầu.

## 1. Kết luận kỹ thuật

**Có thể biên dịch Zenith hiện tại với đích 27.0 mà chưa phải viết lại module nào.** Nâng đích làm lộ 11 vị trí dùng API bị đánh dấu deprecated trong mã quay màn hình. Đây là ưu tiên refactor rõ nhất. Không tìm thấy nhánh #available hay #unavailable theo hệ điều hành trong Sources để xoá hàng loạt. Không có bằng chứng rằng đổi đích tự làm ứng dụng chạy nhanh hơn.

### Thử nghiệm có thể lặp lại

- Mã nguồn là trạng thái working tree tại HEAD c6cadd5 kèm các sửa đổi sẵn có. Máy thử Apple Silicon, macOS 27.3, Xcode 27.2, Swift 6.4.2. Không phải phép thử runtime trên đúng 27.0.
- Sao chép Sources, Tests, Localization, scripts và manifest sang thư mục tạm. Chỉ thay mục platforms trong bản sao từ `.macOS(.v26)` sang `.macOS("27.0")`. Giữ swift-tools-version 6.2. Đặt cache SwiftPM và Clang trong vùng ghi được. Dùng sandbox của môi trường thực thi, tắt lớp sandbox con của SwiftPM cho các lần build trong sandbox.
- Kiểm tra Debug bằng `swift build --build-tests`. Kiểm tra Release bằng `swift build -c release`, sau đó thử riêng `swift build -c release -debug-info-format none`. Dùng `xcrun vtool -show-build` trên Zenith và libZenithNowPlayingAdapter.dylib, đối chiếu LC_BUILD_VERSION.
- Chạy mỗi suite hiện có trong một tiến trình `swift test --skip-build --filter` riêng. Đối chứng cùng máy với đích 26.0 cho những lỗi liên quan encoder và Vision. Không dùng ảnh người dùng, không thu màn hình hoặc âm thanh thật.

| Phép thử | Kết quả | Diễn giải |
|---|---|---|
| Debug kèm build test | Đạt | Cả app và adapter ghi minos 27.0. |
| Release mặc định trong sandbox | Bị chặn | dsymutil báo Operation not permitted khi tạo dSYM cho adapter. Không chạy Release ngoài sandbox. |
| Release bỏ debug info trong sandbox | Đạt | App và adapter đều có minos 27.0. Chưa chứng minh luồng phát hành tạo dSYM, ký và đóng gói. |
| MinimumSystemMarkerTests, UpdatePolicyAndScheduleTests | 6/6 và 22/22 | Các test hiện có kiểm tra bộ phân tích và chính sách. Phải thêm ca chuyển 26 → 27 sau duyệt. |
| CommandPaletteTests, CommandPalettePlacementTests, IslandNoticeTextTests | 11/11, 5/5 và 5/5 | Chưa thử điều hướng thật qua menu bar. |
| CleanupToolModelTests, LocalizationTableTests | 10/10 và 4/4 | Áp dụng cho công cụ và chuỗi hiện có, chưa có Clean Photos. |
| ScreenRecordingTests | 17/19 trong sandbox | REC-18 và REC-19 lỗi Cannot Encode khi tạo writer H.264, lặp lại khi chạy riêng tuần tự và cùng lỗi ở đích 26.0. Cả 19/19 đạt khi chạy lại trên bản 27.0 ngoài sandbox với quyền đã cấp. |
| VisionEngineTests | Không hoàn tất | V-01 đến V-03 lỗi OCR hoặc CVPixelBuffer. Fixture QR ở VisionTestImageGenerator.swift dòng 155 gọi fatalError khi Core Image không tạo được CGImage. Tái hiện cả đích 26 và 27 trong sandbox. Chưa kết luận nguyên nhân riêng của Vision. |

Tám suite có kết quả cuối trong sandbox đạt **80/82 test**. Vision là suite thứ chín bị dừng, không cộng các ca chạy dở vào mẫu số. Không tính lần chạy lại ngoài sandbox như một lần đạt trong sandbox. Chưa chạy toàn bộ CI, chưa xác minh codec trên mọi máy, quyền hệ thống, ký app, DMG, cập nhật thực hay hiệu năng.

## 2. P0 · Thay đổi bắt buộc sau duyệt M0

| Hạng mục | Việc cần làm | Cách nghiệm thu |
|---|---|---|
| Manifest | Dùng .macOS("27.0") trong Package.swift. Interface PackageDescription trên Xcode 27.2 đánh dấu .v27 từ tools 6.4. Dùng chuỗi để giữ tools 6.2. | swift package dump-package trả 27.0, build app và test trên SDK 27. Không tuyên bố compiler Swift 6.2 đã được thử. |
| Đóng gói | Đặt LSMinimumSystemVersion 27.0 trong scripts/bundle_app.sh, giữ create_dmg.sh đọc từ plist. | Build bản tạm, đọc lại plist và cả hai binary bằng vtool. Dòng phát hành phải chính xác `Minimum macOS: 27.0`. Chặn nếu lệch. |
| Cập nhật | Giữ logic phiên bản tổng quát và test cũ. Thêm fixture release, staged app và tải thủ công có mức 27.0. | Máy giả 26.x nhận cảnh báo cần 27 trước khi thay app. 27.0 và 27.x đi tiếp nếu các kiểm tra khác đạt. Không ghi đè bản đang dùng. |
| CI | Workflow hiện chạy macos-26. Cần môi trường 27+ có SDK 27 để thực thi test mới. | Kiểm tra phiên bản máy, SDK và Swift đầu job. Chạy Debug, Release chuẩn và test từng suite. Bắt buộc có kết quả thật trên 27 trước phát hành. |
| Phân phối | Đổi badge, điều kiện cài, README, CLAUDE.md, website/index.html và website/demo.html. Ghi rõ bản cuối cho người dùng hệ cũ. | Không còn thông báo yêu cầu 26 cho bản mới. Không thay các ví dụ lịch sử hoặc fixture test phiên bản cũ hàng loạt. |

**Phụ thuộc CI.** Tại thời điểm khảo sát, chưa tìm thấy nhãn macos-27 trong [danh sách GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners) và [runner-images](https://github.com/actions/runner-images). Kiểm tra lại khi triển khai. Dùng runner chính thức khi đã được công bố và xác minh thực tế. Nếu chưa có, cần máy 27+ cô lập dùng một lần, có kiểm soát mã được phép chạy. Không chạy mã PR không tin cậy trên máy cá nhân. Khi chưa có runner phù hợp, báo CI bị chặn. Không thay nhãn tuỳ đoán hoặc coi việc build trên 26 là bằng chứng chạy test trên 27.

## 3. P1 · Refactor có bằng chứng từ compiler

### Quay màn hình và microphone

**Đã xong (2026-12-26).** Cả 11 vị trí dưới đây đã được thay; cùng một lệnh kiểm tra báo 11 cảnh báo ở mã cũ và 0 ở mã mới. Số dòng bên dưới là của mã cũ. Cách làm hiện tại nằm trong `.claude/rules/recording.md`. Còn lại: quay thử thật với microphone.

Mười vị trí tại RecordingAssetWriter.swift dòng 17, 55, 56, 60, 72, 76, 81, 97, 166, 168 và một vị trí tại ScreenCaptureKitRecordingBackend.swift dòng 242. Đếm theo đường dẫn và vị trí duy nhất, không đếm lặp theo số lần compiler phát cảnh báo.

1. **Writer.** Dùng receiver cho pixel buffer và sample buffer của AVAssetWriter cùng start() có xử lý lỗi. Phân biệt [appendImmediately](https://developer.apple.com/documentation/avfoundation/avassetwriterinput/pixelbufferreceiver/appendimmediately%28_%3Awith%3A%29) khi ghi thời gian thực với append chờ có chỗ. Giữ thứ tự timestamp, quy tắc bỏ frame và trộn thành một track stereo 48 kHz. Giới hạn hàng đợi audio, kiểm thử nghẽn kéo dài. Không khởi tạo một Task không giới hạn cho mỗi sample.
2. **Mic.** Chuyển installTap cũ sang [AVAudioNode.installAudioTap](https://developer.apple.com/documentation/avfaudio/avaudionode) có throws, cập nhật bộ đổi mẫu nhận buffer chỉ đọc. Xử lý thiết bị bận, không có mic và lỗi cài tap. Giữ hành vi quay video và âm thanh hệ thống khi mic lỗi.
3. **Kiểm thử trước khi thay.** Tách adapter nhận sample khỏi phần trộn để fake được ready, backpressure và lỗi kết thúc. Bổ sung ca frame trễ, audio tới trước video, mất thiết bị, dừng hai lần và không có frame. Giữ REC-18 và REC-19 dùng encoder thật trong môi trường hỗ trợ. Kiểm tra MOV/MP4, H.264/HEVC, thời lượng, một track AAC, trim và GIF. Tiêu chí hoàn thành là 11 cảnh báo biến mất, không tắt warning, các hợp đồng trên giữ nguyên.

### Vision và test dữ liệu ảnh

Fixture QR đang chỉ định useSoftwareRenderer bằng false và gọi fatalError khi tạo ảnh thất bại. Đổi fixture sang lỗi có thể báo bằng Swift Testing, thử bộ dựng phần mềm cho fixture hoặc nạp QR chuẩn sẵn có. Tách test hình học, mock, dữ liệu và hợp đồng khỏi test OCR thật. Ghi riêng kết quả chạy Vision có phần cứng. Sửa fixture không đủ để kết luận V-01 đến V-03 đã đạt.

### Clean Photos

Dùng trực tiếp filename và [dataSize](https://developer.apple.com/documentation/photos/phassetresource/datasize-5lxva) của PHAssetResource trên 27. Tránh đọc toàn bộ tệp khác kích thước khi đủ thông tin. Giá trị nil vẫn phải đọc luồng cục bộ nếu được phép. Không coi metadata là bằng chứng trùng. Cân nhắc khoá ảnh được người dùng xếp hạng cao trong Photos sau khi có đặc tả riêng cho rating.

## 4. P2 · Cải tiến có thể thử độc lập

| Cơ hội | Giá trị và cách quyết định |
|---|---|
| Command Hub | MenuBarController đang tự xử lý leftMouseUp và rightMouseUp. Thử [NSStatusItem.expandedInterfaceDelegate](https://developer.apple.com/documentation/appkit/nsstatusitem/expandedinterfacedelegate) cho phiên mở Hub để cải thiện bàn phím và menu tracking. Kiểm tra chuột phải, Esc, đổi app, đóng khi mất focus và chế độ chỉ menu. Không chạy song song hai cơ chế mở. |
| Audio của ScreenCaptureKit | SDK 27 có SCRecordingOutputConfiguration.mixesAudioWithMicrophone. Thử một backend riêng và đối chiếu với AudioTimelineMixer ở luồng thiếu mic, âm thanh lệch và xuất video. Chỉ thay khi đạt tương đương về âm thanh, codec và điều khiển bitrate. |
| Quay lại đoạn vừa diễn ra | SCClipBufferingOutput có thể hỗ trợ lưu đoạn vừa qua. Đây là tính năng riêng cần opt-in, chỉ báo đang ghi, ngân sách bộ nhớ và đánh giá riêng tư. Không bật theo việc nâng hệ điều hành. |
| Xem lại sau khi quay | SCRecordingEditor có luồng xem trước hệ thống cho file của SCRecordingOutput hoặc SCClipBufferingOutput. Không giả định hỗ trợ trực tiếp mọi file do writer riêng tạo. Cần giữ trim và GIF hiện hành. |

Các gợi ý ScreenCaptureKit đối chiếu với header SDK 27.2 và [tài liệu framework](https://developer.apple.com/documentation/screencapturekit). Chưa thử nghiệm hành vi thực tế của các API mới.

## 5. Những phần nên giữ

- Giữ kiến trúc SwiftPM, AppKit và SwiftUI hiện hành. Liquid Glass đã có. Không chuyển toàn bộ ObservableObject hoặc đổi kiến trúc chỉ vì nâng mục tiêu.
- Không xoá fallback theo thiết bị như DDC, gamma, quyền mic hoặc kiểm tra biểu tượng động. Nâng phiên bản hệ điều hành không chứng minh khả năng phần cứng hay quyền.
- Kiểm tra riêng adapter Now Playing, màn hình ảo, DDC, hotkey, pasteboard, quyền ghi màn hình và Accessibility trên app đóng gói trước phát hành. Đây là các điểm tích hợp cần smoke test, chưa thấy bằng chứng buộc phải viết lại.
- Tách thay đổi P0 thành đợt nhỏ có test tương thích. Các nhánh P1/P2 không tự nhập vào phạm vi Clean Photos. So sánh CPU, RAM, frame rơi và độ trễ trước/sau nếu muốn tuyên bố cải thiện hiệu năng.
