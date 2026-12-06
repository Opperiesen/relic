import MinervaKit
import SwiftUI

/// A console's games as a grid of box art; a game opens its sheet.
struct ConsoleView: View {
    @Environment(AppModel.self) private var model
    let platform: Platform

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.gamePath) {
            ScrollView {
                if let device = model.devices.myDevice { SDCardBanner(device: device).padding([.horizontal, .top], 24) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150, maximum: 200), spacing: 20)], spacing: 24) {
                    ForEach(model.visibleGames) { game in
                        NavigationLink(value: game.id) { GameCard(game: game, platform: platform) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(24)
            }
            .overlay {
                if model.visibleGames.isEmpty && model.status == nil {
                    if model.gameSearch.isEmpty {
                        ContentUnavailableView("No games", systemImage: "gamecontroller",
                                               description: Text("Minerva didn’t answer. Try again in a moment."))
                    } else {
                        ContentUnavailableView.search(text: model.gameSearch)
                    }
                }
            }
            .navigationTitle(platform.name)
            .navigationSubtitle(model.games.isEmpty ? "" : String(localized: "\(model.games.count) games"))
            .searchable(text: $model.gameSearch, placement: .toolbar, prompt: "Search a game")
            .navigationDestination(for: Game.ID.self) { id in
                if let game = model.game(id) { GameView(game: game, platform: platform) }
            }
        }
    }
}

private struct GameCard: View {
    @Environment(AppModel.self) private var model
    let game: Game
    let platform: Platform

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverView(game: game, platform: platform)
            Text(game.title).font(.callout.weight(.semibold)).lineLimit(2)
            if let device = model.devices.myDevice {
                switch model.consoleState(game.best, on: device) {
                case .onConsole: Label("On your console", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.teal)
                case .toCopy: Label("To copy", systemImage: "sdcard").font(.caption).foregroundStyle(.orange)
                case .downloading: Label("Downloading", systemImage: "arrow.down.circle").font(.caption).foregroundStyle(.secondary)
                case .notAdded, .blocked: EmptyView()
                }
            } else if model.owns(game.best) {
                Label("In my collection", systemImage: "checkmark.circle.fill")
                    .font(.caption).foregroundStyle(.teal)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// One game: its best release, one big action, the other releases tucked away.
struct GameView: View {
    @Environment(AppModel.self) private var model
    let game: Game
    let platform: Platform
    @State private var showVersions = false

    var body: some View {
        ScrollView {
            HStack(alignment: .top, spacing: 40) {
                CoverView(game: game, platform: platform).frame(width: 320)
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(game.title).font(.largeTitle.bold()).textSelection(.enabled)
                        let info = model.info(for: game)
                        Text([platform.name, info?.year, info?.genre, info?.publisher, game.best.size?.formatted(.byteCount(style: .file))]
                            .compactMap(\.self).joined(separator: " · "))
                            .foregroundStyle(.secondary)
                        if let summary = info?.summary {
                            Text(summary).lineLimit(3).textSelection(.enabled)
                        }
                    }

                    MainAction(game: game, release: game.best)

                    HStack(spacing: 12) {
                        ForEach(GameCatalog.screenshotURLs(for: game, on: platform), id: \.self) { url in
                            AsyncImage(url: url) { image in
                                image.resizable().interpolation(.none).scaledToFit()
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            } placeholder: { EmptyView() }
                            .frame(maxWidth: 260)
                        }
                    }
                    .accessibilityHidden(true)

                    if let bios = game.bios, !UserDefaults.standard.bool(forKey: "downloadBIOS") {
                        Label("This game also needs the \(bios).zip BIOS file. Relic can add it for you: Settings › Games.",
                              systemImage: "info.circle")
                            .foregroundStyle(.secondary)
                    }

                    GroupBox {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Version picked for you").font(.headline)
                            Text(describe(game.best))
                            Text(game.best.files.map(\.name).joined(separator: "\n"))
                                .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(4)
                    }

                    if game.releases.count > 1 {
                        DisclosureGroup("Other versions (\(game.releases.count - 1))", isExpanded: $showVersions) {
                            ForEach(game.releases.dropFirst()) { release in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(describe(release))
                                        Text(release.files[0].name).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if model.devices.myDevice != nil {
                                        Button("Choose") { Task { await model.putOnConsole(release, of: game) } }
                                    } else {
                                        Button("Download") { Task { await model.download(release.files) } }
                                            .disabled(model.owns(release))
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                    }

                    Text("Relic shares this game with others while it’s open, as others did for you.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: 560, alignment: .leading)
            }
            .padding(40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(game.title)
    }

    /// "France · French", "USA, Europe · English" or "French · fan translation by Terminus".
    private func describe(_ release: Release) -> String {
        if let translator = release.translator {
            let language = release.languages.compactMap { Locale.current.localizedString(forLanguageCode: $0.lowercased()) }
                .joined(separator: ", ")
            let credit = translator.isEmpty ? String(localized: "fan translation") : String(localized: "fan translation by \(translator)")
            return [language, credit].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        let regions = release.regions.map(regionName).joined(separator: ", ")
        let languages = release.languages.compactMap { Locale.current.localizedString(forLanguageCode: $0.lowercased()) }
            .joined(separator: ", ")
        return [regions, languages].filter { !$0.isEmpty }.joined(separator: " · ")
    }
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

/// "Put on my Miyoo Mini" and what happens next; plain download when there is no console.
private struct MainAction: View {
    @Environment(AppModel.self) private var model
    let game: Game
    let release: Release

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let device = model.devices.myDevice {
                switch model.consoleState(release, on: device) {
                case .notAdded:
                    Button("Put on my \(device.name)") { Task { await model.putOnConsole(release, of: game) } }
                        .buttonStyle(.borderedProminent).controlSize(.extraLarge)
                case .downloading:
                    Label("Downloading… it will go on your \(device.name) once it’s done.", systemImage: "arrow.down.circle")
                case .toCopy:
                    Label(model.devices.mounted[device.id] == nil
                          ? String(localized: "Ready: plug in your \(device.name)’s SD card to copy it.")
                          : String(localized: "Copying to your \(device.name)…"), systemImage: "sdcard")
                        .foregroundStyle(.orange)
                case .onConsole:
                    Label("On your \(device.name)", systemImage: "checkmark.circle.fill").foregroundStyle(.teal)
                case .blocked(let reason):
                    Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if !model.owns(release) {
                    Button("Download only to my Mac") { Task { await model.download(release.files) } }
                        .buttonStyle(.link)
                }
            } else if model.owns(release) {
                Label("In my collection", systemImage: "checkmark.circle.fill").foregroundStyle(.teal)
            } else {
                Button("Download") { Task { await model.download(release.files) } }
                    .buttonStyle(.borderedProminent).controlSize(.extraLarge)
            }
        }
    }
}

/// "On your SD card: 12 games · 3 to copy", and what to do about it.
private struct SDCardBanner: View {
    @Environment(AppModel.self) private var model
    let device: DevicesModel.Device

    var body: some View {
        let states = model.devices.files(of: device).map { model.devices.status(of: $0, on: device) }
        let onCard = states.count { $0 == .onDevice }
        let toCopy = states.count { $0 == .toCopy }
        let downloading = states.count { $0 == .toDownload }
        let plugged = model.devices.mounted[device.id] != nil
        HStack(spacing: 14) {
            Image(systemName: plugged ? "sdcard.fill" : "sdcard").font(.title2).foregroundStyle(plugged ? .teal : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("On your \(device.name): \(String(localized: "\(onCard) games")) · \(toCopy) to copy").font(.headline)
                Group {
                    if let progress = model.devices.progress {
                        Text(progress)
                    } else if downloading > 0 {
                        Text("\(downloading) downloading.")
                    } else if !plugged && toCopy > 0 {
                        Text("Plug in its SD card: Relic copies the waiting games by itself.")
                    } else if !plugged {
                        Text("Pick a game and choose “Put on my \(device.name)”.")
                    } else {
                        Text(model.devices.freeSpace(of: device) ?? "")
                    }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if plugged && toCopy > 0 && model.devices.progress == nil {
                Button("Copy now") { Task { await model.devices.copyPending(device) } }
            }
            if plugged { Button("Eject") { model.devices.eject(device) } }
        }
        .padding(14)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
    }
}
