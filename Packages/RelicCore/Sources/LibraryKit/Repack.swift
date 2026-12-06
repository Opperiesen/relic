import Foundation
import MinervaKit
import ZIPFoundation

public enum RepackError: Error, Equatable, CustomStringConvertible {
    case unsupported(from: String, to: String)
    case extractFailed(String)

    public var description: String {
        switch self {
        case .unsupported(let from, let to): "Can’t turn a .\(from) file into a .\(to) one."
        case .extractFailed(let output): "Couldn’t open the archive: \(output)"
        }
    }
}

/// Puts a game file under the exact name the catalog expects, whatever form it came in: the same
/// archive (copied), another archive (`.7z`, `.rar`… unpacked and zipped again) or a bare ROM (zipped).
/// Everything downstream (library matching, copying to devices) then sees a Minerva-shaped file.
public enum Repack {
    /// Archives `bsdtar` (macOS' `tar`) can read.
    static let archives: Set = ["zip", "7z", "rar", "gz", "tar"]

    public static func normalize(_ source: URL, to destination: URL, move: Bool = false) throws {
        let fm = FileManager.default
        let from = source.pathExtension.lowercased(), to = destination.pathExtension.lowercased()
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: destination)
        if from == to {
            move ? try fm.moveItem(at: source, to: destination) : try fm.copyItem(at: source, to: destination)
            return
        }
        guard to == "zip" else { throw RepackError.unsupported(from: from, to: to) }

        let temp = fm.temporaryDirectory.appending(path: "relic-repack-\(UUID().uuidString)")
        try fm.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: temp) }
        if archives.contains(from) {
            try extract(source, into: temp)
        } else {
            try fm.copyItem(at: source, to: temp.appending(path: source.lastPathComponent))
        }
        try zipContents(of: temp, to: destination)
        if move { try? fm.removeItem(at: source) }
    }

    static func extract(_ archive: URL, into folder: URL) throws {
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-xf", archive.path, "-C", folder.path]
        let pipe = Pipe()
        tar.standardError = pipe
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else {
            throw RepackError.extractFailed(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
        }
    }

    /// Zips every file under `folder`, paths relative to it, like No-Intro's own zips.
    static func zipContents(of folder: URL, to destination: URL) throws {
        let archive = try Archive(url: destination, accessMode: .create)
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?
            .compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true } ?? []
        let base = folder.standardizedFileURL.path + "/"
        for file in files.sorted(by: { $0.path < $1.path }) {
            let relative = String(file.standardizedFileURL.path.dropFirst(base.count))
            try archive.addEntry(with: relative, relativeTo: folder, compressionMethod: .deflate)
        }
    }
}

/// Games the user already has somewhere on their Mac, recognised by their No-Intro / Redump name.
public enum LocalImporter {
    public struct Match: Sendable, Equatable {
        public let source: URL
        public let file: CatalogFile
    }

    /// Walks `folder` (sub-folders too) and pairs each file with the catalog file of the same name,
    /// extension aside: "Advance Wars (Europe) (En,Fr,De,Es).gba" or ".7z" matches the catalog's ".zip".
    public static func matches(in folder: URL, catalog: [CatalogFile]) -> [Match] {
        let byStem = Dictionary(catalog.map { (ArchiveSource.stem(of: $0.name).lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                   options: [.skipsHiddenFiles, .skipsPackageDescendants])?
            .compactMap { $0 as? URL } ?? []
        return files.compactMap { url in
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  url.pathExtension != "part",
                  let file = byStem[ArchiveSource.stem(of: url.lastPathComponent).lowercased()] else { return nil }
            return Match(source: url, file: file)
        }
    }
}
