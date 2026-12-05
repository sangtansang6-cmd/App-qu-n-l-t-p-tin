# Kiến trúc

SangFile Pro dùng một app target SwiftUI, scheme SangFilePro, Bundle ID vn.sangfile.pro, iOS tối thiểu 16.0. Dự án Xcode khai báo từng nguồn Swift trong PBXSourcesBuildPhase. Khi thêm một tệp, cập nhật cả build phase và nhóm Sources.

| Thành phần | Dữ liệu và trách nhiệm |
| --- | --- |
| SangFileProApp, HomeView | Khởi tạo Workspace và chia sẻ trạng thái cho các tab Tập tin, Yêu thích, Dung lượng, Cài đặt. |
| Workspace và FilesView | Dữ liệu ở Documents/Workspace. Mục yêu thích là đường dẫn tương đối trong mảng UserDefaults với khóa favorites. Tệp nhập từ trình chọn hệ thống được sao chép vào thư mục hiện hành. |
| QuickPreview, ShareView | Bọc QLPreviewController và UIActivityViewController cho SwiftUI. |
| ArchiveTools | Dùng ZIPFoundation 0.9.20. Nén/giải nén chạy trên hàng đợi nền, chuyển kết quả về luồng chính. |
| PlistNode, PlistEditorPro, BackupWrite | Chuyển đổi giữa cây giá trị Swift và PropertyListSerialization. Khi lưu, giữ định dạng XML/binary, kiểm tra cấu trúc và sao lưu. |
| HexEditorView, HexSession | Màn hình V1.3 nhận URL của tệp và gốc Workspace. Phiên quản lý đọc theo vùng, thay đổi byte, tìm kiếm, lịch sử hoàn tác và lưu. |
| FileAnalyzer | Đọc tệp để lấy metadata, kiểm tra dấu hiệu nhận dạng và tính cả hai mã băm. |

V1.3 dùng lại Workspace hiện có. Khi kiểm tra cập nhật tại chỗ, cần đối chiếu cả nội dung trong Documents và danh sách đường dẫn trong UserDefaults.

Trình HEX hiển thị từng trang 64 byte. Tìm kiếm và lưu dùng khối 64 KiB. Trình phân tích cập nhật hai hàm băm trong cùng lượt đọc theo khối 256 KiB. Lúc lưu, phiên tạo bản sao SangFile-<UUID>.bak và tệp tạm cùng thư mục, đồng bộ dữ liệu, đối chiếu thông tin tệp gốc rồi thay thế bằng renameat.

## V4.0 component overview
DataPackages/PackageCipher: compatible V1 ZIP manifest and V2 authenticated encryption. PackageLibrary: local annotations and package discovery. SharedReplacement/ReplacementHistory: guarded document replacement and verified recovery journal. AppStorageManager/ConnectedFolders: app-owned caches and explicitly authorized read-only folder trees. AdvancedWorkbench: read-only streamed file comparison. SmartCleaner/StorageOptimizer: bounded inventory, duplicate discovery, recovery trash. DragonDesign: adaptive presentation tokens, original in-app dragon mark, settings, local diagnostics and quick guide. No app-private third-party container or execution support. All modules preserve Documents/Workspace and existing preferences.
