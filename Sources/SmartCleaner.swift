import Foundation
import SwiftUI

struct DuplicateGroup: Identifiable {
    let hash: String
    let bytes: Int64
    let entries: [Entry]
    var id: String { hash }
    var potential: Int64 { bytes * Int64(max(0,entries.count-1)) }
}
struct CleanerReport {
    var groups:[DuplicateGroup] = []
    var examined = 0
    var hashedBytes:Int64 = 0
    var limited = false
    var errors = 0
    var potential:Int64 { groups.reduce(0) { $0+$1.potential } }
}
enum CleanerIssue: LocalizedError {
    case changed, unsafe, noKeeper
    var errorDescription:String? {
        switch self {
        case .changed: return "Tệp đã thay đổi sau khi quét. Hãy quét lại."
        case .unsafe: return "Không thể xử lý đường dẫn này."
        case .noKeeper: return "Cần giữ lại ít nhất một bản giống hệt."
        }
    }
}
enum CleanerTools {
    static let hashBudget:Int64 = 512*1024*1024
    static let fm = FileManager.default
    static func eligible(_ item:Entry,root:URL) -> Bool {
        guard !item.folder,item.bytes > 0,WorkbenchFiles.within(item.url,root) else { return false }
        let path = item.url.standardizedFileURL.path
        let components = path.split(separator:"/")
        // Backups and hidden files may be needed by another feature.
        return !components.contains(where:{$0.hasPrefix(".") || $0 == "External Backups"}) && !item.name.lowercased().hasSuffix(".bak")
    }
    static func currentHash(_ entry:Entry,root:URL) throws -> String {
        guard eligible(entry,root:root),
              try WorkbenchFiles.kind(entry.url) == .typeRegular else { throw CleanerIssue.unsafe }
        let values = try entry.url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey,.isSymbolicLinkKey])
        guard values.isSymbolicLink != true,Int64(values.fileSize ?? -1) == entry.bytes else { throw CleanerIssue.changed }
        return try WorkbenchFiles.digest(entry.url)
    }
    static func scan(root:URL,budget:Int64 = hashBudget) -> CleanerReport {
        let source = WorkspaceScan.read(root:root,limit:20000,showHidden:false)
        var result = CleanerReport()
        result.limited = source.limited
        let candidates = source.entries.filter { eligible($0,root:root) }
        result.examined = candidates.count
        let bySize = Dictionary(grouping:candidates,by:{$0.bytes})
        for (size,items) in bySize.sorted(by:{$0.key < $1.key}) where items.count > 1 {
            if Task.isCancelled { result.limited = true; break }
            var hashes:[String:[Entry]] = [:]
            for item in items {
                guard size <= max(0,budget-result.hashedBytes) else { result.limited = true; break }
                result.hashedBytes += size
                do {
                    let hash = try currentHash(item,root:root)
                    hashes[hash,default:[]].append(item)
                } catch { result.errors += 1 }
            }
            for (hash,entries) in hashes where entries.count > 1 {
                result.groups.append(DuplicateGroup(hash:hash,bytes:size,entries:entries.sorted{$0.url.path < $1.url.path}))
            }
            if result.groups.count >= 500 { result.limited = true; break }
        }
        result.groups.sort { $0.potential > $1.potential }
        if result.groups.count > 500 { result.groups = Array(result.groups.prefix(500)); result.limited = true }
        return result
    }
    static func trashDuplicates(_ group:DuplicateGroup,selection:Set<URL>,root:URL,recovery:RecoveryStore? = nil) throws -> Int {
        let selected = group.entries.filter{selection.contains($0.url)}
        let keepers = group.entries.filter{!selection.contains($0.url)}
        guard !selected.isEmpty,!keepers.isEmpty else { throw CleanerIssue.noKeeper }
        // Recheck all copies before modifying anything. Do not touch backups.
        for item in selected+keepers {
            guard try currentHash(item,root:root) == group.hash else { throw CleanerIssue.changed }
        }
        let service = try recovery ?? RecoveryStore(root:root)
        var count = 0
        for item in selected {
            guard let keeper = keepers.first, try currentHash(keeper,root:root) == group.hash,
                  try currentHash(item,root:root) == group.hash else { throw CleanerIssue.changed }
            try service.trash(item.url)
            count += 1
        }
        return count
    }
    static func cacheDirectory() throws -> URL {
        let base = try fm.url(for:.cachesDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let dir = base.appendingPathComponent("SangFileGeneratedCache",isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        return dir
    }
    static func cacheFiles(in directory:URL) throws -> [Entry] {
        let scan = WorkspaceScan.read(root:directory,limit:5000,showHidden:true)
        return scan.entries.filter{!$0.folder && WorkbenchFiles.within($0.url,directory)}
    }
    static func clearCache(_ files:[Entry],directory:URL) throws -> Int {
        var count = 0
        for item in files {
            guard WorkbenchFiles.within(item.url,directory),try WorkbenchFiles.kind(item.url) == .typeRegular else { continue }
            let values = try item.url.resourceValues(forKeys:[.fileSizeKey,.contentModificationDateKey,.isSymbolicLinkKey])
            guard values.isSymbolicLink != true,Int64(values.fileSize ?? -1) == item.bytes,values.contentModificationDate == item.date else { continue }
            try fm.removeItem(at:item.url); count += 1
        }
        return count
    }
}
struct SmartCleanerView: View {
    @ObservedObject var store:Workspace
    @State private var report:CleanerReport?
    @State private var cache:[Entry] = []
    @State private var cacheRoot:URL?
    @State private var selection:Set<URL> = []
    @State private var busy = false
    @State private var confirm = false
    @State private var confirmCache = false
    @State private var issue:String?
    var body: some View {
        List {
            Section("Phân tích Workspace") {
                Button { scan() } label:{Label("Quét tập tin trùng lặp",systemImage:"magnifyingglass")}
                if let result = report {
                    LabeledContent("Tệp đã xét",value:String(result.examined))
                    LabeledContent("Nhóm trùng nội dung",value:String(result.groups.count))
                    LabeledContent("Dung lượng có thể thu hồi",value:sizeText(result.potential))
                    if result.limited { Text("Quét giới hạn 20.000 mục, 512 MB dữ liệu băm, 500 nhóm.").font(.caption).foregroundColor(.secondary) }
                    if result.errors > 0 { Text("\(result.errors) tệp không đọc được hoặc đã thay đổi.").font(.caption) }
                }
            }
            if let result = report {
                Section("Tập tin giống nhau") {
                    if result.groups.isEmpty { Text("Không tìm thấy bản trùng trong phạm vi quét.").foregroundColor(.secondary) }
                    ForEach(result.groups) { group in
                        VStack(alignment:.leading,spacing:10) {
                            Text("\(group.entries.count) bản · "+sizeText(group.bytes)+" mỗi bản").font(.headline)
                            ForEach(group.entries) { item in
                                Button { toggle(item,group:group) } label:{
                                    HStack {
                                        Image(systemName:selection.contains(item.url) ? "checkmark.circle.fill":"circle").foregroundColor(.blue)
                                        VStack(alignment:.leading) {
                                            Text(item.name).foregroundColor(.primary)
                                            Text(store.relative(item.url)).font(.caption2).foregroundColor(.secondary).lineLimit(2)
                                        }
                                    }
                                }.buttonStyle(.plain)
                            }
                        }.padding(.vertical,5)
                    }
                    Button(role:.destructive) { confirm = true } label:{Label("Chuyển \(selection.count) bản vào thùng rác",systemImage:"trash")}.disabled(selection.isEmpty)
                    Text("Không chọn sẵn tệp. Mỗi nhóm phải giữ lại ít nhất một bản; xác minh SHA-256 trước khi chuyển. Dung lượng chỉ được giải phóng khi bạn xóa vĩnh viễn trong Khôi phục.").font(.caption).foregroundColor(.secondary)
                }
            }
            Section("Cache riêng của SangFile") {
                LabeledContent("Cache đã quét",value:sizeText(cache.reduce(0){$0+$1.bytes}))
                Button("Dọn cache đã quét",role:.destructive) { confirmCache = true }.disabled(cache.isEmpty)
                Text("Chỉ dọn SangFileGeneratedCache; không đụng đến dữ liệu tạm của hệ thống, ứng dụng khác hay bản sao lưu.").font(.caption).foregroundColor(.secondary)
            }
            if busy { ProgressView("Đang xử lý…") }
            if let issue = issue { Section("Kết quả") { Text(issue) } }
        }.disabled(busy).navigationTitle("Smart Cleaner")
            .confirmationDialog("Chuyển các bản đã chọn vào thùng rác?",isPresented:$confirm,titleVisibility:.visible) {
                Button("Chuyển vào thùng rác",role:.destructive) { cleanDuplicates() }
                Button("Hủy",role:.cancel) {}
            }
            .confirmationDialog("Xóa cache riêng đã quét?",isPresented:$confirmCache,titleVisibility:.visible) {
                Button("Xóa cache",role:.destructive) { cleanCache() }
                Button("Hủy",role:.cancel) {}
            }
            .interactiveDismissDisabled(busy)
    }
    private func toggle(_ item:Entry,group:DuplicateGroup) {
        if selection.contains(item.url) { selection.remove(item.url); return }
        guard group.entries.filter({selection.contains($0.url)}).count < group.entries.count-1 else { issue = CleanerIssue.noKeeper.localizedDescription; return }
        selection.insert(item.url)
    }
    private func scan() {
        guard !busy else { return }
        busy = true; issue = nil; selection = []; report = nil
        let root = store.root
        DispatchQueue.global(qos:.utility).async {
            let result = CleanerTools.scan(root:root)
            let cacheResult = Result { () -> (URL,[Entry]) in
                let dir = try CleanerTools.cacheDirectory()
                return (dir,try CleanerTools.cacheFiles(in:dir))
            }
            DispatchQueue.main.async {
                report = result; busy = false
                switch cacheResult {
                case .success(let value): cacheRoot = value.0; cache = value.1
                case .failure(let error): issue = error.localizedDescription
                }
            }
        }
    }
    private func cleanDuplicates() {
        guard let report = report,!busy else { return }
        let root = store.root, chosen = selection
        busy = true; issue = nil
        DispatchQueue.global(qos:.userInitiated).async {
            var count = 0, errors = 0
            for group in report.groups where group.entries.contains(where:{chosen.contains($0.url)}) {
                do { count += try CleanerTools.trashDuplicates(group,selection:chosen,root:root) }
                catch { errors += 1 }
            }
            DispatchQueue.main.async {
                busy = false; selection = []; self.report = nil; store.refresh()
                issue = "Đã chuyển \(count) bản vào thùng rác."+(errors > 0 ? " \(errors) nhóm gặp lỗi, hãy kiểm tra thùng rác và quét lại." : "")
            }
        }
    }
    private func cleanCache() {
        guard let directory = cacheRoot,!busy else { return }
        let files = cache
        busy = true
        DispatchQueue.global(qos:.utility).async {
            let result = Result { try CleanerTools.clearCache(files,directory:directory) }
            DispatchQueue.main.async {
                busy = false; cache = []
                switch result { case .success(let count): issue = "Đã xóa \(count) tệp cache."; case .failure(let error): issue = error.localizedDescription }
            }
        }
    }
}
