import MinervaKit
import SwiftUI

/// A console's games as a grid of box art: all, the ones I have, the ones on my console.
struct ConsoleView: View {
    @Environment(AppModel.self) private var model
    let platform: Platform
    @State private var show = AppModel.Show.all
    @State private var query = ""
    /// What the search found for `query`, in its order; nil when nothing is typed.
    @State private var hits: [Game.ID]?

    var body: some View {
        let games = model.games(of: platform, show: show, hits: hits)
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 190), spacing: 20)], alignment: .leading, spacing: 24) {
                ForEach(games) { game in GameTile(ref: GameRef(platform: platform.id, game: game.id)) }
            }
            .padding(24)
        }
        .overlay {
            if games.isEmpty && !model.isLoading(platform) {
                if hits != nil {
                    ContentUnavailableView.search(text: query)
                } else if model.catalogs[platform.id] == nil {
                    ContentUnavailableView("No games", systemImage: "gamecontroller",
                                           description: Text("Minerva didn’t answer. Try again in a moment."))
                } else {
                    ContentUnavailableView("Nothing here yet", systemImage: "square.grid.2x2")
                }
            }
        }
        .navigationTitle(platform.name)
        .navigationSubtitle(subtitle)
        .searchable(text: $query, placement: .toolbar, prompt: "Search \(platform.name)")
        .toolbar {
            ToolbarItem {
                Picker("Show", selection: $show) {
                    Text("All").tag(AppModel.Show.all)
                    Text("I have").tag(AppModel.Show.owned)
                    if let device = model.devices.myDevice { Text("On my \(device.name)").tag(AppModel.Show.onConsole) }
                }
                .pickerStyle(.segmented)
            }
        }
        .task(id: platform.id) {
            query = ""
            hits = nil
            await model.loadCatalog(platform)
        }
        // After a short pause; a newer keystroke cancels this one. The grid keeps the previous results meanwhile.
        .task(id: query) {
            let text = query.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { hits = nil; return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let found = await model.search.search(text, in: platform.id, limit: 1_000).map(\.game)
            if !Task.isCancelled { hits = found }
        }
    }

    private var subtitle: String {
        guard let games = model.catalogs[platform.id] else { return "" }
        var parts = [String(localized: "\(games.count) games")]
        if let device = model.devices.myDevice {
            let board = model.devices.board(of: device)
            let on = games.count { g in g.releases.contains { board.state(ofEdition: $0.files.map(\.path)) != nil } }
            if on > 0 { parts.append(String(localized: "\(on) on your \(device.name)")) }
        }
        return parts.joined(separator: " · ")
    }
}

/// One game: box art, what it is, one big action, screenshots, the other editions tucked away.
struct GameView: View {
    @Environment(AppModel.self) private var model
    let game: Game
    let platform: Platform
    @State private var showVersions = false

    var body: some View {
        let ref = GameRef(platform: platform.id, game: game.id)
        let info = model.info(for: ref)
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                HStack(alignment: .top, spacing: 36) {
                    CoverView(game: game, platform: platform).frame(width: 280)
                    VStack(alignment: .leading, spacing: 14) {
                        Text(game.title).font(.largeTitle.bold()).textSelection(.enabled)
                        Text(([platform.name, info?.year, info?.genre, info?.publisher, game.best.size?.formatted(.byteCount(style: .file))])
                            .compactMap(\.self).joined(separator: " · "))
                            .foregroundStyle(.secondary)
                        if let summary = info?.summary {
                            Text(summary).lineLimit(4).textSelection(.enabled)
                        }
                        MainButton(game: game, release: game.best, platform: platform)
                        Text(describe(game.best) + " · " + String(localized: "picked for you"))
                            .font(.callout).foregroundStyle(.secondary)
                        if let bios = game.bios, !UserDefaults.standard.bool(forKey: "downloadBIOS") {
                            Label("This game also needs the \(bios).zip BIOS file. Relic can add it for you in Settings.",
                                  systemImage: "info.circle")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: 560, alignment: .leading)
                }

                Screenshots(kinds: GameCatalog.screenshotURLs(for: game, on: platform), key: platform.id + "/" + game.id)

                if game.releases.count > 1 {
                    DisclosureGroup("Other versions (\(game.releases.count - 1))", isExpanded: $showVersions) {
                        ForEach(game.releases.dropFirst()) { release in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(describe(release))
                                    Text(release.files[0].name).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                MainButton(game: game, release: release, platform: platform, compact: true)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }

                Text("Relic shares this game with others while it’s open, as others did for you.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(36)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(game.title)
    }
}

/// Title screen and gameplay from libretro-thumbnails; nothing when they don't exist.
private struct Screenshots: View {
    let kinds: [[URL]]
    let key: String
    @State private var images: [NSImage] = []

    var body: some View {
        HStack(spacing: 16) {
            ForEach(images.indices, id: \.self) { i in
                Image(nsImage: images[i]).resizable().interpolation(.none).scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .frame(maxWidth: 320)
            }
        }
        .accessibilityHidden(true)
        .task(id: key) {
            var found: [NSImage] = []
            for (i, candidates) in kinds.enumerated() {
                if let image = await Covers.shared.image(key: "\(key)/shot\(i)", candidates: candidates) { found.append(image) }
            }
            images = found
        }
    }
}

/// "Mettre sur ma Miyoo" with a menu for the user's other consoles, then where the game stands.
/// With no console: "Jouer sur mon Mac".
struct MainButton: View {
    @Environment(AppModel.self) private var model
    let game: Game
    let release: Release
    let platform: Platform
    var compact = false

    var body: some View {
        if let device = model.devices.myDevice {
            switch model.consoleState(release, on: device) {
            case .notAdded:
                let others = model.devices.devices.filter { $0.id != device.id }
                if others.isEmpty {
                    Button(compact ? String(localized: "Choose") : String(localized: "Put on my \(device.name)")) { put(on: device) }
                        .buttonStyle(.borderedProminent).controlSize(compact ? .regular : .extraLarge)
                } else {
                    Menu(compact ? String(localized: "Choose") : String(localized: "Put on my \(device.name)")) {
                        ForEach(others) { other in Button("Put on my \(other.name)") { put(on: other) } }
                    } primaryAction: { put(on: device) }
                    .menuStyle(.button).buttonStyle(.borderedProminent).controlSize(compact ? .regular : .extraLarge)
                    .fixedSize()
                }
            case .downloading:
                Label("Downloading… it will go on your \(device.name) once it’s done.", systemImage: "arrow.down.circle")
            case .toCopy:
                Label(!model.devices.isConnected(device)
                      ? (device.isNetwork ? String(localized: "Ready: turn on your \(device.name) on the same Wi-Fi to copy it.")
                         : String(localized: "Ready: plug in your \(device.name)’s SD card to copy it."))
                      : String(localized: "Copying to your \(device.name)…"), systemImage: "sdcard")
                    .foregroundStyle(.orange)
            case .onConsole:
                Label("On your \(device.name)", systemImage: "checkmark.circle.fill").foregroundStyle(.teal)
            case .blocked(let reason):
                Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            }
        } else {
            Button(model.owns(release) ? String(localized: "Play on my Mac") : String(localized: "Get it on my Mac")) {
                Task { await model.playOnMac(release, platform: platform) }
            }
            .buttonStyle(.borderedProminent).controlSize(compact ? .regular : .extraLarge)
        }
    }

    private func put(on device: DevicesModel.Device) {
        Task { await model.put(release, of: game, on: device) }
    }
}

/// "France · French", "USA, Europe · English" or "French · fan translation by Terminus".
func describe(_ release: Release) -> String {
    let languages = release.languages.compactMap { Locale.current.localizedString(forLanguageCode: $0.lowercased()) }
        .joined(separator: ", ")
    if let translator = release.translator {
        let credit = translator.isEmpty ? String(localized: "fan translation") : String(localized: "fan translation by \(translator)")
        return [languages, credit].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    let regions = release.regions.map(regionName).joined(separator: ", ")
    return [regions, languages].filter { !$0.isEmpty }.joined(separator: " · ")
}

/// No-Intro region names in the user's language.
func regionName(_ region: String) -> String {
    switch region {
    case "World": String(localized: "World")
    case "Europe": String(localized: "Europe")
    case "USA": String(localized: "USA")
    case "Japan": String(localized: "Japan")
    case "France": String(localized: "France")
    case "Germany": String(localized: "Germany")
    case "Spain": String(localized: "Spain")
    case "Italy": String(localized: "Italy")
    case "Australia": String(localized: "Australia")
    case "Korea": String(localized: "Korea")
    case "Asia": String(localized: "Asia")
    default: region
    }
}
