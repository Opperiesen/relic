import DeviceKit
import MinervaKit
import SwiftUI

struct DeviceView: View {
    @Environment(AppModel.self) private var model
    let device: DevicesModel.Device

    var body: some View {
        let devices = model.devices
        let files = devices.files(of: device)
        let volume = devices.mounted[device.id]
        let toCopy = files.count { devices.status(of: $0, on: device) == .toCopy }
        Table(files) {
            TableColumn("Game") { Text($0.name).lineLimit(1) }
            TableColumn("System") { Text($0.folder.split(separator: "/").last.map(String.init) ?? "").foregroundStyle(.secondary) }
                .width(min: 100, ideal: 180)
            TableColumn("Destination") { Text(devices.destination(of: $0, on: device)).font(.caption.monospaced()).foregroundStyle(.secondary) }
                .width(min: 90, ideal: 150)
            TableColumn("Status") { file in ItemStatusLabel(status: devices.status(of: file, on: device), error: devices.errors[file.path]) }
                .width(min: 110, ideal: 160)
        }
        .contextMenu(forSelectionType: CatalogFile.ID.self) { ids in
            let selected = files.filter { ids.contains($0.id) }
            Button(volume == nil ? String(localized: "Remove from List") : String(localized: "Remove from Device…"), role: .destructive) {
                for file in selected { devices.remove(file, from: device) }
            }
        }
        .overlay {
            if files.isEmpty {
                ContentUnavailableView("No games for \(device.name) yet", systemImage: "sdcard",
                                       description: Text("Right-click games in the browser and choose Add to Device."))
            }
        }
        .safeAreaInset(edge: .top) { header(volume: volume) }
        .overlay(alignment: .bottom) {
            if let progress = devices.progress {
                Label(progress, systemImage: "arrow.right.doc.on.clipboard").lineLimit(1)
                    .padding(.horizontal, 14).padding(.vertical, 8).glassEffect().padding(12)
            }
        }
        .navigationTitle(device.name)
        .navigationSubtitle([devices.profile(of: device)?.name, volume == nil ? String(localized: "not connected") : devices.freeSpace(of: device)]
            .compactMap(\.self).joined(separator: " · "))
        .toolbar {
            ToolbarItem {
                Button("Copy \(toCopy)", systemImage: "arrow.right.doc.on.clipboard") {
                    Task { await devices.copyPending(device) }
                }
                .disabled(volume == nil || toCopy == 0 || devices.progress != nil)
            }
            ToolbarItem {
                Button("Eject", systemImage: "eject") { devices.eject(device) }.disabled(volume == nil)
            }
        }
    }

    private func header(volume: URL?) -> some View {
        let devices = model.devices
        return HStack(spacing: 12) {
            Picker("Profile", selection: Binding(get: { device.profileId }, set: { devices.setProfile($0, for: device) })) {
                ForEach(DeviceProfile.builtIn) { Text("\($0.name) — \($0.devices)").tag($0.id) }
            }
            .frame(maxWidth: 380)
            if devices.profile(of: device)?.verified == false {
                Label("Layout not checked on real hardware yet", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Text(volume?.path ?? String(localized: "Plug it in to copy")).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

private struct ItemStatusLabel: View {
    let status: DevicesModel.ItemStatus
    let error: String?

    var body: some View {
        if let error {
            Text(error).foregroundStyle(.red).lineLimit(1).help(error)
        } else {
            switch status {
            case .onDevice: Text("On device").foregroundStyle(.teal)
            case .toCopy: Text("To copy").foregroundStyle(.blue)
            case .toDownload: Text("Downloading first").foregroundStyle(.orange)
            case .blocked(let reason): Text(reason).foregroundStyle(.orange).lineLimit(1).help(reason)
            }
        }
    }
}

extension CatalogFile: @retroactive Identifiable {
    public var id: String { path }
}
