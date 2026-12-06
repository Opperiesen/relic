import AppKit
import DeviceKit
import Foundation
import LibraryKit
import MinervaKit
import Observation

/// Filters applied to the collection's totals.
struct FileFilter: Equatable {
    var regions: Set<String> = []
    var hidePreRelease = true

    func keeps(_ file: CatalogFile) -> Bool {
        let tags = file.tags
        if hidePreRelease && tags.isPreRelease { return false }
        return regions.isEmpty || tags.regions.isEmpty || !regions.isDisjoint(with: tags.regions)
    }
}

/// A game of a console, as a navigation value.
struct GameRef: Hashable {
    let platform: String
    let game: Game.ID
}

@MainActor @Observable
final class AppModel {
    static let searchTag = "relic:search"
    static let consolesTag = "relic:consoles"
    static let downloadsTag = "relic:downloads"
    static let platformPrefix = "relic:platform:"
    /// What the sidebar shows when no console is known yet.
    static let popular = ["gba", "gb", "gbc", "snes", "n64", "md", "psx", "arcade"]

    let indexer: CatalogIndexer
    let transfers: TransferManager
    let library: LibraryModel
    let devices: DevicesModel
    private var store: CatalogStore { indexer.store }
    private let infoSource = GameInfoSource(cacheDirectory: URL.cachesDirectory.appending(path: "Relic/info"))
    /// Grouped games per console, saved between launches.
    private let catalog: Catalog
    /// What each shown console's games were built for (see `Catalog.Snapshot.key`).
    private var catalogKeys: [String: String] = [:]

    var sidebarSelection: String? = searchTag {
        didSet { if oldValue != sidebarSelection { path = [] } }
    }
    /// Games opened from the current section.
    var path: [GameRef] = []

    /// Each loaded console's games, best release first (GameCatalog), the same by id, and their sheets.
    private(set) var catalogs: [String: [Game]] = [:]
    private var gamesById: [String: [Game.ID: Game]] = [:]
    /// Catalog file path → the game it belongs to, across loaded consoles.
    private var gameByFile: [String: GameRef] = [:]
    private(set) var sheets: [String: [String: GameInfo]] = [:]
    private var loading: Set<String> = []
    /// Every loaded console's games, searchable by title.
    let search = GameSearch()

    var searchText = ""
    private(set) var searchResults: [GameRef] = []
    /// True until the first results for what was typed are in.
    private(set) var searching = false
    private var searchTask: Task<Void, Never>?

    private(set) var status: String?
    private(set) var error: String?

    /// Language and regions from Settings, else the Mac's.
    var preferences: GamePreferences {
        let d = UserDefaults.standard
        var p = GamePreferences.system
        if let language = d.string(forKey: "gameLanguage") { p.language = language }
        if let order = d.string(forKey: "gameRegionOrder") { p.regions = order.split(separator: ",").map(String.init) }
        return p
    }

    init() throws {
        let support = URL.applicationSupportDirectory.appending(path: "Relic")
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        indexer = CatalogIndexer(
            store: try CatalogStore(url: support.appending(path: "catalog.sqlite")),
            client: MinervaClient(),
            torrentCache: URL.cachesDirectory.appending(path: "Relic/torrents"))
        let info = Bundle.main.infoDictionary
        catalog = Catalog(indexer: indexer, cacheDirectory: URL.cachesDirectory.appending(path: "Relic/games"),
                          version: "\(info?["CFBundleShortVersionString"] ?? "")-\(info?["CFBundleVersion"] ?? "")")
        transfers = try TransferManager(indexer: indexer, support: support)
        library = LibraryModel(indexer: indexer, support: support)
        transfers.folderFor = { [library] in library.localFolder(for: $0) }
        devices = DevicesModel(library: library, transfers: transfers, store: indexer.store)
        library.onChange = { [devices] in devices.rebuildBoards() }
        transfers.onFinish = { [library, devices] in
            Task {
                await library.scanAll()
                await devices.copyPendingToMounted()
            }
        }
    }

    func start() async {
        devices.start()
        // The sidebar's consoles first, so the must-play lists and search work from the first minute;
        // then every other console, quietly, so search covers them all.
        await load(sidebarPlatforms, quietly: false)
        await library.scanAll()
        await load(otherPlatforms, quietly: true)
    }

    /// Four consoles at a time: listings come from the network, grouping happens off the main thread.
    private func load(_ platforms: [Platform], quietly: Bool) async {
        await withTaskGroup(of: Void.self) { group in
            var next = platforms.makeIterator()
            for _ in 0..<4 { if let p = next.next() { group.addTask { await self.loadCatalog(p, quietly: quietly) } } }
            while await group.next() != nil {
                if let p = next.next() { group.addTask { await self.loadCatalog(p, quietly: quietly) } }
            }
        }
    }

    // MARK: Consoles

    func platform(_ id: String) -> Platform? { Platform.all.first { $0.id == id } }

    var selectedPlatform: Platform? {
        guard let tag = sidebarSelection, tag.hasPrefix(Self.platformPrefix) else { return nil }
        return platform(String(tag.dropFirst(Self.platformPrefix.count)))
    }

    /// Consoles the user's devices can play (their profile has a folder for them); the popular ones when
    /// no device is known yet.
    var sidebarPlatforms: [Platform] {
        let profiles = devices.devices.compactMap(devices.profile(of:))
        guard !profiles.isEmpty else { return Self.popular.compactMap(platform) }
        return Platform.all.filter { p in profiles.contains { profile in p.folders.contains { profile.systems[$0] != nil } } }
    }

    var otherPlatforms: [Platform] {
        let shown = Set(sidebarPlatforms.map(\.id))
        return Platform.all.filter { !shown.contains($0.id) }
    }

    /// Shows the games saved last time at once, then makes sure the listings are fresh and regroups only if
    /// something changed (`Catalog`). Each new set of games goes to the search.
    func loadCatalog(_ platform: Platform, force: Bool = false, quietly: Bool = false) async {
        guard force || catalogs[platform.id] == nil, !loading.contains(platform.id) else { return }
        loading.insert(platform.id)
        defer { loading.remove(platform.id) }
        let preferences = preferences
        if let saved = await catalog.cached(platform, preferences: preferences), saved.key != catalogKeys[platform.id] {
            await show(saved, of: platform)
        }
        let catalog = catalog
        await run(catalogs[platform.id] == nil && !quietly ? String(localized: "Loading \(platform.name)…") : nil) {
            let fresh = try await catalog.games(for: platform, preferences: preferences)
            if fresh.key != self.catalogKeys[platform.id] { await self.show(fresh, of: platform) }
        }
        if sheets[platform.id] == nil { sheets[platform.id] = await infoSource.table(for: platform) }
    }

    private func show(_ snapshot: Catalog.Snapshot, of platform: Platform) async {
        let games = snapshot.games
        catalogs[platform.id] = games
        catalogKeys[platform.id] = snapshot.key
        gamesById[platform.id] = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for game in games {
            for release in game.releases { for file in release.files { gameByFile[file.path] = GameRef(platform: platform.id, game: game.id) } }
        }
        await search.update(platform, games: games)
        // Results get better as consoles arrive.
        if !searchText.isEmpty { searchChanged() }
    }

    /// After a language or region change: regroup every loaded console.
    func reloadCatalogs() async {
        for id in catalogs.keys { if let p = platform(id) { await loadCatalog(p, force: true) } }
    }

    func isLoading(_ platform: Platform) -> Bool { loading.contains(platform.id) }

    func game(_ ref: GameRef) -> Game? { gamesById[ref.platform]?[ref.game] }

    func info(for ref: GameRef) -> GameInfo? {
        game(ref).flatMap { GameInfoSource.info(for: $0, in: sheets[ref.platform] ?? [:]) }
    }

    /// Hidden on a console that can't run it: a game only MAME has, when the device has no recent MAME.
    func isPlayable(_ game: Game, on device: DevicesModel.Device?) -> Bool {
        guard game.releases.allSatisfy(\.isMAME), let device, let profile = devices.profile(of: device) else { return true }
        return game.releases.contains { DeviceCopier.system(for: $0.files[0], in: profile) != nil }
    }

    // MARK: Console page

    enum Show: String, CaseIterable { case all, owned, onConsole }

    /// The console's games to show: all of them in A→Z order, or the search's `hits` in their order.
    func games(of platform: Platform, show: Show, hits: [Game.ID]?) -> [Game] {
        let device = devices.myDevice
        var games = hits.map { $0.compactMap { gamesById[platform.id]?[$0] } } ?? (catalogs[platform.id] ?? [])
        games = games.filter { isPlayable($0, on: device) }
        switch show {
        case .all: break
        case .owned: games = games.filter(ownsAnywhere)
        case .onConsole:
            let board = device.map(devices.board(of:)) ?? .empty
            games = games.filter { g in g.releases.contains { board.state(ofEdition: $0.files.map(\.path)) != nil } }
        }
        return games
    }

    /// "J'ai déjà": on this Mac, or on one of the user's consoles.
    func ownsAnywhere(_ game: Game) -> Bool {
        game.releases.contains { r in
            owns(r) || devices.devices.contains { devices.board(of: $0).state(ofEdition: r.files.map(\.path)) != nil }
        }
    }

    /// Every file of the release is in the user's games folder.
    func owns(_ release: Release) -> Bool {
        release.files.allSatisfy { if case .owned = library.status[$0.path] { true } else { false } }
    }

    // MARK: Home

    /// The last games put on the user's consoles, newest first.
    var recentlyAdded: [GameRef] {
        guard let device = devices.myDevice else { return [] }
        var seen = Set<GameRef>()
        return device.games.reversed().compactMap { path -> GameRef? in
            guard let ref = gameByFile[path] else { return nil }
            return seen.insert(ref).inserted ? ref : nil
        }
        .prefix(6).map(\.self)
    }

    /// Must-play games of a console that are in its catalog and playable on the user's console.
    func essentials(of platform: Platform, limit: Int = 12) -> [GameRef] {
        let device = devices.myDevice
        return GameCatalog.essentials(catalogs[platform.id] ?? [], platform: platform)
            .filter { isPlayable($0, on: device) }.prefix(limit)
            .map { GameRef(platform: platform.id, game: $0.id) }
    }

    // MARK: Search

    /// Asks the search after a short pause; a newer keystroke cancels the older question. The previous
    /// results stay on screen meanwhile.
    func searchChanged() {
        searchTask?.cancel()
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2 else {
            searchResults = []
            searching = false
            return
        }
        searching = true
        let preferred = Set(sidebarPlatforms.map(\.id))
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let hits = await search.search(query, preferred: preferred)
            guard !Task.isCancelled else { return }
            searchResults = hits.filter { hit in
                self.game(GameRef(platform: hit.platform, game: hit.game)).map { self.isPlayable($0, on: self.devices.myDevice) } ?? false
            }.map { GameRef(platform: $0.platform, game: $0.game) }
            searching = false
        }
    }

    // MARK: Actions

    enum ConsoleState: Equatable {
        case notAdded, downloading, toCopy, onConsole, blocked(String)
    }

    /// Where a release stands for a console. Worst file wins (a disc still downloading → downloading).
    func consoleState(_ release: Release, on device: DevicesModel.Device) -> ConsoleState {
        switch devices.board(of: device).state(ofEdition: release.files.map(\.path)) {
        case .onDevice: return .onConsole
        case .toCopy: return .toCopy
        case .toDownload: return .downloading
        case .blocked(let error): return .blocked(error.message)
        case nil:
            if let blocker = release.files.lazy.compactMap({ self.devices.blocker(for: $0, on: device) }).first {
                return .blocked(blocker.message)
            }
            return .notAdded
        }
    }

    /// Downloads the game if needed and queues it for the console; copies now if the console is plugged in.
    /// With the BIOS option on, an arcade game's BIOS (neogeo.zip…) goes along with it.
    func put(_ release: Release, of game: Game, on device: DevicesModel.Device) async {
        var files = release.files
        if UserDefaults.standard.bool(forKey: "downloadBIOS"), let bios = game.bios,
           let file = try? store.file(at: release.files[0].folder + "/" + bios + ".zip") {
            files.append(file)
        }
        await devices.add(files, to: device)
    }

    func download(_ files: [CatalogFile]) async {
        await run(nil) { for file in files { try await self.transfers.download(file) } }
    }

    /// No console: downloads the game, then opens it in OpenEmu, else RetroArch, else shows it in the Finder.
    func playOnMac(_ release: Release, platform: Platform) async {
        guard owns(release) else { return await download(release.files) }
        let urls = release.files.compactMap { if case .owned(let url) = library.status[$0.path] { url } else { nil } }
        if case .missingCore(let cores) = await MacEmulators.play(urls, platform: platform) {
            error = String(localized: "RetroArch needs a core for \(platform.name): install \(cores.first ?? "") from its Online Updater (Load Core › Download a Core).")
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
