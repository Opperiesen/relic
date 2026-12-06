import Foundation

/// A file of an Internet Archive item, downloadable over plain HTTPS.
public struct ArchiveFile: Codable, Sendable, Equatable {
    public let item: String
    /// Path inside the item; some items keep one sub-folder per system.
    public let name: String
    public let size: Int64
    public let md5: String

    public var url: URL {
        URL(string: "https://archive.org/download")!.appending(path: item).appending(path: name)
    }

    /// "Advance Wars (Europe) (En,Fr,De,Es)": the No-Intro / Redump name, the same whatever the archive format.
    public var stem: String { ArchiveSource.stem(of: name) }
}

/// Internet Archive as a second source: items that hold the same No-Intro / Redump sets as Minerva,
/// one archive per game (`.zip` or `.7z`). The items for each Minerva folder are listed in
/// `archive-items.json` (scripts/update-archive-items.py); each item's file list is cached for a week.
public struct ArchiveSource: Sendable {
    private let session: URLSession
    private let cache: URL
    private let userAgent: String
    private let items: [String: [String]]

    public init(cacheDirectory: URL, session: URLSession = .shared, version: String = "0.3",
                items: [String: [String]]? = nil) {
        self.session = session
        self.cache = cacheDirectory
        self.userAgent = "Relic/\(version)"
        self.items = items ?? Self.bundledItems
    }

    /// The file holding the same game as `file` (same name without its extension) in a form Relic can
    /// turn into the catalog's: the same format, or any archive when the catalog has a `.zip`.
    public func mirror(for file: CatalogFile) async -> ArchiveFile? {
        let wanted = Self.stem(of: file.name)
        let system = file.folder.split(separator: "/").last.map(String.init) ?? file.folder
        for item in items[file.folder] ?? [] {
            guard let files = try? await listing(of: item) else { continue }
            if let hit = files.first(where: { $0.stem == wanted && (!$0.name.contains("/") || $0.name.contains(system))
                && Self.convertible($0.name, to: file.name) }) {
                return hit
            }
        }
        return nil
    }

    /// Every game archive of an item, from the cache when it is less than `ttl` old.
    public func listing(of item: String, ttl: TimeInterval = 7 * 86_400) async throws -> [ArchiveFile] {
        let file = cache.appending(path: "archive-\(item).json")
        if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           Date.now.timeIntervalSince(date) < ttl,
           let cached = try? JSONDecoder().decode([ArchiveFile].self, from: Data(contentsOf: file)) {
            return cached
        }
        var request = URLRequest(url: URL(string: "https://archive.org/metadata")!.appending(path: item))
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw MinervaError.http(status: status, url: request.url!) }
        let files = try Self.parseMetadata(data, item: item)
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? JSONEncoder().encode(files).write(to: file, options: .atomic)
        return files
    }

    /// Reads `/metadata/<item>`: original files that look like a game archive.
    public static func parseMetadata(_ data: Data, item: String) throws -> [ArchiveFile] {
        struct Meta: Decodable {
            struct File: Decodable { let name: String; let size: String?; let md5: String?; let source: String? }
            let files: [File]?
        }
        let meta = try JSONDecoder().decode(Meta.self, from: data)
        return (meta.files ?? []).compactMap { f in
            guard f.source == "original", archiveExtensions.contains(where: { f.name.lowercased().hasSuffix($0) }),
                  let size = f.size.flatMap(Int64.init), let md5 = f.md5 else { return nil }
            return ArchiveFile(item: item, name: f.name, size: size, md5: md5)
        }
    }

    static let archiveExtensions = [".zip", ".7z", ".rar", ".chd", ".rvz"]

    /// Same format, or an archive Relic can unpack and zip again.
    static func convertible(_ name: String, to catalogName: String) -> Bool {
        let from = (name as NSString).pathExtension.lowercased(), to = (catalogName as NSString).pathExtension.lowercased()
        return from == to || (to == "zip" && ["7z", "rar"].contains(from))
    }

    /// File name without folders and without its last extension.
    public static func stem(of name: String) -> String {
        let base = name.split(separator: "/").last.map(String.init) ?? name
        return base.lastIndex(of: ".").map { String(base[..<$0]) } ?? base
    }

    static let bundledItems: [String: [String]] = {
        guard let url = Bundle.module.url(forResource: "archive-items", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [String]].self, from: data)) ?? [:]
    }()
}
