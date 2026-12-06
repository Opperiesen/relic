import AppKit
import DeviceKit
import Foundation
import MinervaKit
import NetFS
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
        /// A console reached over the network with SFTP (Steam Deck, Linux, Android).
        var sftp: SFTPTarget?
        /// A Windows shared folder, "smb://host/share", mounted when there's something to copy.
        var smb: String?

        var isNetwork: Bool { sftp != nil || smb != nil }
    }

    /// A console chosen in the assistant before its SD card was ever plugged in.
    static let pendingPrefix = "pending:"

    typealias ItemStatus = GameState

    private let library: LibraryModel
    private let transfers: TransferManager
    private let store: CatalogStore

    private(set) var devices: [Device] = (try? JSONDecoder().decode([Device].self,
        from: UserDefaults.standard.data(forKey: "devices") ?? Data())) ?? [] {
        didSet {
            UserDefaults.standard.set(try? JSONEncoder().encode(devices), forKey: "devices")
            rebuildBoards()
        }
    }
    private(set) var mounted: [String: URL] = [:]
    private(set) var manifests: [String: DeviceManifest] = [:] {
        didSet { rebuildBoards() }
    }
    /// Each console's games and where they stand, rebuilt when a source changes; views only read it.
    private(set) var boards: [String: StatusBoard] = [:]
    /// Catalog files of the consoles' games, read once from the database.
    @ObservationIgnored private var fileCache: [String: CatalogFile] = [:]
    /// Why a console can't take a game of a folder, by profile and folder: asked for games not on any list.
    @ObservationIgnored private var blockerCache: [String: DeviceError?] = [:]
    private(set) var progress: String?
    private(set) var errors: [String: String] = [:]
    /// Why copying to that console stopped because its card is full.
    private(set) var cardFull: [String: String] = [:]
    /// Network consoles that answered last time Relic looked.
    private(set) var online: Set<String> = []
    private var remoteFree: [String: Int64] = [:]
    private let knownHosts = URL.applicationSupportDirectory.appending(path: "Relic/known_hosts")
    /// Copies of each console's saves on the Mac, newest first.
    private(set) var saves: [String: [SaveBackup.Snapshot]] = [:]
    private let savesRoot = URL.applicationSupportDirectory.appending(path: "Relic/Saves")

    init(library: LibraryModel, transfers: TransferManager, store: CatalogStore) {
        self.library = library
        self.transfers = transfers
        self.store = store
        rebuildBoards()
    }

    /// Recomputes every console's board from its list, its card's manifest and what the Mac has.
    func rebuildBoards() {
        var boards: [String: StatusBoard] = [:]
        for device in devices {
            let files = device.games.compactMap { path -> CatalogFile? in
                if let file = fileCache[path] { return file }
                let file = try? store.file(at: path)
                fileCache[path] = file
                return file
            }
            let owned = Set(files.compactMap { if case .owned = library.status[$0.path] { $0.path } else { nil } })
            boards[device.id] = StatusBoard(files: files, onCard: Set(manifests[device.id]?.entries.keys.map { $0 } ?? []),
                                            owned: owned, profile: profile(of: device))
        }
        self.boards = boards
    }

    func board(of device: Device) -> StatusBoard { boards[device.id] ?? .empty }

    /// Plugged in (card or mounted share) or answering on the network.
    func isConnected(_ device: Device) -> Bool { mounted[device.id] != nil || online.contains(device.id) }

    func sftpClient(for device: Device) -> SFTPClient? {
        guard let target = device.sftp else { return nil }
        return SFTPClient(target: target, password: Keychain.password(for: device.id), knownHosts: knownHosts)
    }

    func start() {
        // Network consoles: look for them now and every minute; copy what waits when one comes back.
        Task { [weak self] in
            while let self {
                await self.checkNetwork()
                try? await Task.sleep(for: .seconds(60))
            }
        }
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

    /// The console the app puts games on: the one plugged in last (or picked), else the first known.
    var myDevice: Device? {
        let id = UserDefaults.standard.string(forKey: "myDevice")
        return devices.first { $0.id == id } ?? devices.first
    }

    func isPending(_ device: Device) -> Bool { device.id.hasPrefix(Self.pendingPrefix) }

    /// The assistant's choice: a profile ("onion"…) with a friendly name, or nil for "just on my Mac".
    /// Games added before the card is plugged in wait in a pending device, adopted at the first mount.
    func choose(profileId: String?, name: String) {
        devices.removeAll { isPending($0) && $0.profileId != profileId }
        guard let profileId else {
            UserDefaults.standard.removeObject(forKey: "myDevice")
            return
        }
        let device = devices.first { $0.profileId == profileId } ?? {
            let pending = Device(id: Self.pendingPrefix + profileId, name: name, profileId: profileId)
            devices.append(pending)
            return pending
        }()
        UserDefaults.standard.set(device.id, forKey: "myDevice")
    }

    func profile(of device: Device) -> DeviceProfile? {
        DeviceProfile.builtIn.first { $0.id == device.profileId }
    }

    func files(of device: Device) -> [CatalogFile] { board(of: device).files }

    /// From the board for the console's games; for any other game, only whether the console could take it.
    func status(of file: CatalogFile, on device: Device) -> ItemStatus {
        if let state = boards[device.id]?.state(of: file.path) { return state }
        if let blocker = blocker(for: file, on: device) { return .blocked(blocker.description) }
        if case .owned = library.status[file.path] { return .toCopy }
        return .toDownload
    }

    func blocker(for file: CatalogFile, on device: Device) -> DeviceError? {
        guard let profile = profile(of: device) else { return nil }
        let key = profile.id + "|" + file.folder
        if let cached = blockerCache[key] { return cached }
        let blocker = DeviceCopier.blocker(for: file, profile: profile)
        blockerCache[key] = blocker
        return blocker
    }

    func destination(of file: CatalogFile, on device: Device) -> String {
        guard let profile = profile(of: device), let system = DeviceCopier.system(for: file, in: profile) else { return "" }
        return system.folder.isEmpty ? "/" : system.folder + "/"
    }

    func freeSpace(of device: Device) -> String? {
        if device.sftp != nil {
            return remoteFree[device.id].map { String(localized: "\($0.formatted(.byteCount(style: .file))) free") }
        }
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
        if let sftp = sftpClient(for: device), online.contains(device.id), var manifest = manifests[device.id] {
            let paths = (manifest.entries[file.path] ?? []).filter { !$0.hasSuffix(".m3u") }
            manifest.entries[file.path] = nil
            manifests[device.id] = manifest
            Task.detached {
                try? sftp.remove(paths)
                if let data = try? JSONEncoder().encode(manifest) { try? sftp.write(data, to: ".relic/manifest.json") }
            }
            return
        }
        guard let volume = mounted[device.id], var manifest = manifests[device.id] else { return }
        DeviceCopier.remove(file.path, from: volume, manifest: &manifest)
        try? manifest.save(to: volume)
        manifests[device.id] = manifest
    }

    /// After a download finishes: copies what became ready to every plugged-in device.
    func copyPendingToMounted() async {
        for device in devices where mounted[device.id] != nil && device.autoCopy { await copyPending(device) }
    }

    func copyPending(_ device: Device) async {
        if device.sftp != nil { return await copyPendingOverNetwork(device) }
        guard let volume = mounted[device.id], let profile = profile(of: device) else { return }
        let pending = files(of: device).filter { status(of: $0, on: device) == .toCopy }
        var manifest = manifests[device.id] ?? DeviceManifest()
        cardFull[device.id] = nil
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
                // ponytail: deleting stops sharing that file; only done when the user asked for it in Settings.
                if UserDefaults.standard.bool(forKey: "freeSpaceAfterCopy") { try? FileManager.default.removeItem(at: source) }
            case .failure(let error as DeviceError):
                if case .cardFull(let needed, let free) = error {
                    // Everything after this one would fail too: stop and say how much room is missing.
                    let missing = (needed - free).formatted(.byteCount(style: .file))
                    cardFull[device.id] = String(localized: "The card is full: \(missing) missing to copy \(GameCatalog.displayTitle(file.tags.title)). Remove games from the card, or use a bigger one: Relic copies everything again.")
                    progress = nil
                    return
                }
                errors[file.path] = error.description
            case .failure(let error):
                errors[file.path] = String(describing: error)
            }
        }
        progress = nil
    }

    // MARK: Saves

    func saveFolder(of device: Device) -> URL { savesRoot.appending(path: device.id) }

    /// Reads the copies already on the Mac (also when the card isn't plugged in).
    func loadSaves(_ device: Device) {
        saves[device.id] = SaveBackup.snapshots(in: saveFolder(of: device))
    }

    /// Copies the console's saves to the Mac if they changed (five copies kept).
    func backUpSaves(_ device: Device) async {
        let root = saveFolder(of: device)
        if let sftp = sftpClient(for: device), let profile = profile(of: device), let folders = profile.saves {
            // Brought to the Mac first, then copied like a card's.
            await Task.detached {
                let temp = FileManager.default.temporaryDirectory.appending(path: "relic-saves-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: temp) }
                try? sftp.download(folders, into: temp)
                _ = try? SaveBackup.snapshot(volume: temp, profile: profile, into: root)
            }.value
            saves[device.id] = SaveBackup.snapshots(in: root)
            return
        }
        guard let volume = mounted[device.id], let profile = profile(of: device) else { return }
        await Task.detached { _ = try? SaveBackup.snapshot(volume: volume, profile: profile, into: root) }.value
        saves[device.id] = SaveBackup.snapshots(in: root)
    }

    /// Puts an older copy back on the card; what's on the card now is backed up first.
    func restore(_ snapshot: SaveBackup.Snapshot, on device: Device) async {
        guard let volume = mounted[device.id] else { return }
        await backUpSaves(device)
        do {
            try await Task.detached { try SaveBackup.restore(snapshot, to: volume) }.value
        } catch {
            errors[snapshot.url.path] = error.localizedDescription
        }
    }

    // MARK: Network

    /// Asks each network console whether it's there. One that just came back gets its manifest read,
    /// its saves copied and its waiting games sent. A share is mounted only when games wait for it.
    func checkNetwork() async {
        for device in devices where device.isNetwork {
            if let sftp = sftpClient(for: device) {
                let answered = await Task.detached { sftp.check() }.value
                let wasOnline = online.contains(device.id)
                if !answered { online.remove(device.id); continue }
                online.insert(device.id)
                guard !wasOnline else { continue }
                let manifest = await Task.detached { () -> DeviceManifest in
                    sftp.read(".relic/manifest.json").flatMap { try? JSONDecoder().decode(DeviceManifest.self, from: $0) } ?? DeviceManifest()
                }.value
                manifests[device.id] = manifest
                remoteFree[device.id] = await Task.detached { sftp.freeSpace() }.value
                await backUpSaves(device)
                if device.autoCopy { await copyPending(device) }
            } else if let smb = device.smb, mounted[device.id] == nil, device.autoCopy,
                      files(of: device).contains(where: { status(of: $0, on: device) == .toCopy }) {
                _ = await Self.mount(smb, password: Keychain.password(for: device.id))
            }
        }
    }

    /// Network copy: each game is laid out in a folder on the Mac exactly as on the console, then sent.
    private func copyPendingOverNetwork(_ device: Device) async {
        guard let sftp = sftpClient(for: device), let profile = profile(of: device), online.contains(device.id) else { return }
        let pending = files(of: device).filter { status(of: $0, on: device) == .toCopy }
        var manifest = manifests[device.id] ?? DeviceManifest()
        var free = remoteFree[device.id]
        cardFull[device.id] = nil
        copying: for (n, file) in pending.enumerated() {
            guard case .owned(let source) = library.status[file.path] else { continue }
            progress = String(localized: "Copying to \(device.name) · \(n + 1)/\(pending.count) · \(file.name)")
            let needed = DeviceCopier.spaceNeeded(for: source, transform: DeviceCopier.system(for: file, in: profile)?.transform ?? .copy)
            if let room = free, needed > room {
                let missing = (needed - room).formatted(.byteCount(style: .file))
                cardFull[device.id] = String(localized: "The card is full: \(missing) missing to copy \(GameCatalog.displayTitle(file.tags.title)). Remove games from the card, or use a bigger one: Relic copies everything again.")
                break
            }
            let result = await Task.detached { [manifest] () -> Result<DeviceManifest, Error> in
                let staging = FileManager.default.temporaryDirectory.appending(path: "relic-stage-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: staging) }
                var m = manifest
                do {
                    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
                    try DeviceCopier.copy(file, from: source, to: staging, profile: profile, manifest: &m)
                    try sftp.upload(staging)
                    try sftp.write(try JSONEncoder().encode(m), to: ".relic/manifest.json")
                    return .success(m)
                } catch { return .failure(error) }
            }.value
            switch result {
            case .success(let m):
                manifest = m
                manifests[device.id] = m
                errors[file.path] = nil
                free = free.map { $0 - needed }
            case .failure(let error):
                errors[file.path] = error is SFTPError || error is DeviceError ? String(describing: error) : error.localizedDescription
                if case SFTPError.unreachable = error { online.remove(device.id); break copying }
            }
        }
        remoteFree[device.id] = free
        progress = nil
    }

    /// Finds the console's games folder over SFTP and remembers the console (password in the keychain).
    func addNetwork(host: String, user: String, password: String, port: Int = 22) async throws -> Device {
        let probe = SFTPClient(target: SFTPTarget(host: host, user: user, port: port), password: password, knownHosts: knownHosts)
        let found = try await Task.detached { () -> (DeviceProfile, String)? in
            let home = try probe.home()
            return try DeviceProfile.detect(over: probe, roots: DeviceProfile.candidateRoots(home: home)).map { ($0.profile, $0.root) }
        }.value
        guard let (profile, root) = found else { throw NetworkConsoleError.noGamesFolder }
        let target = SFTPTarget(host: host, user: user, port: port, root: root)
        let device = Device(id: target.id, name: host.replacingOccurrences(of: ".local", with: ""), profileId: profile.id, sftp: target)
        Keychain.set(password, for: device.id)
        devices.removeAll { $0.id == device.id }
        devices.append(device)
        UserDefaults.standard.set(device.id, forKey: "myDevice")
        await checkNetwork()
        return device
    }

    /// Mounts a Windows shared folder; the mounted volume then shows up like a card and is recognised.
    func addShare(host: String, share: String, user: String, password: String) async throws -> Device {
        let url = "smb://\(host)/\(share)"
        guard let volume = await Self.mount(url, user: user, password: password) else { throw NetworkConsoleError.mountFailed }
        guard let profile = DeviceProfile.detect(volume: volume) else { throw NetworkConsoleError.noGamesFolder }
        let id = "smb://\(host.lowercased())/\(share.lowercased())"
        let device = Device(id: id, name: host, profileId: profile.id, smb: url)
        Keychain.set(password, for: id)
        devices.removeAll { $0.id == id }
        devices.append(device)
        mounted[id] = volume
        manifests[id] = DeviceManifest.load(from: volume)
        UserDefaults.standard.set(id, forKey: "myDevice")
        return device
    }

    /// Mounts an SMB URL without any system dialog; returns the mount point.
    static func mount(_ url: String, user: String? = nil, password: String?) async -> URL? {
        await Task.detached { () -> URL? in
            guard let shareURL = URL(string: url) else { return nil }
            let open = NSMutableDictionary()
            open[kNAUIOptionKey] = kNAUIOptionNoUI
            var points: Unmanaged<CFArray>?
            let status = NetFSMountURLSync(shareURL as CFURL, nil, user as CFString?, password as CFString?, open, nil, &points)
            guard status == 0, let first = (points?.takeRetainedValue() as? [String])?.first else { return nil }
            return URL(filePath: first)
        }.value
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
        if device.isNetwork { Keychain.remove(device.id) }
        online.remove(device.id)
    }

    // MARK: Mounts

    private func handleMount(_ url: URL, announce: Bool) {
        // A Windows share Relic knows: its id is its smb:// address, not a volume UUID.
        if let remount = try? url.resourceValues(forKeys: [.volumeURLForRemountingKey]).volumeURLForRemounting,
           let host = remount.host(), let device = devices.first(where: { $0.smb != nil
               && $0.id == "smb://\(host.lowercased())/\(remount.lastPathComponent.lowercased())" }) {
            mounted[device.id] = url
            manifests[device.id] = DeviceManifest.load(from: url)
            if device.autoCopy { Task { await copyPending(device) } }
            return
        }
        guard let uuid = try? url.resourceValues(forKeys: [.volumeUUIDStringKey]).volumeUUIDString else { return }
        if !devices.contains(where: { $0.id == uuid }) {
            guard let profile = DeviceProfile.detect(volume: url) else { return }
            if let i = devices.firstIndex(where: { isPending($0) && $0.profileId == profile.id }) {
                // The card of the console chosen in the assistant: it takes over the games waiting for it.
                let wasMine = myDevice?.id == devices[i].id
                devices[i] = Device(id: uuid, name: devices[i].name, profileId: profile.id, games: devices[i].games)
                if wasMine { UserDefaults.standard.set(uuid, forKey: "myDevice") }
            } else {
                // The console's name ("Miyoo Mini"), not the card's ("NO NAME").
                devices.append(Device(id: uuid, name: shortName(profile), profileId: profile.id))
            }
        }
        mounted[uuid] = url
        manifests[uuid] = DeviceManifest.load(from: url)
        cardFull[uuid] = nil
        // "Put on my…" aims at the console plugged in last.
        UserDefaults.standard.set(uuid, forKey: "myDevice")
        guard let device = devices.first(where: { $0.id == uuid }) else { return }
        Task { await backUpSaves(device) }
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

enum NetworkConsoleError: LocalizedError {
    case noGamesFolder, mountFailed

    var errorDescription: String? {
        switch self {
        case .noGamesFolder: String(localized: "Relic found no games folder there (EmuDeck, RetroDECK, ES-DE, Batocera…).")
        case .mountFailed: String(localized: "Couldn’t open that shared folder: check its name, the user and the password.")
        }
    }
}
