import Foundation
import MinervaKit
import Testing
import ZIPFoundation
@testable import DeviceKit

private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "relic-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func catalogFile(_ folder: String, _ name: String) -> CatalogFile {
    CatalogFile(path: "\(folder)/\(name)", folder: folder, name: name, romId: 1, sizeText: "", size: nil,
                torrent: nil, fileIndex: nil)
}

private let gba = "No-Intro/Nintendo - Game Boy Advance"
private let onion = DeviceProfile.builtIn.first { $0.id == "onion" }!

@Test func everyBuiltInProfileLoads() {
    #expect(DeviceProfile.builtIn.count == 10)
    #expect(DeviceProfile.builtIn.allSatisfy { !$0.systems.isEmpty })
    // Keys are Minerva folder paths.
    #expect(DeviceProfile.builtIn.allSatisfy { $0.systems.keys.allSatisfy { $0.hasPrefix("No-Intro/") || $0.hasPrefix("Redump/") || $0.hasPrefix("FinalBurn Neo/") } })
}

@Test func detectsProfileByMarkers() throws {
    let volume = try tempDir()
    defer { try? FileManager.default.removeItem(at: volume) }
    #expect(DeviceProfile.detect(volume: volume) == nil)
    try FileManager.default.createDirectory(at: volume.appending(path: ".tmp_update"), withIntermediateDirectories: true)
    #expect(DeviceProfile.detect(volume: volume)?.id == "onion")
}

@Test func copiesZipAndRecordsIt() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let source = dir.appending(path: "Advance Wars (Europe).zip")
    try Data("rom".utf8).write(to: source)
    let volume = dir.appending(path: "SD")
    var manifest = DeviceManifest()

    let created = try DeviceCopier.copy(catalogFile(gba, source.lastPathComponent), from: source, to: volume,
                                        profile: onion, manifest: &manifest)
    #expect(created == ["Roms/GBA/Advance Wars (Europe).zip"])
    #expect(FileManager.default.fileExists(atPath: volume.appending(path: created[0]).path))

    try manifest.save(to: volume)
    #expect(DeviceManifest.load(from: volume) == manifest)

    DeviceCopier.remove(catalogFile(gba, source.lastPathComponent).path, from: volume, manifest: &manifest)
    #expect(!FileManager.default.fileExists(atPath: volume.appending(path: created[0]).path))
    #expect(manifest.entries.isEmpty)
}

@Test func unzipsForCartridgeLoaders() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let rom = dir.appending(path: "Game (USA).gba")
    try Data("rom".utf8).write(to: rom)
    let archive = dir.appending(path: "Game (USA).zip")
    try FileManager.default.zipItem(at: rom, to: archive)
    let everdrive = DeviceProfile.builtIn.first { $0.id == "everdrive-gba" }!
    var manifest = DeviceManifest()

    let created = try DeviceCopier.copy(catalogFile(gba, "Game (USA).zip"), from: archive, to: dir.appending(path: "SD"),
                                        profile: everdrive, manifest: &manifest)
    #expect(created == ["GBA/Game (USA).gba"])
}

@Test func blockersExplainWhy() {
    let gdemu = DeviceProfile.builtIn.first { $0.id == "gdemu" }!
    if case .unsupported = DeviceCopier.blocker(for: catalogFile("Redump/Sega - Dreamcast", "X.zip"), profile: gdemu) {} else {
        Issue.record("GDEMU should explain it can't use BIN/CUE")
    }
    #expect(DeviceCopier.blocker(for: catalogFile("Redump/Sega - Saturn", "X.zip"), profile: onion) == .noSystem("Redump/Sega - Saturn"))
    #expect(DeviceCopier.blocker(for: catalogFile(gba, "X.zip"), profile: onion) == nil)
}

@Test func playlistListsDiscsInOrder() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    _ = try DeviceCopier.addToPlaylist("FF IX (France) (Disc 2).chd", disc: 2, in: dir)
    let name = try DeviceCopier.addToPlaylist("FF IX (France) (Disc 1).chd", disc: 1, in: dir)
    #expect(name == "FF IX (France).m3u")
    #expect(try String(contentsOf: dir.appending(path: name), encoding: .utf8) == "FF IX (France) (Disc 1).chd\nFF IX (France) (Disc 2).chd\n")
}

@Test func copyRemovesAppleDoubleSidecar() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let source = dir.appending(path: "a.zip")
    try Data("rom".utf8).write(to: source)
    let destination = dir.appending(path: "b.zip")
    // What macOS writes next to a file on exFAT.
    try Data("meta".utf8).write(to: dir.appending(path: "._b.zip"))

    try DeviceCopier.replaceCopy(source, to: destination)
    #expect(try Data(contentsOf: destination) == Data("rom".utf8))
    #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "._b.zip").path))
}

/// A zip holding a one-track CD image (CUE + 2352-byte-sector BIN), like Redump's.
private func cdZip(_ name: String, in dir: URL, sheet: String = "cue") throws -> URL {
    let work = dir.appending(path: "work-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    try Data(repeating: 0x2A, count: 2352 * 300).write(to: work.appending(path: "\(name).bin"))
    let text = sheet == "cue"
        ? "FILE \"\(name).bin\" BINARY\n  TRACK 01 MODE1/2352\n    INDEX 01 00:00:00\n"
        : "1\n1 0 4 2352 \"\(name).bin\" 0\n"
    try text.write(to: work.appending(path: "\(name).\(sheet)"), atomically: true, encoding: .utf8)
    let zip = dir.appending(path: "\(name).zip")
    try FileManager.default.zipItem(at: work, to: zip, shouldKeepParent: false)
    return zip
}

@Test(.enabled(if: DeviceCopier.chdman != nil))
func multiDiscGamesBecomeCHDsWithAPlaylist() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let volume = dir.appending(path: "card")
    let psx = "Redump/Sony - PlayStation"
    var manifest = DeviceManifest()
    for disc in [2, 1] {
        let name = "Demo Quest (Europe) (Disc \(disc))"
        try DeviceCopier.copy(catalogFile(psx, name + ".zip"), from: try cdZip(name, in: dir), to: volume,
                              profile: onion, manifest: &manifest)
    }
    let folder = volume.appending(path: try #require(onion.systems[psx]).folder)
    #expect(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)) ==
            ["Demo Quest (Europe) (Disc 1).chd", "Demo Quest (Europe) (Disc 2).chd", "Demo Quest (Europe).m3u"])
    #expect(try String(contentsOf: folder.appending(path: "Demo Quest (Europe).m3u"), encoding: .utf8) ==
            "Demo Quest (Europe) (Disc 1).chd\nDemo Quest (Europe) (Disc 2).chd\n")
}

@Test(.enabled(if: DeviceCopier.chdman != nil))
func gdiImagesConvertToo() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let dc = "Redump/Sega - Dreamcast"
    let batocera = try #require(DeviceProfile.builtIn.first { $0.id == "batocera" })
    var manifest = DeviceManifest()
    let created = try DeviceCopier.copy(catalogFile(dc, "Demo Racer (Europe).zip"), from: try cdZip("Demo Racer (Europe)", in: dir, sheet: "gdi"),
                                        to: dir.appending(path: "card"), profile: batocera, manifest: &manifest)
    #expect(created.contains { $0.hasSuffix("Demo Racer (Europe).chd") })
}
