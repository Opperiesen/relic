import AppKit
import Foundation
import IOKit.pwr_mgt
import LibraryKit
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
    /// Minerva's folder torrent; nil when Minerva didn't answer and the game comes from a mirror only.
    let torrentFile: String?
    let fileIndex: Int
    /// The same game on Internet Archive, used when the torrent finds nobody (or Minerva is down).
    var mirror: ArchiveFile?
    /// Downloading from the mirror rather than the torrent. Optional: older transfers.json lack it.
    var viaHTTP: Bool?
    let destination: String
    var size: Int64
    var state: State
    var torrentId: String?
    var done: Int64 = 0
    var message: String?

    var partPath: String { destination + ".part" }
    var fraction: Double { size > 0 ? Double(done) / Double(size) : 0 }
    /// Everything but the bytes received so far: what's worth saving at once.
    var withoutProgress: Transfer { var copy = self; copy.done = 0; return copy }
}

/// The download queue: at most `maxActive` files at a time, then seeding until the torrent's
/// upload reaches `ratioGoal` × what it downloaded. Survives restarts (transfers.json + resume data).
/// Minerva's torrent comes first; when it gets no byte and no peer for `stallLimit`, or Minerva itself
/// is unreachable, the file comes over HTTP from its Internet Archive mirror instead.
@MainActor @Observable
final class TransferManager {
    static weak var current: TransferManager?

    private let session: TorrentSession
    private let indexer: CatalogIndexer
    private let archive: ArchiveSource
    private let listFile: URL
    static let stallLimit: TimeInterval = 30
    /// Last time each torrent transfer received a byte (romId → bytes, date).
    private var lastProgress: [Int: (done: Int64, at: Date)] = [:]
    private var httpTasks: [Int: URLSessionDownloadTask] = [:]
    private var httpLastBytes: [Int: Int64] = [:]

    /// Called when files finish downloading (the app copies them to plugged-in devices).
    var onFinish: (() -> Void)?

    /// Saved when the list or a transfer's state changes, not on every byte: the tick updates `done` each
    /// second, and after a restart the torrent's resume data (or a fresh HTTP request) gives it back anyway.
    private(set) var transfers: [Transfer] = [] {
        didSet { if transfers.map(\.withoutProgress) != oldValue.map(\.withoutProgress) { save() } }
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
        archive = ArchiveSource(cacheDirectory: URL.cachesDirectory.appending(path: "Relic/archive"))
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

    /// Queues a file: Minerva's torrent when Minerva answers, with the Internet Archive copy as a fallback;
    /// the mirror alone when Minerva doesn't. Throws only when neither has the game.
    func download(_ file: CatalogFile) async throws {
        guard let romId = file.romId, !transfers.contains(where: { $0.romId == romId && $0.state != .failed }) else { return }
        let mirror = await archive.mirror(for: file)
        var torrent: (path: String, index: Int, size: Int64)?
        do {
            let rom = try await indexer.client.rom(id: romId)
            torrent = (try await indexer.torrentFile(for: rom).path, rom.soId, rom.size)
        } catch {
            if mirror == nil { throw error }
        }
        let system = file.folder.split(separator: "/").last.map(String.init) ?? file.folder
        let destination = folderFor(file.folder).appending(path: file.name)
        transfers.removeAll { $0.romId == romId }
        transfers.append(Transfer(romId: romId, name: file.name, system: system, torrentFile: torrent?.path,
                                  fileIndex: torrent?.index ?? 0, mirror: mirror, viaHTTP: torrent == nil,
                                  destination: destination.path, size: torrent?.size ?? mirror?.size ?? 0, state: .queued))
        requestNotificationPermission()
        pump()
    }

    func pause(_ transfer: Transfer) {
        guard let i = index(of: transfer), transfers[i].state == .downloading || transfers[i].state == .queued else { return }
        if let id = transfers[i].torrentId { session.unwant(file: transfers[i].fileIndex, in: id) }
        // ponytail: an HTTP download restarts from zero after a pause; resume data if big files need it.
        cancelHTTP(transfers[i].romId)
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
        cancelHTTP(t.romId)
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
        save()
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
        if transfers[i].viaHTTP == true || transfers[i].torrentFile == nil { return startHTTP(at: i) }
        do {
            try FileManager.default.createDirectory(at: URL(filePath: transfers[i].destination).deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            transfers[i].torrentId = try session.want(file: transfers[i].fileIndex, of: URL(filePath: transfers[i].torrentFile!),
                                                      to: URL(filePath: transfers[i].partPath))
            transfers[i].state = .downloading
            lastProgress[transfers[i].romId] = (transfers[i].done, .now)
        } catch {
            transfers[i].state = .failed
            transfers[i].message = String(describing: error)
        }
    }

    private func tick() {
        var down = 0, up = 0, uploaded: Int64 = 0, downloaded: Int64 = 0
        var finished: [String] = []

        var stalled: [Int] = []
        for i in transfers.indices where transfers[i].state == .downloading {
            if transfers[i].viaHTTP == true {
                guard let task = httpTasks[transfers[i].romId] else { continue }
                let received = task.countOfBytesReceived
                down += Int(received - (httpLastBytes[transfers[i].romId] ?? 0))
                httpLastBytes[transfers[i].romId] = received
                if transfers[i].done != received { transfers[i].done = received }
                continue
            }
            guard let id = transfers[i].torrentId, let p = session.progress(of: transfers[i].fileIndex, in: id) else { continue }
            if transfers[i].done != p.done {
                transfers[i].done = p.done
                lastProgress[transfers[i].romId] = (p.done, .now)
            } else if transfers[i].mirror != nil, !p.isComplete,
                      let since = lastProgress[transfers[i].romId]?.at, Date.now.timeIntervalSince(since) > Self.stallLimit,
                      let s = session.status(of: id), s.peers == 0 || s.hasError {
                stalled.append(i)
            }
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

        for i in stalled { switchToMirror(at: i) }
        downloadRate = down
        uploadRate = up
        globalRatio = downloaded > 0 ? Double(uploaded) / Double(downloaded) : 0
        if !finished.isEmpty { didFinish(finished) }
        ticks += 1
        if ticks % 60 == 0 { session.saveResumeData() }
    }

    private func didFinish(_ names: [String]) {
        pump()
        onFinish?()
        if UserDefaults.standard.object(forKey: "notifyOnComplete") as? Bool ?? true { notify(names) }
    }

    // MARK: Internet Archive mirror

    /// The torrent found nobody: drop it and fetch the same game over HTTP.
    private func switchToMirror(at i: Int) {
        if let id = transfers[i].torrentId { session.unwant(file: transfers[i].fileIndex, in: id) }
        try? FileManager.default.removeItem(atPath: transfers[i].partPath)
        lastProgress[transfers[i].romId] = nil
        startHTTP(at: i)
    }

    private func startHTTP(at i: Int) {
        guard let mirror = transfers[i].mirror else {
            transfers[i].state = .failed
            transfers[i].message = String(localized: "No source has this game right now.")
            return
        }
        let romId = transfers[i].romId
        let destination = URL(filePath: transfers[i].destination)
        // Hidden name, real extension: the library scan skips it, Repack knows what it is.
        let landing = destination.deletingLastPathComponent()
            .appending(path: ".\(romId)-" + (mirror.name.split(separator: "/").last.map(String.init) ?? mirror.name))
        var request = URLRequest(url: mirror.url)
        request.setValue("Relic/\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0")",
                         forHTTPHeaderField: "User-Agent")
        let task = URLSession.shared.downloadTask(with: request) { [weak self] temp, response, error in
            // The temporary file vanishes when this handler returns: move it first.
            let result: Result<URL, any Error>
            if let temp, (response as? HTTPURLResponse)?.statusCode == 200 {
                do {
                    try FileManager.default.createDirectory(at: landing.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? FileManager.default.removeItem(at: landing)
                    try FileManager.default.moveItem(at: temp, to: landing)
                    result = .success(landing)
                } catch { result = .failure(error) }
            } else {
                result = .failure(error ?? URLError(.badServerResponse))
            }
            Task { @MainActor in self?.finishHTTP(romId: romId, result) }
        }
        httpTasks[romId] = task
        httpLastBytes[romId] = 0
        transfers[i].viaHTTP = true
        transfers[i].torrentId = nil
        transfers[i].size = mirror.size
        transfers[i].done = 0
        transfers[i].state = .downloading
        task.resume()
    }

    private func cancelHTTP(_ romId: Int) {
        httpTasks.removeValue(forKey: romId)?.cancel()
        httpLastBytes[romId] = nil
    }

    /// Checks the file against Internet Archive's MD5, then renames or repacks it into the catalog's name.
    private func finishHTTP(romId: Int, _ result: Result<URL, any Error>) {
        httpTasks[romId] = nil
        guard let i = transfers.firstIndex(where: { $0.romId == romId }), transfers[i].state == .downloading,
              let mirror = transfers[i].mirror else {
            if case .success(let file) = result { try? FileManager.default.removeItem(at: file) }
            return
        }
        guard case .success(let file) = result else {
            if case .failure(let error) = result, (error as? URLError)?.code != .cancelled { fail(at: i, error) }
            return
        }
        let destination = URL(filePath: transfers[i].destination)
        Task.detached {
            var problem: (any Error)?
            do {
                guard try FileHasher.md5(of: file) == mirror.md5.lowercased() else { throw URLError(.cannotDecodeContentData) }
                try Repack.normalize(file, to: destination, move: true)
            } catch {
                try? FileManager.default.removeItem(at: file)
                problem = error
            }
            await MainActor.run { [weak self] in self?.completeHTTP(romId: romId, problem) }
        }
    }

    private func completeHTTP(romId: Int, _ problem: (any Error)?) {
        guard let i = transfers.firstIndex(where: { $0.romId == romId }) else { return }
        if let problem { return fail(at: i, problem) }
        transfers[i].done = transfers[i].size
        transfers[i].state = .done
        didFinish([transfers[i].name])
    }

    private func fail(at i: Int, _ error: any Error) {
        transfers[i].state = .failed
        transfers[i].message = error is URLError ? error.localizedDescription : String(describing: error)
        pump()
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
