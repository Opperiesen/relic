import AppKit
import Foundation
import IOKit.pwr_mgt
import MinervaKit
import Network
import Observation
import TorrentEngine
import UserNotifications

struct Transfer: Codable, Identifiable, Equatable {
    enum State: String, Codable { case queued, downloading, paused, seeding, done, failed }

    var id: Int { romId }
    let romId: Int
    let name: String
    let system: String
    let torrentFile: String
    let fileIndex: Int
    let destination: String
    var size: Int64
    var state: State
    var torrentId: String?
    var done: Int64 = 0
    var message: String?

    var partPath: String { destination + ".part" }
    var fraction: Double { size > 0 ? Double(done) / Double(size) : 0 }
}

/// The download queue: at most `maxActive` files at a time, then seeding until the torrent's
/// upload reaches `ratioGoal` × what it downloaded. Survives restarts (transfers.json + resume data).
@MainActor @Observable
final class TransferManager {
    static weak var current: TransferManager?

    private let session: TorrentSession
    private let indexer: CatalogIndexer
    private let listFile: URL

    /// Called when files finish downloading (the app copies them to plugged-in devices).
    var onFinish: (() -> Void)?

    private(set) var transfers: [Transfer] = [] {
        didSet { save() }
    }
    private(set) var downloadRate = 0
    private(set) var uploadRate = 0
    private(set) var globalRatio: Double = 0
    private(set) var interfaces: [String] = []
    private(set) var killSwitchEngaged = false

    var maxActive: Int { max(1, UserDefaults.standard.integer(forKey: "maxActive").nonZero ?? 3) }
    /// 0 = seed forever.
    var ratioGoal: Double { UserDefaults.standard.object(forKey: "ratioGoal") as? Double ?? 1.0 }
    var listenPort: Int { UserDefaults.standard.integer(forKey: "listenPort").nonZero ?? 6881 }
    /// Local folder for a catalog folder path (the collection's mapping).
    var folderFor: @MainActor (String) -> URL = { path in
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Games/Relic")
            .appending(path: path.split(separator: "/").last.map(String.init) ?? path)
    }
    var boundInterface: String? {
        didSet {
            if UserDefaults.standard.string(forKey: "bindInterface") != boundInterface {
                UserDefaults.standard.set(boundInterface, forKey: "bindInterface")
            }
            applyInterface()
        }
    }

    var hasActivity: Bool { transfers.contains { [.queued, .downloading, .seeding].contains($0.state) } }
    var activeCount: Int { transfers.count { $0.state == .downloading || $0.state == .queued } }

    private var sleepAssertion: IOPMAssertionID = 0
    private let pathMonitor = NWPathMonitor()
    private var ticks = 0

    init(indexer: CatalogIndexer, support: URL) throws {
        self.indexer = indexer
        listFile = support.appending(path: "transfers.json")
        let bound = UserDefaults.standard.string(forKey: "bindInterface")
        boundInterface = bound
        session = try TorrentSession(resumeDirectory: support.appending(path: "resume"))
        if let data = try? Data(contentsOf: listFile),
           let saved = try? JSONDecoder().decode([Transfer].self, from: data) {
            transfers = saved
        }
        // Re-select files that were mid-download (idempotent with the resume data).
        for i in transfers.indices where transfers[i].state == .downloading {
            start(at: i)
        }
        Self.current = self
        applySettings()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { self.applySettings() }
        }
        watchInterfaces()
        Task { [weak self] in
            while let self {
                self.tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: Actions

    func download(_ file: CatalogFile) async throws {
        guard let romId = file.romId, !transfers.contains(where: { $0.romId == romId && $0.state != .failed }) else { return }
        let rom = try await indexer.client.rom(id: romId)
        let torrent = try await indexer.torrentFile(for: rom)
        let folderPath = rom.fullPath.split(separator: "/").dropFirst().dropLast().joined(separator: "/")
        let system = folderPath.split(separator: "/").last.map(String.init) ?? rom.console
        let destination = folderFor(folderPath).appending(path: rom.fileName)
        transfers.removeAll { $0.romId == romId }
        transfers.append(Transfer(romId: romId, name: rom.fileName, system: system, torrentFile: torrent.path,
                                  fileIndex: rom.soId, destination: destination.path, size: rom.size, state: .queued))
        requestNotificationPermission()
        pump()
    }

    func pause(_ transfer: Transfer) {
        guard let i = index(of: transfer), transfers[i].state == .downloading || transfers[i].state == .queued else { return }
        if let id = transfers[i].torrentId { session.unwant(file: transfers[i].fileIndex, in: id) }
        transfers[i].state = .paused
        pump()
    }

    func resume(_ transfer: Transfer) {
        guard let i = index(of: transfer), transfers[i].state == .paused || transfers[i].state == .failed else { return }
        transfers[i].state = .queued
        transfers[i].message = nil
        pump()
    }

    /// Stops it and forgets it. Finished files stay where they are; a partial ".part" is deleted.
    func remove(_ transfer: Transfer) {
        guard let i = index(of: transfer) else { return }
        let t = transfers.remove(at: i)
        guard let id = t.torrentId else { return }
        session.unwant(file: t.fileIndex, in: id)
        if t.state != .seeding && t.state != .done { try? FileManager.default.removeItem(atPath: t.partPath) }
        if !transfers.contains(where: { $0.torrentId == id && $0.state != .done }) { session.remove(torrent: id) }
    }

    func clearFinished() {
        transfers.removeAll { $0.state == .done }
    }

    func pauseAll() {
        for t in transfers where t.state == .downloading || t.state == .queued { pause(t) }
    }

    func shutdown() {
        session.saveResumeData()
        releaseSleep()
    }

    // MARK: Engine loop

    private func pump() {
        while transfers.count(where: { $0.state == .downloading }) < maxActive,
              let i = transfers.firstIndex(where: { $0.state == .queued }) {
            start(at: i)
        }
        updateSleep()
    }

    private func start(at i: Int) {
        do {
            try FileManager.default.createDirectory(at: URL(filePath: transfers[i].destination).deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            transfers[i].torrentId = try session.want(file: transfers[i].fileIndex, of: URL(filePath: transfers[i].torrentFile),
                                                      to: URL(filePath: transfers[i].partPath))
            transfers[i].state = .downloading
        } catch {
            transfers[i].state = .failed
            transfers[i].message = String(describing: error)
        }
    }

    private func tick() {
        var down = 0, up = 0, uploaded: Int64 = 0, downloaded: Int64 = 0
        var finished: [String] = []

        for i in transfers.indices where transfers[i].state == .downloading {
            guard let id = transfers[i].torrentId, let p = session.progress(of: transfers[i].fileIndex, in: id) else { continue }
            if transfers[i].done != p.done { transfers[i].done = p.done }
            if p.isComplete {
                session.move(file: transfers[i].fileIndex, in: id, to: URL(filePath: transfers[i].destination))
                transfers[i].state = .seeding
                finished.append(transfers[i].name)
            }
        }

        for id in Set(transfers.compactMap { $0.state == .done ? nil : $0.torrentId }) {
            guard let s = session.status(of: id) else { continue }
            down += s.downloadRate
            up += s.uploadRate
            uploaded += s.uploaded
            downloaded += s.totalDone
            let seeding = transfers.indices.filter { transfers[$0].torrentId == id && transfers[$0].state == .seeding }
            let downloading = transfers.contains { $0.torrentId == id && $0.state == .downloading }
            // ponytail: ratio is per torrent (libtorrent's unit), not per file.
            let sharing = UserDefaults.standard.object(forKey: "shareGames") as? Bool ?? true
            if !seeding.isEmpty, !downloading, s.totalDone > 0,
               !sharing || (ratioGoal > 0 && Double(s.uploaded) >= ratioGoal * Double(s.totalDone)) {
                session.setPaused(true, torrent: id)
                for j in seeding { transfers[j].state = .done }
            }
        }

        downloadRate = down
        uploadRate = up
        globalRatio = downloaded > 0 ? Double(uploaded) / Double(downloaded) : 0
        if !finished.isEmpty {
            pump()
            onFinish?()
            if UserDefaults.standard.object(forKey: "notifyOnComplete") as? Bool ?? true { notify(finished) }
        }
        ticks += 1
        if ticks % 60 == 0 { session.saveResumeData() }
    }

    // MARK: System

    private func updateSleep() {
        let downloading = transfers.contains { $0.state == .downloading }
        if downloading, sleepAssertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                        IOPMAssertionLevel(kIOPMAssertionLevelOn), "Relic is downloading" as CFString,
                                        &sleepAssertion)
        } else if !downloading {
            releaseSleep()
        }
    }

    private func releaseSleep() {
        guard sleepAssertion != 0 else { return }
        IOPMAssertionRelease(sleepAssertion)
        sleepAssertion = 0
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func notify(_ names: [String]) {
        let content = UNMutableNotificationContent()
        content.title = names.count == 1 ? String(localized: "Download complete") : String(localized: "\(names.count) downloads complete")
        content.body = names.joined(separator: "\n")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Kill switch: when the bound interface (e.g. the VPN's utun) disappears, everything pauses.
    private func watchInterfaces() {
        pathMonitor.pathUpdateHandler = { path in
            var seen = Set<String>()
            let names = path.availableInterfaces.map(\.name).filter { seen.insert($0).inserted }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.interfaces = names
                self.applyInterface()
            }
        }
        pathMonitor.start(queue: .global(qos: .utility))
    }

    /// Port, rate limits and interface from the settings (UserDefaults).
    private func applySettings() {
        let kb = { (key: String) in UserDefaults.standard.integer(forKey: key) * 1024 }
        session.setRateLimits(download: kb("downloadLimitKB"), upload: kb("uploadLimitKB"))
        let bound = UserDefaults.standard.string(forKey: "bindInterface")
        if bound != boundInterface { boundInterface = bound } else { applyInterface() }
    }

    private func applyInterface() {
        let port = listenPort
        session.setInterfaces(listen: boundInterface.map { "\($0):\(port)" } ?? "0.0.0.0:\(port),[::]:\(port)",
                              outgoing: boundInterface)
        let engage = boundInterface.map { !interfaces.isEmpty && !interfaces.contains($0) } ?? false
        if engage != killSwitchEngaged {
            killSwitchEngaged = engage
            session.setPaused(engage)
        }
    }

    private func save() {
        try? JSONEncoder().encode(transfers).write(to: listFile, options: .atomic)
    }

    private func index(of transfer: Transfer) -> Int? {
        transfers.firstIndex { $0.romId == transfer.romId }
    }
}

private extension Int {
    var nonZero: Int? { self == 0 ? nil : self }
}
