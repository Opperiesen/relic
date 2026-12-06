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

    var sidebarSelection: String? = searchTag {
        didSet { if oldValue != sidebarSelection { path = [] } }
    }
    /// Games opened from the current section.
    var path: [GameRef] = []

    /// Each loaded console's games, best release first (GameCatalog), and their sheets.
    private(set) var catalogs: [String: [Game]] = [:]
    private(set) var sheets: [String: [String: GameInfo]] = [:]
    private var loading: Set<String> = []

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
            client: MinervaClient(requestsPerSecond: 2),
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

    func start() async {
        devices.start()
        await library.scanAll()
        // The sidebar's consoles, so search and the must-play lists work from the first minute.
        for platform in sidebarPlatforms { await loadCatalog(platform) }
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

    /// Lists the console's Minerva folders (cached for a week) and groups their files into games.
    func loadCatalog(_ platform: Platform, force: Bool = false) async {
        guard force || catalogs[platform.id] == nil, !loading.contains(platform.id) else { return }
        loading.insert(platform.id)
        defer { loading.remove(platform.id) }
        await run(catalogs[platform.id] == nil ? String(localized: "Loading \(platform.name)…") : nil) {
            var files: [CatalogFile] = []
            for folder in platform.folders + platform.translations {
                try await self.indexer.refresh(folder)
                files += try self.store.files(in: folder)
            }
            self.catalogs[platform.id] = GameCatalog.games(from: files, platform: platform, preferences: self.preferences)
        }
        if sheets[platform.id] == nil { sheets[platform.id] = await infoSource.table(for: platform) }
    }

    /// After a language or region change: regroup every loaded console.
    func reloadCatalogs() async {
        for id in catalogs.keys { if let p = platform(id) { await loadCatalog(p, force: true) } }
    }

    func isLoading(_ platform: Platform) -> Bool { loading.contains(platform.id) }

    func game(_ ref: GameRef) -> Game? { catalogs[ref.platform]?.first { $0.id == ref.game } }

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

    func games(of platform: Platform, show: Show, query: String) -> [Game] {
        let device = devices.myDevice
        var games = (catalogs[platform.id] ?? []).filter { isPlayable($0, on: device) }
        switch show {
        case .all: break
        case .owned: games = games.filter(ownsAnywhere)
        case .onConsole: games = games.filter { g in device.map { d in g.releases.contains { r in r.files.allSatisfy { d.games.contains($0.path) } } } ?? false }
        }
        let query = query.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return games }
        // What the user typed exactly first, then what only matches with a typo ("wars" before "Wario").
        let exact = games.filter { GameCatalog.matches($0, query: query, allowTypos: false) }
        let ids = Set(exact.map(\.id))
        return exact + games.filter { !ids.contains($0.id) && GameCatalog.matches($0, query: query) }
    }

    /// "J'ai déjà": on this Mac, or on one of the user's consoles.
    func ownsAnywhere(_ game: Game) -> Bool {
        game.releases.contains { r in
            owns(r) || devices.devices.contains { d in r.files.allSatisfy { d.games.contains($0.path) } }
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
            guard let file = try? store.file(at: path), let p = Platform.platform(forFolder: file.folder),
                  let game = catalogs[p.id]?.first(where: { $0.releases.contains { $0.files.contains(file) } }) else { return nil }
            let ref = GameRef(platform: p.id, game: game.id)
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

    /// Every loaded console, typo-tolerant; consoles the local index knows but that aren't loaded yet
    /// are loaded on the way and searched too.
    func searchChanged() {
        searchTask?.cancel()
        let query = searchText.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2 else {
            searchResults = []
            searching = false
            return
        }
        searching = true
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            searchResults = localResults(query)
            searching = false
            let hits = GameCatalog.searchQueries(for: query).flatMap { (try? store.search($0, limit: 400)) ?? [] }
            let missing = Set(hits.compactMap { Platform.platform(forFolder: $0.folder) }).filter { catalogs[$0.id] == nil }
            for platform in missing.sorted(by: { $0.name < $1.name }) {
                await loadCatalog(platform)
                guard !Task.isCancelled else { return }
                searchResults = localResults(query)
            }
        }
    }

    private func localResults(_ query: String) -> [GameRef] {
        let device = devices.myDevice
        var exact: [GameRef] = [], typos: [GameRef] = []
        for platform in Platform.all {
            for game in catalogs[platform.id] ?? [] where isPlayable(game, on: device) {
                if GameCatalog.matches(game, query: query, allowTypos: false) {
                    exact.append(GameRef(platform: platform.id, game: game.id))
                } else if GameCatalog.matches(game, query: query) {
                    typos.append(GameRef(platform: platform.id, game: game.id))
                }
            }
        }
        // Consoles the user plays first, then by title.
        let mine = Set(sidebarPlatforms.map(\.id))
        let order: (GameRef, GameRef) -> Bool = { a, b in
            if mine.contains(a.platform) != mine.contains(b.platform) { return mine.contains(a.platform) }
            return (self.game(a)?.title ?? "") < (self.game(b)?.title ?? "")
        }
        return exact.sorted(by: order) + typos.sorted(by: order)
    }

    // MARK: Actions

    enum ConsoleState: Equatable {
        case notAdded, downloading, toCopy, onConsole, blocked(String)
    }

    /// Where a release stands for a console. Worst file wins (a disc still downloading → downloading).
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

    /// No console: downloads the game, then opens it in OpenEmu (else shows it in the Finder).
    func playOnMac(_ release: Release) async {
        guard owns(release) else { return await download(release.files) }
        let urls = release.files.compactMap { if case .owned(let url) = library.status[$0.path] { url } else { nil } }
        if let openEmu = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "org.openemu.OpenEmu") {
            _ = try? await NSWorkspace.shared.open(urls, withApplicationAt: openEmu, configuration: NSWorkspace.OpenConfiguration())
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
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
