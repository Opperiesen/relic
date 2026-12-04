import Foundation
import Testing
@testable import MinervaKit

func fixtureURL(_ name: String) -> URL {
    let dot = name.lastIndex(of: ".")!
    return Bundle.module.url(forResource: "Fixtures/\(name[..<dot])", withExtension: String(name[name.index(after: dot)...]))!
}

func fixtureText(_ name: String) throws -> String {
    try String(contentsOf: fixtureURL(name), encoding: .utf8)
}

@Suite struct NameTagsTests {
    @Test func regionsLanguagesAndTitle() {
        let t = NameTags(fileName: "Advance Wars (Europe) (En,Fr,De,Es).zip")
        #expect(t.title == "Advance Wars")
        #expect(t.regions == ["Europe"])
        #expect(t.languages == ["En", "Fr", "De", "Es"])
        #expect(!t.isPreRelease)
    }

    @Test func discRevisionAndOtherTags() {
        let t = NameTags(fileName: "Final Fantasy IX (France) (Disc 2) (Rev 1) (Virtual Console).zip")
        #expect(t.regions == ["France"])
        #expect(t.disc == 2)
        #expect(t.revision == "1")
        #expect(t.other == ["Virtual Console"])
    }

    @Test func multiRegionAndPreRelease() {
        let t = NameTags(fileName: "Sonic Advance (USA, Europe) (Beta 2).zip")
        #expect(t.regions == ["USA", "Europe"])
        #expect(t.isBeta && t.isPreRelease)
        #expect(NameTags(fileName: "Metroid Fusion (USA) (Demo).zip").isDemo)
        #expect(NameTags(fileName: "Mother 3 (Japan) (Proto).zip").isProto)
    }

    @Test func biosPrefix() {
        let t = NameTags(fileName: "[BIOS] Game Boy Advance (GBC Mode) (World).zip")
        #expect(t.isBIOS)
        #expect(t.title == "Game Boy Advance")
        #expect(t.regions == ["World"])
    }
}

@Suite struct BrowsePageTests {
    @Test func parsesFolders() throws {
        let entries = try BrowsePage.parse(html: fixtureText("browse-no-intro.html"))
        #expect(entries.count == 5)
        #expect(entries[0] == BrowseEntry(
            kind: .folder(path: "No-Intro/Acorn - Archimedes"), name: "Acorn - Archimedes",
            sizeText: "120.83 MB", infohash: "0318608767b9c185d78e526cf36567e1c045d3e2"))
    }

    @Test func parsesFiles() throws {
        let entries = try BrowsePage.parse(html: fixtureText("browse-gba.html"))
        let aw = try #require(entries.first { $0.kind == .file(romId: 2877412) })
        #expect(aw.name == "Advance Wars (Europe) (En,Fr,De,Es).zip")
        #expect(aw.sizeText == "3.16 MB")
        #expect(aw.infohash == "e1ec1d83aac1633fade7589ef694b800bbb979a2")
    }

    @Test func browseURLEncodesPath() {
        #expect(BrowsePage.url(path: "No-Intro/Nintendo - Game Boy Advance").absoluteString ==
            "https://minerva-archive.org/browse/No-Intro/Nintendo%20-%20Game%20Boy%20Advance/")
    }

    @Test func unescapesEntities() {
        #expect(HTML.unescape("Kirby &amp; Eggman&#39;s &lt;3") == "Kirby & Eggman's <3")
    }
}

@Suite struct TorrentFileListTests {
    @Test func readsFolderTorrent() throws {
        let files = try TorrentFileList.parse(Data(contentsOf: fixtureURL("gba.torrent")))
        #expect(files.count == 3688)
        let aw = try #require(files.first { $0.path.hasSuffix("/Advance Wars (Europe) (En,Fr,De,Es).zip") })
        #expect(aw.index == 158)
        #expect(aw.size == 3_315_902)
        #expect(aw.path == "No-Intro/Nintendo - Game Boy Advance/Advance Wars (Europe) (En,Fr,De,Es).zip")
    }

    @Test func rejectsGarbage() {
        #expect(throws: MinervaError.self) { try TorrentFileList.parse(Data("d4:spam".utf8)) }
    }
}

@Test func rateLimiterSpacesCalls() async throws {
    let limiter = RateLimiter(requestsPerSecond: 20)
    let start = ContinuousClock.now
    for _ in 0..<5 { try await limiter.wait() }
    #expect(ContinuousClock.now - start >= .milliseconds(195))
}

@Suite struct SearchHitTests {
    @Test func parsesApiResults() throws {
        let hits = try SearchHit.parse(Data(contentsOf: fixtureURL("search-advance-wars.json")))
        #expect(hits.count == 74)
        let first = hits[0]
        #expect(first.id == 813429)
        #expect(first.path == "TOSEC/Nintendo/Game Boy Advance/Games/Advance Wars 2 - Black Hole Rising (2003)(Nintendo)(EU)(M5).zip")
        #expect(first.folder == "TOSEC/Nintendo/Game Boy Advance/Games")
        #expect(first.soId == 19040)
    }

    @Test func toleratesNullFileIndex() throws {
        let json = #"[{"id":1,"full_path":"./TOSEC/a.zip","magnet":"m","so_id":null},{"id":2,"full_path":"./TOSEC/b.zip"}]"#
        #expect(try SearchHit.parse(Data(json.utf8)).map(\.soId) == [nil, nil])
    }

    @Test func searchURLLowercasesQuery() {
        #expect(SearchHit.url(query: "Advance Wars", offset: 100).absoluteString ==
            "https://minerva-archive.org/v1/api/rom/search?query=advance%20wars&offset=100")
    }
}
