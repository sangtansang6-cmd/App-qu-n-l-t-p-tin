import Foundation
import SwiftUI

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
