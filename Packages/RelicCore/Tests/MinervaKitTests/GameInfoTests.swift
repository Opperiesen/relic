import Foundation
import Testing
@testable import MinervaKit

private let genre = """
clrmamepro (
\tname "Nintendo - Game Boy Advance"
\tdescription "Nintendo - Game Boy Advance"
)

game (
\tcomment "007 - NightFire (USA, Europe) (En,Fr,De)"
\tgenre "Shooter"
\trom ( crc 56C83C16 )
)
"""

private let developer = """
game (
\tcomment "007: NightFire (USA, Europe) (En,Fr,De)"
\tdeveloper "JV Games"
\trom ( crc 56C83C16 )
)
"""

private let sony = """
clrmamepro (
\tname "Sony - PlayStation"
)

game (
\tname "Final Fantasy VII (Europe) (Disc 1)"
\tdescription "Cloud joins AVALANCHE."
\tpublisher "Sony"
\treleaseyear "1997"
\trom (
\t\tname "Final Fantasy VII (Europe) (Disc 1).cue"
\t)
)
"""

@Test func datsMergeByNameWhateverThePunctuation() {
    var table: [String: GameInfo] = [:]
    GameInfoSource.merge(genre, into: &table)
    GameInfoSource.merge(developer, into: &table)
    GameInfoSource.merge(sony, into: &table)
    #expect(table.count == 4)  // two games, each under its name and its title
    #expect(table[GameInfoSource.key("007 - NightFire (USA, Europe) (En,Fr,De).zip")]
        == GameInfo(genre: "Shooter", developer: "JV Games"))
    #expect(table[GameInfoSource.key("Final Fantasy VII (Europe) (Disc 1).zip")]
        == GameInfo(year: "1997", publisher: "Sony", summary: "Cloud joins AVALANCHE."))
}

@Test func screenshotsSitNextToTheBoxArt() {
    let file = CatalogFile(path: "No-Intro/Nintendo - Game Boy Advance/Golden Sun (Europe).zip",
                           folder: "No-Intro/Nintendo - Game Boy Advance", name: "Golden Sun (Europe).zip",
                           romId: 1, sizeText: "", size: nil, torrent: nil, fileIndex: nil)
    let gba = Platform.all.first { $0.id == "gba" }!
    let game = GameCatalog.games(from: [file], platform: gba).first!
    #expect(GameCatalog.screenshotURLs(for: game, on: gba).map { $0.map(\.absoluteString) } == [
        ["https://raw.githubusercontent.com/libretro-thumbnails/Nintendo_-_Game_Boy_Advance/master/Named_Titles/Golden%20Sun%20(Europe).png"],
        ["https://raw.githubusercontent.com/libretro-thumbnails/Nintendo_-_Game_Boy_Advance/master/Named_Snaps/Golden%20Sun%20(Europe).png"],
    ])
}

/// Against the real libretro-database: RELIC_LIVE=1 swift test --filter liveGameInfo
@Test(.enabled(if: ProcessInfo.processInfo.environment["RELIC_LIVE"] == "1"))
func liveGameInfoForGBAAndPlayStation() async throws {
    let cache = FileManager.default.temporaryDirectory.appending(path: "relic-info-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: cache) }
    let source = GameInfoSource(cacheDirectory: cache)
    let gba = await source.table(for: Platform.all.first { $0.id == "gba" }!)
    let golden = gba[GameInfoSource.key("Golden Sun (USA, Europe).zip")]
    #expect(golden?.year == "2001")
    #expect(golden?.genre != nil)
    let psx = await source.table(for: Platform.all.first { $0.id == "psx" }!)
    #expect(psx[GameInfoSource.key("Final Fantasy VII (USA) (Disc 1).zip")]?.summary != nil)
    #expect(psx[GameInfoSource.titleKey("Final Fantasy VII (France) (Disc 1).zip")]?.developer == "Square")
    print("GBA sheets:", gba.count, "PlayStation sheets:", psx.count)
}
