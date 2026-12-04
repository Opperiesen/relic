import Foundation
import Testing
@testable import TorrentEngine

private let gbaTorrent = Bundle.module.url(forResource: "Fixtures/gba", withExtension: "torrent")!
private let advanceWars = "Nintendo - Game Boy Advance/Advance Wars (Europe) (En,Fr,De,Es).zip"

@Test func findsFileIndexInFolderTorrent() throws {
    #expect(try TorrentSession.fileIndex(in: gbaTorrent, endingWith: advanceWars) == 158)
}

@Test func unknownFileThrows() {
    #expect(throws: TorrentError.self) {
        try TorrentSession.fileIndex(in: gbaTorrent, endingWith: "Nope (World).zip")
    }
}

/// Real download from the swarm (~3.3 MB). Opt-in: RELIC_NETWORK_TESTS=1.
@Test(.enabled(if: ProcessInfo.processInfo.environment["RELIC_NETWORK_TESTS"] == "1"), .timeLimit(.minutes(10)))
func downloadsSingleFileFlatIntoFolder() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "relic-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let session = try TorrentSession()
    let index = try TorrentSession.fileIndex(in: gbaTorrent, endingWith: advanceWars)
    let handle = try session.addFile(at: index, of: gbaTorrent, to: dir)

    var status = session.status(of: handle)!
    while !status.isFinished {
        try await Task.sleep(for: .seconds(2))
        status = session.status(of: handle)!
        print("progress \(Int(status.progress * 100))% · \(status.downloadRate / 1024) KB/s · \(status.peers) peers")
    }

    let file = dir.appending(path: "Advance Wars (Europe) (En,Fr,De,Es).zip")
    let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int
    #expect(size == 3_315_902)
}
