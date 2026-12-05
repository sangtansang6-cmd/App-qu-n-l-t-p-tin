# Build và kiểm tra IPA

Dùng macOS có Xcode, iOS SDK và Python 3. Mở thư mục chứa SangFilePro.xcodeproj. Xcode tải ZIPFoundation 0.9.20 qua Swift Package Manager.

```sh
python3 scripts/generate_icon.py
xcrun --sdk macosx swiftc -swift-version 5 -parse-as-library Sources/HexSession.swift Sources/FileAnalyzer.swift tests/HexFeatureTests.swift -o /tmp/sangfile-hex-tests
/tmp/sangfile-hex-tests
xcodebuild -project SangFilePro.xcodeproj -scheme SangFilePro \
  -configuration Release -sdk iphoneos IPHONEOS_DEPLOYMENT_TARGET=16.0 \
  ARCHS=arm64 CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CONFIGURATION_BUILD_DIR="$PWD/build" build
```

Trên GitHub, mở Actions, chọn **Build iOS IPA** rồi chọn run theo đúng nhánh và SHA. Có thể chọn **Run workflow** để build lại. Kiểm tra các bước test, xcodebuild, đóng gói và upload. Tải artifact khi run báo thành công, giải nén lớp ZIP của artifact để lấy IPA.

Trong IPA, kiểm tra Payload/SangFilePro.app, CFBundleIdentifier bằng vn.sangfile.pro, MinimumOSVersion bằng 16.0 và executable có kiến trúc arm64. Dùng unzip -t để kiểm tra archive. Lưu Run ID và URL artifact, chú ý thời hạn lưu trữ 14 ngày.

## Cập nhật và quay lại bản trước

Xuất bản sao các tập tin quan trọng ra ngoài Workspace. Ký IPA bằng chứng chỉ và provisioning profile hợp lệ cho thiết bị. Để cập nhật tại chỗ, giữ cùng Bundle ID và danh tính ký tương thích, cài đè ứng dụng đang có. Xác nhận tệp và mục yêu thích trước khi tiếp tục chỉnh sửa. Gỡ ứng dụng có thể xóa dữ liệu cục bộ.

Nếu cần quay lại V1.2, giữ riêng dữ liệu mới, lấy bản build V1.2 đã xác minh và ký bằng danh tính tương thích. Dùng bản sao đã xuất để phục hồi tệp khi cần. Kiểm tra lại nội dung và mã băm sau phục hồi.

## V4.0 release candidate
Version 4.0, build 25, Bundle ID vn.sangfile.pro, deployment target iOS 16.0, ARM64. Run the full CI on release/v4.0-dragon-pro; do not tag or publish a stable release before all required checks pass. The artifact includes the unsigned IPA, SHA256SUMS.txt, BUILD_INFO.txt (commit/run ID), changelog, known issues and build guide. Verify with `shasum -a 256 -c SHA256SUMS.txt` in the extracted artifact directory. On physical device, preserve signing identity and export independent backups before updating. No device installation has been verified yet.
