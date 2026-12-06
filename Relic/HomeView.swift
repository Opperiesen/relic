import MinervaKit
import SwiftUI

/// Search first: a big field, then what went on the user's console lately and each console's must-play games.
/// While typing, results from every console replace the page.
struct HomeView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(spacing: 10) {
                    Text("What do you want to play?").font(.title.bold())
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("A title, even misspelled: “pokemon emeraude”", text: $model.searchText)
                            .textFieldStyle(.plain)
                            .font(.title3)
                            .focused($focused)
                            .onChange(of: model.searchText) { model.searchChanged() }
                        if !model.searchText.isEmpty {
                            Button("Clear", systemImage: "xmark.circle.fill") { model.searchText = "" }
                                .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 50)
                    .glassEffect(in: .rect(cornerRadius: 14))
                }
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)

                if model.searchText.trimmingCharacters(in: .whitespaces).count >= 2 {
                    SearchResults()
                } else {
                    if model.devices.devices.isEmpty { FirstLaunchBanner() }
                    if !model.recentlyAdded.isEmpty {
                        Shelf(title: "Recently added", subtitle: model.devices.myDevice.map { String(localized: "to your \($0.name)") },
                              games: model.recentlyAdded)
                    }
                    ForEach(model.sidebarPlatforms) { platform in
                        let games = model.essentials(of: platform)
                        if !games.isEmpty {
                            Shelf(title: "Must-plays", subtitle: platform.name, games: games) {
                                model.sidebarSelection = AppModel.platformPrefix + platform.id
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 36)
            .padding(.vertical, 28)
        }
        .navigationTitle("Search")
        .onAppear { focused = true }
    }
}

/// "Branche la carte SD de ta console": shown until Relic knows a console.
private struct FirstLaunchBanner: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "sdcard").font(.title).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("Plug in your console’s SD card").font(.headline)
                Text("Relic recognises it and puts each game where your console looks for it.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Pick my console") { model.sidebarSelection = AppModel.consolesTag }
        }
        .padding(16)
        .background(.tint.opacity(0.08), in: .rect(cornerRadius: 14))
    }
}

/// A titled row of game tiles.
struct Shelf: View {
    let title: LocalizedStringKey
    var subtitle: String?
    let games: [GameRef]
    var seeAll: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(title).font(.title2.bold())
                if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
                Spacer()
                if let seeAll { Button("See All", action: seeAll).buttonStyle(.link) }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 180), spacing: 20)], alignment: .leading, spacing: 20) {
                ForEach(games, id: \.self) { GameTile(ref: $0) }
            }
        }
    }
}

private struct SearchResults: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let results = model.searchResults
        VStack(alignment: .leading, spacing: 24) {
            if let best = results.first, let game = model.game(best), let platform = model.platform(best.platform) {
                BestResult(ref: best, game: game, platform: platform)
            }
            if results.count > 1 {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Other games").font(.title2.bold())
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 180), spacing: 20)], alignment: .leading, spacing: 20) {
                        ForEach(results.dropFirst().prefix(60), id: \.self) { GameTile(ref: $0, showPlatform: true) }
                    }
                }
            }
            if results.isEmpty && !model.searching {
                ContentUnavailableView.search(text: model.searchText)
            }
        }
    }
}

private struct BestResult: View {
    @Environment(AppModel.self) private var model
    let ref: GameRef
    let game: Game
    let platform: Platform

    var body: some View {
        HStack(spacing: 28) {
            CoverView(game: game, platform: platform).frame(width: 180)
            VStack(alignment: .leading, spacing: 10) {
                Text("Top result").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(game.title).font(.largeTitle.bold())
                Text(([platform.name] + [model.info(for: ref)?.year, model.info(for: ref)?.genre].compactMap(\.self))
                    .joined(separator: " · ")).foregroundStyle(.secondary)
                HStack {
                    MainButton(game: game, release: game.best, platform: platform)
                    NavigationLink("See the game", value: ref).controlSize(.extraLarge)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(22)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 18))
    }
}

/// A game's box art, title and where it stands; opens its sheet.
struct GameTile: View {
    @Environment(AppModel.self) private var model
    let ref: GameRef
    var showPlatform = false

    var body: some View {
        if let game = model.game(ref), let platform = model.platform(ref.platform) {
            NavigationLink(value: ref) {
                VStack(alignment: .leading, spacing: 6) {
                    CoverView(game: game, platform: platform)
                    Text(game.title).font(.callout.weight(.semibold)).lineLimit(2)
                    GameStatus(game: game, fallback: showPlatform ? platform.name : nil)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        }
    }
}

/// "Sur ta Miyoo", "À copier", "Téléchargement…", "Sur ton Mac", or the fallback text.
struct GameStatus: View {
    @Environment(AppModel.self) private var model
    let game: Game
    var fallback: String?

    var body: some View {
        Group {
            if let device = model.devices.myDevice {
                switch model.consoleState(game.best, on: device) {
                case .onConsole: Text("On your \(device.name)").foregroundStyle(.teal)
                case .toCopy: Text("To copy").foregroundStyle(.orange)
                case .downloading: Text("Downloading…").foregroundStyle(.tint)
                case .notAdded, .blocked: fallbackText
                }
            } else if model.owns(game.best) {
                Text("On your Mac").foregroundStyle(.teal)
            } else {
                fallbackText
            }
        }
        .font(.caption)
    }

    @ViewBuilder private var fallbackText: some View {
        if let fallback { Text(fallback).foregroundStyle(.secondary) }
    }
}
