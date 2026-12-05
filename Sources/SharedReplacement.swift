import Foundation
import SwiftUI
import UniformTypeIdentifiers
import CryptoKit

enum SharedReplaceError: LocalizedError {
    case format, permission, limit, changed, sameFile, invalid
    var errorDescription: String? {
        switch self {
        case .format: return "Hai tập tin phải cùng định dạng dữ liệu được hỗ trợ."
        case .permission: return "Nhà cung cấp Tệp không cấp quyền ghi. Hãy sử dụng Chia sẻ/Xuất bản sao."
        case .limit: return "Giới hạn thay thế 16 MB mỗi tập tin."
        case .changed: return "Tập tin đã thay đổi. Hãy chọn lại trước khi thay thế."
        case .sameFile: return "Không thể thay thế tập tin bằng chính nó."
        case .invalid: return "Tập tin hoặc đường dẫn không hợp lệ."
        }
    }
}
struct SharedReplacePreview {
    let sourceHash: String
    let targetHash: String
    let sourceBytes: Int
    let targetBytes: Int
}
enum SharedReplacement {
    static let limit = 16*1024*1024
    static let extensions:Set<String> = ["txt","json","plist","xml","csv","tsv","md","yaml","yml","ini","cfg","dat","bin","png","jpg","jpeg","pdf"]
    static func supports(_ url:URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }
    static func matching(_ source:URL,_ target:URL) -> Bool {
        supports(source) && supports(target) && source.pathExtension.lowercased() == target.pathExtension.lowercased()
    }
    static func hash(_ data:Data) -> String { SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined() }
    static func read(_ url:URL) throws -> Data {
        guard try WorkbenchFiles.kind(url) == .typeRegular else { throw SharedReplaceError.invalid }
        let handle = try FileHandle(forReadingFrom:url)
        defer { try? handle.close() }
        var result = Data()
        while let chunk = try handle.read(upToCount:64*1024), !chunk.isEmpty {
            guard chunk.count <= limit-result.count else { throw SharedReplaceError.limit }
            result.append(chunk)
        }
        return result
    }
    static func validate(_ data:Data,ext:String) throws {
        switch ext.lowercased() {
        case "json": _ = try JSONSerialization.jsonObject(with:data,options:[.fragmentsAllowed])
        case "plist": _ = try PropertyListSerialization.propertyList(from:data,options:[],format:nil)
        case "xml":
            let parser = XMLParser(data:data); parser.shouldResolveExternalEntities = false
            guard parser.parse() else { throw parser.parserError ?? SharedReplaceError.invalid }
        default: break
        }
    }
    static func sourceData(_ source:URL,root:URL) throws -> Data {
        guard WorkbenchFiles.within(source,root),supports(source) else { throw SharedReplaceError.invalid }
        let data = try read(source)
        try validate(data,ext:source.pathExtension)
        return data
    }
    static func preview(_ source:URL,target:URL,root:URL) throws -> SharedReplacePreview {
        guard matching(source,target) else { throw SharedReplaceError.format }
        guard source.standardizedFileURL.resolvingSymlinksInPath() != target.standardizedFileURL.resolvingSymlinksInPath() else { throw SharedReplaceError.sameFile }
        let data = try sourceData(source,root:root)
        return try WorkbenchFiles.coordinated(target) { readable in
            let old = try read(readable)
            return SharedReplacePreview(sourceHash:hash(data),targetHash:hash(old),sourceBytes:data.count,targetBytes:old.count)
        }
    }
    // Only called with a destination selected through the system document picker.
    static func replace(_ source:URL,target:URL,root:URL,expected:SharedReplacePreview,requireScope:Bool = true) throws -> URL {
        guard matching(source,target) else { throw SharedReplaceError.format }
        guard source.standardizedFileURL.resolvingSymlinksInPath() != target.standardizedFileURL.resolvingSymlinksInPath() else { throw SharedReplaceError.sameFile }
        let data = try sourceData(source,root:root)
        guard hash(data) == expected.sourceHash else { throw SharedReplaceError.changed }
        let access = target.startAccessingSecurityScopedResource()
        defer { if access { target.stopAccessingSecurityScopedResource() } }
        guard !requireScope || access || WorkbenchFiles.within(target,root) else { throw SharedReplaceError.permission }
        var coordinationError:NSError?
        var result:Result<URL,Error>?
        NSFileCoordinator().coordinate(writingItemAt:target,options:.forReplacing,error:&coordinationError) { writable in
            result = Result {
                let old = try read(writable)
                guard hash(old) == expected.targetHash else { throw SharedReplaceError.changed }
                let fm = FileManager.default
                let backupFolder = root.appendingPathComponent("External Backups",isDirectory:true)
                if fm.fileExists(atPath:backupFolder.path) {
                    guard try WorkbenchFiles.kind(backupFolder) == .typeDirectory,WorkbenchFiles.within(backupFolder,root) else { throw SharedReplaceError.invalid }
                } else { try fm.createDirectory(at:backupFolder,withIntermediateDirectories:false) }
                let name = target.lastPathComponent
                guard WorkbenchFiles.validName(name) else { throw SharedReplaceError.invalid }
                let backup = WorkbenchFiles.unique(backupFolder,name)
                try old.write(to:backup,options:.withoutOverwriting)
                guard hash(try read(backup)) == expected.targetHash,hash(try read(writable)) == expected.targetHash else { throw SharedReplaceError.changed }
                // Retain verified backup even if provider refuses the write.
                try data.write(to:writable,options:.atomic)
                guard hash(try read(writable)) == expected.sourceHash else { throw SharedReplaceError.changed }
                return backup
            }
        }
        if let error = coordinationError { throw error }
        guard let result = result else { throw SharedReplaceError.permission }
        return try result.get()
    }
}
struct SharedFileReplaceView: View {
    let item:Entry
    let root:URL
    @Environment(\.dismiss) private var dismiss
    @State private var target:URL?
    @State private var snapshot:SharedReplacePreview?
    @State private var picker = false
    @State private var confirm = false
    @State private var busy = false
    @State private var issue:String?
    var body:some View {
        NavigationStack {
            List {
                Section("Tập tin nguồn trong Workspace") {
                    Label(item.name,systemImage:item.icon)
                    LabeledContent("Định dạng",value:item.url.pathExtension.uppercased())
                }
                Section("Tập tin đích được chia sẻ") {
                    Button { picker = true } label:{Label("Chọn tập tin qua Tệp",systemImage:"folder")}
                    if let target = target { Text(target.lastPathComponent).font(.headline) }
                    if let snapshot = snapshot {
                        LabeledContent("Dung lượng cũ",value:sizeText(Int64(snapshot.targetBytes)))
                        LabeledContent("Dung lượng mới",value:sizeText(Int64(snapshot.sourceBytes)))
                        Text("SHA-256 trước thay thế: "+snapshot.targetHash).font(.system(.caption2,design:.monospaced)).textSelection(.enabled)
                        Button("Thay thế có sao lưu",role:.destructive) { confirm = true }
                    }
                }
                Section {
                    Text("Chỉ ghi vào tài liệu do bạn chọn và được nhà cung cấp Tệp cấp quyền ghi. Đóng tài liệu trong ứng dụng liên quan trước khi thay thế. Cùng đuôi tệp không bảo đảm tương thích nội dung; không sửa container riêng, tệp thực thi hoặc gói cài đặt. Bản gốc được lưu trong Workspace/External Backups.").font(.footnote).foregroundColor(.secondary)
                }
                if busy { ProgressView("Đang xử lý…") }
                if let issue = issue { Section("Kết quả") { Text(issue).textSelection(.enabled) } }
            }.disabled(busy).navigationTitle("Thay thế tệp chia sẻ").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Đóng"){dismiss()}.disabled(busy) } }
            .fileImporter(isPresented:$picker,allowedContentTypes:[.item],allowsMultipleSelection:false) { result in
                do { if let url = try result.get().first { inspect(url) } }
                catch { issue = error.localizedDescription }
            }
            .confirmationDialog("Ghi đè tập tin đã chọn? Bản gốc được sao lưu.",isPresented:$confirm,titleVisibility:.visible) {
                Button("Thay thế",role:.destructive) { apply() }
                Button("Hủy",role:.cancel) {}
            }
        }.interactiveDismissDisabled(busy)
    }
    private func inspect(_ url:URL) {
        target = url; snapshot = nil; issue = nil; busy = true
        let source = item.url,root = root
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try SharedReplacement.preview(source,target:url,root:root) }
            DispatchQueue.main.async {
                busy = false
                switch result {case .success(let value):snapshot = value;case .failure(let error):issue = error.localizedDescription}
            }
        }
    }
    private func apply() {
        guard let target = target,let expected = snapshot,!busy else { return }
        let source = item.url,root = root
        busy = true; issue = nil
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { try SharedReplacement.replace(source,target:target,root:root,expected:expected) }
            DispatchQueue.main.async {
                busy = false; snapshot = nil
                switch result {
                case .success(let backup):issue = "Đã thay thế và xác minh SHA-256. Bản gốc: External Backups/"+backup.lastPathComponent
                case .failure(let error):issue = error.localizedDescription + "\nNếu đã tạo bản sao, kiểm tra Workspace/External Backups."
                }
            }
        }
    }
}
