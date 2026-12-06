import CryptoKit
import Foundation

/// Copies of a console's save files on the Mac, one dated folder per change, the newest `keep` kept.
/// What to copy comes from the profile: whole folders (`saves`) and files with given extensions next to
/// the games (`saveExtensions`, for systems that keep `.srm` beside the ROM). Nothing on the card is changed.
public enum SaveBackup {
    public struct Snapshot: Identifiable, Sendable, Equatable {
        public let url: URL
        public let date: Date
        public let files: Int
        public var id: URL { url }
    }

    static let fingerprintFile = ".relic-fingerprint"
    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()

    /// The save files on the card, as paths relative to its root.
    public static func saveFiles(on volume: URL, profile: DeviceProfile) -> [String] {
        let fm = FileManager.default
        var found = Set<String>()
        func walk(_ folder: String, keep: (String) -> Bool) {
            let root = volume.appending(path: folder)
            guard let items = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return }
            for case let url as URL in items where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                let relative = String(url.standardizedFileURL.path.dropFirst(volume.standardizedFileURL.path.count + 1))
                if keep(relative) { found.insert(relative) }
            }
        }
        for folder in profile.saves ?? [] { walk(folder) { _ in true } }
        if let extensions = profile.saveExtensions, !extensions.isEmpty {
            for system in Set(profile.systems.values.map(\.folder)) where !system.isEmpty {
                walk(system) { path in extensions.contains { path.lowercased().hasSuffix($0) } }
            }
        }
        return found.sorted()
    }

    /// Copies the card's saves into a new dated folder of `root` when they changed since the last copy.
    /// Returns that folder, or nil when there was nothing new.
    @discardableResult
    public static func snapshot(volume: URL, profile: DeviceProfile, into root: URL, keep: Int = 5,
                                now: Date = .now) throws -> URL? {
        let files = saveFiles(on: volume, profile: profile)
        guard !files.isEmpty else { return nil }
        let fingerprint = Self.fingerprint(of: files, on: volume)
        if let last = snapshots(in: root).first,
           (try? String(contentsOf: last.url.appending(path: fingerprintFile), encoding: .utf8)) == fingerprint {
            return nil
        }
        let fm = FileManager.default
        let folder = root.appending(path: formatter.string(from: now))
        for file in files {
            let target = folder.appending(path: file)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.removeItem(at: target)
            try fm.copyItem(at: volume.appending(path: file), to: target)
        }
        try fingerprint.write(to: folder.appending(path: fingerprintFile), atomically: true, encoding: .utf8)
        for old in snapshots(in: root).dropFirst(keep) { try? fm.removeItem(at: old.url) }
        return folder
    }

    /// Newest first.
    public static func snapshots(in root: URL) -> [Snapshot] {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return folders.compactMap { url -> Snapshot? in
            guard let date = formatter.date(from: url.lastPathComponent) else { return nil }
            let count = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles])?
                .reduce(0) { n, item in
                    ((item as? URL).flatMap { try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile } == true) ? n + 1 : n
                } ?? 0
            return Snapshot(url: url, date: date, files: count)
        }
        .sorted { $0.date > $1.date }
    }

    /// Puts a copy's files back on the card, over the current ones. Call `snapshot` first so they're kept too.
    public static func restore(_ snapshot: Snapshot, to volume: URL) throws {
        let fm = FileManager.default
        guard let items = fm.enumerator(at: snapshot.url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { return }
        let base = snapshot.url.standardizedFileURL.path.count + 1
        for case let url as URL in items where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
            let target = volume.appending(path: String(url.standardizedFileURL.path.dropFirst(base)))
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try DeviceCopier.replaceCopy(url, to: target)
        }
    }

    /// Names, sizes and dates of the save files: equal when nothing changed.
    static func fingerprint(of files: [String], on volume: URL) -> String {
        let lines = files.map { path -> String in
            let values = try? volume.appending(path: path).resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            return "\(path)|\(values?.fileSize ?? 0)|\(values?.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        }
        return SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
