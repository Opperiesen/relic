import DeviceKit
import MinervaKit
import SwiftUI

/// The user's consoles, one tab each: is its card plugged in, what's on it, what waits to be copied.
struct MyConsolesView: View {
    @Environment(AppModel.self) private var model
    @State private var selected: String?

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
                        ConsoleGames(device: device)
                    }
                    .padding(28)
                    .frame(maxWidth: 900, alignment: .leading)
                }
            }
        }
        .navigationTitle("My Consoles")
    }
}

/// No console yet: plug in its card, or say which one it is so games can wait for it.
private struct NoConsole: View {
    @Environment(AppModel.self) private var model
    @State private var profile = DeviceProfile.builtIn.first?.id ?? ""

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "sdcard").font(.system(size: 44)).foregroundStyle(.tint)
            Text("Plug in your console’s SD card").font(.title2.bold())
            Text("Relic recognises the system on the card (Onion, MinUI, Knulli…) and puts each game where it looks for it.")
                .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 460)
            Divider().frame(maxWidth: 300)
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
    }
}

private struct ConsoleCard: View {
    @Environment(AppModel.self) private var model
    let device: DevicesModel.Device

    var body: some View {
        let devices = model.devices
        let states = devices.files(of: device).map { devices.status(of: $0, on: device) }
        let toCopy = states.count { $0 == .toCopy }
        let plugged = devices.mounted[device.id] != nil
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(plugged ? "SD CARD PLUGGED IN" as LocalizedStringKey
                         : devices.isPending(device) ? "WAITING FOR ITS SD CARD" : "NOT PLUGGED IN")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(plugged ? .teal : .secondary)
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
                    Button("Eject") { devices.eject(device) }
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
