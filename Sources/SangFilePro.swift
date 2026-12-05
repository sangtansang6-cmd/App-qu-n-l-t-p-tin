import SwiftUI
import UniformTypeIdentifiers
import QuickLook
import UIKit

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
            NavigationStack { List { Section("Ứng dụng") { LabeledContent("Phiên bản",value:"1.0"); LabeledContent("Yêu cầu",value:"iOS 16+"); Text("Tệp được lưu cục bộ trong Workspace. Chia sẻ qua ứng dụng Tệp hoặc bảng chia sẻ iOS.") }; Section("Quyền riêng tư") { Label("Không gửi tập tin lên máy chủ",systemImage:"lock.shield"); Text("Không truy cập vùng dữ liệu riêng của ứng dụng khác.") } }.navigationTitle("Cài đặt") }.tabItem { Label("Cài đặt",systemImage:"gearshape") }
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
    var visible: [Entry] { let e = store.entries.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }; switch sort { case "Dung lượng": return e.sorted {$0.bytes > $1.bytes}; case "Ngày": return e.sorted {($0.date ?? .distantPast) > ($1.date ?? .distantPast)}; default: return e } }
    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                HStack { Button { store.back() } label: { Image(systemName:"chevron.left").frame(width:44,height:44) }.disabled(store.folder == store.root); VStack(alignment:.leading) { Text("WORKSPACE").font(.caption2.weight(.semibold)).foregroundColor(.secondary); Text("/" + store.relative(store.folder)).font(.subheadline).lineLimit(1) }; Spacer(); Text("\(store.entries.count) mục").font(.caption).foregroundColor(.secondary) }.padding(.horizontal,12)
                fileList
            }.navigationTitle("SangFile Pro").searchable(text:$query,prompt:"Tìm trong thư mục").toolbar {
                ToolbarItem(placement:.navigationBarLeading) { Menu { Picker("Sắp xếp",selection:$sort) { ForEach(["Tên","Dung lượng","Ngày"],id:\.self) {Text($0)} }; Button("Về thư mục gốc") {store.go(store.root)}; Button("Làm mới") {store.refresh()} } label:{Image(systemName:"ellipsis.circle")} }
                ToolbarItem(placement:.navigationBarTrailing) { Menu { Button {importing = true} label:{Label("Nhập từ Tệp",systemImage:"square.and.arrow.down")}; Button {beginName(true)} label:{Label("Thư mục mới",systemImage:"folder.badge.plus")}; Button {beginName(false)} label:{Label("Tập tin mới",systemImage:"doc.badge.plus")}; if store.clipboard != nil {Button {store.paste()} label:{Label("Dán vào đây",systemImage:"doc.on.clipboard")}} } label:{Image(systemName:"plus.circle.fill").font(.title2)} }
            }.fileImporter(isPresented:$importing,allowedContentTypes:[.item],allowsMultipleSelection:true) { result in switch result { case .success(let urls): store.importFiles(urls); case .failure(let e): store.message = e.localizedDescription } }
            .alert(promptTitle,isPresented:$naming) { TextField("Tên",text:$draft); Button("Hủy",role:.cancel) {renameItem = nil}; Button("Lưu") { if let i = renameItem {store.rename(i,draft)} else {store.create(draft,isFolder:newFolder)}; renameItem = nil } }
            .confirmationDialog("Xóa \(deleting?.name ?? "tập tin")?",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting = nil}}),titleVisibility:.visible) {Button("Xóa vĩnh viễn",role:.destructive) {if let i = deleting {store.remove(i)}; deleting = nil}; Button("Hủy",role:.cancel) {deleting = nil} }
            .sheet(item:$preview) { QuickPreview(url:$0.url) }
            .sheet(item:$sharing) { ShareView(url:$0.url) }
            .sheet(item:$editing) { TextEditorView(item:$0,store:store) }
        }.onAppear {store.refresh()}
    }
    private var fileList: some View {
        List {
                    if visible.isEmpty { VStack(spacing:10) { Image(systemName:"folder").font(.system(size:42)).foregroundColor(.secondary); Text(query.isEmpty ? "Thư mục trống" : "Không tìm thấy tệp").font(.headline); if query.isEmpty { Button("Nhập tập tin") { importing = true } } }.frame(maxWidth:.infinity).padding(.vertical,36).listRowSeparator(.hidden) }
                    ForEach(visible) { item in
                        Button { if item.folder { store.go(item.url); query = "" } else { preview = item } } label: { FileRow(item:item) }.buttonStyle(.plain).contextMenu {
                            if !item.folder { Button { preview = item } label: {Label("Xem trước",systemImage:"eye")}; if canEdit(item) {Button { editing = item } label:{Label("Chỉnh sửa văn bản",systemImage:"square.and.pencil")}}; Button {sharing = item} label:{Label("Chia sẻ",systemImage:"square.and.arrow.up")} }
                            Button { store.favorite(item.url) } label: {Label(store.favorites.contains(store.relative(item.url)) ? "Bỏ yêu thích" : "Yêu thích",systemImage:"star")}
                            Button { store.clipboard = item.url; store.moving = false } label:{Label("Sao chép",systemImage:"doc.on.doc")}
                            Button { store.clipboard = item.url; store.moving = true } label:{Label("Di chuyển",systemImage:"folder")}
                            Button { renameItem = item; draft = item.name; promptTitle = "Đổi tên"; naming = true } label:{Label("Đổi tên",systemImage:"pencil")}
                            Button(role:.destructive) {deleting = item} label:{Label("Xóa",systemImage:"trash")}
                        }.swipeActions(edge:.trailing,allowsFullSwipe:false) { Button(role:.destructive) {deleting = item} label:{Label("Xóa",systemImage:"trash")} }
                    }
                }.listStyle(.plain).refreshable {store.refresh()}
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
