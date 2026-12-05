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
    let extensionWarning: String?
    let encoding: String
    let headerHex: String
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
                if length == 0 { header = Data(chunk.prefix(4096)) }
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
                            sha256: hex(shortHash.finalize()), sha512: hex(longHash.finalize()),
                            extensionWarning: extensionWarning(signature:signature(for:header),ext:url.pathExtension),
                            encoding: encoding(for:header,complete:length <= UInt64(header.count)),
                            headerHex: header.prefix(32).map{String(format:"%02X",$0)}.joined(separator:" "))
    }

    private static func metadata(of fd: Int32) throws -> stat {
        var result = stat()
        guard fstat(fd, &result) == 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        return result
    }

    private static func hex<D: Digest>(_ digest: D) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }

    static func extensionWarning(signature:String,ext:String) -> String? {
        let allowed:[String:Set<String>] = ["PNG":["png"],"JPEG":["jpg","jpeg","jpe"],"GIF":["gif"],"PDF":["pdf"],"ZIP":["zip","ipa","docx","xlsx","pptx","epub","jar","sangfile"],"GZIP":["gz","tgz"],"SQLite":["sqlite","sqlite3","db"],"PLIST nhị phân":["plist","mobileconfig"],"WAV":["wav"],"WebP":["webp"],"SangFile mã hóa":["sangfile"],"ELF":["elf","so"],"Mach-O":["dylib","mach-o"],"PE/DOS":["exe","dll"]]
        let ext = ext.lowercased()
        guard !ext.isEmpty else { return nil }
        if let expected = allowed[signature], !expected.contains(ext) { return "Chữ ký \(signature) không khớp đuôi .\(ext)." }
        if signature == "Chưa nhận diện", ["png","jpg","jpeg","gif","pdf","zip","gz","sqlite","wav","webp","ipa","docx","xlsx","pptx"].contains(ext) {
            return "Không tìm thấy chữ ký thông thường của .\(ext)."
        }
        return nil
    }
    static func encoding(for header:Data,complete:Bool) -> String {
        if header.isEmpty { return "Tệp trống" }
        if header.starts(with:[0xff,0xfe,0,0]) { return "UTF-32 LE (BOM)" }
        if header.starts(with:[0,0,0xfe,0xff]) { return "UTF-32 BE (BOM)" }
        if header.starts(with:[0xef,0xbb,0xbf]) { return "UTF-8 (BOM)" }
        if header.starts(with:[0xff,0xfe]) { return "UTF-16 LE (BOM)" }
        if header.starts(with:[0xfe,0xff]) { return "UTF-16 BE (BOM)" }
        if header.contains(0) { return "Nhị phân hoặc chưa rõ" }
        // The bounded sample may end in the middle of a UTF-8 sequence.
        for trim in 0...(complete ? 0 : min(3,header.count)) {
            let sample = header.dropLast(trim)
            if let text = String(data:sample,encoding:.utf8),
               !text.unicodeScalars.contains(where:{$0.value < 32 && ![9,10,13].contains($0.value)}) {
                return complete ? "UTF-8 hợp lệ" : "Mẫu đầu tương thích UTF-8"
            }
        }
        return "Nhị phân hoặc chưa rõ"
    }
    static func signature(for header: Data) -> String {
        let known: [([UInt8], String)] = [
            ([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A], "PNG"),
            ([0xFF, 0xD8, 0xFF], "JPEG"),
            (Array("GIF87a".utf8), "GIF"), (Array("GIF89a".utf8), "GIF"),
            (Array("%PDF-".utf8), "PDF"), (Array("bplist00".utf8), "PLIST nhị phân"),
            ([0x50, 0x4B, 0x03, 0x04], "ZIP"), ([0x50, 0x4B, 0x05, 0x06], "ZIP"),
            (Array("SANGENC2".utf8), "SangFile mã hóa"),
            ([0x7F,0x45,0x4C,0x46], "ELF"), ([0x4D,0x5A], "PE/DOS"),
            ([0xFE,0xED,0xFA,0xCE], "Mach-O"), ([0xCE,0xFA,0xED,0xFE], "Mach-O"),
            ([0xFE,0xED,0xFA,0xCF], "Mach-O"), ([0xCF,0xFA,0xED,0xFE], "Mach-O"),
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
