import Foundation
import MinervaKit
import Testing
@testable import LibraryKit

private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "relic-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func file(_ name: String, size: Int64?) -> CatalogFile {
    CatalogFile(path: "No-Intro/GBA/\(name)", folder: "No-Intro/GBA", name: name, romId: 1, sizeText: "",
                size: size, torrent: nil, fileIndex: nil)
}

@Test func scanSkipsHiddenPartsAndFolders() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data(count: 3).write(to: dir.appending(path: "A (Europe).zip"))
    try Data(count: 1).write(to: dir.appending(path: "B (USA).zip.part"))
    try Data(count: 1).write(to: dir.appending(path: ".DS_Store"))
    try FileManager.default.createDirectory(at: dir.appending(path: ".relic-parts"), withIntermediateDirectories: true)
    try FileManager.default.createDirectory(at: dir.appending(path: "sub"), withIntermediateDirectories: true)

    let files = try LibraryScanner.scan(dir)
    #expect(files.map(\.name) == ["A (Europe).zip"])
    #expect(files[0].size == 3)
}

@Test func matchesByNameAndSize() {
    let local = [
        LocalFile(url: URL(filePath: "/g/A.zip"), size: 10),
        LocalFile(url: URL(filePath: "/g/B.zip"), size: 99),
        LocalFile(url: URL(filePath: "/g/C.zip"), size: 5),
        LocalFile(url: URL(filePath: "/g/Mine.zip"), size: 1),
    ]
    let match = SystemMatch(catalog: [file("A.zip", size: 10), file("B.zip", size: 20), file("C.zip", size: nil),
                                      file("D.zip", size: 7)], local: local)
    #expect(match.status["No-Intro/GBA/A.zip"] == .owned(URL(filePath: "/g/A.zip")))
    #expect(match.status["No-Intro/GBA/B.zip"] == .mismatch(URL(filePath: "/g/B.zip")))
    #expect(match.status["No-Intro/GBA/C.zip"] == .owned(URL(filePath: "/g/C.zip")))
    #expect(match.status["No-Intro/GBA/D.zip"] == .missing)
    #expect(match.unknown.map(\.name) == ["Mine.zip"])
    #expect(match.ownedCount == 2)
}

@Test func hashesKnownContent() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "hello.txt")
    try Data("hello world".utf8).write(to: url)
    let h = try FileHasher.hashes(of: url)
    #expect(h.crc32 == "0d4a1185")
    #expect(h.sha1 == "2aae6c35c94fcfb415dbe95f408b9ce91ee846ed")
}
