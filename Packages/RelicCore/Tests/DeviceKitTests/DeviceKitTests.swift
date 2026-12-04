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
