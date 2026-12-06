import Foundation
import MinervaKit
import Testing
import ZIPFoundation
@testable import LibraryKit

private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "relic-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func catalogFile(_ name: String) -> CatalogFile {
    CatalogFile(path: "No-Intro/Nintendo - Game Boy Advance/\(name)", folder: "No-Intro/Nintendo - Game Boy Advance",
                name: name, romId: 1, sizeText: "", size: nil, torrent: nil, fileIndex: nil)
}

private func entries(_ zip: URL) throws -> [String: Data] {
    var out: [String: Data] = [:]
    for entry in try Archive(url: zip, accessMode: .read) {
        var data = Data()
        _ = try Archive(url: zip, accessMode: .read).extract(entry) { data.append($0) }
        out[entry.path] = data
    }
    return out
}

@Test func sevenZipBecomesTheCatalogZip() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let rom = dir.appending(path: "Demo (World).gba")
    try Data("ROM".utf8).write(to: rom)
    let tar = Process()
    tar.executableURL = URL(filePath: "/usr/bin/tar")
    tar.currentDirectoryURL = dir
    tar.arguments = ["--format=7zip", "-cf", "Demo (World).7z", "Demo (World).gba"]
    try tar.run()
    tar.waitUntilExit()

    let zip = dir.appending(path: "out/Demo (World).zip")
    try Repack.normalize(dir.appending(path: "Demo (World).7z"), to: zip, move: true)
    #expect(try entries(zip) == ["Demo (World).gba": Data("ROM".utf8)])
    #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "Demo (World).7z").path))
}

@Test func bareRomIsZippedAndSameFormatIsCopied() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let rom = dir.appending(path: "Demo (World).gba")
    try Data("ROM".utf8).write(to: rom)

    let zip = dir.appending(path: "lib/Demo (World).zip")
    try Repack.normalize(rom, to: zip)
    #expect(try entries(zip) == ["Demo (World).gba": Data("ROM".utf8)])
    #expect(FileManager.default.fileExists(atPath: rom.path))

    let copy = dir.appending(path: "lib2/Demo (World).zip")
    try Repack.normalize(zip, to: copy)
    #expect(try Data(contentsOf: copy) == Data(contentsOf: zip))

    #expect(throws: RepackError.unsupported(from: "gba", to: "chd")) {
        try Repack.normalize(rom, to: dir.appending(path: "Demo (World).chd"))
    }
}

@Test func importerMatchesByNameWhateverTheExtension() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try FileManager.default.createDirectory(at: dir.appending(path: "old/gba"), withIntermediateDirectories: true)
    try Data(count: 1).write(to: dir.appending(path: "old/gba/advance wars (europe) (en,fr,de,es).gba"))
    try Data(count: 1).write(to: dir.appending(path: "Golden Sun (Europe).7z"))
    try Data(count: 1).write(to: dir.appending(path: "Unknown Game.gba"))
    try Data(count: 1).write(to: dir.appending(path: "Golden Sun (Europe).zip.part"))

    let catalog = [catalogFile("Advance Wars (Europe) (En,Fr,De,Es).zip"), catalogFile("Golden Sun (Europe).zip")]
    let found = LocalImporter.matches(in: dir, catalog: catalog).map { [$0.source.lastPathComponent, $0.file.name] }
    #expect(Set(found) == [["advance wars (europe) (en,fr,de,es).gba", "Advance Wars (Europe) (En,Fr,De,Es).zip"],
                           ["Golden Sun (Europe).7z", "Golden Sun (Europe).zip"]])
}

/// The whole mirror path against the real Internet Archive: RELIC_LIVE=1 swift test --filter liveMirror
@Test(.enabled(if: ProcessInfo.processInfo.environment["RELIC_LIVE"] == "1"))
func liveMirrorDownloadsChecksAndRepacks() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = CatalogFile(path: "No-Intro/Sega - Game Gear/5 in One FunPak (USA).zip", folder: "No-Intro/Sega - Game Gear",
                           name: "5 in One FunPak (USA).zip", romId: 1, sizeText: "", size: nil, torrent: nil, fileIndex: nil)
    let source = ArchiveSource(cacheDirectory: dir, items: ["No-Intro/Sega - Game Gear": ["nointro.gg"]])
    let mirror = try #require(await source.mirror(for: file))
    #expect(mirror.name == "5 in One FunPak (USA).7z")

    let (temp, _) = try await URLSession.shared.download(from: mirror.url)
    let landing = dir.appending(path: ".1-" + mirror.name)
    try FileManager.default.moveItem(at: temp, to: landing)
    #expect(try FileHasher.md5(of: landing) == mirror.md5)
    try Repack.normalize(landing, to: dir.appending(path: file.name), move: true)
    #expect(try entries(dir.appending(path: file.name)).keys.sorted() == ["5 in One FunPak (USA).gg"])
}
