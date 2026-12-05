import SwiftUI
import Foundation
import UniformTypeIdentifiers
import UIKit
import ImageIO

// Local catalog annotations are not package-authenticated author information.
struct PackageAnnotation: Codable, Equatable {
    var title = ""
    var version = ""
    var author = ""
    var description = ""
    var category = ""
    var favorite = false
    var cover: Data? = nil
    var valid: Bool {
        title.utf8.count <= 300 && version.utf8.count <= 80 &&
        author.utf8.count <= 300 && description.utf8.count <= 3000 &&
        category.utf8.count <= 120 && (cover?.count ?? 0) <= 65536
    }
}
struct LibraryPackage: Identifiable {
    let entry: Entry
    let relativePath: String
    let stamp: String
    let created: Date?
    let encrypted: Bool
    var id: String { relativePath }
}
struct LibraryAnnotationRecord: Codable {
    let stamp: String
    let annotation: PackageAnnotation
}
enum PackageLibraryIndex {
    static let fm = FileManager.default
    static let maxCatalog = 8 * 1024 * 1024
    static func scan(root: URL) -> ([LibraryPackage], Bool) {
        let scan = WorkspaceScan.read(root:root,limit:10000,showHidden:false)
        let prefix = root.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        var result:[LibraryPackage] = []
        for entry in scan.entries where !entry.folder && entry.url.pathExtension.lowercased() == "sangfile" {
            let path = entry.url.standardizedFileURL.resolvingSymlinksInPath().path
            guard path.hasPrefix(prefix),
                  let attrs = try? fm.attributesOfItem(atPath:entry.url.path),
                  attrs[.type] as? FileAttributeType == .typeRegular,
                  let inode = attrs[.systemFileNumber] as? NSNumber,
                  let device = attrs[.systemNumber] as? NSNumber,
                  let size = attrs[.size] as? NSNumber,
                  let modified = attrs[.modificationDate] as? Date else { continue }
            let stamp = "\(device.uint64Value):\(inode.uint64Value):\(size.int64Value):\(modified.timeIntervalSinceReferenceDate)"
            let item = Entry(url:entry.url,folder:false,bytes:size.int64Value,date:modified)
            result.append(LibraryPackage(entry:item,relativePath:String(path.dropFirst(prefix.count)),stamp:stamp,
                created:attrs[.creationDate] as? Date,encrypted:PackageCipher.isEncrypted(item.url)))
            if result.count >= 500 { return (result,true) }
        }
        return (result,scan.limited)
    }
    static func matching(_ records:[LibraryPackage], annotations:[String:LibraryAnnotationRecord], query:String,
                         category:String, favoritesOnly:Bool) -> [LibraryPackage] {
        let q = query.trimmingCharacters(in:.whitespacesAndNewlines)
        return records.filter { item in
            let note = annotation(item,annotations)
            guard !favoritesOnly || note.favorite else { return false }
            guard category.isEmpty || note.category == category else { return false }
            let fields = [item.relativePath,note.title,note.author,note.version,note.description,note.category]
            return q.isEmpty || fields.contains { $0.localizedCaseInsensitiveContains(q) }
        }.sorted {
            let a = annotation($0,annotations), b = annotation($1,annotations)
            if a.favorite != b.favorite { return a.favorite }
            return (a.title.isEmpty ? $0.entry.name : a.title).localizedStandardCompare(b.title.isEmpty ? $1.entry.name : b.title) == .orderedAscending
        }
    }
    static func annotation(_ item:LibraryPackage,_ records:[String:LibraryAnnotationRecord]) -> PackageAnnotation {
        guard let r = records[item.id],r.stamp == item.stamp,r.annotation.valid else { return PackageAnnotation() }
        return r.annotation
    }
    static func catalogURL() throws -> URL {
        let support = try fm.url(for:.applicationSupportDirectory,in:.userDomainMask,appropriateFor:nil,create:true)
        let dir = support.appendingPathComponent("SangFile",isDirectory:true)
        try fm.createDirectory(at:dir,withIntermediateDirectories:true)
        return dir.appendingPathComponent("PackageLibrary-v1.json")
    }
    static func load(_ url:URL) throws -> [String:LibraryAnnotationRecord] {
        guard fm.fileExists(atPath:url.path) else { return [:] }
        let data = try PackageCipher.readBounded(url,limit:maxCatalog)
        let records = try JSONDecoder().decode([String:LibraryAnnotationRecord].self,from:data)
        guard records.count <= 500, records.values.allSatisfy({$0.annotation.valid}) else { throw PackageError.limit }
        return records
    }
    static func save(_ records:[String:LibraryAnnotationRecord],to url:URL) throws {
        guard records.count <= 500,records.values.allSatisfy({$0.annotation.valid}) else { throw PackageError.limit }
        let data = try JSONEncoder().encode(records)
        guard data.count <= maxCatalog else { throw PackageError.limit }
        try data.write(to:url,options:[.atomic,.completeFileProtection])
    }
    static func thumbnail(_ url:URL) throws -> Data {
        try WorkbenchFiles.coordinated(url) { source in
            let data = try PackageCipher.readBounded(source,limit:8*1024*1024)
            guard let imageSource = CGImageSourceCreateWithData(data as CFData,nil),
                  let properties = CGImageSourceCopyPropertiesAtIndex(imageSource,0,nil) as? [CFString:Any],
                  let w = properties[kCGImagePropertyPixelWidth] as? NSNumber,
                  let h = properties[kCGImagePropertyPixelHeight] as? NSNumber,
                  w.intValue > 0,h.intValue > 0,w.intValue <= 8192,h.intValue <= 8192,
                  let image = CGImageSourceCreateThumbnailAtIndex(imageSource,0,[
                    kCGImageSourceCreateThumbnailFromImageAlways:true,
                    kCGImageSourceCreateThumbnailWithTransform:true,
                    kCGImageSourceThumbnailMaxPixelSize:192,
                    kCGImageSourceShouldCacheImmediately:true
                  ] as CFDictionary),
                  let jpeg = UIImage(cgImage:image).jpegData(compressionQuality:0.65),
                  jpeg.count <= 65536 else { throw PackageError.invalid }
            return jpeg
        }
    }
}
struct PackageLibraryView: View {
    @ObservedObject var store:Workspace
    @State private var items:[LibraryPackage] = []
    @State private var records:[String:LibraryAnnotationRecord] = [:]
    @State private var search = ""
    @State private var category = ""
    @State private var favoritesOnly = false
    @State private var limited = false
    @State private var busy = false
    @State private var loaded = false
    @State private var error:String?
    @State private var importPicker = false
    @State private var edit:LibraryPackage?
    @State private var preview:LibraryPackage?
    @State private var share:LibraryPackage?
    @State private var lastVerified:[String:Date] = [:]
    private var categories:[String] {
        Array(Set(items.map{PackageLibraryIndex.annotation($0,records).category}.filter{!$0.isEmpty})).sorted()
    }
    private var filtered:[LibraryPackage] {
        PackageLibraryIndex.matching(items,annotations:records,query:search,category:category,favoritesOnly:favoritesOnly)
    }
    var body:some View {
        List {
            Section {
                Button { importPicker = true } label:{Label("Nhập gói từ Tệp",systemImage:"square.and.arrow.down")}
                Button { reload() } label:{Label("Quét lại thư viện",systemImage:"arrow.clockwise")}
                Toggle("Chỉ gói yêu thích",isOn:$favoritesOnly)
                Picker("Phân loại",selection:$category) {
                    Text("Tất cả").tag("")
                    ForEach(categories,id:\.self) { Text($0).tag($0) }
                }
            }
            if busy { ProgressView("Đang xử lý…") }
            if let error = error { Text(error).font(.caption).foregroundColor(.secondary) }
            if limited { Text("Kết quả giới hạn 500 gói trong 10.000 mục Workspace.").font(.caption) }
            Section("Gói SangFile (\(filtered.count)/\(items.count))") {
                if filtered.isEmpty && !busy { Text("Không tìm thấy gói phù hợp.").foregroundColor(.secondary) }
                ForEach(filtered) { item in
                    let note = PackageLibraryIndex.annotation(item,records)
                    VStack(alignment:.leading,spacing:8) {
                        Button { preview = item } label:{
                            HStack(alignment:.top) {
                                if let data = note.cover,let image = UIImage(data:data) {
                                    Image(uiImage:image).resizable().scaledToFill().frame(width:48,height:48).clipShape(RoundedRectangle(cornerRadius:9))
                                } else {
                                    ZStack(alignment:.bottomTrailing) {
                                        DragonFileGlyph(item:item.entry,size:48)
                                        if item.encrypted { Image(systemName:"lock.fill").font(.caption2).padding(4).foregroundColor(.white).background(DragonPalette.navy,in:Circle()) }
                                    }
                                }
                                VStack(alignment:.leading,spacing:3) {
                                    Text(note.title.isEmpty ? item.entry.name : note.title).font(.headline)
                                    Text(item.relativePath).font(.caption2).lineLimit(2).foregroundColor(.secondary)
                                    if !note.author.isEmpty || !note.version.isEmpty {
                                        Text([note.author,note.version].filter{!$0.isEmpty}.joined(separator:" · ")).font(.caption)
                                    }
                                    if !note.category.isEmpty { Text(note.category).font(.caption).foregroundColor(.secondary) }
                                    if !note.description.isEmpty { Text(note.description).font(.caption).lineLimit(2) }
                                    Text(sizeText(item.entry.bytes)+(item.encrypted ? " · Mã hóa V2" : " · Gói chưa kiểm tra")).font(.caption)
                                    if let created = item.created { Text("Ngày tạo tệp: "+created.formatted(date:.abbreviated,time:.omitted)).font(.caption2) }
                                    if let date = lastVerified[item.id] {
                                        Text("Đã xác minh lúc "+date.formatted(date:.omitted,time:.shortened)).font(.caption).foregroundColor(.green)
                                    } else { Text("Chưa xác minh trong phiên quét").font(.caption2).foregroundColor(.secondary) }
                                }
                                Spacer()
                                if note.favorite { Image(systemName:"star.fill").foregroundColor(.orange) }
                            }
                        }.buttonStyle(.plain)
                        HStack {
                            Button { var next = note; next.favorite.toggle(); save(next,for:item) } label:{Image(systemName:note.favorite ? "star.slash":"star")}
                                .accessibilityLabel(note.favorite ? "Bỏ yêu thích":"Yêu thích")
                            Spacer()
                            Button("Thông tin") { edit = item }
                            Spacer()
                            Button { share = item } label:{Image(systemName:"square.and.arrow.up")}.accessibilityLabel("Xuất hoặc chia sẻ gói")
                        }.buttonStyle(.borderless)
                    }.padding(.vertical,4)
                }
            }
            Section {
                Text("Tên, tác giả, ảnh và phân loại là ghi chú cục bộ do bạn nhập, không phải thông tin đã xác thực. Xem nội dung và kiểm tra SHA-256 bằng cách mở gói. Quét lại sau khi đổi tên hoặc sửa tệp; ghi chú cũ không được tự gán cho tệp đã thay đổi.").font(.footnote).foregroundColor(.secondary)
            }
        }.navigationTitle("Thư viện .sangfile").navigationBarTitleDisplayMode(.inline)
            .searchable(text:$search,prompt:"Tên, tác giả, phân loại…")
            .disabled(busy)
            .onAppear { if !loaded { reload() } }
            .fileImporter(isPresented:$importPicker,allowedContentTypes:[.sangfilePackage],allowsMultipleSelection:false) { result in
                switch result { case .success(let urls): if let url = urls.first { importFile(url) }
                case .failure(let e): error = e.localizedDescription }
            }
            .sheet(item:$preview) { item in
                PackagePreviewView(item:item.entry,root:store.root,onVerified:{ _ in lastVerified[item.id] = Date() })
            }
            .sheet(item:$share) { item in
                if WorkbenchFiles.within(item.entry.url,store.root), (try? WorkbenchFiles.kind(item.entry.url)) == .typeRegular {
                    ShareView(url:item.entry.url)
                } else { Text("Tệp không còn khả dụng.") }
            }
            .sheet(item:$edit) { item in
                PackageAnnotationEditor(initial:PackageLibraryIndex.annotation(item,records),onSave:{ save($0,for:item) })
            }
    }
    private func reload() {
        guard !busy else { return }
        busy = true; error = nil; lastVerified = [:]
        let root = store.root
        DispatchQueue.global(qos:.utility).async {
            let index = PackageLibraryIndex.scan(root:root)
            let metadata = Result { try PackageLibraryIndex.load(PackageLibraryIndex.catalogURL()) }
            DispatchQueue.main.async {
                items = index.0; limited = index.1; busy = false; loaded = true
                switch metadata {
                case .success(let value): records = value
                case .failure(let e): error = "Không đọc được danh mục; không ghi đè: "+e.localizedDescription
                }
                if !categories.contains(category) { category = "" }
            }
        }
    }
    private func save(_ note:PackageAnnotation,for item:LibraryPackage) {
        guard note.valid else { error = "Thông tin vượt giới hạn.";return }
        do {
            // Reload the persisted catalog before editing; corrupted metadata is never overwritten.
            let url = try PackageLibraryIndex.catalogURL()
            var next = try PackageLibraryIndex.load(url)
            next[item.id] = LibraryAnnotationRecord(stamp:item.stamp,annotation:note)
            try PackageLibraryIndex.save(next,to:url)
            records = next; error = nil
            if !categories.contains(category) { category = "" }
        } catch let e { error = e.localizedDescription }
    }
    private func importFile(_ url:URL) {
        guard !busy else {return}
        guard url.pathExtension.lowercased() == "sangfile" else { error = "Chỉ nhập định dạng .sangfile.";return }
        busy = true;error = nil
        let root = store.root
        DispatchQueue.global(qos:.userInitiated).async {
            let result = Result { () -> URL in
                // Import only regular user-selected data. No package is executed.
                try WorkbenchFiles.coordinated(url) { readable in
                    guard try WorkbenchFiles.kind(readable) == .typeRegular else { throw PackageError.invalid }
                }
                return try WorkbenchFiles.importItem(url,into:root,root:root)
            }
            DispatchQueue.main.async {
                busy = false
                switch result {
                case .success: store.refresh();reload()
                case .failure(let e): error = e.localizedDescription
                }
            }
        }
    }
}
struct PackageAnnotationEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var note:PackageAnnotation
    @State private var picker = false
    @State private var busy = false
    @State private var error:String?
    let onSave:(PackageAnnotation)->Void
    init(initial:PackageAnnotation,onSave:@escaping(PackageAnnotation)->Void) {
        _note = State(initialValue:initial); self.onSave = onSave
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("Thông tin cục bộ") {
                    TextField("Tên hiển thị",text:$note.title)
                    TextField("Phiên bản",text:$note.version)
                    TextField("Tác giả (tự nhập)",text:$note.author)
                    TextField("Phân loại",text:$note.category)
                    TextField("Mô tả",text:$note.description,axis:.vertical).lineLimit(3...6)
                    Toggle("Yêu thích",isOn:$note.favorite)
                }
                Section("Ảnh đại diện") {
                    if let data = note.cover,let image = UIImage(data:data) {
                        Image(uiImage:image).resizable().scaledToFit().frame(maxHeight:110)
                        Button("Bỏ ảnh",role:.destructive) { note.cover = nil }
                    }
                    Button("Chọn ảnh từ Tệp") { picker = true }
                    Text("Ảnh đầu vào tối đa 8 MiB, tạo ảnh thu nhỏ 192 px.").font(.caption)
                }
                if busy { ProgressView() }
                if let error = error { Text(error).font(.caption) }
                if !note.valid { Text("Một trường đã vượt giới hạn độ dài.").font(.caption).foregroundColor(.red) }
            }.navigationTitle("Thông tin gói").disabled(busy)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction) { Button("Hủy") { dismiss() }.disabled(busy) }
                    ToolbarItem(placement:.confirmationAction) { Button("Lưu") { onSave(note);dismiss() }.disabled(!note.valid || busy) }
                }
                .fileImporter(isPresented:$picker,allowedContentTypes:[.image],allowsMultipleSelection:false) { result in
                    switch result { case .success(let urls): if let url = urls.first { loadCover(url) }
                    case .failure(let e):error = e.localizedDescription }
                }
        }.interactiveDismissDisabled(busy)
    }
    private func loadCover(_ url:URL) {
        busy = true;error = nil
        DispatchQueue.global(qos:.utility).async {
            let result = Result { try PackageLibraryIndex.thumbnail(url) }
            DispatchQueue.main.async {
                busy = false
                switch result {case .success(let bytes): note.cover = bytes;case .failure(let e):error = e.localizedDescription}
            }
        }
    }
}
