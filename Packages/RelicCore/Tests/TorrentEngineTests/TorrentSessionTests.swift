import Foundation
import Testing
@testable import TorrentEngine

private let gbaTorrent = Bundle.module.url(forResource: "Fixtures/gba", withExtension: "torrent")!
private let gbaId = "e1ec1d83aac1633fade7589ef694b800bbb979a2"
private let advanceWars = "Nintendo - Game Boy Advance/Advance Wars (Europe) (En,Fr,De,Es).zip"
private let networkTests = ProcessInfo.processInfo.environment["RELIC_NETWORK_TESTS"] == "1"

private func tempDir() throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appending(path: "relic-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@Test func findsFileIndexInFolderTorrent() throws {
    #expect(try TorrentSession.fileIndex(in: gbaTorrent, endingWith: advanceWars) == 158)
}

@Test func unknownFileThrows() {
    #expect(throws: TorrentError.self) {
        try TorrentSession.fileIndex(in: gbaTorrent, endingWith: "Nope (World).zip")
    }
}

@Test func wantReturnsInfohashAndExposesFileSize() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let session = try TorrentSession()
    session.setPaused(true)

    let id = try session.want(file: 158, of: gbaTorrent, to: dir.appending(path: "aw.zip.part"))
    #expect(id == gbaId)
    #expect(session.progress(of: 158, in: id)?.size == 3_315_902)
    #expect(session.status(of: id) != nil)
    #expect(session.status(of: String(repeating: "0", count: 40)) == nil)
}

@Test func resumeDataBringsTorrentBack() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let resume = dir.appending(path: "resume")

    do {
        let session = try TorrentSession(resumeDirectory: resume)
        session.setPaused(true)
        try session.want(file: 158, of: gbaTorrent, to: dir.appending(path: "aw.zip.part"))
        #expect(session.saveResumeData() == 1)
    }
    let reopened = try TorrentSession(resumeDirectory: resume)
    var status: TorrentStatus?
    for _ in 0..<50 where status == nil {
        Thread.sleep(forTimeInterval: 0.1)   // resume files are added asynchronously
        status = reopened.status(of: gbaId)
    }
    #expect(status != nil)
    #expect(reopened.progress(of: 158, in: gbaId)?.size == 3_315_902)
}

/// Real swarm: downloads two files of the same torrent to different folders, as ".part", then renames.
@Test(.enabled(if: networkTests), .timeLimit(.minutes(10)))
func downloadsTwoFilesOfOneTorrentToTheirOwnFolders() async throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let session = try TorrentSession()
    let wario = try TorrentSession.fileIndex(in: gbaTorrent, endingWith: "Nintendo - Game Boy Advance/Wario Land 4 (USA, Europe).zip")

    let targets = [(158, dir.appending(path: "A/aw.zip")), (wario, dir.appending(path: "B/wario.zip"))]
    for (index, final) in targets {
        try session.want(file: index, of: gbaTorrent, to: final.appendingPathExtension("part"))
    }
    while !targets.allSatisfy({ session.progress(of: $0.0, in: gbaId)?.isComplete == true }) {
        try await Task.sleep(for: .seconds(2))
        let s = session.status(of: gbaId)!
        print("done \(s.totalDone / 1024) KB · \(s.downloadRate / 1024) KB/s · \(s.peers) peers")
    }
    for (index, final) in targets { session.move(file: index, in: gbaId, to: final) }
    try await Task.sleep(for: .seconds(1))

    #expect(FileManager.default.fileExists(atPath: dir.appending(path: "A/aw.zip").path))
    #expect(FileManager.default.fileExists(atPath: dir.appending(path: "B/wario.zip").path))
    #expect(!FileManager.default.fileExists(atPath: dir.appending(path: "A/aw.zip.part").path))
}

/// Minerva's big folders ship torrents over libtorrent's default 10 MB (Redump PlayStation 2: 24 MB).
@Test func opensTorrentsOverTenMegabytes() throws {
    let dir = try tempDir()
    defer { try? FileManager.default.removeItem(at: dir) }
    let pieces = 600_000, pieceLength = 16_384
    func string(_ s: String) -> Data { Data("\(s.utf8.count):\(s)".utf8) }
    var info = Data("d".utf8)
    info += string("files") + Data("ld".utf8) + string("length") + Data("i\(pieces * pieceLength)e".utf8)
    info += string("path") + Data("l".utf8) + string("Game (Europe).zip") + Data("eee".utf8)
    info += string("name") + string("Big")
    info += string("piece length") + Data("i\(pieceLength)e".utf8)
    info += string("pieces") + Data("\(pieces * 20):".utf8) + Data(count: pieces * 20)
    info += Data("e".utf8)
    let torrent = dir.appending(path: "big.torrent")
    try (Data("d".utf8) + string("info") + info + Data("e".utf8)).write(to: torrent)
    #expect(try Data(contentsOf: torrent).count > 10_000_000)

    #expect(try TorrentSession.fileIndex(in: torrent, endingWith: "Game (Europe).zip") == 0)
}
