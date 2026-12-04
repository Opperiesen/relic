import Foundation
import GRDB

/// Bytes from a `/browse` size such as "5.48 MB" (binary units: 1 KB = 1024 B).
public func bytes(fromSizeText text: String) -> Int64? {
    let parts = text.split(separator: " ")
    guard parts.count == 2, let value = Double(parts[0]),
          let power = ["B", "KB", "MB", "GB", "TB"].firstIndex(of: String(parts[1])) else { return nil }
    return Int64(value * pow(1024, Double(power)))
}

public struct CatalogFolder: Codable, Sendable, Equatable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "folder"
    /// Relative to the archive root, e.g. "No-Intro/Nintendo - Game Boy Advance". "" is the root.
    public var path: String
    public var name: String
    public var parent: String?
    public var sizeText: String
    public var infohash: String?
    /// When its children were last read from `/browse`; nil = never.
    public var listedAt: Date?
}

public struct CatalogFile: Codable, Sendable, Equatable, FetchableRecord, PersistableRecord {
    public static let databaseTableName = "file"
    /// Folder path + "/" + name: the same form as a path inside a Minerva torrent.
    public var path: String
    public var folder: String
    public var name: String
    public var romId: Int?
    public var sizeText: String
    /// Exact size and torrent position, known once the folder's torrent was read.
    public var size: Int64?
    public var torrent: String?
    public var fileIndex: Int?

    public var tags: NameTags { NameTags(fileName: name) }

    public init(path: String, folder: String, name: String, romId: Int?, sizeText: String,
                size: Int64?, torrent: String?, fileIndex: Int?) {
        self.path = path
        self.folder = folder
        self.name = name
        self.romId = romId
        self.sizeText = sizeText
        self.size = size
        self.torrent = torrent
        self.fileIndex = fileIndex
    }
}

/// The local index of Minerva: folders and files, with full-text search on names.
public final class CatalogStore: Sendable {
    private let db: DatabaseQueue

    /// `url` nil = in memory (tests).
    public init(url: URL? = nil) throws {
        db = try url.map { try DatabaseQueue(path: $0.path) } ?? DatabaseQueue()
        try Self.migrator.migrate(db)
    }

    private static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE folder (
                    path TEXT PRIMARY KEY, name TEXT NOT NULL, parent TEXT,
                    sizeText TEXT NOT NULL, infohash TEXT, listedAt DATETIME);
                CREATE TABLE file (
                    path TEXT PRIMARY KEY,
                    folder TEXT NOT NULL REFERENCES folder(path) ON DELETE CASCADE,
                    name TEXT NOT NULL, romId INTEGER, sizeText TEXT NOT NULL,
                    size INTEGER, torrent TEXT, fileIndex INTEGER);
                CREATE INDEX file_folder ON file(folder);
                CREATE VIRTUAL TABLE file_fts USING fts5(
                    name, content='file', content_rowid='rowid', tokenize='unicode61 remove_diacritics 2');
                CREATE TRIGGER file_ai AFTER INSERT ON file BEGIN
                    INSERT INTO file_fts(rowid, name) VALUES (new.rowid, new.name); END;
                CREATE TRIGGER file_ad AFTER DELETE ON file BEGIN
                    INSERT INTO file_fts(file_fts, rowid, name) VALUES ('delete', old.rowid, old.name); END;
                CREATE TRIGGER file_au AFTER UPDATE OF name ON file BEGIN
                    INSERT INTO file_fts(file_fts, rowid, name) VALUES ('delete', old.rowid, old.name);
                    INSERT INTO file_fts(rowid, name) VALUES (new.rowid, new.name); END;
                """)
        }
        return m
    }

    /// True when the folder's children were never read, or longer ago than `ttl`.
    public func needsListing(_ path: String, ttl: TimeInterval = 7 * 86_400, now: Date = .now) throws -> Bool {
        let listedAt = try db.read { try CatalogFolder.fetchOne($0, key: path)?.listedAt }
        return listedAt.map { now.timeIntervalSince($0) > ttl } ?? true
    }

    /// Stores what `/browse/<path>` shows. Files that disappeared are removed; exact sizes already
    /// learned from a torrent are kept.
    public func replaceListing(of path: String, with entries: [BrowseEntry], at date: Date = .now) throws {
        try db.write { db in
            if var folder = try CatalogFolder.fetchOne(db, key: path) {
                folder.listedAt = date
                try folder.update(db)
            } else {
                let name = path.split(separator: "/").last.map(String.init) ?? ""
                try CatalogFolder(path: path, name: name, parent: Self.parent(of: path), sizeText: "",
                                  infohash: nil, listedAt: date).insert(db)
            }

            var seenFiles: [String] = []
            for entry in entries {
                switch entry.kind {
                case .folder(let child):
                    try db.execute(sql: """
                        INSERT INTO folder (path, name, parent, sizeText, infohash) VALUES (?, ?, ?, ?, ?)
                        ON CONFLICT(path) DO UPDATE SET name = excluded.name, sizeText = excluded.sizeText,
                            infohash = excluded.infohash
                        """, arguments: [child, entry.name, path, entry.sizeText, entry.infohash])
                case .file(let romId):
                    let filePath = path.isEmpty ? entry.name : "\(path)/\(entry.name)"
                    seenFiles.append(filePath)
                    try db.execute(sql: """
                        INSERT INTO file (path, folder, name, romId, sizeText) VALUES (?, ?, ?, ?, ?)
                        ON CONFLICT(path) DO UPDATE SET romId = excluded.romId, sizeText = excluded.sizeText
                        """, arguments: [filePath, path, entry.name, romId, entry.sizeText])
                }
            }
            try CatalogFile.filter(Column("folder") == path && !seenFiles.contains(Column("path"))).deleteAll(db)
        }
    }

    /// Records exact sizes and torrent positions for the files of `torrent` that the index knows.
    @discardableResult
    public func apply(torrent: String, files: [TorrentFile]) throws -> Int {
        try db.write { db in
            var updated = 0
            for file in files where !file.isPadding {
                try db.execute(sql: "UPDATE file SET size = ?, torrent = ?, fileIndex = ? WHERE path = ?",
                               arguments: [file.size, torrent, file.index, file.path])
                updated += db.changesCount
            }
            return updated
        }
    }

    public func folders(in path: String) throws -> [CatalogFolder] {
        try db.read { try CatalogFolder.filter(Column("parent") == path).order(Column("name").collating(.nocase)).fetchAll($0) }
    }

    /// Indexed folders with that exact name, e.g. every "Nintendo - Game Boy Advance".
    public func folders(named name: String) throws -> [CatalogFolder] {
        try db.read { try CatalogFolder.filter(Column("name") == name).fetchAll($0) }
    }

    public func folder(at path: String) throws -> CatalogFolder? {
        try db.read { try CatalogFolder.fetchOne($0, key: path) }
    }

    public func file(at path: String) throws -> CatalogFile? {
        try db.read { try CatalogFile.fetchOne($0, key: path) }
    }

    public func files(in path: String) throws -> [CatalogFile] {
        try db.read { try CatalogFile.filter(Column("folder") == path).order(Column("name").collating(.nocase)).fetchAll($0) }
    }

    public func counts() throws -> (folders: Int, files: Int) {
        try db.read { (try CatalogFolder.fetchCount($0), try CatalogFile.fetchCount($0)) }
    }

    /// Prefix search on every word: "gold sun" finds "Golden Sun (Europe)…".
    public func search(_ text: String, limit: Int = 200) throws -> [CatalogFile] {
        let words = text.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        guard !words.isEmpty else { return [] }
        let query = words.map { "\"\($0)\"*" }.joined(separator: " ")
        return try db.read { db in
            try CatalogFile.fetchAll(db, sql: """
                SELECT file.* FROM file_fts JOIN file ON file.rowid = file_fts.rowid
                WHERE file_fts MATCH ? ORDER BY rank LIMIT ?
                """, arguments: [query, limit])
        }
    }

    private static func parent(of path: String) -> String? {
        guard !path.isEmpty else { return nil }
        return path.split(separator: "/").dropLast().joined(separator: "/")
    }
}

extension CatalogFolder {
    /// Size in the user's locale and units, like every other size in the app.
    public var displaySize: String {
        bytes(fromSizeText: sizeText).map { $0.formatted(.byteCount(style: .file)) } ?? sizeText
    }
}

extension CatalogFile {
    /// Exact size when the torrent was read, else the `/browse` estimate; in the user's locale and units.
    public var displaySize: String {
        (size ?? bytes(fromSizeText: sizeText)).map { $0.formatted(.byteCount(style: .file)) } ?? sizeText
    }
}
