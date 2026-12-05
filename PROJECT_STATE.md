# Trạng thái dự án

| Mốc | Bằng chứng |
| --- | --- |
| Mã nền V1.2 | main tại fd7349e7db48cc4f194ee1a164ff00baf016dab6, phiên bản 1.2, build 3. |
| Build V1.2 | GitHub Actions run 47467817241 thành công. Artifact SangFilePro-V1.2-iOS16-unsigned, ID 15909139808, 387.712 byte. |
| Mục tiêu V1.3 | Phiên bản 1.3, build 4, HEX Editor & File Analyzer trên cùng Workspace và Bundle ID. |
| Thiết bị | Chưa ghi nhận kết quả kiểm thử trên iPhone 8 Plus trong hồ sơ V1.2. |

[Run V1.2](https://github.com/sangtansang6-cmd/App-qu-n-l-t-p-tin/actions/runs/47467817241) · [Artifact V1.2](https://github.com/sangtansang6-cmd/App-qu-n-l-t-p-tin/actions/runs/47467817241/artifacts/15909139808)

Đối chiếu SHA trong run V1.3 với commit cần kiểm tra. TEST_PLAN.md liệt kê các ca hồi quy và kiểm tra cập nhật tại chỗ.

## V1.3

Commit tính năng 23e6b44dc77fd932276fb991969c6f4672e264de đã vượt qua kiểm thử HEX và đóng gói IPA trên macOS. Bộ hồi quy tiếp theo chạy trên iPhone Simulator và kiểm tra Workspace cũ, ZIP, PLIST XML và binary. Chưa kiểm tra trực tiếp trên iPhone 8 Plus.

[Build tính năng V1.3](https://github.com/sangtansang6-cmd/App-qu-n-l-t-p-tin/actions/runs/47468801926) · [Các lượt build của main](https://github.com/sangtansang6-cmd/App-qu-n-l-t-p-tin/actions/workflows/build-ios.yml?query=branch%3Amain)

## V1.4 — nhánh phát triển
Bổ sung thùng rác và sao lưu ZIP kiểm tra SHA-256, khôi phục không ghi đè. Chưa xác nhận build; lịch sử phiên bản chi tiết và nhập bản sao lưu bên ngoài còn cần triển khai. Không hợp nhất trước khi V1.3 và V1.4 đạt kiểm thử.

V1.4: đã thêm ghi lịch sử .bak từ trình văn bản, PLIST, HEX và nhập ZIP ngoài qua file picker, xác minh bằng giải nén an toàn trước khi đăng ký. SHA-256 của ZIP nhập được tính lúc nhập, không chứng minh nguồn gốc. Lịch sử phụ thuộc bản .bak còn tồn tại tại đường dẫn gốc. Chờ CI của commit mới.

V1.4 đã vượt qua 11 ca HEX và 8 XCTest, build 47470168506, artifact 15910923256, merge 9e7cd389f00a2b269d2d19785fedfe98e5b11b92.

## V1.5 — development
Thêm trình tải HTTPS, hàng đợi tuần tự, đo byte/giây, pause bằng resume data, lịch sử thành công, kiểm tra dung lượng và tên file. Hàng đợi chỉ tồn tại trong phiên; chưa kiểm thử mạng thật hoặc chạy nền. Chờ CI.

V1.5: CI 47470541771 đạt 11 HEX + 10 XCTest, artifact 15910804022; merge f089320efd471083d7b886b4c2b496c0757e5fc7.

V2.0 development: dashboard, grid/list, tối đa 6 tab thư mục trong phiên, lọc loại, tìm toàn Workspace giới hạn 20.000 mục/500 kết quả, lịch sử mở file, batch copy/move/trash tối đa 100 mục, theme. Chờ CI và kiểm thử giao diện thực tế.

V2.0: sửa scanner sau CI 47470924659 lỗi tìm đệ quy; commit d97fe247f713052145e25261ad4fb4ed2ea184b3 chờ CI. V2.1 phát triển riêng từ bản sửa, chưa merge. Thêm editor UTF-8 512 KB, tô màu từ khóa đơn giản tới 160 KB, số dòng, tìm thay thế, 20 bước undo/redo, JSON/XML, đối chiếu bản gốc, kiểm tra xung đột và sao lưu. XML định dạng giới hạn cấu trúc element-only; so sánh theo vị trí dòng. Chờ CI và kiểm thử UI.

V2.1: build 47481097550 thành công, 11 HEX + 15 XCTest, artifact 15916116657, merge 79c578b279fb9b1740f450342b9946907ad9bbd3.
V2.2: đổi trọng tâm theo yêu cầu sang File Workbench; thêm nhập thư mục/tệp do người dùng chọn, hiển thị tệp ẩn, thông tin, SHA-256, thay thế có .bak. Giới hạn mỗi lần nhập 512 MB/5.000 mục/64 cấp; chưa xác nhận CI và UI.

V2.2: CI 47481423077 đạt 11 HEX + 17 XCTest; artifact 15916078808; merge 2a71b78ab286fed3b644798f11366e3052bff0d6.
V2.3: nguồn thư mục qua Files picker, bookmark cục bộ, đọc và sao chép vào Workspace, bỏ nguồn không xóa dữ liệu. Chờ CI; chưa kiểm thử quyền iCloud thật. Logo: ảnh 1024x1024 đã chuẩn bị ngoài repo, cần upload thủ công đúng AppIcon.png; build hiện giữ icon cũ nếu chưa có ảnh.

V2.4: Smart Cleaner quét trùng nội dung theo SHA-256, không chọn sẵn, giữ ít nhất một bản, kiểm tra lại trước khi chuyển vào thùng rác; cache riêng có xác nhận. Chờ CI V2.3/V2.4. Cache mới chưa có dữ liệu sinh ra nên có thể trống; không quét hệ thống.

V2.5 development: selective ZIP packages with per-file SHA-256 manifest, verification and non-overwriting restore. CI pending; no external app container access.

V2.4 CI 47482144337 đạt 11 HEX + 20 XCTest, merge b74814a06a5d201c6d6eee77d9bd492d914dd737.
V2.6 development: breadcrumb, quick tools, compact mode, accent, dragon icon from verified compressed 180px source, upscaled to 1024 for asset. Full-res original pending manual upload. CI pending; UI not device-tested.

V3.0 development: replace user-selected shared documents through Files with write scope, same allowed extension, 16 MB cap, source/target SHA-256 preview, verified local backup, coordinated atomic write. Not arbitrary app data; no binaries/executable packages. CI pending; actual provider write not tested.

V3.0 CI 47483203637 passed 11 HEX + 23 XCTest; artifact 15916644735; merged 8bf434d880474221d19ee1800b35ec72fd0c30f1.
V3.1 development: custom .sangfile data package (ZIP manifest v1), exported UTType and document handler, verified preview, share, restore to new Workspace folder. No automatic patching or external writes from package. Individual authorized replacement remains V3.0. Password encryption deferred; not implemented. CI pending, real-device Files opening untested.

V3.1 CI 47483631991 passed 11 HEX + 25 XCTest; merged 1e51ae65ea5e7e68998b6d592e0500bb32cde867. V3.2 development: App Storage Manager, scoped own cache scan/confirmed cleanup, shared folder source listing and bounded read-only statistics; protect External Backups from duplicate cleaner. Not installed-app enumeration or cross-app cache removal. CI pending.

V3.2 CI 47483997290 failed one test (4 assertions): changed cache file was deleted. Fix uses fresh FileManager metadata, identity and SHA-256 fingerprints, shared by both cleaner UIs. Added same-size/same-modification-date regression. New CI pending.


V3.2: verified CI run 47484800121 (11 HEX + 28 XCTest passed; ARM64 IPA artifact 15918296063), head e2826aca893ce40db7105e17eed76f257ca1c1a1; PR #13 merged into main at 47865f4cacd8b7502da4d5662bd0e458bab07192. No physical iPhone test. V3.3 candidate branch feature/v3.3-package-encryption: V2 encryption and two added regression tests; CI not yet confirmed. Next: verify build, then V3.4 Package Library. Do not merge until CI passes.

V3.4 candidate: feature/v3.4-package-library based on V3.3 candidate 7f5c2f7f5681e02d4339bdcb5115e97f77ce8df0. Do not merge before V3.3 is green and merged; rebase/integrate any V3.3 fixes. Catalog and two tests added, CI pending. Local annotations are not portable or authenticated; file changes invalidate the annotation match. Next V3.5 only after validation.

V3.3 merged e37194aef49676d79cc8b1db73ff1cd72e6fe3dd; CI 47486467018, 41/41. V3.4 merged 295dc3bc661de7dcd2bf922e4b1c19c677a21439; CI 47486946942, 43/43, artifact 15918803094. V3.5 candidate feature/v3.5-safe-replacement: guarded replacement/restore and journal; tests added; CI not yet verified. Next V3.6 only after verification.

V3.5 merged 98695bb00ef03dd6a0a84645d1a4605dd430b5e9; CI 47488046140, 46/46 (11 HEX + 35 XCTest), IPA artifact 15919377671. V3.5.1 candidate branch feature/v3.5.1-storage-pro adds app-owned cache inventory/selection/cleanup, HTTP cache, disk metrics, authorized folder tree, 3 tests. CI pending; no private app container access. Next V3.6 after validation.

V3.5.1 merged 049ef26efcce59f919aa7142d9f7f999d3a8bf0a; CI 47488662929 passed 49/49 (11 HEX + 38 XCTest); artifact 15919398804. V3.6 candidate feature/v3.6-advanced-workbench adds read-only comparison and integrity analysis. Four tests added; CI pending. V3.7 follows green CI.

V3.7 candidate feature/v3.7-storage-optimization is based on V3.6 candidate e2a3dae0cd8baf534498c1e5a075334f2e5d7291; do not merge until V3.6 is green/merged and V3.7 CI passes. Storage inventory, duplicate protections and tests added. V3.8 follows validation.

V3.6 merged 4f5867a483db36d867aa9653e1ffce2880bc2d51; CI 47492712984 passed 53/53 and artifact 15921637070. V3.8 candidate feature/v3.8-dragon-signature based on V3.7 candidate bd4ce60ccee7abd6356818874515e4b18cab7ae9. Do not merge before V3.7 and V3.8 CI pass; retarget main after V3.7. V3.9 follows validation.

V3.9 candidate feature/v3.9-dragon-performance is based on V3.8 candidate 7da67e4099c30597d9a88219f87b0fc720a9a00f. Merge sequentially only after V3.7, V3.8, V3.9 pass CI and their predecessors are merged. V4.0 follows full regression and release audit.

V3.7 merged 12605e49eafb43315d9f43d219e869aff4e81e7a after CI 47493291896 passed 56/56; artifact 15921398667. V3.8 merged af70bad92b4b9da60cabe24b3f1fd64745515b5f after CI 47493739428 passed 56/56; artifact 15920864258. V3.9 candidate f0743e647d2a7b496cc5904b4c74bb9680fc2def CI 47494133394 pending at branch creation. V4.0 candidate release/v4.0-dragon-pro stacked on V3.9; local diagnostics/guide, integration regression, release checksum and commit metadata. Not stable or merged until CI and predecessor verification. No device test claimed.

V3.9 merged 76ee734f3a86defff05ab218e327e2a925291de4 after 59/59 checks. V4.0 merged b204f5920349c1693370b210e27a6ea93ac5d17e after 60/60 checks, CI 47494502174, artifact 15922566972. V4.1 candidate feature/v4.1-app-data-explorer adds explicit own-app directory browser and authorized source status; CI pending.

V4.2 candidate feature/v4.2-smart-library based on V4.1 candidate 7cfcab4ac2695a9c70e0b5363ac91fd92880c759. V4.1 CI 47496643420 pending when branch started. V4.2 adds Smart Library and V4.2–V5.0 roadmap. Merge only after V4.1 succeeds and merges, then V4.2 succeeds. No physical-device validation.

V4.1 merged bd81a4e4b0cf9301f5d41357fcff457f218902ae after 62/62 checks, artifact 15922717845. V4.3 candidate feature/v4.3-document-studio based on V4.2 candidate 583d618ac6c1ee4e39a32bee437f3bcc16aeeeac; V4.2 CI 47497148370 pending at branch creation. Merge only after sequential CI success. V4.4 follows validation.

V4.3.1 candidate feature/v4.3.1-app-data-hub based on V4.3 candidate eb7fa5718a563bc899a1c4034e9dc7c6a0b159b9. V4.3 CI pending. V4.3.1 adds local import groups, not private app containers. Merge only after sequential green CI.
