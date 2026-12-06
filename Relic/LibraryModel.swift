import Foundation
import LibraryKit
import MinervaKit
import Observation

/// The user's collection: one local folder per Minerva system folder, compared by name + size.
@MainActor @Observable
final class LibraryModel {
    struct System: Identifiable {
        var id: String { path }
        /// Catalog folder, e.g. "No-Intro/Nintendo - Game Boy Advance".
        let path: String
        let local: URL
        var total = 0
        var owned = 0
        var mismatched = 0
        var verified = 0
        var unknown = 0
        var name: String { path.split(separator: "/").last.map(String.init) ?? path }
        var collection: String { path.split(separator: "/").first.map(String.init) ?? "" }
        var missing: Int { total - owned }
        var fraction: Double { total > 0 ? Double(owned) / Double(total) : 0 }
    }

    struct Verification: Codable { let size: Int64; let ok: Bool }

    private let indexer: CatalogIndexer
    private let verifiedFile: URL
    private var watchers: [String: DispatchSourceFileSystemObject] = [:]
    private var rescans: [String: Task<Void, Never>] = [:]

    private(set) var systems: [System] = []
    /// By `CatalogFile.path`, for every scanned system.
    private(set) var status: [String: SystemMatch.Status] = [:] {
        didSet { onChange?() }
    }
    /// Called when what the Mac has changes (the consoles' boards depend on it).
    @ObservationIgnored var onChange: (() -> Void)?
    private(set) var verifications: [String: Verification] = [:] {
        didSet { try? JSONEncoder().encode(verifications).write(to: verifiedFile, options: .atomic) }
    }
    private(set) var progress: String?

    /// Filter applied to totals ("Europe + USA, no demos").
    var filter = FileFilter() { didSet { recount() } }
    private var matches: [String: (catalog: [CatalogFile], match: SystemMatch)] = [:]

    /// Catalog folder path → local folder path, set by the user.
    private(set) var folders: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "systemFolders") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "systemFolders") }
    }

    var downloadRoot: URL {
        UserDefaults.standard.url(forKey: "downloadRoot")
            ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: "Games/Relic")
    }

    init(indexer: CatalogIndexer, support: URL) {
        self.indexer = indexer
        verifiedFile = support.appending(path: "verified.json")
        if let data = try? Data(contentsOf: verifiedFile) {
            verifications = (try? JSONDecoder().decode([String: Verification].self, from: data)) ?? [:]
        }
    }

    /// Where files of that catalog folder live (and are downloaded to).
    /// Fan translations share their console's folder; MAME games get a "MAME" folder.
    func localFolder(for path: String) -> URL {
        let path = Platform.systemFolder(of: path)
        if let mapped = folders[path] { return URL(filePath: mapped) }
        if path.hasPrefix("MAME/") { return downloadRoot.appending(path: "MAME") }
        return downloadRoot.appending(path: path.split(separator: "/").last.map(String.init) ?? path)
    }

    func setLocalFolder(_ url: URL, for path: String) async {
        folders[path] = url.path
        await scan(path)
    }

    func removeLocalFolder(for path: String) {
        folders[path] = nil
        watchers.removeValue(forKey: path)?.cancel()
        matches[path] = nil
        recount()
    }

    /// Maps a picked folder to the indexed Minerva folder with the same name. Returns false if none or several match.
    func addFolder(_ url: URL) async -> Bool {
        var candidates = (try? indexer.store.folders(named: url.lastPathComponent)) ?? []
        if candidates.isEmpty {
            // Most system folders live in these two collections: list them once and retry.
            for collection in ["No-Intro", "Redump"] { try? await indexer.refresh(collection) }
            candidates = (try? indexer.store.folders(named: url.lastPathComponent)) ?? []
        }
        guard candidates.count == 1 else { return false }
        await setLocalFolder(url, for: candidates[0].path)
        return true
    }

    /// Mapped folders plus sub-folders of the download root named like an indexed Minerva folder.
    func scanAll() async {
        var paths = Set(folders.keys)
        let root = (try? FileManager.default.contentsOfDirectory(at: downloadRoot, includingPropertiesForKeys: nil,
                                                                  options: .skipsHiddenFiles)) ?? []
        for dir in root {
            if dir.lastPathComponent == "MAME" { paths.insert("MAME/ROMs (non-merged)"); continue }
            let named = (try? indexer.store.folders(named: dir.lastPathComponent)) ?? []
            if named.count == 1 { paths.insert(named[0].path) }
        }
        await scan(paths.sorted())
    }

    func scan(_ path: String) async { await scan([path]) }

    /// Matches the folders in parallel off the main thread, then applies every result at once:
    /// one status change (so one rebuild of the consoles' boards) and one recount.
    private func scan(_ paths: [String]) async {
        guard !paths.isEmpty else { return }
        let folders = paths.map { ($0, localFolder(for: $0)) }
        progress = paths.count == 1 ? String(localized: "Scanning \(folders[0].1.lastPathComponent)…")
            : String(localized: "Scanning your games…")
        defer { progress = nil }
        let indexer = indexer
        let results = await withTaskGroup(of: (String, URL, [CatalogFile], SystemMatch)?.self) { group in
            for (path, local) in folders {
                group.addTask {
                    guard let (catalog, match) = try? await Self.match(path, local: local, indexer: indexer) else { return nil }
                    return (path, local, catalog, match)
                }
            }
            var results: [(String, URL, [CatalogFile], SystemMatch)] = []
            for await result in group { if let result { results.append(result) } }
            return results
        }
        guard !results.isEmpty else { return }
        var status = status
        for (path, local, catalog, match) in results {
            matches[path] = (catalog, match)
            status.merge(match.status) { _, new in new }
            watch(path, local)
        }
        self.status = status
        recount()
    }

    /// The catalog folder (and its fan translations) against the files in `local`. Reads the database and
    /// the disk: never on the main thread.
    nonisolated private static func match(_ path: String, local: URL, indexer: CatalogIndexer) async throws
        -> ([CatalogFile], SystemMatch) {
        // Exact sizes need the folder's listing and torrent.
        try await indexer.refresh(path)
        if try indexer.store.files(in: path).contains(where: { $0.size == nil }) {
            try await indexer.loadTorrent(for: path)
        }
        // Fan translations live in the console's folder too: match the ones already listed.
        let translations = try (Platform.platform(forFolder: path)?.translations ?? [])
            .flatMap { try indexer.store.files(in: $0) }.filter { $0.name.contains("[tr ") }
        let catalog = try indexer.store.files(in: path) + translations
        let files = (try? LibraryScanner.scan(local)) ?? []
        return (catalog, SystemMatch(catalog: catalog, local: files))
    }

    /// Hashes the local file and compares with Minerva's CRC32 + SHA-1.
    func verify(_ file: CatalogFile) async -> Bool? {
        guard case .owned(let url) = status[file.path], let romId = file.romId,
              let rom = try? await indexer.client.rom(id: romId) else { return nil }
        let ok = await Task.detached { (try? FileHasher.verify(url, against: rom)) ?? false }.value
        verifications[url.path] = Verification(size: rom.size, ok: ok)
        recount()
        return ok
    }

    func verifyAll(_ system: System) async {
        let owned = (matches[system.path]?.catalog ?? []).filter {
            if case .owned(let url) = status[$0.path] { return verifications[url.path] == nil }
            return false
        }
        for (i, file) in owned.enumerated() {
            progress = String(localized: "Verifying \(system.name) · \(i + 1)/\(owned.count)")
            _ = await verify(file)
        }
        progress = nil
    }

    func verification(of file: CatalogFile) -> Bool? {
        guard case .owned(let url) = status[file.path] else { return nil }
        return verifications[url.path]?.ok
    }

    private func recount() {
        systems = matches.keys.sorted().compactMap { path in
            guard let (catalog, match) = matches[path] else { return nil }
            var system = System(path: path, local: localFolder(for: path))
            for file in catalog where filter.keeps(file) {
                system.total += 1
                switch match.status[file.path] {
                case .owned(let url):
                    system.owned += 1
                    if verifications[url.path]?.ok == true { system.verified += 1 }
                case .mismatch: system.mismatched += 1
                default: break
                }
            }
            system.unknown = match.unknown.count
            return system
        }
    }

    /// Rescans a folder when files appear or disappear in it (downloads, Finder).
    private func watch(_ path: String, _ local: URL) {
        guard watchers[path] == nil else { return }
        let fd = open(local.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
        // A burst of changes (a download landing, a Finder copy) makes one rescan, 500 ms after the last one.
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.rescans[path]?.cancel()
                self.rescans[path] = Task {
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                    await self.scan(path)
                }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        watchers[path] = source
    }
}
