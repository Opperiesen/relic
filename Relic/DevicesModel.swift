import AppKit
import DeviceKit
import Foundation
import MinervaKit
import Observation
import UserNotifications

/// Handhelds, flash carts and SD cards: one list of games per device, copied add-only when it's plugged in.
@MainActor @Observable
final class DevicesModel {
    struct Device: Codable, Identifiable, Equatable {
        /// Volume UUID.
        let id: String
        var name: String
        var profileId: String
        /// Catalog file paths the user wants on this device.
        var games: [String] = []
        var autoCopy = true
    }

    enum ItemStatus: Equatable {
        case onDevice, toCopy, toDownload, blocked(String)
    }

    private let library: LibraryModel
    private let transfers: TransferManager
    private let store: CatalogStore

    private(set) var devices: [Device] = (try? JSONDecoder().decode([Device].self,
        from: UserDefaults.standard.data(forKey: "devices") ?? Data())) ?? [] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(devices), forKey: "devices") }
    }
    private(set) var mounted: [String: URL] = [:]
    private(set) var manifests: [String: DeviceManifest] = [:]
    private(set) var progress: String?
    private(set) var errors: [String: String] = [:]

    init(library: LibraryModel, transfers: TransferManager, store: CatalogStore) {
        self.library = library
        self.transfers = transfers
        self.store = store
    }

    func start() {
        let keys: [URLResourceKey] = [.volumeUUIDStringKey]
        for url in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [] {
            handleMount(url, announce: false)
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated { self.handleMount(url, announce: true) }
        }
        center.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { note in
            guard let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL else { return }
            MainActor.assumeIsolated {
                if let id = self.mounted.first(where: { $0.value.path == url.path })?.key { self.mounted[id] = nil }
            }
        }
    }

    func profile(of device: Device) -> DeviceProfile? {
        DeviceProfile.builtIn.first { $0.id == device.profileId }
    }

    func files(of device: Device) -> [CatalogFile] {
        device.games.compactMap { try? store.file(at: $0) }
    }

    func status(of file: CatalogFile, on device: Device) -> ItemStatus {
        if manifests[device.id]?.entries[file.path] != nil { return .onDevice }
        if let profile = profile(of: device), let blocker = DeviceCopier.blocker(for: file, profile: profile) {
            return .blocked(blocker.description)
        }
        if case .owned = library.status[file.path] { return .toCopy }
        return .toDownload
    }

    func destination(of file: CatalogFile, on device: Device) -> String {
        guard let system = profile(of: device)?.systems[file.folder] else { return "" }
        return system.folder.isEmpty ? "/" : system.folder + "/"
    }

    func freeSpace(of device: Device) -> String? {
        guard let url = mounted[device.id],
              let free = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        else { return nil }
        return String(localized: "\(Int64(free).formatted(.byteCount(style: .file))) free")
    }

    // MARK: Actions

    /// Adds games to a device's list; downloads those not in the collection yet.
    func add(_ files: [CatalogFile], to device: Device) async {
        guard let i = devices.firstIndex(of: device) else { return }
        for file in files where !devices[i].games.contains(file.path) {
            devices[i].games.append(file.path)
        }
        for folder in Set(files.map(\.folder)) where !library.systems.contains(where: { $0.path == folder }) {
            await library.scan(folder)
        }
        for file in files where status(of: file, on: devices[i]) == .toDownload {
            try? await transfers.download(file)
        }
        if mounted[device.id] != nil { await copyPending(devices[i]) }
    }

    /// Explicit removal: deletes what Relic copied for that game and forgets it.
    func remove(_ file: CatalogFile, from device: Device) {
        guard let i = devices.firstIndex(of: device) else { return }
        devices[i].games.removeAll { $0 == file.path }
        guard let volume = mounted[device.id], var manifest = manifests[device.id] else { return }
        DeviceCopier.remove(file.path, from: volume, manifest: &manifest)
        try? manifest.save(to: volume)
        manifests[device.id] = manifest
    }

    func copyPending(_ device: Device) async {
        guard let volume = mounted[device.id], let profile = profile(of: device) else { return }
        let pending = files(of: device).filter { status(of: $0, on: device) == .toCopy }
        var manifest = manifests[device.id] ?? DeviceManifest()
        for (n, file) in pending.enumerated() {
            guard case .owned(let source) = library.status[file.path] else { continue }
            progress = String(localized: "Copying to \(device.name) · \(n + 1)/\(pending.count) · \(file.name)")
            let result = await Task.detached { [manifest] in
                var m = manifest
                do {
                    try DeviceCopier.copy(file, from: source, to: volume, profile: profile, manifest: &m)
                    return Result<DeviceManifest, Error>.success(m)
                } catch { return .failure(error) }
            }.value
            switch result {
            case .success(let m):
                manifest = m
                errors[file.path] = nil
                try? manifest.save(to: volume)
                manifests[device.id] = manifest
            case .failure(let error):
                errors[file.path] = String(describing: error)
            }
        }
        progress = nil
    }

    func eject(_ device: Device) {
        guard let url = mounted[device.id] else { return }
        try? NSWorkspace.shared.unmountAndEjectDevice(at: url)
    }

    func setProfile(_ id: String, for device: Device) {
        guard let i = devices.firstIndex(of: device) else { return }
        devices[i].profileId = id
    }

    func forget(_ device: Device) {
        devices.removeAll { $0.id == device.id }
    }

    // MARK: Mounts

    private func handleMount(_ url: URL, announce: Bool) {
        guard let uuid = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString else { return }
        if !devices.contains(where: { $0.id == uuid }) {
            guard let profile = DeviceProfile.detect(volume: url) else { return }
            devices.append(Device(id: uuid, name: url.lastPathComponent, profileId: profile.id))
        }
        mounted[uuid] = url
        manifests[uuid] = DeviceManifest.load(from: url)
        guard let device = devices.first(where: { $0.id == uuid }) else { return }
        let pending = files(of: device).count { status(of: $0, on: device) == .toCopy }
        if announce {
            let content = UNMutableNotificationContent()
            content.title = String(localized: "\(device.name) detected")
            content.body = pending > 0 ? String(localized: "\(pending) games to copy") : (profile(of: device)?.name ?? "")
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: uuid, content: content, trigger: nil))
        }
        if device.autoCopy, pending > 0 { Task { await copyPending(device) } }
    }
}
