import Foundation
import SwiftUI
import UniformTypeIdentifiers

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
    static func create(_ selected:[Entry],root:URL,destination:URL) throws -> URL {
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
        let target = WorkbenchFiles.unique(destination,"SangFile-Data.zip")
        try ArchiveTools.pack(container,to:target)
        return target
    }
    static func verify(_ archive:URL,root:URL,restore:Bool) throws -> Int {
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
        return actual.count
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
    var body:some View {
        NavigationStack {
            List {
                Section("Tạo gói từ thư mục hiện tại") {
                    Text("Chọn các mục muốn sao lưu. Gói ZIP gồm Data và manifest SHA-256.").font(.caption)
                    ForEach(store.entries) { item in
                        Button { if selected.contains(item.url) {selected.remove(item.url)} else if selected.count < 100 {selected.insert(item.url)} } label:{
                            HStack { Image(systemName:selected.contains(item.url) ? "checkmark.circle.fill":"circle").foregroundColor(.blue); FileRow(item:item) }
                        }.buttonStyle(.plain)
                    }
                    Button("Đóng gói \(selected.count) mục") { create() }.disabled(selected.isEmpty)
                }
                Section("Kiểm tra / khôi phục gói ZIP") {
                    ForEach(store.entries.filter{!$0.folder && $0.url.pathExtension.lowercased() == "zip"}) { item in
                        Menu {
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
            .confirmationDialog("Khôi phục thành thư mục mới trong Workspace?",isPresented:$confirmRestore,titleVisibility:.visible) {
                Button("Khôi phục") { if let item = archive {verify(item,restore:true)} }
                Button("Hủy",role:.cancel) {}
            }
        }.interactiveDismissDisabled(busy)
    }
    private func create() {
        let items = store.entries.filter{selected.contains($0.url)}
        let root = store.root,dest = store.folder
        run { let url = try DataPackages.create(items,root:root,destination:dest); return "Đã tạo "+url.lastPathComponent }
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
