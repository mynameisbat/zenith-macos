# Nghiệm thu Clean Photos trên macOS 27

Ghi phiên bản ứng dụng, SHA-256 gói, máy, macOS, ngôn ngữ, thời điểm, kết quả thực tế và lỗi cho từng bước. Dùng một bản sao của bộ thử. Không dùng thư viện chính. Dừng ngay khi tác động ra ngoài nguồn thử hoặc mất bản giữ.

## Tự động trong sandbox

1. Chạy `python3 Tests/PhotoCleanerUI/test_photo_uat.py`. Đọc thư mục mới sau dòng Verified fixture. Lệnh không nhận thư mục đích. `input` chứa 1.000 PNG, `before.json` chứa SHA-256, `result.json` chứa số liệu. Test huỷ và gửi lại mã xác nhận cũ trước khi xác nhận mới. Kiểm tra riêng các mục chuyển, các mục giữ và byte khôi phục. Thư mục recovery phải rỗng khi xong.
2. Chạy `scripts/check_clean_photos.sh "$TMPDIR/clean-photos-checks"`, `scripts/test_photo_ui.sh --all`, `scripts/benchmark_photos.sh` và `scripts/test_each_suite.sh`. So số test thực chạy với danh sách phát hiện. Không cộng hai lần các suite trùng nhau.
3. Sau khi đã build test, `scripts/test_photo_vision.sh` chạy riêng bốn suite dùng ảnh tổng hợp. `scripts/probe_photo_content.sh` thử chữ, QR và mã vạch. `scripts/evaluate_photo_similarity.sh --probe` chỉ chứng minh mô hình trích xuất được đặc trưng.
4. Chỉ chạy `python3 Tests/PhotoCleanerUI/test_photo_desktop.py` trên phiên desktop dành cho kiểm tra. Cửa sổ dùng dữ liệu trong RAM, không có bộ ghi. Chạy ngoài sandbox cần phê duyệt riêng.

## Trên máy thử có giao diện

| Ca | Thao tác | Kết quả phải thấy |
|---|---|---|
| D01 | Giải nén bộ thử, chọn đúng thư mục input. Quét lại từ Cleaner, Command Palette và Island | 1.000 ảnh, 210 nhóm, 290 bản dư. Một cửa sổ, không tự chọn |
| D02 | Thả input vào vùng Clean Photos trên Shelf. Thử thả tệp rời và gói thư viện mẫu rỗng | Chỉ thư mục hợp lệ được quét. Không truy cập gói Photos |
| D03 | Chọn bản dư, ⌘Delete, huỷ. Thử Return, Space và Esc khi xác nhận | Không tự gửi lệnh dọn, không có tệp bị chuyển |
| D04 | Chỉ trên máy thử tách biệt và được phép, chuyển một bản sao thử vào Trash, khôi phục qua Finder | Bản giữ nguyên vẹn, tệp phục hồi đúng SHA-256. Không làm trống Trash |
| D05 | Bật lịch với nguồn thử, khởi động lại, ngủ qua hạn. Thêm bản sao rồi đợi hai lượt | Chỉ thông báo số tăng, bấm mở đúng phiên, không tự dọn |
| D06 | Quét bản sao trên ổ ngoài. Tháo ổ an toàn rồi quay lại duyệt | Báo mất kết nối, ngăn dọn nếu không xác minh được |
| D07 | VoiceOver, Tab, giao diện sáng tối, thu nhỏ cửa sổ, nghe nhãn điều khiển và trạng thái | Có tên, trạng thái, tiêu điểm đúng và thao tác huỷ khả dụng |
| D08 | Instruments Allocations và Leaks, lặp quét và đóng cửa sổ 20 lần | Không giữ các phiên cũ, không có rò rỉ mới. Đo RSS riêng |
| D09 | Trên tài khoản thử riêng được duyệt, kiểm tra quyền PhotoKit, thu hồi khi preview đang mở. Thử iCloud trên thư viện thử được cô lập khi có phép | Không xin quyền nền, xoá kết quả không còn quyền, không tự tải bản gốc. Không bật thư viện cá nhân |

## Bằng chứng F-AI

Cần manifest được khoá, ảnh được phép sử dụng, hai người duyệt độc lập, tối thiểu 200 cặp dương và 200 cặp âm. Tách cảnh hiệu chỉnh khỏi cảnh kiểm thử. Chạy `scripts/evaluate_photo_similarity.sh /đường/dẫn/manifest.json`. Ghi SHA-256 manifest, revision, từng nhóm và toàn bộ TP, FP, TN, FN. Chỉ đạt nếu precision ≥ 95% và recall ≥ 85%. Không thay bằng PNG của UAT-01.

## Quyết định

Chặn phát hành nếu còn dữ liệu chưa đo, ca bắt buộc thất bại hoặc chưa chạy, lỗi nghiêm trọng chưa xử lý hay thiếu bằng chứng phân phối. Bản ký ad hoc chỉ dành cho thử nội bộ.

## Kiểm tra gói trước khi duyệt phát hành (M17)

Giải nén ứng dụng vào thư mục thử riêng, đối chiếu SHA-256 của ZIP và xác minh danh sách tag cục bộ đã đầy đủ. Chạy lệnh sau từ thư mục gốc của Zenith.

```sh
python3 -B scripts/photo_release_check.py "/path/to/Zenith.app"
```

Lần đầu không có hồ sơ, kết quả phải là `BLOCKED` với mã thoát 1. Kiểm tra phiên bản cao hơn tag ổn định dạng `vX.Y.Z` lớn nhất trong kho cục bộ. Công cụ kiểm tra mã ứng dụng, số build, quyền Photos, macOS 27.0 trên plist và hai binary, chữ ký, Developer ID và vé notarization đính kèm. Thiếu tag hợp lệ cũng chặn phát hành. Không tra cứu phiên bản trên máy chủ.

Sau khi người chịu trách nhiệm đối chiếu từng kết quả với đúng bản ký cuối, cung cấp tệp JSON qua `--proof /path/to/proof.json`. Chỉ điền các trường đã có bằng chứng. Để trống những mục còn thiếu. Nếu gói được ký lại, kiểm tra lại hồ sơ với CDHash mới.

| Trường | Bằng chứng |
|---|---|
| `cdhash` | Giá trị 40 chữ số thập lục phân viết thường từ chữ ký của ứng dụng được duyệt |
| `review` | Đối tượng có từng khoá từ `D01` đến `D09`. Chỉ ghi `"verified"` sau khi kiểm tra từng ca trên gói đích |
| `regression` | SHA-256 viết thường của tệp JSON hồi quy đầy đủ. Từ M17, chỉ ghi `"verified"` sẽ bị từ chối |
| `update_compatibility` | `"verified"` sau khi thử cập nhật từ phiên bản trước trên môi trường thử, bảo toàn cài đặt và dữ liệu |
| `fai` | Đối tượng chứa `manifest` là SHA-256 viết thường của bộ nhãn đã khoá và bốn số nguyên không âm `tp`, `fp`, `fn`, `tn` của mức Vừa trên bộ độc lập |

Công cụ tính lại ngưỡng từ số đếm. Người duyệt phải xác minh nguồn, tính độc lập, chữ ký của đơn vị phát hành và dữ liệu gốc của báo cáo. JSON là lời xác nhận của người duyệt, không chứa ảnh hay đường dẫn ảnh. Mã 0 với `READY_FOR_REVIEW` cho phép trình duyệt thủ công. Mọi kết quả khác đều dừng quy trình. Công cụ không ký, cài đặt hoặc phát hành ứng dụng.

### Thu bằng chứng hồi quy một lượt

Dùng cùng mã nguồn tạo gói phát hành, bộ test và báo cáo độ phủ. Giữ gói đã ký trong thư mục riêng. Người duyệt phải đối chiếu bản dựng với nguồn và xác nhận máy thử không có dữ liệu cá nhân. Chạy trong sandbox nếu đủ dịch vụ. Khi cần quyền ngoài sandbox, xin riêng trước khi chạy. Đừng gộp kết quả từ các lần thử.

```sh
work=$(mktemp -d)
app="/path/to/Zenith.app"
python3 -B scripts/photo_release_check.py "$app" > "$work/preflight.json"
```

Bước trên dự kiến trả mã 1. Xem trạng thái, chữ ký và CDHash trước khi chạy tiếp. Thay giá trị CDHash dưới đây bằng chuỗi 40 ký tự từ bản đã kiểm tra.

```sh
scripts/check_clean_photos.sh "$work/gate"
python3 -B scripts/photo_regression.py "$cdhash" "$work/regression.json"
shasum -a 256 "$work/regression.json"
```

Đặt biến `cdhash` trước khi gọi công cụ. Không dùng các biến lọc suite. Bộ thu tự build test Debug, đọc danh sách test và SHA-256 của binary trước và sau lượt chạy. Nó chỉ tạo tệp mới khi tổng kết của từng suite khớp danh sách, số test chạy đủ và lệnh thoát 0. Nếu lỗi, giữ log chẩn đoán, khắc phục rồi chạy lại toàn bộ. Không chỉnh sửa hay nối báo cáo.

Đưa mã SHA-256 của báo cáo vào trường `regression` trong hồ sơ. Đối chiếu với danh sách độc lập do bản đo độ phủ tạo ra.

```sh
python3 -B scripts/photo_release_check.py "$app" \
  --proof "$work/proof.json" \
  --regression "$work/regression.json" \
  --inventory "$work/gate/inventory.txt"
```

Công cụ kiểm tra tính nhất quán của hồ sơ. Mã băm không chứng minh ai đã tạo tệp, môi trường chạy hay nguồn tạo gói. Giữ log gốc và thông tin bản dựng để người duyệt kiểm tra. Cần chạy lại khi thay gói. CI chỉ chạy test của công cụ, vì một lượt CI có bỏ qua suite giao diện sẽ không đủ điều kiện.

### Chuẩn bị gói phân phối

1. Giữ riêng bản dựng ứng viên. Xác nhận bản dựng và số build trong plist khớp kết quả `Zenith.app/Contents/MacOS/Zenith --version` và `ZenithVersion.swift`. Kiểm tra `scripts/verify_deployment_target.sh` trên gói.
2. Khi có quyền ký, chỉ định dấu vân tay chứng chỉ hợp lệ trong `ZENITH_SIGN_IDENTITY` và chạy `scripts/sign_app.sh "$app" --distribution` trên bản sao. Chế độ này cần mạng để lấy dấu thời gian. Xác minh Developer ID, Team ID mong đợi, Hardened Runtime, dấu thời gian và tất cả mã lồng trong ứng dụng. Không dùng chứng chỉ tự ký cho bản phân phối.
3. Khi đã được phép gửi bản dựng cho Apple, notarize ứng dụng đã ký, đính kèm vé và kiểm tra vé. Xem [hướng dẫn notarization của Apple](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution/). Không đưa khóa, mật khẩu hoặc hồ sơ keychain vào tài liệu kiểm thử.
4. Dùng đúng ứng dụng này để hoàn thành D01–D09, F-AI, nâng cấp và hồi quy. Phiên bản cũ đã ký bằng danh tính khác có thể từ chối cập nhật tự động. Thử cài thủ công và xác nhận dữ liệu người dùng được bảo toàn. Không hạ tiêu chuẩn kiểm tra chữ ký của trình cập nhật.
5. Sau khi người duyệt xác nhận hồ sơ, đóng gói từ chính ứng dụng đã kiểm tra. Chạy `python3 -B scripts/package_photo_release.py "$app" "$work" --proof "$work/proof.json" --regression "$work/regression.json" --inventory "$work/gate/inventory.txt"`. Công cụ chỉ tạo DMG cục bộ, kiểm tra bản sao trong vùng tạm và từ chối ghi đè. Đường đóng gói cũ `create_dmg.sh` dựng lại ứng dụng nên không dùng với hồ sơ đã chốt.
6. Trước khi chia sẻ, ký và notarize DMG, đính kèm vé, kiểm tra Gatekeeper trên máy thử sạch. Xác nhận chữ ký gói bên trong sau khi mở DMG. Ghi SHA-256 DMG cuối và dòng `Minimum macOS: 27.0` trong ghi chú phát hành. Chỉ công bố khi có phê duyệt.

### Xác minh dSYM trước khi lưu trữ

Build bản Release có thông tin debug trong môi trường cho phép dsymutil. Sau khi giải nén ứng dụng và thư mục dSYM của cùng một lượt build, chạy `python3 -B scripts/verify_release_symbols.py "$app" "/path/to/symbols"`. Cần cả `Zenith.dSYM` và `libZenithNowPlayingAdapter.dylib.dSYM` trong thư mục này. Lưu cùng mã băm ZIP, phiên bản, build, UUID từng kiến trúc và CDHash. Giữ dSYM nội bộ. Không suy ra hai binary khớp nhau chỉ vì cùng số phiên bản.

Đợi build kết thúc trước khi chạy hồi quy. Hai lệnh SwiftPM dùng chung thư mục .build có thể chờ khoá và làm suite hết thời gian. Giữ log lỗi và chạy lại toàn bộ sau khi sửa nguyên nhân.
