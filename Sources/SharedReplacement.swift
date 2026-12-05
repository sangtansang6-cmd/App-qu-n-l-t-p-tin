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
    var sourceText: String? = nil
    var targetText: String? = nil
}
struct ReplacementRecord: Codable, Identifiable {
    let id: UUID
    let created: Date
    let targetName: String
    let backupName: String
    let originalHash: String
    let replacementHash: String
    var completed: Bool
}
enum ReplacementHistory {
    static let fm = FileManager.default
    static func directory(_ root:URL) throws -> URL {
        let backup = root.appendingPathComponent("External Backups",isDirectory:true)
        let history = backup.appendingPathComponent(".sangfile-history",isDirectory:true)
        for dir in [backup,history] {
            if !fm.fileExists(atPath:dir.path) {
                try fm.createDirectory(at:dir,withIntermediateDirectories:false)
            }
            guard WorkbenchFiles.within(dir,root),try WorkbenchFiles.kind(dir) == .typeDirectory else { throw SharedReplaceError.invalid }
        }
        return history
    }
    static func write(_ record:ReplacementRecord,root:URL) throws {
        let url = try directory(root).appendingPathComponent(record.id.uuidString+".json")
        if fm.fileExists(atPath:url.path) {
            guard try WorkbenchFiles.kind(url) == .typeRegular else { throw SharedReplaceError.invalid }
        }
        try JSONEncoder().encode(record).write(to:url,options:.atomic)
    }
    static func records(_ root:URL) throws -> [ReplacementRecord] {
        let dir = try directory(root)
        let urls = try fm.contentsOfDirectory(at:dir,includingPropertiesForKeys:nil).filter{$0.pathExtension == "json"}
        guard urls.count <= 5000 else { throw SharedReplaceError.limit }
        var records:[ReplacementRecord] = []
        for url in urls {
            guard WorkbenchFiles.within(url,dir), (try? WorkbenchFiles.kind(url)) == .typeRegular,
                let size = try? fm.attributesOfItem(atPath:url.path)[.size] as? NSNumber, size.intValue <= 8192,
                let data = try? Data(contentsOf:url),let record = try? JSONDecoder().decode(ReplacementRecord.self,from:data),
                record.id.uuidString+".json" == url.lastPathComponent, WorkbenchFiles.validName(record.backupName),
                WorkbenchFiles.validName(record.targetName) else { continue }
            records.append(record)
        }
        return records.sorted{$0.created > $1.created}
    }
    static func backup(_ record:ReplacementRecord,root:URL) throws -> URL {
        guard WorkbenchFiles.validName(record.backupName) else { throw SharedReplaceError.invalid }
        let folder = root.appendingPathComponent("External Backups",isDirectory:true)
        let url = folder.appendingPathComponent(record.backupName)
        guard WorkbenchFiles.within(url,folder),WorkbenchFiles.within(url,root),
            try SharedReplacement.hash(SharedReplacement.read(url)) == record.originalHash else { throw SharedReplaceError.changed }
        return url
    }
    static func checkRestore(_ record:ReplacementRecord,source:URL,target:URL,preview:SharedReplacePreview,root:URL) throws {
        let backup = try self.backup(record,root:root)
        guard backup.standardizedFileURL.resolvingSymlinksInPath() == source.standardizedFileURL.resolvingSymlinksInPath(),
            target.lastPathComponent == record.targetName,preview.sourceHash == record.originalHash,
            preview.targetHash == record.replacementHash else { throw SharedReplaceError.changed }
    }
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
        // Extension checks alone do not identify executable files.
        let prefix = Array(data.prefix(4))
        let denied:[[UInt8]] = [[0xfe,0xed,0xfa,0xce],[0xce,0xfa,0xed,0xfe],[0xfe,0xed,0xfa,0xcf],[0xcf,0xfa,0xed,0xfe],[0xca,0xfe,0xba,0xbe],[0xbe,0xba,0xfe,0xca],[0xca,0xfe,0xba,0xbf],[0xbf,0xba,0xfe,0xca],[0x7f,0x45,0x4c,0x46],[0x50,0x4b,0x03,0x04]]
        guard !denied.contains(prefix), !data.starts(with:[0x4d,0x5a]), !data.starts(with:[0x23,0x21]) else { throw SharedReplaceError.format }
        switch ext.lowercased() {
        case "json": _ = try JSONSerialization.jsonObject(with:data,options:[.fragmentsAllowed])
        case "plist": _ = try PropertyListSerialization.propertyList(from:data,options:[],format:nil)
        case "xml":
            let parser = XMLParser(data:data); parser.shouldResolveExternalEntities = false
            guard parser.parse() else { throw parser.parserError ?? SharedReplaceError.invalid }
        case "png": guard data.starts(with:[0x89,0x50,0x4e,0x47,0x0d,0x0a,0x1a,0x0a]) else { throw SharedReplaceError.format }
        case "jpg","jpeg": guard data.starts(with:[0xff,0xd8,0xff]) else { throw SharedReplaceError.format }
        case "pdf": guard data.starts(with:Data("%PDF-".utf8)) else { throw SharedReplaceError.format }
        case "txt","csv","tsv","md","yaml","yml","ini","cfg":
            guard String(data:data,encoding:.utf8) != nil || String(data:data,encoding:.utf16) != nil else { throw SharedReplaceError.format }
        default: break
        }
    }
    static func snippet(_ data:Data,ext:String) -> String? {
        guard ["txt","json","xml","plist","csv","tsv","md","yaml","yml","ini","cfg"].contains(ext.lowercased()) else { return nil }
        let slice = Data(data.prefix(4096))
        guard let text = String(data:slice,encoding:.utf8),!text.contains("\0") else { return nil }
        return text + (data.count > slice.count ? "\n… (đã giới hạn xem trước)" : "")
    }
    static func sourceData(_ source:URL,root:URL,allowExternalSource:Bool = false) throws -> Data {
        guard supports(source) else { throw SharedReplaceError.invalid }
        if WorkbenchFiles.within(source,root) {
            let data = try read(source)
            try validate(data,ext:source.pathExtension)
            return data
        }
        guard allowExternalSource else { throw SharedReplaceError.invalid }
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        guard access else { throw SharedReplaceError.permission }
        return try WorkbenchFiles.coordinated(source) { readable in
            let data = try read(readable)
            try validate(data,ext:source.pathExtension)
            return data
        }
    }
    static func preview(_ source:URL,target:URL,root:URL,allowExternalSource:Bool = false) throws -> SharedReplacePreview {
        guard matching(source,target) else { throw SharedReplaceError.format }
        guard !WorkbenchFiles.within(target,root.appendingPathComponent("External Backups",isDirectory:true)) else { throw SharedReplaceError.invalid }
        guard source.standardizedFileURL.resolvingSymlinksInPath() != target.standardizedFileURL.resolvingSymlinksInPath() else { throw SharedReplaceError.sameFile }
        let data = try sourceData(source,root:root,allowExternalSource:allowExternalSource)
        return try WorkbenchFiles.coordinated(target) { readable in
            let old = try read(readable)
            try validate(old,ext:target.pathExtension)
            return SharedReplacePreview(sourceHash:hash(data),targetHash:hash(old),sourceBytes:data.count,targetBytes:old.count,sourceText:snippet(data,ext:source.pathExtension),targetText:snippet(old,ext:target.pathExtension))
        }
    }
    // Only called with a destination selected through the system document picker.
    static func replace(_ source:URL,target:URL,root:URL,expected:SharedReplacePreview,requireScope:Bool = true,allowExternalSource:Bool = false) throws -> URL {
        guard matching(source,target) else { throw SharedReplaceError.format }
        guard !WorkbenchFiles.within(target,root.appendingPathComponent("External Backups",isDirectory:true)) else { throw SharedReplaceError.invalid }
        guard source.standardizedFileURL.resolvingSymlinksInPath() != target.standardizedFileURL.resolvingSymlinksInPath() else { throw SharedReplaceError.sameFile }
        let data = try sourceData(source,root:root,allowExternalSource:allowExternalSource)
        guard hash(data) == expected.sourceHash else { throw SharedReplaceError.changed }
        let access = target.startAccessingSecurityScopedResource()
        defer { if access { target.stopAccessingSecurityScopedResource() } }
        guard !requireScope || access || WorkbenchFiles.within(target,root) else { throw SharedReplaceError.permission }
        var coordinationError:NSError?
        var result:Result<URL,Error>?
        NSFileCoordinator().coordinate(writingItemAt:target,options:.forReplacing,error:&coordinationError) { writable in
            result = Result {
                let old = try read(writable)
                try validate(old,ext:target.pathExtension)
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
                // Persist recovery metadata before attempting the destination write.
                var record = ReplacementRecord(id:UUID(),created:Date(),targetName:name,backupName:backup.lastPathComponent,
                    originalHash:expected.targetHash,replacementHash:expected.sourceHash,completed:false)
                try ReplacementHistory.write(record,root:root)
                guard hash(try read(writable)) == expected.targetHash else { throw SharedReplaceError.changed }
                try data.write(to:writable,options:.atomic)
                guard hash(try read(writable)) == expected.sourceHash else { throw SharedReplaceError.changed }
                record.completed = true
                try ReplacementHistory.write(record,root:root)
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
    var restoreRecord:ReplacementRecord? = nil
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
                    if restoreRecord != nil { Text("Khôi phục bản gốc từ lịch sử").font(.caption) }
                    LabeledContent("Định dạng",value:item.url.pathExtension.uppercased())
                }
                Section("Tập tin đích được chia sẻ") {
                    Button { picker = true } label:{Label("Chọn tập tin qua Tệp",systemImage:"folder")}
                    if let target = target { Text(target.lastPathComponent).font(.headline) }
                    if let snapshot = snapshot {
                        LabeledContent("Dung lượng cũ",value:sizeText(Int64(snapshot.targetBytes)))
                        LabeledContent("Dung lượng mới",value:sizeText(Int64(snapshot.sourceBytes)))
                        Text("SHA-256 trước: "+snapshot.targetHash).font(.system(.caption2,design:.monospaced)).textSelection(.enabled)
                        Text("SHA-256 sau: "+snapshot.sourceHash).font(.system(.caption2,design:.monospaced)).textSelection(.enabled)
                        if let old = snapshot.targetText,let new = snapshot.sourceText {
                            DisclosureGroup("Xem nội dung trước và sau") {
                                Text("Trước").font(.headline)
                                Text(old).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                                Text("Sau").font(.headline)
                                Text(new).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                            }
                        }
                        if snapshot.sourceHash == snapshot.targetHash { Text("Hai tệp giống hệt nhau.") }
                        Button(restoreRecord == nil ? "Thay thế có sao lưu":"Khôi phục có sao lưu",role:.destructive) { confirm = true }
                            .disabled(snapshot.sourceHash == snapshot.targetHash)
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
            let result = Result {
                let value = try SharedReplacement.preview(source,target:url,root:root)
                if let record = restoreRecord { try ReplacementHistory.checkRestore(record,source:source,target:url,preview:value,root:root) }
                return value
            }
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

struct ReplacementHistoryView: View {
    let root:URL
    @State private var records:[ReplacementRecord] = []
    @State private var error:String?
    @State private var selected:ReplacementRecord?
    @State private var busy = false
    var body:some View {
        List {
            Section {
                Button("Làm mới lịch sử") { reload() }
                Text("Mỗi thao tác lưu bản gốc cùng SHA-256 trước khi ghi. Để khôi phục, chọn lại đúng tài liệu trong Tệp; nếu nội dung đích đã thay đổi, SangFile sẽ từ chối. Có thể xuất bản sao thủ công từ External Backups.").font(.footnote)
            }
            if busy { ProgressView() }
            if let error = error { Text(error).font(.caption) }
            if records.isEmpty && !busy { Text("Chưa có thao tác được ghi nhận.").foregroundColor(.secondary) }
            ForEach(records) { record in
                VStack(alignment:.leading,spacing:7) {
                    Text(record.targetName).font(.headline)
                    Text(record.created.formatted(date:.abbreviated,time:.shortened)).font(.caption)
                    Text(record.completed ? "Đã ghi và xác minh" : "Chưa xác nhận hoàn tất — còn bản sao lưu").font(.caption)
                    Text("Bản sao: "+record.backupName).font(.caption2).foregroundColor(.secondary)
                    Button("Kiểm tra và khôi phục") { selected = record }
                }.padding(.vertical,3)
            }
        }.navigationTitle("Lịch sử thay thế").onAppear{reload()}
            .sheet(item:$selected,onDismiss:{reload()}) { record in
                if let url = try? ReplacementHistory.backup(record,root:root),
                   let attrs = try? FileManager.default.attributesOfItem(atPath:url.path) {
                    SharedFileReplaceView(item:Entry(url:url,folder:false,bytes:(attrs[.size] as? NSNumber)?.int64Value ?? 0,date:attrs[.modificationDate] as? Date),root:root,restoreRecord:record)
                } else {
                    Text("Không tìm thấy bản sao lưu nguyên vẹn.").padding()
                }
            }
    }
    private func reload() {
        guard !busy else{return}
        busy = true;error = nil
        let path = root
        DispatchQueue.global(qos:.utility).async {
            let result = Result { try ReplacementHistory.records(path) }
            DispatchQueue.main.async {
                busy = false
                switch result {case .success(let value): records = value;case .failure(let e):error = e.localizedDescription}
            }
        }
    }
}
