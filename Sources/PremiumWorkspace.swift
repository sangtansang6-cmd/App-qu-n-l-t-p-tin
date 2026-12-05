import Foundation
import SwiftUI

enum FileCategory: String, CaseIterable, Identifiable {
    case all = "Tất cả", folders = "Thư mục", documents = "Tài liệu", images = "Ảnh", videos = "Video", audio = "Âm thanh", archives = "Gói nén", other = "Khác"
    var id: String { rawValue }
    static func classify(_ entry: Entry) -> FileCategory {
        if entry.folder { return .folders }
        switch entry.url.pathExtension.lowercased() {
        case "png","jpg","jpeg","heic","gif","webp","tiff","bmp": return .images
        case "mp4","mov","m4v","avi","mkv","webm": return .videos
        case "mp3","m4a","wav","aac","flac","ogg","aiff": return .audio
        case "zip","ipa","sangfile","rar","7z","tar","gz": return .archives
        case "pdf","txt","json","plist","xml","doc","docx","xls","xlsx","ppt","pptx","md","csv","html","css","js","swift","mobileconfig","rtf","log","yaml","yml": return .documents
        default: return .other
        }
    }
    func matches(_ entry: Entry) -> Bool { self == .all || Self.classify(entry) == self }
}
struct WorkspaceScan {
    var entries: [Entry] = []
    var counts: [FileCategory:Int] = [:]
    var bytes: Int64 = 0
    var limited = false
    static func read(root: URL,limit: Int = 20000,showHidden: Bool = false) -> WorkspaceScan {
        var result = WorkspaceScan()
        let root = root.standardizedFileURL.resolvingSymlinksInPath()
        let keys: [URLResourceKey] = [.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey,.fileSizeKey,.contentModificationDateKey]
        let fm = FileManager.default
        // Traverse each directory independently. Skipping a symbolic link must
        // never skip any sibling or its descendants.
        func children(_ directory: URL) -> FileManager.DirectoryEnumerator? {
            fm.enumerator(at:directory,includingPropertiesForKeys:keys,options:showHidden ? [.skipsSubdirectoryDescendants] : [.skipsHiddenFiles,.skipsSubdirectoryDescendants])
        }
        guard let first = children(root) else { return result }
        var stack: [FileManager.DirectoryEnumerator] = [first]
        var visited = 0
        while let scan = stack.last {
            if Task.isCancelled { break }
            guard let url = scan.nextObject() as? URL else { stack.removeLast(); continue }
            visited += 1
            if visited > max(0,limit) { result.limited = true; break }
            guard let attributes = try? fm.attributesOfItem(atPath:url.path),
                  let type = attributes[.type] as? FileAttributeType,
                  type == .typeDirectory || type == .typeRegular,
                  let v = try? url.resourceValues(forKeys:Set(keys)),
                  v.isSymbolicLink != true,
                  url.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(root.path + "/") else { continue }
            let directory = type == .typeDirectory
            let e = Entry(url:url,folder:directory,bytes:Int64(max(0,v.fileSize ?? 0)),date:v.contentModificationDate)
            result.entries.append(e)
            result.counts[FileCategory.classify(e),default:0] += 1
            if directory {
                if let next = children(url) { stack.append(next) }
            } else {
                result.bytes += e.bytes
            }
        }
        return result
    }
    func search(_ text: String,category: FileCategory) -> [Entry] {
        let q = text.trimmingCharacters(in:.whitespacesAndNewlines)
        return Array(entries.filter { category.matches($0) && (q.isEmpty || $0.name.localizedCaseInsensitiveContains(q)) }.prefix(500))
    }
}
extension Workspace {
    func remember(_ url: URL) {
        guard valid(url) else { return }
        let key = relative(url)
        recentPaths.removeAll { $0 == key }
        recentPaths.insert(key,at:0)
        recentPaths = Array(recentPaths.prefix(30))
        UserDefaults.standard.set(recentPaths,forKey:"SangFile.Recent.v2")
    }
    func recentEntries() -> [Entry] { recentPaths.compactMap { entry(root.appendingPathComponent($0)) } }
    func pasteBatch() {
        let dest = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard valid(dest), entry(dest)?.folder == true else { message = "Thư mục đích không hợp lệ."; return }
        let jobs = batch
        var failed: [Entry] = []
        var count = 0
        for item in jobs {
            let source = item.url.standardizedFileURL.resolvingSymlinksInPath()
            guard valid(source), source != root, entry(item.url) != nil,
                  dest.path != source.path, !dest.path.hasPrefix(source.path + "/") else { failed.append(item); continue }
            do {
                let target = unique(dest,item.name)
                if batchMoving { try fm.moveItem(at:item.url,to:target) }
                else { try fm.copyItem(at:item.url,to:target) }
                count += 1
            } catch { failed.append(item) }
        }
        batch = failed
        refresh()
        message = "Đã xử lý \(count)/\(jobs.count) mục." + (failed.isEmpty ? "" : " Mục lỗi vẫn giữ trong hàng đợi.")
    }
    func trashBatch(_ entries: [Entry]) {
        var count = 0
        do {
            let service = try RecoveryStore(root:root)
            for item in entries {
                guard valid(item.url), item.url != root else { continue }
                do { try service.trash(item.url); count += 1 } catch { continue }
            }
        } catch { message = error.localizedDescription; return }
        refresh(); message = "Đã chuyển \(count)/\(entries.count) mục vào thùng rác."
    }
}
struct WorkspaceSearchView: View {
    let root: URL
    var showHidden = false
    let onOpen: (Entry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var scan: WorkspaceScan? = nil
    @State private var text = ""
    @State private var category = FileCategory.all
    var body: some View {
        NavigationStack {
            List {
                Picker("Loại tập tin",selection:$category) { ForEach(FileCategory.allCases) { Text($0.rawValue).tag($0) } }
                if let scan = scan {
                    Section {
                        ForEach(scan.search(text,category:category)) { item in
                            Button { onOpen(item) } label: {
                                VStack(alignment:.leading) { FileRow(item:item); Text(item.url.deletingLastPathComponent().path.replacingOccurrences(of:root.standardizedFileURL.resolvingSymlinksInPath().path,with:"Workspace")).font(.caption2).foregroundColor(.secondary).lineLimit(1) }
                            }.buttonStyle(.plain)
                        }
                    } header: { Text("Tối đa 500 kết quả") }
                    if scan.limited { Text("Chỉ quét 20.000 mục đầu tiên.").font(.caption).foregroundColor(.secondary) }
                } else { ProgressView("Đang quét Workspace…") }
            }.navigationTitle("Tìm toàn Workspace").navigationBarTitleDisplayMode(.inline).searchable(text:$text,prompt:"Tên tập tin").toolbar { ToolbarItem(placement:.cancellationAction) { Button("Đóng") { dismiss() } } }
        }.task { let path = root; scan = await Task.detached(priority:.userInitiated) { WorkspaceScan.read(root:path,showHidden:showHidden) }.value }
    }
}
struct WorkspaceDashboard: View {
    @ObservedObject var store: Workspace
    let onOpen: (Entry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var scan: WorkspaceScan? = nil
    var body: some View {
        NavigationStack {
            List {
                Section("Workspace") {
                    if let scan = scan {
                        VStack(alignment:.leading,spacing:10) {
                            Label("Dung lượng tập tin",systemImage:"internaldrive").font(.subheadline)
                            Text(sizeText(scan.bytes)).font(.system(size:36,weight:.bold,design:.rounded))
                            Text("\(scan.entries.count) mục" + (scan.limited ? " · kết quả giới hạn" : "")).font(.caption)
                        }.foregroundColor(.primary).frame(maxWidth:.infinity,alignment:.leading).padding(16).background(Color.blue.opacity(0.12),in:RoundedRectangle(cornerRadius:18))
                        ForEach(FileCategory.allCases.filter{$0 != .all}) { kind in LabeledContent(kind.rawValue,value:String(scan.counts[kind,default:0])) }
                    } else { ProgressView("Đang thống kê…") }
                }
                Section("Truy cập nhanh") {
                    Button { onOpen(Entry(url:store.root,folder:true,bytes:0,date:nil)) } label:{Label("Workspace",systemImage:"folder.fill")}
                    if let downloads = store.entry(store.root.appendingPathComponent("Downloads")), downloads.folder { Button { onOpen(downloads) } label:{Label("Downloads",systemImage:"arrow.down.circle")} }
                }
                Section("Mở gần đây") {
                    if store.recentEntries().isEmpty { Text("Chưa mở tập tin.").foregroundColor(.secondary) }
                    ForEach(store.recentEntries()) { item in Button { onOpen(item) } label:{FileRow(item:item)}.buttonStyle(.plain) }
                }
            }.navigationTitle("Tổng quan").toolbar { ToolbarItem(placement:.cancellationAction) { Button("Đóng") { dismiss() } } }
        }.task { let root = store.root; scan = await Task.detached(priority:.utility) { WorkspaceScan.read(root:root) }.value }
    }
}
