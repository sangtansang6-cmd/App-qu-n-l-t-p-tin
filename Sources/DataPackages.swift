import Foundation
import SwiftUI
import UniformTypeIdentifiers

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
    static func create(_ selected:[Entry],root:URL,destination:URL,custom:Bool = false) throws -> URL {
        guard !selected.isEmpty else { throw PackageError.empty }
        guard WorkbenchFiles.within(destination,root),try WorkbenchFiles.kind(destination) == .typeDirectory else { throw PackageError.invalid }
        let stage = fm.temporaryDirectory.appendingPathComponent("SangFilePackage-"+UUID().uuidString,isDirectory:true)
        try fm.createDirectory(at:stage,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:stage) }
        let container = stage.appendingPathComponent("SangFilePackage",isDirectory:true)
        let payload = container.appendingPathComponent("Data",isDirectory:true)
        try fm.createDirectory(at:payload,withIntermediateDirectories:true)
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
        try ArchiveTools.pack(container,to:target)
        return target
    }
    static func verify(_ archive:URL,root:URL,restore:Bool) throws -> Int {
        try inspect(archive,root:root,restore:restore).files.count
    }
    static func inspect(_ archive:URL,root:URL,restore:Bool = false) throws -> PackageManifest {
        guard WorkbenchFiles.within(archive,root),try WorkbenchFiles.kind(archive) == .typeRegular else { throw PackageError.invalid }
        let stage = fm.temporaryDirectory.appendingPathComponent("SangFileVerify-"+UUID().uuidString,isDirectory:true)
        defer { try? fm.removeItem(at:stage) }
        try ArchiveTools.unpack(archive,to:stage)
        let container = stage.appendingPathComponent("SangFilePackage",isDirectory:true)
        let payload = container.appendingPathComponent("Data",isDirectory:true)
        let manifestURL = container.appendingPathComponent("manifest.json")
        guard try WorkbenchFiles.kind(payload) == .typeDirectory,try WorkbenchFiles.kind(manifestURL) == .typeRegular else { throw PackageError.invalid }
        let size = try manifestURL.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? Int.max
        guard size <= 2_000_000 else { throw PackageError.limit }
        let manifest = try JSONDecoder().decode(PackageManifest.self,from:Data(contentsOf:manifestURL))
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
    var body:some View {
        NavigationStack {
            List {
                Section("Tạo gói từ thư mục hiện tại") {
                    Text("Chọn các mục muốn sao lưu. Gói .sangfile chứa Data và manifest SHA-256. Có thể tạo ZIP để tương thích.").font(.caption)
                    ForEach(store.entries) { item in
                        Button { if selected.contains(item.url) {selected.remove(item.url)} else if selected.count < 100 {selected.insert(item.url)} } label:{
                            HStack { Image(systemName:selected.contains(item.url) ? "checkmark.circle.fill":"circle").foregroundColor(.blue); FileRow(item:item) }
                        }.buttonStyle(.plain)
                    }
                    Button("Tạo .sangfile (\(selected.count) mục)") { create(custom:true) }.disabled(selected.isEmpty)
                    Button("Tạo ZIP tương thích") { create(custom:false) }.disabled(selected.isEmpty)
                }
                Section("Kiểm tra / khôi phục gói") {
                    ForEach(store.entries.filter{!$0.folder && ["zip","sangfile"].contains($0.url.pathExtension.lowercased())}) { item in
                        Menu {
                            Button("Xem trước và xác minh") { packagePreview = item }
                            Button("Xác minh manifest") { verify(item,restore:false) }
                            Button("Khôi phục thành thư mục mới") { archive = item; confirmRestore = true }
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
    private func create(custom:Bool) {
        let items = store.entries.filter{selected.contains($0.url)}
        let root = store.root,dest = store.folder
        run { let url = try DataPackages.create(items,root:root,destination:dest,custom:custom); return "Đã tạo "+url.lastPathComponent }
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
    @Environment(\.dismiss) private var dismiss
    @State private var manifest:PackageManifest?
    @State private var busy = false
    @State private var issue:String?
    @State private var confirm = false
    @State private var share = false
    var body:some View {
        NavigationStack {
            List {
                Section("Gói SangFile") {
                    Label(item.name,systemImage:"archivebox.fill").font(.headline)
                    if let m = manifest {
                        LabeledContent("Phiên bản cấu trúc",value:String(m.version))
                        LabeledContent("Số tập tin",value:String(m.files.count))
                        LabeledContent("Dung lượng dữ liệu",value:sizeText(m.files.reduce(0){$0+$1.bytes}))
                        LabeledContent("Kiểm tra",value:"SHA-256 khớp")
                        Button("Khôi phục thành thư mục mới") { confirm = true }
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
                Section { Text("Gói .sangfile là dữ liệu ZIP có manifest, không phải ứng dụng thực thi. Không tự chạy, không tự ghi đè, không cấp quyền truy cập app khác. SHA-256 không xác thực người tạo gói.").font(.footnote).foregroundColor(.secondary) }
            }.disabled(busy).navigationTitle("SangFile Package").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng"){dismiss()}.disabled(busy) } }
            .confirmationDialog("Khôi phục gói vào thư mục mới?",isPresented:$confirm,titleVisibility:.visible) {
                Button("Khôi phục") { load(restore:true) }
                Button("Hủy",role:.cancel) {}
            }
            .sheet(isPresented:$share) { ShareView(url:item.url) }
        }.interactiveDismissDisabled(busy).onAppear { if manifest == nil && !busy { load(restore:false) } }
    }
    private func load(restore:Bool) {
        guard !busy else {return}
        busy = true; issue = nil
        let url = item.url,root = root
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try DataPackages.inspect(url,root:root,restore:restore) }
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success(let value): manifest = value; if restore {issue = "Đã khôi phục vào thư mục mới trong Workspace."}
                case .failure(let error): manifest = nil; issue = error.localizedDescription
                }
            }
        }
    }
}
