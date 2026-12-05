import Foundation
import SwiftUI

@MainActor
struct HexEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: HexEditorModel
    @State private var query = ""
    @State private var queryType = QueryType.text
    @State private var address = ""
    @State private var value = ""
    @State private var confirmingExit = false
    @State private var confirmingSave = false

    private enum QueryType: String, CaseIterable {
        case text = "Văn bản", bytes = "HEX"
    }

    /// Present as a sheet with the app's existing Workspace directory.
    init(url: URL, workspaceURL: URL) {
        _model = StateObject(wrappedValue: HexEditorModel(url: url, workspaceURL: workspaceURL))
    }

    var body: some View {
        NavigationStack { editor }
            .interactiveDismissDisabled(model.dirty || model.saving)
    }

    private var editor: some View {
        Form {
            Section {
                HStack(spacing:10) { DragonSeal().frame(width:32,height:32); VStack(alignment:.leading) { Text("HEX WORKBENCH").font(.caption2.weight(.semibold)).foregroundColor(DragonPalette.adaptiveGold); Text(model.url.lastPathComponent).font(.headline).lineLimit(2) } }
                if model.isOpen {
                    Text("\(model.size) byte")
                    if model.dirty { Label("Có thay đổi chưa lưu", systemImage: "pencil") }
                }
                if model.busy { ProgressView(model.activity) }
                if let message = model.message {
                    Text(message).accessibilityLabel("Thông báo. " + message)
                }
                if model.cancellable {
                    Button("Hủy tác vụ") { model.cancel() }
                }
                if !model.isOpen && !model.busy {
                    Button("Mở lại tập tin") { model.open() }
                }
            }
            if model.isOpen {
                Group {
                    byteSection
                    editSection
                    searchSection
                    analyzerSection
                }
                .disabled(model.busy)
            }
        }
        .navigationTitle("Trình sửa HEX")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Đóng") {
                    if model.dirty { confirmingExit = true } else { dismiss() }
                }.disabled(model.saving)
            }
            if model.dirty {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Lưu") { confirmingSave = true }.disabled(model.busy)
                }
            }
        }
        .confirmationDialog("Bỏ các thay đổi chưa lưu?", isPresented: $confirmingExit, titleVisibility: .visible) {
            Button("Bỏ thay đổi và đóng", role: .destructive) { dismiss() }
            Button("Tiếp tục sửa", role: .cancel) {}
        }
        .confirmationDialog("Tạo bản sao lưu và ghi thay đổi vào tập tin?", isPresented: $confirmingSave, titleVisibility: .visible) {
            Button("Sao lưu và lưu") { model.save() }
            Button("Hủy", role: .cancel) {}
        }
        .onAppear { if !model.isOpen { model.open() } }
        .onDisappear { if model.cancellable { model.cancel() } }
        .onChange(of: model.selected) { _ in value = model.selectedHex }
        .onChange(of: model.bytes) { _ in value = model.selectedHex }
    }

    private var byteSection: some View {
        Section("Vị trí · HEX · ASCII") {
            if model.bytes.isEmpty {
                Text("Tập tin trống.")
            } else {
                ScrollView(.horizontal) {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(Array(stride(from: 0, to: model.bytes.count, by: 8)), id: \.self) { start in
                            byteRow(start: start)
                        }
                    }
                    .font(.system(.caption, design: .monospaced))
                    .fixedSize(horizontal: true, vertical: false)
                }
                HStack {
                    Button("Trước") { model.jump(model.start - HexEditorModel.pageSize) }
                        .disabled(model.start == 0)
                    Spacer()
                    Text("Trang \(model.start / HexEditorModel.pageSize + 1)/\(model.size == 0 ? 0 : (model.size-1)/HexEditorModel.pageSize+1)")
                    Spacer()
                    Button("Sau") { model.jump(model.start + HexEditorModel.pageSize) }
                        .disabled(model.size - model.start <= HexEditorModel.pageSize)
                }
                .buttonStyle(.borderless)
                TextField("Vị trí HEX, ví dụ 1A0", text: $address)
                    .autocorrectionDisabled().textInputAutocapitalization(.characters)
                Button("Đến vị trí") {
                    let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
                    let digits = input.lowercased().hasPrefix("0x") ? String(input.dropFirst(2)) : input
                    guard let offset = UInt64(digits, radix: 16), offset < model.size else {
                        model.message = "Vị trí phải là số HEX nằm trong tập tin."
                        return
                    }
                    model.jump(offset)
                }
            }
        }
    }

    private func byteRow(start: Int) -> some View {
        let end = min(start + 8, model.bytes.count)
        let row = model.bytes[start..<end]
        let ascii = String(row.map { (32...126).contains($0) ? Character(UnicodeScalar($0)) : "." })
        return HStack(spacing: 3) {
            Text(String(format: "%08llX", model.start + UInt64(start))).foregroundStyle(.secondary)
            ForEach(start..<end, id: \.self) { i in
                let position = model.start + UInt64(i)
                let hex = String(format: "%02X", model.bytes[i])
                Button {
                    model.select(position)
                    value = hex
                } label: {
                    Text(hex).padding(.horizontal, 3).frame(minHeight: 36)
                        .background(model.selected == position ? Color.accentColor.opacity(0.22) : Color.clear,in:RoundedRectangle(cornerRadius:5))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Vị trí \(position), byte \(hex)")
                .accessibilityAddTraits(model.selected == position ? .isSelected : [])
            }
            Text(ascii).padding(.leading, 3)
        }
    }

    private var editSection: some View {
        Section("Chỉnh sửa byte") {
            if let selected = model.selected {
                Text("Vị trí 0x" + String(selected, radix: 16, uppercase: true))
                TextField("Hai chữ số HEX", text: $value)
                    .autocorrectionDisabled().textInputAutocapitalization(.characters)
                Button("Thay byte") {
                    guard let data = Self.parseHex(value), data.count == 1, let byte = data.first else {
                        model.message = "Nhập hai chữ số HEX, ví dụ FF."
                        return
                    }
                    model.replace(byte)
                }
            }
            HStack {
                Button("Hoàn tác") { model.history(undo: true) }.disabled(!model.canUndo)
                Spacer()
                Button("Làm lại") { model.history(undo: false) }.disabled(!model.canRedo)
            }.buttonStyle(.borderless)
        }
    }

    private var searchSection: some View {
        Section("Tìm trong tập tin") {
            Picker("Kiểu tìm kiếm", selection: $queryType) {
                ForEach(QueryType.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            TextField(queryType == .text ? "Chuỗi UTF-8" : "Dãy byte, ví dụ 50 4B", text: $query)
                .autocorrectionDisabled().textInputAutocapitalization(.never)
            HStack {
                Button("Tìm từ đầu") { find(next: false) }
                Spacer()
                Button("Tìm tiếp") { find(next: true) }.disabled(model.selected == nil)
            }.buttonStyle(.borderless).disabled(query.isEmpty)
        }
    }

    private func find(next: Bool) {
        let data = queryType == .text ? Data(query.utf8) : Self.parseHex(query)
        guard let data = data, !data.isEmpty else {
            model.message = "Nhập các cặp chữ số HEX, ví dụ 00 FF."
            return
        }
        model.find(data, from: next ? (model.selected ?? 0) + 1 : 0)
    }

    private static func parseHex(_ source: String) -> Data? {
        let digits = source.filter { !$0.isWhitespace }
        guard !digits.isEmpty, digits.count.isMultiple(of: 2), digits.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        var result = Data()
        var cursor = digits.startIndex
        while cursor < digits.endIndex {
            let end = digits.index(cursor, offsetBy: 2)
            guard let byte = UInt8(digits[cursor..<end], radix: 16) else { return nil }
            result.append(byte)
            cursor = end
        }
        return result
    }

    private var analyzerSection: some View {
        Section("Phân tích tập tin đã lưu") {
            Button("Đọc thông tin và tính mã băm") { model.analyze() }
                .disabled(model.dirty)
            if model.dirty { Text("Lưu thay đổi trước khi tính mã băm.").foregroundStyle(.secondary) }
            if let info = model.analysis {
                Text(info.signature)
                Text(info.encoding).font(.caption)
                if let warning = info.extensionWarning { Label(warning,systemImage:"exclamationmark.triangle").foregroundColor(.orange) }
                if let date = info.modifiedAt { Text("Sửa lần cuối " + date.formatted()) }
                digest("SHA-256", info.sha256)
                digest("SHA-512", info.sha512)
            }
        }
    }

    private func digest(_ name: String, _ hash: String) -> some View {
        VStack(alignment: .leading) {
            Text(name).font(.caption).foregroundStyle(.secondary)
            Text(hash).font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
        }
    }
}

@MainActor
private final class HexEditorModel: ObservableObject {
    static let pageSize: UInt64 = 64
    let url: URL
    private let workspaceURL: URL
    private var session: HexSession?
    private var task: Task<Void, Never>?
    @Published var message: String?
    @Published private(set) var isOpen = false
    @Published private(set) var busy = false
    @Published private(set) var saving = false
    @Published private(set) var cancellable = false
    @Published private(set) var activity = ""
    @Published private(set) var size: UInt64 = 0
    @Published private(set) var start: UInt64 = 0
    @Published private(set) var bytes: [UInt8] = []
    @Published private(set) var selected: UInt64?
    @Published private(set) var dirty = false
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    @Published private(set) var analysis: FileAnalysis?

    init(url: URL, workspaceURL: URL) {
        self.url = url
        self.workspaceURL = workspaceURL
    }

    var selectedHex: String {
        guard let selected = selected, selected >= start, selected - start < UInt64(bytes.count) else { return "" }
        return String(format: "%02X", bytes[Int(selected - start)])
    }

    func open() {
        run("Đang mở tập tin") {
            let url = self.url, root = self.workspaceURL
            let session = try await Task.detached(priority: .userInitiated) {
                try HexSession(fileURL: url, workspaceURL: root)
            }.value
            self.session = session
            self.size = session.size
            try await self.load(at: 0, session: session)
            self.isOpen = true
        }
    }

    func select(_ position: UInt64) { selected = position }

    private func load(at position: UInt64, session: HexSession) async throws {
        let page = position / Self.pageSize * Self.pageSize
        let count = Int(min(size - page, Self.pageSize))
        let data = try await session.read(offset: page, count: count)
        start = page
        bytes = Array(data)
        selected = data.isEmpty ? nil : position
    }

    func jump(_ position: UInt64) {
        guard let session = session, position < size else { return }
        run("Đang đọc trang") { try await self.load(at: position, session: session) }
    }

    func replace(_ value: UInt8) {
        guard let session = session, let offset = selected else { return }
        run("Đang thay byte") {
            try await session.replaceByte(at: offset, with: value)
            try await self.refresh(session)
        }
    }

    func history(undo: Bool) {
        guard let session = session else { return }
        run(undo ? "Đang hoàn tác" : "Đang làm lại") {
            if undo { try await session.undo() } else { try await session.redo() }
            try await self.refresh(session)
        }
    }

    private func refresh(_ session: HexSession) async throws {
        dirty = await session.isDirty
        canUndo = await session.canUndo
        canRedo = await session.canRedo
        analysis = nil
        try await load(at: selected ?? 0, session: session)
    }

    func find(_ data: Data, from offset: UInt64) {
        guard let session = session else { return }
        run("Đang tìm kiếm", canCancel: true) {
            guard offset < self.size, let match = try await session.search(data, from: offset) else {
                self.message = "Không tìm thấy từ vị trí bắt đầu đến cuối tập tin."
                return
            }
            try Task.checkCancellation()
            try await self.load(at: match, session: session)
            self.message = "Tìm thấy tại 0x" + String(match, radix: 16, uppercase: true)
        }
    }

    func save() {
        guard let session = session, dirty, !busy else { return }
        saving = true
        run("Đang sao lưu và lưu tập tin") {
            let backup = try await session.save()
            let original = self.url
            let root = self.workspaceURL
            let recorded = await Task.detached(priority:.utility) {
                do { try RecoveryStore(root:root).recordVersion(original:original,backup:backup); return true }
                catch { return false }
            }.value
            self.message = "Đã lưu. Bản sao lưu: " + backup.lastPathComponent + (recorded ? "" : " (chưa ghi được lịch sử)")
            try await self.refresh(session)
        }
    }

    func analyze() {
        run("Đang phân tích", canCancel: true) {
            self.analysis = nil
            self.analysis = try await FileAnalyzer.analyze(url: self.url, workspaceURL: self.workspaceURL)
        }
    }

    func cancel() { task?.cancel() }

    private func run(_ label: String, canCancel: Bool = false, operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        message = nil
        activity = label
        busy = true
        cancellable = canCancel
        task = Task {
            defer {
                busy = false
                cancellable = false
                saving = false
                task = nil
            }
            do { try await operation() }
            catch is CancellationError { message = "Đã hủy tác vụ." }
            catch { message = error.localizedDescription }
        }
    }
}
