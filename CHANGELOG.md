# Nhật ký thay đổi

## V1.3 — HEX Editor & File Analyzer

- Mở trình HEX từ menu của tập tin trong Workspace. Hiển thị vị trí, byte và ASCII, tìm theo chuỗi UTF-8 hoặc mẫu HEX.
- Thay byte tại chỗ trong bản chỉnh sửa, hoàn tác hoặc làm lại và tạo bản sao gốc khi lưu.
- Xem thông tin tập tin, nhận dạng theo byte đầu và tính SHA-256, SHA-512.

## V1.2 — Plist Editor Pro

Thêm trình chỉnh sửa cây PLIST XML và binary, sao lưu trước khi lưu, kiểm tra thay đổi bên ngoài ở trình cây và kiểm tra cú pháp cho định dạng văn bản tương ứng.

## V1.1 — Archive & IPA Manager

Thêm nén ZIP, giải nén ZIP/IPA, duyệt mục và đọc thông tin ứng dụng trong IPA.

## V1.0 — File Manager

Quản lý thư mục và tập tin cục bộ, nhập từ Tệp, chia sẻ, tìm kiếm, yêu thích, thống kê, xem trước và sửa văn bản.

## V1.4 (development)
- Thùng rác, khôi phục tránh ghi đè, xóa vĩnh viễn có xác nhận.
- Sao lưu Workspace trong vùng riêng, kiểm tra SHA-256 và xuất ZIP, khôi phục vào thư mục mới.
- Hai ca XCTest mới. Lịch sử phiên bản và nhập bản sao ngoài vẫn chưa hoàn tất.

- Bổ sung lịch sử bản .bak với SHA-256, khôi phục thành bản sao; nhập ZIP ngoài và kiểm tra CRC/giới hạn trước khi đăng ký. Thêm hai XCTest.

## V1.5 (development)
- Trình tải HTTPS lưu Workspace/Downloads, hàng đợi 20 tác vụ, giới hạn 512 MB, kiểm tra dung lượng và chuyển hướng HTTPS, không ghi đè.
- Tạm dừng/tiếp tục nếu URLSession hỗ trợ; tải lại nếu không có resume data. Lịch sử thành công lưu cục bộ.

## V2.0 development
- Dashboard, lưới/danh sách, tab thư mục, phân loại, tìm kiếm đệ quy, lịch sử mở gần đây, chọn nhiều và thao tác nhóm, theme sáng/tối.

## V2.1 development
- Trình soạn thảo nâng cao UTF-8, gutter số dòng, tô màu cú pháp cơ bản, tìm/thay tất cả, undo/redo, kiểm tra JSON/XML/PLIST, định dạng JSON và XML đơn giản, so sánh bản gốc, lưu có sao lưu và phát hiện xung đột.

## V2.2 File Workbench (development)
- Nhập thư mục và tập tin được cấp quyền, chống symlink, không ghi đè, kiểm tra dung lượng theo byte.
- Tệp ẩn, thông tin chi tiết, SHA-256 và thay thế có bản gốc .bak trong Workspace.
- Hoãn Media Center nâng cao.

## V2.3 Connected Folders (development)
- Thêm nguồn thư mục được cấp quyền, lưu bookmark, duyệt chỉ đọc, sao chép vào Workspace, bỏ nguồn.

## V2.4 Smart Cleaner (development)
- Quét trùng lặp theo kích thước và SHA-256, bỏ qua tệp ẩn và .bak; chuyển bản được chọn vào thùng rác; dọn cache riêng có xác nhận.

## V2.5 Data Packages (development)
- Tạo gói ZIP từ mục đã chọn, manifest SHA-256, xác minh và khôi phục vào thư mục mới.

## V2.6 Dragon Edition (development)
- Logo rồng (bản nén) và quy trình kiểm tra icon RGB 1024.
- Breadcrumb, thanh công cụ nhanh, chế độ thu gọn, màu nhấn.

## V3.0 Ultimate (development)
- Thay thế tài liệu chia sẻ do người dùng chọn, xác minh hash và sao lưu bản gốc, kiểm tra JSON/XML/PLIST, giới hạn 16 MB.

## V3.1 SangFile Package Manager (development)
- Định dạng .sangfile, tạo và chia sẻ, xem trước manifest, mở qua Tệp, khôi phục không ghi đè. Giữ tương thích ZIP. Không mã hóa mật khẩu trong bản này.

## V3.2 App Storage Manager (development)
- Dọn cache riêng có xác nhận, thống kê thư mục được chia sẻ, truy cập nguồn đã cấp quyền. Không liệt kê app cài đặt hay xóa cache app khác.

- V3.2 fix: avoid stale URL metadata during cache cleanup; use bounded SHA-256 fingerprints and fresh file identity in both cleanup screens.

## V3.3 — Package Encryption (development)
- V2 authenticated .sangfile envelope, AES-256-GCM, password UI and V1 compatibility. New tests for wrong password, tampering, salt randomness and restore. CI pending.

## V3.4 — Package Library (candidate)
- Local searchable library of .sangfile files, category, favorites, notes and thumbnails, Files import and export/share, existing preview/restore and last verification time in current session. CI pending.

## V3.5 — Safe Data Replacement (candidate)
- Shared and Workspace replacement UI: before/after snippets, hashes, explicit confirmation, verified backups, persistent per-operation recovery journal and conflict-aware restore. More restrictive document format checks. Three new regression tests; CI pending.

## V3.5.1 — Storage Manager Pro (candidate)
- Inventory of the app-owned Library/Caches and temporary directory; selectively delete eligible cache files with fingerprint checks and explicit confirmation. Framework/database cache files excluded; clear HTTP responses via URLCache.shared. Filesystem capacity/free space, observed change after cleanup, bounded tree view for authorized folders and hidden-file toggle. Three new regression tests; CI pending.

## V3.6 — Advanced File Workbench (candidate)
- Read-only file comparison with streaming byte differences, first 64 offsets, size/tail checks, bounded JSON/PLIST normalization and XML/text line comparison. Signature mismatch warnings, encoding hints, SHA-256/SHA-512 comparison and header bytes. HEX page count. Four new XCTest regressions; CI pending.

## V3.7 — Storage Optimization (candidate)
- Workspace inventory by category; large file review and recoverable trash, old package inventory, stronger backup exclusions and duplicate scan metadata checks. Three regression tests. CI pending.

## V3.8 — Dragon Signature (candidate)
- Own design system, dragon seal, branded file and package icons, home hero, dashboard, storage, settings and HEX headers, compact mode and adaptive accent. Existing settings keys and launcher icon preserved. CI pending.

## V3.9 — Dragon Performance (candidate)
- Bounded text, PLIST and recovery metadata reads; basic text load off the UI actor; stale original check when saving; advisory free-space preflight for backup writes, ZIP packing/extraction and aggregate package input. Reject recursive ZIP destinations and existing destination files. Cancellation/partial scan flags; three regression tests. CI pending.

## V4.0 — Dragon Pro Edition (release candidate)
- Consolidate V3.2–V3.9, keep existing data paths, user preferences and .sangfile compatibility.
- Add local read-only system diagnostics and built-in Vietnamese guide.
- Add end-to-end encrypted package restore and integrity comparison regression.
- Verify version/build, ARM64, iOS target, UTI, unsigned IPA contents and ship SHA-256/commit metadata with artifact.
- Release gated on sequential predecessor CI and candidate CI. Physical-device verification pending.

## V4.1 — App Data Explorer (candidate)
- Dedicated entry on Workspace home and Settings for browsing own Documents, Library, Library/Caches, tmp, with hidden files, folder navigation, search and permission statuses for explicitly selected Files sources. Read-only internal listing; cache cleanup uses existing manager. Two regression tests; CI pending.

## V4.2 — Smart Library (candidate)
- Combined filename/type/extension/minimum-size/modified-date/hidden filters; sort by name, size or recency. Three quick presets and up to 20 saved local filters. Bounded cancellable search, 20,000 entries scanned, 500 displayed, file details integration. Two new regression tests. CI pending.

## V4.3 — Document Studio (candidate)
- Local content search in supported text documents, case sensitivity, hidden-file selection, snippets and line numbers; paginated read-only text preview, entry to existing editor, three new regression tests. UTF-8 and BOM-marked UTF-16/32 supported for reading. CI pending.

## V4.3.1 — App Data Hub (candidate)
- Organize user-imported documents and authorized folder copies into TikTok, Free Fire, Zalo, Facebook, Instagram, YouTube or custom groups. Actual local file counts and sizes, hidden-file toggle, directory browsing and existing file details. No live app data or installed-app enumeration. CI pending.
