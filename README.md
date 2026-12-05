# SangFile Pro — iOS 16 Edition

Ứng dụng SwiftUI quản lý tập tin trong Workspace, nhập từ Tệp, đổi tên, sao chép, di chuyển, xóa, xem trước, chỉnh sửa văn bản và yêu thích. iOS 16.0 trở lên; không truy cập dữ liệu riêng của ứng dụng khác.

## Build trên GitHub
Mở Actions, chọn Build iOS IPA và Run workflow. Tải artifact sau khi build thành công. IPA chưa ký chỉ dành cho kiểm tra/chuẩn bị ký bằng phương thức hợp lệ; không thể cài trực tiếp. Dự án chưa được kiểm thử trên thiết bị thật.

## V1.1
- Nén ZIP và giải nén ZIP/IPA trong thư mục mới; không ghi đè dữ liệu cũ.
- Xem danh sách nội dung ZIP/IPA, đọc metadata Info.plist của IPA, không sửa hay ký IPA.
- Giới hạn giải nén 512 MB, 5.000 mục; từ chối đường dẫn không an toàn và symlink. ZIPFoundation 0.9.20 (MIT).
- Giữ nguyên Bundle ID, Workspace và iOS 16. IPA đầu ra chưa ký. Sao lưu tệp trước khi cập nhật.

## V1.2 — Plist Editor Pro
- Nhấn giữ PLIST hoặc mobileconfig trong Workspace và chọn chỉnh sửa dạng cây; hỗ trợ đọc XML/binary, chỉnh String/Integer/Real/Boolean, thêm Dictionary/Array, đổi tên khóa và xóa mục. Date/Data chỉ xem.
- Giữ định dạng binary hoặc XML; PLIST OpenStep nếu đọc được sẽ lưu XML. Giới hạn 2 MB/10.000 nút/64 cấp.
- Sao lưu .bak trước khi lưu, kiểm tra thay đổi ngoài trình chỉnh sửa dạng cây, xác thực XML/JSON/PLIST trước khi lưu văn bản. Không truy cập sandbox ứng dụng khác.

## V1.3 — HEX Editor & File Analyzer

Nhấn giữ một tập tin trong tab **Tập tin** rồi chọn **Chỉnh sửa HEX và phân tích**. Đọc vị trí byte, đối chiếu HEX với ASCII, tìm chuỗi UTF-8 hoặc tìm byte theo HEX. Chọn byte để sửa, hoàn tác hoặc làm lại trước khi lưu. Khi lưu, ứng dụng tạo bản sao của dữ liệu gốc. Chọn **Đọc thông tin và tính mã băm** để xem định dạng nhận biết được và mã SHA-256/SHA-512 của nội dung đã lưu trên đĩa.

[Hướng dẫn build và cập nhật](BUILD_GUIDE.md) · [Trạng thái kiểm chứng](PROJECT_STATE.md) · [Giới hạn đã biết](KNOWN_ISSUES.md)

## V4.0 — Dragon Pro Edition (release candidate)
Quản lý tập tin độc lập với nhận diện Dragon Signature, dành cho iOS 16+. Tính năng: Workspace, nguồn thư mục được cấp quyền, tải HTTPS, ZIP/IPA preview, HEX/ASCII, JSON/XML/PLIST, kiểm tra SHA-256/SHA-512, thư viện .sangfile V1/V2, mã hóa AES-256-GCM, sao lưu và khôi phục, thay thế tài liệu an toàn, thống kê dung lượng và dọn cache riêng. Cài đặt → Kiểm tra hệ thống và Hướng dẫn sử dụng. Không truy cập container riêng của ứng dụng khác. IPA chưa ký; kiểm tra CI của đúng commit trước khi sử dụng.
