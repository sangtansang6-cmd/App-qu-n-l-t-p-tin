import Foundation
import CryptoKit
import Darwin

struct FileAnalysis: Sendable {
    let fileName: String
    let byteCount: UInt64
    let modifiedAt: Date?
    let signature: String
    let sha256: String
    let sha512: String
}

enum FileAnalyzer {
    private enum AnalysisError: LocalizedError {
        case changedFile

        var errorDescription: String? {
            switch self {
            case .changedFile:
                return "Tập tin đã thay đổi trong khi phân tích. Hãy thử lại."
            }
        }
    }

    // A non-actor-isolated async function can stream the file off the UI actor.
    static func analyze(url: URL, workspaceURL: URL) async throws -> FileAnalysis {
        try Task.checkCancellation()
        let session = try HexSession(fileURL: url, workspaceURL: workspaceURL)
        let handle = try await session.analysisHandle()
        defer { try? handle.close() }
        let original = try metadata(of: handle.fileDescriptor)

        var shortHash = SHA256()
        var longHash = SHA512()
        var header = Data()
        var length: UInt64 = 0
        while true {
            try Task.checkCancellation()
            // Drain bridged Foundation objects per read even on older devices.
            let count = try autoreleasepool { () throws -> Int in
                guard let chunk = try handle.read(upToCount: 256 * 1024), !chunk.isEmpty else { return 0 }
                if length == 0 { header = Data(chunk.prefix(32)) }
                shortHash.update(data: chunk)
                longHash.update(data: chunk)
                return chunk.count
            }
            if count == 0 { break }
            length += UInt64(count)
            guard length <= UInt64(original.st_size) else { throw AnalysisError.changedFile }
        }
        try await session.validateAnalysis(handle)
        guard length == session.size else { throw AnalysisError.changedFile }
        let timestamp = Double(original.st_mtimespec.tv_sec)
            + Double(original.st_mtimespec.tv_nsec) / 1_000_000_000
        return FileAnalysis(fileName: url.lastPathComponent, byteCount: length,
                            modifiedAt: Date(timeIntervalSince1970: timestamp),
                            signature: signature(for: header),
                            sha256: hex(shortHash.finalize()), sha512: hex(longHash.finalize()))
    }

    private static func metadata(of fd: Int32) throws -> stat {
        var result = stat()
        guard fstat(fd, &result) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        return result
    }

    private static func hex<D: Digest>(_ digest: D) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func signature(for header: Data) -> String {
        let known: [([UInt8], String)] = [
            ([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], "PNG"),
            ([0xFF, 0xD8, 0xFF], "JPEG"),
            (Array("GIF87a".utf8), "GIF"), (Array("GIF89a".utf8), "GIF"),
            (Array("%PDF-".utf8), "PDF"), (Array("bplist00".utf8), "PLIST nhị phân"),
            ([0x50, 0x4B, 0x03, 0x04], "ZIP"), ([0x50, 0x4B, 0x05, 0x06], "ZIP"),
            ([0x1F, 0x8B, 0x08], "GZIP"), (Array("SQLite format 3\0".utf8), "SQLite")
        ]
        if let match = known.first(where: { header.starts(with: $0.0) }) { return match.1 }
        if header.starts(with: "RIFF".utf8) {
            let form = header.dropFirst(8).prefix(4)
            if form.elementsEqual("WAVE".utf8) { return "WAV" }
            if form.elementsEqual("WEBP".utf8) { return "WebP" }
        }
        return "Chưa nhận diện"
    }
}
