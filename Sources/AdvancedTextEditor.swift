import Foundation
import SwiftUI
import UIKit

enum EditorProblem: LocalizedError {
    case encoding, size, mixedXML, syntax, emptySearch
    var errorDescription: String? {
        switch self {
        case .encoding: return "Chỉ hỗ trợ văn bản UTF-8."
        case .size: return "Trình soạn thảo nâng cao hỗ trợ tối đa 512 KB; có thể mở tệp lớn hơn bằng trình sửa cơ bản."
        case .mixedXML: return "XML chứa văn bản hoặc cấu trúc đặc biệt; không tự định dạng để tránh đổi nội dung."
        case .syntax: return "Cấu trúc không hợp lệ."
        case .emptySearch: return "Nhập chuỗi cần tìm."
        }
    }
}
enum EditorTools {
    static let limit = 512 * 1024
    static func validate(_ text: String,ext: String) throws {
        let data = Data(text.utf8)
        guard data.count <= limit else { throw EditorProblem.size }
        switch ext.lowercased() {
        case "json": _ = try JSONSerialization.jsonObject(with:data,options:[.fragmentsAllowed])
        case "plist","mobileconfig": _ = try PropertyListSerialization.propertyList(from:data,options:[],format:nil)
        case "xml":
            let parser = XMLParser(data:data)
            parser.shouldResolveExternalEntities = false
            guard parser.parse() else { throw parser.parserError ?? EditorProblem.syntax }
        default: break
        }
    }
    static func prettyJSON(_ text: String) throws -> String {
        try validate(text,ext:"json")
        let value = try JSONSerialization.jsonObject(with:Data(text.utf8),options:[.fragmentsAllowed])
        let bytes = try JSONSerialization.data(withJSONObject:value,options:[.prettyPrinted,.sortedKeys,.fragmentsAllowed,.withoutEscapingSlashes])
        guard bytes.count <= limit else { throw EditorProblem.size }
        return String(decoding:bytes,as:UTF8.self)
    }
    static func prettyXML(_ text: String) throws -> String {
        try validate(text,ext:"xml")
        // Conservative formatting: only element-only XML, no DTD, CDATA,
        // comments, processing instructions other than the declaration, or xml:space.
        guard !text.contains("<!"), !text.contains("xml:space") else { throw EditorProblem.mixedXML }
        let pattern = #"<(?:[^>"']|"[^"]*"|'[^']*')+>"#
        let regex = try NSRegularExpression(pattern:pattern)
        let ns = text as NSString
        let matches = regex.matches(in:text,range:NSRange(location:0,length:ns.length))
        var cursor = 0
        var depth = 0
        var output: [String] = []
        for match in matches {
            let between = ns.substring(with:NSRange(location:cursor,length:match.range.location-cursor))
            guard between.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw EditorProblem.mixedXML }
            let token = ns.substring(with:match.range)
            if token.hasPrefix("<?") {
                guard token.hasPrefix("<?xml "), output.isEmpty else { throw EditorProblem.mixedXML }
            }
            let closing = token.hasPrefix("</")
            if closing { depth -= 1 }
            guard depth >= 0, depth <= 64 else { throw EditorProblem.mixedXML }
            output.append(String(repeating:"  ",count:depth)+token)
            if !closing && !token.hasSuffix("/>") && !token.hasPrefix("<?") { depth += 1 }
            cursor = NSMaxRange(match.range)
        }
        guard depth == 0, ns.substring(from:cursor).trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw EditorProblem.mixedXML }
        let result = output.joined(separator:"\n")
        try validate(result,ext:"xml")
        return result
    }
    static func matches(_ text: String,needle: String,caseSensitive: Bool) -> [NSRange] {
        guard !needle.isEmpty else { return [] }
        let ns = text as NSString
        let options: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var start = 0
        var ranges: [NSRange] = []
        while start < ns.length && ranges.count < 10000 {
            let found = ns.range(of:needle,options:options,range:NSRange(location:start,length:ns.length-start))
            if found.location == NSNotFound { break }
            ranges.append(found)
            start = NSMaxRange(found)
        }
        return ranges
    }
    static func replaceAll(_ text: String,needle: String,replacement: String,caseSensitive: Bool) throws -> String {
        guard !needle.isEmpty else { throw EditorProblem.emptySearch }
        let result = (text as NSString).replacingOccurrences(of:needle,with:replacement,options:caseSensitive ? [] : [.caseInsensitive],range:NSRange(location:0,length:(text as NSString).length))
        guard result.utf8.count <= limit else { throw EditorProblem.size }
        return result
    }
    struct DiffLine: Identifiable {
        let id: Int
        let number: Int
        let text: String
        let kind: String
    }
    static func diff(_ before: String,_ after: String) -> [DiffLine] {
        let a = before.components(separatedBy:"\n"), b = after.components(separatedBy:"\n")
        // A bounded line-by-line comparison (not a patch or merge algorithm).
        var result: [DiffLine] = []
        for i in 0..<min(max(a.count,b.count),2000) {
            if i < a.count && i < b.count && a[i] == b[i] { continue }
            if i < a.count { result.append(DiffLine(id:result.count,number:i+1,text:String(a[i].prefix(500)),kind:"−")) }
            if i < b.count { result.append(DiffLine(id:result.count,number:i+1,text:String(b[i].prefix(500)),kind:"+")) }
            if result.count >= 400 { break }
        }
        return result
    }
}
struct EditorHistory {
    private(set) var past: [String] = []
    private(set) var future: [String] = []
    mutating func record(_ value: String) {
        past.append(value)
        if past.count > 20 { past.removeFirst() }
        future = []
    }
    mutating func undo(_ current: String) -> String? {
        guard let value = past.popLast() else { return nil }
        future.append(current); return value
    }
    mutating func redo(_ current: String) -> String? {
        guard let value = future.popLast() else { return nil }
        past.append(current); return value
    }
}
struct AdvancedTextEditor: View {
    let item: Entry
    @ObservedObject var store: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var original: Data? = nil
    @State private var history = EditorHistory()
    @State private var issue: String? = nil
    @State private var notice: String? = nil
    @State private var needle = ""
    @State private var replacement = ""
    @State private var caseSensitive = false
    @State private var findPanel = false
    @State private var comparison = false
    @State private var closeConfirm = false
    @State private var basic = false
    @State private var focusRange: NSRange? = nil
    @State private var matchIndex = -1
    @State private var syntax = true
    private var ext: String { item.url.pathExtension.lowercased() }
    private var dirty: Bool { original.map { $0 != Data(text.utf8) } ?? false }
    var body: some View {
        NavigationStack {
            Group {
                if let issue = issue {
                    VStack(spacing:14) {
                        Text(issue).padding()
                        if item.bytes <= 2_000_000 && item.bytes > Int64(EditorTools.limit) { Button("Mở trình sửa cơ bản") { basic = true }.buttonStyle(.borderedProminent) }
                    }
                } else if original != nil {
                    VStack(spacing:0) {
                        editorToolbar
                        if findPanel { findControls }
                        NumberedCodeEditor(text:Binding(get:{text},set:{change($0)}),ext:ext,highlight:syntax,focusRange:$focusRange)
                        HStack {
                            Text("\(text.utf8.count) byte · \(text.components(separatedBy:"\n").count) dòng")
                            Spacer()
                            if dirty { Text("Chưa lưu").foregroundColor(.orange) }
                        }.font(.caption2).padding(8)
                    }
                } else { ProgressView("Đang mở tập tin…") }
            }
            .navigationTitle(item.name).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement:.cancellationAction) { Button("Đóng") { if dirty { closeConfirm = true } else { dismiss() } } }
                ToolbarItem(placement:.confirmationAction) { Button("Lưu") { save() }.disabled(original == nil || !dirty) }
            }
            .alert("Trình soạn thảo",isPresented:Binding(get:{notice != nil},set:{if !$0 {notice = nil}})) { Button("OK") {notice = nil} } message:{Text(notice ?? "")}
            .confirmationDialog("Bỏ thay đổi chưa lưu?",isPresented:$closeConfirm,titleVisibility:.visible) {
                Button("Bỏ thay đổi",role:.destructive) { dismiss() }
                Button("Tiếp tục",role:.cancel) {}
            }
            .sheet(isPresented:$comparison) { compareView }
            .sheet(isPresented:$basic) { TextEditorView(item:item,store:store) }
        }.interactiveDismissDisabled(dirty).onAppear { if original == nil && issue == nil { load() } }
    }
    private var editorToolbar: some View {
        HStack(spacing:8) {
            Button { if let value = history.undo(text) { text = value; matchIndex = -1 } } label:{Image(systemName:"arrow.uturn.backward")}.disabled(history.past.isEmpty).accessibilityLabel("Hoàn tác")
            Button { if let value = history.redo(text) { text = value; matchIndex = -1 } } label:{Image(systemName:"arrow.uturn.forward")}.disabled(history.future.isEmpty).accessibilityLabel("Làm lại")
            Button { findPanel.toggle() } label:{Image(systemName:"magnifyingglass")}.accessibilityLabel("Tìm và thay thế")
            Spacer()
            Menu {
                Toggle("Tô màu cú pháp",isOn:$syntax)
                Button("Kiểm tra cú pháp") { do { try EditorTools.validate(text,ext:ext); notice = ["json","xml","plist","mobileconfig"].contains(ext) ? "Cấu trúc hợp lệ." : "Văn bản UTF-8 hợp lệ; không có bộ kiểm tra ngôn ngữ này." } catch { notice = error.localizedDescription } }
                if ext == "json" { Button("Định dạng JSON") { format() } }
                if ext == "xml" { Button("Căn lề XML đơn giản") { format() } }
                Button("So sánh với bản gốc") { comparison = true }
            } label:{Label("Công cụ",systemImage:"ellipsis.circle")}
        }.buttonStyle(.bordered).padding(10)
    }
    private var findControls: some View {
        VStack(spacing:7) {
            TextField("Tìm",text:$needle).textFieldStyle(.roundedBorder).autocorrectionDisabled().onChange(of:needle) { _ in matchIndex = -1 }
            TextField("Thay bằng",text:$replacement).textFieldStyle(.roundedBorder).autocorrectionDisabled()
            Toggle("Phân biệt hoa thường",isOn:$caseSensitive).font(.caption).onChange(of:caseSensitive) { _ in matchIndex = -1 }
            HStack {
                Button("Tìm tiếp") { findNext() }
                Spacer()
                Button("Thay tất cả") {
                    do { change(try EditorTools.replaceAll(text,needle:needle,replacement:replacement,caseSensitive:caseSensitive)) }
                    catch { notice = error.localizedDescription }
                }.disabled(needle.isEmpty)
            }.buttonStyle(.bordered)
        }.padding(.horizontal,12).padding(.bottom,8)
    }
    private var compareView: some View {
        NavigationStack {
            List {
                Section { Text("So sánh theo vị trí dòng, tối đa 2.000 dòng và 400 mục thay đổi. Không phải bản vá.").font(.caption) }
                let rows = EditorTools.diff(original.map { String(decoding:$0,as:UTF8.self) } ?? "",text)
                if rows.isEmpty { Text("Không thấy khác biệt trong phạm vi so sánh.") }
                ForEach(rows) { row in
                    Text("\(row.kind) \(row.number)  \(row.text)").font(.system(.caption,design:.monospaced)).foregroundColor(row.kind == "+" ? .green : .red).textSelection(.enabled)
                }
            }.navigationTitle("So sánh").toolbar { ToolbarItem(placement:.confirmationAction) { Button("Xong") { comparison = false } } }
        }
    }
    private func change(_ newText: String) {
        guard newText != text else { return }
        guard newText.utf8.count <= EditorTools.limit else { notice = EditorProblem.size.localizedDescription; return }
        history.record(text); text = newText; matchIndex = -1
    }
    private func findNext() {
        let ranges = EditorTools.matches(text,needle:needle,caseSensitive:caseSensitive)
        guard !ranges.isEmpty else { notice = "Không tìm thấy."; return }
        matchIndex = (matchIndex+1) % ranges.count
        focusRange = ranges[matchIndex]
    }
    private func format() {
        do {
            let result = try ext == "json" ? EditorTools.prettyJSON(text) : EditorTools.prettyXML(text)
            change(result)
        } catch { notice = error.localizedDescription }
    }
    private func load() {
        do {
            guard store.valid(item.url), (try item.url.resourceValues(forKeys:[.isSymbolicLinkKey])).isSymbolicLink != true else { throw EditorProblem.syntax }
            let handle = try FileHandle(forReadingFrom:item.url)
            defer { try? handle.close() }
            let data = try handle.read(upToCount:EditorTools.limit+1) ?? Data()
            guard data.count <= EditorTools.limit else { throw EditorProblem.size }
            guard let value = String(data:data,encoding:.utf8) else { throw EditorProblem.encoding }
            text = value; original = data
        } catch { issue = error.localizedDescription }
    }
    private func save() {
        do {
            guard let original = original else { return }
            try EditorTools.validate(text,ext:ext)
            try BackupWrite.save(Data(text.utf8),to:item.url,store:store,original:original)
            self.original = Data(text.utf8)
            store.refresh(); dismiss()
        } catch { notice = error.localizedDescription }
    }
}
struct NumberedCodeEditor: UIViewRepresentable {
    @Binding var text: String
    let ext: String
    let highlight: Bool
    @Binding var focusRange: NSRange?
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIView(context: Context) -> CodeTextView {
        let view = CodeTextView()
        view.delegate = context.coordinator
        view.font = .monospacedSystemFont(ofSize:14,weight:.regular)
        view.textColor = .label
        view.backgroundColor = .systemBackground
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.textContainerInset = UIEdgeInsets(top:10,left:48,bottom:12,right:8)
        view.text = text
        view.updateNumbers()
        context.coordinator.color(view)
        return view
    }
    func updateUIView(_ view: CodeTextView,context: Context) {
        context.coordinator.parent = self
        if view.text != text {
            let location = min(view.selectedRange.location,(text as NSString).length)
            view.text = text; view.selectedRange = NSRange(location:location,length:0)
            view.updateNumbers(); context.coordinator.color(view)
        } else if context.coordinator.lastHighlight != highlight {
            context.coordinator.color(view)
        }
        if let range = focusRange, NSMaxRange(range) <= (view.text as NSString).length {
            view.selectedRange = range; view.scrollRangeToVisible(range)
            DispatchQueue.main.async { if self.focusRange == range { self.focusRange = nil } }
        }
    }
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: NumberedCodeEditor
        var lastHighlight = true
        private var pending: DispatchWorkItem?
        init(_ parent: NumberedCodeEditor) { self.parent = parent }
        func textView(_ textView: UITextView,shouldChangeTextIn range:NSRange,replacementText replacement:String) -> Bool {
            let next = (textView.text as NSString).replacingCharacters(in:range,with:replacement)
            return next.utf8.count <= EditorTools.limit
        }
        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text
            guard let view = textView as? CodeTextView else { return }
            view.updateNumbers()
            pending?.cancel()
            let item = DispatchWorkItem { [weak self,weak view] in if let self = self, let view = view { self.color(view) } }
            pending = item
            DispatchQueue.main.asyncAfter(deadline:.now()+0.25,execute:item)
        }
        func scrollViewDidScroll(_ scrollView: UIScrollView) { (scrollView as? CodeTextView)?.gutter.setNeedsDisplay() }
        func color(_ view: CodeTextView) {
            lastHighlight = parent.highlight
            let value = view.text ?? ""
            let storage = view.textStorage
            let full = NSRange(location:0,length:storage.length)
            guard full.length > 0 else { return }
            let position = view.selectedRange
            storage.beginEditing()
            storage.addAttributes([.foregroundColor:UIColor.label,.font:UIFont.monospacedSystemFont(ofSize:14,weight:.regular)],range:full)
            if parent.highlight && value.utf8.count <= 160000 {
                let patterns: [(String,UIColor)] = [
                    (#""(?:\\.|[^"\\])*""#, .systemGreen),
                    (#"\b(?:true|false|null|let|var|func|struct|class|return|import|if|else|const|function)\b"#,.systemPurple),
                    (#"\b-?\d+(?:\.\d+)?\b"#,.systemOrange),
                    (#"(?m)//[^\r\n]*|#[^\r\n]*"#,.secondaryLabel)
                ]
                let xml: [(String,UIColor)] = [(#"</?[\w:.-]+"#,.systemBlue),(#""[^"]*"|'[^']*'"#,.systemGreen),(#"<!--[\s\S]*?-->"#,.secondaryLabel)]
                let active = ["xml","plist","mobileconfig","html"].contains(parent.ext) ? xml : patterns
                for (pattern,color) in active {
                    guard let regex = try? NSRegularExpression(pattern:pattern) else { continue }
                    for m in regex.matches(in:value,range:full) { storage.addAttribute(.foregroundColor,value:color,range:m.range) }
                }
            }
            storage.endEditing()
            view.selectedRange = position
            view.gutter.setNeedsDisplay()
        }
    }
}
final class CodeTextView: UITextView {
    lazy var gutter = CodeGutter(owner:self)
    var starts: [Int] = [0]
    init() {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size:.zero)
        storage.addLayoutManager(layout); layout.addTextContainer(container)
        super.init(frame:.zero,textContainer:container)
        container.widthTracksTextView = true
        addSubview(gutter)
    }
    required init?(coder:NSCoder) { fatalError("init(coder:) not supported") }
    func updateNumbers() {
        starts = [0]
        let ns = (text ?? "") as NSString
        for i in 0..<ns.length where ns.character(at:i) == 10 { starts.append(i+1) }
        gutter.setNeedsDisplay()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        gutter.frame = CGRect(x:contentOffset.x,y:contentOffset.y,width:43,height:bounds.height)
        bringSubviewToFront(gutter); gutter.setNeedsDisplay()
    }
    func lineNumber(_ char: Int) -> Int {
        var lo = 0, hi = starts.count
        while lo < hi { let mid = (lo+hi)/2; if starts[mid] <= char { lo = mid+1 } else { hi = mid } }
        return max(1,lo)
    }
}
final class CodeGutter: UIView {
    weak var owner: CodeTextView?
    init(owner:CodeTextView) { self.owner = owner; super.init(frame:.zero); isUserInteractionEnabled = false; backgroundColor = .secondarySystemBackground; isOpaque = true }
    required init?(coder:NSCoder) { fatalError("init(coder:) not supported") }
    override func draw(_ rect:CGRect) {
        guard let view = owner else { return }
        UIColor.secondarySystemBackground.setFill(); UIRectFill(rect)
        let layout = view.layoutManager
        let visible = CGRect(x:0,y:max(0,view.contentOffset.y-view.textContainerInset.top),width:view.textContainer.size.width,height:bounds.height+20)
        let range = layout.glyphRange(forBoundingRect:visible,in:view.textContainer)
        let attributes: [NSAttributedString.Key:Any] = [.font:UIFont.monospacedDigitSystemFont(ofSize:11,weight:.regular),.foregroundColor:UIColor.secondaryLabel]
        var last = 0
        if range.length > 0 {
            layout.enumerateLineFragments(forGlyphRange:range) { fragment,_,_,glyphs,_ in
                let character = layout.characterIndexForGlyph(at:glyphs.location)
                let line = view.lineNumber(character)
                if line != last {
                    last = line
                    let y = fragment.minY+view.textContainerInset.top-view.contentOffset.y+2
                    let label = String(line) as NSString
                    let width = label.size(withAttributes:attributes).width
                    label.draw(at:CGPoint(x:max(2,38-width),y:y),withAttributes:attributes)
                }
            }
        } else if (view.text ?? "").isEmpty {
            ("1" as NSString).draw(at:CGPoint(x:32,y:10-view.contentOffset.y),withAttributes:attributes)
        }
    }
}
