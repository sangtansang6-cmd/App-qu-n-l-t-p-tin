import Foundation
import SwiftUI

struct StorageInventory {
    var total:Int64 = 0
    var files = 0
    var bytesByCategory:[FileCategory:Int64] = [:]
    var protectedBytes:Int64 = 0
    var large:[Entry] = []
    var oldPackages:[Entry] = []
    var duplicates = CleanerReport()
    var limited = false
    static func read(root:URL,now:Date = Date()) -> StorageInventory {
        let scan = WorkspaceScan.read(root:root,limit:20000,showHidden:true)
        var result = StorageInventory()
        result.limited = scan.limited || Task.isCancelled
        let cutoff = now.addingTimeInterval(-90*86400)
        for item in scan.entries where !item.folder {
            result.total += item.bytes;result.files += 1
            result.bytesByCategory[FileCategory.classify(item),default:0] += item.bytes
            if CleanerTools.eligible(item,root:root) {
                if item.bytes >= 10*1024*1024 { result.large.append(item) }
            } else { result.protectedBytes += item.bytes }
            if item.url.pathExtension.lowercased() == "sangfile",let date = item.date,date < cutoff {
                result.oldPackages.append(item)
            }
        }
        result.large.sort{ $0.bytes == $1.bytes ? $0.url.path < $1.url.path : $0.bytes > $1.bytes }
        result.oldPackages.sort{($0.date ?? .distantFuture) < ($1.date ?? .distantFuture)}
        if result.large.count > 200 || result.oldPackages.count > 200 { result.limited = true }
        result.large = Array(result.large.prefix(200));result.oldPackages = Array(result.oldPackages.prefix(200))
        result.duplicates = CleanerTools.scan(root:root,source:scan)
        return result
    }
    static func trashLarge(_ entries:[Entry],root:URL,recovery:RecoveryStore? = nil) throws -> (count:Int,bytes:Int64,skipped:Int) {
        let service = try recovery ?? RecoveryStore(root:root)
        var count = 0,skipped = 0
        var bytes:Int64 = 0
        var seen = Set<String>()
        for item in entries {
            do {
                guard seen.insert(item.url.standardizedFileURL.path).inserted,
                      item.bytes >= 10*1024*1024,CleanerTools.eligible(item,root:root),
                      try WorkbenchFiles.kind(item.url) == .typeRegular else { throw CleanerIssue.unsafe }
                let attrs = try FileManager.default.attributesOfItem(atPath:item.url.path)
                guard (attrs[.size] as? NSNumber)?.int64Value == item.bytes,
                      let date = attrs[.modificationDate] as? Date,let prior = item.date,
                      abs(date.timeIntervalSince(prior)) < 0.001 else { throw CleanerIssue.changed }
                try service.trash(item.url);count += 1;bytes += item.bytes
            } catch { skipped += 1 }
        }
        return (count,bytes,skipped)
    }
}

struct StorageOptimizerView:View {
    @ObservedObject var store:Workspace
    @State private var inventory:StorageInventory?
    @State private var selected:Set<URL> = []
    @State private var busy = false
    @State private var confirm = false
    @State private var message:String?
    @State private var job:Task<Void,Never>?
    @State private var details:Entry?
    private var selectedFiles:[Entry] { inventory?.large.filter{selected.contains($0.url)} ?? [] }
    var body:some View {
        List {
            Section("Tổng quan Workspace") {
                Button { reload() } label:{Label("Quét dung lượng và tệp trùng",systemImage:"arrow.clockwise")}
                    .disabled(busy)
                if busy { ProgressView("Đang xử lý…"); Button("Hủy quét"){job?.cancel()}.disabled(job == nil) }
                if let data = inventory {
                    Text(sizeText(data.total)).font(.system(size:34,weight:.bold,design:.rounded))
                    Text("\(data.files) tập tin đã quét").font(.caption)
                    LabeledContent("Dữ liệu không đề xuất dọn",value:sizeText(data.protectedBytes))
                    LabeledContent("Bản trùng có thể chuyển",value:sizeText(data.duplicates.potential))
                    if data.limited || data.duplicates.limited { Text("Kết quả giới hạn: 20.000 mục, 512 MiB băm, 200 tệp lớn/gói cũ.").font(.caption).foregroundColor(.secondary) }
                }
                if let message = message { Text(message).font(.footnote) }
            }
            if let data = inventory {
                Section("Phân loại dung lượng") {
                    ForEach(FileCategory.allCases.filter{ $0 != .all && $0 != .folders }) { category in
                        let bytes = data.bytesByCategory[category,default:0]
                        VStack(alignment:.leading,spacing:6) {
                            HStack { Text(category.rawValue);Spacer();Text(sizeText(bytes)).foregroundColor(.secondary) }
                            ProgressView(value:Double(bytes),total:Double(max(1,data.total)))
                        }
                    }
                }
                Section("Tệp lớn từ 10 MiB") {
                    if data.large.isEmpty { Text("Không có tệp đủ điều kiện.").font(.caption) }
                    ForEach(data.large) { item in
                        HStack {
                            Button {
                                if selected.contains(item.url){selected.remove(item.url)}else{selected.insert(item.url)}
                            } label:{
                                Image(systemName:selected.contains(item.url) ? "checkmark.circle.fill":"circle").foregroundColor(.accentColor)
                            }.buttonStyle(.borderless).accessibilityLabel("Chọn "+item.name)
                            Button { details = item } label:{
                                VStack(alignment:.leading) {
                                    Text(item.name).foregroundColor(.primary)
                                    Text(store.relative(item.url)).font(.caption2).foregroundColor(.secondary).lineLimit(2)
                                }
                            }.buttonStyle(.plain)
                            Spacer();Text(sizeText(item.bytes)).font(.caption)
                        }
                    }
                    LabeledContent("Đã chọn",value:sizeText(selectedFiles.reduce(0){$0+$1.bytes}))
                    Button("Chuyển tệp đã chọn vào thùng rác",role:.destructive){confirm = true}
                        .disabled(selectedFiles.isEmpty || busy)
                    Text("Không chọn tự động. Di chuyển vào thùng rác chưa giải phóng bộ nhớ thiết bị; có thể khôi phục.").font(.caption).foregroundColor(.secondary)
                }
                Section("Gói .sangfile cũ hơn 90 ngày") {
                    if data.oldPackages.isEmpty { Text("Không tìm thấy gói cũ trong phạm vi quét.").font(.caption) }
                    ForEach(data.oldPackages) { item in
                        Button { details = item } label:{
                            HStack { VStack(alignment:.leading) {
                                Text(item.name)
                                if let date = item.date {Text(date.formatted(date:.abbreviated,time:.omitted)).font(.caption)}
                            };Spacer();Text(sizeText(item.bytes)).font(.caption) }
                        }
                    }
                    Text("Chỉ thống kê gói cũ. Không tự động xóa gói hoặc bản sao lưu.").font(.caption).foregroundColor(.secondary)
                }
            }
            Section("Công cụ dọn dẹp") {
                NavigationLink { SmartCleanerView(store:store) } label:{Label("Tệp trùng lặp SHA-256",systemImage:"doc.on.doc")}
                NavigationLink { AppStorageManagerView(store:store) } label:{Label("Cache và bộ nhớ tạm",systemImage:"internaldrive")}
                Text("Xóa vĩnh viễn là thao tác riêng trong tab Khôi phục. Không truy cập dữ liệu riêng của ứng dụng khác.").font(.caption).foregroundColor(.secondary)
            }
        }.navigationTitle("Tối ưu dung lượng")
            .sheet(item:$details,onDismiss:{ if !busy { reload() } }) { FileDetailsView(item:$0,root:store.root) }
            .confirmationDialog("Chuyển các tệp lớn đã chọn vào thùng rác?",isPresented:$confirm,titleVisibility:.visible){
                Button("Chuyển vào thùng rác",role:.destructive){trash()}
                Button("Hủy",role:.cancel){}
            }
            .onAppear { if inventory == nil && !busy {reload()} }
    }
    private func reload() {
        guard !busy else{return}
        busy = true;selected = [];message = nil;inventory = nil
        let root = store.root
        job = Task {
            let worker = Task.detached(priority:.utility){StorageInventory.read(root:root)}
            let data = await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
            if !Task.isCancelled {inventory = data}else{message = "Đã hủy quét."}
            busy = false;job = nil
        }
    }
    private func trash() {
        guard !busy,!selectedFiles.isEmpty else{return}
        busy = true;message = nil
        let root = store.root,items = selectedFiles
        DispatchQueue.global(qos:.utility).async {
            let result = Result{try StorageInventory.trashLarge(items,root:root)}
            DispatchQueue.main.async {
                busy = false;selected = [];inventory = nil;store.refresh()
                switch result {
                case .success(let r):message = "Đã chuyển \(r.count) tệp (\(sizeText(r.bytes))) vào thùng rác, bỏ qua \(r.skipped). Chưa giải phóng dung lượng thiết bị."
                case .failure(let error):message = error.localizedDescription
                }
            }
        }
    }
}
