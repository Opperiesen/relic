import DeviceKit
import MinervaKit
import SwiftUI

/// The user's consoles, one tab each: is its card plugged in, what's on it, what waits to be copied.
struct MyConsolesView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: String?
    @State private var addNetwork = false

    var body: some View {
        let devices = model.devices.devices
        Group {
            if devices.isEmpty {
                NoConsole()
            } else {
                let device = devices.first { $0.id == selected } ?? model.devices.myDevice ?? devices[0]
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if devices.count > 1 {
                            Picker("Console", selection: Binding(get: { device.id }, set: { selected = $0 })) {
                                ForEach(devices) { Text($0.name).tag($0.id) }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .fixedSize()
                        }
                        ConsoleCard(device: device)
                        HStack(alignment: .top, spacing: 28) {
                            ConsoleGames(device: device).frame(maxWidth: .infinity)
                            Saves(device: device).frame(width: 280)
                        }
                    }
                    .padding(28)
                    .frame(maxWidth: 900, alignment: .leading)
                }
            }
        }
        .navigationTitle("My Consoles")
        .toolbar {
            ToolbarItem { Button("Add a Network Console", systemImage: "plus") { addNetwork = true } }
        }
        .sheet(isPresented: $addNetwork) { AddNetworkConsoleSheet() }
    }
}

/// No console yet: plug in its card, or say which one it is so games can wait for it.
private struct NoConsole: View {
    @Environment(AppModel.self) private var model
    @State private var profile = DeviceProfile.builtIn.first?.id ?? ""
    @State private var addNetwork = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "sdcard").font(.system(size: 44)).foregroundStyle(.tint)
            Text("Plug in your console’s SD card").font(.title2.bold())
            Text("Relic recognises the system on the card (Onion, MinUI, Knulli…) and puts each game where it looks for it.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 460)
            Divider().frame(maxWidth: 300)
            Button("Steam Deck, PC or Android? Add it over the network") { addNetwork = true }
                .buttonStyle(.link)
            Text("Card not at hand? Pick your console: games wait for it.").font(.callout).foregroundStyle(.secondary)
            HStack {
                Picker("Console", selection: $profile) {
                    ForEach(DeviceProfile.builtIn) { Text("\($0.devices) (\($0.name))").tag($0.id) }
                }
                .labelsHidden()
                .frame(maxWidth: 340)
                Button("Add") {
                    guard let p = DeviceProfile.builtIn.first(where: { $0.id == profile }) else { return }
                    model.devices.choose(profileId: p.id, name: shortName(p))
                }
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(isPresented: $addNetwork) { AddNetworkConsoleSheet() }
    }
}

private struct ConsoleCard: View {
    @Environment(AppModel.self) private var model
    let device: DevicesModel.Device

    var body: some View {
        let devices = model.devices
        let states = devices.files(of: device).map { devices.status(of: $0, on: device) }
        let toCopy = states.count { $0 == .toCopy }
        let plugged = devices.isConnected(device)
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(device.isNetwork ? (plugged ? "ONLINE" as LocalizedStringKey : "OFFLINE")
                         : plugged ? "SD CARD PLUGGED IN" : devices.isPending(device) ? "WAITING FOR ITS SD CARD" : "NOT PLUGGED IN")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(plugged ? .teal : device.isNetwork ? .orange : .secondary)
                    Text(device.name).font(.largeTitle.bold())
                    Text([devices.profile(of: device)?.name, devices.freeSpace(of: device)].compactMap(\.self).joined(separator: " · "))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Menu("More", systemImage: "ellipsis.circle") {
                    Button("Use this console by default") { UserDefaults.standard.set(device.id, forKey: "myDevice") }
                    Button("Forget this console", role: .destructive) { devices.forget(device) }
                }
                .labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize()
            }
            if let full = devices.cardFull[device.id] {
                Label(full, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.red.opacity(0.1), in: .rect(cornerRadius: 12))
            }
            HStack(spacing: 12) {
                Stat(value: states.count { $0 == .onDevice }, label: "games on it")
                Stat(value: toCopy, label: "to copy", tint: toCopy > 0 ? .orange : nil)
                Stat(value: states.count { $0 == .toDownload }, label: "downloading")
            }
            HStack {
                if plugged {
                    if toCopy > 0 {
                        Button("Copy the \(toCopy) waiting games") { Task { await devices.copyPending(device) } }
                            .buttonStyle(.borderedProminent)
                            .disabled(devices.progress != nil)
                    }
                    if devices.mounted[device.id] != nil { Button("Eject") { devices.eject(device) } }
                } else if device.isNetwork {
                    Text(toCopy > 0 ? "\(toCopy) games wait. Turn it on, on the same Wi-Fi as this Mac: Relic copies them by itself."
                                    : "Turn it on, on the same Wi-Fi as this Mac.").foregroundStyle(.secondary)
                    Button("Try now") { Task { await devices.checkNetwork() } }
                } else if toCopy > 0 {
                    Text("Plug in its SD card: Relic copies the waiting games by itself.").foregroundStyle(.secondary)
                } else {
                    Text("Pick a game and choose “Put on my \(device.name)”.").foregroundStyle(.secondary)
                }
            }
        }
        .padding(24)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 18))
    }
}

/// Copies of the console's saves on the Mac: taken each time its card is plugged in, five kept.
private struct Saves: View {
    @Environment(AppModel.self) private var model
    let device: DevicesModel.Device
    @State private var restoring: SaveBackup.Snapshot?

    var body: some View {
        let devices = model.devices
        let snapshots = devices.saves[device.id] ?? []
        let plugged = devices.isConnected(device) && !device.isNetwork
        VStack(alignment: .leading, spacing: 8) {
            Text("Saves").font(.title3.bold())
            Text("Copied to your Mac each time the card is plugged in. The last 5 are kept.")
                .font(.callout).foregroundStyle(.secondary)
            if snapshots.isEmpty {
                Text("None yet.").foregroundStyle(.secondary)
            }
            ForEach(snapshots) { snapshot in
                HStack {
                    VStack(alignment: .leading) {
                        Text(snapshot.date.formatted(date: .abbreviated, time: .shortened)).font(.callout.weight(.semibold))
                        Text("\(snapshot.files) files").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Restore") { restoring = snapshot }.disabled(!plugged)
                }
                .padding(.vertical, 4)
                Divider()
            }
            if !snapshots.isEmpty {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([devices.saveFolder(of: device)]) }
                    .buttonStyle(.link)
            }
        }
        .task(id: device.id) { devices.loadSaves(device) }
        .confirmationDialog("Put these saves back on the card?", isPresented: Binding(get: { restoring != nil }, set: { if !$0 { restoring = nil } }),
                            presenting: restoring) { snapshot in
            Button("Restore") { Task { await devices.restore(snapshot, on: device) } }
        } message: { _ in
            Text("The saves on the card are replaced. Relic copies them to your Mac first, so you can come back to them.")
        }
    }
}

private struct Stat: View {
    let value: Int
    let label: LocalizedStringKey
    var tint: Color?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(value)").font(.title.bold()).foregroundStyle(tint ?? .primary)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: .rect(cornerRadius: 12))
    }
}

private struct ConsoleGames: View {
    @Environment(AppModel.self) private var model
    let device: DevicesModel.Device

    var body: some View {
        let devices = model.devices
        let files = devices.files(of: device)
        VStack(alignment: .leading, spacing: 8) {
            Text("On the console").font(.title3.bold())
            if files.isEmpty {
                Text("No games yet.").foregroundStyle(.secondary)
            }
            ForEach(files, id: \.path) { file in
                HStack {
                    VStack(alignment: .leading) {
                        Text(GameCatalog.displayTitle(file.tags.title)).font(.callout.weight(.semibold))
                        Text(Platform.platform(forFolder: file.folder)?.name ?? file.folder).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    switch devices.status(of: file, on: device) {
                    case .onDevice: Text("On the card").font(.caption).foregroundStyle(.secondary)
                    case .toCopy: Text("To copy").font(.caption).foregroundStyle(.orange)
                    case .toDownload: Text("Downloading…").font(.caption).foregroundStyle(.tint)
                    case .blocked(let reason): Text(reason).font(.caption).foregroundStyle(.orange).lineLimit(2)
                    }
                    Menu("More", systemImage: "ellipsis") {
                        Button("Remove from \(device.name)", role: .destructive) { devices.remove(file, from: device) }
                    }
                    .labelStyle(.iconOnly).menuStyle(.borderlessButton).fixedSize()
                }
                .padding(.vertical, 6)
                Divider()
            }
            if let error = devices.errors.first(where: { key, _ in files.contains { $0.path == key } })?.value {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            }
        }
    }
}
