import Foundation
import SwiftUI

enum DownloadError: LocalizedError {
    case invalidURL, storage, tooLarge, unsafeFolder, invalidResponse
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Chỉ hỗ trợ URL HTTPS không chứa tên đăng nhập hoặc mật khẩu."
        case .storage: return "Không đủ dung lượng trống để tải."
        case .tooLarge: return "Tệp vượt giới hạn 512 MB."
        case .unsafeFolder: return "Thư mục Downloads không hợp lệ."
        case .invalidResponse: return "Máy chủ trả về phản hồi không hợp lệ."
        }
    }
}
enum DownloadPolicy {
    static let maxBytes: Int64 = 512 * 1024 * 1024
    static let reserve: Int64 = 32 * 1024 * 1024
    static func url(_ input: String) -> URL? {
        guard let parts = URLComponents(string:input.trimmingCharacters(in:.whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, let url = parts.url else { return nil }
        return url
    }
    static func filename(_ suggested: String?) -> String {
        let input = suggested ?? "download"
        let cleaned = input.unicodeScalars.map { scalar -> String in
            if CharacterSet.controlCharacters.contains(scalar) || "/\\:".unicodeScalars.contains(scalar) { return "_" }
            return String(scalar)
        }.joined().trimmingCharacters(in:.whitespacesAndNewlines)
        let name = String(cleaned.prefix(120))
        return name.isEmpty || name.hasPrefix(".") ? "download" : name
    }
    static func check(expected: Int64, received: Int64, capacity: Int64) throws {
        guard received >= 0, received <= maxBytes, expected <= maxBytes else { throw DownloadError.tooLarge }
        let needed = expected > 0 ? max(expected,received) : received
        guard capacity >= reserve, needed <= capacity - reserve else { throw DownloadError.storage }
    }
    static func folder(root: URL) throws -> URL {
        let fm = FileManager.default
        let safeRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        let dest = safeRoot.appendingPathComponent("Downloads",isDirectory:true)
        guard dest.standardizedFileURL.resolvingSymlinksInPath().path == dest.path else { throw DownloadError.unsafeFolder }
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath:dest.path,isDirectory:&isDirectory) { guard isDirectory.boolValue else { throw DownloadError.unsafeFolder } }
        else { try fm.createDirectory(at:dest,withIntermediateDirectories:false) }
        return dest
    }
    static func unique(in folder: URL, name: String) -> URL {
        let fm = FileManager.default
        let first = folder.appendingPathComponent(filename(name))
        var result = first
        var n = 2
        while fm.fileExists(atPath:result.path) || (try? result.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) == true {
            let ext = first.pathExtension
            result = folder.appendingPathComponent(first.deletingPathExtension().lastPathComponent + " (\(n))" + (ext.isEmpty ? "" : "." + ext))
            n += 1
        }
        return result
    }
}
struct DownloadHistory: Codable, Identifiable {
    var id = UUID()
    let name: String
    let bytes: Int64
    let date: Date
}
struct DownloadJob: Identifiable {
    enum Status: String { case queued = "Đang chờ", running = "Đang tải", pausing = "Đang tạm dừng", paused = "Tạm dừng", done = "Hoàn tất", failed = "Lỗi", cancelled = "Đã hủy" }
    let id = UUID()
    let url: URL
    var name: String
    var status: Status = .queued
    var received: Int64 = 0
    var expected: Int64 = -1
    var speed: Double = 0
    var resumeData: Data? = nil
    var error: String? = nil
}
final class DownloadManager: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published private(set) var jobs: [DownloadJob] = []
    @Published private(set) var history: [DownloadHistory] = []
    @Published var message: String? = nil
    private var root: URL?
    private var saved: (() -> Void)?
    private var activeID: UUID?
    private var task: URLSessionDownloadTask?
    private var capacity: Int64 = 0
    private var sampleTime = Date()
    private var sampleBytes: Int64 = 0
    private let historyKey = "SangFile.DownloadHistory.v1"
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 3600
        return URLSession(configuration:config,delegate:self,delegateQueue:OperationQueue.main)
    }()
    override init() {
        super.init()
        if let data = UserDefaults.standard.data(forKey:historyKey), let items = try? JSONDecoder().decode([DownloadHistory].self,from:data) { history = items }
    }
    func configure(root: URL,onSaved: @escaping () -> Void) {
        self.root = root
        self.saved = onSaved
    }
    func enqueue(_ input: String) {
        guard let url = DownloadPolicy.url(input) else { message = DownloadError.invalidURL.localizedDescription; return }
        guard jobs.filter({[.queued,.running,.pausing,.paused].contains($0.status)}).count < 20 else { message = "Tối đa 20 tác vụ chưa hoàn thành."; return }
        jobs.append(DownloadJob(url:url,name:DownloadPolicy.filename(url.lastPathComponent)))
        pump()
    }
    private func index(_ id: UUID) -> Int? { jobs.firstIndex { $0.id == id } }
    private func active(_ candidate: URLSessionTask) -> Int? {
        guard let task = task, task.taskIdentifier == candidate.taskIdentifier, let id = activeID else { return nil }
        return index(id)
    }
    private func pump() {
        guard activeID == nil, let root = root else { return }
        guard let i = jobs.firstIndex(where:{$0.status == .queued}) else { return }
        do {
            let folder = try DownloadPolicy.folder(root:root)
            let available = try folder.resourceValues(forKeys:[.volumeAvailableCapacityKey]).volumeAvailableCapacity ?? 0
            capacity = Int64(available)
            try DownloadPolicy.check(expected:-1,received:0,capacity:capacity)
            activeID = jobs[i].id
            jobs[i].status = .running
            jobs[i].speed = 0
            jobs[i].error = nil
            let newTask: URLSessionDownloadTask
            if let data = jobs[i].resumeData {
                newTask = session.downloadTask(withResumeData:data)
                jobs[i].resumeData = nil
            } else {
                jobs[i].received = 0
                jobs[i].expected = -1
                newTask = session.downloadTask(with:jobs[i].url)
            }
            sampleBytes = jobs[i].received
            sampleTime = Date()
            task = newTask
            newTask.resume()
        } catch {
            jobs[i].status = .failed
            jobs[i].error = error.localizedDescription
            pump()
        }
    }
    private func finish(_ i: Int,status: DownloadJob.Status,error: String? = nil) {
        jobs[i].status = status
        jobs[i].error = error
        jobs[i].speed = 0
        activeID = nil
        task = nil
        pump()
    }
    func pause(_ id: UUID) {
        guard let i = index(id), jobs[i].status == .running, activeID == id, let current = task else { return }
        jobs[i].status = .pausing
        current.cancel(byProducingResumeData:{ [weak self] data in
            DispatchQueue.main.async {
                guard let self = self, let j = self.index(id), self.activeID == id, self.jobs[j].status == .pausing else { return }
                self.jobs[j].resumeData = data
                self.finish(j,status:.paused,error:data == nil ? "Máy chủ không cung cấp dữ liệu tiếp tục; lần sau tải lại từ đầu." : nil)
            }
        })
    }
    func resume(_ id: UUID) {
        guard let i = index(id), [.paused,.failed].contains(jobs[i].status) else { return }
        jobs[i].status = .queued
        jobs[i].error = nil
        pump()
    }
    func cancel(_ id: UUID) {
        guard let i = index(id), [.queued,.running,.pausing,.paused].contains(jobs[i].status) else { return }
        jobs[i].resumeData = nil
        if activeID == id {
            let old = task
            finish(i,status:.cancelled)
            old?.cancel()
        } else { jobs[i].status = .cancelled; jobs[i].error = nil }
    }
    func removeFinished() {
        jobs.removeAll { [.done,.failed,.cancelled].contains($0.status) }
    }
    func clearHistory() { history = []; persist() }
    private func persist() {
        if let data = try? JSONEncoder().encode(history) { UserDefaults.standard.set(data,forKey:historyKey) }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,newRequest request: URLRequest,completionHandler: @escaping (URLRequest?) -> Void) {
        if let url = request.url, DownloadPolicy.url(url.absoluteString) != nil { completionHandler(request) }
        else { completionHandler(nil) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,didWriteData bytesWritten: Int64,totalBytesWritten: Int64,totalBytesExpectedToWrite: Int64) {
        guard let i = active(downloadTask), jobs[i].status == .running else { return }
        do { try DownloadPolicy.check(expected:totalBytesExpectedToWrite,received:totalBytesWritten,capacity:capacity) }
        catch { finish(i,status:.failed,error:error.localizedDescription); downloadTask.cancel(); return }
        let now = Date(), elapsed = now.timeIntervalSince(sampleTime)
        jobs[i].received = totalBytesWritten
        jobs[i].expected = totalBytesExpectedToWrite
        if elapsed >= 0.5 {
            jobs[i].speed = max(0,Double(totalBytesWritten-sampleBytes)/elapsed)
            sampleTime = now
            sampleBytes = totalBytesWritten
        }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,didFinishDownloadingTo location: URL) {
        guard let i = active(downloadTask), jobs[i].status == .running else { return }
        do {
            guard let root = root, let response = downloadTask.response as? HTTPURLResponse,
                  (200...299).contains(response.statusCode), let url = response.url,
                  DownloadPolicy.url(url.absoluteString) != nil else { throw DownloadError.invalidResponse }
            let size = Int64(try location.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0)
            try DownloadPolicy.check(expected:size,received:size,capacity:capacity)
            let folder = try DownloadPolicy.folder(root:root)
            let dest = DownloadPolicy.unique(in:folder,name:response.suggestedFilename ?? jobs[i].name)
            try FileManager.default.moveItem(at:location,to:dest)
            jobs[i].name = dest.lastPathComponent
            jobs[i].received = size
            jobs[i].expected = size
            history.insert(DownloadHistory(name:dest.lastPathComponent,bytes:size,date:Date()),at:0)
            history = Array(history.prefix(200))
            persist()
            saved?()
            finish(i,status:.done)
        } catch { finish(i,status:.failed,error:error.localizedDescription) }
    }
    func urlSession(_ session: URLSession,task: URLSessionTask,didCompleteWithError error: Error?) {
        guard let i = active(task), jobs[i].status == .running else { return }
        if let error = error {
            jobs[i].resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
            finish(i,status:.failed,error:error.localizedDescription)
        } else { finish(i,status:.failed,error:DownloadError.invalidResponse.localizedDescription) }
    }
}
struct DownloadCenter: View {
    @ObservedObject var manager: DownloadManager
    @State private var input = ""
    @State private var confirmClear = false
    var body: some View {
        List {
            Section("Tải tập tin HTTPS") {
                TextField("https://example.com/file.zip",text:$input)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button { manager.enqueue(input); if DownloadPolicy.url(input) != nil { input = "" } } label: { Label("Thêm vào hàng đợi",systemImage:"plus.circle.fill") }.disabled(input.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                Text("Lưu trong Workspace/Downloads. Giới hạn 512 MB mỗi tệp, tải tuần tự, không ghi đè.").font(.caption).foregroundColor(.secondary)
            }
            Section("Hàng đợi") {
                if manager.jobs.isEmpty { Text("Chưa có tác vụ tải.").foregroundColor(.secondary) }
                ForEach(manager.jobs) { job in jobRow(job) }
                Button("Dọn tác vụ đã kết thúc") { manager.removeFinished() }.disabled(manager.jobs.isEmpty)
            }
            Section("Lịch sử tải thành công") {
                if manager.history.isEmpty { Text("Chưa có lịch sử.").foregroundColor(.secondary) }
                ForEach(manager.history) { entry in
                    VStack(alignment:.leading,spacing:4) {
                        Text(entry.name).font(.headline)
                        Text(sizeText(entry.bytes) + " · " + entry.date.formatted(date:.abbreviated,time:.shortened)).font(.caption).foregroundColor(.secondary)
                    }
                }
                Button("Xóa lịch sử",role:.destructive) { confirmClear = true }.disabled(manager.history.isEmpty)
            }
            Section { Text("Tạm dừng/tiếp tục phụ thuộc máy chủ. Hàng đợi và dữ liệu tiếp tục chỉ giữ trong phiên ứng dụng; iOS có thể dừng tải khi ứng dụng bị treo hoặc đóng. Lịch sử tải thành công được lưu cục bộ.").font(.footnote).foregroundColor(.secondary) }
        }.navigationTitle("Tải xuống")
            .alert("Tải xuống",isPresented:Binding(get:{manager.message != nil},set:{if !$0 {manager.message = nil}})) { Button("OK") { manager.message = nil } } message: { Text(manager.message ?? "") }
            .confirmationDialog("Xóa lịch sử tải? Tập tin đã tải vẫn được giữ.",isPresented:$confirmClear,titleVisibility:.visible) {
                Button("Xóa lịch sử",role:.destructive) { manager.clearHistory() }
                Button("Hủy",role:.cancel) {}
            }
    }
    private func jobRow(_ job: DownloadJob) -> some View {
        VStack(alignment:.leading,spacing:8) {
            Text(job.name).font(.headline).lineLimit(2)
            Text(job.status.rawValue).font(.caption).foregroundColor(.secondary)
            if job.status == .running || job.status == .paused || job.status == .pausing {
                if job.expected > 0 { ProgressView(value:min(1,Double(job.received)/Double(job.expected))) }
                else if job.status == .running { ProgressView() }
                Text(sizeText(job.received) + (job.expected > 0 ? " / " + sizeText(job.expected) : ""))
                    .font(.caption).monospacedDigit()
                if job.status == .running { Text(sizeText(Int64(max(0,job.speed))) + "/s").font(.caption).monospacedDigit() }
            }
            if let error = job.error { Text(error).font(.caption).foregroundColor(.secondary) }
            HStack {
                if job.status == .running { Button("Tạm dừng") { manager.pause(job.id) }.buttonStyle(.bordered) }
                if job.status == .paused || job.status == .failed { Button(job.resumeData == nil ? "Tải lại" : "Tiếp tục") { manager.resume(job.id) }.buttonStyle(.borderedProminent) }
                if [.queued,.running,.pausing,.paused].contains(job.status) { Button("Hủy",role:.destructive) { manager.cancel(job.id) }.buttonStyle(.bordered) }
            }
        }.padding(.vertical,5)
    }
}
