# SangFile Pro — iOS 16 Edition

Ứng dụng SwiftUI quản lý tập tin trong Workspace, nhập từ Tệp, đổi tên, sao chép, di chuyển, xóa, xem trước, chỉnh sửa văn bản và yêu thích. iOS 16.0 trở lên; không truy cập dữ liệu riêng của ứng dụng khác.

## Build trên GitHub
Mở Actions, chọn Build iOS IPA và Run workflow. Tải artifact sau khi build thành công. IPA chưa ký chỉ dành cho kiểm tra/chuẩn bị ký bằng phương thức hợp lệ; không thể cài trực tiếp. Dự án chưa được kiểm thử trên thiết bị thật.

## V1.1
- Nén ZIP và giải nén ZIP/IPA trong thư mục mới; không ghi đè dữ liệu cũ.
- Xem danh sách nội dung ZIP/IPA, đọc metadata Info.plist của IPA, không sửa hay ký IPA.
- Giới hạn giải nén 512 MB, 5.000 mục; từ chối đường dẫn không an toàn và symlink. ZIPFoundation 0.9.20 (MIT).
- Giữ nguyên Bundle ID, Workspace và iOS 16. IPA đầu ra chưa ký. Sao lưu tệp trước khi cập nhật.
