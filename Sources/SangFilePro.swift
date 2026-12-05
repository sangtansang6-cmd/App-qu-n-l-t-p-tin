import SwiftUI
import UniformTypeIdentifiers
import QuickLook
import UIKit
import ZIPFoundation
import CoreFoundation
import CryptoKit
import Foundation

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
        case "zip","ipa","sangfile": return "archivebox"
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
    @Published var batch: [Entry] = []
    @Published var batchMoving = false
    @Published var recentPaths: [String] = UserDefaults.standard.stringArray(forKey:"SangFile.Recent.v2") ?? []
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
    func remove(_ item: Entry) { guard valid(item.url), item.url != root else { return }; perform { try RecoveryStore(root:root).trash(item.url) } }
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
    @StateObject private var downloads = DownloadManager()
    @State private var openedPackage:Entry?
    @State private var openingPackage = false
    @AppStorage("SangFile.Theme.v2") private var theme = "Hệ thống"
    @AppStorage("SangFile.Accent.v2") private var accent = "Vàng"
    var body: some View {
        TabView {
            FilesView(store:store,downloads:downloads).tabItem { Label("Tập tin",systemImage:"folder") }
            FavoritesView(store:store).tabItem { Label("Yêu thích",systemImage:"star") }
            StorageView(store:store).tabItem { Label("Dung lượng",systemImage:"internaldrive") }
            RecoveryView(store:store).tabItem { Label("Khôi phục",systemImage:"clock.arrow.circlepath") }
            NavigationStack { DragonSettingsView(store:store,downloads:downloads,theme:$theme,accent:$accent) }.tabItem { Label("Cài đặt",systemImage:"gearshape") }
        }.onOpenURL { url in importOpenedPackage(url) }.sheet(item:$openedPackage,onDismiss:{store.refresh()}) { PackagePreviewView(item:$0,root:store.root) }.onAppear { downloads.configure(root:store.root,onSaved:{store.refresh()}) }.preferredColorScheme(theme == "Sáng" ? .light : theme == "Tối" ? .dark : nil).tint(DragonPalette.accent(accent)).alert("SangFile Pro",isPresented:Binding(get:{store.message != nil},set:{if !$0 {store.message = nil}})) { Button("OK") {store.message = nil} } message: { Text(store.message ?? "") }
    }
    private func importOpenedPackage(_ url:URL) {
        guard url.isFileURL,url.pathExtension.lowercased() == "sangfile",!openingPackage else { return }
        openingPackage = true
        let root = store.root
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { () -> URL in
                if WorkbenchFiles.within(url,root) { return url }
                return try WorkbenchFiles.importItem(url,into:root,root:root)
            }
            DispatchQueue.main.async {
                openingPackage = false; store.refresh()
                switch result {
                case .success(let local): openedPackage = store.entry(local)
                case .failure(let error): store.message = error.localizedDescription
                }
            }
        }
    }
}
struct FileRow: View {
    let item: Entry
    var body: some View { HStack(spacing:12) { DragonFileGlyph(item:item,size:38); VStack(alignment:.leading,spacing:4) { Text(item.name).lineLimit(1).foregroundColor(.primary); Text(item.folder ? "Thư mục" : sizeText(item.bytes)).font(.caption).foregroundColor(.secondary) }; Spacer(); if item.folder { Image(systemName:"chevron.right").font(.caption).foregroundColor(.secondary) } }.padding(.vertical,5) }
}
struct FilesView: View {
    @ObservedObject var store: Workspace
    @ObservedObject var downloads: DownloadManager
    @State private var showDownloads = false
    @State private var showSources = false
    @State private var showAppStorage = false
    @State private var showAppExplorer = false
    @State private var showSmartLibrary = false
    @State private var showDocumentStudio = false
    @State private var showCleaner = false
    @State private var showPackages = false
    @AppStorage("SangFile.Grid.v2") private var gridMode = false
    @AppStorage("SangFile.Compact.v2") private var compact = false
    @AppStorage("SangFile.Tools.v2") private var showTools = true
    @State private var selecting = false
    @State private var selection: Set<URL> = []
    @State private var confirmBatchTrash = false
    @State private var showSearch = false
    @State private var showDashboard = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var tabs: [URL] = []
    @State private var activeTab = 0
    @State private var category: FileCategory = .all
    @State private var query = ""
    @State private var draft = ""
    @State private var promptTitle = ""
    @State private var importing = false
    @State private var importFolders = false
    @State private var information: Entry? = nil
    @State private var externalReplacement: Entry? = nil
    @AppStorage("SangFile.ShowHidden.v2") private var showHidden = true
    @State private var naming = false
    @State private var newFolder = true
    @State private var renameItem: Entry? = nil
    @State private var deleting: Entry? = nil
    @State private var preview: Entry? = nil
    @State private var editing: Entry? = nil
    @State private var hexEditing: Entry?
    @State private var plistEditing: Entry? = nil
    @State private var sharing: Entry? = nil
    @State private var sort = "Tên"
    @State private var archivePreview: Entry? = nil
    @State private var sangfilePreview: Entry? = nil
    @State private var busy = false
    var visible: [Entry] { let e = store.entries.filter { (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) && category.matches($0) && (showHidden || !$0.name.hasPrefix(".")) }; switch sort { case "Dung lượng": return e.sorted {$0.bytes > $1.bytes}; case "Ngày": return e.sorted {($0.date ?? .distantPast) > ($1.date ?? .distantPast)}; default: return e } }
    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                if store.folder == store.root && !compact && !selecting && query.isEmpty && !dynamicTypeSize.isAccessibilitySize {
                    Button { showDashboard = true } label:{ DragonHero(subtitle:"DRAGON SIGNATURE",value:"Kho dữ liệu",detail:"\(store.entries.count) mục tại thư mục gốc") }.buttonStyle(.plain).accessibilityHint("Mở tổng quan Workspace").padding(.horizontal,12).padding(.top,6).padding(.bottom,4)
                }
                breadcrumbBar
                if !selecting && store.folder == store.root {
                    Button {showAppExplorer = true} label:{HStack {Label("Dữ liệu ứng dụng",systemImage:"folder.badge.gearshape");Spacer();Image(systemName:"chevron.right")}.font(.subheadline.weight(.medium)).padding(.horizontal,14).frame(minHeight:44)}.buttonStyle(.plain).foregroundColor(.accentColor).disabled(busy)
                }
                premiumControls
                if showTools && !selecting { quickTools }
                if busy { ProgressView("Đang xử lý tập tin…").padding() }
                if selecting { batchBar }
                Group { if gridMode && !visible.isEmpty { fileGrid } else { fileList } }.disabled(busy)
            }.navigationTitle("SangFile Pro").navigationBarTitleDisplayMode(.inline).searchable(text:$query,prompt:"Tìm trong thư mục").toolbar {
                ToolbarItem(placement:.navigationBarLeading) { Menu { Toggle("Giao diện thu gọn",isOn:$compact); Toggle("Thanh công cụ nhanh",isOn:$showTools); Button {showPackages = true} label:{Label("SangFile Package Manager",systemImage:"archivebox")}; Button {showCleaner = true} label:{Label("Dọn dẹp Workspace",systemImage:"sparkles")}; Button {showAppExplorer = true} label:{Label("Dữ liệu ứng dụng",systemImage:"folder.badge.gearshape")}; Button {showSmartLibrary = true} label:{Label("Smart Library",systemImage:"magnifyingglass.circle")}; Button {showDocumentStudio = true} label:{Label("Document Studio",systemImage:"doc.text.magnifyingglass")}; Button {showAppStorage = true} label:{Label("Ứng dụng & bộ nhớ",systemImage:"square.grid.2x2")}; Button {showSources = true} label:{Label("Nguồn thư mục",systemImage:"externaldrive")}; Toggle("Hiện tập tin ẩn",isOn:$showHidden); Button {showDashboard = true} label:{Label("Tổng quan Workspace",systemImage:"square.grid.2x2")}; Button {showSearch = true} label:{Label("Tìm toàn Workspace",systemImage:"magnifyingglass")}; Picker("Sắp xếp",selection:$sort) { ForEach(["Tên","Dung lượng","Ngày"],id:\.self) {Text($0)} }; Button("Về thư mục gốc") {store.go(store.root)}; Button("Làm mới") {store.refresh()} } label:{Image(systemName:"ellipsis.circle")} }
                ToolbarItem(placement:.navigationBarTrailing) { Menu { Button {showDownloads = true} label:{Label("Tải từ HTTPS",systemImage:"arrow.down.circle")}; Button {importFolders = false; importing = true} label:{Label("Nhập tập tin",systemImage:"square.and.arrow.down")}; Button {importFolders = true; importing = true} label:{Label("Nhập thư mục dữ liệu",systemImage:"folder.badge.plus")}; Button {beginName(true)} label:{Label("Thư mục mới",systemImage:"folder.badge.plus")}; Button {beginName(false)} label:{Label("Tập tin mới",systemImage:"doc.badge.plus")}; if !store.batch.isEmpty {Button {store.pasteBatch()} label:{Label("Dán nhóm tập tin",systemImage:"doc.on.clipboard")}}; if store.clipboard != nil {Button {store.paste()} label:{Label("Dán vào đây",systemImage:"doc.on.clipboard")}} } label:{Image(systemName:"plus.circle.fill").font(.title2)} }
            }.fileImporter(isPresented:$importing,allowedContentTypes:importFolders ? [.folder] : [.item],allowsMultipleSelection:true) { result in switch result { case .success(let urls): importWorkbench(urls); case .failure(let e): store.message = e.localizedDescription } }
            .alert(promptTitle,isPresented:$naming) { TextField("Tên",text:$draft); Button("Hủy",role:.cancel) {renameItem = nil}; Button("Lưu") { if let i = renameItem {store.rename(i,draft)} else {store.create(draft,isFolder:newFolder)}; renameItem = nil } }
            .confirmationDialog("Xóa \(deleting?.name ?? "tập tin")?",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting = nil}}),titleVisibility:.visible) {Button("Chuyển vào thùng rác",role:.destructive) {if let i = deleting {store.remove(i)}; deleting = nil}; Button("Hủy",role:.cancel) {deleting = nil} }
            .alert("Chuyển các mục đã chọn vào thùng rác?",isPresented:$confirmBatchTrash) { Button("Chuyển vào thùng rác",role:.destructive) { store.trashBatch(selectedEntries); selection = []; selecting = false }; Button("Hủy",role:.cancel) {} }
            .sheet(isPresented:$showSearch) { WorkspaceSearchView(root:store.root,showHidden:showHidden,onOpen:{item in showSearch = false; DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { openItem(item) }}) }
            .sheet(isPresented:$showDashboard) { WorkspaceDashboard(store:store,onOpen:{item in showDashboard = false; DispatchQueue.main.asyncAfter(deadline:.now()+0.35) { openItem(item) }}) }
            .sheet(isPresented:$showPackages) { DataPackageView(store:store) }
            .sheet(isPresented:$showCleaner) { NavigationStack { SmartCleanerView(store:store).toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng") { showCleaner = false } } } } }
            .sheet(isPresented:$showDocumentStudio) { NavigationStack { DocumentStudioView(store:store).toolbar { ToolbarItem(placement:.confirmationAction) {Button("Đóng"){showDocumentStudio = false}} } } }
            .sheet(isPresented:$showSmartLibrary) { NavigationStack { SmartLibraryView(store:store).toolbar { ToolbarItem(placement:.confirmationAction) {Button("Đóng"){showSmartLibrary = false}} } } }
            .sheet(isPresented:$showAppExplorer) { NavigationStack { AppDataExplorerView(store:store).toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng"){showAppExplorer = false} } } } }
            .sheet(isPresented:$showAppStorage) { NavigationStack { AppStorageManagerView(store:store).toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng") { showAppStorage = false } } } } }
            .sheet(isPresented:$showSources) { ConnectedFoldersView(store:store) }
            .sheet(isPresented:$showDownloads) { NavigationStack { DownloadCenter(manager:downloads).toolbar { ToolbarItem(placement:.cancellationAction) { Button("Đóng") { showDownloads = false } } } } }
            .sheet(item:$externalReplacement,onDismiss:{store.refresh()}) { SharedFileReplaceView(item:$0,root:store.root) }
            .sheet(item:$information,onDismiss:{store.refresh()}) { FileDetailsView(item:$0,root:store.root) }
            .sheet(item:$preview) { QuickPreview(url:$0.url) }
            .sheet(item:$sharing) { ShareView(url:$0.url) }
            .sheet(item:$editing) { AdvancedTextEditor(item:$0,store:store) }
            .sheet(item: $hexEditing, onDismiss: { store.refresh() }) { item in
                HexEditorView(url: item.url, workspaceURL: store.root)
            }
            .sheet(item:$plistEditing) { PlistEditorPro(item:$0,store:store) }
            .sheet(item:$sangfilePreview,onDismiss:{store.refresh()}) { PackagePreviewView(item:$0,root:store.root) }
            .sheet(item:$archivePreview) { ArchiveBrowser(item:$0) }
        }.onAppear {store.refresh(); if tabs.isEmpty {tabs = [store.folder]} }.onChange(of:store.folder) { folder in
            if tabs.indices.contains(activeTab) { tabs[activeTab] = folder }; selection = []; selecting = false; category = .all
        }
    }
    private var fileList: some View {
        List {
                    if visible.isEmpty { VStack(spacing:10) { Image(systemName:"folder").font(.system(size:42)).foregroundColor(.secondary); Text(query.isEmpty && category == .all ? "Thư mục trống" : "Không tìm thấy tệp").font(.headline); if query.isEmpty { Text("Nhập ZIP, IPA, PDF hoặc tài liệu từ ứng dụng Tệp.").font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center); Button { importFolders = false; importing = true } label: { Label("Nhập tập tin",systemImage:"square.and.arrow.down") }.buttonStyle(.borderedProminent); Button("Tạo thư mục mới") { beginName(true) }.buttonStyle(.borderless) } }.frame(maxWidth:.infinity).padding(.vertical,36).listRowSeparator(.hidden) }
                    ForEach(visible) { item in
                        Button { openItem(item) } label: { HStack { if selecting { Image(systemName:selection.contains(item.url) ? "checkmark.circle.fill" : "circle").foregroundColor(.accentColor) }; FileRow(item:item) }.padding(.vertical,compact ? -4 : 2) }.buttonStyle(.plain)
                            .contextMenu { if !selecting { itemMenu(item) } }
                            .swipeActions(edge:.trailing,allowsFullSwipe:false) { if !selecting { Button(role:.destructive) {deleting = item} label:{Label("Xóa",systemImage:"trash")} } }
                    }
                }.listStyle(.plain).refreshable {store.refresh()}
    }
    private var selectedEntries: [Entry] { visible.filter { selection.contains($0.url) } }
    private func openItem(_ item: Entry) {
        guard store.valid(item.url), store.entry(item.url) != nil else { store.message = "Tập tin không còn tồn tại."; return }
        if selecting {
            if selection.contains(item.url) { selection.remove(item.url) }
            else if selection.count < 100 { selection.insert(item.url) }
            else { store.message = "Chọn tối đa 100 mục." }
            return
        }
        if item.folder { store.go(item.url); query = "" }
        else { store.remember(item.url); if item.url.pathExtension.lowercased() == "sangfile" { sangfilePreview = item } else if isArchive(item) { archivePreview = item } else { preview = item } }
    }
    @ViewBuilder private func itemMenu(_ item: Entry) -> some View {
        Button { information = item } label: { Label("Thông tin & thao tác",systemImage:"info.circle") }
        if !item.folder && SharedReplacement.supports(item.url) { Button { externalReplacement = item } label: { Label("Thay thế tài liệu an toàn",systemImage:"doc.badge.arrow.up") } }
if !item.folder { Button { preview = item } label: {Label("Xem trước",systemImage:"eye")}; if canEdit(item) {Button { editing = item } label:{Label("Chỉnh sửa văn bản",systemImage:"square.and.pencil")}}; Button {sharing = item} label:{Label("Chia sẻ",systemImage:"square.and.arrow.up")} }
                            if !item.folder && ["plist","mobileconfig"].contains(item.url.pathExtension.lowercased()) && item.bytes <= 2_000_000 { Button { plistEditing = item } label: { Label("Chỉnh sửa PLIST dạng cây",systemImage:"list.bullet.indent") } }
                            if !item.folder {
                                Button { hexEditing = item } label: {
                                    Label("Chỉnh sửa HEX và phân tích", systemImage: "number")
                                }
                            }
                            archiveActions(item)
                            Button { store.favorite(item.url) } label: {Label(store.favorites.contains(store.relative(item.url)) ? "Bỏ yêu thích" : "Yêu thích",systemImage:"star")}
                            Button { store.clipboard = item.url; store.moving = false } label:{Label("Sao chép",systemImage:"doc.on.doc")}
                            Button { store.clipboard = item.url; store.moving = true } label:{Label("Di chuyển",systemImage:"folder")}
                            Button { renameItem = item; draft = item.name; promptTitle = "Đổi tên"; naming = true } label:{Label("Đổi tên",systemImage:"pencil")}
                            Button(role:.destructive) {deleting = item} label:{Label("Xóa",systemImage:"trash")}
    }
    private var breadcrumbBar: some View {
        HStack(spacing:8) {
            Button { store.back() } label: { Image(systemName:"chevron.left").frame(width:40,height:44) }.disabled(store.folder == store.root).accessibilityLabel("Thư mục cha")
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:5) {
                    Button { store.go(store.root); query = "" } label: { HStack(spacing:6) { DragonSeal().frame(width:23,height:23); Text("Workspace").font(.caption.weight(.semibold)) } }
                    let components = store.relative(store.folder).split(separator:"/").map(String.init)
                    ForEach(components.indices,id:\.self) { i in
                        Image(systemName:"chevron.right").font(.caption2).foregroundColor(.secondary)
                        Button(components[i]) {
                            let destination = components.prefix(i+1).reduce(store.root) { $0.appendingPathComponent($1,isDirectory:true) }
                            store.go(destination); query = ""
                        }.font(.caption).lineLimit(1)
                    }
                }.padding(.vertical,12)
            }
            Text("\(visible.count) mục").font(.caption2).foregroundColor(.secondary).monospacedDigit()
        }.padding(.horizontal,10).background(Color(uiColor:.secondarySystemBackground))
    }
    private var quickTools: some View {
        ScrollView(.horizontal,showsIndicators:false) {
            HStack(spacing:12) {
                tool("Bộ nhớ",icon:"internaldrive") { showAppStorage = true }
                tool("Nguồn",icon:"externaldrive") { showSources = true }
                tool("Nhập",icon:"square.and.arrow.down") { importFolders = false; importing = true }
                tool("SangFile",icon:"archivebox") { showPackages = true }
                tool("Dọn dẹp",icon:"sparkles") { showCleaner = true }
                tool("Tải",icon:"arrow.down.circle") { showDownloads = true }
            }.padding(.horizontal,12).padding(.vertical,7)
        }.disabled(busy)
    }
    private func tool(_ title:String,icon:String,action:@escaping ()->Void) -> some View {
        Button(action:action) {
            VStack(spacing:5) {
                Image(systemName:icon).font(.system(size:19,weight:.semibold))
                Text(title).font(.caption2.weight(.medium))
            }.frame(width:68,height:52).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:13)).overlay(RoundedRectangle(cornerRadius:13).strokeBorder(Color.accentColor.opacity(0.15),lineWidth:1))
        }.buttonStyle(.plain).foregroundColor(.accentColor).accessibilityLabel(title)
    }
    private var premiumControls: some View {
        VStack(spacing:10) {
            HStack(spacing:10) {
                Button { showDashboard = true } label: { Label("Tổng quan",systemImage:"square.grid.2x2") }.buttonStyle(.bordered)
                Button { showSearch = true } label: { Image(systemName:"magnifyingglass").frame(minWidth:26,minHeight:26) }.buttonStyle(.bordered).accessibilityLabel("Tìm toàn Workspace")
                Spacer(minLength:0)
                Button { gridMode.toggle() } label: { Image(systemName:gridMode ? "list.bullet" : "square.grid.2x2").frame(minWidth:26,minHeight:26) }.buttonStyle(.bordered).accessibilityLabel(gridMode ? "Danh sách" : "Lưới")
                Button(selecting ? "Xong" : "Chọn") { selecting.toggle(); selection = [] }.buttonStyle(.bordered)
            }.font(.subheadline)
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(tabs.indices,id:\.self) { i in
                        Button { switchTab(i) } label: {
                            Text(tabs[i] == store.root ? "Workspace" : tabs[i].lastPathComponent).font(.caption.weight(.medium)).lineLimit(1)
                                .padding(.horizontal,12).padding(.vertical,10)
                                .background(i == activeTab ? Color.accentColor.opacity(0.17) : Color.secondary.opacity(0.10),in:Capsule())
                        }.buttonStyle(.plain).contextMenu { if tabs.count > 1 { Button("Đóng tab") { closeTab(i) } } }
                    }
                    Button { if tabs.count < 6 { tabs.append(store.folder); activeTab = tabs.count-1 } else { store.message = "Tối đa 6 tab." } } label: { Image(systemName:"plus.circle").frame(width:40,height:40) }.accessibilityLabel("Mở tab mới")
                }
            }
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:8) {
                    ForEach(FileCategory.allCases) { kind in
                        Button { category = kind; selection = [] } label: {
                            Text(kind.rawValue).font(.caption).padding(.horizontal,12).padding(.vertical,8)
                                .background(kind == category ? Color.blue.opacity(0.17) : Color.secondary.opacity(0.08),in:Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            }
            if !store.batch.isEmpty { Button { store.pasteBatch() } label: { Label("Dán \(store.batch.count) mục vào đây",systemImage:"doc.on.clipboard") }.buttonStyle(.borderedProminent) }
        }.padding(compact ? 6 : 12).disabled(busy)
    }
    private func switchTab(_ i: Int) {
        guard tabs.indices.contains(i) else { return }
        activeTab = i
        if store.entry(tabs[i])?.folder == true { store.go(tabs[i]) }
        else { tabs[i] = store.root; store.go(store.root) }
        selection = []; selecting = false; query = ""; category = .all
    }
    private func closeTab(_ i: Int) {
        guard tabs.count > 1, tabs.indices.contains(i) else { return }
        let next = i == activeTab ? max(0,i-1) : (i < activeTab ? activeTab-1 : activeTab)
        tabs.remove(at:i); switchTab(min(next,tabs.count-1))
    }
    private var batchBar: some View {
        VStack(spacing:8) {
            HStack {
                Text("\(selectedEntries.count) đã chọn").font(.subheadline.weight(.semibold))
                Spacer()
                Button("Chọn tất cả") { selection = Set(visible.prefix(100).map(\.url)) }
            }
            HStack {
                Button { queueBatch(move:false) } label: { Label("Chép",systemImage:"doc.on.doc") }
                Button { queueBatch(move:true) } label: { Label("Chuyển",systemImage:"folder") }
                Button(role:.destructive) { confirmBatchTrash = true } label: { Label("Xóa",systemImage:"trash") }
            }.buttonStyle(.bordered).disabled(selectedEntries.isEmpty)
        }.padding(.horizontal,12).padding(.bottom,8)
    }
    private func importWorkbench(_ urls: [URL]) {
        guard !busy, store.valid(store.folder) else { return }
        busy = true
        let destination = store.folder, root = store.root
        DispatchQueue.global(qos:.userInitiated).async {
            var success = 0
            var errors: [String] = []
            for url in urls {
                do { _ = try WorkbenchFiles.importItem(url, into:destination,root:root); success += 1 }
                catch { errors.append(error.localizedDescription) }
            }
            DispatchQueue.main.async {
                busy = false; store.refresh()
                store.message = "Đã nhập \(success)/\(urls.count) mục." + (errors.isEmpty ? "" : "\n" + errors.prefix(3).joined(separator:"\n"))
            }
        }
    }
    private func queueBatch(move: Bool) {
        store.batch = selectedEntries; store.batchMoving = move; selection = []; selecting = false
        store.message = "Mở thư mục đích rồi nhấn Dán nhóm tập tin."
    }
    private var fileGrid: some View {
        ScrollView {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:105),spacing:10)],spacing:10) {
                ForEach(visible) { item in
                    Button { openItem(item) } label: {
                        VStack(spacing:8) {
                            HStack { Spacer(); if selecting { Image(systemName:selection.contains(item.url) ? "checkmark.circle.fill" : "circle").foregroundColor(.accentColor) } }
                            DragonFileGlyph(item:item,size:48)
                            Text(item.name).font(.caption.weight(.medium)).lineLimit(2).multilineTextAlignment(.center).foregroundColor(.primary)
                            Text(item.folder ? "Thư mục" : sizeText(item.bytes)).font(.caption2).foregroundColor(.secondary)
                            Spacer(minLength:0)
                        }.padding(10).frame(maxWidth:.infinity,minHeight:132).background(Color(uiColor:.secondarySystemGroupedBackground),in:RoundedRectangle(cornerRadius:16))
                    }.buttonStyle(.plain).contextMenu { if !selecting { itemMenu(item) } }
                }
            }.padding(12)
        }.refreshable { store.refresh() }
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
    var body: some View { NavigationStack { StorageOptimizerView(store:store) } }
}
struct TextEditorView: View {
    let item: Entry
    @ObservedObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var issue: String? = nil
    @State private var loaded = false
    @State private var original:Data?
    var body: some View { NavigationStack { Group {if let issue = issue {Text(issue).padding()} else {TextEditor(text:$text).font(.system(.body,design:.monospaced)).autocorrectionDisabled().padding(8)} }.navigationTitle(item.name).navigationBarTitleDisplayMode(.inline).toolbar {ToolbarItem(placement:.cancellationAction){Button("Đóng"){dismiss()}}; ToolbarItem(placement:.confirmationAction){Button("Lưu"){save()}.disabled(!loaded)} } }.task { if loaded {return}; let url = item.url,root = store.root; do { let data = try await Task.detached(priority:.userInitiated) { guard WorkbenchFiles.within(url,root) else {throw WorkbenchError.outside};return try WorkbenchFiles.readBounded(url,limit:2_000_000) }.value; guard !Task.isCancelled else{return}; guard let s = String(data:data,encoding:.utf8) else {issue = "Chỉ hỗ trợ văn bản UTF-8.";return};original = data;text = s;loaded = true } catch {issue = error.localizedDescription} } }
    func save() {do {guard store.valid(item.url) else {return}; let data = Data(text.utf8); let ext = item.url.pathExtension.lowercased(); if ext == "json" { _ = try JSONSerialization.jsonObject(with:data,options:.fragmentsAllowed) }; if ext == "plist" || ext == "mobileconfig" { _ = try PropertyListSerialization.propertyList(from:data,options:[],format:nil) }; if ext == "xml" { let parser = XMLParser(data:data); parser.shouldResolveExternalEntities = false; guard parser.parse() else { throw parser.parserError ?? PlistIssue.invalid } }; try BackupWrite.save(data,to:item.url,store:store,original:original); store.refresh(); dismiss()} catch {store.message = "Không lưu được: " + error.localizedDescription} }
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
        guard try WorkbenchFiles.kind(source) == .typeRegular || WorkbenchFiles.kind(source) == .typeDirectory else {throw ArchiveProblem.unsupported}
        guard !WorkbenchFiles.within(destination,source), !fm.fileExists(atPath:destination.path) else {throw ArchiveProblem.invalidPath}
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
        try WorkbenchFiles.requireSpace(destination.deletingLastPathComponent(),bytes:Int64(total)+1_048_576)
        let temporary = destination.deletingLastPathComponent().appendingPathComponent(".sangfile-\(UUID().uuidString).zip")
        defer { try? fm.removeItem(at:temporary) }
        try fm.zipItem(at:source,to:temporary,shouldKeepParent:true,compressionMethod:.deflate)
        try fm.moveItem(at:temporary,to:destination)
    }
    static func unpack(_ source: URL,to destination: URL) throws {
        let fm = FileManager.default
        guard try WorkbenchFiles.kind(source) == .typeRegular,!fm.fileExists(atPath:destination.path) else {throw ArchiveProblem.invalidPath}
        let archive = try Archive(url:source,accessMode:.read)
        var declared:UInt64 = 0,declaredCount = 0
        for e in archive {
            declaredCount += 1
            guard declaredCount <= maxEntries,e.uncompressedSize <= limit-declared else {throw ArchiveProblem.tooLarge}
            guard e.type != .symlink else {throw ArchiveProblem.unsupported}
            _ = try safeParts(e.path)
            declared += e.uncompressedSize
        }
        try WorkbenchFiles.requireSpace(destination.deletingLastPathComponent(),bytes:Int64(declared))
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


// V1.2: local structured property list editor.
enum PlistIssue: LocalizedError {
    case invalid, duplicate, tooLarge, changed, unsupported
    var errorDescription: String? {
        switch self {
        case .invalid: return "Giá trị hoặc cấu trúc không hợp lệ."
        case .duplicate: return "Khóa đã tồn tại."
        case .tooLarge: return "Giới hạn trình chỉnh sửa: 2 MB, 10.000 nút, 64 cấp."
        case .changed: return "Tập tin đã thay đổi. Đóng và mở lại trước khi lưu."
        case .unsupported: return "Loại PLIST không được hỗ trợ."
        }
    }
}
enum BackupWrite {
    static func save(_ data: Data,to url: URL,store: Workspace,original: Data? = nil) throws {
        guard store.valid(url), FileManager.default.fileExists(atPath:url.path), (try url.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true else { throw PlistIssue.invalid }
        guard data.count <= 2_000_000 else { throw PlistIssue.tooLarge }
        if let original = original, try WorkbenchFiles.readBounded(url,limit:2_000_000) != original { throw PlistIssue.changed }
        try WorkbenchFiles.requireSpace(url.deletingLastPathComponent(),bytes:Int64(data.count)+Int64(original?.count ?? 2_000_000))
        let backup = store.unique(url.deletingLastPathComponent(),url.lastPathComponent + ".bak")
        try FileManager.default.copyItem(at:url,to:backup)
        try data.write(to:url,options:.atomic)
        try? RecoveryStore(root:store.root).recordVersion(original:url,backup:backup)
    }
}
enum PlistStep: Hashable {
    case key(String), index(Int)
    var title: String { switch self { case .key(let name): return name; case .index(let index): return "[\(index)]" } }
}
enum PlistKind: String, CaseIterable, Identifiable {
    case string = "String", integer = "Integer", real = "Real", boolean = "Boolean", dictionary = "Dictionary", array = "Array", date = "Date", data = "Data"
    var id: String { rawValue }
    static var creatable: [PlistKind] { [.string,.integer,.real,.boolean,.dictionary,.array] }
}
indirect enum PlistNode {
    case string(String), integer(Int64), real(Double), boolean(Bool), dictionary([String:PlistNode]), array([PlistNode]), date(Date), data(Data)
    var kind: PlistKind {
        switch self {
        case .string: return .string; case .integer: return .integer; case .real: return .real; case .boolean: return .boolean; case .dictionary: return .dictionary; case .array: return .array; case .date: return .date; case .data: return .data
        }
    }
    var children: [PlistStep] {
        switch self { case .dictionary(let values): return values.keys.sorted().map { .key($0) }; case .array(let values): return values.indices.map { .index($0) }; default: return [] }
    }
    var isContainer: Bool { kind == .dictionary || kind == .array }
    var display: String {
        switch self {
        case .string(let v): return v
        case .integer(let v): return String(v)
        case .real(let v): return String(v)
        case .boolean(let v): return v ? "true" : "false"
        case .dictionary(let v): return "\(v.count) khóa"
        case .array(let v): return "\(v.count) mục"
        case .date(let v): return v.formatted(date:.abbreviated,time:.standard)
        case .data(let v): return sizeText(Int64(v.count))
        }
    }
    var foundation: Any {
        switch self {
        case .string(let v): return v
        case .integer(let v): return NSNumber(value:v)
        case .real(let v): return NSNumber(value:v)
        case .boolean(let v): return NSNumber(value:v)
        case .dictionary(let v): return v.mapValues { $0.foundation }
        case .array(let v): return v.map { $0.foundation }
        case .date(let v): return v
        case .data(let v): return v
        }
    }
    static func decode(_ value: Any,depth: Int = 0,count: inout Int) throws -> PlistNode {
        count += 1
        guard depth <= 64, count <= 10000 else { throw PlistIssue.tooLarge }
        if let v = value as? [String:Any] {
            var out: [String:PlistNode] = [:]
            for (key,item) in v { out[key] = try decode(item,depth:depth+1,count:&count) }
            return .dictionary(out)
        }
        if let v = value as? [Any] {
            var out: [PlistNode] = []
            for item in v { out.append(try decode(item,depth:depth+1,count:&count)) }
            return .array(out)
        }
        if let v = value as? String { return .string(v) }
        if let v = value as? Date { return .date(v) }
        if let v = value as? Data { return .data(v) }
        if let v = value as? NSNumber {
            if CFGetTypeID(v) == CFBooleanGetTypeID() { return .boolean(v.boolValue) }
            if ["f","d"].contains(String(cString:v.objCType)) { return .real(v.doubleValue) }
            guard let n = Int64(v.stringValue) else { throw PlistIssue.unsupported }
            return .integer(n)
        }
        throw PlistIssue.unsupported
    }
    static func make(_ kind: PlistKind,text: String) throws -> PlistNode {
        switch kind {
        case .string: return .string(text)
        case .integer: guard let n = Int64(text.trimmingCharacters(in:.whitespacesAndNewlines)) else { throw PlistIssue.invalid }; return .integer(n)
        case .real: guard let n = Double(text.trimmingCharacters(in:.whitespacesAndNewlines)), n.isFinite else { throw PlistIssue.invalid }; return .real(n)
        case .boolean:
            if text == "true" { return .boolean(true) }; if text == "false" { return .boolean(false) }; throw PlistIssue.invalid
        case .dictionary: return .dictionary([:])
        case .array: return .array([])
        case .date,.data: throw PlistIssue.unsupported
        }
    }
    func at(_ path: ArraySlice<PlistStep>) -> PlistNode? {
        guard let step = path.first else { return self }
        switch (self,step) {
        case (.dictionary(let v),.key(let k)): return v[k]?.at(path.dropFirst())
        case (.array(let v),.index(let i)): return v.indices.contains(i) ? v[i].at(path.dropFirst()) : nil
        default: return nil
        }
    }
    mutating func modify(_ path: ArraySlice<PlistStep>,_ transform: (inout PlistNode) throws -> Void) throws {
        guard let step = path.first else { try transform(&self); return }
        switch (self,step) {
        case (.dictionary(var v),.key(let k)):
            guard var item = v[k] else { throw PlistIssue.invalid }
            try item.modify(path.dropFirst(),transform); v[k] = item; self = .dictionary(v)
        case (.array(var v),.index(let i)):
            guard v.indices.contains(i) else { throw PlistIssue.invalid }
            try v[i].modify(path.dropFirst(),transform); self = .array(v)
        default: throw PlistIssue.invalid
        }
    }
}
struct PlistEditRequest: Identifiable {
    enum Mode { case add, edit, rename }
    let id = UUID()
    let mode: Mode
    let step: PlistStep?
    let kind: PlistKind
    let text: String
    let key: String
    let needsKey: Bool
}
struct PlistEditorPro: View {
    let item: Entry
    @ObservedObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var root: PlistNode? = nil
    @State private var path: [PlistStep] = []
    @State private var original: Data? = nil
    @State private var format: PropertyListSerialization.PropertyListFormat = .xml
    @State private var dirty = false
    @State private var error: String? = nil
    @State private var request: PlistEditRequest? = nil
    @State private var removing: PlistStep? = nil
    @State private var confirmClose = false
    private var current: PlistNode? { root?.at(path[...]) }
    var body: some View {
        NavigationStack {
            Group {
                if let node = current { nodeList(node) }
                else if let error = error { Text(error).padding() }
                else { ProgressView("Đang đọc PLIST…") }
            }
            .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Đóng") { if dirty { confirmClose = true } else { dismiss() } } }
                ToolbarItem(placement:.confirmationAction) { Button("Lưu") { save() }.disabled(!dirty || root == nil) }
            }
            .sheet(item:$request) { form in PlistValueForm(request:form,onSave:{ key,kind,text in try apply(form,key:key,kind:kind,text:text) }) }
            .confirmationDialog("Xóa mục này?",isPresented:Binding(get:{ removing != nil },set:{ if !$0 { removing = nil } }),titleVisibility:.visible) {
                Button("Xóa",role:.destructive) { if let step = removing { delete(step) }; removing = nil }
                Button("Hủy",role:.cancel) { removing = nil }
            }
            .confirmationDialog("Bỏ các thay đổi chưa lưu?",isPresented:$confirmClose,titleVisibility:.visible) {
                Button("Bỏ thay đổi",role:.destructive) { dismiss() }
                Button("Tiếp tục chỉnh sửa",role:.cancel) {}
            }
            .alert("PLIST",isPresented:Binding(get:{error != nil && root != nil},set:{if !$0 {error = nil}})) { Button("OK") { error = nil } } message: { Text(error ?? "") }
        }.interactiveDismissDisabled(dirty).onAppear { if root == nil { load() } }
    }
    private func nodeList(_ node: PlistNode) -> some View {
        List {
            Section("Cấu trúc") {
                LabeledContent("Định dạng",value:format == .binary ? "Binary" : "XML")
                Text("Root" + path.map { " / " + $0.title }.joined()).font(.caption).textSelection(.enabled)
                if !path.isEmpty { Button { path.removeLast() } label: { Label("Quay lại",systemImage:"chevron.left") } }
                LabeledContent("Kiểu dữ liệu",value:node.kind.rawValue)
            }
            if node.isContainer {
                Section("Nội dung") {
                    ForEach(node.children,id:\.self) { step in
                        if let child = node.at([step][...]) { childRow(step,child) }
                    }
                    Button { request = PlistEditRequest(mode:.add,step:nil,kind:.string,text:"",key:"",needsKey:node.kind == .dictionary) } label: { Label("Thêm mục",systemImage:"plus.circle") }
                }
            } else {
                Section("Giá trị") {
                    Text(node.display).textSelection(.enabled)
                    if PlistKind.creatable.contains(node.kind) { Button("Chỉnh sửa") { request = PlistEditRequest(mode:.edit,step:nil,kind:node.kind,text:node.display,key:"",needsKey:false) } }
                }
            }
            Section { Text("Lưu giữ định dạng gốc và tạo bản sao .bak trước khi ghi đè. Date và Data được giữ nguyên, chỉ xem.").font(.footnote).foregroundColor(.secondary) }
        }
    }
    private func childRow(_ step: PlistStep,_ child: PlistNode) -> some View {
        Button {
            if child.isContainer { path.append(step) }
            else if PlistKind.creatable.contains(child.kind) { request = PlistEditRequest(mode:.edit,step:step,kind:child.kind,text:child.display,key:step.title,needsKey:false) }
            else { path.append(step) }
        } label: {
            HStack {
                VStack(alignment:.leading,spacing:4) {
                    Text(step.title).foregroundColor(.primary)
                    Text(child.kind.rawValue + " · " + child.display).font(.caption).foregroundColor(.secondary).lineLimit(2)
                }
                Spacer()
                Image(systemName:child.isContainer ? "chevron.right" : "square.and.pencil").foregroundColor(.secondary)
            }
        }.contextMenu {
            if case .key(let key) = step { Button("Đổi tên khóa") { request = PlistEditRequest(mode:.rename,step:step,kind:child.kind,text:"",key:key,needsKey:true) } }
            Button("Xóa",role:.destructive) { removing = step }
        }.swipeActions(allowsFullSwipe:false) { Button(role:.destructive) { removing = step } label: { Label("Xóa",systemImage:"trash") } }
    }
    private func load() {
        do {
            let data = try WorkbenchFiles.readBounded(item.url,limit:2_000_000)
            var inputFormat = PropertyListSerialization.PropertyListFormat.xml
            let value = try PropertyListSerialization.propertyList(from:data,options:[],format:&inputFormat)
            var count = 0
            root = try PlistNode.decode(value,count:&count)
            original = data
            format = inputFormat == .binary ? .binary : .xml
        } catch { self.error = error.localizedDescription }
    }
    private func change(_ transform: (inout PlistNode) throws -> Void) throws {
        guard var value = root else { throw PlistIssue.invalid }
        try value.modify(path[...],transform)
        root = value; dirty = true
    }
    private func apply(_ form: PlistEditRequest,key: String,kind: PlistKind,text: String) throws {
        switch form.mode {
        case .add:
            let value = try PlistNode.make(kind,text:text)
            try change { node in
                switch node {
                case .dictionary(var map):
                    guard !key.isEmpty else { throw PlistIssue.invalid }
                    guard map[key] == nil else { throw PlistIssue.duplicate }
                    map[key] = value; node = .dictionary(map)
                case .array(var values): values.append(value); node = .array(values)
                default: throw PlistIssue.invalid
                }
            }
        case .edit:
            let value = try PlistNode.make(kind,text:text)
            try change { node in
                if let step = form.step { try node.modify([step][...]) { $0 = value } }
                else { node = value }
            }
        case .rename:
            guard case .key(let old)? = form.step, !key.isEmpty else { throw PlistIssue.invalid }
            if old == key { return }
            try change { node in
                guard case .dictionary(var map) = node, let value = map[old] else { throw PlistIssue.invalid }
                guard map[key] == nil else { throw PlistIssue.duplicate }
                map.removeValue(forKey:old); map[key] = value; node = .dictionary(map)
            }
        }
    }
    private func delete(_ step: PlistStep) {
        do {
            try change { node in
                switch (node,step) {
                case (.dictionary(var map),.key(let key)): map.removeValue(forKey:key); node = .dictionary(map)
                case (.array(var values),.index(let index)): guard values.indices.contains(index) else { throw PlistIssue.invalid }; values.remove(at:index); node = .array(values)
                default: throw PlistIssue.invalid
                }
            }
        } catch { self.error = error.localizedDescription }
    }
    private func save() {
        do {
            guard let node = root, let original = original else { throw PlistIssue.invalid }
            let value = node.foundation
            guard PropertyListSerialization.propertyList(value,isValidFor:format) else { throw PlistIssue.invalid }
            var count = 0
            _ = try PlistNode.decode(value,count:&count)
            let data = try PropertyListSerialization.data(fromPropertyList:value,format:format,options:0)
            try BackupWrite.save(data,to:item.url,store:store,original:original)
            self.original = data; dirty = false
            store.refresh()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
struct PlistValueForm: View {
    let request: PlistEditRequest
    let onSave: (String,PlistKind,String) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var kind: PlistKind = .string
    @State private var text = ""
    @State private var error: String? = nil
    var body: some View {
        NavigationStack {
            Form {
                if request.needsKey { Section("Khóa") { TextField("Tên khóa",text:$key).autocorrectionDisabled() } }
                if request.mode != .rename {
                    Section("Kiểu dữ liệu") {
                        if request.mode == .add { Picker("Kiểu",selection:$kind) { ForEach(PlistKind.creatable) { Text($0.rawValue).tag($0) } } }
                        else { Text(kind.rawValue) }
                    }
                    if kind == .boolean { Toggle("Giá trị",isOn:Binding(get:{text == "true"},set:{text = $0 ? "true" : "false"})) }
                    else if kind != .array && kind != .dictionary { Section("Giá trị") { TextEditor(text:$text).frame(minHeight:100).font(.system(.body,design:.monospaced)).autocorrectionDisabled() } }
                }
                if let error = error { Text(error).foregroundColor(.red) }
            }.navigationTitle(request.mode == .add ? "Thêm mục" : request.mode == .rename ? "Đổi tên khóa" : "Chỉnh sửa giá trị")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("Hủy") { dismiss() } }
                    ToolbarItem(placement:.confirmationAction) { Button("Xong") { do { try onSave(key,kind,text); dismiss() } catch { self.error = error.localizedDescription } } }
                }
        }.onAppear { key = request.key; kind = request.kind; text = request.text }
            .onChange(of:kind) { newKind in if request.mode == .add { text = newKind == .boolean ? "false" : newKind == .integer || newKind == .real ? "0" : "" } }
    }
}


// V1.4: recovery data lives outside Workspace; no replacement of existing files.
struct RecoveryRecord: Codable, Identifiable {
    let id: UUID
    let name: String
    let relativePath: String
    let created: Date
    let sha256: String?
}
enum RecoveryError: LocalizedError {
    case invalid, missing, corrupt, collision
    var errorDescription: String? {
        switch self {
        case .invalid: return "Đường dẫn hoặc loại tập tin không hợp lệ."
        case .missing: return "Không tìm thấy dữ liệu khôi phục."
        case .corrupt: return "Mã SHA-256 không khớp; dữ liệu chưa được khôi phục."
        case .collision: return "Tên đã tồn tại; không ghi đè tập tin."
        }
    }
}
struct RecoveryStore {
    let root: URL
    let base: URL
    let fm = FileManager.default
    init(root: URL, base: URL? = nil) throws {
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        let support = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        self.base = base ?? support.appendingPathComponent("SangFileRecovery",isDirectory:true)
        let b = self.base.standardizedFileURL.resolvingSymlinksInPath().path
        let r = self.root.path
        guard b != r, !b.hasPrefix(r + "/"), !r.hasPrefix(b + "/") else { throw RecoveryError.invalid }
        for kind in ["Trash","Backups","Versions"] {
            try fm.createDirectory(at:self.base.appendingPathComponent(kind,isDirectory:true),withIntermediateDirectories:true)
        }
    }
    func directory(_ backup: Bool) -> URL { base.appendingPathComponent(backup ? "Backups" : "Trash",isDirectory:true) }
    func box(_ id: UUID,_ backup: Bool) -> URL { directory(backup).appendingPathComponent(id.uuidString,isDirectory:true) }
    func within(_ url: URL,_ parent: URL) -> Bool {
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        let r = parent.standardizedFileURL.resolvingSymlinksInPath().path
        return p == r || p.hasPrefix(r + "/")
    }
    func safeName(_ name: String) -> Bool { !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\\") && !name.contains("\0") }
    func records(_ backup: Bool) throws -> [RecoveryRecord] {
        let dirs = try fm.contentsOfDirectory(at:directory(backup),includingPropertiesForKeys:[.isDirectoryKey,.isSymbolicLinkKey])
        return dirs.compactMap { url in
            guard let id = UUID(uuidString:url.lastPathComponent), let v = try? url.resourceValues(forKeys:[.isDirectoryKey,.isSymbolicLinkKey]), v.isDirectory == true, v.isSymbolicLink != true,
                  let data = try? WorkbenchFiles.readBounded(url.appendingPathComponent("record.json"),limit:16384),
                  let record = try? JSONDecoder().decode(RecoveryRecord.self,from:data), record.id == id else { return nil }
            return record
        }.sorted { $0.created > $1.created }
    }
    func write(_ record: RecoveryRecord,to box: URL) throws {
        try JSONEncoder().encode(record).write(to:box.appendingPathComponent("record.json"),options:.atomic)
    }
    func trash(_ source: URL) throws {
        let original = source.standardizedFileURL.resolvingSymlinksInPath()
        guard original != root, within(original,root), safeName(source.lastPathComponent),
              (try source.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true else { throw RecoveryError.invalid }
        let record = RecoveryRecord(id:UUID(),name:source.lastPathComponent,relativePath:String(original.path.dropFirst(root.path.count + 1)),created:Date(),sha256:nil)
        let target = box(record.id,false)
        try fm.createDirectory(at:target,withIntermediateDirectories:false)
        do {
            try write(record,to:target)
            try fm.moveItem(at:source,to:target.appendingPathComponent("payload"))
        } catch {
            // Do not remove a box containing the only surviving copy.
            if !fm.fileExists(atPath:target.appendingPathComponent("payload").path) { try? fm.removeItem(at:target) }
            throw error
        }
    }
    func unique(_ parent: URL,_ name: String) -> URL {
        var dest = parent.appendingPathComponent(name)
        var i = 2
        let original = dest
        while fm.fileExists(atPath:dest.path) {
            let ext = original.pathExtension
            dest = parent.appendingPathComponent(original.deletingPathExtension().lastPathComponent + " (\(i))" + (ext.isEmpty ? "" : "." + ext))
            i += 1
        }
        return dest
    }
    func restoreTrash(_ record: RecoveryRecord) throws -> URL {
        let sourceBox = box(record.id,false)
        let source = sourceBox.appendingPathComponent("payload")
        guard within(sourceBox,directory(false)), fm.fileExists(atPath:source.path), safeName(record.name),
              (try source.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true else { throw RecoveryError.missing }
        let parts = record.relativePath.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        guard parts.last == record.name, parts.allSatisfy(safeName) else { throw RecoveryError.invalid }
        let parent = parts.dropLast().reduce(root) { $0.appendingPathComponent($1,isDirectory:true) }
        guard within(parent,root) else { throw RecoveryError.invalid }
        var isDir: ObjCBool = false
        // If the original folder is missing, recover to Workspace root rather than creating unexpected paths.
        let destinationParent = fm.fileExists(atPath:parent.path,isDirectory:&isDir) && isDir.boolValue ? parent : root
        let dest = unique(destinationParent,record.name)
        try fm.moveItem(at:source,to:dest)
        try? fm.removeItem(at:sourceBox)
        return dest
    }
    func digest(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount:64*1024), !data.isEmpty { hash.update(data:data) }
        return hash.finalize().map { String(format:"%02x",$0) }.joined()
    }
    func backup() throws -> RecoveryRecord {
        let id = UUID()
        let dest = box(id,true)
        try fm.createDirectory(at:dest,withIntermediateDirectories:false)
        do {
            let zip = dest.appendingPathComponent("Workspace.zip")
            try ArchiveTools.pack(root,to:zip)
            let record = RecoveryRecord(id:id,name:"Workspace.zip",relativePath:"Workspace",created:Date(),sha256:try digest(zip))
            try write(record,to:dest)
            return record
        } catch { try? fm.removeItem(at:dest); throw error }
    }
    func backupURL(_ record: RecoveryRecord) -> URL { box(record.id,true).appendingPathComponent("Workspace.zip") }
    func verify(_ record: RecoveryRecord) throws {
        let url = backupURL(record)
        guard within(url,directory(true)), let expected = record.sha256,
              (try url.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true,
              try digest(url) == expected else { throw RecoveryError.corrupt }
    }
    func restoreBackup(_ record: RecoveryRecord) throws -> URL {
        try verify(record)
        let dest = unique(root,"Khôi phục Workspace")
        try ArchiveTools.unpack(backupURL(record),to:dest)
        return dest
    }
    func purge(_ record: RecoveryRecord,backup: Bool) throws {
        let target = box(record.id,backup)
        guard within(target,directory(backup)), target != directory(backup),
              (try target.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true else { throw RecoveryError.invalid }
        try fm.removeItem(at:target)
    }
}
struct RecoveryView: View {
    @ObservedObject var store: Workspace
    @State private var trash: [RecoveryRecord] = []
    @State private var backups: [RecoveryRecord] = []
    @State private var versions: [FileVersionRecord] = []
    @State private var importingBackup = false
    @State private var busy = false
    @State private var pendingDelete: RecoveryRecord? = nil
    @State private var deleteBackup = false
    @State private var exportURL: URL? = nil
    @State private var share = false
    var body: some View {
        NavigationStack {
            List {
                if busy { ProgressView("Đang xử lý…") }
                Section("Sao lưu Workspace") {
                    Button { execute { service in _ = try service.backup(); return "Đã tạo bản sao lưu ZIP và mã SHA-256." } } label: { Label("Tạo bản sao lưu",systemImage:"externaldrive.badge.plus") }
                    Button { importingBackup = true } label: { Label("Nhập ZIP từ Tệp",systemImage:"square.and.arrow.down") }
                    Text("Khôi phục tạo thư mục mới, không ghi đè dữ liệu hiện tại. Giới hạn ZIP: 512 MB và 5.000 mục.").font(.caption).foregroundColor(.secondary)
                    ForEach(backups) { item in backupRow(item) }
                }
                Section("Lịch sử chỉnh sửa") {
                    if versions.isEmpty { Text("Chưa có bản chỉnh sửa được ghi nhận.").foregroundColor(.secondary) }
                    ForEach(versions) { item in versionRow(item) }
                    Text("Các bản .bak còn trong Workspace có thể được khôi phục thành bản sao riêng. Nếu di chuyển hoặc xóa .bak, lịch sử tương ứng không còn khả dụng.").font(.caption).foregroundColor(.secondary)
                }
                Section("Thùng rác") {
                    if trash.isEmpty { Text("Không có tập tin đã xóa.").foregroundColor(.secondary) }
                    ForEach(trash) { item in trashRow(item) }
                }
            }.disabled(busy).navigationTitle("Khôi phục")
                .refreshable { reload() }
                .fileImporter(isPresented:$importingBackup,allowedContentTypes:[.zip],allowsMultipleSelection:false) { result in
                    switch result {
                    case .success(let urls): if let url = urls.first { execute { service in _ = try service.importBackup(url); return "Đã nhập ZIP và kiểm tra nội dung. Có thể khôi phục từ danh sách sao lưu." } }
                    case .failure(let error): store.message = error.localizedDescription
                    }
                }
                .confirmationDialog("Xóa vĩnh viễn?",isPresented:Binding(get:{pendingDelete != nil},set:{if !$0 {pendingDelete = nil}}),titleVisibility:.visible) {
                    Button("Xóa vĩnh viễn",role:.destructive) { if let item = pendingDelete { let flag = deleteBackup; execute { service in try service.purge(item,backup:flag); return "Đã xóa." } }; pendingDelete = nil }
                    Button("Hủy",role:.cancel) {pendingDelete = nil}
                }
                .sheet(isPresented:$share) { if let url = exportURL { ShareView(url:url) } }
        }.onAppear { reload() }
    }
    private func backupRow(_ item: RecoveryRecord) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Label(item.created.formatted(date:.abbreviated,time:.shortened),systemImage:"archivebox")
            if let hash = item.sha256 { Text(hash).font(.system(.caption2,design:.monospaced)).lineLimit(2).textSelection(.enabled) }
            Menu("Thao tác") {
                Button("Kiểm tra SHA-256") { execute { service in try service.verify(item); return "Mã SHA-256 khớp." } }
                Button("Khôi phục vào thư mục mới") { execute { service in let u = try service.restoreBackup(item); return "Đã khôi phục: " + u.lastPathComponent } }
                Button("Xuất ZIP") { do { let service = try RecoveryStore(root:store.root); exportURL = service.backupURL(item); share = true } catch { store.message = error.localizedDescription } }
                Button("Xóa bản sao",role:.destructive) { deleteBackup = true; pendingDelete = item }
            }.buttonStyle(.borderless)
        }.padding(.vertical,4)
    }
    private func trashRow(_ item: RecoveryRecord) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(item.name).font(.headline)
            Text(item.relativePath).font(.caption).foregroundColor(.secondary)
            Text(item.created.formatted(date:.abbreviated,time:.shortened)).font(.caption2).foregroundColor(.secondary)
            Menu("Thao tác") {
                Button("Khôi phục") { execute { service in let u = try service.restoreTrash(item); return "Đã khôi phục: " + u.lastPathComponent } }
                Button("Xóa vĩnh viễn",role:.destructive) { deleteBackup = false; pendingDelete = item }
            }.buttonStyle(.borderless)
        }.padding(.vertical,4)
    }
    private func versionRow(_ item: FileVersionRecord) -> some View {
        VStack(alignment:.leading,spacing:6) {
            Text(item.originalPath).font(.headline)
            Text(item.created.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundColor(.secondary)
            Button("Khôi phục thành bản sao") { execute { service in let u = try service.restoreVersion(item); return "Đã khôi phục: " + u.lastPathComponent } }.buttonStyle(.borderless)
        }.padding(.vertical,4)
    }
    private func reload() {
        do { let service = try RecoveryStore(root:store.root); trash = try service.records(false); backups = try service.records(true); versions = try service.versions() }
        catch { store.message = error.localizedDescription }
    }
    private func execute(_ action: @escaping (RecoveryStore) throws -> String) {
        guard !busy else { return }
        busy = true
        let root = store.root
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try action(RecoveryStore(root:root)) }
            DispatchQueue.main.async {
                busy = false
                reload()
                store.refresh()
                switch result { case .success(let message): store.message = message; case .failure(let error): store.message = error.localizedDescription }
            }
        }
    }
}


struct FileVersionRecord: Codable, Identifiable {
    let id: UUID
    let originalPath: String
    let backupPath: String
    let created: Date
    let sha256: String
}
extension RecoveryStore {
    private var versionDirectory: URL { base.appendingPathComponent("Versions",isDirectory:true) }
    private func localRelative(_ url: URL) throws -> String {
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        guard resolved != root, within(resolved,root),
              (try url.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true else { throw RecoveryError.invalid }
        let path = String(resolved.path.dropFirst(root.path.count+1))
        guard path.split(separator:"/",omittingEmptySubsequences:false).map(String.init).allSatisfy(safeName) else { throw RecoveryError.invalid }
        return path
    }
    private func localURL(_ path: String) throws -> URL {
        let parts = path.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        guard !parts.isEmpty, parts.allSatisfy(safeName) else { throw RecoveryError.invalid }
        let url = parts.reduce(root) { $0.appendingPathComponent($1) }
        guard within(url,root), url.standardizedFileURL.resolvingSymlinksInPath().path == url.standardizedFileURL.path else { throw RecoveryError.invalid }
        return url
    }
    func recordVersion(original: URL, backup: URL) throws {
        let originalPath = try localRelative(original)
        let backupPath = try localRelative(backup)
        guard originalPath != backupPath,
              (try backup.resourceValues(forKeys:[.isRegularFileKey])).isRegularFile == true else { throw RecoveryError.invalid }
        let record = FileVersionRecord(id:UUID(),originalPath:originalPath,backupPath:backupPath,created:Date(),sha256:try digest(backup))
        try JSONEncoder().encode(record).write(to:versionDirectory.appendingPathComponent(record.id.uuidString+".json"),options:.atomic)
    }
    func versions() throws -> [FileVersionRecord] {
        let urls = try fm.contentsOfDirectory(at:versionDirectory,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
        return urls.compactMap { url in
            guard let v = try? url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey]), v.isRegularFile == true, v.isSymbolicLink != true, (v.fileSize ?? Int.max) <= 16384,
                  let data = try? Data(contentsOf:url), let record = try? JSONDecoder().decode(FileVersionRecord.self,from:data), url.lastPathComponent == record.id.uuidString+".json" else { return nil }
            return record
        }.sorted { $0.created > $1.created }
    }
    func restoreVersion(_ record: FileVersionRecord) throws -> URL {
        let backup = try localURL(record.backupPath)
        let original = try localURL(record.originalPath)
        guard (try backup.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])).isRegularFile == true,
              try digest(backup) == record.sha256 else { throw RecoveryError.corrupt }
        let parent = original.deletingLastPathComponent()
        var isDir: ObjCBool = false
        let destinationParent = fm.fileExists(atPath:parent.path,isDirectory:&isDir) && isDir.boolValue ? parent : root
        let ext = original.pathExtension
        let name = original.deletingPathExtension().lastPathComponent + " (khôi phục)" + (ext.isEmpty ? "" : "."+ext)
        let dest = unique(destinationParent,name)
        try fm.copyItem(at:backup,to:dest)
        do {
            guard try digest(dest) == record.sha256 else { throw RecoveryError.corrupt }
        } catch { try? fm.removeItem(at:dest); throw error }
        return dest
    }
    func importBackup(_ source: URL) throws -> RecoveryRecord {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        let id = UUID()
        let dest = box(id,true)
        try fm.createDirectory(at:dest,withIntermediateDirectories:false)
        do {
            let zip = dest.appendingPathComponent("Workspace.zip")
            var coordinationError: NSError?
            var copyError: Error?
            NSFileCoordinator().coordinate(readingItemAt:source,options:[],error:&coordinationError) { readable in
                do {
                    let values = try readable.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
                    guard values.isRegularFile == true, values.isSymbolicLink != true,
                          let size = values.fileSize, size >= 0, UInt64(size) <= ArchiveTools.limit else { throw ArchiveProblem.tooLarge }
                    try fm.copyItem(at:readable,to:zip)
                } catch { copyError = error }
            }
            if let error = coordinationError { throw error }
            if let error = copyError { throw error }
            let check = dest.appendingPathComponent("Validation",isDirectory:true)
            try ArchiveTools.unpack(zip,to:check)
            try fm.removeItem(at:check)
            let record = RecoveryRecord(id:id,name:source.lastPathComponent,relativePath:"Workspace",created:Date(),sha256:try digest(zip))
            try write(record,to:dest)
            return record
        } catch { try? fm.removeItem(at:dest); throw error }
    }
}
