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
            if model.owns(game.best) {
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
                        Text([platform.name, game.best.size?.formatted(.byteCount(style: .file))].compactMap(\.self)
                            .joined(separator: " · "))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 12) {
                        if model.owns(game.best) {
                            Label("In my collection", systemImage: "checkmark.circle.fill").foregroundStyle(.teal)
                        } else {
                            Button("Download") { Task { await model.download(game.best.files) } }
                                .buttonStyle(.borderedProminent).controlSize(.extraLarge)
                        }
                        AddToDeviceMenu(files: game.best.files)
                    }

                    if let bios = game.bios {
                        Label("This game also needs the \(bios).zip BIOS file.", systemImage: "info.circle")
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
                                    Button("Download") { Task { await model.download(release.files) } }
                                        .disabled(model.owns(release))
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

    /// "France · French" or "USA, Europe · English".
    private func describe(_ release: Release) -> String {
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
