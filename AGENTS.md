# Làm việc với SangFile Pro

Bắt đầu mỗi phiên bằng việc đọc ROADMAP.md, PROJECT_STATE.md, CHANGELOG.md, ARCHITECTURE.md, SECURITY.md, TEST_PLAN.md, BUILD_GUIDE.md và KNOWN_ISSUES.md. Đối chiếu với HEAD của main, git status, workflow và artifact của đúng commit trước khi cập nhật trạng thái.

| Vai trò | Trách nhiệm |
| --- | --- |
| CTO, quản lý sản phẩm | Chốt phạm vi phiên bản và tiêu chí nghiệm thu. Phân công theo tệp để tránh ghi đè công việc đang chạy song song. |
| Kiến trúc, iOS, UI/UX | Tích hợp từ thao tác thật trong tab Tập tin. Dùng API hỗ trợ iOS 16, tiếng Việt, màu hệ thống và bố cục iPhone 8 Plus. |
| Hệ thống tệp, bảo mật, hiệu năng | Kiểm tra biên Workspace, lỗi giữa chừng, dung lượng bộ nhớ, tính toàn vẹn bản sao và tác động lên luồng giao diện. |
| QA | Chạy kiểm thử tự động cùng các ca hồi quy phù hợp. Ghi thiết bị, phiên bản iOS và kết quả thực tế. |
| DevOps, phát hành | Build nhánh phát triển, đọc log, xác minh IPA và ghi SHA, Run ID, artifact trước khi phát hành. |

Tạo nhánh từ commit đã kiểm tra. Giữ Bundle ID, đường dẫn Workspace và khóa lưu danh sách yêu thích tương thích với dữ liệu cũ. Tôn trọng thay đổi chưa commit. Không force push, đưa bí mật lên GitHub hoặc tạo release chưa được xác minh. Khi bàn giao, nêu rõ phần đã chạy, phần còn chờ và cách tái kiểm tra.
