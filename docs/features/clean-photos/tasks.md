# Công việc, phụ thuộc và báo cáo nghiệm thu

[Trang duyệt](README.md) · [Ma trận](traceability.md) · [Đánh giá macOS 27](macos-27.md)

## M0 · Đã duyệt ngày 15/12/2026

- [x] Đối chiếu nhu cầu với tính năng sẵn có trong Zenith và các công cụ macOS.
- [x] Ghi yêu cầu, tiêu chí nghiệm thu, luồng UI, hợp đồng dữ liệu, thuật toán và quy tắc dọn.
- [x] Lập danh mục test, ma trận truy vết và các quyết định kỹ thuật.
- [x] Đánh giá nâng tối thiểu toàn bộ app lên macOS 27.0 bằng bản sao tạm.
- [x] Chủ dự án duyệt bản 0.1, yêu cầu triển khai M1 và nâng toàn bộ ứng dụng lên macOS 27.0.

**M1 · Đã được chủ dự án duyệt.** Đã triển khai mô hình, các giao thức, dịch vụ giả, F100 và cấu hình 27.0. [Báo cáo kiểm chứng](reports/m1.md) ghi phạm vi đạt trong sandbox và điều kiện CI trước phát hành. Thay đổi hành vi hoặc phạm vi ghi cần cập nhật yêu cầu, test và quyết định liên quan trước khi thực hiện.

**M2 · Đã được chủ dự án duyệt.** [Báo cáo M2](reports/m2.md) ghi bằng chứng trong sandbox và phần chưa kiểm chứng với RAW, ổ rời và thư viện Photos thử nghiệm. Các trường hợp chưa chứng minh độc lập vẫn bị khoá.

**M3 · Đã được chủ dự án duyệt.** [Báo cáo M3](reports/m3.md) ghi các vòng RED và GREEN, đối chiếu F100 và F1K, quét có cache và các giới hạn. Không đưa đối chiếu chéo nguồn vào kế hoạch dọn.

**M4 · Đã được chủ dự án duyệt.** [Báo cáo M4](reports/m4.md) ghi các vòng TDD, cửa sổ SwiftUI, điều khiển bàn phím, kiểm tra giao diện bằng ảnh tổng hợp và giới hạn của bản chỉ đọc.

**M5 · Chủ dự án đã duyệt ngày 16/12/2026, giữ giới hạn ghi Photos.** [Báo cáo M5](reports/m5.md) ghi xác nhận một lần, kiểm tra lại hai bản, tích hợp Trash và báo cáo. Đã kiểm thử giao dịch Photos bằng giả lập. Theo ADR 003, vẫn khoá ghi Photos hệ thống vì chưa chứng minh được tính độc lập của tài sản. Chưa xác minh trên thư viện dùng một lần.

**M6 · Đã được chủ dự án duyệt.** [Báo cáo kiểm chứng](reports/m6.md) ghi kết quả E2E, 8K, F10K, F50K, độ phủ, khả năng huỷ, kiểm tra giao diện và các điều kiện còn thiếu trước phát hành. [Hướng dẫn dùng thử](usage.md). Việc duyệt M5 không mở khoá nhánh PhotoKit chưa xác minh.

**M7 · Đã được chủ dự án duyệt.** [Báo cáo kiểm chứng M7](reports/m7.md) ghi các lượt RED, kết quả chạy lại và giới hạn Vision. Chưa nghiệm thu CP-101 và NFR-04 trên F-AI độc lập.

**M8 · Bản thử trong sandbox.** [Báo cáo kiểm chứng M8](reports/m8.md) ghi nhận CP-105, CP-201, CP-202, CP-207, các giới hạn thử nghiệm và kết quả hồi quy. M8 đã được duyệt.

**M9 · Bản thử trong sandbox.** [Báo cáo M9](reports/m9.md) theo dõi CP-203 đến CP-206 và CP-208 đến CP-212. Đã nối Core, giao diện, bản dịch, test và kiểm tra chấp nhận. Còn kiểm chứng Vision trên môi trường có dịch vụ đầy đủ và PhotoKit trên thư viện thử tách biệt. Chủ dự án đã duyệt M9.

**M10 · Bản thử trong sandbox.** [Báo cáo M10](reports/m10.md) theo dõi CP-302 đến CP-308. Đã nối Island, Shelf, lịch, thông báo cục bộ, phím, bộ đệm và quyền. Cần thử kéo thả trực tiếp từ Finder, quyền thật và VoiceOver trên máy kiểm thử trước khi phát hành.

## Thứ tự triển khai

| Mốc | Phụ thuộc | Việc thực hiện sau RED | Điều kiện bàn giao |
|---|---|---|---|
| M1 · Nền tảng | M0 đã duyệt | Áp dụng P0 trong đánh giá 27. Tạo kiểu miền, seam đọc/ghi, fake, đồng hồ, generator và manifest F100. | Chứng minh 27.0 ở SwiftPM và gói thử. Các fake không chạm thư viện hay Trash thật. Có test hợp đồng định danh, nguồn và quyền. Ghi rõ môi trường CI còn thiếu. |
| M2 · Nguồn chỉ đọc | M1 | Quét gốc đã chọn, ổ rời, PhotoKit, quyền, giới hạn đọc, tiến trình và huỷ. | Đạt các ca M2. Lập bảng khả năng xác minh tài sản tham chiếu, chia sẻ, RAW, bản chỉnh sửa và placeholder trên SDK 27. Đưa tình huống chưa hỗ trợ về chỉ đọc. |
| M3 · Đối chiếu | M2 | Hash theo luồng, so byte, nhóm, kết quả chéo nguồn và cache SQLite. | F100, F1K khớp đáp án, kiểm tra va chạm, dữ liệu cũ, rollback, lượt quét ấm và độc lập nguồn. |
| M4 · Giao diện | M3 | Cửa sổ, hai lối mở, preview, so sánh, bản giữ, duyệt, model có thể test, phím cơ bản. | Dùng fake để đi đến xác nhận. Không gửi lệnh ghi. Đủ nhãn và trạng thái hỗ trợ truy cập ban đầu. |
| M5 · Dọn thật | M4 và bằng chứng an toàn M2 | Thêm adapter ghi, xác nhận từng nguồn, kiểm tra cuối và báo cáo từng đích. | Đạt đủ 18 quy tắc SAFE. Xác minh luồng thực trên thư viện dùng một lần. Nhánh chưa đủ bằng chứng bị khoá và báo chưa đạt. |
| M6 · v1.0 | M5 | E2E, benchmark, stress, hồi quy, kiểm tra đóng gói, chuỗi dịch, trợ năng, hướng dẫn. | CP-001…018 và CP-301, SAFE cùng các NFR đến hạn đạt. Có CI 27, release chuẩn, báo cáo độ phủ và bằng chứng thủ công. |
| M7 · v1.1 | M6 | Vision, pHash, chuỗi ảnh, điểm chất lượng, giải thích, bỏ qua và giữ tay. | Đạt các ca M7 trên F-AI độc lập, đo precision và recall. Chạy lại SAFE với lựa chọn tay. |
| M8 · v1.2 | M7 | Ảnh mờ, screenshot, tuổi ảnh và ảnh lớn. | Không chọn tự động các nhóm này. Đạt ca mờ, nền mờ, ngày biên, dung lượng biên và hồi quy. |
| M9 · v1.3 | M8 | OCR, mã, tài liệu, hoá đơn, video, lọc nâng cao, đối chiếu phần thiếu, lịch sử. | Không lưu OCR bền vững, không tách Live Photos, không gọi ứng dụng ngoài từ QR. Đạt các ca M9. |
| M10 · v1.4 | M9 | Island, Shelf, quét nền, thông báo, hoàn thiện phím, cache và quyền. | Đạt toàn bộ ma trận gồm cả thao tác nền, không trùng lịch, không thêm lệnh xoá tự động hoặc tràn giao diện Island. |
| M11 · Nghiệm thu | M10 đã duyệt | Dữ liệu mẫu, kiểm tra cửa sổ, Vision, an toàn, hiệu năng và gói thử | [Chưa đủ điều kiện phát hành](reports/m11.md) |

CP-003, CP-301, CP-306 và NFR-08 có công việc trải nhiều mốc. Ma trận chỉ ghi mốc phải có bằng chứng hoàn chỉnh đầu tiên. Mọi mốc sau phải chạy lại test bị ảnh hưởng. Giữ các đề xuất cải tiến quay màn hình và menu bar ngoài tiêu chí nghiệm thu tính năng ảnh cho tới khi được duyệt riêng.

## Điều kiện hoàn tất từng mốc triển khai

- [ ] Có đặc tả được duyệt, mã yêu cầu ổn định, dữ liệu và tiêu chí đạt xác định trước.
- [ ] Test chạy được, đã ghi bằng chứng RED đúng lý do, sau đó GREEN cùng ca.
- [ ] Đã refactor, chạy unit, integration, an toàn và hồi quy theo phạm vi. Không bỏ qua test lỗi.
- [ ] Đã kiểm tra giao diện, trợ năng và ngôn ngữ khi thay UI. Đã đo chỉ tiêu hiệu năng đến hạn.
- [ ] Đã cập nhật ma trận, báo cáo, giới hạn còn lại và hướng dẫn sử dụng tương ứng.
- [ ] Không còn yêu cầu đến hạn bị chặn hoặc chưa chứng minh. Không phát hành khi còn nguy cơ tác động sai dữ liệu.

## Báo cáo M0 · 15/12/2026

| Mục | Kết quả |
|---|---|
| Bàn giao | 12 tài liệu theo kế hoạch và một báo cáo riêng cho macOS 27. |
| Độ phủ đặc tả | 50 yêu cầu CP, 18 quy tắc SAFE, 8 chỉ tiêu NFR. 76 ca nghiệm thu dự kiến, mỗi mã có một dòng ma trận chính. |
| Kiểm tra tài liệu | Kiểm kê file, ID, ánh xạ một-một, tên suite, liên kết nội bộ và cấu trúc bảng Markdown. |
| Thử nền tảng | [Kết quả build và hồi quy hiện có](macos-27.md). Không thay cấu hình repo, không thử ghi vào thư viện ảnh. |
| Chưa có | Chưa có test triển khai Clean Photos, độ phủ code, benchmark hay nghiệm thu PhotoKit thật. |
| Rủi ro | Khả năng nhận diện tài sản chia sẻ/tham chiếu, môi trường CI 27, lỗi encoder và Core Image trong sandbox, bước tạo dSYM của bản release chuẩn. |
| Trạng thái | Chủ dự án đã duyệt ngày 15/12/2026. |

## Mẫu báo cáo M1–M10

Ghi một báo cáo cho mỗi mốc trong thư mục reports của tính năng khi triển khai.

| Trường | Bằng chứng |
|---|---|
| Mốc, ngày, revision | Commit, phiên bản yêu cầu và danh sách ID đã xử lý |
| Môi trường | Máy, RAM, macOS, Swift, Xcode, SDK, quyền, loại sandbox và nguồn test |
| Dữ liệu | Phiên bản fixture, số mục, tổng byte, tỉ lệ định dạng và tình trạng cache |
| RED / GREEN | Lệnh, mã test, lý do thất bại ban đầu và kết quả sau khi sửa |
| Test | Số phát hiện, đã chạy, đạt, lỗi, chưa chạy, bị chặn, thời lượng và lý do |
| Chất lượng | Dòng đã phủ/tổng dòng, TP/FP/FN, RSS, CPU, thời gian nguội/ấm, độ trễ huỷ khi áp dụng |
| Bảo vệ dữ liệu | So sánh tập ID và byte trước/sau, số lệnh ghi, số yêu cầu mạng, các adapter giả đã dùng |
| UI và phát hành | Ảnh fixture sáng/tối, VoiceOver, chuỗi dịch, thông tin bundle, binary và updater |
| Kết luận | Đạt hoặc chưa đạt, điều kiện còn thiếu, cách tái hiện và liên kết bằng chứng đã loại dữ liệu cá nhân |

## M12 · Ổn định Vision và hồi quy

M12 đã triển khai ST-1 đến ST-5 và [báo cáo kiểm chứng](reports/m12.md), chờ duyệt. Giữ các mục nghiệm thu thực tế còn thiếu của M11.

## M13 · Rà soát, refactor và hồi quy

M12 đã được duyệt. M13 đã triển khai R13-1 đến R13-4, chờ duyệt. [Báo cáo](reports/m13.md) ghi kết quả trên cùng binary qua nhiều lượt. Còn vấn đề so sánh đường dẫn /private/tmp, thiếu lượt hồi quy sạch trong một môi trường và các bước nghiệm thu thực tế từ M11.

## M14 · Đường dẫn và nghiệm thu cục bộ

Đã sửa lỗi A14-1 và A14-2. A14-3 còn thiếu trace hợp lệ cho D08. Xem [kết quả A14-4 và các bước còn mở](reports/m14.md). Chưa phát hành.

## M15 · Đánh giá ảnh tương tự

M15 đã triển khai phiên bản 3 của thuật toán tìm ứng viên và công cụ chấm điểm. Còn F-AI độc lập và trace D08. Xem [báo cáo](reports/m15.md).

## M16 · Kiểm tra bản thử

M15 đã được duyệt. [M16](m16.md) đã sửa lỗi cổng 0, đo ảnh mẫu khác tỉ lệ, thêm kiểm tra trước phát hành và tạo RC1. [Báo cáo](reports/m16.md) chờ duyệt. Giữ F-AI chưa nghiệm thu. Trước khi phát hành cần thu đủ hồ sơ theo [danh sách kiểm tra](uat-checklist.md), gồm D08, kiểm thử trên máy tách biệt và một lượt hồi quy đầy đủ trong cùng môi trường.

## M17 · Hồ sơ hồi quy và chuẩn bị phân phối

M16 đã được duyệt. M17 bổ sung quy trình kiểm tra từng lượt, bản 3.2.0 build 10, ký Developer ID và đóng gói từ ứng dụng đã duyệt. Xem [báo cáo](reports/m17.md). Việc còn mở gồm chứng chỉ và notarization, F-AI độc lập, D01–D09, thử nâng cấp trên máy tách biệt, kiểm tra lại gói có chữ ký cuối và duyệt phát hành. Không tái sử dụng báo cáo của bản thử cho gói ký lại.

## Sau M17 · RC3

Đã xử lý lỗi âm lượng đã lưu, tách dữ liệu test và kiểm tra đóng gói cùng dSYM. [Báo cáo RC3](reports/rc3.md) ghi rõ các điều kiện phát hành còn thiếu.
