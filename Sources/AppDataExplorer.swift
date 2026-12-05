import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum AppDataArea:String,CaseIterable,Identifiable {
    case documents = "Documents"
    case library = "Library"
    case caches = "Library/Caches"
    case temporary = "tmp"
    var id:String {rawValue}
    var icon:String {
        switch self {
        case .documents:return "doc.on.doc"
        case .library:return "books.vertical"
        case .caches:return "internaldrive"
        case .temporary:return "clock"
        }
    }
    func directory() throws -> URL {
        let fm = FileManager.default
        switch self {
        case .documents:return try fm.url(for:.documentDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
        case .library:return try fm.url(for:.libraryDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
        case .caches:return try fm.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:false)
        case .temporary:return fm.temporaryDirectory
        }
    }
}
struct AppDataListing {
    let rows:[SourceItem]
    let limited:Bool
}
enum AppDataBrowser {
    // Only callers selecting an app-owned root or a system-authorized folder
    // may use the listing helper. No arbitrary root selection in the UI.
    static func list(root:URL,parts:[String],showHidden:Bool,limit:Int = 2000) throws -> AppDataListing {
        guard try WorkbenchFiles.kind(root) == .typeDirectory else {throw FolderSourceError.invalid}
        let directory = try FolderAccess.child(root,parts:parts)
        guard try WorkbenchFiles.kind(directory) == .typeDirectory else {throw FolderSourceError.invalid}
        let fm = FileManager.default
        let keys:[URLResourceKey] = [.isHiddenKey,.isSymbolicLinkKey]
        var issue:Error?
        guard let iterator = fm.enumerator(at:directory,includingPropertiesForKeys:keys,
            options:[.skipsSubdirectoryDescendants],errorHandler:{_,error in issue = error;return false}) else {throw FolderSourceError.invalid}
        var rows:[SourceItem] = [],visited = 0,limited = false
        for case let url as URL in iterator {
            visited += 1
            if visited > max(0,limit) {limited = true;break}
            if Task.isCancelled {throw CancellationError()}
            let name = url.lastPathComponent
            guard FolderAccess.valid(parts+[name]),WorkbenchFiles.within(url,root),
                let attrs = try? fm.attributesOfItem(atPath:url.path),
                let kind = attrs[.type] as? FileAttributeType,
                kind == .typeDirectory || kind == .typeRegular else {continue}
            let hidden = name.hasPrefix(".") || ((try? url.resourceValues(forKeys:Set(keys)).isHidden) == true)
            if hidden && !showHidden {continue}
            let folder = kind == .typeDirectory
            rows.append(SourceItem(name:name,components:parts+[name],directory:folder,
                bytes:folder ? 0:max(0,(attrs[.size] as? NSNumber)?.int64Value ?? 0)))
        }
        if let issue = issue {throw issue}
        rows.sort{a,b in a.directory != b.directory ? a.directory : a.name.localizedStandardCompare(b.name) == .orderedAscending}
        return AppDataListing(rows:rows,limited:limited)
    }
}
struct AppDataExplorerView:View {
    @ObservedObject var store:Workspace
    @AppStorage("SangFile.ConnectedFolders.v1") private var saved = Data()
    @AppStorage("SangFile.ShowHidden.v2") private var showHidden = true
    @State private var area:AppDataArea?
    @State private var parts:[String] = []
    @State private var listing:AppDataListing?
    @State private var issue:String?
    @State private var query = ""
    @State private var busy = false
    @State private var showSources = false
    @State private var selectedSource:FolderSource?
    @State private var job:Task<Void,Never>?
    @State private var sourceStates:[UUID:String] = [:]
    private var sources:[FolderSource] {(try? JSONDecoder().decode([FolderSource].self,from:saved)) ?? []}
    var body:some View {
        List {
            if let area = area {
                Section {
                    Button {back()} label:{Label(parts.isEmpty ? "Tất cả khu vực":"Thư mục cha",systemImage:"chevron.left")}
                    Text(([area.rawValue]+parts).joined(separator:"/")).font(.caption.monospaced()).textSelection(.enabled)
                    Toggle("Hiện tập tin ẩn",isOn:$showHidden).onChange(of:showHidden){_ in reload()}
                    Button("Quét lại"){reload()}
                    if let listing = listing {
                        Text("\(listing.rows.count) mục đã đọc"+(listing.limited ? " · giới hạn quét":"")).font(.caption)
                    }
                }
                Section("Nội dung SangFile · chỉ đọc") {
                    if let listing = listing {
                        let visible = listing.rows.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)}
                        ForEach(visible) { item in
                            if item.directory {
                                Button {parts = item.components;query = "";reload()} label:{row(item)}
                                    .buttonStyle(.plain)
                            } else {row(item)}
                        }
                        if visible.isEmpty {Text("Không có mục hiển thị.").foregroundColor(.secondary)}
                    }
                }
                if area == .caches {
                    Section {NavigationLink {AppStorageManagerView(store:store)} label:{Label("Dọn cache riêng an toàn",systemImage:"sparkles")}}
                }
            } else {
                Section {
                    DragonHero(subtitle:"APP DATA EXPLORER",value:"Dữ liệu ứng dụng",detail:"Thư mục thực tế · Phạm vi được phép")
                    Toggle("Hiện tập tin ẩn",isOn:$showHidden)
                }
                Section("Dữ liệu theo ứng dụng") {
                    NavigationLink { AppDataHubView(store:store) } label:{Label("TikTok, Free Fire và ứng dụng khác",systemImage:"square.grid.2x2")}
                }
                Section("SangFile Pro · vùng dữ liệu riêng") {
                    ForEach(AppDataArea.allCases) { region in
                        Button {area = region;parts = [];query = "";reload()} label:{
                            HStack {
                                Label(region.rawValue,systemImage:region.icon)
                                Spacer()
                                Text("Chỉ đọc").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    Text("Library bao gồm cả Caches; không cộng hai vùng thành tổng. Trình duyệt này không sửa, xóa hay xuất dữ liệu nội bộ.").font(.caption).foregroundColor(.secondary)
                }
                Section("Thư mục đã cấp quyền qua Tệp") {
                    Button {showSources = true} label:{Label("Thêm / quản lý nguồn",systemImage:"folder.badge.plus")}
                    if sources.isEmpty {Text("Chưa có thư mục được cấp quyền.").font(.caption).foregroundColor(.secondary)}
                    ForEach(sources) { source in
                        Button {selectedSource = source} label:{
                            VStack(alignment:.leading,spacing:4) {
                                Label(source.name,systemImage:"folder")
                                Text(sourceStates[source.id] ?? "Đã lưu quyền · chưa kiểm tra").font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                    if !sources.isEmpty {Button("Kiểm tra quyền đã lưu"){checkSources()}}
                }
                Section("Quyền truy cập") {
                    Label("Container ứng dụng App Store khác",systemImage:"lock.fill")
                    Text("Không có quyền truy cập mặc định. Chỉ những thư mục tài liệu được người dùng chọn qua Tệp mới xuất hiện ở trên. Đây không phải danh sách ứng dụng đã cài.").font(.caption).foregroundColor(.secondary)
                }
            }
            if busy {ProgressView("Đang đọc…");Button("Hủy"){job?.cancel();job = nil;busy = false;issue = "Đã hủy quét."}}
            if let issue = issue {Text(issue).font(.caption).foregroundColor(.secondary)}
        }.navigationTitle("Dữ liệu ứng dụng").navigationBarTitleDisplayMode(.inline)
            .searchable(text:$query,prompt:"Tìm trong thư mục")
            .sheet(isPresented:$showSources,onDismiss:{sourceStates = [:]}){ConnectedFoldersView(store:store)}
            .sheet(item:$selectedSource,onDismiss:{sourceStates = [:]}){source in ConnectedFoldersView(store:store,initialSource:source)}
            .onDisappear {job?.cancel();job = nil;busy = false}
    }
    private func row(_ item:SourceItem) -> some View {
        HStack {
            Image(systemName:item.directory ? "folder.fill":"doc.text").foregroundColor(item.directory ? DragonPalette.adaptiveGold:.secondary)
            VStack(alignment:.leading,spacing:4) {
                Text(item.name).foregroundColor(.primary).lineLimit(2)
                if !item.directory {Text(sizeText(item.bytes)).font(.caption).foregroundColor(.secondary)}
            }
            Spacer()
            if item.name.hasPrefix(".") {Text("Ẩn").font(.caption2).foregroundColor(.secondary)}
            if item.directory {Image(systemName:"chevron.right").font(.caption).foregroundColor(.secondary)}
        }.padding(.vertical,3)
    }
    private func back() {
        job?.cancel();query = "";issue = nil
        if parts.isEmpty {area = nil;listing = nil;busy = false;job = nil}
        else {parts.removeLast();reload()}
    }
    private func reload() {
        guard let region = area else{return}
        job?.cancel();listing = nil;issue = nil;busy = true
        let path = parts,hidden = showHidden
        job = Task {
            let worker = Task.detached(priority:.utility){try AppDataBrowser.list(root:region.directory(),parts:path,showHidden:hidden)}
            do {
                let result = try await withTaskCancellationHandler(operation:{try await worker.value},onCancel:{worker.cancel()})
                guard !Task.isCancelled else{return}
                listing = result
            } catch {
                guard !Task.isCancelled else{return}
                issue = error.localizedDescription
            }
            busy = false;job = nil
        }
    }
    private func checkSources() {
        job?.cancel();busy = true;sourceStates = [:];issue = nil
        let items = sources
        job = Task {
            let worker = Task.detached(priority:.utility){() -> [UUID:String] in
                var result:[UUID:String] = [:]
                for source in items {
                    if Task.isCancelled {break}
                    do {
                        _ = try FolderAccess.list(source,parts:[],showHidden:false)
                        result[source.id] = "Đọc được"
                    } catch {result[source.id] = "Không đọc được · "+error.localizedDescription}
                }
                return result
            }
            let states = await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
            guard !Task.isCancelled else{return}
            sourceStates = states;busy = false;job = nil
        }
    }
}


// The hub contains user-organized copies in Workspace, never live app containers.
enum AppDataHub {
    static let presets = ["TikTok","Free Fire","Zalo","Facebook","Instagram","YouTube"]
    static let folderName = "AppDataHub"
    static func validGroup(_ name:String) -> Bool {
        !name.isEmpty && name == name.trimmingCharacters(in:.whitespacesAndNewlines) &&
        !name.hasPrefix(".") && name.utf8.count <= 80 && FolderAccess.valid([name]) &&
        !name.unicodeScalars.contains(where:{$0.value < 32})
    }
    static func directory(root:URL,group:String? = nil,create:Bool = false) throws -> URL {
        let fm = FileManager.default
        guard try WorkbenchFiles.kind(root) == .typeDirectory else{throw WorkbenchError.outside}
        var current = root
        let parts = [folderName]+(group.map{[$0]} ?? [])
        for part in parts {
            guard validGroup(part) else{throw WorkbenchError.invalidName}
            current.appendPathComponent(part,isDirectory:true)
            if !fm.fileExists(atPath:current.path),create {
                try fm.createDirectory(at:current,withIntermediateDirectories:false)
            }
            guard WorkbenchFiles.within(current,root),try WorkbenchFiles.kind(current) == .typeDirectory else{throw WorkbenchError.outside}
        }
        return current
    }
    static func groups(root:URL) throws -> [String] {
        let hub = root.appendingPathComponent(folderName,isDirectory:true)
        guard FileManager.default.fileExists(atPath:hub.path) else{return presets}
        let base = try directory(root:root)
        let list = try AppDataBrowser.list(root:base,parts:[],showHidden:false)
        let custom = list.rows.filter{$0.directory && validGroup($0.name)}.map{$0.name}
        var result = presets
        for name in custom where !result.contains(where:{$0.caseInsensitiveCompare(name) == .orderedSame}) {result.append(name)}
        return result
    }
    static func importCopy(_ url:URL,root:URL,group:String) throws -> URL {
        let target = try directory(root:root,group:group,create:true)
        return try WorkbenchFiles.importItem(url,into:target,root:root)
    }
}
struct AppDataHubView:View {
    @ObservedObject var store:Workspace
    @State private var groups = AppDataHub.presets
    @State private var add = false
    @State private var name = ""
    @State private var issue:String?
    var body:some View {
        List {
            Section {
                DragonHero(subtitle:"APP DATA HUB",value:"Dữ liệu theo ứng dụng",detail:"Tổ chức bản sao đã nhập trong Workspace")
                Text("Các nhóm bên dưới là nhãn phân loại do bạn chọn, không phải danh sách app đã cài. Không đọc container riêng hoặc cache trực tiếp của app khác.").font(.caption).foregroundColor(.secondary)
            }
            Section("Nhóm dữ liệu") {
                ForEach(groups,id:\.self){group in
                    NavigationLink {AppDataGroupView(store:store,group:group)} label:{
                        Label(group,systemImage:"folder.fill")
                    }
                }
                Button {name = "";add = true} label:{Label("Thêm nhóm ứng dụng",systemImage:"folder.badge.plus")}
            }
            if let issue = issue {Text(issue).font(.caption)}
        }.navigationTitle("App Data Hub")
            .onAppear{reload()}
            .alert("Thêm nhóm ứng dụng",isPresented:$add) {
                TextField("Tên nhóm",text:$name)
                Button("Thêm"){create()}
                Button("Hủy",role:.cancel){}
            }
    }
    private func reload(){
        do{groups = try AppDataHub.groups(root:store.root);issue = nil}catch{issue = error.localizedDescription}
    }
    private func create(){
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard AppDataHub.validGroup(title),!groups.contains(where:{$0.caseInsensitiveCompare(title) == .orderedSame}) else{issue = "Tên nhóm không hợp lệ hoặc đã tồn tại.";return}
        guard groups.count < 50 else{issue = "Tối đa 50 nhóm.";return}
        do{_ = try AppDataHub.directory(root:store.root,group:title,create:true);reload()}catch{issue = error.localizedDescription}
    }
}
struct AppDataGroupView:View {
    @ObservedObject var store:Workspace
    let group:String
    @AppStorage("SangFile.ShowHidden.v2") private var hidden = true
    @State private var parts:[String] = []
    @State private var rows:[SourceItem] = []
    @State private var stats:WorkspaceScan?
    @State private var issue:String?
    @State private var busy = false
    @State private var picker = false
    @State private var folders = false
    @State private var details:Entry?
    @State private var query = ""
    var body:some View {
        List {
            Section {
                DragonHero(subtitle:"BẢN SAO CỤC BỘ",value:group,detail:stats.map{"\($0.entries.filter{!$0.folder}.count) tệp · "+sizeText($0.bytes)} ?? "Chưa quét dữ liệu")
                if stats?.limited == true {Text("Thống kê giới hạn 5.000 mục.").font(.caption)}
                Text("Nhập tài liệu đã xuất hoặc chọn thư mục được phép trong Tệp. Bản sao không đồng bộ ngược vào ứng dụng nguồn.").font(.caption).foregroundColor(.secondary)
                Button {folders = false;picker = true} label:{Label("Nhập tập tin",systemImage:"square.and.arrow.down")}
                Button {folders = true;picker = true} label:{Label("Nhập thư mục từ Tệp",systemImage:"folder.badge.plus")}
                Toggle("Hiện tập tin ẩn",isOn:$hidden).onChange(of:hidden){_ in reload()}
                Button("Quét lại"){reload()}
            }.disabled(busy)
            Section(([group]+parts).joined(separator:"/")) {
                if !parts.isEmpty {Button("Thư mục cha"){parts.removeLast();reload()}.disabled(busy)}
                ForEach(rows.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)}) {item in
                    Button {
                        if item.directory {parts = item.components;query = "";reload()}
                        else {
                            do {
                                let root = try AppDataHub.directory(root:store.root,group:group)
                                let url = try FolderAccess.child(root,parts:item.components)
                                details = store.entry(url)
                            }catch{issue = error.localizedDescription}
                        }
                    } label:{
                        HStack {Label(item.name,systemImage:item.directory ? "folder":"doc");Spacer();if !item.directory{Text(sizeText(item.bytes)).font(.caption).foregroundColor(.secondary)}}
                    }
                }.disabled(busy)
                if rows.isEmpty && !busy {Text("Không có dữ liệu hiển thị trong nhóm này.").foregroundColor(.secondary)}
            }
            if busy{ProgressView("Đang xử lý…")}
            if let issue = issue{Text(issue).font(.caption)}
        }.navigationTitle(group).searchable(text:$query,prompt:"Tìm trong nhóm")
            .fileImporter(isPresented:$picker,allowedContentTypes:folders ? [.folder]:[.item],allowsMultipleSelection:false){result in
                do{if let url = try result.get().first{importFile(url)}}catch{issue = error.localizedDescription}
            }
            .sheet(item:$details,onDismiss:{reload()}){FileDetailsView(item:$0,root:store.root)}
            .onAppear{reload()}
    }
    private func reload(){
        guard !busy else{return}
        busy = true;rows = [];issue = nil
        let root = store.root,label = group,path = parts,show = hidden
        Task {
            let result = await Task.detached(priority:.utility){() -> Result<(AppDataListing,WorkspaceScan),Error> in
                Result {
                    let url = root.appendingPathComponent(AppDataHub.folderName,isDirectory:true).appendingPathComponent(label,isDirectory:true)
                    if !FileManager.default.fileExists(atPath:url.path) {return (AppDataListing(rows:[],limited:false),WorkspaceScan())}
                    let base = try AppDataHub.directory(root:root,group:label)
                    return (try AppDataBrowser.list(root:base,parts:path,showHidden:show),WorkspaceScan.read(root:base,limit:5000,showHidden:true))
                }
            }.value
            busy = false
            switch result{
            case .success(let value):rows = value.0.rows;stats = value.1;if value.0.limited{issue = "Danh sách giới hạn 2.000 mục."}
            case .failure(let error):stats = nil;issue = error.localizedDescription
            }
        }
    }
    private func importFile(_ url:URL){
        guard !busy else{return}
        busy = true;issue = nil
        let root = store.root,label = group
        Task {
            let result = await Task.detached(priority:.utility){Result{try AppDataHub.importCopy(url,root:root,group:label)}}.value
            busy = false
            switch result{
            case .success:parts = [];store.refresh();reload()
            case .failure(let error):issue = error.localizedDescription
            }
        }
    }
}
