import Foundation

/// A console's games, ready to show: its Minerva listings refreshed when stale, read from the local index,
/// grouped and ranked (`GameCatalog.games`), and kept on disk so the next launch skips the grouping.
///
/// Interface: `cached` answers from disk only (instant, no network); `games` makes sure the listings are
/// fresh and answers from disk when nothing changed, else regroups and saves. Both return the `key` the
/// games were built for: equal keys, equal games. A cached copy is thrown away when a listing's date,
/// the preferences or Relic's version change. No state of its own: consoles load in parallel, off the main
/// thread (its methods are async and nonisolated).
public struct Catalog: Sendable {
    public struct Snapshot: Sendable, Equatable {
        public let games: [Game]
        public let key: String
    }

    private struct Stored: Codable {
        let key: String
        let games: [Game]
    }

    private let indexer: CatalogIndexer
    private let folder: URL
    private let version: String

    /// `version` changes whenever the tables bundled with the app may have (aliases, arcade titles…).
    public init(indexer: CatalogIndexer, cacheDirectory: URL, version: String) {
        self.indexer = indexer
        self.folder = cacheDirectory
        self.version = version
    }

    /// The games saved last time, if they still match the listings and preferences known now.
    public func cached(_ platform: Platform, preferences: GamePreferences) async -> Snapshot? {
        guard let key = try? key(for: platform, preferences: preferences),
              let data = try? Data(contentsOf: file(for: platform)),
              let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.key == key else { return nil }
        return Snapshot(games: stored.games, key: key)
    }

    /// Refreshes stale listings, then answers from the saved copy when it still matches, else groups and saves.
    public func games(for platform: Platform, preferences: GamePreferences) async throws -> Snapshot {
        for path in platform.folders + platform.translations { try await indexer.refresh(path) }
        if let snapshot = await cached(platform, preferences: preferences) { return snapshot }
        let key = try key(for: platform, preferences: preferences)
        var files: [CatalogFile] = []
        for path in platform.folders + platform.translations { files += try indexer.store.files(in: path) }
        let games = GameCatalog.games(from: files, platform: platform, preferences: preferences)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Stored(key: key, games: games)).write(to: file(for: platform), options: .atomic)
        return Snapshot(games: games, key: key)
    }

    /// What the games depend on: Relic's version, the preferences, and when each listing was read.
    func key(for platform: Platform, preferences: GamePreferences) throws -> String {
        let listings = try (platform.folders + platform.translations).map { path in
            "\(path)@\(try indexer.store.folder(at: path)?.listedAt?.timeIntervalSince1970 ?? 0)"
        }
        return ([version, preferences.language, preferences.regions.joined(separator: ",")] + listings).joined(separator: "|")
    }

    private func file(for platform: Platform) -> URL { folder.appending(path: "\(platform.id).json") }
}
