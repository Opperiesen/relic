import Foundation
import Testing
@testable import MinervaKit

private let gba = Platform.all.first { $0.id == "gba" }!
private let snes = Platform.all.first { $0.id == "snes" }!
private let french = GamePreferences(language: "Fr", regions: ["Europe", "USA", "Japan"])

private func games(_ names: [String], on platform: Platform) -> [Game] {
    let files = names.map { CatalogFile(path: platform.folders[0] + "/" + $0, folder: platform.folders[0], name: $0, romId: 1,
                                        sizeText: "", size: nil, torrent: nil, fileIndex: nil) }
    return GameCatalog.games(from: files, platform: platform, preferences: french)
}

private func search(_ text: String, _ index: GameSearch, in platform: String? = nil, preferred: Set<String> = []) async -> [String] {
    await index.search(text, in: platform, preferred: preferred).map(\.game)
}

@Test func findsAccentsTyposAndTheOtherLanguagesTitle() async {
    let index = GameSearch()
    await index.update(gba, games: games(["Pokemon - Emerald Version (USA, Europe).zip", "Pokemon - Version Emeraude (France).zip",
                                          "Pokemon - Ruby Version (USA, Europe).zip"], on: gba))
    let emerald = "pokemon emerald version"
    for query in ["pokemon emeraude", "Pokémon Émeraude", "pokemno emerald", "emer", "POKEMON", "pokemno emerad"] {
        #expect(await search(query, index).contains(emerald), "\(query)")
    }
    for query in ["rubis emeraude", "emr", "zelda"] {
        #expect(!(await search(query, index)).contains(emerald), "\(query)")
    }
    #expect(await search("  ", index).isEmpty)
}

@Test func exactMatchesComeFirstAndTyposOnlyWhenFew() async {
    let index = GameSearch()
    await index.update(gba, games: games(["Advance Wars (Europe).zip", "WarioWare, Inc. - Minigame Mania (Europe).zip"], on: gba))
    // "wars" finds Advance Wars exactly; Wario (one typo away) still follows: fewer than 20 exact matches.
    #expect(await search("wars", index) == ["advance wars", "warioware inc minigame mania"])
    // Twenty exact matches: no typo search at all.
    let many = (1...20).map { "Wars Saga \($0) (Europe).zip" }
    let crowded = GameSearch()
    await crowded.update(gba, games: games(many + ["WarioWare, Inc. - Minigame Mania (Europe).zip"], on: gba))
    #expect(!(await search("wars", crowded)).contains("warioware inc minigame mania"))
}

@Test func rankingPrefersTitleStartMustPlaysAndMyConsoles() async {
    let index = GameSearch()
    await index.update(gba, games: games(["Mario's Picross (Europe).zip", "Super Mario Advance (Europe).zip",
                                          "Mario Kart - Super Circuit (Europe).zip", "Mario Party Advance (Europe).zip"], on: gba))
    await index.update(snes, games: games(["Mario Paint (Europe).zip"], on: snes))
    let hits = await index.search("mario")
    // Must-play first (Mario Kart: Super Circuit is on the GBA list), then titles starting with "mario", shorter first.
    #expect(hits.first?.game == "mario kart super circuit")
    #expect(hits.map(\.game).firstIndex(of: "super mario advance")! > hits.map(\.game).firstIndex(of: "mario paint")!)
    // The user's console first among equals; one console only when asked.
    let mine = await search("mario pa", index, preferred: ["snes"])
    #expect(mine.first == "mario paint")
    #expect(await search("mario", index, in: "snes") == ["mario paint"])
}

/// 40,000 games over two consoles: every keystroke of a search stays well under the budget.
@Test func oneEditMatchesTheCatalogsTypoRule() {
    for (typed, word) in [("emerad", "emeraude"), ("pokemno", "pokemon"), ("zelda", "metroid"), ("marion", "mario"), ("wars", "wario"), ("abcd", "abcd")] {
        let t = Array(typed.utf8), w = Array(word.utf8)
        let fast = (t.count - 1...t.count + 1).contains { n in n <= w.count && GameSearch.oneEditAway(t[...], w[..<n]) }
        #expect(fast == GameCatalog.isTypo(typed, of: word), "\(typed) / \(word)")
    }
}

@Test func searchStaysFastOnFortyThousandGames() async {
    let syllables = ["ka", "ri", "zo", "mel", "dra", "gon", "star", "fox", "lun", "ar", "pi", "tron", "vex", "ul", "sor", "ba"]
    func title(_ n: Int) -> String {
        (0..<3).map { k in syllables[(n >> (k * 4)) % 16] + syllables[(n >> (k * 4 + 2)) % 16] + String(n % 97 + k) }.joined(separator: " ")
    }
    let index = GameSearch()
    for (p, platform) in [gba, snes].enumerated() {
        let list = (0..<20_000).map { n -> Game in
            let name = title(n + p * 20_000)
            let file = CatalogFile(path: "x/\(name).zip", folder: platform.folders[0], name: "\(name).zip", romId: n,
                                   sizeText: "", size: nil, torrent: nil, fileIndex: nil)
            return Game(id: name, releases: [Release(files: [file], title: name)], bios: nil)
        }
        await index.update(platform, games: list)
    }
    let clock = ContinuousClock()
    for query in ["k", "ka", "kar", "kari", "karix", "dragon star", "melgonx"] {
        let elapsed = await clock.measure { _ = await index.search(query) }
        #expect(elapsed < .milliseconds(200), "\(query): \(elapsed)")
    }
}

@Test func gamesForTheUsersConsolesComeFirst() async {
    let index = GameSearch()
    await index.update(gba, games: games(["Mario's Picross (Europe).zip"], on: gba))
    await index.update(snes, games: games(["Mario Paint (Europe).zip"], on: snes))
    // Mario Paint is shorter, but only the GBA is one of the user's consoles.
    #expect(await search("mario", index, preferred: ["gba"]) == ["mario s picross", "mario paint"])
}
