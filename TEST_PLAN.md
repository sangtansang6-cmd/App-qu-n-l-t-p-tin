# Kế hoạch kiểm thử

Chạy bộ kiểm thử dịch vụ bằng lệnh ở BUILD_GUIDE.md. Ghi số ca chạy, đạt và lỗi theo đầu ra của runner. Build IPA xác nhận việc biên dịch cho thiết bị. Kiểm tra tương tác, cập nhật tại chỗ và mức dùng RAM cần kết quả chạy riêng.

| Nhóm | Cách kiểm tra và kết quả mong đợi |
| --- | --- |
| HEX và ASCII | Mở tệp rỗng, một byte, nhiều trang và trang cuối thiếu byte. Đối chiếu địa chỉ, byte và ASCII với hexdump, kiểm tra byte ngoài vùng in được. |
| Tìm kiếm | Tìm chữ tiếng Việt UTF-8, mẫu HEX chứa byte 00 và mẫu qua ranh giới khối đọc. Thử mẫu sai, kết quả cuối tệp, mẫu vắng mặt và tìm tiếp. |
| Chỉnh và lưu | Thay byte đầu/cuối, hoàn tác, làm lại và sửa sau hoàn tác. Mở lại sau lưu, so sánh từng byte của bản sao với tệp gốc. Thử tệp bị thay đổi hoặc lỗi ghi trước khi lưu. |
| Phân tích | Kiểm tra mẫu định dạng đã biết, tệp chưa rõ định dạng và tệp rỗng. Đối chiếu với shasum -a 256 và shasum -a 512. |
| Biên Workspace | Kiểm tra tệp thường, thư mục, URL ngoài Workspace, liên kết tượng trưng và tên trùng. Dữ liệu ngoài phạm vi phải được bảo toàn. |
| Hồi quy V1.0 | Tạo, nhập, sao chép, dán, di chuyển, đổi tên, đánh dấu yêu thích, tìm kiếm, Quick Look, xuất, chỉnh văn bản và xác nhận xóa trên dữ liệu thử. |
| Hồi quy V1.1 | Nén/giải nén bộ tệp mẫu, so byte sau giải nén, đọc Bundle ID trong IPA. Xác nhận lỗi với gói hỏng và gói vượt giới hạn. |
| Hồi quy V1.2 | Sửa PLIST dạng XML và binary, đổi tên khóa, chỉnh mảng, đóng khi chưa lưu, kiểm tra bản sao và xung đột với thay đổi bên ngoài. |
| Cập nhật | Ở V1.2, tạo dữ liệu, ghi mã băm và đánh dấu yêu thích. Cài đè bản ký hợp lệ cùng định danh, kiểm tra lại thư mục, mã băm và mục yêu thích. |
| Thiết bị | Trên iPhone 8 Plus iOS 16, kiểm tra giao diện sáng/tối, xoay màn hình, cỡ chữ lớn, nhập bàn phím và thao tác với tệp lớn. Dùng Instruments đo độ trễ và bộ nhớ trước/sau khi đóng trình sửa. |

Mỗi lỗi cần kèm commit, thao tác, dữ liệu thử, kết quả mong đợi và thực tế. Ghi riêng các ca chưa chạy.

GitHub Actions còn chạy bốn XCTest trong tests/LegacyWorkspaceTests.swift trên iPhone Simulator. Các ca này dùng Workspace, ArchiveTools, PlistNode và BackupWrite của ứng dụng để kiểm tra mở lại dữ liệu cũ, sao chép tập tin, khôi phục nội dung ZIP và giữ định dạng cùng bản sao khi sửa PLIST.

V1.4 thêm hai XCTest: khôi phục thùng rác khi trùng tên; tạo, kiểm tra và khôi phục bản sao ZIP, từ chối bản sao hỏng.

V1.4 thêm kiểm thử lịch sử phiên bản, từ chối .bak thay đổi, nhập ZIP hợp lệ và từ chối ZIP hỏng.

V1.5: XCTest kiểm tra URL HTTPS, giới hạn dung lượng, tên an toàn, trùng tên. Cần kiểm thử thực tế với máy chủ hỗ trợ Range, không hỗ trợ Range, lỗi HTTP, chuyển hướng HTTP, mất mạng, đóng app và tệp lớn trên thiết bị.

V2.0: thêm 2 XCTest phân loại, tìm đệ quy, loại symlink và giới hạn scan; kiểm thử giao diện và batch thao tác trên thiết bị còn cần thực hiện.

V2.1: thêm 3 XCTest cho JSON, XML bảo toàn nội dung, tìm/thay, undo/redo và so sánh. Cần kiểm thử gutter, cuộn, bàn phím, tô màu, xung đột, tệp lớn trên iOS thật.

V2.2: kiểm thử nhập thư mục, tệp ẩn, từ chối liên kết tượng trưng, thay thế lưu bản gốc và từ chối xung đột. Cần kiểm thử picker của iCloud/Files và thiết bị thật.

V2.3: kiểm tra thành phần đường dẫn và symlink; cần kiểm thử picker, lưu quyền qua mở lại app, iCloud, thu hồi quyền và sao chép thực tế.

V2.4 thêm kiểm thử nhóm trùng, giới hạn băm, bỏ qua backup, từ chối chọn tất cả và tệp đã thay đổi. Cần thử thao tác UI, phục hồi và cache thực tế.

V2.5: thêm test round trip tạo, xác minh, khôi phục và kiểm tra bản gốc.

V2.6: xác minh nguồn icon SHA-256, kích thước PNG và RGB trong CI. Cần kiểm thử thao tác breadcrumb, thanh nhanh, theme, compact và icon trên iPhone thật.

V3.0: 2 XCTest kiểm tra thay thế local, sao lưu, xung đột, định dạng. Cần thử Files/iCloud provider có và không có quyền ghi, lỗi ghi, hủy và cập nhật trên iPhone 8 Plus.

V3.1: kiểm tra round-trip .sangfile, gói hỏng, UTType trong IPA. Kiểm thử mở trực tiếp từ Tệp trên iPhone thật còn cần thực hiện.

V3.2: test dọn cache, bỏ qua tệp thay đổi, giữ tài liệu, từ chối sai root. Kiểm tra UI và nguồn Files/iCloud trên thiết bị thật còn cần thực hiện.

V3.2 regression: preserve changed-size and same-size changed cache content even if timestamp restored; check both UI paths use LocalAppCache.

## V3.3
- XCTest: encrypted round-trip, wrong/missing password, V1 compatibility, tampered ciphertext/tag/salt, randomness and truncated header.
- Manual iPhone 8 Plus: create encrypted package, share, reopen via Files, enter wrong/right password, restore to new folder, cancel, test 32 MiB limit, low disk and force termination. Pending.

V3.4: XCTest catalog round trip, search, favorites/category, changed-file invalidation, metadata bounds and malformed catalog. Manual: select cover, import .sangfile, open encrypted and V1 gói, share/export, verify timestamps and category filter. Pending.

V3.5: XCTest journal and restore roundtrip, changed target, modified backup, protected recovery folder, disguised executable and invalid image. Manual: Files provider read/write, preview, cancel, permission revoked, low disk, crash after journal write, recover by reselecting correct document. Pending.

V3.5.1: XCTest selected file cleanup, framework/database exclusion during scan and cleanup, capacity/free-space consistency. Manual iPhone: select generated cache entries, cancel/confirm deletion, URLCache, empty cache, tree/hidden files from authorized Files folder, revoke permission, verify documents/backups/downloads untouched. No device verification yet.

V3.6: XCTest byte offset/tail difference, identical files, structured JSON and PLIST, signature warning, UTF BOM and hash input, symlink refusal. Manual: large file compare/cancel, HEX page count, invalid JSON/XML, search/picker, no data modifications, memory profiling and iPhone 8 Plus UI. Pending CI and device validation.

V3.7: tests for category totals, package/backup protection, duplicate selection, large-file trash and restore, changed-file refusal. Manual: 20,000-entry scan, cancellation, confirm selected files, old package review, verify no deletion outside Workspace. Pending.

V3.8: run full existing automated regression suite. Manual UI checks (pending): iPhone 8 Plus/iOS 16 and a larger device, light/dark/system, large text, compact mode, file list/grid, quick tools, packages, storage, HEX, settings migration and legibility. No screenshot/device testing claimed.

V3.9: bounded file reads (including directory and over-limit refusal), simulated insufficient disk space, recursive archive destination/overwrite refusal, aggregate package size before copying. Full regression plus manual device checks: memory profiling, interruption/relaunch, revoked Files permission, low disk space, large archive, stale text editor. CI and physical-device validation pending.

## V4.0 release gate
- Run full HEX and Simulator XCTest suites, including encrypted-package creation, restore, digest, byte comparison and package protection end-to-end.
- Verify unsigned Release IPA archive, Bundle ID, marketing version 4.0/build 25, minimum iOS 16, arm64 and .sangfile UTI; record exact commit, run, artifact and SHA-256.
- Physical iPhone 8 Plus/iOS 16 acceptance remains pending: install/update with valid signing, old Workspace/favorites, dark/light/large text, Files permissions, downloads, backup restore, low space, interruption and RAM profiling.
- Do not mark physical device tests passed without evidence.

V4.1: two new regression tests for hidden visibility, nested folders, bounds and parent/symlink refusal. Manual iOS 16: open from Workspace home and Settings, toggle hidden, navigate back, cancel scan, open user-authorized folder, revoke access and recheck, verify no internal files modified. Pending CI/device.

V4.2: combined search filters (case, extension, size, date, hidden), preset roundtrip, corrupt/duplicate/invalid preset refusal. Manual iOS 16: quick filters, save/reopen/remove preset, cancel search, stale result handling, 500 result cap, file details. CI pending.

V4.3: text line search, case sensitivity, hidden exclusion, binary/oversize rejection, UTF-16 read and symlink refusal. Manual: long lines, empty file, cancellation, reader pages, editing and stale line positions, iPhone 8 Plus. Pending CI/device tests.
