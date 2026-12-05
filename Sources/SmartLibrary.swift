import SwiftUI
import Foundation

struct SmartLibraryFilter:Codable,Equatable {
    var query = ""
    var category = "Tất cả"
    var fileExtension = ""
    var minimumMiB = 0
    var modifiedWithinDays = 0
    var includeHidden = true
    var sort = "Tên"
    static let sizeChoices = [0,1,10,50,100]
    static let dayChoices = [0,7,30,90]
    static let sortChoices = ["Tên","Dung lượng","Mới nhất"]
    var valid:Bool {
        query.utf8.count <= 256 && fileExtension.utf8.count <= 32 &&
        FileCategory(rawValue:category) != nil && Self.sizeChoices.contains(minimumMiB) &&
        Self.dayChoices.contains(modifiedWithinDays) && Self.sortChoices.contains(sort)
    }
    func matches(_ entry:Entry,now:Date = Date()) -> Bool {
        guard valid else{return false}
        let q = query.trimmingCharacters(in:.whitespacesAndNewlines)
        let ext = fileExtension.trimmingCharacters(in:CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn:".")))
        guard q.isEmpty || entry.name.localizedCaseInsensitiveContains(q),
            category == "Tất cả" || FileCategory.classify(entry).rawValue == category,
            ext.isEmpty || (!entry.folder && entry.url.pathExtension.caseInsensitiveCompare(ext) == .orderedSame),
            minimumMiB == 0 || (!entry.folder && entry.bytes >= Int64(minimumMiB)*1024*1024),
            includeHidden || !entry.name.hasPrefix(".") else{return false}
        if modifiedWithinDays > 0 {
            guard let date = entry.date,date >= now.addingTimeInterval(-Double(modifiedWithinDays)*86400),date <= now else{return false}
        }
        return true
    }
    func results(_ entries:[Entry],now:Date = Date()) -> [Entry] {
        let matching = entries.filter{matches($0,now:now)}
        return matching.sorted { a,b in
            if sort == "Dung lượng",a.bytes != b.bytes {return a.bytes > b.bytes}
            if sort == "Mới nhất",a.date != b.date {return (a.date ?? .distantPast) > (b.date ?? .distantPast)}
            let order = a.name.localizedStandardCompare(b.name)
            if order != .orderedSame {return order == .orderedAscending}
            return a.url.path < b.url.path
        }
    }
}
struct SmartLibraryPreset:Codable,Identifiable {
    let id:UUID
    let name:String
    let filter:SmartLibraryFilter
}
enum SmartLibraryPresets {
    static let maximum = 20
    static func decode(_ data:Data) -> [SmartLibraryPreset]? {
        if data.isEmpty {return []}
        guard data.count <= 65536,let items = try? JSONDecoder().decode([SmartLibraryPreset].self,from:data),
            items.count <= maximum,Set(items.map{$0.id}).count == items.count,
            items.allSatisfy({!$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.name.utf8.count <= 80 && $0.filter.valid}) else{return nil}
        return items
    }
    static func encode(_ items:[SmartLibraryPreset]) throws -> Data {
        let data = try JSONEncoder().encode(items)
        guard decode(data) != nil else{throw WorkbenchError.limit}
        return data
    }
}
struct SmartLibraryView:View {
    @ObservedObject var store:Workspace
    @AppStorage("SangFile.SmartLibrary.Presets.v1") private var saved = Data()
    @State private var filter = SmartLibraryFilter()
    @State private var rows:[Entry] = []
    @State private var total = 0
    @State private var scanned = 0
    @State private var partial = false
    @State private var busy = false
    @State private var job:Task<Void,Never>?
    @State private var details:Entry?
    @State private var naming = false
    @State private var name = ""
    @State private var issue:String?
    private var presets:[SmartLibraryPreset]? {SmartLibraryPresets.decode(saved)}
    var body:some View {
        List {
            Section {
                DragonHero(subtitle:"SMART LIBRARY",value:"Tìm kiếm thông minh",detail:"Bộ lọc theo tên, loại, dung lượng và thời gian")
            }
            Section("Bộ lọc") {
                TextField("Tên tập tin",text:$filter.query)
                TextField("Đuôi tệp, ví dụ pdf",text:$filter.fileExtension)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Picker("Loại",selection:$filter.category) {ForEach(FileCategory.allCases){Text($0.rawValue).tag($0.rawValue)}}
                Picker("Kích thước tối thiểu",selection:$filter.minimumMiB) {
                    ForEach(SmartLibraryFilter.sizeChoices,id:\.self){value in Text(value == 0 ? "Bất kỳ":"\(value) MiB").tag(value)}
                }
                Picker("Sửa đổi trong",selection:$filter.modifiedWithinDays) {
                    ForEach(SmartLibraryFilter.dayChoices,id:\.self){value in Text(value == 0 ? "Bất kỳ":"\(value) ngày").tag(value)}
                }
                Picker("Sắp xếp",selection:$filter.sort) {ForEach(SmartLibraryFilter.sortChoices,id:\.self){Text($0)}}
                Toggle("Bao gồm mục ẩn",isOn:$filter.includeHidden)
                Button("Áp dụng và tìm kiếm"){search()}.disabled(busy || !filter.valid)
                Button("Đặt lại"){filter = SmartLibraryFilter();clearResults()}.disabled(busy)
            }.disabled(busy)
            Section("Bộ lọc nhanh") {
                Button("Tệp lớn từ 10 MiB"){filter = SmartLibraryFilter(minimumMiB:10,sort:"Dung lượng");search()}
                Button("Tệp mới sửa trong 7 ngày"){filter = SmartLibraryFilter(modifiedWithinDays:7,sort:"Mới nhất");search()}
                Button("Gói .sangfile"){filter = SmartLibraryFilter(fileExtension:"sangfile");search()}
            }.disabled(busy)
            Section("Bộ lọc đã lưu") {
                if let presets = presets {
                    Button("Lưu bộ lọc hiện tại"){name = "";naming = true}.disabled(!filter.valid || presets.count >= SmartLibraryPresets.maximum)
                    ForEach(presets){preset in
                        Button {filter = preset.filter;search()} label:{Label(preset.name,systemImage:"bookmark")}
                            .swipeActions {Button(role:.destructive){remove(preset)}label:{Label("Bỏ bộ lọc",systemImage:"trash")}}
                    }
                } else {Text("Dữ liệu bộ lọc đã lưu không hợp lệ; không ghi đè tự động.").font(.caption)}
                Text("Chỉ lưu tiêu chí tìm kiếm trên thiết bị, không sao chép hoặc xóa tập tin. Tối đa 20 bộ lọc.").font(.caption).foregroundColor(.secondary)
            }.disabled(busy)
            Section("Kết quả") {
                if busy {ProgressView("Đang tìm…");Button("Hủy"){cancel()}}
                Text("\(total) kết quả trong \(scanned) mục đã quét").font(.caption)
                if partial {Text("Kết quả có giới hạn: 20.000 mục quét, tối đa 500 mục hiển thị.").font(.caption).foregroundColor(.secondary)}
                ForEach(rows){entry in
                    Button {details = entry} label:{
                        VStack(alignment:.leading,spacing:4) {
                            FileRow(item:entry)
                            Text(store.relative(entry.url)).font(.caption2).foregroundColor(.secondary).lineLimit(2)
                        }
                    }.buttonStyle(.plain)
                }
                if let issue = issue {Text(issue).font(.caption)}
            }
        }.navigationTitle("Smart Library")
            .sheet(item:$details,onDismiss:{clearResults()}){entry in FileDetailsView(item:entry,root:store.root)}
            .alert("Lưu bộ lọc",isPresented:$naming){
                TextField("Tên bộ lọc",text:$name)
                Button("Lưu"){savePreset()}
                Button("Hủy",role:.cancel){}
            }
            .onChange(of:filter){_ in if !busy {clearResults()}}
            .onDisappear {cancel()}
    }
    private func clearResults(){rows = [];total = 0;scanned = 0;partial = false;issue = nil}
    private func cancel(){job?.cancel();job = nil;busy = false}
    private func search() {
        guard !busy,filter.valid else{return}
        clearResults();busy = true
        let root = store.root,current = filter
        job = Task {
            let worker = Task.detached(priority:.utility){() -> ([Entry],Int,Int,Bool) in
                let scan = WorkspaceScan.read(root:root,limit:20000,showHidden:current.includeHidden)
                let matched = current.results(scan.entries)
                return (Array(matched.prefix(500)),matched.count,scan.entries.count,scan.limited || matched.count > 500)
            }
            let result = await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
            guard !Task.isCancelled else{return}
            rows = result.0;total = result.1;scanned = result.2;partial = result.3
            busy = false;job = nil
        }
    }
    private func savePreset() {
        let title = name.trimmingCharacters(in:.whitespacesAndNewlines)
        guard var items = presets,items.count < SmartLibraryPresets.maximum,
            !title.isEmpty,title.utf8.count <= 80,filter.valid else {issue = "Tên hoặc bộ lọc không hợp lệ.";return}
        items.append(SmartLibraryPreset(id:UUID(),name:title,filter:filter))
        do {saved = try SmartLibraryPresets.encode(items)}catch{issue = error.localizedDescription}
    }
    private func remove(_ preset:SmartLibraryPreset) {
        guard var items = presets else{return}
        items.removeAll{$0.id == preset.id}
        do {saved = try SmartLibraryPresets.encode(items)}catch{issue = error.localizedDescription}
    }
}
