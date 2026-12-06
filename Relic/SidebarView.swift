import MinervaKit
import SwiftUI

/// Search, my consoles, downloads; then the consoles the user plays, the others folded away.
struct SidebarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @State private var showAll = false

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebarSelection) {
            Section {
                Label("Search", systemImage: "magnifyingglass").tag(AppModel.searchTag)
                Label("My Consoles", systemImage: "sdcard")
                    .badge(Text(consoleBadge).foregroundStyle(.secondary))
                    .tag(AppModel.consolesTag)
                Label("Downloads", systemImage: "arrow.down.circle")
                    .badge(model.transfers.activeCount)
                    .tag(AppModel.downloadsTag)
            }
            Section("Consoles") {
                ForEach(model.sidebarPlatforms) { row($0) }
                DisclosureGroup("All Consoles", isExpanded: $showAll) {
                    ForEach(model.otherPlatforms) { row($0) }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { openSettings() } label: {
                Label("Settings", systemImage: "gearshape").frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func row(_ platform: Platform) -> some View {
        Label(platform.name, systemImage: platform.isArcade ? "arcade.stick" : "gamecontroller")
            .tag(AppModel.platformPrefix + platform.id)
    }

    /// The plugged-in console's name, "None" when Relic knows no console.
    private var consoleBadge: String {
        guard let device = model.devices.myDevice else { return String(localized: "None") }
        return model.devices.mounted[device.id] == nil ? "" : device.name
    }
}
