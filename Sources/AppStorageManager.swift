import SwiftUI
import Foundation

struct LocalCacheSnapshot {
    let directory:URL
    let entries:[Entry]
    let fingerprints:[URL:CacheFingerprint]
    let limited:Bool
    var bytes:Int64 { entries.reduce(0){$0+$1.bytes} }
    func selecting(_ urls:Set<URL>) -> LocalCacheSnapshot {
        LocalCacheSnapshot(directory:directory,entries:entries.filter{urls.contains($0.url)},fingerprints:fingerprints.filter{urls.contains($0.key)},limited:limited)
    }
}
struct LocalCacheResult {
    var count = 0
    var bytes:Int64 = 0
    var skipped = 0
}
struct CacheFingerprint: Equatable {
    let bytes:Int64
    let modified:Date?
    let inode:UInt64
    let device:UInt64
    let hash:String
}
enum LocalAppCache {
    static let fm = FileManager.default
    static func root() throws -> URL {
        try CleanerTools.cacheDirectory()
    }
    static func appCacheRoot() throws -> URL {
        try fm.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
    }
    // Framework-managed caches may contain databases open by the OS. Use public
    // URLCache APIs for HTTP caches; do not remove their backing files directly.
    static func managed(_ url:URL,under root:URL) -> Bool {
        let prefix = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard path.hasPrefix(prefix) else { return true }
        let components = path.dropFirst(prefix.count).split(separator:"/").map{$0.lowercased()}
        return components.contains{ $0.hasPrefix("com.apple.") || $0.contains("webkit") ||
            $0.contains("nsurlsession") || $0.contains("urlcache") || $0.contains("cfnetwork") ||
            $0 == "cache.db" || $0 == "cache.db-wal" || $0 == "cache.db-shm" ||
            $0.hasSuffix(".sqlite") || $0.hasSuffix(".sqlite-wal") || $0.hasSuffix(".sqlite-shm") ||
            $0.hasSuffix(".db") || $0.hasSuffix(".db-wal") || $0.hasSuffix(".db-shm") }
    }
    static func inspect(_ directory:URL,excludeManaged:Bool = false) throws -> LocalCacheSnapshot {
        guard try WorkbenchFiles.kind(directory) == .typeDirectory else { throw WorkbenchError.unsupported }
        let scan = WorkspaceScan.read(root:directory,limit:5000,showHidden:true)
        var entries:[Entry] = []
        var fingerprints:[URL:CacheFingerprint] = [:]
        var remaining:Int64 = 512*1024*1024
        var limited = scan.limited
        for entry in scan.entries where !entry.folder && WorkbenchFiles.within(entry.url,directory) {
            if excludeManaged && managed(entry.url,under:directory) { continue }
            do {
                let stamp = try metadata(entry.url)
                guard stamp.bytes <= remaining else { limited = true; continue }
                remaining -= stamp.bytes
                let fingerprint = try fingerprint(entry.url,initial:stamp)
                entries.append(Entry(url:entry.url,folder:false,bytes:fingerprint.bytes,date:fingerprint.modified))
                fingerprints[entry.url] = fingerprint
            } catch { limited = true }
        }
        return LocalCacheSnapshot(directory:directory,entries:entries,fingerprints:fingerprints,limited:limited)
    }
    private struct Metadata:Equatable {
        let bytes:Int64
        let modified:Date?
        let inode:UInt64
        let device:UInt64
    }
    private static func metadata(_ url:URL) throws -> Metadata {
        // FileManager reads fresh attributes; URL resource values may be cached.
        let attrs = try fm.attributesOfItem(atPath:url.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
              let bytes = (attrs[.size] as? NSNumber)?.int64Value,
              let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value,
              let device = (attrs[.systemNumber] as? NSNumber)?.uint64Value,
              bytes >= 0 else { throw CleanerIssue.unsafe }
        return Metadata(bytes:bytes,modified:attrs[.modificationDate] as? Date,inode:inode,device:device)
    }
    private static func fingerprint(_ url:URL,initial:Metadata) throws -> CacheFingerprint {
        let hash = try WorkbenchFiles.digest(url)
        guard try metadata(url) == initial else { throw CleanerIssue.changed }
        return CacheFingerprint(bytes:initial.bytes,modified:initial.modified,inode:initial.inode,device:initial.device,hash:hash)
    }
    static func clean(_ snapshot:LocalCacheSnapshot,allowedDirectory:URL,excludeManaged:Bool = false) throws -> LocalCacheResult {
        guard snapshot.directory.standardizedFileURL.resolvingSymlinksInPath() == allowedDirectory.standardizedFileURL.resolvingSymlinksInPath(),
              try WorkbenchFiles.kind(allowedDirectory) == .typeDirectory else { throw CleanerIssue.unsafe }
        var result = LocalCacheResult()
        for entry in snapshot.entries {
            do {
                guard !entry.folder,WorkbenchFiles.within(entry.url,allowedDirectory),(!excludeManaged || !managed(entry.url,under:allowedDirectory)),try WorkbenchFiles.kind(entry.url) == .typeRegular else { result.skipped += 1;continue }
                guard let expected = snapshot.fingerprints[entry.url] else { result.skipped += 1; continue }
                let current = try metadata(entry.url)
                guard current.bytes == expected.bytes, current.modified == expected.modified,
                      current.inode == expected.inode, current.device == expected.device,
                      try fingerprint(entry.url,initial:current) == expected,
                      WorkbenchFiles.within(entry.url,allowedDirectory) else { result.skipped += 1;continue }
                try fm.removeItem(at:entry.url)
                result.count += 1; result.bytes += entry.bytes
            } catch { result.skipped += 1 }
        }
        return result
    }
}
struct DeviceStorageReading {
    let capacity:Int64
    let free:Int64
    static func read(_ path:URL) throws -> DeviceStorageReading {
        let values = try FileManager.default.attributesOfFileSystem(forPath:path.path)
        guard let capacity = (values[.systemSize] as? NSNumber)?.int64Value,
              let free = (values[.systemFreeSize] as? NSNumber)?.int64Value,
              capacity > 0,free >= 0,free <= capacity else { throw WorkbenchError.unsupported }
        return DeviceStorageReading(capacity:capacity,free:free)
    }
}
struct StorageProSnapshot {
    let cache:LocalCacheSnapshot
    let allCache:WorkspaceScan
    let temporary:WorkspaceScan
    let disk:DeviceStorageReading?
    let httpDisk:Int64
    let httpMemory:Int64
    static func read(root:URL) throws -> StorageProSnapshot {
        let dir = try LocalAppCache.appCacheRoot()
        return StorageProSnapshot(cache:try LocalAppCache.inspect(dir,excludeManaged:true),
            allCache:WorkspaceScan.read(root:dir,limit:5000,showHidden:true),
            temporary:WorkspaceScan.read(root:FileManager.default.temporaryDirectory,limit:5000,showHidden:true),
            disk:try? DeviceStorageReading.read(root),
            httpDisk:Int64(URLCache.shared.currentDiskUsage),
            httpMemory:Int64(URLCache.shared.currentMemoryUsage))
    }
}
struct SharedFolderSummary {
    let files:Int
    let folders:Int
    let bytes:Int64
    let limited:Bool
}
extension FolderAccess {
    static func summary(_ source:FolderSource) throws -> SharedFolderSummary {
        try withSource(source) { root in
            var err:NSError?
            var result:SharedFolderSummary?
            NSFileCoordinator().coordinate(readingItemAt:root,options:[],error:&err) { readable in
                let scan = WorkspaceScan.read(root:readable,limit:5000,showHidden:true)
                let folders = scan.entries.filter{$0.folder}.count
                result = SharedFolderSummary(files:scan.entries.count-folders,folders:folders,bytes:scan.bytes,limited:scan.limited)
            }
            if let err = err { throw err }
            guard let result = result else { throw FolderSourceError.invalid }
            return result
        }
    }
}
struct AppStorageManagerView:View {
    @ObservedObject var store:Workspace
    @AppStorage("SangFile.ConnectedFolders.v1") private var saved = Data()
    @State private var storage:StorageProSnapshot?
    @State private var selected:Set<URL> = []
    @State private var showCacheFiles = false
    @State private var confirmHTTP = false
    private var snapshot:LocalCacheSnapshot? { storage?.cache }
    @State private var summaries:[UUID:SharedFolderSummary] = [:]
    @State private var sourceErrors:[UUID:String] = [:]
    @State private var openSource:FolderSource?
    @State private var showSources = false
    @State private var confirm = false
    @State private var busy = false
    @State private var result:String?
    private var sources:[FolderSource] { (try? JSONDecoder().decode([FolderSource].self,from:saved)) ?? [] }
    var body:some View {
        List {
            Section("SangFile Pro") {
                Label("Bộ nhớ đệm riêng (Library/Caches)",systemImage:"internaldrive")
                if let storage = storage {
                    LabeledContent("Tổng cache đã quét",value:sizeText(storage.allCache.bytes))
                    LabeledContent("Tệp có thể chọn",value:sizeText(storage.cache.bytes))
                    LabeledContent("Dữ liệu tạm đã quét",value:sizeText(storage.temporary.bytes))
                    if storage.allCache.limited || storage.temporary.limited { Text("Thống kê giới hạn 5.000 mục mỗi khu vực.").font(.caption) }
                    Text("Dữ liệu tạm có thể đang được xử lý, chỉ thống kê; không tự xóa bản tải xuống hoặc vùng tạm đang hoạt động.").font(.caption).foregroundColor(.secondary)
                    LabeledContent("HTTP cache trên đĩa",value:sizeText(storage.httpDisk))
                    LabeledContent("HTTP cache trong RAM",value:sizeText(storage.httpMemory))
                    Button("Dọn HTTP cache của SangFile",role:.destructive) { confirmHTTP = true }
                        .disabled(storage.httpDisk == 0 && storage.httpMemory == 0)
                }
                if let snapshot = snapshot {
                    LabeledContent("Dung lượng đã quét",value:sizeText(snapshot.bytes))
                    LabeledContent("Số tệp cache",value:String(snapshot.entries.count))
                    if snapshot.limited { Text("Kết quả có thể chưa đầy đủ: giới hạn 5.000 mục, 512 MB dữ liệu xác minh hoặc tệp không đọc được.").font(.caption) }
                    if snapshot.entries.isEmpty { Text("Không có tệp cache đủ điều kiện dọn.").font(.caption).foregroundColor(.secondary) }
                    else {
                        Toggle("Xem danh sách cache",isOn:$showCacheFiles)
                        if showCacheFiles {
                            Button("Chọn tất cả \(snapshot.entries.count) tệp") { selected = Set(snapshot.entries.map{$0.url}) }
                            Button("Bỏ chọn tất cả") { selected = [] }
                            ForEach(snapshot.entries) { item in
                                Button {
                                    if selected.contains(item.url) { selected.remove(item.url) } else { selected.insert(item.url) }
                                } label:{
                                    HStack {
                                        Image(systemName:selected.contains(item.url) ? "checkmark.circle.fill":"circle")
                                        VStack(alignment:.leading) {
                                            Text(item.name).font(.subheadline)
                                            Text(item.url.path.replacingOccurrences(of:snapshot.directory.path+"/",with:"")).font(.caption2).lineLimit(2)
                                        }
                                        Spacer()
                                        Text(sizeText(item.bytes)).font(.caption)
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                        LabeledContent("Đã chọn",value:"\(selected.count) tệp · "+sizeText(snapshot.selecting(selected).bytes))
                        Button("Xóa cache đã chọn",role:.destructive) { confirm = true }.disabled(selected.isEmpty)
                    }
                }
                Button("Quét cache") { scan() }
                Text("Chỉ xóa tệp đã chọn trong Library/Caches riêng của SangFile, kiểm tra SHA-256 trước khi xóa. Bỏ qua cache cơ sở dữ liệu và cache do framework quản lý. Không xóa Workspace, tài liệu, bản tải xuống, cấu hình hoặc sao lưu.").font(.caption).foregroundColor(.secondary)
            }
            Section("Thư mục ứng dụng chia sẻ") {
                Button { showSources = true } label:{Label("Thêm nguồn từ Tệp",systemImage:"folder.badge.plus")}
                if sources.isEmpty { Text("Chưa cấp quyền thư mục. Trong Tệp, chọn một thư mục tài liệu được ứng dụng chia sẻ.").font(.caption).foregroundColor(.secondary) }
                ForEach(sources) { source in
                    VStack(alignment:.leading,spacing:8) {
                        Button { openSource = source } label:{Label(source.name,systemImage:"folder.fill")}
                        if let summary = summaries[source.id] {
                            Text("\(summary.files) tệp · \(summary.folders) thư mục · \(sizeText(summary.bytes))"+(summary.limited ? " (giới hạn quét)" : "")).font(.caption).foregroundColor(.secondary)
                        }
                        if let error = sourceErrors[source.id] { Text(error).font(.caption).foregroundColor(.secondary) }
                        Button("Thống kê thư mục") { inspect(source) }.buttonStyle(.bordered)
                    }.padding(.vertical,4)
                }
                Text("Tên hiển thị là tên thư mục được chọn, không phải danh sách ứng dụng đã cài. Nguồn bên ngoài chỉ đọc; không tự xóa cache của ứng dụng khác.").font(.caption).foregroundColor(.secondary)
            }
            Section("Bộ nhớ iPhone") {
                if let disk = storage?.disk {
                    LabeledContent("Dung lượng hệ thống báo cáo",value:sizeText(disk.capacity))
                    LabeledContent("Dung lượng còn trống",value:sizeText(disk.free))
                    ProgressView(value:Double(disk.capacity-disk.free),total:Double(disk.capacity))
                    Text("Số liệu từ hệ thống tập tin; có thể khác màn hình Dung lượng iPhone.").font(.caption).foregroundColor(.secondary)
                }
                Text("Để quản lý dung lượng của ứng dụng khác: mở Cài đặt → Cài đặt chung → Dung lượng iPhone. Dùng tùy chọn dọn cache trong từng ứng dụng nếu có. Gỡ bỏ ứng dụng và xóa ứng dụng là hai thao tác khác nhau; kiểm tra dữ liệu trước khi thực hiện.").font(.footnote)
            }
            if busy { ProgressView("Đang xử lý…") }
            if let result = result { Section("Kết quả") { Text(result) } }
        }.navigationTitle("Ứng dụng & bộ nhớ").navigationBarTitleDisplayMode(.inline)
            .disabled(busy)
            .sheet(isPresented:$showSources) { ConnectedFoldersView(store:store) }
            .sheet(item:$openSource) { source in ConnectedFoldersView(store:store,initialSource:source) }
            .confirmationDialog("Xóa \(selected.count) tệp cache đã chọn?",isPresented:$confirm,titleVisibility:.visible) {
                Button("Xóa cache",role:.destructive) { clear() }
                Button("Hủy",role:.cancel) {}
            }
            .confirmationDialog("Dọn HTTP cache của SangFile?",isPresented:$confirmHTTP,titleVisibility:.visible) {
                Button("Dọn HTTP cache",role:.destructive) { clearHTTP() }
                Button("Hủy",role:.cancel) {}
            }
            .onAppear { if snapshot == nil && !busy { scan() } }
            .interactiveDismissDisabled(busy)
    }
    private func scan() {
        guard !busy else{return};busy = true; result = nil;selected = [];storage = nil
        let root = store.root
        DispatchQueue.global(qos:.utility).async {
            let output = Result { try StorageProSnapshot.read(root:root) }
            DispatchQueue.main.async { busy = false; switch output {case .success(let value):storage = value;case .failure(let error):result = error.localizedDescription} }
        }
    }
    private func clear() {
        guard let snapshot = snapshot,!busy,!selected.isEmpty else{return}
        let chosen = snapshot.selecting(selected)
        let root = store.root
        busy = true
        DispatchQueue.global(qos:.utility).async {
            let before = try? DeviceStorageReading.read(root)
            let output = Result { try LocalAppCache.clean(chosen,allowedDirectory:LocalAppCache.appCacheRoot(),excludeManaged:true) }
            let after = try? StorageProSnapshot.read(root:root)
            DispatchQueue.main.async {
                busy = false; selected = []; storage = after
                switch output {
                case .success(let value):
                    result = "Đã xóa \(value.count) tệp, tổng kích thước \(sizeText(value.bytes)); bỏ qua \(value.skipped) tệp."
                    if let before = before,let free = after?.disk?.free {
                        let delta = free-before.free
                        result = (result ?? "") + "\nThay đổi dung lượng trống quan sát được: "+(delta >= 0 ? "+" : "−")+sizeText(abs(delta))+". Có thể bị ảnh hưởng bởi hoạt động hệ thống."
                    }
                case .failure(let error):result = error.localizedDescription
                }
            }
        }
    }
    private func clearHTTP() {
        guard !busy else{return}
        busy = true
        let root = store.root
        DispatchQueue.global(qos:.utility).async {
            let cache = URLCache.shared
            let before = Int64(cache.currentDiskUsage)
            cache.removeAllCachedResponses()
            let after = try? StorageProSnapshot.read(root:root)
            let remaining = Int64(cache.currentDiskUsage)
            DispatchQueue.main.async {
                busy = false;storage = after;selected = []
                result = "HTTP cache trên đĩa: "+sizeText(before)+" → "+sizeText(remaining)+". Không xóa dữ liệu đăng nhập hoặc tài liệu."
            }
        }
    }
    private func inspect(_ source:FolderSource) {
        guard !busy else{return};busy = true
        DispatchQueue.global(qos:.utility).async {
            let output = Result { try FolderAccess.summary(source) }
            DispatchQueue.main.async { busy = false; switch output {case .success(let value):summaries[source.id] = value;sourceErrors[source.id] = nil;case .failure(let error):summaries[source.id] = nil;sourceErrors[source.id] = error.localizedDescription} }
        }
    }
}
