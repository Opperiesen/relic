import MinervaKit
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 220, ideal: 240)
        } detail: {
            NavigationStack(path: $model.path) {
                Group {
                    switch model.sidebarSelection {
                    case AppModel.consolesTag: MyConsolesView()
                    case AppModel.downloadsTag: DownloadsView()
                    default:
                        if let platform = model.selectedPlatform { ConsoleView(platform: platform) } else { HomeView() }
                    }
                }
                .navigationDestination(for: GameRef.self) { ref in
                    if let game = model.game(ref), let platform = model.platform(ref.platform) {
                        GameView(game: game, platform: platform)
                    }
                }
            }
            .overlay(alignment: .bottom) { StatusBar() }
        }
        .task { await model.start() }
    }
}

/// What Relic is doing right now, or what went wrong, floating at the bottom.
private struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let text = model.error ?? model.status ?? model.devices.progress {
            HStack(spacing: 8) {
                if model.error == nil { ProgressView().controlSize(.small) }
                else { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                Text(text).lineLimit(1)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect()
            .padding(12)
        }
    }
}
