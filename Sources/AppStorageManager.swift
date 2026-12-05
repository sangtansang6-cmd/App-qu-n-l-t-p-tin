import SwiftUI
import Foundation

struct LocalCacheSnapshot {
    let directory:URL
    let entries:[Entry]
    let limited:Bool
    var bytes:Int64 { entries.reduce(0){$0+$1.bytes} }
}
struct LocalCacheResult {
    var count = 0
    var bytes:Int64 = 0
    var skipped = 0
}
enum LocalAppCache {
    static let fm = FileManager.default
    static func root() throws -> URL {
        try CleanerTools.cacheDirectory()
    }
    static func inspect(_ directory:URL) throws -> LocalCacheSnapshot {
        guard try WorkbenchFiles.kind(directory) == .typeDirectory else { throw WorkbenchError.unsupported }
        let scan = WorkspaceScan.read(root:directory,limit:5000,showHidden:true)
        return LocalCacheSnapshot(directory:directory,entries:scan.entries.filter{!$0.folder && WorkbenchFiles.within($0.url,directory)},limited:scan.limited)
    }
    static func clean(_ snapshot:LocalCacheSnapshot,allowedDirectory:URL) throws -> LocalCacheResult {
        guard snapshot.directory.standardizedFileURL.resolvingSymlinksInPath() == allowedDirectory.standardizedFileURL.resolvingSymlinksInPath(),
              try WorkbenchFiles.kind(allowedDirectory) == .typeDirectory else { throw CleanerIssue.unsafe }
        var result = LocalCacheResult()
        for entry in snapshot.entries {
            do {
                guard !entry.folder,WorkbenchFiles.within(entry.url,allowedDirectory),try WorkbenchFiles.kind(entry.url) == .typeRegular else { result.skipped += 1;continue }
                let values = try entry.url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey,.isSymbolicLinkKey])
                guard values.isSymbolicLink != true,Int64(values.fileSize ?? -1) == entry.bytes,values.contentModificationDate == entry.date else { result.skipped += 1;continue }
                try fm.removeItem(at:entry.url)
                result.count += 1; result.bytes += entry.bytes
            } catch { result.skipped += 1 }
        }
        return result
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
    @State private var snapshot:LocalCacheSnapshot?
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
                Label("Bộ nhớ đệm riêng",systemImage:"internaldrive")
                if let snapshot = snapshot {
                    LabeledContent("Dung lượng đã quét",value:sizeText(snapshot.bytes))
                    LabeledContent("Số tệp cache",value:String(snapshot.entries.count))
                    if snapshot.limited { Text("Kết quả giới hạn 5.000 mục.").font(.caption) }
                    Button("Xóa cache đã quét",role:.destructive) { confirm = true }.disabled(snapshot.entries.isEmpty)
                }
                Button("Quét cache") { scan() }
                Text("Chỉ xóa tệp trong thư mục cache riêng SangFileGeneratedCache. Không xóa tài liệu, gói, bản tải xuống, thiết lập hoặc sao lưu.").font(.caption).foregroundColor(.secondary)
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
                Text("Để quản lý dung lượng của ứng dụng khác: mở Cài đặt → Cài đặt chung → Dung lượng iPhone. Dùng tùy chọn dọn cache trong từng ứng dụng nếu có. Gỡ bỏ ứng dụng và xóa ứng dụng là hai thao tác khác nhau; kiểm tra dữ liệu trước khi thực hiện.").font(.footnote)
            }
            if busy { ProgressView("Đang xử lý…") }
            if let result = result { Section("Kết quả") { Text(result) } }
        }.navigationTitle("Ứng dụng & bộ nhớ").navigationBarTitleDisplayMode(.inline)
            .disabled(busy)
            .sheet(isPresented:$showSources) { ConnectedFoldersView(store:store) }
            .sheet(item:$openSource) { source in ConnectedFoldersView(store:store,initialSource:source) }
            .confirmationDialog("Xóa bộ nhớ đệm riêng đã quét?",isPresented:$confirm,titleVisibility:.visible) {
                Button("Xóa cache",role:.destructive) { clear() }
                Button("Hủy",role:.cancel) {}
            }
            .onAppear { if snapshot == nil && !busy { scan() } }
            .interactiveDismissDisabled(busy)
    }
    private func scan() {
        guard !busy else{return};busy = true; result = nil
        DispatchQueue.global(qos:.utility).async {
            let output = Result { try LocalAppCache.inspect(LocalAppCache.root()) }
            DispatchQueue.main.async { busy = false; switch output {case .success(let value):snapshot = value;case .failure(let error):result = error.localizedDescription} }
        }
    }
    private func clear() {
        guard let snapshot = snapshot,!busy else{return};busy = true
        DispatchQueue.global(qos:.utility).async {
            let output = Result { () -> (LocalCacheResult,LocalCacheSnapshot) in
                let dir = try LocalAppCache.root()
                let removed = try LocalAppCache.clean(snapshot,allowedDirectory:dir)
                return (removed,try LocalAppCache.inspect(dir))
            }
            DispatchQueue.main.async {
                busy = false
                switch output {
                case .success(let value):self.snapshot = value.1;result = "Đã xóa \(value.0.count) tệp (\(sizeText(value.0.bytes))); bỏ qua \(value.0.skipped) tệp."
                case .failure(let error):result = error.localizedDescription
                }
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
