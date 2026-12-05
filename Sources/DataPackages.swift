import Foundation
import SwiftUI
import UniformTypeIdentifiers
import CryptoKit
import CommonCrypto
import Security

extension UTType {
    static let sangfilePackage = UTType(exportedAs:"vn.sangfile.pro.package",conformingTo:.data)
}

struct PackageManifest: Codable {
    let version: Int
    let created: Date
    let files: [PackageFile]
}
struct PackageFile: Codable {
    let path: String
    let bytes: Int64
    let sha256: String
}
enum PackageError: LocalizedError {
    case invalid, changed, limit, empty
    var errorDescription:String? {
        switch self {
        case .invalid: return "Gói dữ liệu không hợp lệ hoặc có đường dẫn không an toàn."
        case .changed: return "Nội dung gói không khớp manifest."
        case .limit: return "Gói vượt giới hạn 512 MB hoặc 5.000 mục."
        case .empty: return "Chọn ít nhất một mục."
        }
    }
}
// V2 envelope: magic (8) + random salt (16) + CryptoKit GCM combined (nonce/ciphertext/tag).
// The header is authenticated as AAD; the fixed KDF policy is versioned by magic.
enum PackageCipher {
    static let magic = Data("SANGENC2".utf8)
    static let maxPlainBytes = 32 * 1024 * 1024
    static let rounds: UInt32 = 600_000
    enum Failure: LocalizedError {
        case password, size, malformed, authentication, crypto
        var errorDescription: String? {
            switch self {
            case .password: return "Cần mật khẩu từ 8 đến 1024 byte UTF-8."
            case .size: return "Gói mã hóa giới hạn 32 MiB dữ liệu ZIP."
            case .malformed: return "Gói mã hóa bị hỏng hoặc không hợp lệ."
            case .authentication: return "Sai mật khẩu hoặc gói đã bị thay đổi."
            case .crypto: return "Không thể tạo khóa mã hóa an toàn."
            }
        }
    }
    static func isEncrypted(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        return (try? file.read(upToCount: magic.count)) == magic
    }
    static func readBounded(_ url: URL, limit: Int) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        guard size <= UInt64(limit) else { throw Failure.size }
        try file.seek(toOffset: 0)
        var result = Data()
        while let chunk = try file.read(upToCount: min(65_536, limit + 1 - result.count)), !chunk.isEmpty {
            result.append(chunk)
            guard result.count <= limit else { throw Failure.size }
        }
        return result
    }
    private static func key(_ password: String, salt: Data) throws -> SymmetricKey {
        let bytes = Array(password.utf8)
        guard (8...1024).contains(bytes.count), salt.count == 16 else { throw Failure.password }
        var output = Data(count: 32)
        let outputCount = output.count
        let status = output.withUnsafeMutableBytes { out in
            salt.withUnsafeBytes { saltBuffer in
                bytes.withUnsafeBytes { passwordBuffer in
                    CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBuffer.baseAddress!.assumingMemoryBound(to: Int8.self), bytes.count,
                        saltBuffer.baseAddress!.assumingMemoryBound(to: UInt8.self), salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds,
                        out.baseAddress!.assumingMemoryBound(to: UInt8.self), outputCount)
                }
            }
        }
        guard status == kCCSuccess else { throw Failure.crypto }
        return SymmetricKey(data: output)
    }
    static func seal(_ data: Data, password: String) throws -> Data {
        guard data.count <= maxPlainBytes else { throw Failure.size }
        var salt = Data(count: 16)
        let count = salt.count
        let status = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, count, $0.baseAddress!) }
        guard status == errSecSuccess else { throw Failure.crypto }
        let header = magic + salt
        let sealed = try AES.GCM.seal(data, using: key(password, salt: salt), authenticating: header)
        guard let combined = sealed.combined else { throw Failure.crypto }
        return header + combined
    }
    static func open(_ data: Data, password: String) throws -> Data {
        let headerCount = magic.count + 16
        guard data.count <= maxPlainBytes + headerCount + 28 else { throw Failure.size }
        guard data.count >= headerCount + 28, data.prefix(magic.count) == magic else { throw Failure.malformed }
        let header = Data(data.prefix(headerCount))
        let derived = try key(password, salt: Data(header.suffix(16)))
        do {
            let box = try AES.GCM.SealedBox(combined: Data(data.dropFirst(headerCount)))
            return try AES.GCM.open(box, using: derived, authenticating: header)
        } catch { throw Failure.authentication }
    }
}
enum DataPackages {
    static let fm = FileManager.default
    static func files(_ root:URL) throws -> [PackageFile] {
        let scan = WorkspaceScan.read(root:root,limit:4997,showHidden:true)
        guard !scan.limited,scan.bytes <= WorkbenchFiles.maxBytes else { throw PackageError.limit }
        let prefix = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        return try scan.entries.filter{!$0.folder}.map { item in
            let path = item.url.standardizedFileURL.resolvingSymlinksInPath().path
            guard path.hasPrefix(prefix) else { throw PackageError.invalid }
            let relative = String(path.dropFirst(prefix.count))
            guard FolderAccess.valid(relative.split(separator:"/",omittingEmptySubsequences:false).map(String.init)) else { throw PackageError.invalid }
            return PackageFile(path:relative,bytes:item.bytes,sha256:try WorkbenchFiles.digest(item.url))
        }.sorted{$0.path < $1.path}
    }
    static func create(_ selected:[Entry],root:URL,destination:URL,custom:Bool = false,password:String? = nil) throws -> URL {
        guard !selected.isEmpty else { throw PackageError.empty }
        guard WorkbenchFiles.within(destination,root),try WorkbenchFiles.kind(destination) == .typeDirectory else { throw PackageError.invalid }
        let stage = fm.temporaryDirectory.appendingPathComponent("SangFilePackage-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false,attributes:password == nil ? nil : [.protectionKey:FileProtectionType.complete])
        defer { try? fm.removeItem(at:stage) }
        let container = stage.appendingPathComponent("SangFilePackage",isDirectory:true)
        let payload = container.appendingPathComponent("Data",isDirectory:true)
        try fm.createDirectory(at:payload,withIntermediateDirectories:true)
        guard selected.count <= 4997 else { throw PackageError.limit }
        var plannedBytes:Int64 = 0, plannedEntries = 0
        for item in selected {
            guard WorkbenchFiles.within(item.url,root),item.url != root else {throw PackageError.invalid}
            let type = try WorkbenchFiles.kind(item.url)
            if type == .typeDirectory {
                let scan = WorkspaceScan.read(root:item.url,limit:4997,showHidden:true)
                guard !scan.limited,scan.bytes <= WorkbenchFiles.maxBytes-plannedBytes else {throw PackageError.limit}
                plannedEntries += scan.entries.count+1;plannedBytes += scan.bytes
            } else {
                let attrs = try fm.attributesOfItem(atPath:item.url.path)
                guard let bytes = (attrs[.size] as? NSNumber)?.int64Value,bytes >= 0,bytes <= WorkbenchFiles.maxBytes-plannedBytes else {throw PackageError.limit}
                plannedBytes += bytes;plannedEntries += 1
            }
            guard plannedEntries <= 4997 else {throw PackageError.limit}
        }
        try WorkbenchFiles.requireSpace(stage,bytes:plannedBytes*2+1_048_576)
        for item in selected {
            guard WorkbenchFiles.within(item.url,root),item.url.standardizedFileURL.resolvingSymlinksInPath() != root.standardizedFileURL.resolvingSymlinksInPath() else { throw PackageError.invalid }
            _ = try WorkbenchFiles.importItem(item.url,into:payload,root:payload)
        }
        let list = try files(payload)
        let manifest = PackageManifest(version:1,created:Date(),files:list)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        let data = try encoder.encode(manifest)
        guard data.count <= 2_000_000 else { throw PackageError.limit }
        try data.write(to:container.appendingPathComponent("manifest.json"),options:.atomic)
        let target = WorkbenchFiles.unique(destination,custom ? "SangFile-Data.sangfile" : "SangFile-Data.zip")
        if let password = password {
            guard custom else { throw PackageError.invalid }
            let plain = stage.appendingPathComponent("payload.zip")
            try ArchiveTools.pack(container,to:plain)
            let bytes = try PackageCipher.readBounded(plain,limit:PackageCipher.maxPlainBytes)
            let encrypted = try PackageCipher.seal(bytes,password:password)
            // Unique destination chosen above; fail rather than overwrite if it now exists.
            let sealed = stage.appendingPathComponent("sealed.sangfile")
            try encrypted.write(to:sealed,options:[.atomic,.completeFileProtection])
            try fm.moveItem(at:sealed,to:target)
        } else {
            try ArchiveTools.pack(container,to:target)
        }
        return target
    }
    static func verify(_ archive:URL,root:URL,restore:Bool,password:String? = nil) throws -> Int {
        try inspect(archive,root:root,restore:restore,password:password).files.count
    }
    static func inspect(_ archive:URL,root:URL,restore:Bool = false,password:String? = nil) throws -> PackageManifest {
        guard WorkbenchFiles.within(archive,root),try WorkbenchFiles.kind(archive) == .typeRegular else { throw PackageError.invalid }
        var stage = fm.temporaryDirectory.appendingPathComponent("SangFileVerify-"+UUID().uuidString,isDirectory:true)
        defer { try? fm.removeItem(at:stage) }
        let scratch = fm.temporaryDirectory.appendingPathComponent("SangFileDecrypt-"+UUID().uuidString,isDirectory:true)
        defer { try? fm.removeItem(at:scratch) }
        var input = archive
        if PackageCipher.isEncrypted(archive) {
            guard let password = password else { throw PackageCipher.Failure.password }
            let encrypted = try PackageCipher.readBounded(archive,limit:PackageCipher.maxPlainBytes+52)
            let plain = try PackageCipher.open(encrypted,password:password)
            try fm.createDirectory(at:scratch,withIntermediateDirectories:false,attributes:[.protectionKey:FileProtectionType.complete])
            stage = scratch.appendingPathComponent("Extracted",isDirectory:true)
            input = scratch.appendingPathComponent("payload.zip")
            try plain.write(to:input,options:[.atomic,.completeFileProtection])
        }
        try ArchiveTools.unpack(input,to:stage)
        let container = stage.appendingPathComponent("SangFilePackage",isDirectory:true)
        let payload = container.appendingPathComponent("Data",isDirectory:true)
        let manifestURL = container.appendingPathComponent("manifest.json")
        guard try WorkbenchFiles.kind(payload) == .typeDirectory,try WorkbenchFiles.kind(manifestURL) == .typeRegular else { throw PackageError.invalid }
        let size = try manifestURL.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max
        guard size <= 2_000_000 else { throw PackageError.limit }
        let manifest = try JSONDecoder().decode(PackageManifest.self,from:WorkbenchFiles.readBounded(manifestURL,limit:2_000_000))
        guard manifest.version == 1,manifest.files.count <= 4997 else { throw PackageError.invalid }
        let actual = try files(payload)
        let expected = manifest.files.sorted{$0.path < $1.path}
        guard actual.count == expected.count else { throw PackageError.changed }
        for (a,b) in zip(actual,expected) {
            guard a.path == b.path,a.bytes == b.bytes,a.sha256 == b.sha256 else { throw PackageError.changed }
        }
        if restore { _ = try WorkbenchFiles.importItem(payload,into:root,root:root) }
        return manifest
    }
}
struct DataPackageView: View {
    @ObservedObject var store:Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selected:Set<URL> = []
    @State private var busy = false
    @State private var issue:String?
    @State private var archive:Entry?
    @State private var confirmRestore = false
    @State private var packagePreview:Entry?
    @State private var encryptionPassword = ""
    @State private var confirmationPassword = ""
    var body:some View {
        NavigationStack {
            List {
                Section { NavigationLink { PackageLibraryView(store:store) } label: { Label("Thư viện .sangfile",systemImage:"books.vertical") } }
                Section("Tạo gói từ thư mục hiện tại") {
                    Text("Chọn các mục muốn sao lưu. Gói .sangfile chứa Data và manifest SHA-256. Có thể tạo ZIP để tương thích.").font(.caption)
                    ForEach(store.entries) { item in
                        Button { if selected.contains(item.url) {selected.remove(item.url)} else if selected.count < 100 {selected.insert(item.url)} } label:{
                            HStack { Image(systemName:selected.contains(item.url) ? "checkmark.circle.fill":"circle").foregroundColor(.blue); FileRow(item:item) }
                        }.buttonStyle(.plain)
                    }
                    Button("Tạo .sangfile (\(selected.count) mục)") { create(custom:true) }.disabled(selected.isEmpty)
                    Button("Tạo ZIP tương thích") { create(custom:false) }.disabled(selected.isEmpty)
                    SecureField("Mật khẩu gói mã hóa",text:$encryptionPassword)
                    SecureField("Nhập lại mật khẩu",text:$confirmationPassword)
                    Button("Tạo .sangfile mã hóa AES-256") { create(custom:true,encrypted:true) }
                        .disabled(selected.isEmpty || encryptionPassword.utf8.count < 8 || encryptionPassword.utf8.count > 1024 || encryptionPassword != confirmationPassword)
                    Text("ZIP bên trong tối đa 32 MiB. Không lưu mật khẩu; không thể khôi phục nếu quên.").font(.caption).foregroundColor(.secondary)
                }
                Section("Kiểm tra / khôi phục gói") {
                    ForEach(store.entries.filter{!$0.folder && ["zip","sangfile"].contains($0.url.pathExtension.lowercased())}) { item in
                        Menu {
                            Button("Xem trước và xác minh") { packagePreview = item }
                            if !PackageCipher.isEncrypted(item.url) {
                                Button("Xác minh manifest") { verify(item,restore:false) }
                                Button("Khôi phục thành thư mục mới") { archive = item; confirmRestore = true }
                            }
                        } label:{FileRow(item:item)}
                    }
                    Text("Mã SHA-256 kiểm tra tính nhất quán của gói, không chứng minh tác giả hoặc độ tin cậy của nguồn. Khôi phục không ghi đè.").font(.caption).foregroundColor(.secondary)
                }
                if busy { ProgressView("Đang xử lý…") }
                if let issue = issue { Text(issue) }
            }.disabled(busy).navigationTitle("Gói dữ liệu").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng") {dismiss()}.disabled(busy) } }
            .sheet(item:$packagePreview,onDismiss:{store.refresh()}) { PackagePreviewView(item:$0,root:store.root) }
            .confirmationDialog("Khôi phục thành thư mục mới trong Workspace?",isPresented:$confirmRestore,titleVisibility:.visible) {
                Button("Khôi phục") { if let item = archive {verify(item,restore:true)} }
                Button("Hủy",role:.cancel) {}
            }
        }.interactiveDismissDisabled(busy)
    }
    private func create(custom:Bool,encrypted:Bool = false) {
        let items = store.entries.filter{selected.contains($0.url)}
        let root = store.root,dest = store.folder
        let password = encrypted ? encryptionPassword : nil
        encryptionPassword = ""; confirmationPassword = ""
        run { let url = try DataPackages.create(items,root:root,destination:dest,custom:custom,password:password); return "Đã tạo "+url.lastPathComponent }
    }
    private func verify(_ item:Entry,restore:Bool) {
        let root = store.root
        run { let count = try DataPackages.verify(item.url,root:root,restore:restore); return (restore ? "Đã khôi phục " : "Đã xác minh ")+String(count)+" tập tin." }
    }
    private func run(_ task:@escaping ()throws->String) {
        guard !busy else{return}; busy = true; issue = nil
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try task() }
            DispatchQueue.main.async {
                busy = false; selected = []; store.refresh()
                switch result {case .success(let message):issue = message;case .failure(let error):issue = error.localizedDescription}
            }
        }
    }
}

struct PackagePreviewView: View {
    let item:Entry
    let root:URL
    var onVerified: ((PackageManifest)->Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var manifest:PackageManifest?
    @State private var busy = false
    @State private var issue:String?
    @State private var confirm = false
    @State private var share = false
    @State private var password = ""
    @State private var encrypted = false
    var body:some View {
        NavigationStack {
            List {
                Section("Gói SangFile") {
                    HStack(spacing:12) { DragonFileGlyph(item:item,size:46); VStack(alignment:.leading,spacing:4) { Text("SANGFILE PACKAGE").font(.caption2.weight(.semibold)).foregroundColor(DragonPalette.adaptiveGold); Text(item.name).font(.headline) } }
                    if encrypted {
                        Label("Gói mã hóa AES-256-GCM",systemImage:"lock.shield")
                        SecureField("Mật khẩu",text:$password)
                        Button("Mở và xác minh") { load(restore:false) }
                            .disabled(password.utf8.count < 8 || password.utf8.count > 1024)
                    }
                    if let m = manifest {
                        LabeledContent("Phiên bản cấu trúc",value:encrypted ? "2 (manifest 1)" : String(m.version))
                        LabeledContent("Ngày tạo gói",value:m.created.formatted(date:.abbreviated,time:.shortened))
                        LabeledContent("Số tập tin",value:String(m.files.count))
                        LabeledContent("Dung lượng dữ liệu",value:sizeText(m.files.reduce(0){$0+$1.bytes}))
                        LabeledContent("Kiểm tra",value:"SHA-256 khớp")
                        Button("Khôi phục thành thư mục mới") { confirm = true }.disabled(encrypted && password.utf8.count < 8)
                        Button("Chia sẻ gói") { share = true }
                    }
                }
                if let m = manifest {
                    Section("Danh sách dữ liệu") {
                        ForEach(Array(m.files.enumerated()),id:\.offset) { _,file in
                            VStack(alignment:.leading,spacing:4) {
                                Text(file.path).font(.subheadline)
                                Text(sizeText(file.bytes)).font(.caption).foregroundColor(.secondary)
                                Text(file.sha256).font(.system(.caption2,design:.monospaced)).foregroundColor(.secondary).textSelection(.enabled)
                            }
                        }
                    }
                }
                if busy { ProgressView("Đang xác minh…") }
                if let issue = issue { Text(issue) }
                Section { Text("Gói .sangfile chứa ZIP có manifest, có thể được mã hóa, không phải ứng dụng thực thi. Không tự chạy, không tự ghi đè, không cấp quyền truy cập app khác. SHA-256 không xác thực người tạo gói.").font(.footnote).foregroundColor(.secondary) }
            }.disabled(busy).navigationTitle("SangFile Package").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng"){dismiss()}.disabled(busy) } }
            .confirmationDialog("Khôi phục gói vào thư mục mới?",isPresented:$confirm,titleVisibility:.visible) {
                Button("Khôi phục") { load(restore:true) }
                Button("Hủy",role:.cancel) {}
            }
            .sheet(isPresented:$share) { ShareView(url:item.url) }
        }.interactiveDismissDisabled(busy).onAppear { encrypted = PackageCipher.isEncrypted(item.url); if !encrypted && manifest == nil && !busy { load(restore:false) } }.onDisappear { password = "" }
    }
    private func load(restore:Bool) {
        guard !busy else {return}
        busy = true; issue = nil
        let url = item.url,root = root,secret = encrypted ? password : nil
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try DataPackages.inspect(url,root:root,restore:restore,password:secret) }
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success(let value): manifest = value; onVerified?(value); if restore {issue = "Đã khôi phục vào thư mục mới trong Workspace."}
                case .failure(let error): manifest = nil; issue = error.localizedDescription
                }
            }
        }
    }
}
