import SwiftUI
import UniformTypeIdentifiers
import QuickLook
import UIKit
import ZIPFoundation

@main struct SangFileProApp: App {
    var body: some Scene { WindowGroup { HomeView() } }
}
struct Entry: Identifiable, Hashable {
    let url: URL; let folder: Bool; let bytes: Int64; let date: Date?
    var id: URL { url }; var name: String { url.lastPathComponent }
    var icon: String {
        if folder { return "folder.fill" }
        switch url.pathExtension.lowercased() {
        case "png","jpg","jpeg","heic","gif": return "photo"
        case "pdf": return "doc.richtext"
        case "zip","ipa": return "archivebox"
        case "mp4","mov": return "film"
        case "mp3","m4a": return "music.note"
        case "json","plist","xml","html","swift","mobileconfig": return "chevron.left.forwardslash.chevron.right"
        default: return "doc.text"
        }
    }
}
final class Workspace: ObservableObject {
    let fm = FileManager.default
    let root: URL
    @Published var folder: URL
    @Published var entries: [Entry] = []
    @Published var favorites: Set<String> = []
    @Published var message: String? = nil
    @Published var total: Int64 = 0
    @Published var count = 0
    @Published var clipboard: URL? = nil
    @Published var moving = false
    init() {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = base.appendingPathComponent("Workspace", isDirectory: true)
        folder = root
        do { try fm.createDirectory(at: root, withIntermediateDirectories: true) } catch { message = error.localizedDescription }
        favorites = Set(UserDefaults.standard.stringArray(forKey: "favorites") ?? [])
        refresh()
    }
    func valid(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        let r = root.standardizedFileURL.resolvingSymlinksInPath().path
        return p == r || p.hasPrefix(r + "/")
    }
    func relative(_ url: URL) -> String { String(url.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
    func entry(_ u: URL) -> Entry? {
        guard valid(u), let v = try? u.resourceValues(forKeys: [.isDirectoryKey,.fileSizeKey,.contentModificationDateKey,.isSymbolicLinkKey]), v.isSymbolicLink != true else { return nil }
        return Entry(url:u,folder:v.isDirectory == true,bytes:Int64(v.fileSize ?? 0),date:v.contentModificationDate)
    }
    func refresh() {
        do { entries = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey,.fileSizeKey,.contentModificationDateKey,.isSymbolicLinkKey]).compactMap(entry).sorted { a,b in a.folder != b.folder ? a.folder : a.name.localizedStandardCompare(b.name) == .orderedAscending } }
        catch { entries = []; message = error.localizedDescription }
    }
    func go(_ u: URL) { guard valid(u), entry(u)?.folder == true else { return }; folder = u; refresh() }
    func back() { if folder != root { go(folder.deletingLastPathComponent()) } }
    func nameOK(_ name: String) -> Bool { !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0") }
    func perform(_ action: () throws -> Void) { do { try action(); refresh() } catch { message = error.localizedDescription } }
    func create(_ name: String, isFolder: Bool) {
        guard nameOK(name) else { message = "Tên không hợp lệ."; return }
        let dest = folder.appendingPathComponent(name, isDirectory:isFolder)
        guard !fm.fileExists(atPath:dest.path) else { message = "Tên đã tồn tại."; return }
        perform { if isFolder { try fm.createDirectory(at:dest,withIntermediateDirectories:false) } else { try Data().write(to:dest,options:.withoutOverwriting) } }
    }
    func rename(_ item: Entry, _ name: String) {
        guard valid(item.url), nameOK(name) else { message = "Tên không hợp lệ."; return }
        let dest = item.url.deletingLastPathComponent().appendingPathComponent(name,isDirectory:item.folder)
        if dest == item.url { return }; guard !fm.fileExists(atPath:dest.path) else { message = "Tên đã tồn tại."; return }
        perform { try fm.moveItem(at:item.url,to:dest) }
    }
    func remove(_ item: Entry) { guard valid(item.url), item.url != root else { return }; perform { try fm.removeItem(at:item.url) } }
    func unique(_ base: URL, _ name: String) -> URL {
        let original = base.appendingPathComponent(name)
        if !fm.fileExists(atPath:original.path) { return original }
        let ext = original.pathExtension; let stem = original.deletingPathExtension().lastPathComponent
        var i = 2; while true { let n = stem + " (\(i))" + (ext.isEmpty ? "" : "." + ext); let u = base.appendingPathComponent(n); if !fm.fileExists(atPath:u.path) { return u }; i += 1 }
    }
    func paste() {
        guard let src = clipboard, valid(src), fm.fileExists(atPath:src.path) else { message = "Không có tệp để dán."; return }
        if folder.path == src.path || folder.path.hasPrefix(src.path + "/") { message = "Không thể dán thư mục vào chính nó."; return }
        let dest = unique(folder,src.lastPathComponent)
        perform { if moving { try fm.moveItem(at:src,to:dest); clipboard = nil } else { try fm.copyItem(at:src,to:dest) } }
    }
    func importFiles(_ urls: [URL]) {
        for url in urls {
            let granted = url.startAccessingSecurityScopedResource(); defer { if granted { url.stopAccessingSecurityScopedResource() } }
            do { try fm.copyItem(at:url,to:unique(folder,url.lastPathComponent)) } catch { message = error.localizedDescription }
        }; refresh()
    }
    func favorite(_ url: URL) { let key = relative(url); if favorites.contains(key) { favorites.remove(key) } else { favorites.insert(key) }; UserDefaults.standard.set(Array(favorites),forKey:"favorites") }
    func favoriteEntries() -> [Entry] { favorites.sorted().compactMap { entry(root.appendingPathComponent($0)) } }
    func stats() {
        var bytes: Int64 = 0; var files = 0
        if let items = fm.enumerator(at:root,includingPropertiesForKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]) {
            for case let u as URL in items { guard valid(u), let v = try? u.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey]), v.isSymbolicLink != true, v.isRegularFile == true else { continue }; bytes += Int64(v.fileSize ?? 0); files += 1 }
        }; total = bytes; count = files
    }
}
func sizeText(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount:bytes,countStyle:.file) }
struct HomeView: View {
    @StateObject private var store = Workspace()
    var body: some View {
        TabView {
            FilesView(store:store).tabItem { Label("Tập tin",systemImage:"folder") }
            FavoritesView(store:store).tabItem { Label("Yêu thích",systemImage:"star") }
            StorageView(store:store).tabItem { Label("Dung lượng",systemImage:"internaldrive") }
            NavigationStack { List { Section("Ứng dụng") { LabeledContent("Phiên bản",value:"1.1"); LabeledContent("Yêu cầu",value:"iOS 16+"); Text("Tệp được lưu cục bộ trong Workspace. Chia sẻ qua ứng dụng Tệp hoặc bảng chia sẻ iOS.") }; Section("Quyền riêng tư") { Label("Không gửi tập tin lên máy chủ",systemImage:"lock.shield"); Text("Không truy cập vùng dữ liệu riêng của ứng dụng khác.") } }.navigationTitle("Cài đặt") }.tabItem { Label("Cài đặt",systemImage:"gearshape") }
        }.tint(.blue).alert("SangFile Pro",isPresented:Binding(get:{store.message != nil},set:{if !$0 {store.message = nil}})) { Button("OK") {store.message = nil} } message: { Text(store.message ?? "") }
    }
}
struct FileRow: View {
    let item: Entry
    var body: some View { HStack(spacing:12) { Image(systemName:item.icon).font(.system(size:25)).foregroundColor(item.folder ? .blue : .secondary).frame(width:38); VStack(alignment:.leading,spacing:4) { Text(item.name).lineLimit(1).foregroundColor(.primary); Text(item.folder ? "Thư mục" : sizeText(item.bytes)).font(.caption).foregroundColor(.secondary) }; Spacer(); if item.folder { Image(systemName:"chevron.right").font(.caption).foregroundColor(.secondary) } }.padding(.vertical,5) }
}
struct FilesView: View {
    @ObservedObject var store: Workspace
    @State private var query = ""
    @State private var draft = ""
    @State private var promptTitle = ""
    @State private var importing = false
    @State private var naming = false
    @State private var newFolder = true
    @State private var renameItem: Entry? = nil
    @State private var deleting: Entry? = nil
    @State private var preview: Entry? = nil
    @State private var editing: Entry? = nil
    @State private var sharing: Entry? = nil
    @State private var sort = "Tên"
    @State private var archivePreview: Entry? = nil
    @State private var busy = false
    var visible: [Entry] { let e = store.entries.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }; switch sort { case "Dung lượng": return e.sorted {$0.bytes > $1.bytes}; case "Ngày": return e.sorted {($0.date ?? .distantPast) > ($1.date ?? .distantPast)}; default: return e } }
    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                HStack { Button { store.back() } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }.disabled(store.folder == store.root); VStack(alignment:.leading) { Text("WORKSPACE").font(.caption2.weight(.semibold)).foregroundColor(.secondary); Text("/" + store.relative(store.folder)).font(.subheadline).lineLimit(1) }; Spacer(); Text("\(store.entries.count) mục").font(.caption).foregroundColor(.secondary) }.padding(.horizontal,12)
                if busy { ProgressView("Đang xử lý tập tin…").padding() }
                fileList.disabled(busy)
            }.navigationTitle("SangFile Pro").searchable(text:$query,prompt:"Tìm trong thư mục").toolbar {
                ToolbarItem(placement:.navigationBarLeading) { Menu { Picker("Sắp xếp",selection:$sort) { ForEach(["Tên","Dung lượng","Ngày"],id:\.self) {Text($0)} }; Button("Về thư mục gốc") {store.go(store.root)}; Button("Làm mới") {store.refresh()} } label:{Image(systemName:"ellipsis.circle")} }
                ToolbarItem(placement:.navigationBarTrailing) { Menu { Button {importing = true} label:{Label("Nhập từ Tệp",systemImage:"square.and.arrow.down")}; Button {beginName(true)} label:{Label("Thư mục mới",systemImage:"folder.badge.plus")}; Button {beginName(false)} label:{Label("Tập tin mới",systemImage:"doc.badge.plus")}; if store.clipboard != nil {Button {store.paste()} label:{Label("Dán vào đây",systemImage:"doc.on.clipboard")}} } label:{Image(systemName:"plus.circle.fill").font(.title2)} }
            }.fileImporter(isPresented:$importing,allowedContentTypes:[.item],allowsMultipleSelection:true) { result in switch result { case .success(let urls): store.importFiles(urls); case .failure(let e): store.message = e.localizedDescription } }
            .alert(promptTitle,isPresented:$naming) { TextField("Tên",text:$draft); Button("Hủy",role:.cancel) {renameItem = nil}; Button("Lưu") { if let i = renameItem {store.rename(i,draft)} else {store.create(draft,isFolder:newFolder)}; renameItem = nil } }
            .confirmationDialog("Xóa \(deleting?.name ?? "tập tin")?",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting = nil}}),titleVisibility:.visible) {Button("Xóa vĩnh viễn",role:.destructive) {if let i = deleting {store.remove(i)}; deleting = nil}; Button("Hủy",role:.cancel) {deleting = nil} }
            .sheet(item:$preview) { QuickPreview(url:$0.url) }
            .sheet(item:$sharing) { ShareView(url:$0.url) }
            .sheet(item:$editing) { TextEditorView(item:$0,store:store) }
            .sheet(item:$archivePreview) { ArchiveBrowser(item:$0) }
        }.onAppear {store.refresh()}
    }
    private var fileList: some View {
        List {
                    if visible.isEmpty { VStack(spacing:10) { Image(systemName:"folder").font(.system(size:42)).foregroundColor(.secondary); Text(query.isEmpty ? "Thư mục trống" : "Không tìm thấy tệp").font(.headline); if query.isEmpty { Text("Nhập ZIP, IPA, PDF hoặc tài liệu từ ứng dụng Tệp.").font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center); Button { importing = true } label: { Label("Nhập tập tin",systemImage:"square.and.arrow.down") }.buttonStyle(.borderedProminent).tint(.blue); Button("Tạo thư mục mới") { beginName(true) }.buttonStyle(.borderless) } }.frame(maxWidth:.infinity).padding(.vertical,36).listRowSeparator(.hidden) }
                    ForEach(visible) { item in
                        Button { if item.folder { store.go(item.url); query = "" } else if isArchive(item) { archivePreview = item } else { preview = item } } label: { FileRow(item:item) }.buttonStyle(.plain).contextMenu {
                            if !item.folder { Button { preview = item } label: {Label("Xem trước",systemImage:"eye")}; if canEdit(item) {Button { editing = item } label:{Label("Chỉnh sửa văn bản",systemImage:"square.and.pencil")}}; Button {sharing = item} label:{Label("Chia sẻ",systemImage:"square.and.arrow.up")} }
                            archiveActions(item)
                            Button { store.favorite(item.url) } label: {Label(store.favorites.contains(store.relative(item.url)) ? "Bỏ yêu thích" : "Yêu thích",systemImage:"star")}
                            Button { store.clipboard = item.url; store.moving = false } label:{Label("Sao chép",systemImage:"doc.on.doc")}
                            Button { store.clipboard = item.url; store.moving = true } label:{Label("Di chuyển",systemImage:"folder")}
                            Button { renameItem = item; draft = item.name; promptTitle = "Đổi tên"; naming = true } label:{Label("Đổi tên",systemImage:"pencil")}
                            Button(role:.destructive) {deleting = item} label:{Label("Xóa",systemImage:"trash")}
                        }.swipeActions(edge:.trailing,allowsFullSwipe:false) { Button(role:.destructive) {deleting = item} label:{Label("Xóa",systemImage:"trash")} }
                    }
                }.listStyle(.plain).refreshable {store.refresh()}
    }
    func isArchive(_ item: Entry) -> Bool { !item.folder && ["zip","ipa"].contains(item.url.pathExtension.lowercased()) }
    @ViewBuilder private func archiveActions(_ item: Entry) -> some View {
        if isArchive(item) {
            Button { archivePreview = item } label: { Label("Xem nội dung ZIP / IPA",systemImage:"archivebox") }
            Button { runArchive(item,extract:true) } label: { Label("Giải nén vào thư mục mới",systemImage:"folder.badge.plus") }
        }
        Button { runArchive(item,extract:false) } label: { Label("Nén thành ZIP",systemImage:"archivebox") }
    }
    private func runArchive(_ item: Entry, extract: Bool) {
        guard !busy, store.valid(item.url), store.valid(store.folder) else { return }
        let source = item.url
        let name = extract ? source.deletingPathExtension().lastPathComponent + "-Extracted" : item.name + ".zip"
        let destination = store.unique(store.folder,name)
        busy = true
        let workspace = store
        DispatchQueue.global(qos:.userInitiated).async {
            let result: Result<Void, Error> = Result {
                if extract { try ArchiveTools.unpack(source,to:destination) }
                else { try ArchiveTools.pack(source,to:destination) }
            }
            DispatchQueue.main.async {
                busy = false
                workspace.refresh()
                switch result {
                case .success: workspace.message = (extract ? "Đã giải nén: " : "Đã nén: ") + destination.lastPathComponent
                case .failure(let error): workspace.message = "Không thể xử lý: " + error.localizedDescription
                }
            }
        }
    }
    func beginName(_ folder: Bool) {renameItem = nil; newFolder = folder; draft = folder ? "Thư mục mới" : "untitled.txt"; promptTitle = folder ? "Thư mục mới" : "Tập tin mới"; naming = true}
    func canEdit(_ item: Entry) -> Bool { ["txt","json","xml","plist","html","css","js","md","csv","log","yaml","yml","swift","mobileconfig"].contains(item.url.pathExtension.lowercased()) && item.bytes <= 2_000_000 }
}
struct FavoritesView: View {
    @ObservedObject var store: Workspace
    @State private var preview: Entry?
    var body: some View { NavigationStack { List { if store.favoriteEntries().isEmpty { Text("Nhấn giữ tập tin hoặc thư mục và chọn Yêu thích.").foregroundColor(.secondary) }; ForEach(store.favoriteEntries()) { item in Button { if item.folder {store.go(item.url); store.message = "Đã chọn thư mục. Mở tab Tập tin để xem."} else {preview = item} } label:{FileRow(item:item)}.buttonStyle(.plain).swipeActions {Button {store.favorite(item.url)} label:{Label("Bỏ yêu thích",systemImage:"star.slash")}.tint(.orange)} } }.navigationTitle("Yêu thích").sheet(item:$preview) {QuickPreview(url:$0.url)} } }
}
struct StorageView: View {
    @ObservedObject var store: Workspace
    var body: some View {NavigationStack {List { Section("Dung lượng Workspace") {VStack(alignment:.leading,spacing:12) {Image(systemName:"internaldrive.fill").font(.largeTitle).foregroundColor(.blue); Text(sizeText(store.total)).font(.system(size:36,weight:.bold)); Text("\(store.count) tập tin").foregroundColor(.secondary)}.padding(.vertical,15); Button("Quét lại") {store.stats()} }; Section("An toàn") {Text("Chỉ thống kê tệp trong Workspace. Không xóa cache của ứng dụng khác.")} }.navigationTitle("Dung lượng").onAppear {store.stats()} } }
}
struct TextEditorView: View {
    let item: Entry
    @ObservedObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var issue: String? = nil
    @State private var loaded = false
    var body: some View { NavigationStack { Group {if let issue = issue {Text(issue).padding()} else {TextEditor(text:$text).font(.system(.body,design:.monospaced)).autocorrectionDisabled().padding(8)} }.navigationTitle(item.name).navigationBarTitleDisplayMode(.inline).toolbar {ToolbarItem(placement:.cancellationAction){Button("Đóng"){dismiss()}}; ToolbarItem(placement:.confirmationAction){Button("Lưu"){save()}.disabled(!loaded)} } }.onAppear {do {let data = try Data(contentsOf:item.url); guard let s = String(data:data,encoding:.utf8) else {issue = "Chỉ hỗ trợ tệp văn bản UTF-8. PLIST nhị phân không được chỉnh sửa."; return}; text = s; loaded = true} catch {issue = error.localizedDescription}} }
    func save() {do {guard store.valid(item.url) else {return}; let data = Data(text.utf8); let ext = item.url.pathExtension.lowercased(); if ext == "json" { _ = try JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed) }; if ext == "plist" || ext == "mobileconfig" { _ = try PropertyListSerialization.propertyList(from:data,options:[],format:nil) }; try data.write(to:item.url,options:.atomic); store.refresh(); dismiss()} catch {store.message = "Không lưu được: " + error.localizedDescription} }
}
struct QuickPreview: UIViewControllerRepresentable {
    let url: URL
    func makeCoordinator() -> Coordinator {Coordinator(url)}
    func makeUIViewController(context: Context) -> QLPreviewController {let c = QLPreviewController(); c.dataSource = context.coordinator; return c}
    func updateUIViewController(_ uiViewController:QLPreviewController,context:Context) {}
    final class Coordinator: NSObject, QLPreviewControllerDataSource {let url:URL; init(_ u:URL){url=u}; func numberOfPreviewItems(in controller:QLPreviewController)->Int{1}; func previewController(_ controller:QLPreviewController,previewItemAt index:Int)->QLPreviewItem{url as NSURL} }
}
struct ShareView: UIViewControllerRepresentable {
    let url:URL
    func makeUIViewController(context:Context)->UIActivityViewController {UIActivityViewController(activityItems:[url],applicationActivities:nil)}
    func updateUIViewController(_ controller:UIActivityViewController,context:Context) {}
}


enum ArchiveProblem: LocalizedError {
    case invalidPath, tooLarge, damaged, unsupported
    var errorDescription: String? {
        switch self {
        case .invalidPath: return "Đường dẫn không an toàn hoặc mục trùng lặp."
        case .tooLarge: return "Vượt giới hạn 512 MB hoặc 5.000 mục của phiên bản này."
        case .damaged: return "Tệp nén bị lỗi hoặc không khớp mã kiểm tra."
        case .unsupported: return "Không hỗ trợ liên kết tượng trưng hoặc loại tệp đặc biệt."
        }
    }
}
enum ArchiveTools {
    static let limit: UInt64 = 512 * 1024 * 1024
    static let maxEntries = 5000
    static func safeParts(_ path: String) throws -> [String] {
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains("\0"), !path.contains(":") else { throw ArchiveProblem.invalidPath }
        let parts = path.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        var clean = parts
        if clean.last == "" { clean.removeLast() }
        guard !clean.isEmpty, clean.count <= 64, clean.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { throw ArchiveProblem.invalidPath }
        return clean
    }
    static func pack(_ source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey,.fileSizeKey]
        var count = 0
        var total: UInt64 = 0
        func check(_ u: URL) throws {
            let v = try u.resourceValues(forKeys:keys)
            guard v.isSymbolicLink != true, v.isDirectory == true || v.isRegularFile == true else { throw ArchiveProblem.unsupported }
            count += 1
            if v.isRegularFile == true { total += UInt64(max(0,v.fileSize ?? 0)) }
            guard count <= maxEntries, total <= limit else { throw ArchiveProblem.tooLarge }
        }
        try check(source)
        if let list = fm.enumerator(at:source,includingPropertiesForKeys:Array(keys)) {
            for case let u as URL in list { try check(u) }
        }
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".sangfile-\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at:temporary) }
        try fm.zipItem(at:source,to:temporary,shouldKeepParent:true,compressionMethod:.deflate)
        try fm.moveItem(at:temporary,to:destination)
    }
    static func unpack(_ source: URL,to destination: URL) throws {
        let fm = FileManager.default
        let archive = try Archive(url:source,accessMode:.read)
        let staging = destination.deletingLastPathComponent().appendingPathComponent(".sangfile-\(UUID().uuidString)",isDirectory:true)
        try fm.createDirectory(at:staging,withIntermediateDirectories:false)
        defer { try? fm.removeItem(at:staging) }
        var total: UInt64 = 0
        var count = 0
        var seen = Set<String>()
        for e in archive {
            count += 1
            guard count <= maxEntries, e.uncompressedSize <= limit - total else { throw ArchiveProblem.tooLarge }
            guard e.type != .symlink else { throw ArchiveProblem.unsupported }
            let parts = try safeParts(e.path)
            let key = parts.joined(separator:"/").precomposedStringWithCanonicalMapping.lowercased()
            guard seen.insert(key).inserted else { throw ArchiveProblem.invalidPath }
            let target = parts.reduce(staging) { $0.appendingPathComponent($1) }
            if e.type == .directory {
                try fm.createDirectory(at:target,withIntermediateDirectories:true)
                continue
            }
            try fm.createDirectory(at:target.deletingLastPathComponent(),withIntermediateDirectories:true)
            guard !fm.fileExists(atPath:target.path), fm.createFile(atPath:target.path,contents:nil) else { throw ArchiveProblem.invalidPath }
            let handle = try FileHandle(forWritingTo:target)
            defer { try? handle.close() }
            var written: UInt64 = 0
            let checksum = try archive.extract(e) { data in
                let n = UInt64(data.count)
                guard n <= limit - total, n <= e.uncompressedSize - written else { throw ArchiveProblem.tooLarge }
                try handle.write(contentsOf:data)
                total += n; written += n
            }
            guard written == e.uncompressedSize, checksum == e.checksum else { throw ArchiveProblem.damaged }
        }
        try fm.moveItem(at:staging,to:destination)
    }
    struct Listing {
        var paths: [String] = []
        var metadata: [String:String] = [:]
        var bytes: UInt64 = 0
    }
    static func inspect(_ url: URL) throws -> Listing {
        let archive = try Archive(url:url,accessMode:.read)
        var listing = Listing()
        for e in archive {
            guard listing.paths.count < maxEntries, e.uncompressedSize <= UInt64.max - listing.bytes else { throw ArchiveProblem.tooLarge }
            listing.paths.append(e.path)
            listing.bytes += e.uncompressedSize
            let parts = e.path.split(separator:"/")
            if listing.metadata.isEmpty && e.type == .file && parts.count == 3 && parts.first == "Payload" && parts[1].hasSuffix(".app") && parts.last == "Info.plist" && e.uncompressedSize <= 1024*1024 {
                var data = Data()
                let checksum = try archive.extract(e) { chunk in
                    guard chunk.count <= 1024*1024 - data.count else { throw ArchiveProblem.tooLarge }
                    data.append(chunk)
                }
                guard checksum == e.checksum else { throw ArchiveProblem.damaged }
                if let dict = try PropertyListSerialization.propertyList(from:data,options:[],format:nil) as? [String:Any] {
                    for (key,label) in [("CFBundleDisplayName","Tên ứng dụng"),("CFBundleName","Tên bundle"),("CFBundleIdentifier","Bundle ID"),("CFBundleShortVersionString","Phiên bản"),("CFBundleVersion","Build"),("MinimumOSVersion","iOS tối thiểu")] {
                        if let v = dict[key] { listing.metadata[label] = String(describing:v) }
                    }
                }
            }
        }
        return listing
    }
}
struct ArchiveBrowser: View {
    let item: Entry
    @Environment(\.dismiss) private var dismiss
    @State private var listing: ArchiveTools.Listing? = nil
    @State private var error: String? = nil
    @State private var search = ""
    var body: some View {
        NavigationStack {
            Group {
                if let result = listing {
                    List {
                        Section("Thông tin") {
                            LabeledContent("Số mục",value:String(result.paths.count))
                            LabeledContent("Dung lượng nén",value:sizeText(item.bytes))
                            LabeledContent("Dung lượng gốc",value:sizeText(Int64(clamping:result.bytes)))
                            ForEach(result.metadata.keys.sorted(),id:\.self) { key in
                                LabeledContent(key,value:result.metadata[key] ?? "")
                            }
                        }
                        Section("Nội dung") {
                            ForEach(Array(result.paths.enumerated()).filter { search.isEmpty || $0.element.localizedCaseInsensitiveContains(search) },id:\.offset) { row in
                                Text(row.element).font(.system(.footnote,design:.monospaced)).textSelection(.enabled)
                            }
                        }
                    }.searchable(text:$search,prompt:"Tìm trong gói")
                } else if let error = error {
                    Text(error).padding()
                } else {
                    ProgressView("Đang đọc nội dung…")
                }
            }.navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng") { dismiss() } } }
        }.onAppear {
            guard listing == nil, error == nil else { return }
            DispatchQueue.global(qos:.userInitiated).async {
                let result = Result { try ArchiveTools.inspect(item.url) }
                DispatchQueue.main.async {
                    switch result { case .success(let value): listing = value; case .failure(let issue): error = issue.localizedDescription }
                }
            }
        }
    }
}
