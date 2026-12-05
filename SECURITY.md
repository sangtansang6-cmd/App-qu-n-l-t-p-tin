# Bảo mật tập tin

Chỉ xử lý tập tin do người dùng nhập hoặc tạo trong Workspace. Khi nhập từ Tệp, giới hạn thời gian sử dụng URL được cấp quyền vào thao tác sao chép. Khi chia sẻ, người dùng chọn đích qua giao diện iOS.

- Kiểm tra URL nguồn, thư mục đích và symlink trước khi thao tác. Đường dẫn đã chuẩn hóa phải thuộc đúng gốc Workspace. Không đọc bộ nhớ tiến trình khác hoặc yêu cầu vượt sandbox.
- Khi giải nén, kiểm tra từng thành phần đường dẫn, loại mục, tên trùng sau chuẩn hóa, số mục, tổng byte thực ghi và CRC. V1.2 giới hạn 5.000 mục, 512 MiB, tối đa 64 thành phần đường dẫn. Chỉ công bố thư mục đích sau khi tất cả các mục hợp lệ.
- Ghi dữ liệu đã sửa vào đích qua thao tác thay thế an toàn. Tạo bản sao gốc riêng cho mỗi lần lưu. Nếu phát hiện thay đổi ngoài phiên chỉnh HEX hoặc PLIST dạng cây, yêu cầu mở lại tập tin.
- SHA-256 và SHA-512 giúp đối chiếu chính xác nội dung khi có mã tham chiếu đáng tin cậy. Việc nhận dạng định dạng chỉ dựa trên một số byte đặc trưng.
- Giữ ZIPFoundation ở phiên bản cụ thể. Khi đổi phiên bản, rà soát thay đổi upstream và chạy lại các ca ZIP/IPA. Workflow build IPA chưa ký chỉ cần quyền đọc mã nguồn. Chứng chỉ, mật khẩu và khóa API thuộc kho bí mật của chủ dự án.

Khi báo lỗi liên quan tập tin nhạy cảm, ghi lại phiên bản, thao tác và hậu quả bằng dữ liệu mẫu. Liên hệ riêng với chủ dự án Tấn Sang trước khi chia sẻ tập tin thực.

V3.3 candidate: AES-256-GCM (CryptoKit), PBKDF2-HMAC-SHA256 (CommonCrypto), 600,000 iterations, random salt and nonce. Authentication precedes ZIP extraction; password and plaintext are not persisted as settings. No promise of secure erasure or crash-proof temporary cleanup. Password strength matters. Encrypted ZIP limited to 32 MiB to bound memory; restored files are ordinary Workspace documents. Independent security review and device testing pending.

V3.5 candidate: use authorized document URLs, restrict replacement formats and reject known executable/archive signatures. Keep verified original and pending journal before write; revalidate SHA-256 at commit. Restore checks original backup and selected destination hash; never auto-execute a package. A journal entry is local recovery metadata, not a signature or evidence of authorship.

V3.5.1: use own app cachesDirectory, preserve protected databases and framework cache paths, recheck selected-file fingerprints before deletion, clear shared URLCache only via public API. The temporary directory is not deleted wholesale. External tree access remains explicitly user-selected and read-only; no sandbox escape or arbitrary installed-app container enumeration.

V3.6: read-only file comparison uses existing no-follow HexSession file descriptors and validates both file versions after comparison. No execution or modification by comparison. Digest match refers to analyzed bytes, not publisher authenticity. No private third-party app container access or sandbox bypass.

V3.7: automatic recommendations exclude hidden state, backup/recovery paths, .bak and .sangfile packages. Large-file cleanup requires explicit selection and confirmation, rechecks file metadata, and moves to recovery trash rather than permanent deletion. No external app private-data access.

V3.9: bounded read and metadata size checks, archive path/entry/expanded-byte limits, free-space preflight and stale text-save guard. Existing file permissions and sandbox remain unchanged. No private third-party app access.

V4.0 release scope: preserve public iOS API/sandbox restrictions and user-authorized document access. No signing secrets in repo, no runtime execution of packages, no third-party private app data access. The local diagnostic view reads only Workspace accessibility, own cache inventory and volume free space. SHA-256 artifact digest is integrity metadata, not a digital signature. Manual security/device verification pending.

V4.1: only explicit own-app Documents/Library/Caches/tmp roots and user-selected Files sources; validates child components, refuses symlinks, no internal write/export actions. Does not request expanded entitlements or access other app containers.

V4.3 content search stays local in Workspace, bounded reads and regular-file checks; no indexing of private app data, no network upload or execution. Existing editor and backup rules unchanged.
