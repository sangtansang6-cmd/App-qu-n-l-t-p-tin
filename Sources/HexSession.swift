import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

private enum HexFailure: String, LocalizedError {
    case path = "Tập tin phải nằm trong Workspace và không đi qua liên kết tượng trưng."
    case range = "Vị trí byte hoặc kích thước yêu cầu không hợp lệ."
    case stale = "Tập tin hoặc thư mục đã thay đổi. Hãy mở lại tập tin."
    case history = "Đã đạt giới hạn 65.536 lần chỉnh sửa. Hãy lưu trước khi tiếp tục."
    case clean = "Không có thay đổi cần lưu."
    case pattern = "Chuỗi tìm kiếm phải dài từ 1 đến 65.536 byte."
    var errorDescription: String? { rawValue }
}

private func fileError() -> NSError {
    NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
}

private final class HexDescriptor {
    let fd: Int32
    init(_ descriptor: Int32) throws {
        guard descriptor >= 0 else { throw fileError() }
        fd = descriptor
    }
    deinit { _ = close(fd) }

    func info() throws -> stat {
        var value = stat()
        guard fstat(fd, &value) == 0 else { throw fileError() }
        return value
    }
}

private func sameNode(_ a: stat, _ b: stat) -> Bool {
    a.st_dev == b.st_dev && a.st_ino == b.st_ino
}

private func sameVersion(_ a: stat, _ b: stat) -> Bool {
    guard sameNode(a, b), a.st_size == b.st_size else { return false }
    #if canImport(Darwin)
    let times = (a.st_mtimespec, b.st_mtimespec, a.st_ctimespec, b.st_ctimespec)
    #else
    let times = (a.st_mtim, b.st_mtim, a.st_ctim, b.st_ctim)
    #endif
    return times.0.tv_sec == times.1.tv_sec && times.0.tv_nsec == times.1.tv_nsec
        && times.2.tv_sec == times.3.tv_sec && times.2.tv_nsec == times.3.tv_nsec
}

private func openFolder(root: URL, components: [String]) throws -> HexDescriptor {
    let flags = O_NOFOLLOW | O_DIRECTORY | O_RDONLY | O_CLOEXEC
    var current = try HexDescriptor(open(root.path, flags))
    for component in components {
        current = try HexDescriptor(openat(current.fd, component, flags))
    }
    return current
}

private func loadBytes(_ file: HexDescriptor, offset: UInt64, count: Int) throws -> Data {
    var data = Data(count: count)
    try data.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
        var filled = 0
        while filled < count {
            let n = pread(file.fd, buffer.baseAddress!.advanced(by: filled), count - filled, off_t(offset) + off_t(filled))
            if n < 0 && errno == EINTR { continue }
            guard n >= 0 else { throw fileError() }
            guard n > 0 else { throw HexFailure.stale }
            filled += n
        }
    }
    return data
}

private func appendBytes(_ bytes: Data, to file: HexDescriptor) throws {
    try bytes.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
        var written = 0
        while written < buffer.count {
            let n = write(file.fd, buffer.baseAddress!.advanced(by: written), buffer.count - written)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw fileError() }
            written += n
        }
    }
}

/// Edits regular files in an app-owned workspace. Views call this actor off the main thread.
public actor HexSession {
    private static let blockSize = 65_536
    private static let commitLock = NSLock()
    private let root: URL
    private let parentComponents: [String]
    private let folder: HexDescriptor
    private let filename: String
    private var file: HexDescriptor
    private var baseline: stat
    public nonisolated let size: UInt64
    private var changes: [UInt64: UInt8] = [:]
    private struct Edit {
        let offset: UInt64
        let before: UInt8?
        let after: UInt8?
    }
    private var applied: [Edit] = []
    private var reverted: [Edit] = []
    public var canUndo: Bool { !applied.isEmpty }
    public var canRedo: Bool { !reverted.isEmpty }
    public var isDirty: Bool { !changes.isEmpty }

    public init(fileURL: URL, workspaceURL: URL) throws {
        guard fileURL.isFileURL, workspaceURL.isFileURL else { throw HexFailure.path }
        let base = workspaceURL.pathComponents
        let path = fileURL.pathComponents
        guard !path.contains(".."), !path.contains("."), !path.contains(where: { $0.utf8.contains(0) }),
              path.count > base.count, path.starts(with: base), let name = path.last else { throw HexFailure.path }
        // Resolve system aliases in the parent path while leaving the Workspace entry for O_NOFOLLOW.
        guard let rootName = base.last, rootName != "/" else { throw HexFailure.path }
        let root = workspaceURL.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(rootName, isDirectory: true)
        let components = Array(path.dropFirst(base.count).dropLast())
        let folder = try openFolder(root: root, components: components)
        let file = try HexDescriptor(openat(folder.fd, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK))
        let info = try file.info()
        guard (info.st_mode & S_IFMT) == S_IFREG, info.st_size >= 0 else { throw HexFailure.path }
        self.root = root
        self.parentComponents = components
        self.filename = name
        self.folder = folder
        self.file = file
        self.baseline = info
        self.size = UInt64(info.st_size)
    }

    private func verify() throws {
        let current = try openFolder(root: root, components: parentComponents)
        var entry = stat()
        guard try sameNode(current.info(), folder.info()),
              fstatat(folder.fd, filename, &entry, AT_SYMLINK_NOFOLLOW) == 0,
              sameVersion(entry, baseline) else { throw HexFailure.stale }
    }

    func analysisHandle() throws -> FileHandle {
        try verify()
        let descriptor = openat(folder.fd, filename, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard descriptor >= 0 else { throw fileError() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try validateAnalysis(handle)
        return handle
    }

    func validateAnalysis(_ handle: FileHandle) throws {
        var info = stat()
        guard fstat(handle.fileDescriptor, &info) == 0 else { throw fileError() }
        guard sameVersion(info, baseline) else { throw HexFailure.stale }
        try verify()
    }

    public func read(offset: UInt64, count: Int) throws -> Data {
        guard count >= 0, count <= 1_048_576, offset <= size else { throw HexFailure.range }
        try verify()
        var bytes = try loadBytes(file, offset: offset, count: Int(min(UInt64(count), size - offset)))
        for (position, byte) in changes where position >= offset && position - offset < UInt64(bytes.count) {
            bytes[Int(position - offset)] = byte
        }
        return bytes
    }

    public func replaceByte(at offset: UInt64, with value: UInt8) throws {
        guard offset < size else { throw HexFailure.range }
        try verify()
        let original = try loadBytes(file, offset: offset, count: 1)[0]
        let previous = changes[offset]
        guard value != (previous ?? original) else { return }
        guard applied.count < Self.blockSize else { throw HexFailure.history }
        let after = value == original ? nil : value
        applied.append(Edit(offset: offset, before: previous, after: after))
        changes[offset] = after
        reverted.removeAll()
    }

    public func undo() throws {
        guard let edit = applied.popLast() else { return }
        changes[edit.offset] = edit.before
        reverted.append(edit)
    }

    public func redo() throws {
        guard let edit = reverted.popLast() else { return }
        changes[edit.offset] = edit.after
        applied.append(edit)
    }

    private func overlay(_ bytes: inout Data, at start: UInt64, keys: [UInt64], cursor: inout Int) {
        let end = start + UInt64(bytes.count)
        while cursor < keys.count && keys[cursor] < end {
            let position = keys[cursor]
            if position >= start, let value = changes[position] { bytes[Int(position - start)] = value }
            cursor += 1
        }
    }

    /// KMP keeps matches across block boundaries and handles repetitive byte patterns in linear time.
    public func search(_ pattern: Data, from offset: UInt64 = 0) throws -> UInt64? {
        guard !pattern.isEmpty, pattern.count <= Self.blockSize else { throw HexFailure.pattern }
        guard offset <= size else { throw HexFailure.range }
        try verify()
        let needle = Array(pattern)
        var prefix = [Int](repeating: 0, count: needle.count)
        var matched = 0
        for i in 1..<needle.count {
            while matched > 0 && needle[i] != needle[matched] { matched = prefix[matched - 1] }
            if needle[i] == needle[matched] { matched += 1 }
            prefix[i] = matched
        }
        matched = 0
        var start = offset
        let keys = changes.keys.sorted()
        var cursor = 0
        while start < size {
            try Task.checkCancellation()
            var bytes = try loadBytes(file, offset: start, count: Int(min(UInt64(Self.blockSize), size - start)))
            overlay(&bytes, at: start, keys: keys, cursor: &cursor)
            for (i, byte) in bytes.enumerated() {
                while matched > 0 && needle[matched] != byte { matched = prefix[matched - 1] }
                if needle[matched] == byte { matched += 1 }
                if matched == needle.count {
                    try verify()
                    return start + UInt64(i + 1) - UInt64(matched)
                }
            }
            start += UInt64(bytes.count)
        }
        try verify()
        return nil
    }

    /// Streams the original and edited versions to separate files on the same volume.
    /// The atomic rename is the commit point and runs only after both output files are synced.
    public func save() throws -> URL {
        guard isDirty else { throw HexFailure.clean }
        try verify()
        let id = UUID().uuidString
        let backupName = "SangFile-\(id).bak"
        let stageName = ".SangFile-\(id).tmp"
        let flags = O_CREAT | O_EXCL | O_RDWR | O_CLOEXEC | O_NOFOLLOW
        let backup = try HexDescriptor(openat(folder.fd, backupName, flags, mode_t(0o600)))
        var committed = false
        defer { if !committed { _ = unlinkat(folder.fd, backupName, 0) } }
        let stage = try HexDescriptor(openat(folder.fd, stageName, flags, mode_t(0o600)))
        defer { if !committed { _ = unlinkat(folder.fd, stageName, 0) } }
        let keys = changes.keys.sorted()
        var cursor = 0
        var offset: UInt64 = 0
        while offset < size {
            try Task.checkCancellation()
            var bytes = try loadBytes(file, offset: offset, count: Int(min(UInt64(Self.blockSize), size - offset)))
            try appendBytes(bytes, to: backup)
            overlay(&bytes, at: offset, keys: keys, cursor: &cursor)
            try appendBytes(bytes, to: stage)
            offset += UInt64(bytes.count)
        }
        for output in [stage, backup] {
            #if canImport(Darwin)
            guard fcopyfile(file.fd, output.fd, nil, copyfile_flags_t(COPYFILE_METADATA)) == 0 else { throw fileError() }
            #else
            guard fchmod(output.fd, baseline.st_mode & 0o777) == 0 else { throw fileError() }
            #endif
            guard fsync(output.fd) == 0 else { throw fileError() }
        }
        Self.commitLock.lock()
        defer { Self.commitLock.unlock() }
        try verify()
        try Task.checkCancellation()
        guard renameat(folder.fd, stageName, folder.fd, filename) == 0 else { throw fileError() }
        committed = true
        file = stage
        baseline = try stage.info()
        changes.removeAll()
        applied.removeAll()
        reverted.removeAll()
        let parent = parentComponents.reduce(root) { $0.appendingPathComponent($1, isDirectory: true) }
        return parent.appendingPathComponent(backupName)
    }
}
