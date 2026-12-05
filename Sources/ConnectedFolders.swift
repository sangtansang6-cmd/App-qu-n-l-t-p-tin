import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct FolderSource: Identifiable, Codable {
    let id: UUID
    let name: String
    let bookmark: Data
}
enum FolderSourceError: LocalizedError {
    case invalid, expired, limit
    var errorDescription: String? {
        switch self {
        case .invalid: return "Thư mục hoặc đường dẫn không hợp lệ."
        case .expired: return "Quyền truy cập đã thay đổi. Hãy xóa nguồn và chọn lại trong Tệp."
        case .limit: return "Tối đa 20 nguồn thư mục."
        }
    }
}
struct SourceItem: Identifiable {
    let name: String
    let components: [String]
    let directory: Bool
    let bytes: Int64
    var id: [String] { components }
}
enum FolderAccess {
    static func valid(_ parts:[String]) -> Bool {
        parts.count <= 64 && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("/") && !$0.contains("\\") && !$0.contains("\0") }
    }
    static func child(_ root: URL,parts:[String]) throws -> URL {
        guard valid(parts) else { throw FolderSourceError.invalid }
        let fm = FileManager.default
        var current = root
        for component in parts {
            current.appendPathComponent(component)
            let type = try WorkbenchFiles.kind(current)
            guard type == .typeRegular || type == .typeDirectory, WorkbenchFiles.within(current,root) else { throw FolderSourceError.invalid }
        }
        return current
    }
    static func create(_ url:URL) throws -> FolderSource {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard try WorkbenchFiles.kind(url) == .typeDirectory else { throw FolderSourceError.invalid }
        return FolderSource(id:UUID(),name:url.lastPathComponent,bookmark:try url.bookmarkData(options:.minimalBookmark,includingResourceValuesForKeys:nil,relativeTo:nil))
    }
    static func withSource<T>(_ source:FolderSource,_ body:(URL)throws->T) throws -> T {
        var stale = false
        let url = try URL(resolvingBookmarkData:source.bookmark,options:.withoutUI,relativeTo:nil,bookmarkDataIsStale:&stale)
        guard !stale else { throw FolderSourceError.expired }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard try WorkbenchFiles.kind(url) == .typeDirectory else { throw FolderSourceError.invalid }
        return try body(url)
    }
    static func list(_ source:FolderSource,parts:[String],showHidden:Bool) throws -> [SourceItem] {
        try withSource(source) { root in
            let folder = try child(root,parts:parts)
            guard try WorkbenchFiles.kind(folder) == .typeDirectory else { throw FolderSourceError.invalid }
            var err: NSError?
            var result: Result<[SourceItem],Error>?
            NSFileCoordinator().coordinate(readingItemAt:folder,options:[],error:&err) { readable in
                result = Result {
                    let fm = FileManager.default
                    let keys:[URLResourceKey] = [.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey,.fileSizeKey]
                    guard let iterator = fm.enumerator(at:readable,includingPropertiesForKeys:keys,options:showHidden ? [.skipsSubdirectoryDescendants] : [.skipsHiddenFiles,.skipsSubdirectoryDescendants]) else { throw FolderSourceError.invalid }
                    var rows: [SourceItem] = []
                    var visited = 0
                    for case let url as URL in iterator {
                        visited += 1
                        if visited > 5000 { throw WorkbenchError.limit }
                        let name = url.lastPathComponent
                        guard valid(parts+[name]), let type = try? WorkbenchFiles.kind(url),
                              let v = try? url.resourceValues(forKeys:Set(keys)), v.isSymbolicLink != true else { continue }
                        rows.append(SourceItem(name:name,components:parts+[name],directory:type == .typeDirectory,bytes:Int64(max(0,v.fileSize ?? 0))))
                    }
                    return rows.sorted { a,b in a.directory != b.directory ? a.directory : a.name.localizedStandardCompare(b.name) == .orderedAscending }
                }
            }
            if let err = err { throw err }
            guard let result = result else { throw FolderSourceError.invalid }
            return try result.get()
        }
    }
    // Bounded tree of the explicitly authorized directory only; no private app containers.
    static func tree(_ source:FolderSource,parts:[String],showHidden:Bool) throws -> ([SourceItem],Bool) {
        try withSource(source) { root in
            let folder = try child(root,parts:parts)
            guard try WorkbenchFiles.kind(folder) == .typeDirectory else { throw FolderSourceError.invalid }
            var err:NSError?
            var result:Result<([SourceItem],Bool),Error>?
            NSFileCoordinator().coordinate(readingItemAt:folder,options:[],error:&err) { readable in
                result = Result {
                    let scan = WorkspaceScan.read(root:readable,limit:2000,showHidden:showHidden)
                    let prefix = readable.standardizedFileURL.resolvingSymlinksInPath().path + "/"
                    var output:[SourceItem] = []
                    for entry in scan.entries {
                        let path = entry.url.standardizedFileURL.resolvingSymlinksInPath().path
                        guard path.hasPrefix(prefix) else { continue }
                        let suffix = String(path.dropFirst(prefix.count)).split(separator:"/",omittingEmptySubsequences:false).map(String.init)
                        let full = parts+suffix
                        guard valid(full),let name = full.last else { continue }
                        output.append(SourceItem(name:name,components:full,directory:entry.folder,bytes:entry.bytes))
                    }
                    return (output,scan.limited)
                }
            }
            if let err = err { throw err }
            guard let result = result else { throw FolderSourceError.invalid }
            return try result.get()
        }
    }
    static func importCopy(_ source:FolderSource,parts:[String],destination:URL,workspace:URL) throws -> URL {
        try withSource(source) { root in
            let item = try child(root,parts:parts)
            return try WorkbenchFiles.importItem(item,into:destination,root:workspace)
        }
    }
}
struct ConnectedFoldersView: View {
    @ObservedObject var store:Workspace
    @Environment(\.dismiss) private var dismiss
    @AppStorage("SangFile.ConnectedFolders.v1") private var saved = Data()
    @AppStorage("SangFile.ShowHidden.v2") private var showHidden = true
    var initialSource: FolderSource? = nil
    @State private var sources:[FolderSource] = []
    @State private var active:FolderSource?
    @State private var parts:[String] = []
    @State private var rows:[SourceItem] = []
    @State private var picker = false
    @State private var busy = false
    @State private var issue:String?
    @State private var search = ""
    @State private var treeMode = false
    @State private var treeLimited = false
    @State private var removeSource:FolderSource?
    var body: some View {
        NavigationStack {
            List {
                if let source = active {
                    Section("Nguồn đang mở") {
                        Text(source.name + "/" + parts.joined(separator:"/")).font(.footnote).textSelection(.enabled)
                        Button { if parts.isEmpty { active = nil; rows = [] } else { parts.removeLast(); reload() } } label:{Label("Quay lại",systemImage:"chevron.left")}
                        Toggle("Hiện tệp ẩn",isOn:$showHidden).onChange(of:showHidden) { _ in reload() }
                        Toggle("Duyệt dạng cây",isOn:$treeMode).onChange(of:treeMode) { _ in reload() }
                        if treeLimited { Text("Cây thư mục giới hạn 2.000 mục. Mở nhánh con để xem thêm.").font(.caption) }
                        Button("Quét lại thư mục") { reload() }
                    }
                    Section("Nội dung chỉ đọc") {
                        ForEach(rows.filter{search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)}) { item in
                            HStack {
                                Button {
                                    if item.directory { parts = item.components; reload() } else { copy(item) }
                                } label:{
                                    VStack(alignment:.leading,spacing:4) {
                                        Label(item.name,systemImage:item.directory ? "folder.fill" : "doc")
                                            .padding(.leading,treeMode ? CGFloat(min(8,max(0,item.components.count-parts.count-1))*12) : 0)
                                        if treeMode { Text(item.components.joined(separator:"/")).font(.caption2).lineLimit(2).foregroundColor(.secondary) }
                                        if !item.directory { Text(sizeText(item.bytes)).font(.caption).foregroundColor(.secondary) }
                                    }
                                }.buttonStyle(.plain)
                                Spacer()
                                Button { copy(item) } label:{Image(systemName:"square.and.arrow.down")}.buttonStyle(.bordered).accessibilityLabel("Sao chép vào Workspace")
                            }
                        }
                        if rows.isEmpty && !busy { Text("Không có mục hiển thị.").foregroundColor(.secondary) }
                    }
                } else {
                    Section("Nguồn đã cấp quyền") {
                        Button { picker = true } label:{Label("Thêm thư mục từ Tệp",systemImage:"folder.badge.plus")}
                        ForEach(sources) { source in
                            Button { active = source; parts = []; search = ""; reload() } label:{Label(source.name,systemImage:"externaldrive")}
                                .swipeActions { Button(role:.destructive) { removeSource = source } label:{Label("Bỏ nguồn",systemImage:"trash")} }
                        }
                    }
                    Section { Text("Chỉ duyệt thư mục do bạn chọn trong Tệp hoặc iCloud Drive. Sao chép vào Workspace trước khi sửa. Bỏ nguồn chỉ xóa quyền đã lưu, không xóa tập tin bên ngoài. Một số nhà cung cấp có thể yêu cầu cấp lại quyền.").font(.footnote).foregroundColor(.secondary) }
                }
                if busy { ProgressView("Đang xử lý…") }
                if let issue = issue { Section("Kết quả") { Text(issue).textSelection(.enabled) } }
            }.disabled(busy).navigationTitle("Nguồn thư mục").navigationBarTitleDisplayMode(.inline)
                .searchable(text:$search,prompt:"Tìm tên")
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng") { dismiss() }.disabled(busy) } }
                .fileImporter(isPresented:$picker,allowedContentTypes:[.folder],allowsMultipleSelection:false) { result in
                    do {
                        guard sources.count < 20 else { throw FolderSourceError.limit }
                        if let url = try result.get().first {
                            let source = try FolderAccess.create(url)
                            sources.append(source); persist(); issue = nil
                        }
                    } catch { issue = error.localizedDescription }
                }
                .confirmationDialog("Bỏ quyền truy cập đã lưu?",isPresented:Binding(get:{removeSource != nil},set:{if !$0 {removeSource = nil}}),titleVisibility:.visible) {
                    Button("Bỏ nguồn",role:.destructive) { if let item = removeSource { sources.removeAll{$0.id == item.id}; persist() }; removeSource = nil }
                    Button("Hủy",role:.cancel) {removeSource = nil}
                }
        }.interactiveDismissDisabled(busy).onAppear { sources = (try? JSONDecoder().decode([FolderSource].self,from:saved)) ?? []; if active == nil, let initial = initialSource, sources.contains(where:{$0.id == initial.id}) { active = initial; parts = []; reload() } }
    }
    private func persist() { if let data = try? JSONEncoder().encode(sources) { saved = data } }
    private func reload() {
        guard let source = active,!busy else { return }
        busy = true; issue = nil; rows = []
        let path = parts, hidden = showHidden, tree = treeMode
        treeLimited = false
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { () -> ([SourceItem],Bool) in
                if tree { return try FolderAccess.tree(source,parts:path,showHidden:hidden) }
                return (try FolderAccess.list(source,parts:path,showHidden:hidden),false)
            }
            DispatchQueue.main.async {
                busy = false
                switch result { case .success(let value): rows = value.0;treeLimited = value.1; case .failure(let error): issue = error.localizedDescription }
            }
        }
    }
    private func copy(_ item:SourceItem) {
        guard let source = active,!busy else { return }
        let destination = store.folder, root = store.root
        busy = true; issue = nil
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try FolderAccess.importCopy(source,parts:item.components,destination:destination,workspace:root) }
            DispatchQueue.main.async {
                busy = false; store.refresh()
                switch result { case .success(let url): issue = "Đã sao chép: "+url.lastPathComponent; case .failure(let error): issue = error.localizedDescription }
            }
        }
    }
}
