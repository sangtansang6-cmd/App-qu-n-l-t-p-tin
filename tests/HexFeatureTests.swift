import Foundation

private struct CheckFailed: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private func check(_ passed: Bool, _ message: String) throws {
    if !passed { throw CheckFailed(message) }
}

private func expectFailure(_ operation: () async throws -> Void) async throws {
    do { try await operation() } catch { return }
    throw CheckFailed("Expected operation to fail")
}

private struct Fixture {
    let root: URL
    let workspace: URL
    let file: URL

    init(_ bytes: Data) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        workspace = root.appendingPathComponent("Workspace")
        file = workspace.appendingPathComponent("sample.bin")
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
        try bytes.write(to: file)
    }

    func directoryLinkCases() throws -> [(file: URL, workspace: URL)] {
        let fm = FileManager.default
        let outside = root.appendingPathComponent("outside-folder", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: false)
        let externalFile = outside.appendingPathComponent("fixture.bin")
        try Data([1, 2, 3]).write(to: externalFile)
        let linkedRoot = root.appendingPathComponent("linked-root", isDirectory: true)
        let linkedParent = workspace.appendingPathComponent("linked-folder", isDirectory: true)
        try fm.createSymbolicLink(at: linkedRoot, withDestinationURL: outside)
        try fm.createSymbolicLink(at: linkedParent, withDestinationURL: outside)
        return [
            (linkedRoot.appendingPathComponent("fixture.bin"), linkedRoot),
            (linkedParent.appendingPathComponent("fixture.bin"), workspace)
        ]
    }

    func session() throws -> HexSession {
        try HexSession(fileURL: file, workspaceURL: workspace)
    }
}

@main
struct HexFeatureTests {
    private typealias Test = (String, (Fixture) async throws -> Void)

    static func main() async throws {
        let original = Data("abc".utf8)
        var tests: [Test] = [
            ("empty file and EOF", { f in
                try Data().write(to: f.file)
                let s = try f.session()
                try check(try await s.read(offset: 0, count: 16).isEmpty, "Empty page")
                try check(try await s.search(Data([0])) == nil, "Empty search")
                try await expectFailure { try await s.replaceByte(at: 0, with: 42) }
            }),
            ("bounded reads", { f in
                let s = try f.session()
                try check(try await s.read(offset: 2, count: 16) == Data([99]), "Partial page")
                try await expectFailure { _ = try await s.read(offset: 4, count: 1) }
                try await expectFailure { _ = try await s.read(offset: 0, count: -1) }
                try await expectFailure { _ = try await s.read(offset: 0, count: 1_048_577) }
                try await expectFailure { _ = try await s.search(Data()) }
                let handle = try FileHandle(forWritingTo: f.file)
                let offset: UInt64 = 4_294_967_299
                try handle.seek(toOffset: offset)
                try handle.write(contentsOf: Data([0xF0]))
                try handle.close()
                let large = try f.session()
                try check(try await large.read(offset: offset, count: 16) == Data([0xF0]), "64-bit offset")
            }),
            ("pending edits, undo, redo", { f in
                let s = try f.session()
                try await s.replaceByte(at: 2, with: 100)
                try check(try Data(contentsOf: f.file) == original, "Changed before saving")
                try check(try await s.search(Data("bd".utf8)) == 1, "Search ignored edits")
                try await s.undo()
                try check(try await s.read(offset: 0, count: 3) == original, "Undo")
                try await s.redo()
                try check(try await s.read(offset: 0, count: 3) == Data("abd".utf8), "Redo")
                try await s.undo()
                try await s.replaceByte(at: 0, with: 1)
                try check(await s.canRedo == false, "Redo branch retained")
            }),
            ("binary search across pages", { f in
                var data = Data(repeating: 0, count: 65535)
                data.append(contentsOf: [255, 0, 240])
                try data.write(to: f.file)
                let s = try f.session()
                let needle = Data([255, 0, 240])
                try check(try await s.search(needle) == 65535, "Boundary match")
                try check(try await s.search(needle, from: 65536) == nil, "Start offset")
            }),
            ("UTF-8 search uses byte offsets", { f in
                try Data("á Tệp Tệp".utf8).write(to: f.file)
                let s = try f.session()
                let query = Data("Tệp".utf8)
                try check(try await s.search(query) == 3, "First UTF-8 match")
                try check(try await s.search(query, from: 4) == 9, "Next UTF-8 match")
            }),
            ("saved bytes and unique backups", { f in
                let s = try f.session()
                try await s.replaceByte(at: 1, with: 0)
                let first = try await s.save()
                let changed = Data([97, 0, 99])
                try check(try Data(contentsOf: first) == original, "Backup differs from original")
                try check(try Data(contentsOf: f.file) == changed, "First save")
                try await s.replaceByte(at: 0, with: 1)
                let second = try await s.save()
                try check(first != second, "Backup reused")
                try check(try Data(contentsOf: first) == original, "Earlier backup changed")
                try check(try Data(contentsOf: second) == changed, "Second backup")
                try check(try Data(contentsOf: f.file) == Data([1, 0, 99]), "Second save")
            }),
            ("external change preserved", { f in
                let s = try f.session()
                try await s.replaceByte(at: 0, with: 0)
                let external = Data("new contents".utf8)
                try external.write(to: f.file, options: .atomic)
                try await expectFailure { _ = try await s.save() }
                try check(try Data(contentsOf: f.file) == external, "External edit lost")
            }),
            ("workspace scope and symlinks", { f in
                let outside = f.root.appendingPathComponent("outside")
                try original.write(to: outside)
                let link = f.workspace.appendingPathComponent("link")
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
                for target in [outside, link, f.workspace] {
                    try await expectFailure { _ = try HexSession(fileURL: target, workspaceURL: f.workspace) }
                }
                for path in try f.directoryLinkCases() {
                    try await expectFailure { _ = try HexSession(fileURL: path.file, workspaceURL: path.workspace) }
                }
                try check(try Data(contentsOf: outside) == original, "External file changed")
            })
        ]
        #if !HEX_SESSION_ONLY
        tests += [
            ("SHA-256, SHA-512 and metadata", { f in
                let result = try await FileAnalyzer.analyze(url: f.file, workspaceURL: f.workspace)
                try check(result.fileName == "sample.bin" && result.byteCount == 3, "File metadata")
                try check(result.sha256 == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "SHA-256")
                try check(result.sha512 == "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f", "SHA-512")
            }),
            ("signature from bytes", { f in
                let signatures: [(Data, String)] = [
                    (Data([137,80,78,71,13,10,26,10]), "PNG"),
                    (Data([80,75,3,4]), "ZIP"),
                    (Data("%PDF-1.4".utf8), "PDF"),
                    (Data("bplist00".utf8), "PLIST nhị phân")
                ]
                for (header, name) in signatures {
                    try header.write(to: f.file)
                    let result = try await FileAnalyzer.analyze(url: f.file, workspaceURL: f.workspace)
                    try check(result.signature == name, "Expected \(name), got \(result.signature)")
                }
            }),
            ("analyzer refuses symbolic links", { f in
                let link = f.workspace.appendingPathComponent("link")
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.file)
                try await expectFailure { _ = try await FileAnalyzer.analyze(url: link, workspaceURL: f.workspace) }
                for path in try f.directoryLinkCases() {
                    try await expectFailure { _ = try await FileAnalyzer.analyze(url: path.file, workspaceURL: path.workspace) }
                }
            })
        ]
        #endif

        var failures: [String] = []
        for (name, test) in tests {
            do {
                let fixture = try Fixture(original)
                defer { try? FileManager.default.removeItem(at: fixture.root) }
                try await test(fixture)
                print("PASS \(name)")
            } catch {
                failures.append(name)
                print("FAIL \(name): \(error)")
            }
        }
        print("\(tests.count - failures.count)/\(tests.count) passed")
        if !failures.isEmpty { throw CheckFailed(failures.joined(separator: ", ")) }
    }
}
