# Các giới hạn và vấn đề đã biết

| Thành phần | Hành vi quan sát từ mã V1.2 | Ảnh hưởng |
| --- | --- | --- |
| Yêu thích | Đổi tên hoặc di chuyển tệp không cập nhật khóa đường dẫn tương đối đã lưu. | Mục có thể biến mất khỏi tab Yêu thích. Có thể đánh dấu lại ở đường dẫn mới. |
| Hiệu năng Workspace | Quét dung lượng, nhập tệp và dán bản sao thực hiện đồng bộ từ giao diện. | Workspace nhiều mục hoặc tệp lớn có thể làm chậm thao tác. Chưa có số đo trên iPhone 8 Plus. |
| Soạn văn bản | Trình văn bản không đối chiếu bản gốc lúc lưu như trình PLIST dạng cây. | Chỉnh cùng tệp trong ứng dụng Tệp có thể dẫn đến xung đột. Có bản sao tại thời điểm lưu. |
| Tải dữ liệu PLIST | Menu lọc theo kích thước đã ghi nhận. Khi mở, trình cây đọc vào RAM trước khi so giới hạn 2.000.000 byte. | Tệp tăng kích thước giữa hai bước có thể dùng thêm bộ nhớ. |
| Khôi phục | Chức năng xóa hiện yêu cầu xác nhận xóa vĩnh viễn. | Thùng rác và khôi phục toàn Workspace thuộc kế hoạch V1.4. |

Trạng thái kiểm thử iOS và artifact theo từng commit được ghi trong PROJECT_STATE.md.

Khi lưu HEX, cần đủ chỗ cho cả bản sao gốc và tệp tạm, tương đương khoảng hai lần kích thước tệp. Lịch sử của một phiên chứa tối đa 65.536 thao tác đã áp dụng. Mẫu tìm kiếm dài tối đa 65.536 byte.

V3.3 candidate: physical-device file protection and peak memory unverified; temporary plaintext may survive abnormal termination; no secure erasure guarantees. Current 32 MiB encrypted ZIP limit. V3.4–V4.0 not yet implemented.

V3.4 candidate: catalog annotations stored locally, keyed by relative path and file metadata; moving/renaming files may lose the association. 500 records / 8 MiB catalog / 10,000 scanned entries. Verification time is session-only and is not proof of current content or publisher authenticity. Physical-device UI untested.

V3.5: provider-dependent atomic writes, physical-device permission behavior and failure recovery not yet validated. Restore requires explicit reselection and matching filename/current SHA-256; no persistent access to external files. Text preview limited to first 4096 UTF-8 bytes, binary preview is size/hash only; signature validation is not full content validation. Journal may remain pending if final status update fails; backup is retained.

V3.5.1: temporary data is read-only inventory; managed caches are deliberately excluded from file deletion. Filesystem free space can vary due to system activity and is not an exact per-app recovered-byte figure. External providers may omit hidden files or deny folder access. No enumeration or direct private-cache removal for other installed apps. CI and physical-device verification pending.

V3.6 candidate: compare limit 512 MiB per file; text/structured preview 128 KiB; first 64 differing offsets, first 2,000 lines and max 400 displayed differences. Byte comparison is positional, not insertion alignment. XML comparison is textual, not semantic. JSON/PLIST normalization uses Foundation and is not a proof of semantic equivalence. Encoding hints are sampled, signatures are heuristic. No device validation yet.

V3.7: logical file sizes, not guaranteed physical allocated bytes; moving to trash does not free device space. Old packages are inventory only. Large file selection rechecks size and modified time, not full hash. Scan limits 20,000 items, 512 MiB hashed, 200 large files and 200 old packages. CI/device validation pending.

V3.8: in-app vector seal is stylized, launcher icon remains the existing upscaled source unless original 1024px is provided. In-app glyph is not a system document icon in Files. UI has not been visually verified on a physical iPhone; existing regression CI pending.

V3.9: disk preflight advisory; actual writes may fail if free space changes. Aggregate package preflight is a snapshot, not a guarantee under concurrent mutation. Basic text editing still capped at 2 MB; PLIST parsing and some UI work remain synchronous. No measured RAM reduction or iPhone 8 Plus performance claim. Abrupt termination can leave staging files; no automatic wholesale temporary deletion. CI pending.

V4.0 candidate: physical-device installation, UI and performance validation are not completed. Existing launcher icon uses the previously supplied low-resolution source. Diagnostics are local observations, not a security certification. No other-app private container enumeration/cache deletion. No guarantee of data recovery after uninstall or abrupt termination. Package metadata and format limits from previous versions remain. CI pending at candidate creation.

V4.1: internal listing is read-only and capped at 2,000 visited items per directory; external providers may omit hidden files or revoke access. No enumeration of installed apps, no access to other apps' private containers. No physical device validation yet.

V4.2 searches Workspace names/metadata, not file contents, and does not index other apps. Saved presets store criteria locally, not file copies. Results may become stale if files change; rescan after editing. Search is limited to 20,000 visited entries and 500 displayed results. CI/device checks pending.

V4.3 text-only content search: 512 KiB per file, 16 MiB reserved read budget (32 eligible read attempts), up to 5,000 scanned entries, 1,000 candidate visits, 200 matching lines. No PDF/Office content search. Read-only UTF-16/32 preview; existing editor supports UTF-8 only. Reader truncates displayed lines at 4,000 characters. Search results may become stale. No physical-device validation.

V4.3.1: preset groups are labels, not detected installed apps. Only imported copies appear; sizes are local logical sizes, not total app storage. Source apps are unchanged. No access to private app cache, and no live sync. Physical-device tests pending.
