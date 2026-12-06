import Foundation
import Testing
@testable import MinervaKit

private func files(_ names: [String], folder: String = "No-Intro/Nintendo - Game Boy Advance") -> [CatalogFile] {
    names.map { CatalogFile(path: folder + "/" + $0, folder: folder, name: $0, romId: nil,
                            sizeText: "4.00 MB", size: nil, torrent: nil, fileIndex: nil) }
}

private let gba = Platform.all.first { $0.id == "gba" }!
private let psx = Platform.all.first { $0.id == "psx" }!
private let arcade = Platform.all.first { $0.id == "arcade" }!
private let french = GamePreferences(language: "Fr")
private let english = GamePreferences(language: "En", regions: ["USA", "Europe", "Japan"])

@Suite struct GameCatalogTests {
    @Test func mergesFrenchAndEnglishEditionsAndPicksTheUsersLanguage() {
        let input = files(["Pokemon - Emerald Version (USA, Europe).zip", "Pokemon - Version Emeraude (France).zip"])
        let fr = GameCatalog.games(from: input, platform: gba, preferences: french)
        #expect(fr.count == 1)
        #expect(fr[0].title == "Pokémon: Version Emeraude")
        #expect(fr[0].releases.count == 2)
        #expect(GameCatalog.games(from: input, platform: gba, preferences: english)[0].title == "Pokémon: Emerald Version")
    }

    @Test func hidesBiosPreReleasesUnlicensedAndPirates() {
        let input = files([
            "[BIOS] Game Boy Advance (World).zip", "Metroid Fusion (Europe) (En,Fr,De,Es,It).zip",
            "Metroid Fusion (USA) (Beta).zip", "Action Replay GBX (France) (Unl).zip",
            "Pokemon - Leaf Green (USA) (Pirate).zip", "Golden Sun (Europe) (Demo) (Kiosk).zip",
        ])
        let games = GameCatalog.games(from: input, platform: gba, preferences: french)
        #expect(games.map(\.title) == ["Metroid Fusion"])
        #expect(games[0].releases.count == 1)
    }

    @Test func prefersLanguageThenRegionThenLatestRevision() {
        let input = files([
            "Golden Sun (USA, Europe).zip", "Golden Sun (Europe) (En,Fr,De,Es,It).zip", "Golden Sun (Japan).zip",
            "Pokemon - Ruby Version (USA, Europe).zip", "Pokemon - Ruby Version (USA, Europe) (Rev 2).zip",
            "Pokemon - Ruby Version (USA, Europe) (Rev 1).zip",
        ])
        let games = GameCatalog.games(from: input, platform: gba, preferences: french)
        #expect(games.first { $0.title == "Golden Sun" }?.best.files[0].name == "Golden Sun (Europe) (En,Fr,De,Es,It).zip")
        #expect(games.first { $0.title.hasPrefix("Pokémon") }?.best.files[0].name == "Pokemon - Ruby Version (USA, Europe) (Rev 2).zip")
        let en = GameCatalog.games(from: input, platform: gba, preferences: english)
        #expect(en.first { $0.title == "Golden Sun" }?.best.files[0].name == "Golden Sun (USA, Europe).zip")
    }

    @Test func keepsTheDiscsOfAReleaseTogether() {
        let input = files([
            "Final Fantasy IX (France) (Disc 2).zip", "Final Fantasy IX (France) (Disc 1).zip",
            "Final Fantasy IX (USA) (Disc 1).zip", "Final Fantasy IX (USA) (Disc 2).zip",
        ], folder: "Redump/Sony - PlayStation")
        let games = GameCatalog.games(from: input, platform: psx, preferences: french)
        #expect(games.count == 1)
        #expect(games[0].releases.count == 2)
        #expect(games[0].best.files.map(\.name) == ["Final Fantasy IX (France) (Disc 1).zip", "Final Fantasy IX (France) (Disc 2).zip"])
        #expect(games[0].best.size == Int64(8 << 20))
    }

    @Test func arcadeUsesReadableTitlesParentsAndBios() {
        let input = files(["mslug.zip", "sf2.zip", "sf2ua.zip", "neogeo.zip", "puckman.zip", "hangly.zip", "10yard.zip"],
                          folder: "FinalBurn Neo/arcade")
        let games = GameCatalog.games(from: input, platform: arcade, preferences: french)
        let slug = games.first { $0.title.hasPrefix("Metal Slug") }
        #expect(slug?.title == "Metal Slug: Super Vehicle-001")
        #expect(slug?.bios == "neogeo")
        let sf2 = games.first { $0.title.hasPrefix("Street Fighter II") }
        #expect(sf2?.releases.count == 2)
        #expect(sf2?.best.files[0].name == "sf2.zip")
        #expect(!games.contains { $0.title.hasPrefix("Hangly") })
        #expect(!games.contains { $0.best.files[0].name == "neogeo.zip" })
    }

    @Test func cleansTitles() {
        #expect(GameCatalog.displayTitle("Legend of Zelda, The - The Minish Cap") == "The Legend of Zelda: The Minish Cap")
        #expect(GameCatalog.displayTitle("Aigle de Guerre, L'") == "L'Aigle de Guerre")
        #expect(GameCatalog.displayTitle("Advance Wars") == "Advance Wars")
    }

    @Test func searchFindsTheOtherLanguagesTitle() {
        #expect(GameCatalog.searchQueries(for: "pokemon émeraude").contains("Pokemon - Emerald Version"))
        #expect(GameCatalog.searchQueries(for: "pokemon emerald").contains("Pokemon - Version Emeraude"))
        #expect(GameCatalog.searchQueries(for: "advance wars") == ["advance wars"])
        #expect(GameCatalog.searchQueries(for: "  ").isEmpty)
        #expect(GameCatalog.arcadeZips(matching: "metal slug x").contains("mslugx"))
    }

    @Test func platformsMapToDistinctFolders() {
        let folders = Platform.all.flatMap(\.folders)
        #expect(Set(folders).count == folders.count)
        #expect(Platform.platform(forFolder: "Redump/Sony - PlayStation")?.name == "PlayStation")
        #expect(Platform.makers.first == "Nintendo")
    }

    @Test func searchToleratesAccentsTyposAndOtherLanguages() {
        let game = GameCatalog.games(from: files(["Pokemon - Emerald Version (USA, Europe).zip",
                                                  "Pokemon - Version Emeraude (France).zip"]),
                                     platform: gba, preferences: french)[0]
        for query in ["pokemon emeraude", "Pokémon Émeraude", "pokemno emerald", "emer", "POKEMON"] {
            #expect(GameCatalog.matches(game, query: query), "\(query)")
        }
        for query in ["ruby", "pokemon rubis", "emr"] {
            #expect(!GameCatalog.matches(game, query: query), "\(query)")
        }
        #expect(GameCatalog.isTypo("emerad", of: "emeraude"))
        #expect(!GameCatalog.isTypo("zelda", of: "metroid"))
    }

    @Test func coverURLsFollowLibretroNaming() {
        let game = GameCatalog.games(from: files(["Pokemon - Version Emeraude (France).zip"]), platform: gba, preferences: french)[0]
        #expect(GameCatalog.coverURLs(for: game, on: gba).first?.absoluteString ==
            "https://raw.githubusercontent.com/libretro-thumbnails/Nintendo_-_Game_Boy_Advance/master/Named_Boxarts/Pokemon%20-%20Version%20Emeraude%20(France).png")
        let sf2 = GameCatalog.games(from: files(["sf2.zip"], folder: "FinalBurn Neo/arcade"), platform: arcade, preferences: french)[0]
        #expect(GameCatalog.coverURLs(for: sf2, on: arcade).first?.lastPathComponent == "Street Fighter II_ The World Warrior (World 910522).png")
    }
}

private func catalogFile(_ folder: String, _ name: String) -> CatalogFile {
    CatalogFile(path: folder + "/" + name, folder: folder, name: name, romId: 1, sizeText: "", size: nil, torrent: nil, fileIndex: nil)
}

@Test func fanTranslationsJoinTheirGameInTheUsersLanguage() throws {
    let found = Platform.all.first { $0.id == "snes" }
    let snes = try #require(found)
    let tosec = snes.translations[0]
    let files = [
        catalogFile(snes.folders[0], "Chrono Trigger (USA).zip"),
        catalogFile(tosec, "Chrono Trigger (1995)(Square)(US)[tr fr Terminus].zip"),
        catalogFile(tosec, "Chrono Trigger (1995)(Square)(US)[tr fr Terminus][b].zip"),
        catalogFile(tosec, "Chrono Trigger (1995)(Square)(US)[tr de Gruppe].zip"),
        catalogFile(tosec, "Chrono Trigger (1995)(Square)(US).zip"),
        catalogFile(snes.folders[0], "Secret of Mana (France).zip"),
        catalogFile(tosec, "Secret of Mana (1993)(Square)(US)[tr fr Genius].zip"),
    ]
    let games = GameCatalog.games(from: files, platform: snes, preferences: GamePreferences(language: "Fr"))
    let chronoGame = games.first { $0.title == "Chrono Trigger" }
    let chrono = try #require(chronoGame)
    #expect(chrono.releases.count == 2)
    #expect(chrono.best.translator == "Terminus")  // French fan translation before the English original
    #expect(chrono.releases[1].translator == nil)
    let manaGame = games.first { $0.title == "Secret of Mana" }
    let mana = try #require(manaGame)
    #expect(mana.best.translator == nil)  // an official French release stays first
    #expect(Platform.systemFolder(of: tosec) == snes.folders[0])
    #expect(Platform.systemFolder(of: snes.folders[0]) == snes.folders[0])

    let english = GameCatalog.games(from: files, platform: snes, preferences: GamePreferences(language: "En"))
    #expect(english.first { $0.title == "Chrono Trigger" }?.releases.count == 1)
}

@Test func mameAddsWhatFinalBurnNeoLacks() throws {
    let arcadePlatform = Platform.all.first(where: \.isArcade)
    let arcade = try #require(arcadePlatform)
    let candidate = GameCatalog.mame.games.first { $0.value.parent == nil && !$0.value.title.lowercased().contains("bootleg") }?.key
    let mameOnly = try #require(candidate)
    let files = [catalogFile("FinalBurn Neo/arcade", "mslug.zip"), catalogFile("MAME/ROMs (non-merged)", mameOnly + ".zip"),
                 catalogFile("MAME/ROMs (non-merged)", "mslug.zip")]
    let games = GameCatalog.games(from: files, platform: arcade)
    #expect(games.count == 2)
    #expect(games.first { $0.id == "arcade:mslug" }?.releases.map(\.isMAME) == [false])
    #expect(games.first { $0.id == "arcade:" + mameOnly }?.best.isMAME == true)
}

@Test func essentialsFollowTheListOrder() throws {
    let gbaPlatform = Platform.all.first { $0.id == "gba" }
    let gba = try #require(gbaPlatform)
    let files = ["Golden Sun (Europe).zip", "Advance Wars (Europe) (En,Fr,De,Es).zip", "Zzz Unknown (USA).zip",
                 "Pokemon - Version Emeraude (France).zip"].map { catalogFile(gba.folders[0], $0) }
    let games = GameCatalog.games(from: files, platform: gba, preferences: GamePreferences(language: "Fr"))
    #expect(GameCatalog.essentials(games, platform: gba).map(\.title) == ["Pokémon: Version Emeraude", "Advance Wars", "Golden Sun"])
}
