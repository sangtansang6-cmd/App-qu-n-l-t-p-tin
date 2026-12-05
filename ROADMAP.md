# Lộ trình SangFile Pro

| Phiên bản | Phạm vi | Mốc nghiệm thu |
| --- | --- | --- |
| 1.0 | Quản lý Workspace, nhập, xuất, tìm kiếm, yêu thích, dung lượng, xem và sửa văn bản | Tạo và chuyển tệp qua các thư mục, đóng rồi mở lại để kiểm tra dữ liệu. |
| 1.1 | ZIP và IPA | Nén, giải nén vào thư mục mới, đọc metadata IPA, giới hạn dữ liệu khi giải nén. |
| 1.2 | PLIST dạng cây | Lưu được XML và binary, kiểm tra cấu trúc và sao lưu trước khi ghi. |
| 1.3 | HEX Editor & File Analyzer | Xem offset, HEX và ASCII, tìm chuỗi hoặc byte, sửa và hoàn tác, lưu kèm bản gốc, nhận dạng định dạng và tính SHA-256/SHA-512. |
| 1.4 | Sao lưu và khôi phục | Thùng rác, lịch sử phiên bản, sao lưu Workspace, kiểm tra toàn vẹn và khôi phục ZIP an toàn. |
| 1.5 | Quản lý tải xuống | HTTPS, tiến độ và tốc độ thực, hàng đợi, hủy, tạm dừng và tiếp tục theo khả năng máy chủ, lịch sử và kiểm tra dung lượng. |
| 2.0 | Giao diện và thao tác nâng cao | Dashboard, nhiều tab, lưới, danh sách, chọn nhiều, xử lý hàng loạt, tìm toàn Workspace, phân loại, mục gần đây và tùy chỉnh. |
| 2.1 | Trình soạn thảo nâng cao | Tô cú pháp, số dòng, tìm thay thế, định dạng JSON/XML, hoàn tác, so sánh và phát hiện lỗi. |
| 2.2 | File Workbench | Nhập thư mục được cấp quyền, thông tin tệp, hiển thị tệp ẩn, SHA-256, thay thế tệp trong Workspace có bản sao lưu. |
| 2.3 | Connected Folders | Lưu quyền thư mục do người dùng chọn, duyệt chỉ đọc, sao chép an toàn vào Workspace. |
| 2.4 | Dọn dẹp | Quét dữ liệu tạm của SangFile, xem trước và xác nhận dọn. |
| 2.5 | Gói dữ liệu | Sao lưu chọn lọc, đóng gói và kiểm tra toàn vẹn. |
| 2.6 | Giao diện | Hoàn thiện File Workbench, logo rồng, thao tác nhanh. |
| 3.0 | Ultimate Edition | Thay thế tài liệu chia sẻ có quyền ghi, sao lưu và xác minh; hồi quy, tài liệu và IPA iOS 16 qua Actions. |

V1.2 là mốc cơ sở để phát triển V1.3. Các mục từ V1.4 là kế hoạch cho phiên bản sau.

Ưu tiên quản lý tệp và dữ liệu người dùng, không truy cập container riêng của app khác, không sử dụng cơ chế vượt sandbox. Hoãn Media Center nâng cao; giữ Quick Look hiện có.

V3.1 — SangFile Package Manager: định dạng riêng .sangfile, xem trước, xác minh, nhập/xuất và khôi phục trong Workspace; thay thế từng tài liệu chia sẻ qua chức năng V3.0. Mã hóa mật khẩu để phiên bản sau.

V3.2 ưu tiên quản lý dung lượng và thư mục được chia sẻ; mã hóa gói hoãn tới phiên bản sau.

V3.3 — authenticated package encryption (in development); V3.4 — Package Library; V3.5 — Safe Data Replacement; V3.6 — Advanced File Workbench; V3.7 — Storage Optimization; V3.8 — Dragon Premium UI; V3.9 — Stability & Performance; V4.0 — Dragon Pro. Each release requires CI and preservation of existing features.

- V3.5.1 Storage Manager Pro: improve authorized folder visibility and app-owned cache cleanup before V3.6. No sandbox bypass.

## V4.0 release gate
V3.2–V3.8 CI and merge confirmed. V3.9 and V4.0 are candidates until exact commit CI passes and sequential merges complete. V4.0 adds release traceability, local diagnostics and integrated help. Physical-device acceptance is a separate pending milestone. Do not claim 100% device readiness based on CI alone.

## V4.1–V5.0 — Dragon Pro roadmap
V4.0 CI passed 60/60; main merge b204f5920349c1693370b210e27a6ea93ac5d17e. New milestones (proposed scope; each gated by CI):
| Version | Scope | Acceptance |
|---|---|---|
| V4.1 | App Data Explorer | Own data and authorized Files sources, hidden-file visibility, read-only inventory |
| V4.2 | Smart Library | Combined filters, local saved presets, bounded search |
| V4.3 | Document Studio | Bounded content search, document previews and editor refinements |
| V4.4 | Media Center | Local image/video/audio previews and metadata using public APIs |
| V4.5 | Package Studio | Compatible .sangfile catalog, package versions, integrity checks |
| V4.6 | Backup Center | Review, compare, export and recover backups without overwrite |
| V4.7 | Privacy Center | Device authentication for app privacy, explicit recovery behavior |
| V4.8 | Cloud Connect | User-authorized iCloud Drive and Files providers, conflict handling |
| V4.9 | Dragon Performance 2 | Profiling, responsiveness, memory bounds, regression fixes |
| V5.0 | Dragon Ultimate | Original UI polish, compatibility audit, reproducible release |
Keep iOS 16, ARM64, bundle ID, Workspace, old package formats, local preferences and Vietnamese UI. No other-app private container enumeration or sandbox bypass. Device authentication does not imply encryption. Cloud access depends on provider authorization. No stable release claims before verified CI; physical iPhone acceptance separate.
