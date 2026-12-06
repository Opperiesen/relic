import CryptoKit
import Foundation
import MinervaKit
import zlib

/// A file found in one of the user's system folders.
public struct LocalFile: Sendable, Equatable {
    public let url: URL
    public let size: Int64
    public var name: String { url.lastPathComponent }
}

public enum LibraryScanner {
    /// Files directly in `directory`, skipping hidden files and Relic's partial downloads.
    public static func scan(_ directory: URL) throws -> [LocalFile] {
        let urls = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey], options: [.skipsHiddenFiles])
        return try urls.compactMap { url in
            let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard values.isRegularFile == true, url.pathExtension != "part" else { return nil }
            return LocalFile(url: url, size: Int64(values.fileSize ?? 0))
        }
    }
}

/// Which catalog files of a system the user has, by name + size.
public struct SystemMatch: Sendable {
    public enum Status: Sendable, Equatable {
        /// Same name and size (or same name when Minerva's exact size isn't known yet).
        case owned(URL)
        /// Same name, different size: probably another dump or a damaged file.
        case mismatch(URL)
        case missing
    }

    /// Keyed by `CatalogFile.path`.
    public let status: [String: Status]
    /// Local files whose name isn't in the catalog folder.
    public let unknown: [LocalFile]

    public init(catalog: [CatalogFile], local: [LocalFile]) {
        let byName = Dictionary(local.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var status: [String: Status] = [:]
        for file in catalog {
            guard let found = byName[file.name] else {
                status[file.path] = .missing
                continue
            }
            status[file.path] = (file.size == nil || file.size == found.size) ? .owned(found.url) : .mismatch(found.url)
        }
        self.status = status
        let names = Set(catalog.map(\.name))
        unknown = local.filter { !names.contains($0.name) }
    }

    public var ownedCount: Int { status.values.count { if case .owned = $0 { true } else { false } } }
}

public enum FileHasher {
    public struct Hashes: Sendable, Equatable {
        public let crc32: String
        public let sha1: String
    }

    /// CRC32 and SHA-1 in one streaming pass, lowercase hex.
    public static func hashes(of url: URL) throws -> Hashes {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var crc: uLong = zlib.crc32(0, nil, 0)
        var sha = Insecure.SHA1()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty {
            chunk.withUnsafeBytes { buffer in
                crc = zlib.crc32(crc, buffer.bindMemory(to: Bytef.self).baseAddress, uInt(buffer.count))
            }
            sha.update(data: chunk)
        }
        return Hashes(crc32: String(format: "%08x", crc),
                      sha1: sha.finalize().map { String(format: "%02x", $0) }.joined())
    }

    /// MD5, lowercase hex: what Internet Archive lists for each file.
    public static func md5(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var md5 = Insecure.MD5()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { md5.update(data: chunk) }
        return md5.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// True when the file's hashes equal Minerva's.
    public static func verify(_ url: URL, against rom: RomPage) throws -> Bool {
        let h = try hashes(of: url)
        return h.crc32 == rom.crc32.lowercased() && h.sha1 == rom.sha1.lowercased()
    }
}
