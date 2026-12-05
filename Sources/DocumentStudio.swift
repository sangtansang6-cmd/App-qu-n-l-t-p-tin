import SwiftUI
import Foundation

struct DocumentHit:Identifiable {
    let entry:Entry
    let line:Int
    let snippet:String
    var id:String {entry.url.path+"#"+String(line)}
}
struct DocumentSearchReport {
    var hits:[DocumentHit] = []
    var inspected = 0
    var skipped = 0
    var limited = false
}
enum DocumentStudio {
    static let perFile = 512*1024
    static let budget = 16*1024*1024
    static let extensions:Set<String> = ["txt","md","csv","tsv","json","xml","plist","html","css","js","swift","log","yaml","yml","ini","cfg"]
    static func supports(_ entry:Entry) -> Bool {
        !entry.folder && extensions.contains(entry.url.pathExtension.lowercased())
    }
    static func text(_ url:URL,root:URL) throws -> String {
        guard WorkbenchFiles.within(url,root),try WorkbenchFiles.kind(url) == .typeRegular else{throw WorkbenchError.unsupported}
        let data = try WorkbenchFiles.readBounded(url,limit:perFile)
        let decoded:String?
        if data.starts(with:[0xFF,0xFE,0,0]) || data.starts(with:[0,0,0xFE,0xFF]) {decoded = String(data:data,encoding:.utf32)}
        else if data.starts(with:[0xFF,0xFE]) || data.starts(with:[0xFE,0xFF]) {decoded = String(data:data,encoding:.utf16)}
        else {decoded = String(data:data,encoding:.utf8)}
        guard let value = decoded,!value.unicodeScalars.contains(where:{$0.value < 32 && ![9,10,13].contains($0.value)}) else{throw EditorProblem.encoding}
        return value
    }
    static func search(root:URL,query:String,caseSensitive:Bool,hidden:Bool) -> DocumentSearchReport {
        var result = DocumentSearchReport()
        let needle = query.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !needle.isEmpty,needle.utf8.count <= 256 else{return result}
        let scan = WorkspaceScan.read(root:root,limit:5000,showHidden:hidden)
        result.limited = scan.limited
        var remaining = budget,visited = 0
        for entry in scan.entries where supports(entry) {
            if Task.isCancelled {result.limited = true;break}
            visited += 1
            if visited > 1000 {result.limited = true;break}
            guard entry.bytes >= 0,entry.bytes <= Int64(perFile) else{result.skipped += 1;continue}
            // Reserve the full per-file allowance so even changing files cannot exceed the read budget.
            guard remaining >= perFile else{result.limited = true;break}
            remaining -= perFile
            do {
                let value = try text(entry.url,root:root)
                result.inspected += 1
                var line = 0
                value.enumerateLines { text,stop in
                    line += 1
                    if Task.isCancelled {result.limited = true;stop = true;return}
                    let options:String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
                    guard let range = text.range(of:needle,options:options) else{return}
                    let start = text.index(range.lowerBound,offsetBy:-80,limitedBy:text.startIndex) ?? text.startIndex
                    let end = text.index(range.upperBound,offsetBy:120,limitedBy:text.endIndex) ?? text.endIndex
                    let snippet = (start == text.startIndex ? "" : "…")+String(text[start..<end])+(end == text.endIndex ? "" : "…")
                    result.hits.append(DocumentHit(entry:entry,line:line,snippet:snippet))
                    if result.hits.count >= 200 {result.limited = true;stop = true}
                }
                if result.hits.count >= 200 {break}
            } catch {result.skipped += 1}
        }
        return result
    }
}
struct DocumentStudioView:View {
    @ObservedObject var store:Workspace
    @State private var query = ""
    @State private var sensitive = false
    @AppStorage("SangFile.ShowHidden.v2") private var hidden = true
    @State private var report:DocumentSearchReport?
    @State private var job:Task<Void,Never>?
    @State private var busy = false
    @State private var selected:DocumentHit?
    var body:some View {
        List {
            Section {
                DragonHero(subtitle:"DOCUMENT STUDIO",value:"Tìm trong tài liệu",detail:"Tìm văn bản cục bộ, không tải lên máy chủ")
                TextField("Nhập từ hoặc cụm từ",text:$query)
                Toggle("Phân biệt hoa thường",isOn:$sensitive)
                Toggle("Bao gồm tệp ẩn",isOn:$hidden)
                Button("Tìm nội dung"){search()}.disabled(busy || query.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || query.utf8.count > 256)
            }.disabled(busy)
            Section("Kết quả") {
                if busy {ProgressView("Đang đọc tài liệu…");Button("Hủy"){cancel()}}
                if let report = report {
                    Text("Đã đọc \(report.inspected) tệp · Bỏ qua \(report.skipped) · \(report.hits.count) dòng khớp").font(.caption)
                    if report.limited {Text("Kết quả chưa đầy đủ do giới hạn quét.").font(.caption).foregroundColor(.secondary)}
                    ForEach(report.hits){hit in
                        Button {selected = hit} label:{
                            VStack(alignment:.leading,spacing:5){
                                Label(hit.entry.name,systemImage:"doc.text").font(.subheadline.weight(.semibold))
                                Text(store.relative(hit.entry.url)+" · Dòng \(hit.line)").font(.caption2).foregroundColor(.secondary)
                                Text(hit.snippet).font(.system(.caption,design:.monospaced)).foregroundColor(.primary).lineLimit(4)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }
            Section("Phạm vi") {
                Text("Tìm trong TXT, Markdown, CSV, JSON, XML và các tệp văn bản hỗ trợ. Tối đa 512 KiB mỗi tệp, 16 MiB ngân sách đọc (tối đa 32 tệp được đọc mỗi lượt), 5.000 mục quét, 200 dòng khớp. PDF và tài liệu Office không tìm nội dung trong phiên bản này.").font(.caption).foregroundColor(.secondary)
            }
        }.navigationTitle("Document Studio")
            .sheet(item:$selected){hit in DocumentReadView(hit:hit,store:store)}
            .onChange(of:query){_ in report = nil}
            .onChange(of:sensitive){_ in report = nil}
            .onChange(of:hidden){_ in report = nil}
            .onDisappear{cancel()}
    }
    private func cancel(){job?.cancel();job = nil;busy = false}
    private func search(){
        guard !busy else{return}
        report = nil;busy = true
        let root = store.root,q = query,cs = sensitive,h = hidden
        job = Task {
            let worker = Task.detached(priority:.utility){DocumentStudio.search(root:root,query:q,caseSensitive:cs,hidden:h)}
            let value = await withTaskCancellationHandler(operation:{await worker.value},onCancel:{worker.cancel()})
            guard !Task.isCancelled else{return}
            report = value;busy = false;job = nil
        }
    }
}
struct DocumentReadView:View {
    let hit:DocumentHit
    @ObservedObject var store:Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var lines:[String] = []
    @State private var issue:String?
    @State private var loaded = false
    @State private var editing = false
    @State private var page = 0
    private let pageSize = 100
    var body:some View {
        NavigationStack {
            VStack(spacing:8){
                if let issue = issue {Text(issue).padding()}
                else if !loaded {ProgressView("Đang đọc…")}
                else {
                    HStack {
                        Button("Trước"){page -= 1}.disabled(page == 0)
                        Spacer()
                        Text("Trang \(page+1)/\(max(1,(lines.count+pageSize-1)/pageSize))").font(.caption)
                        Spacer()
                        Button("Sau"){page += 1}.disabled((page+1)*pageSize >= lines.count)
                    }.padding(.horizontal)
                    ScrollView {
                        LazyVStack(alignment:.leading,spacing:6) {
                            ForEach(Array(lines.indices.dropFirst(page*pageSize).prefix(pageSize)),id:\.self){index in
                                HStack(alignment:.top){
                                    Text(String(index+1)).foregroundColor(.secondary).frame(minWidth:35,alignment:.trailing)
                                    Text(String(lines[index].prefix(4000))).textSelection(.enabled)
                                        .frame(maxWidth:.infinity,alignment:.leading)
                                }.font(.system(.caption,design:.monospaced))
                                    .padding(4).background(index+1 == hit.line ? Color.accentColor.opacity(0.15):Color.clear)
                            }
                        }.padding(.horizontal,8)
                    }
                    Text("Tối đa 4.000 ký tự mỗi dòng hiển thị. Số dòng khớp có thể thay đổi nếu tệp đã được chỉnh sửa.").font(.caption2).foregroundColor(.secondary).padding(.horizontal)
                }
            }.navigationTitle(hit.entry.name).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement:.cancellationAction){Button("Đóng"){dismiss()}}
                    ToolbarItem(placement:.confirmationAction){Button("Sửa"){editing = true}.disabled(!loaded)}
                }
                .sheet(isPresented:$editing,onDismiss:{loaded = false;lines = [];issue = nil;Task{await load()}}){AdvancedTextEditor(item:hit.entry,store:store)}
                .task{await load()}
        }
    }
    private func load() async {
        let url = hit.entry.url,root = store.root
        do {
            let value = try await Task.detached(priority:.utility){try DocumentStudio.text(url,root:root)}.value
            guard !Task.isCancelled else{return}
            var result:[String] = []
            value.enumerateLines{line,_ in result.append(line)}
            lines = result
            page = min(max(0,(hit.line-1)/pageSize),max(0,(lines.count-1)/pageSize))
            loaded = true
        }catch{issue = error.localizedDescription}
    }
}
