import MinervaKit
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model
    /// Shows Minerva's raw collections (TOSEC, MAME…) and pinned folders, for collectors.
    @AppStorage("advancedMode") private var advanced = false

    var body: some View {
        @Bindable var model = model
        List(selection: $model.sidebarSelection) {
            Section("Library") {
                Label("My Collection", systemImage: "books.vertical")
                    .badge(model.library.systems.reduce(0) { $0 + $1.owned })
                    .tag(AppModel.collectionTag)
                Label("Transfers", systemImage: "arrow.down.circle")
                    .badge(model.transfers.activeCount)
                    .tag(AppModel.transfersTag)
            }
            if !model.devices.devices.isEmpty {
                Section("Devices") {
                    ForEach(model.devices.devices) { device in
                        Label {
                            Text(device.name)
                        } icon: {
                            Image(systemName: model.devices.mounted[device.id] == nil ? "sdcard" : "sdcard.fill")
                                .foregroundStyle(model.devices.mounted[device.id] == nil ? Color.secondary : Color.teal)
                        }
                        .badge(model.devices.files(of: device).count { model.devices.status(of: $0, on: device) == .toCopy })
                        .tag(AppModel.devicePrefix + device.id)
                    }
                }
            }
            ForEach(Platform.makers, id: \.self) { maker in
                Section(maker == "Arcade" ? String(localized: "Arcade") : maker) {
                    ForEach(Platform.all.filter { $0.maker == maker }) { platform in
                        Label(platform.name, systemImage: platform.isArcade ? "arcade.stick" : "gamecontroller")
                            .tag(AppModel.platformPrefix + platform.id)
                    }
                }
            }
            if advanced && !model.pinned.isEmpty {
                Section("Pinned") {
                    ForEach(model.pinned, id: \.self) { path in
                        Label(path.split(separator: "/").last.map(String.init) ?? path, systemImage: "pin")
                            .tag(path)
                            .contextMenu { Button("Unpin") { model.togglePin(path) } }
                    }
                }
            }
            if advanced {
                Section("Minerva") {
                    ForEach(model.collections, id: \.path) { folder in
                        HStack {
                            Label(folder.name, systemImage: "square.stack.3d.up")
                            Spacer()
                            Text(folder.displaySize).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(folder.path)
                    }
                }
            }
        }
    }
}
