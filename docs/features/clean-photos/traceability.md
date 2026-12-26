# Ma trận yêu cầu → kiểm thử → bằng chứng

[Trang duyệt](README.md) · [Chức năng và chỉ tiêu](requirements.md) · [An toàn](data-safety.md) · [Kịch bản và đáp án](test-plan.md)

M0 có 76 liên kết chính. Mỗi ID dưới đây có đầu vào, bước kiểm tra và kết quả cần quan sát trong kế hoạch test. Tìm theo mã CP-TEST để đọc ca tương ứng. Cột cuối ghi trạng thái **thực thi**, độc lập với trạng thái duyệt tài liệu. Khi triển khai, bổ sung tên hàm Swift, liên kết RED, GREEN và báo cáo theo mốc. Chỉ chuyển sang Đạt sau khi có bằng chứng đủ mọi biến thể.

Các mã dài trong ví dụ lập kế hoạch được chuẩn hoá để tránh hai hệ ID. CP-DUP-001 và CP-DUP-002 là hai biến thể của CP-005. CP-SAFE-001 ứng với SAFE-04, CP-SAFE-002 ứng với SAFE-05, CP-CLOUD-001 ứng với SAFE-09.

## Quét và dọn

| Yêu cầu | Nội dung | Mốc | Test ID | Suite chính | Thực thi |
|---|---|---|---|---|---|
| CP-001 | Apple Photos | M2 | CP-TEST-001 | PhotoLibrarySourceTests | [Đạt với thư viện giả](reports/m2.md) |
| CP-002 | Thư mục | M2 | CP-TEST-002 | PhotoFolderScannerTests | [Một phần, thiếu RAW giải mã được](reports/m2.md) |
| CP-003 | Nhiều nguồn | M2 | CP-TEST-003 | PhotoAssetTests | [Đạt trong sandbox](reports/m2.md) |
| CP-004 | Ổ ngoài | M2 | CP-TEST-004 | PhotoFolderScannerTests | [Đạt với ổ mô phỏng](reports/m2.md) |
| CP-005 | Trùng chính xác | M3 | CP-TEST-005 | PhotoDuplicateDetectorTests | [Đạt trong sandbox](reports/m3.md) |
| CP-006 | Nhóm | M3 | CP-TEST-006 | PhotoGroupingTests | [Đạt trong sandbox](reports/m3.md) |
| CP-007 | Chọn thông minh | M4 | CP-TEST-007 | PhotoSelectionPolicyTests | [Đạt trong sandbox](reports/m4.md) |
| CP-008 | Giữ bản | M4 | CP-TEST-008 | PhotoSelectionPolicyTests | [Đạt trong sandbox](reports/m4.md) |
| CP-009 | Xem nhanh | M4 | CP-TEST-009 | PhotoCleanerModelTests | [Đạt trong sandbox](reports/m4.md) |
| CP-010 | So sánh | M4 | CP-TEST-010 | PhotoCleanerModelTests | [Đạt trong sandbox](reports/m4.md) |
| CP-011 | Tổng quan | M4 | CP-TEST-011 | PhotoCleanerModelTests | [Đạt trong sandbox](reports/m4.md) |
| CP-012 | Xem lại | M4 | CP-TEST-012 | PhotoCleanerE2ETests | [Đạt trong sandbox](reports/m4.md) |
| CP-013 | Dọn | M5 | CP-TEST-013 | PhotoCleanerE2ETests | [Một phần, Photos thật bị khoá](reports/m5.md) |
| CP-014 | Vòng đời quét | M2 | CP-TEST-014 | PhotoScanCoordinatorTests | [Đạt trong sandbox](reports/m2.md) |
| CP-015 | Quét tăng dần | M3 | CP-TEST-015 | PhotoIndexStoreTests | [Đạt trong sandbox](reports/m3.md) |
| CP-016 | Loại trừ | M2 | CP-TEST-016 | PhotoFolderScannerTests | [Đạt trong sandbox](reports/m2.md) |
| CP-017 | Đối chiếu | M3 | CP-TEST-017 | PhotoSourceComparisonTests | [Đạt trong sandbox](reports/m3.md) |
| CP-018 | Báo cáo | M5 | CP-TEST-018 | PhotoCleanerE2ETests | [Đạt với báo cáo giả lập](reports/m5.md) |

## Phân tích ảnh

| Yêu cầu | Nội dung | Mốc | Test ID | Suite chính | Thực thi |
|---|---|---|---|---|---|
| CP-101 | Ảnh tương tự | M7 | CP-TEST-101 | PhotoSimilarityTests | [Một phần, chờ Vision và F-AI](reports/m7.md) |
| CP-102 | Thay đổi kích thước | M7 | CP-TEST-102 | PhotoSimilarityTests | [Đạt pHash, khoảng cách giả lập](reports/m7.md) |
| CP-103 | Bản chỉnh sửa | M7 | CP-TEST-103 | PhotoSimilarityTests | [Đạt xoay, cắt và màu với vector giả lập](reports/m7.md) |
| CP-104 | Chuỗi chụp | M7 | CP-TEST-104 | PhotoGroupingTests | [Đạt với EXIF và PhotoKit giả](reports/m7.md) |
| CP-105 | Ảnh mờ | M8 | CP-TEST-105 | PhotoQualityTests | [Đạt trên mẫu tổng hợp, chưa hiệu chỉnh ảnh thực](reports/m8.md) |
| CP-106 | Ảnh nên giữ | M7 | CP-TEST-106 | PhotoQualityTests | [Đạt xếp hạng, chờ Vision thật](reports/m7.md) |
| CP-107 | Khuôn mặt | M7 | CP-TEST-107 | PhotoQualityTests | [Đạt với điểm mặt giả lập](reports/m7.md) |
| CP-108 | Phơi sáng | M7 | CP-TEST-108 | PhotoQualityTests | [Đạt với tín hiệu tổng hợp](reports/m7.md) |
| CP-109 | Ngưỡng | M7 | CP-TEST-109 | PhotoSimilarityTests | [Đạt đổi mức, chưa hiệu chỉnh](reports/m7.md) |
| CP-110 | Giải thích | M7 | CP-TEST-110 | PhotoCleanerModelTests | [Đạt với dữ liệu mẫu](reports/m7.md) |
| CP-111 | Bỏ qua | M7 | CP-TEST-111 | PhotoIndexStoreTests | [Đạt khi mở lại SQLite](reports/m7.md) |
| CP-112 | Tự giữ | M7 | CP-TEST-112 | PhotoSelectionPolicyTests | [Đạt với thao tác ghi giả](reports/m7.md) |

## Phân loại

| Yêu cầu | Nội dung | Mốc | Test ID | Suite chính | Thực thi |
|---|---|---|---|---|---|
| CP-201 | Ảnh màn hình | M8 | CP-TEST-201 | PhotoScreenshotTests | [Đạt trên tệp tạm và PhotoKit giả](reports/m8.md) |
| CP-202 | Tuổi ảnh | M8 | CP-TEST-202 | PhotoScreenshotTests | [Đạt ngày biên và thiếu ngày](reports/m8.md) |
| CP-203 | OCR | M9 | CP-TEST-203 | PhotoScreenshotTests | [Tìm kiếm và quyền đạt, còn OCR thật](reports/m9.md) |
| CP-204 | Mã QR, barcode | M9 | CP-TEST-204 | PhotoScreenshotTests | [Đạt trên quan sát giả, còn đọc mã thật](reports/m9.md) |
| CP-205 | Tài liệu | M9 | CP-TEST-205 | PhotoScreenshotTests | [Đạt trên bố cục tổng hợp](reports/m9.md) |
| CP-206 | Hoá đơn | M9 | CP-TEST-206 | PhotoScreenshotTests | [Đạt trên văn bản tổng hợp](reports/m9.md) |
| CP-207 | Ảnh lớn | M8 | CP-TEST-207 | PhotoCleanerModelTests | [Đạt ngưỡng byte, sắp xếp và khoá](reports/m8.md) |
| CP-208 | Video lớn | M9 | CP-TEST-208 | PhotoLibrarySourceTests | [Đạt trên tệp tạm và PhotoKit giả](reports/m9.md) |
| CP-209 | Video trùng | M9 | CP-TEST-209 | PhotoDuplicateDetectorTests | [Đạt MOV, khác khung cuối, va chạm hash](reports/m9.md) |
| CP-210 | Bộ lọc | M9 | CP-TEST-210 | PhotoCleanerModelTests | [Đạt phép giao và bảo vệ lựa chọn](reports/m9.md) |
| CP-211 | Chưa thấy ở nguồn kia | M9 | CP-TEST-211 | PhotoSourceComparisonTests | [Đạt hai chiều và giới hạn quyền](reports/m9.md) |
| CP-212 | Lịch sử | M9 | CP-TEST-212 | PhotoIndexStoreTests | [Đạt lưu, giới hạn, xoá và mở lại](reports/m9.md) |

## Tích hợp

| Yêu cầu | Nội dung | Mốc | Test ID | Suite chính | Thực thi |
|---|---|---|---|---|---|
| CP-301 | Lối vào | M4 | CP-TEST-301 | PhotoCleanerRegressionTests | [Đạt trong sandbox](reports/m4.md) |
| CP-302 | Dynamic Island | M10 | CP-TEST-302 | PhotoCleanerRegressionTests | [Cùng cửa sổ và tiến trình, còn thử Island trực tiếp](reports/m10.md) |
| CP-303 | Drop Shelf | M10 | CP-TEST-303 | PhotoCleanerE2ETests | [Vùng thả ẩn và nguồn tạm, còn Finder trực tiếp](reports/m10.md) |
| CP-304 | Lịch quét | M10 | CP-TEST-304 | PhotoScanCoordinatorTests | [Đạt với đồng hồ mô phỏng và bookmark thật](reports/m10.md) |
| CP-305 | Thông báo | M10 | CP-TEST-305 | PhotoCleanerModelTests | [Đạt logic đếm, còn bấm bảng trên màn hình](reports/m10.md) |
| CP-306 | Bàn phím | M10 | CP-TEST-306 | PhotoCleanerRegressionTests | [Đạt sự kiện phím trong AppKit ẩn](reports/m10.md) |
| CP-307 | Bộ đệm | M10 | CP-TEST-307 | PhotoIndexStoreTests | [Đạt xoá cache, mở lạnh và nâng cấp SQLite](reports/m10.md) |
| CP-308 | Quyền riêng tư | M10 | CP-TEST-308 | PhotoLibrarySourceTests | [Đạt quyền giả, ngắt ổ và thu hồi qua nhiều phiên](reports/m10.md) |

## An toàn

| Yêu cầu | Nội dung | Mốc | Test ID | Suite chính | Thực thi |
|---|---|---|---|---|---|
| SAFE-01 | Chỉ dọn sau thao tác chủ động | M5 | CP-TEST-SAFE-01 | PhotoCleanerE2ETests | [Luồng tương tác](reports/m5.md) và [quét theo lịch chỉ đọc](reports/m10.md) |
| SAFE-02 | Khởi tạo không chọn | M4 | CP-TEST-SAFE-02 | PhotoCleanerModelTests | [Đạt trong sandbox](reports/m4.md) |
| SAFE-03 | Chọn thông minh chỉ cho trùng chính xác | M4 | CP-TEST-SAFE-03 | PhotoSelectionPolicyTests | [Đạt trong sandbox](reports/m4.md) |
| SAFE-04 | Luôn còn bản hợp lệ | M5 | CP-TEST-SAFE-04 | PhotoSafetyTests | [Đạt trên tệp tạm](reports/m5.md) |
| SAFE-05 | Xác nhận có phạm vi | M5 | CP-TEST-SAFE-05 | PhotoRemovalServiceTests | [Đạt trong sandbox](reports/m5.md) |
| SAFE-06 | Chỉ chuyển tệp vào Trash | M5 | CP-TEST-SAFE-06 | PhotoRemovalServiceTests | [Đạt với Trash giả](reports/m5.md) |
| SAFE-07 | Chỉ dùng PhotoKit để thay đổi thư viện | M5 | CP-TEST-SAFE-07 | PhotoRemovalServiceTests | [Đạt với giả lập, chưa xác minh trên thư viện thử](reports/m5.md) |
| SAFE-08 | Không quét bên trong thư viện | M2 | CP-TEST-SAFE-08 | PhotoFolderScannerTests | [Đạt trong sandbox](reports/m2.md) |
| SAFE-09 | Chỉ dùng dữ liệu cục bộ | M2 | CP-TEST-SAFE-09 | PhotoLibrarySourceTests | [Đạt trong sandbox](reports/m2.md) |
| SAFE-10 | Xác minh lại khi ghi | M5 | CP-TEST-SAFE-10 | PhotoSafetyTests | [Đạt với tệp tạm và Photos giả](reports/m5.md) |
| SAFE-11 | Bảo vệ đường dẫn | M5 | CP-TEST-SAFE-11 | PhotoSafetyTests | [Một phần, cần kiểm tra ổ rời và alias thực](reports/m5.md) |
| SAFE-12 | Bảo vệ tài sản đặc biệt | M5 | CP-TEST-SAFE-12 | PhotoSafetyTests | [Đạt với cờ bảo vệ và tệp đi kèm](reports/m5.md) |
| SAFE-13 | Áp dụng whitelist hiện hành | M5 | CP-TEST-SAFE-13 | PhotoSafetyTests | [Đạt trên tệp tạm](reports/m5.md) |
| SAFE-14 | Đối chiếu chéo nguồn chỉ đọc | M5 | CP-TEST-SAFE-14 | PhotoSourceComparisonTests | [Đạt trong sandbox](reports/m5.md) |
| SAFE-15 | Tách đường dọn hệ thống | M5 | CP-TEST-SAFE-15 | PhotoCleanerRegressionTests | [Một phần, kiểm tra lối gọi và quét home tạm](reports/m5.md) |
| SAFE-16 | Hạch toán từng mục | M5 | CP-TEST-SAFE-16 | PhotoRemovalServiceTests | [Đạt với bộ ghi giả](reports/m5.md) |
| SAFE-17 | Giữ riêng tư | M2 | CP-TEST-SAFE-17 | PhotoSafetyTests | [Đạt trong sandbox](reports/m2.md) |
| SAFE-18 | Không chắc chắn thì dừng | M5 | CP-TEST-SAFE-18 | PhotoSafetyTests | [Đạt trong mô phỏng](reports/m5.md) |

## Chất lượng

| Yêu cầu | Nội dung | Mốc | Test ID | Suite chính | Thực thi |
|---|---|---|---|---|---|
| NFR-01 | Độ đúng bản sao | M6 | CP-TEST-NFR-01 | PhotoDuplicateDetectorTests | [Đạt 65 cặp F100 và 650 cặp F1K](reports/m6.md) |
| NFR-02 | An toàn và riêng tư | M6 | CP-TEST-NFR-02 | PhotoSafetyTests | [Đạt với thư mục tạm và spy, thiếu đo mạng độc lập](reports/m6.md) |
| NFR-03 | Độ phủ | M6 | CP-TEST-NFR-03 | PhotoCleanerRegressionTests | [76 mã có test qua, 91,45% dòng Core. Còn bước nghiệm thu thủ công](reports/m10.md) |
| NFR-04 | AI | M7 | CP-TEST-NFR-04 | PhotoSimilarityTests | [Chưa nghiệm thu F-AI](reports/m7.md) |
| NFR-05 | Huỷ | M6 | CP-TEST-NFR-05 | PhotoScanCoordinatorTests | [Đạt ở model, 30 lượt huỷ](reports/m6.md) |
| NFR-06 | Bộ nhớ | M6 | CP-TEST-NFR-06 | PhotoPerformanceTests | [Đạt trên nguồn mô phỏng với SQLite và cửa sổ thật, 8K trên đĩa](reports/m6.md) |
| NFR-07 | Trải nghiệm | M6 | CP-TEST-NFR-07 | PhotoCleanerRegressionTests | [264 ảnh chụp, chưa đánh giá VoiceOver bằng tai](reports/m10.md) |
| NFR-08 | Tương thích | M6 | CP-TEST-NFR-08 | PhotoCleanerRegressionTests | [Đạt gói tạm, thiếu Release chuẩn và hồi quy đầy đủ](reports/m6.md) |

## Bằng chứng nền tảng M1

Các ca sau kiểm tra từng hợp đồng trong [PhotoAssetTests](../../../Tests/ZenithCoreTests/PhotoCleanerTests/PhotoAssetTests.swift). Chúng chưa nghiệm thu adapter, bộ phát hiện trùng, xác nhận hay dọn thật. Xem [báo cáo RED và GREEN](reports/m1.md).

| Phạm vi | Ca M1 và hàm Swift | Điều kiện đã kiểm tra |
|---|---|---|
| CP-003 | 01 identity, 02 boundaries | Gộp gốc lồng nhau, tách volume và thư viện, chặn dữ liệu nguồn không nhất quán |
| CP-006, SAFE-04, SAFE-14 | 03 group | Bản giữ thuộc nhóm, thành viên không trùng ID và cùng phạm vi |
| CP-001, CP-004, SAFE-09 | 04 permissions, 05 stream, 06 unavailable, 12 uncertain | Không tự hỏi quyền, giới hạn mục, thu hồi giữa chừng, mất ổ, thiếu bản gốc |
| CP-015, SAFE-18 | 07 cacheAndClock, 13 invalidEvidence | Phiên bản, thuật toán, gốc, đồng hồ giả, không ghi kết quả đọc thiếu |
| CP-012, SAFE-04, SAFE-12, SAFE-14 | 08 plans, 11 multipleTargets, 14 libraryPlan | Chặn đích bị khoá và mâu thuẫn, sai phạm vi, tràn số hoặc kết quả thiếu |
| CP-013, CP-018, SAFE-05, SAFE-16 | 09 removal, 11 multipleTargets | Fake ghi một lượt, không lặp lệnh, chỉ cộng byte thành công |
| CP-005, NFR-01 | 10 fixture | 100 PNG giải mã được, đúng tên và nhóm độc lập theo công thức F100 |
| NFR-08 | PhotoCleanerRegressionTests.minimumSystem, UpdateInstallerTests.macOS27Rollout, MinimumSystemMarkerTests.rolloutCompatibility | Kiểm tra plist và dòng phát hành, chặn 26.x, chấp nhận 27.0 và 27.3 |

## Bằng chứng nguồn chỉ đọc M2

[Nhật ký kiểm chứng](reports/m2.md) ghi phạm vi mô phỏng và giới hạn thử trên thiết bị. Tên bên dưới trỏ đến các hàm Swift Testing trong [thư mục test](../../../Tests/ZenithCoreTests/PhotoCleanerTests/).

| Mã | Hàm kiểm tra | Nội dung |
|---|---|---|
| CP-001 | permissions, independent, purpose, chunks, measuredSize, revokeDuringScan, actualClient, noPurposeString | Không tự xin quyền, thu hồi, từ chối, giới hạn, bản dịch, đọc theo khối và đếm byte |
| CP-002 | recursive, formats, disguised, pairedRaw | Giải mã, tên Unicode, nhận diện tệp hỏng, loại RAW, cặp RAW + JPEG |
| CP-003 | overlapping, changedRevision | Nguồn lồng nhau, gốc lặp, volume khác, Photos, quét lại với ít nguồn hơn |
| CP-004 | replaced | Ba loại ổ mô phỏng, đổi định danh khi đang đọc |
| CP-014 | progress, cancel, cancelsRequest | F100, một lượt, một lần kết thúc, huỷ và bỏ callback trễ |
| CP-016 | exclusions, pairedRaw, companionNames, disguised, changedFile | Loại trừ theo thành phần, liên kết, sidecar và whitelist mới |
| SAFE-08 | packages, changedParent | Package trực tiếp, gián tiếp, khác hoa thường hoặc bị tráo |
| SAFE-09 | placeholder, localOnly, nativePolicy, errorMapping, failurePaths | Tệp không có dữ liệu cục bộ, tắt mạng cho cả hai yêu cầu và ánh xạ lỗi |
| SAFE-17 | redaction, sanitizedMetadata | Chỉ xuất bộ đếm, chặn lỗi từ nguồn chứa dữ liệu nhạy cảm |

## Bằng chứng phát hiện trùng M3

[Báo cáo M3](reports/m3.md) ghi kết quả và cách chạy trong sandbox. Hai tệp kiểm thử là [phát hiện và đối chiếu](../../../Tests/ZenithCoreTests/PhotoCleanerTests/PhotoDuplicateDetectorTests.swift) và [SQLite](../../../Tests/ZenithCoreTests/PhotoCleanerTests/PhotoIndexStoreTests.swift).

| Mã | Hàm kiểm tra | Nội dung |
|---|---|---|
| CP-005 | manifests, collision, sizes, unavailable, realVariants, lostRepresentative | F100, F1K, va chạm, phân chia khối, thiếu byte, đổi EXIF, đổi kích thước, mất đại diện |
| CP-006 | ordering, keeper, macBeforeDrive | 101 bản, 100 phép so, thứ tự ưu tiên, bản trên máy trước ổ ngoài, dung lượng dư và phiên bản nhóm |
| CP-015 | incremental, survivingSingleton, writeFailure, forged, transaction, access, linkedCache, invalidation, badSchema, realVariants | Mở lại, đổi một tệp, đổi thuật toán, thu hồi quyền, lỗi ghi, rollback, cách ly và xoá cache |
| CP-017 | both, partial | Không nhân số cặp, tách nhóm cùng phạm vi, kiểm tra hai chiều với iCloud và quyền hạn chế |

## Bằng chứng giao diện M4

[Báo cáo M4](reports/m4.md) phân biệt kiểm thử Swift Testing với [kiểm thử cửa sổ](../../../Tests/PhotoCleanerUI/PhotoSmoke.swift). Các test chính nằm trong [PhotoCleanerModelTests.swift](../../../Tests/ZenithCoreTests/PhotoCleanerTests/PhotoCleanerModelTests.swift) và [PhotoCleanerRegressionTests.swift](../../../Tests/ZenithCoreTests/PhotoCleanerTests/PhotoCleanerRegressionTests.swift).

| Mã | Hàm kiểm tra | Hành vi đã kiểm tra |
|---|---|---|
| CP-007 | smart | Tập hiển thị, giữ các lựa chọn khác, bỏ chọn |
| CP-008 | keep, compare | Không mất bản cuối, đổi bản giữ không tự chọn bản cũ |
| CP-009 | preview, access, PhotoSmoke | EXIF, trường thiếu, mã phiên và tiêu điểm |
| CP-010 | compare, access, PhotoSmoke | Cặp khác nhau, thay ứng viên, quay lại đúng nhóm |
| CP-011 | totals, emptyFolder | Tổng byte, số chưa biết, lượt quét rỗng |
| CP-012 | review, PhotoSmoke | Hai nguồn, bỏ chọn, xác nhận riêng và huỷ |
| CP-301 | launch, PhotoSmoke | Ba truy vấn, hai lối mở, cùng NSWindow, không tự quét |
| SAFE-02 | reset, revoke, changedFile, stop, reactivation | Khởi tạo, huỷ, đóng, quét lại, mất quyền, thay tệp và ngắt ổ |
| SAFE-03 | exclusions | Nhóm hợp lệ đối chứng với nhóm tương tự, thiếu bằng chứng, khoá và chéo nguồn |

## Bằng chứng dọn ảnh M5

[Báo cáo M5](reports/m5.md) ghi kết quả RED và GREEN. Các tên hàm dưới đây thuộc [kiểm thử dọn ảnh](../../../Tests/ZenithCoreTests/PhotoCleanerTests/PhotoRemovalServiceTests.swift), [PhotoKit](../../../Tests/ZenithCoreTests/PhotoCleanerTests/PhotoKitDriverTests.swift) và [hồi quy](../../../Tests/ZenithCoreTests/PhotoCleanerTests/PhotoCleanerRegressionTests.swift).

| Mã yêu cầu | Test | Bằng chứng chính |
|---|---|---|
| CP-013, SAFE-01 | scopedCleanup | Xác nhận riêng, quét lại và chọn lại, byte bản giữ |
| CP-018 | failedRefresh | Báo cáo còn nguyên sau khi quét lại lỗi |
| SAFE-04 | lostKeeper, keeperRace, driveCopyGoesFirst | Bản giữ mất giữa hai đích hoặc ngay trong lần mở cuối, bản duy nhất trên máy không bị chọn khi ổ ngoài có bản cũ hơn |
| SAFE-05 | once, cancellation, removeSource | Huỷ, đổi nguồn và ngăn phát lại mã cũ |
| SAFE-06, SAFE-16 | partial, trashOutcomes, uncertainSubmission | Từ chối, huỷ, mất phản hồi, dừng hàng đợi, chỉ cộng byte thành công |
| SAFE-07 | photosCancel, rejectUnprovenWrite | Từ chối lệnh giả mạo, huỷ một giao dịch, không ghi tệp |
| SAFE-10, SAFE-11, SAFE-12, SAFE-13 | tamper, staleDigest, deniedCoordination, protectedTargets | Thay dữ liệu, inode, liên kết, tệp phụ, whitelist và các cờ bảo vệ |
| SAFE-14 | ambiguousReference | Khoá bản sao tệp khớp tài sản có thể tham chiếu |
| SAFE-15 | isolated | Quét với home tạm và kiểm tra đường gọi của Quick Clean |
| SAFE-18 | lostAccess | Mất quyền, mất nguồn hoặc không đọc được bản giữ |

## Bằng chứng nghiệm thu M6

[Báo cáo M6](reports/m6.md) ghi kết quả chạy, giới hạn và các ca còn thiếu. Có test tự động qua cho từng mã và đủ điều kiện phát hành là hai kết luận riêng.

| Chỉ tiêu | Test Swift hoặc chương trình kiểm tra |
|---|---|
| NFR-01 | PhotoDuplicateDetectorTests.manifests so từng cặp không thứ tự và kiểm tra lỗi |
| NFR-02 | PhotoSafetyTests.isolatedMoves đối soát nguồn và thư mục nhận, kiểm tra cờ mạng của LibraryDouble |
| NFR-03 | PhotoCleanerRegressionTests.releaseEvidence và [kiểm tra CI](../../../scripts/check_clean_photos.sh) |
| NFR-05 | PhotoScanCoordinatorTests.cancelLatency đo phản hồi và thời gian dừng ở ba giai đoạn |
| NFR-06 | PhotoPerformanceTests.eightK, fixtureBoundaries và [benchmark](../../../Tests/PhotoCleanerUI/PhotoBenchmark.swift) |
| NFR-07 | PhotoCleanerRegressionTests.localizedWindow và [kiểm thử ngoài màn hình](../../../Tests/PhotoCleanerUI/PhotoSmoke.swift) |
| NFR-08 | minimumSystem, MinimumSystemMarkerTests, UpdateInstallerTests và verify_deployment_target.sh |

## Bằng chứng nghiệm thu M10

Xem [báo cáo M10](reports/m10.md), [test tích hợp](../../../Tests/ZenithCoreTests/PhotoCleanerTests/PhotoIntegrationTests.swift) và [test giao diện](../../../Tests/PhotoCleanerUI/PhotoSmoke.swift).

| Mã | Ca thực thi |
|---|---|
| CP-302 | islandLaunch, islandBindings, IslandToolsTests và PhotoSmoke kiểm tra cửa sổ cùng tiến trình |
| CP-303 | shelf, islandBindings, IslandDropTests và hit test PhotoShelfTarget trong PhotoSmoke |
| CP-304 | scheduledGate, restrictedPlan, scheduledNotices, scheduleScope và detachedVolume |
| CP-305 | scheduledNotices, partialSchedule, scheduleScope |
| CP-306 | shortcuts và chuỗi NSEvent trong PhotoSmoke |
| CP-307 | analysisStorage, migrateSourceKeys |
| CP-308 | privacy, detachedVolume, librarySessions, migrateSourceKeys |

## M11 · Nghiệm thu phát hành

M11 bổ sung bảy nhóm kiểm chứng liên mốc, giữ nguyên 76 mã gốc. Xem [tiêu chí và test](m11.md), [kết quả](reports/m11.md), [thử khôi phục](../../../Tests/PhotoCleanerUI/test_photo_uat.py) và [thử cửa sổ](../../../Tests/PhotoCleanerUI/test_photo_desktop.py). Phải nghiệm thu riêng F-AI, PhotoKit và trải nghiệm thủ công.

## M12 · Ổn định Vision và hồi quy

[Báo cáo và giới hạn nghiệm thu](reports/m12.md)

| ID | Kiểm thử | Kết quả |
|---|---|---|
| ST-1 | VisionPermitTests | Đạt trong sandbox |
| ST-2 | VisionEdgeCaseTests, VisionEngineTests, VisionStressChallengerTests, VisionChallenger2EmpiricalTests | 40/40 ngoài sandbox, stress 5/5 lượt cuối |
| ST-3 | ScreenCaptureServiceTests, AdversarialCaptureStressChallengerTests, MultiDisplayResolutionTests | Mô phỏng đạt, kiểm tra màn hình thật đạt ngoài sandbox |
| ST-4 | test_suite_runner.py, test_each_suite.sh | Runner đạt, 160 suite trong sandbox và 24 chạy lại ngoài sandbox |
| ST-5 | check_clean_photos.sh, test_photo_uat.py, verify_deployment_target.sh | Đạt trên gói thử nội bộ |

## M13 · Kiểm tra sau rà soát

| Mã | Yêu cầu liên quan | Kiểm thử | Bằng chứng |
|---|---|---|---|
| R13-1 | NFR-03 | RunnerTests.test_inventory_contract, test_isolation_and_reporting | [RED và GREEN](reports/m13.md) |
| R13-2 | NFR-03 | RunnerTests.test_inventory_contract và tổng kết mỗi suite | [Đối chiếu số lượng](reports/m13.md) |
| R13-3 | CP-304, CP-305 | PhotoCleanerModelTests.invalidSchedule, scheduledNotices, partialSchedule và PhotoScanCoordinatorTests.scheduledGate | [Lịch lưu](reports/m13.md) |
| R13-4 | NFR-03 | check_clean_photos.sh, test_photo_uat.py và test_each_suite.sh | [Hồi quy M13](reports/m13.md) |

## M14 · Đường dẫn và nghiệm thu cục bộ

| ID | Kiểm tra | Kết quả |
|---|---|---|
| A14-1 | CleanerDataSafetyTests.equivalentHomePaths và CleanerAuditTests | Đạt với hai tiền tố |
| A14-2 | AppUninstallerFlowTests, AppUninstallerServiceTests, AppUninstallerSafetyTests | Đạt với hai tiền tố |
| A14-3 | PhotoDesktop, D03 và D08 | Giải phóng đủ 20 phiên. [Còn thiếu trace](reports/m14.md) |
| A14-4 | test_each_suite, test_photo_ui, benchmark_photos, UAT, check_clean_photos | [Báo cáo M14](reports/m14.md) |

## M15 · Đánh giá ảnh tương tự

| Mã | Bằng chứng | Nghiệm thu |
|---|---|---|
| AI15-1 | PhotoSimilarityTests.distributedHashChanges, crowdedTimeline | Đạt ca hồi quy tổng hợp |
| AI15-2 | EvaluationTests.test_scoring, test_all_scene_pairs | [Đạt kiểm tra công cụ](reports/m15.md), chưa xác nhận F-AI |
| AI15-3 | EvaluationTests.test_manifest | Đạt kiểm tra cấu trúc, chưa có dữ liệu độc lập |
| AI15-4 | PhotoDesktopTests.test_profile_lifecycle, leaks | 20/20 điểm, còn D08 |

## M16 · Kiểm tra bản thử

| Mã | Kiểm tra | Kết quả |
|---|---|---|
| R16-1 | PrivacyShieldAuditTests.assignedPorts, PSA-07, PSA-08 | Đạt 5 lượt liên tiếp sau khi xin quyền và đạt lại trong nhóm hồi quy |
| R16-2 | EvaluationTests.test_aspect_preserving_fixtures, --aspect-benchmark | [Đạt trên mẫu](reports/m16.md). F-AI chưa nghiệm thu |
| R16-3 | ReleaseCheckTests, photo_release_check.py trên RC1 | 5 test đạt. Đã chặn bản thử thiếu điều kiện phát hành |
| R16-4 | test_each_suite, check_clean_photos, test_photo_uat, test_photo_ui, benchmark_photos, bundle_app | [Đối chiếu M16](reports/m16.md), 1.778 test có lượt đạt sau khi ghép hai môi trường |

## M17 · Hồi quy và chuẩn bị phân phối

| Mã | Bằng chứng | Kết quả |
|---|---|---|
| R17-1 | RegressionEvidenceTests | Đạt 5 ca và thử với runner thật |
| R17-2 | ReleaseCheckTests | Từ chối xác nhận cũ, thay byte, thay CDHash và thiếu inventory |
| R17-3 | photo_regression.py, check_clean_photos.sh | [Báo cáo riêng cho từng phiên bản](reports/m17.md) |
| R17-4 | DistributionTests.test_version_advances_from_310, CLI, plist | 3.2.0 build 10, macOS 27.0 |
| R17-5 | DistributionTests | Đạt với mã ký giả và kiểm tra ký ad hoc, chưa có Developer ID |
| R17-6 | ReleaseCheckTests, CheckUpgrade.swift | Chặn phát hành và thay thế tự động sai chữ ký |
| R17-7 | PackageTests | Đạt với hdiutil giả và kiểm tra chặn ứng viên thật. Chưa tạo DMG phát hành |

## Sau M17 · RC3

| Yêu cầu | Bài kiểm tra | Bằng chứng |
|---|---|---|
| BUILD-01 | SymbolTests.test_bundle_preserves_last_good_app | Bản cũ còn nguyên khi sai phiên bản, ký lỗi và khi phải khôi phục |
| BUILD-02 | SymbolTests.test_matching_architectures_and_uuids, verify_release_symbols.py | [Kiểm tra UUID và DWARF](reports/rc3.md) |
| AUDIO-01 | ADV-M7-22, 23, 24 và 26 | Tách kho cài đặt, chạy lặp giữ nguyên tải 80 tác vụ |
| AUDIO-02 | AudioFeedbackManagerTests.firstPlaybackUsesPersistedVolume | [Tôn trọng mức âm lượng đã lưu](reports/rc3.md) |
