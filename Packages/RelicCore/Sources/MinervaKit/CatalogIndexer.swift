import Foundation

/// Fills the local index from Minerva: folder listings from `/browse`, exact sizes and
/// torrent positions from the folder's `.torrent` (found through one `/rom` page).
public struct CatalogIndexer: Sendable {
    public let store: CatalogStore
    public let client: MinervaClient
    private let torrentCache: URL

    /// `torrentCache`: folder where downloaded `.torrent` files are kept.
    public init(store: CatalogStore, client: MinervaClient = MinervaClient(), torrentCache: URL) {
        self.store = store
        self.client = client
        self.torrentCache = torrentCache
    }

    /// Reads `/browse/<path>` unless the cached listing is younger than `ttl`.
    public func refresh(_ path: String, ttl: TimeInterval? = nil) async throws {
        let days = UserDefaults.standard.integer(forKey: "listingTTLDays")
        let ttl = ttl ?? TimeInterval(days > 0 ? days : 7) * 86_400
        guard try store.needsListing(path, ttl: ttl) else { return }
        try store.replaceListing(of: path, with: try await client.browse(path: path))
    }

    /// Makes sure the folder's files have exact sizes and torrent indices.
    /// Returns the local `.torrent`, or nil when the folder has no files.
    @discardableResult
    public func loadTorrent(for path: String) async throws -> URL? {
        let files = try store.files(in: path)
        if let known = files.first(where: { $0.torrent != nil })?.torrent, files.allSatisfy({ $0.size != nil }) {
            let local = localURL(for: known)
            if FileManager.default.fileExists(atPath: local.path) { return local }
        }
        guard let romId = files.first(where: { $0.romId != nil })?.romId else { return nil }

        let rom = try await client.rom(id: romId)
        let local = try await torrentFile(for: rom)
        try store.apply(torrent: rom.torrents, files: TorrentFileList.parse(Data(contentsOf: local)))
        return local
    }

    /// The `.torrent` holding that file, downloaded once into the cache.
    public func torrentFile(for rom: RomPage) async throws -> URL {
        let local = localURL(for: rom.torrents)
        if !FileManager.default.fileExists(atPath: local.path) {
            let data = try await client.data(rom.torrentURL)
            try FileManager.default.createDirectory(at: torrentCache, withIntermediateDirectories: true)
            try data.write(to: local, options: .atomic)
        }
        return local
    }

    /// Full offline index of a pinned system: its listing plus its torrent.
    public func sync(_ path: String) async throws {
        try await refresh(path)
        try await loadTorrent(for: path)
    }

    private func localURL(for torrent: String) -> URL {
        torrentCache.appending(path: torrent.split(separator: "/").last.map(String.init) ?? torrent)
    }
}
