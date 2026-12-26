# ADR 001 · Framework native và phiên bản nền tảng

**Đã duyệt trong M0 ngày 15/12/2026.** Áp dụng đích macOS 27.0 từ M1.

## Bối cảnh

Zenith dùng SwiftPM, AppKit, SwiftUI, Swift Testing, CryptoKit và ImageIO. Mục tiêu là phân tích tại chỗ, không thêm SDK bên ngoài hoặc yêu cầu tài khoản dịch vụ AI. Nâng mục tiêu toàn ứng dụng theo [đánh giá macOS 27](../macos-27.md).

## Quyết định

Dùng công cụ Xcode 27+ có SDK macOS 27, giữ manifest Swift tools 6.2 và khai báo phiên bản bằng chuỗi. Các kiểu Swift mới phải tuân thủ concurrency của Swift 6. Giữ chế độ Swift hiện hành của adapter Now Playing, kiểm tra binary được đóng gói cùng app có cùng mức tối thiểu.

- PhotoKit cho thư viện hệ thống, Foundation cho tệp, ImageIO cho thumbnail. Không mở trực tiếp gói thư viện hay dùng khoá KVC riêng.
- CryptoKit SHA-256 và so sánh byte cho trùng chính xác. Vision, Accelerate và OCR sẵn có cho gợi ý trong các mốc sau.
- SwiftUI trong cửa sổ AppKit. Dùng hệ thống dịch và kiểm thử hiện tại của repo.

## Hệ quả và cách kiểm chứng

Người dùng macOS cũ cần giữ bản Zenith tương thích cuối cùng. Cập nhật phải thông báo trước khi cài. Mọi thuật toán Vision phải có bộ dữ liệu kiểm định theo revision, kể cả sau nâng SDK. Nếu không đọc được tài nguyên bằng API công khai, báo chưa xác minh. Chỉ cân nhắc thư viện ngoài trong một quyết định riêng có số đo và đánh giá riêng tư.
