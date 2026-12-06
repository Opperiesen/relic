import Foundation
import LibraryKit
import MinervaKit
import Observation

/// A row of the file table: a sub-folder or a file.
enum Row: Identifiable {
    case folder(CatalogFolder)
    case file(CatalogFile)

    var id: String {
        switch self {
        case .folder(let f): "d:" + f.path
        case .file(let f): "f:" + f.path
        }
    }

    var name: String {
        switch self {
        case .folder(let f): f.name
        case .file(let f): f.name
        }
    }
}

struct FileFilter: Equatable {
    static let regions = ["Europe", "USA", "Japan", "World", "France"]
    /// Empty = every region.
    var regions: Set<String> = ["Europe", "USA", "World"]
    var hidePreRelease = true
    /// Applied by AppModel (needs the collection), not by `keeps`.
    var missingOnly = false

    func keeps(_ file: CatalogFile) -> Bool {
        let tags = file.tags
        if hidePreRelease && tags.isPreRelease { return false }
        return regions.isEmpty || tags.regions.isEmpty || !regions.isDisjoint(with: tags.regions)
    }
}

@MainActor @Observable
final class AppModel {
    static let transfersTag = "relic:transfers"
    static let collectionTag = "relic:collection"
    static let devicePrefix = "relic:device:"
    static let platformPrefix = "relic:platform:"

    let indexer: CatalogIndexer
    let transfers: TransferManager
    let library: LibraryModel
    let devices: DevicesModel
    private var store: CatalogStore { indexer.store }

    var collections: [CatalogFolder] = []
    var pinned: [String] = UserDefaults.standard.stringArray(forKey: "pinned") ?? [] {
        didSet { UserDefaults.standard.set(pinned, forKey: "pinned") }
    }

    var sidebarSelection: String?
    private(set) var path = ""
    private var folders: [CatalogFolder] = []
    private var files: [CatalogFile] = []

    var filter = FileFilter() {
        didSet { library.filter = filter }
    }
    var searchText = ""
    private var searchResults: [CatalogFile]?
    private var searchTask: Task<Void, Never>?

    /// The console page: one entry per game, best release first (see GameCatalog).
    private(set) var games: [Game] = []
    /// Year, genre, publisher… of the current console's games (libretro-database).
    private(set) var gameInfo: [String: GameInfo] = [:]
    private let infoSource = GameInfoSource(cacheDirectory: URL.cachesDirectory.appending(path: "Relic/info"))

    func info(for game: Game) -> GameInfo? { GameInfoSource.info(for: game, in: gameInfo) }
    var gameSearch = ""
    var gamePath: [Game.ID] = []
    /// Language and regions picked in the assistant, else the system's.
    var preferences: GamePreferences {
        let d = UserDefaults.standard
        var p = GamePreferences.system
        if let language = d.string(forKey: "gameLanguage") { p.language = language }
        if let order = d.string(forKey: "gameRegionOrder") { p.regions = order.split(separator: ",").map(String.init) }
        return p
    }

    var selection: Set<Row.ID> = []
    var showOnboarding = !UserDefaults.standard.bool(forKey: "onboarded")
    private(set) var rom: RomPage?
    private(set) var status: String?
    private(set) var error: String?

    init() throws {
        let support = URL.applicationSupportDirectory.appending(path: "Relic")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        let rate = UserDefaults.standard.object(forKey: "requestsPerSecond") as? Double ?? 2
        indexer = CatalogIndexer(
            store: try CatalogStore(url: support.appending(path: "catalog.sqlite")),
            client: MinervaClient(requestsPerSecond: rate),
            torrentCache: URL.cachesDirectory.appending(path: "Relic/torrents"))
        transfers = try TransferManager(indexer: indexer, support: support)
        library = LibraryModel(indexer: indexer, support: support)
        transfers.folderFor = { [library] in library.localFolder(for: $0) }
        devices = DevicesModel(library: library, transfers: transfers, store: indexer.store)
        transfers.onFinish = { [library, devices] in
            Task {
                await library.scanAll()
                await devices.copyPendingToMounted()
            }
        }
    }

    var selectedDevice: DevicesModel.Device? {
        guard let id = sidebarSelection, id.hasPrefix(Self.devicePrefix) else { return nil }
        return devices.devices.first { Self.devicePrefix + $0.id == id }
    }

    var showsCollection: Bool { sidebarSelection == Self.collectionTag }

    var platform: Platform? {
        guard let id = sidebarSelection, id.hasPrefix(Self.platformPrefix) else { return nil }
        return Platform.all.first { Self.platformPrefix + $0.id == id }
    }

    var visibleGames: [Game] {
        let query = gameSearch.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return games }
        // What the user typed exactly first, then what only matches with a typo ("wars" before "Wario").
        let exact = games.filter { GameCatalog.matches($0, query: query, allowTypos: false) }
        let ids = Set(exact.map(\.id))
        return exact + games.filter { !ids.contains($0.id) && GameCatalog.matches($0, query: query) }
    }

    func game(_ id: Game.ID) -> Game? { games.first { $0.id == id } }

    enum ConsoleState: Equatable {
        case notAdded, downloading, toCopy, onConsole, blocked(String)
    }

    /// Where a release stands for the user's console. Worst file wins (a disc still downloading → downloading).
    func consoleState(_ release: Release, on device: DevicesModel.Device) -> ConsoleState {
        guard release.files.allSatisfy({ device.games.contains($0.path) }) else {
            for file in release.files {
                if case .blocked(let reason) = devices.status(of: file, on: device) { return .blocked(reason) }
            }
            return .notAdded
        }
        let states = release.files.map { devices.status(of: $0, on: device) }
        if let blocked = states.first(where: { if case .blocked = $0 { true } else { false } }),
           case .blocked(let reason) = blocked { return .blocked(reason) }
        if states.contains(.toDownload) { return .downloading }
        if states.contains(.toCopy) { return .toCopy }
        return .onConsole
    }

    /// Downloads the game if needed and queues it for the console; copies now if the card is plugged in.
    /// With the BIOS option on, an arcade game's BIOS (neogeo.zip…) goes along with it.
    func putOnConsole(_ release: Release, of game: Game) async {
        guard let device = devices.myDevice else { return }
        var files = release.files
        if UserDefaults.standard.bool(forKey: "downloadBIOS"), let bios = game.bios,
           let file = try? store.file(at: release.files[0].folder + "/" + bios + ".zip") {
            files.append(file)
        }
        await devices.add(files, to: device)
    }

    /// Every file of the release is in the user's games folder.
    func owns(_ release: Release) -> Bool {
        release.files.allSatisfy { if case .owned = library.status[$0.path] { true } else { false } }
    }

    /// Lists the console's Minerva folders (cached for a week) and groups their files into games.
    func load(_ platform: Platform) async {
        UserDefaults.standard.set(platform.id, forKey: "lastPlatform")
        games = []
        gameSearch = ""
        gamePath = []
        await run(String(localized: "Loading \(platform.name)…")) {
            var files: [CatalogFile] = []
            for folder in platform.folders + platform.translations {
                try await self.indexer.refresh(folder)
                files += try self.store.files(in: folder)
            }
            guard self.platform == platform else { return }
            self.games = GameCatalog.games(from: files, platform: platform, preferences: self.preferences)
            self.gameInfo = [:]
            let info = await self.infoSource.table(for: platform)
            if self.platform == platform { self.gameInfo = info }
        }
    }

    /// Copies the games found anywhere under `folder` into the games folders, under Minerva's names
    /// (a `.7z` or a bare ROM becomes the catalog's `.zip`). Games already there are left alone.
    /// Returns how many were added.
    @discardableResult
    func importGames(from folder: URL) async -> Int {
        var added = 0
        await run(String(localized: "Looking for games in \(folder.lastPathComponent)…")) {
            var catalog: [CatalogFile] = []
            for platform in Platform.all where !platform.isArcade {
                for path in platform.folders {
                    try await self.indexer.refresh(path)
                    catalog += try self.store.files(in: path)
                }
            }
            let jobs = LocalImporter.matches(in: folder, catalog: catalog)
                .map { ($0.source, self.library.localFolder(for: $0.file.folder).appending(path: $0.file.name)) }
                .filter { !FileManager.default.fileExists(atPath: $0.1.path) }
            added = await Task.detached {
                jobs.reduce(0) { count, job in (try? Repack.normalize(job.0, to: job.1)) == nil ? count : count + 1 }
            }.value
            await self.library.scanAll()
        }
        return added
    }

    /// Opens a system folder showing only what the collection lacks.
    func showMissing(in path: String) async {
        filter.missingOnly = true
        sidebarSelection = path
    }

    var showsTransfers: Bool { sidebarSelection == Self.transfersTag }

    var selectedFiles: [CatalogFile] {
        rows.filter { selection.contains($0.id) }.compactMap(\.file)
    }

    func download(_ files: [CatalogFile]) async {
        await run(files.count == 1 ? String(localized: "Adding \(files[0].name)…") : String(localized: "Adding \(files.count) files…")) {
            for file in files { try await self.transfers.download(file) }
        }
    }

    var rows: [Row] {
        let keep: (CatalogFile) -> Bool = { [filter, library] file in
            guard filter.keeps(file) else { return false }
            if filter.missingOnly, case .owned = library.status[file.path] { return false }
            return true
        }
        if let searchResults { return searchResults.filter(keep).map(Row.file) }
        return folders.map(Row.folder) + files.filter(keep).map(Row.file)
    }

    var title: String {
        if searchResults != nil { return String(localized: "Search") }
        return path.split(separator: "/").last.map(String.init) ?? "Minerva"
    }
    var subtitle: String {
        if searchResults != nil { return String(localized: "\(rows.count) results") }
        return [path.isEmpty ? nil : path, files.isEmpty ? nil : String(localized: "\(files.count) files")]
            .compactMap(\.self).joined(separator: " · ")
    }

    var selectedRow: Row? {
        guard selection.count == 1, let id = selection.first else { return nil }
        return rows.first { $0.id == id }
    }

    func start() async {
        Appearance.apply(UserDefaults.standard.string(forKey: "appearance") ?? "system")
        await run(String(localized: "Loading collections…")) {
            try await self.indexer.refresh("")
            self.collections = try self.store.folders(in: "")
        }
        if sidebarSelection == nil {
            sidebarSelection = Self.platformPrefix + (UserDefaults.standard.string(forKey: "lastPlatform") ?? "gba")
        }
        devices.start()
        await library.scanAll()
    }

    func open(_ path: String) async {
        if let platform { return await load(platform) }
        guard path != Self.transfersTag, path != Self.collectionTag, !path.hasPrefix(Self.devicePrefix) else { return }
        searchText = ""
        searchResults = nil
        selection = []
        self.path = path
        folders = []
        files = []
        await run(String(localized: "Reading \(path)…")) {
            try await self.indexer.refresh(path)
            guard self.path == path else { return }
            self.folders = try self.store.folders(in: path)
            self.files = try self.store.files(in: path)
        }
    }

    func goUp() async {
        guard !path.isEmpty else { return }
        await open(path.split(separator: "/").dropLast().joined(separator: "/"))
    }

    func activate(_ ids: Set<Row.ID>) async {
        guard ids.count == 1, case .folder(let folder) = rows.first(where: { $0.id == ids.first }) else { return }
        await open(folder.path)
    }

    func togglePin(_ path: String) {
        if let i = pinned.firstIndex(of: path) {
            pinned.remove(at: i)
            return
        }
        pinned.append(path)
        Task {
            await run(String(localized: "Indexing \(path)…")) {
                try await self.indexer.sync(path)
                if self.path == path { self.files = try self.store.files(in: path) }
            }
        }
    }

    /// Local index first, instantly; then Minerva's search API for what the index doesn't have yet.
    func searchChanged() {
        searchTask?.cancel()
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard query.count >= 3 else {
            searchResults = nil
            return
        }
        searchResults = (try? store.search(query)) ?? []
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            status = String(localized: "Searching Minerva…")
            defer { status = nil }
            do {
                let online = try await self.indexer.client.search(query).hits
                guard !Task.isCancelled, self.searchText.trimmingCharacters(in: .whitespaces) == query else { return }
                let known = Set(self.searchResults?.map(\.path) ?? [])
                self.searchResults? += online.filter { !known.contains($0.path) }.map {
                    CatalogFile(path: $0.path, folder: $0.folder, name: $0.name, romId: $0.id,
                                sizeText: "", size: nil, torrent: nil, fileIndex: $0.soId)
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = String(localized: "Minerva didn’t answer: showing local results only.")
            }
        }
    }

    func inspectSelection() async {
        rom = nil
        guard case .file(let file) = selectedRow, let id = file.romId else { return }
        await run(nil) {
            let page = try await self.indexer.client.rom(id: id)
            if case .file(let current) = self.selectedRow, current.romId == id { self.rom = page }
        }
    }

    private func run(_ message: String?, _ work: @escaping () async throws -> Void) async {
        if let message { status = message }
        error = nil
        do {
            try await work()
        } catch is CancellationError {
        } catch let error as URLError where error.code == .cancelled {
        } catch {
            self.error = error.localizedDescription
        }
        if message != nil { status = nil }
    }
}
