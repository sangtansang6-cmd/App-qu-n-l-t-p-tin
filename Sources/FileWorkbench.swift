import Foundation
import SwiftUI
import UniformTypeIdentifiers
import CryptoKit
import Darwin

enum WorkbenchError: LocalizedError {
    case outside, unsupported, limit, changed, invalidName
    var errorDescription: String? {
        switch self {
        case .outside: return "Đường dẫn không thuộc thư mục Workspace được phép."
        case .unsupported: return "Chỉ hỗ trợ tệp thường và thư mục; không sao chép liên kết tượng trưng."
        case .limit: return "Giới hạn mỗi lần nhập: 512 MB, 5.000 mục, 64 cấp thư mục."
        case .changed: return "Tệp đích đã thay đổi; hãy mở lại trước khi thay thế."
        case .invalidName: return "Tên tập tin không hợp lệ."
        }
    }
}
enum WorkbenchFiles {
    static let maxBytes: Int64 = 512*1024*1024
    static let fm = FileManager.default
    static func within(_ url: URL,_ root: URL) -> Bool {
        let a = url.standardizedFileURL.resolvingSymlinksInPath().path
        let b = root.standardizedFileURL.resolvingSymlinksInPath().path
        return a == b || a.hasPrefix(b + "/")
    }
    static func kind(_ url: URL) throws -> FileAttributeType {
        let attrs = try fm.attributesOfItem(atPath:url.path)
        guard let type = attrs[.type] as? FileAttributeType,
              type == .typeRegular || type == .typeDirectory else { throw WorkbenchError.unsupported }
        return type
    }
    static func validName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }
    static func unique(_ folder: URL,_ name: String) -> URL {
        let base = folder.appendingPathComponent(name)
        var candidate = base
        var n = 2
        while (try? fm.attributesOfItem(atPath:candidate.path)) != nil {
            let ext = base.pathExtension
            candidate = folder.appendingPathComponent(base.deletingPathExtension().lastPathComponent + " (\(n))" + (ext.isEmpty ? "" : "."+ext))
            n += 1
        }
        return candidate
    }
    static func coordinated<T>(_ source: URL,_ body:(URL)throws->T) throws -> T {
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<T,Error>?
        NSFileCoordinator().coordinate(readingItemAt:source,options:[],error:&coordinationError) { url in
            result = Result { try body(url) }
        }
        if let error = coordinationError { throw error }
        guard let result = result else { throw WorkbenchError.unsupported }
        return try result.get()
    }
    private struct Budget { var count = 0; var bytes: Int64 = 0 }
    private static func copy(_ source:URL,to destination:URL,depth:Int,budget:inout Budget) throws {
        budget.count += 1
        guard depth <= 64,budget.count <= 5000 else { throw WorkbenchError.limit }
        let type = try kind(source)
        if type == .typeDirectory {
            try fm.createDirectory(at:destination,withIntermediateDirectories:false)
            let children = try fm.contentsOfDirectory(at:source,includingPropertiesForKeys:nil)
            for child in children {
                guard validName(child.lastPathComponent) else { throw WorkbenchError.invalidName }
                try copy(child,to:destination.appendingPathComponent(child.lastPathComponent),depth:depth+1,budget:&budget)
            }
        } else {
            let input = try FileHandle(forReadingFrom:source)
            defer { try? input.close() }
            guard fm.createFile(atPath:destination.path,contents:nil) else { throw CocoaError(.fileWriteUnknown) }
            let output = try FileHandle(forWritingTo:destination)
            defer { try? output.close() }
            while let data = try input.read(upToCount:64*1024), !data.isEmpty {
                guard Int64(data.count) <= maxBytes-budget.bytes else { throw WorkbenchError.limit }
                try output.write(contentsOf:data)
                budget.bytes += Int64(data.count)
            }
            try output.synchronize()
        }
    }
    static func importItem(_ source:URL,into destination:URL,root:URL) throws -> URL {
        guard within(destination,root),try kind(destination) == .typeDirectory else { throw WorkbenchError.outside }
        return try coordinated(source) { readable in
            guard validName(readable.lastPathComponent) else { throw WorkbenchError.invalidName }
            let stage = destination.appendingPathComponent(".sangfile-import-"+UUID().uuidString,isDirectory:true)
            try fm.createDirectory(at:stage,withIntermediateDirectories:false)
            defer { try? fm.removeItem(at:stage) }
            // Prevent recursion when importing a directory containing the destination.
            if try kind(readable) == .typeDirectory, within(destination,readable) { throw WorkbenchError.outside }
            let payload = stage.appendingPathComponent("payload")
            var budget = Budget()
            try copy(readable,to:payload,depth:0,budget:&budget)
            let target = unique(destination,readable.lastPathComponent)
            guard within(destination,root) else { throw WorkbenchError.outside }
            try fm.moveItem(at:payload,to:target)
            return target
        }
    }
    // Bounded regular-file read; reject growth rather than allocating the entire file.
    static func readBounded(_ url:URL,limit:Int) throws -> Data {
        guard limit >= 0,try kind(url) == .typeRegular else { throw WorkbenchError.unsupported }
        let input = try FileHandle(forReadingFrom:url)
        defer { try? input.close() }
        let length = try input.seekToEnd()
        guard length <= UInt64(limit) else { throw WorkbenchError.limit }
        try input.seek(toOffset:0)
        var data = Data()
        while let chunk = try input.read(upToCount:min(65536,limit-data.count+1)),!chunk.isEmpty {
            guard chunk.count <= limit-data.count else { throw WorkbenchError.limit }
            data.append(chunk)
        }
        guard UInt64(data.count) == length else { throw WorkbenchError.changed }
        return data
    }
    // Advisory disk-space preflight. System activity can change available space;
    // write errors still propagate and staging is cleaned by callers.
    static func requireSpace(_ directory:URL,bytes:Int64,available:Int64? = nil) throws {
        guard bytes >= 0 else { throw WorkbenchError.limit }
        let free = available ?? (try? FileManager.default.attributesOfFileSystem(forPath:directory.path)[.systemFreeSize] as? NSNumber)?.int64Value
        if let free = free,free < bytes { throw CocoaError(.fileWriteOutOfSpace) }
    }
    static func digest(_ url:URL) throws -> String {
        guard try kind(url) == .typeRegular else { throw WorkbenchError.unsupported }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount:64*1024), !chunk.isEmpty { hash.update(data:chunk) }
        return hash.finalize().map { String(format:"%02x",$0) }.joined()
    }
    static func replace(_ target:URL,with source:URL,root:URL,expectedHash:String) throws -> URL {
        guard within(target,root),try kind(target) == .typeRegular else { throw WorkbenchError.outside }
        guard try digest(target) == expectedHash else { throw WorkbenchError.changed }
        let parent = target.deletingLastPathComponent()
        return try coordinated(source) { readable in
            guard try kind(readable) == .typeRegular else { throw WorkbenchError.unsupported }
            let stage = parent.appendingPathComponent(".sangfile-replace-"+UUID().uuidString,isDirectory:true)
            try fm.createDirectory(at:stage,withIntermediateDirectories:false)
            defer { try? fm.removeItem(at:stage) }
            let payload = stage.appendingPathComponent("payload")
            var budget = Budget()
            try copy(readable,to:payload,depth:0,budget:&budget)
            let backup = unique(parent,target.lastPathComponent+".bak")
            let originalCopy = stage.appendingPathComponent("original")
            var oldBudget = Budget()
            try copy(target,to:originalCopy,depth:0,budget:&oldBudget)
            guard try digest(originalCopy) == expectedHash, try digest(target) == expectedHash, within(target,root) else { throw WorkbenchError.changed }
            try fm.moveItem(at:originalCopy,to:backup)
            // Same-volume atomic replacement. The verified original is retained separately.
            let status = payload.path.withCString { from in target.path.withCString { to in Darwin.rename(from,to) } }
            guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO) }
            try? RecoveryStore(root:root).recordVersion(original:target,backup:backup)
            return backup
        }
    }
}
struct FileDetailsView: View {
    let item: Entry
    let root: URL
    @Environment(\.dismiss) private var dismiss
    @State private var values: URLResourceValues?
    @State private var hash: String?
    @State private var busy = false
    @State private var picker = false
    @State private var confirm = false
    @State private var replacementSource: URL?
    @State private var replacementPreview: SharedReplacePreview?
    @State private var confirmApply = false
    @State private var issue: String?
    var body: some View {
        NavigationStack {
            List {
                Section("Tập tin") {
                    Label(item.name,systemImage:item.icon).font(.headline)
                    LabeledContent("Loại",value:item.folder ? "Thư mục" : (item.url.pathExtension.isEmpty ? "Tập tin" : item.url.pathExtension.uppercased()))
                    LabeledContent("Dung lượng",value:item.folder ? "—" : sizeText(Int64(values?.fileSize ?? Int(item.bytes))))
                    if let date = values?.creationDate { LabeledContent("Ngày tạo",value:date.formatted(date:.abbreviated,time:.shortened)) }
                    if let date = values?.contentModificationDate { LabeledContent("Chỉnh sửa",value:date.formatted(date:.abbreviated,time:.shortened)) }
                    Text(relative).font(.system(.footnote,design:.monospaced)).textSelection(.enabled)
                }
                if !item.folder {
                    Section("Kiểm tra toàn vẹn") {
                        NavigationLink { AdvancedWorkbenchView(item:item,root:root) } label:{Label("Phân tích & so sánh chuyên sâu",systemImage:"doc.text.magnifyingglass")}
                        if let hash = hash { Text(hash).font(.system(.caption,design:.monospaced)).textSelection(.enabled) }
                        Button("Tính SHA-256") { calculate() }.disabled(busy)
                    }
                    Section("Thay thế an toàn") {
                        Button("Chọn tập tin thay thế") { confirm = true }.disabled(busy || hash == nil || !SharedReplacement.supports(item.url))
                        if !SharedReplacement.supports(item.url) { Text("Định dạng này không hỗ trợ thay thế tài liệu an toàn.").font(.caption) }
                        Text("Chỉ thay thế tài liệu cùng định dạng được hỗ trợ trong Workspace. Xem trước và xác minh SHA-256; giữ bản gốc trong External Backups.").font(.caption).foregroundColor(.secondary)
                        if let p = replacementPreview {
                            LabeledContent("Dung lượng cũ",value:sizeText(Int64(p.targetBytes)))
                            LabeledContent("Dung lượng mới",value:sizeText(Int64(p.sourceBytes)))
                            Text("SHA-256 cũ: "+p.targetHash).font(.system(.caption2,design:.monospaced)).textSelection(.enabled)
                            Text("SHA-256 mới: "+p.sourceHash).font(.system(.caption2,design:.monospaced)).textSelection(.enabled)
                            if let old = p.targetText,let new = p.sourceText {
                                DisclosureGroup("Xem trước nội dung") {
                                    Text("Trước").font(.headline); Text(old).font(.system(.caption,design:.monospaced))
                                    Text("Sau").font(.headline); Text(new).font(.system(.caption,design:.monospaced))
                                }
                            }
                            Button("Xác nhận thay thế",role:.destructive) { confirmApply = true }.disabled(busy || p.sourceHash == p.targetHash)
                            Button("Hủy bản xem trước") { clearReplacement() }.disabled(busy)
                        }
                    }
                }
                if busy { ProgressView("Đang xử lý…") }
                if let issue = issue { Section("Kết quả") { Text(issue).textSelection(.enabled) } }
            }.navigationTitle("Thông tin tập tin").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng") { dismiss() }.disabled(busy) } }
            .confirmationDialog("Thay thế nội dung tệp trong Workspace?",isPresented:$confirm,titleVisibility:.visible) {
                Button("Chọn tệp thay thế") { picker = true }
                Button("Hủy",role:.cancel) {}
            }
            .fileImporter(isPresented:$picker,allowedContentTypes:[.item],allowsMultipleSelection:false) { result in
                switch result {
                case .success(let urls): if let url = urls.first { inspectReplacement(url) }
                case .failure(let error): issue = error.localizedDescription
                }
            }
            .confirmationDialog("Ghi đè tài liệu với bản sao lưu?",isPresented:$confirmApply,titleVisibility:.visible) {
                Button("Thay thế",role:.destructive) { applyReplacement() }
                Button("Hủy",role:.cancel) {}
            }
        }.interactiveDismissDisabled(busy).onAppear { reload() }.onDisappear { clearReplacement() }
    }
    private var relative:String {
        let prefix = root.standardizedFileURL.resolvingSymlinksInPath().path
        let path = item.url.standardizedFileURL.resolvingSymlinksInPath().path
        return path.hasPrefix(prefix+"/") ? "Workspace/"+String(path.dropFirst(prefix.count+1)) : "Workspace"
    }
    private func reload() { values = try? item.url.resourceValues(forKeys:[.fileSizeKey,.creationDateKey,.contentModificationDateKey]) }
    private func calculate() {
        busy = true; issue = nil
        let url = item.url, root = root
        DispatchQueue.global(qos:.utility).async {
            let result = Result { () -> String in
                guard WorkbenchFiles.within(url,root) else { throw WorkbenchError.outside }
                return try WorkbenchFiles.digest(url)
            }
            DispatchQueue.main.async {
                busy = false
                switch result { case .success(let value): hash = value; case .failure(let error): issue = error.localizedDescription }
            }
        }
    }
    private func clearReplacement() {
        replacementSource = nil; replacementPreview = nil
    }
    private func inspectReplacement(_ source:URL) {
        guard let expected = hash else { return }
        clearReplacement()
        let target = item.url,root = root
        busy = true;issue = nil
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try SharedReplacement.preview(source,target:target,root:root,allowExternalSource:true) }
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success(let p):
                    if p.targetHash == expected { replacementSource = source;replacementPreview = p }
                    else { hash = nil;issue = SharedReplaceError.changed.localizedDescription }
                case .failure(let e):issue = e.localizedDescription
                }
            }
        }
    }
    private func applyReplacement() {
        guard let source = replacementSource,let expected = replacementPreview,!busy else { return }
        let target = item.url,root = root
        busy = true;issue = nil
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try SharedReplacement.replace(source,target:target,root:root,expected:expected,allowExternalSource:true) }
            DispatchQueue.main.async {
                busy = false;hash = nil;clearReplacement();reload()
                switch result {
                case .success(let backup):issue = "Đã thay thế, bản gốc: External Backups/"+backup.lastPathComponent
                case .failure(let e):issue = e.localizedDescription + "\nKiểm tra External Backups nếu đã tạo bản sao."
                }
            }
        }
    }
}
