import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct WorkbenchComparison {
    let leftSize:UInt64
    let rightSize:UInt64
    let differingBytes:UInt64
    let firstDifference:UInt64?
    let offsets:[UInt64]
    let comparedBytes:UInt64
    let structuredNote:String?
    let leftText:String?
    let rightText:String?
    var identical:Bool { leftSize == rightSize && differingBytes == 0 }
}
enum AdvancedComparison {
    static let maxBytes:UInt64 = 512*1024*1024
    static let textLimit = 128*1024
    static func compare(_ left:URL,_ right:URL,root:URL) async throws -> WorkbenchComparison {
        let a = try HexSession(fileURL:left,workspaceURL:root)
        let b = try HexSession(fileURL:right,workspaceURL:root)
        guard max(a.size,b.size) <= maxBytes else { throw WorkbenchError.limit }
        let ah = try await a.analysisHandle(), bh = try await b.analysisHandle()
        defer { try? ah.close(); try? bh.close() }
        var offset:UInt64 = 0, difference:UInt64 = 0
        var first:UInt64? = nil
        var examples:[UInt64] = []
        let overlap = min(a.size,b.size)
        while offset < overlap {
            try Task.checkCancellation()
            let n = Int(min(65536,overlap-offset))
            let x = try ah.read(upToCount:n) ?? Data()
            let y = try bh.read(upToCount:n) ?? Data()
            guard x.count == n,y.count == n else { throw WorkbenchError.changed }
            if x != y {
                for (i,pair) in zip(x,y).enumerated() where pair.0 != pair.1 {
                    let pos = offset+UInt64(i)
                    if first == nil { first = pos }
                    if examples.count < 64 { examples.append(pos) }
                    difference += 1
                }
            }
            offset += UInt64(n)
        }
        let tail = max(a.size,b.size)-overlap
        if tail > 0 {
            if first == nil { first = overlap }
            let count = min(UInt64(64-examples.count),tail)
            for i in 0..<count { examples.append(overlap+i) }
            difference += tail
        }
        var note:String?, leftText:String?, rightText:String?
        let ext = left.pathExtension.lowercased()
        if max(a.size,b.size) <= UInt64(textLimit) {
            let x = try await a.read(offset:0,count:Int(a.size))
            let y = try await b.read(offset:0,count:Int(b.size))
            if ext == right.pathExtension.lowercased() {
                switch ext {
                case "json":
                    if let cx = canonicalJSON(x),let cy = canonicalJSON(y) {
                        note = cx == cy ? "JSON có cùng dạng chuẩn hóa." : "JSON khác nhau sau chuẩn hóa."
                        leftText = cx;rightText = cy
                    } else { note = "Không thể chuẩn hóa JSON; chỉ đối chiếu byte." }
                case "plist":
                    if let cx = canonicalPlist(x),let cy = canonicalPlist(y) {
                        note = cx == cy ? "PLIST có cùng dạng chuẩn hóa XML." : "PLIST khác nhau sau chuẩn hóa."
                        leftText = cx;rightText = cy
                    } else { note = "PLIST không hợp lệ hoặc không thể chuẩn hóa." }
                case "xml":
                    note = "XML: so sánh văn bản, không khẳng định tương đương ngữ nghĩa."
                default: break
                }
            }
            if leftText == nil && rightText == nil {
                leftText = readable(x);rightText = readable(y)
                if leftText == nil || rightText == nil { leftText = nil;rightText = nil }
            }
        }
        try await a.validateAnalysis(ah);try await b.validateAnalysis(bh)
        return WorkbenchComparison(leftSize:a.size,rightSize:b.size,differingBytes:difference,
            firstDifference:first,offsets:examples,comparedBytes:overlap,structuredNote:note,leftText:leftText,rightText:rightText)
    }
    static func canonicalJSON(_ data:Data) -> String? {
        guard data.count <= textLimit,let value = try? JSONSerialization.jsonObject(with:data,options:[.fragmentsAllowed]),
            let bytes = try? JSONSerialization.data(withJSONObject:value,options:[.sortedKeys,.prettyPrinted,.fragmentsAllowed]),
            bytes.count <= textLimit*4 else { return nil }
        return String(data:bytes,encoding:.utf8)
    }
    static func canonicalPlist(_ data:Data) -> String? {
        guard data.count <= textLimit,let value = try? PropertyListSerialization.propertyList(from:data,options:[],format:nil),
            let bytes = try? PropertyListSerialization.data(fromPropertyList:value,format:.xml,options:0),
            bytes.count <= textLimit*4 else { return nil }
        return String(data:bytes,encoding:.utf8)
    }
    static func readable(_ data:Data) -> String? {
        guard !data.contains(0),let text = String(data:data,encoding:.utf8),
            !text.unicodeScalars.contains(where:{$0.value < 32 && ![9,10,13].contains($0.value)}) else { return nil }
        return text
    }
    static func hashMatches(_ expected:String,actual:String) -> Bool? {
        let value = expected.trimmingCharacters(in:.whitespacesAndNewlines).lowercased()
        guard value.count == actual.count,[64,128].contains(value.count),
            value.allSatisfy({$0.isASCII && $0.isHexDigit}) else { return nil }
        return value == actual.lowercased()
    }
}

struct AdvancedWorkbenchView: View {
    let item:Entry
    let root:URL
    @State private var analysis:FileAnalysis?
    @State private var comparison:WorkbenchComparison?
    @State private var compareName = ""
    @State private var expected = ""
    @State private var hashMessage:String?
    @State private var issue:String?
    @State private var busy = false
    @State private var candidates:[Entry] = []
    @State private var candidatesLimited = false
    @State private var query = ""
    @State private var choosing = false
    @State private var task:Task<Void,Never>?
    var body:some View {
        List {
            Section("Thông tin tập tin") {
                Label(item.name,systemImage:item.icon).font(.headline)
                Button("Phân tích SHA-256 / SHA-512") { analyze() }.disabled(busy)
                if let a = analysis {
                    LabeledContent("Dung lượng",value:sizeText(Int64(a.byteCount)))
                    LabeledContent("Chữ ký",value:a.signature)
                    LabeledContent("Mã hóa văn bản",value:a.encoding)
                    if let warning = a.extensionWarning { Label(warning,systemImage:"exclamationmark.triangle").foregroundColor(.orange) }
                    if let date = a.modifiedAt { LabeledContent("Sửa lần cuối",value:date.formatted(date:.abbreviated,time:.shortened)) }
                    Text("32 byte đầu: "+a.headerHex).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                    digest("SHA-256",a.sha256)
                    digest("SHA-512",a.sha512)
                    TextField("Nhập SHA-256 hoặc SHA-512",text:$expected).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Đối chiếu mã băm") {
                        let e = expected.trimmingCharacters(in:.whitespacesAndNewlines)
                        if let match = AdvancedComparison.hashMatches(e,actual:e.count == 128 ? a.sha512:a.sha256) {
                            hashMessage = match ? "Mã băm khớp với lần phân tích." : "Mã băm không khớp."
                        } else { hashMessage = "Nhập 64 hoặc 128 ký tự HEX." }
                    }
                    if let message = hashMessage { Text(message).font(.caption) }
                }
            }
            Section("So sánh hai tập tin") {
                Button("Chọn tệp trong Workspace") { choose() }.disabled(busy)
                if !compareName.isEmpty { Text(compareName).font(.caption) }
                if let c = comparison {
                    LabeledContent("Kết quả",value:c.identical ? "Giống từng byte":"Khác nhau")
                    LabeledContent("Tệp A",value:sizeText(Int64(c.leftSize)))
                    LabeledContent("Tệp B",value:sizeText(Int64(c.rightSize)))
                    LabeledContent("Byte khác / thiếu",value:String(c.differingBytes))
                    if let first = c.firstDifference { Text("Khác đầu tiên: 0x"+String(first,radix:16,uppercase:true)).textSelection(.enabled) }
                    if let note = c.structuredNote { Text(note).font(.caption) }
                    if !c.offsets.isEmpty {
                        DisclosureGroup("Tối đa 64 vị trí khác đầu tiên") {
                            Text(c.offsets.map{"0x"+String($0,radix:16,uppercase:true)}.joined(separator:", ")).font(.system(.caption,design:.monospaced)).textSelection(.enabled)
                        }
                    }
                    if let left = c.leftText,let right = c.rightText {
                        DisclosureGroup("So sánh dòng (tối đa 400 dòng khác)") {
                            let rows = EditorTools.diff(left,right)
                            if rows.isEmpty { Text("Không có khác biệt trong các dòng được đối chiếu.").font(.caption) }
                            ForEach(rows) { row in
                                Text("\(row.kind) \(row.number): \(row.text)").font(.system(.caption,design:.monospaced))
                                    .foregroundColor(row.kind == "+" ? .green:.orange).textSelection(.enabled)
                            }
                            Text("Đối chiếu theo số dòng, tối đa 2.000 dòng đầu; không phải bản vá.").font(.caption)
                        }
                    }
                }
                Text("So sánh chỉ đọc, tối đa 512 MiB mỗi tệp; đối chiếu cấu trúc giới hạn 128 KiB. Byte thừa được tính là khác.").font(.caption).foregroundColor(.secondary)
            }
            if busy { ProgressView("Đang xử lý…");Button("Hủy tác vụ") { task?.cancel() } }
            if let issue = issue { Text(issue).font(.caption) }
            Section { Text("Chữ ký chỉ nhận diện sơ bộ, không xác thực độ an toàn hoặc tác giả. Không có thao tác thực thi tập tin.").font(.footnote).foregroundColor(.secondary) }
        }.navigationTitle("Phân tích chuyên sâu").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented:$choosing) {
            NavigationStack {
                List {
                    if candidatesLimited { Text("Chỉ hiển thị tối đa 500 tệp trong 5.000 mục quét.").font(.caption) }
                    ForEach(candidates.filter{query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)}) { other in
                        Button { choosing = false; compare(other) } label:{FileRow(item:other)}
                    }
                    if candidates.isEmpty { Text("Không có tệp khác trong phạm vi quét.") }
                }.navigationTitle("Chọn tệp đối chiếu").searchable(text:$query)
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button("Đóng"){choosing = false} } }
            }
        }.onDisappear { task?.cancel() }
    }
    private func digest(_ name:String,_ value:String) -> some View {
        VStack(alignment:.leading) { Text(name).font(.caption); Text(value).font(.system(.caption,design:.monospaced)).textSelection(.enabled) }
    }
    private func analyze() {
        guard !busy else{return}
        busy = true;issue = nil;analysis = nil;hashMessage = nil
        task = Task {
            defer { busy = false;task = nil }
            do { analysis = try await FileAnalyzer.analyze(url:item.url,workspaceURL:root) }
            catch { issue = error.localizedDescription }
        }
    }
    private func choose() {
        guard !busy else{return}
        busy = true;issue = nil;query = ""
        let root = root,url = item.url
        task = Task {
            defer { busy = false;task = nil }
            let scan = await Task.detached(priority:.utility){ WorkspaceScan.read(root:root,limit:5000,showHidden:true) }.value
            guard !Task.isCancelled else{return}
            let files = scan.entries.filter{!$0.folder && $0.url.standardizedFileURL.resolvingSymlinksInPath() != url.standardizedFileURL.resolvingSymlinksInPath()}
            candidates = Array(files.prefix(500));candidatesLimited = scan.limited || files.count > 500;choosing = true
        }
    }
    private func compare(_ other:Entry) {
        guard !busy else{return}
        busy = true;issue = nil;comparison = nil;compareName = other.name
        task = Task {
            defer { busy = false;task = nil }
            do { comparison = try await AdvancedComparison.compare(item.url,other.url,root:root) }
            catch { issue = error.localizedDescription }
        }
    }
}
