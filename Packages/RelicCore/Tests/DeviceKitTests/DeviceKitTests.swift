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
    #expect(DeviceProfile.builtIn.count == 17)
    #expect(DeviceProfile.builtIn.allSatisfy { !$0.systems.isEmpty })
    // Keys are the Minerva folders of a console Relic knows.
    let known = Set(Platform.all.flatMap(\.folders))
    for profile in DeviceProfile.builtIn {
        let unknown = profile.systems.keys.filter { !known.contains($0) }
        #expect(unknown.isEmpty, "\(profile.id): \(unknown)")
    }
}

@Test func detectsTheNewFirmwares() throws {
    for (marker, id) in [("MUOS", "muos"), ("ED64", "everdrive-64"), ("MEGA", "mega-everdrive"), ("retrodeck/roms", "retrodeck"),
                         ("ROMs/systems.txt", "es-de"), ("roms/sgfx", "rocknix")] {
        let volume = try tempDir()
        defer { try? FileManager.default.removeItem(at: volume) }
        if marker.hasSuffix(".txt") {
            try FileManager.default.createDirectory(at: volume.appending(path: "ROMs"), withIntermediateDirectories: true)
            try Data().write(to: volume.appending(path: marker))
        } else {
            try FileManager.default.createDirectory(at: volume.appending(path: marker), withIntermediateDirectories: true)
        }
        #expect(DeviceProfile.detect(volume: volume)?.id == id, "\(marker)")
    }
    // Any card with a "roms" folder (a phone's, a 3DS's) is not a console card.
    let phone = try tempDir()
    defer { try? FileManager.default.removeItem(at: phone) }
    try FileManager.default.createDirectory(at: phone.appending(path: "roms/gba"), withIntermediateDirectories: true)
    #expect(DeviceProfile.detect(volume: phone) == nil)
    // A muOS card's ROMS folder is "roms" on a case-insensitive card: still muOS.
    let muos = try tempDir()
    defer { try? FileManager.default.removeItem(at: muos) }
    for path in ["MUOS", "ROMS/GBA"] { try FileManager.default.createDirectory(at: muos.appending(path: path), withIntermediateDirectories: true) }
    #expect(DeviceProfile.detect(volume: muos)?.id == "muos")
    // A Batocera card has a roms folder too: Batocera wins.
    let batocera = try tempDir()
    defer { try? FileManager.default.removeItem(at: batocera) }
    for path in ["roms", "bios", "system"] {
        try FileManager.default.createDirectory(at: batocera.appending(path: path), withIntermediateDirectories: true)
    }
    try Data().write(to: batocera.appending(path: "system/batocera.conf"))
    #expect(DeviceProfile.detect(volume: batocera)?.id == "batocera")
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

@Test func savesAreCopiedWhenTheyChangeAndOnlyFiveKept() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let volume = dir.appending(path: "card"), root = dir.appending(path: "backups")
    var profile = onion
    profile.saves = ["Saves/CurrentProfile/saves"]
    profile.saveExtensions = [".srm"]
    let saves = volume.appending(path: "Saves/CurrentProfile/saves/gpSP")
    try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: volume.appending(path: "Roms/GBA"), withIntermediateDirectories: true)
    try Data("1".utf8).write(to: saves.appending(path: "Golden Sun.sav"))
    try Data("srm".utf8).write(to: volume.appending(path: "Roms/GBA/Golden Sun.srm"))
    try Data("rom".utf8).write(to: volume.appending(path: "Roms/GBA/Golden Sun.zip"))

    #expect(SaveBackup.saveFiles(on: volume, profile: profile) ==
            ["Roms/GBA/Golden Sun.srm", "Saves/CurrentProfile/saves/gpSP/Golden Sun.sav"])
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    #expect(try SaveBackup.snapshot(volume: volume, profile: profile, into: root, now: start) != nil)
    // Nothing changed: no new copy.
    #expect(try SaveBackup.snapshot(volume: volume, profile: profile, into: root, now: start + 60) == nil)
    for i in 1...6 {
        try Data("\(i)\(i)".utf8).write(to: saves.appending(path: "Golden Sun.sav"))
        try SaveBackup.snapshot(volume: volume, profile: profile, into: root, now: start + Double(i) * 120)
    }
    let kept = SaveBackup.snapshots(in: root)
    #expect(kept.count == 5)
    #expect(kept[0].files == 2)

    // Restoring an older copy puts its save back on the card.
    try SaveBackup.restore(kept[4], to: volume)
    #expect(try String(contentsOf: saves.appending(path: "Golden Sun.sav"), encoding: .utf8) == "22")
}

@Test func spaceNeededCountsWhatAZipUnpacksTo() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let work = dir.appending(path: "w")
    try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
    try Data(repeating: 0, count: 5_000_000).write(to: work.appending(path: "big.iso"))
    let zip = dir.appending(path: "game.zip")
    try FileManager.default.zipItem(at: work, to: zip, shouldKeepParent: false, compressionMethod: .deflate)
    #expect(DeviceCopier.spaceNeeded(for: zip, transform: .unzip) == 5_000_000 + 1_048_576)
    #expect(DeviceCopier.spaceNeeded(for: zip, transform: .copy) < 1_100_000 + 1_048_576)
    #expect(DeviceError.cardFull(needed: 3_000_000_000, free: 1_000_000_000).description.contains("missing"))
}

/// On a real 16 MB FAT volume (a disk image): RELIC_LIVE=1 swift test --filter fullCard
@Test(.enabled(if: ProcessInfo.processInfo.environment["RELIC_LIVE"] == "1"))
func fullCardStopsTheCopy() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    func hdiutil(_ args: [String]) throws -> String {
        let p = Process()
        p.executableURL = URL(filePath: "/usr/bin/hdiutil")
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        try p.run()
        p.waitUntilExit()
        return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }
    let image = dir.appending(path: "card.dmg")
    _ = try hdiutil(["create", "-size", "16m", "-fs", "MS-DOS FAT16", "-volname", "RELICTEST", image.path])
    let out = try hdiutil(["attach", "-nobrowse", image.path])
    let line = out.split(separator: "\n").first { $0.contains("/Volumes/") }
    let mount = try #require(line.flatMap { l in l.range(of: "/Volumes/").map { String(l[$0.lowerBound...]) } })
    defer { _ = try? hdiutil(["detach", mount, "-force"]) }
    let volume = URL(filePath: mount)

    let small = dir.appending(path: "Small (Europe).zip"), big = dir.appending(path: "Big (Europe).zip")
    try Data(repeating: 1, count: 2_000_000).write(to: small)
    try Data(repeating: 1, count: 30_000_000).write(to: big)
    var manifest = DeviceManifest()
    try DeviceCopier.copy(catalogFile(gba, "Small (Europe).zip"), from: small, to: volume, profile: onion, manifest: &manifest)
    #expect(throws: DeviceError.self) {
        try DeviceCopier.copy(catalogFile(gba, "Big (Europe).zip"), from: big, to: volume, profile: onion, manifest: &manifest)
    }
    #expect(!FileManager.default.fileExists(atPath: volume.appending(path: "Roms/GBA/Big (Europe).zip").path))
}

@Test func boardStatesFollowCardMacAndProfile() {
    let psx = "Redump/Sony - PlayStation", nds = "No-Intro/Nintendo - Nintendo DS (Decrypted)"
    let files = [catalogFile(gba, "On Card (Europe).zip"), catalogFile(gba, "Owned (Europe).zip"), catalogFile(gba, "Missing (Europe).zip"),
                 catalogFile(nds, "Not On Onion (Europe).zip"),
                 catalogFile(psx, "Two Discs (Europe) (Disc 1).zip"), catalogFile(psx, "Two Discs (Europe) (Disc 2).zip")]
    let board = StatusBoard(files: files, onCard: [files[0].path, files[4].path],
                            owned: [files[1].path, files[4].path], profile: onion)
    #expect(board.state(of: files[0].path) == .onDevice)
    #expect(board.state(of: files[1].path) == .toCopy)
    #expect(board.state(of: files[2].path) == .toDownload)
    if case .blocked = board.state(of: files[3].path) {} else { Issue.record("Onion has no DS folder: blocked") }
    #expect(!board.contains(gba + "/Elsewhere (Europe).zip"))
    // An edition's state is its worst file's; not all files listed → not on the console.
    #expect(board.state(ofEdition: [files[4].path, files[5].path]) == .toDownload)
    #expect(board.state(ofEdition: [files[0].path]) == .onDevice)
    #expect(board.state(ofEdition: [files[0].path, gba + "/Elsewhere (Europe).zip"]) == GameState?.none)
    #expect(board.count(.onDevice) == 2)
    #expect(board.files.map(\.name) == files.map(\.name))
}

@Test func boardRebuildsFastForFiveHundredGames() {
    let files = (0..<500).map { catalogFile(gba, "Game \($0) (Europe).zip") }
    let owned = Set(files.prefix(250).map(\.path)), onCard = Set(files.prefix(100).map(\.path))
    // Best of five: other tests run alongside and can steal a slice of one run.
    let elapsed = (0..<5).map { _ in
        ContinuousClock().measure { _ = StatusBoard(files: files, onCard: onCard, owned: owned, profile: onion) }
    }.min()!
    #expect(elapsed < .milliseconds(10), "\(elapsed)")
    let board = StatusBoard(files: files, onCard: onCard, owned: owned, profile: onion)
    let counts: [Int] = [board.count(GameState.onDevice), board.count(GameState.toCopy), board.count(GameState.toDownload)]
    #expect(counts == [100, 150, 250])
}
