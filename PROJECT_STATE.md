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
