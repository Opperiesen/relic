import Foundation
import MinervaKit
import ZIPFoundation

/// What Relic copied to a device, stored on the device itself (`.relic/manifest.json`)
/// so Relic never deletes a file it didn't put there.
public struct DeviceManifest: Codable, Sendable, Equatable {
    /// Catalog file path → paths created on the device, relative to its root.
    public var entries: [String: [String]] = [:]

    public init() {}

    public static func url(on volume: URL) -> URL { volume.appending(path: ".relic/manifest.json") }

    public static func load(from volume: URL) -> DeviceManifest {
        (try? JSONDecoder().decode(DeviceManifest.self, from: Data(contentsOf: url(on: volume)))) ?? DeviceManifest()
    }

    public func save(to volume: URL) throws {
        let url = Self.url(on: volume)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
        // macOS adds "._" sidecars on FAT/exFAT cards; consoles list them as broken entries.
        DeviceCopier.removeAppleDouble(of: url)
        DeviceCopier.removeAppleDouble(of: url.deletingLastPathComponent())
    }
}

public enum DeviceError: Error, Equatable, Sendable, CustomStringConvertible {
    case unsupported(String)
    case noSystem(String)
    case chdmanMissing
    case nothingToConvert
    case chdmanFailed(String)
    /// Bytes the copy needs, bytes free on the card.
    case cardFull(needed: Int64, free: Int64)

    public var description: String {
        switch self {
        case .unsupported(let reason): reason
        case .noSystem(let system): "This device’s profile has no folder for \(system)."
        case .chdmanMissing: "Converting to CHD needs chdman, which this copy of Relic lacks. Reinstall Relic, or: brew install rom-tools"
        case .nothingToConvert: "No CUE, GDI or ISO inside the archive."
        case .chdmanFailed(let output): "chdman failed: \(output)"
        case .cardFull(let needed, let free):
            "The card is full: \((needed - free).formatted(.byteCount(style: .file))) missing."
        }
    }
}

public enum DeviceCopier {
    /// The copy inside Relic.app (scripts/embed-chdman.sh), else Homebrew's.
    /// Looked up once: asked for every disc game on every status rebuild.
    public static let chdman: URL? =
        [Bundle.main.bundleURL.appending(path: "Contents/Helpers/chdman"),
         URL(filePath: "/opt/homebrew/bin/chdman"), URL(filePath: "/usr/local/bin/chdman")]
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }

    /// Where the profile puts that file: its folder's entry, else its console's (a fan translation from TOSEC
    /// goes where the console's No-Intro games go).
    public static func system(for file: CatalogFile, in profile: DeviceProfile) -> DeviceProfile.System? {
        profile.systems[file.folder] ?? profile.systems[Platform.systemFolder(of: file.folder)]
    }

    /// Why that file can't be copied with this profile, or nil when it can.
    public static func blocker(for file: CatalogFile, profile: DeviceProfile) -> DeviceError? {
        guard let system = system(for: file, in: profile) else { return .noSystem(file.folder) }
        if let reason = system.unsupported { return .unsupported(reason) }
        if system.transform == .chd, chdman == nil { return .chdmanMissing }
        return nil
    }

    /// Copies one owned file to the device as its profile says, records it in the manifest and returns
    /// the created paths (relative to the volume).
    @discardableResult
    public static func copy(_ file: CatalogFile, from source: URL, to volume: URL, profile: DeviceProfile,
                            manifest: inout DeviceManifest) throws -> [String] {
        if let blocker = blocker(for: file, profile: profile) { throw blocker }
        let needed = spaceNeeded(for: source, transform: system(for: file, in: profile)!.transform)
        if let free = try? volume.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity,
           Int64(free) < needed {
            throw DeviceError.cardFull(needed: needed, free: Int64(free))
        }
        let system = system(for: file, in: profile)!
        var folder = system.folder
        if system.numbered == true { folder = nextNumberedFolder(in: volume.appending(path: system.folder), base: system.folder) }
        let target = folder.isEmpty ? volume : volume.appending(path: folder)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var parent = target
        while parent.path.count > volume.path.count {
            removeAppleDouble(of: parent)
            parent.deleteLastPathComponent()
        }

        var created: [String]
        switch system.transform {
        case .copy:
            try replaceCopy(source, to: target.appending(path: source.lastPathComponent))
            created = [relative(folder, source.lastPathComponent)]
        case .unzip:
            created = try unzip(source, into: target).map { relative(folder, $0) }
        case .chd:
            let name = source.deletingPathExtension().lastPathComponent + ".chd"
            try convertToCHD(source, output: target.appending(path: name))
            created = [relative(folder, name)]
            if system.playlist == true, let disc = file.tags.disc {
                created.append(relative(folder, try addToPlaylist(name, disc: disc, in: target)))
            }
        }
        manifest.entries[file.path] = Array(Set((manifest.entries[file.path] ?? []) + created)).sorted()
        return created
    }

    /// What a copy can take on the card, plus a margin: the archive itself, or what it unpacks to.
    /// A CHD is smaller than its source: the source's size is an upper bound.
    public static func spaceNeeded(for source: URL, transform: DeviceProfile.Transform) -> Int64 {
        let size = Int64((try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        var needed = size
        if transform == .unzip, let archive = try? Archive(url: source, accessMode: .read, pathEncoding: nil) {
            needed = archive.reduce(Int64(0)) { $0 + Int64($1.uncompressedSize) }
        }
        return needed + 1_048_576
    }

    /// Deletes what Relic copied for that file, and only that.
    public static func remove(_ catalogPath: String, from volume: URL, manifest: inout DeviceManifest) {
        for path in manifest.entries[catalogPath] ?? [] where !path.hasSuffix(".m3u") {
            try? FileManager.default.removeItem(at: volume.appending(path: path))
        }
        manifest.entries[catalogPath] = nil
    }

    // MARK: Steps

    private static func relative(_ folder: String, _ name: String) -> String {
        folder.isEmpty ? name : "\(folder)/\(name)"
    }

    /// Copies data only, then deletes the "._" AppleDouble file macOS writes next to it on exFAT/FAT
    /// (handheld frontends list those as broken games). macOS tags every new file with
    /// com.apple.provenance, so the "._" file can't be avoided, only removed.
    static func replaceCopy(_ source: URL, to destination: URL) throws {
        let partial = destination.appendingPathExtension("relic-tmp")
        try? FileManager.default.removeItem(at: partial)
        guard copyfile(source.path, partial.path, nil, copyfile_flags_t(COPYFILE_DATA)) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path])
        }
        _ = try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: partial, to: destination)
        removeAppleDouble(of: destination)
    }

    static func removeAppleDouble(of url: URL) {
        let sidecar = url.deletingLastPathComponent().appending(path: "._" + url.lastPathComponent)
        try? FileManager.default.removeItem(at: sidecar)
    }

    /// Extracts into a temporary folder first, then moves each top-level item in.
    private static func unzip(_ archive: URL, into folder: URL) throws -> [String] {
        let temp = try extract(archive)
        defer { try? FileManager.default.removeItem(at: temp) }
        let items = try FileManager.default.contentsOfDirectory(atPath: temp.path).filter { !$0.hasPrefix(".") }
        for item in items {
            let source = temp.appending(path: item)
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: source.path, isDirectory: &isDir)
            if isDir.boolValue {
                // ponytail: folders inside archives (rare in No-Intro/Redump) keep their metadata.
                try? FileManager.default.removeItem(at: folder.appending(path: item))
                try FileManager.default.copyItem(at: source, to: folder.appending(path: item))
            } else {
                try replaceCopy(source, to: folder.appending(path: item))
            }
        }
        return items.sorted()
    }

    private static func extract(_ archive: URL) throws -> URL {
        let temp = FileManager.default.temporaryDirectory.appending(path: "relic-unzip-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        try FileManager.default.unzipItem(at: archive, to: temp)
        return temp
    }

    private static func convertToCHD(_ archive: URL, output: URL) throws {
        guard let chdman else { throw DeviceError.chdmanMissing }
        let temp = try extract(archive)
        defer { try? FileManager.default.removeItem(at: temp) }
        let files = try FileManager.default.contentsOfDirectory(at: temp, includingPropertiesForKeys: nil)
        let (command, input): (String, URL)
        if let sheet = files.first(where: { ["cue", "gdi"].contains($0.pathExtension.lowercased()) }) {
            (command, input) = ("createcd", sheet)
        } else if let iso = files.first(where: { $0.pathExtension.lowercased() == "iso" }) {
            (command, input) = ("createdvd", iso)
        } else {
            throw DeviceError.nothingToConvert
        }
        let partial = output.deletingLastPathComponent().appending(path: output.lastPathComponent + ".relic-tmp")
        try? FileManager.default.removeItem(at: partial)
        let process = Process()
        process.executableURL = chdman
        process.arguments = [command, "-i", input.path, "-o", partial.path, "-f"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let log = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: partial)
            throw DeviceError.chdmanFailed(String(decoding: log.suffix(400), as: UTF8.self))
        }
        _ = try? FileManager.default.removeItem(at: output)
        try FileManager.default.moveItem(at: partial, to: output)
        removeAppleDouble(of: output)
    }

    /// "Final Fantasy IX (France) (Disc 2).chd" → adds it to "Final Fantasy IX (France).m3u", discs in order.
    static func addToPlaylist(_ chdName: String, disc: Int, in folder: URL) throws -> String {
        let playlist = chdName.replacing(/\ \(Disc \d+\)/, with: "").replacing(".chd", with: ".m3u")
        let url = folder.appending(path: playlist)
        var lines = ((try? String(contentsOf: url, encoding: .utf8)) ?? "")
            .split(separator: "\n").map(String.init).filter { !$0.isEmpty && $0 != chdName }
        lines.append(chdName)
        lines.sort { NameTags(fileName: $0).disc ?? 0 < NameTags(fileName: $1).disc ?? 0 }
        try (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        removeAppleDouble(of: url)
        return playlist
    }

    private static func nextNumberedFolder(in root: URL, base: String) -> String {
        let used = Set(((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).compactMap(Int.init))
        let next = (2...999).first { !used.contains($0) } ?? 999
        return relative(base, String(format: "%02d", next))
    }
}
