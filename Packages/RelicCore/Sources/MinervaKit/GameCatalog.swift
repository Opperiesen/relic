import Foundation

/// Which release of a game the user gets by default: their language first, then their regions.
public struct GamePreferences: Sendable, Equatable {
    /// No-Intro language code, e.g. "Fr".
    public var language: String
    /// Best first; countries count as their continent (France → Europe).
    public var regions: [String]

    public init(language: String = "En", regions: [String] = ["Europe", "USA", "Japan"]) {
        self.language = language
        self.regions = regions
    }

    /// French for a French Mac, else English; Europe → USA → Japan.
    public static var system: GamePreferences {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return GamePreferences(language: code.prefix(1).uppercased() + code.dropFirst().prefix(1))
    }
}

/// One edition of a game: a file, or one file per disc.
public struct Release: Sendable, Identifiable, Equatable {
    public let files: [CatalogFile]
    public let title: String
    public let regions: [String]
    /// Spoken by the release: its language tags, else what its region implies.
    public let languages: [String]
    public var id: String { files[0].path }
    public var size: Int64? {
        files.reduce(Int64(0)) { total, file in
            guard let total, let size = file.size ?? bytes(fromSizeText: file.sizeText) else { return nil }
            return total + size
        }
    }

    fileprivate let isClone: Bool
    fileprivate let revision: String
    fileprivate let extraTags: Int

    /// "Terminus" for a fan translation (`[tr fr Terminus]`), "" when the group isn't named; nil for an official release.
    public var translator: String? {
        guard let m = files[0].name.firstMatch(of: /\[tr [a-z]{2}(?: ([^\]]+))?\]/) else { return nil }
        return m.1.map(String.init) ?? ""
    }

    /// From MAME rather than FinalBurn Neo: only consoles with a recent MAME core run it.
    public var isMAME: Bool { files[0].folder.hasPrefix("MAME/") }
}

/// What a beginner sees as one line: every edition of the same game, best one first.
public struct Game: Sendable, Identifiable, Equatable {
    public let id: String
    public let releases: [Release]
    /// Arcade BIOS zip the game needs, e.g. "neogeo".
    public let bios: String?
    public var best: Release { releases[0] }
    public var title: String { best.title }
}

public enum GameCatalog {
    /// Groups a platform's files into games, hiding BIOS, betas, demos, unlicensed and pirate files,
    /// and games released only in a language the user doesn't read (the German edition of a game
    /// they get in French). Japan-only games stay: they rarely have another edition.
    public static func games(from files: [CatalogFile], platform: Platform,
                             preferences: GamePreferences = .system) -> [Game] {
        let translationFolders = Set(platform.translations)
        let regular = files.filter { !translationFolders.contains($0.folder) }
        let releases = (platform.isArcade ? arcadeReleases(regular) : consoleReleases(regular))
            + translationReleases(files.filter { translationFolders.contains($0.folder) }, language: preferences.language)
        return Dictionary(grouping: releases, by: \.key)
            .map { key, group in
                let sorted = group.map(\.release).sorted { rank($0, preferences) < rank($1, preferences) }
                return Game(id: key, releases: sorted, bios: group.lazy.compactMap(\.bios).first)
            }
            .filter { game in
                // ponytail: language heuristic; No-Intro clone lists (e.g. Retool's) would link editions exactly.
                let readable: Set = [preferences.language, "En", "Ja"]
                return game.releases.contains { !readable.isDisjoint(with: $0.languages) || $0.languages.isEmpty }
            }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// The query plus the other-language title of any aliased game it names,
    /// so "pokemon emeraude" also finds "Pokemon - Emerald Version" and the reverse.
    public static func searchQueries(for text: String) -> [String] {
        let words = Self.words(text)
        guard !words.isEmpty else { return [] }
        var queries = [text]
        for (french, english) in aliases {
            if words.allSatisfy({ w in Self.words(french).contains { $0.hasPrefix(w) } }) { queries.append(english) }
            if words.allSatisfy({ w in Self.words(english).contains { $0.hasPrefix(w) } }) { queries.append(french) }
        }
        return queries
    }

    /// Arcade zips ("mslug") whose readable title matches every word of the query.
    public static func arcadeZips(matching text: String) -> [String] {
        let words = Self.words(text)
        guard !words.isEmpty else { return [] }
        return arcade.games.compactMap { zip, entry in
            let title = Self.words(entry.title)
            return words.allSatisfy { w in title.contains { $0.hasPrefix(w) } } ? zip : nil
        }
    }

    /// Box art candidates from libretro-thumbnails, best release first: those images are named
    /// after the No-Intro / Redump file (or the arcade title), with `&*/:`<>?\|` replaced by `_`.
    public static func coverURLs(for game: Game, on platform: Platform) -> [URL] {
        let base = URL(string: "https://raw.githubusercontent.com/libretro-thumbnails")!
            .appending(path: platform.thumbnailRepo).appending(path: "master/Named_Boxarts")
        let names = game.releases.prefix(4).map { release -> String in
            let file = release.files[0].name
            if platform.isArcade { return arcade.games[file.replacing(/\.zip$/, with: "")]?.title ?? file }
            return file.lastIndex(of: ".").map { String(file[..<$0]) } ?? file
        }
        return names.map { name in
            base.appending(path: String(name.map { "&*/:`<>?\\|".contains($0) ? "_" : $0 }) + ".png")
        }
    }

    /// Whether a game matches what the user typed: every word starts a word of one of its titles
    /// (any edition, French or English alias), accents ignored, one typo allowed in words of 4+ letters.
    public static func matches(_ game: Game, query: String, allowTypos: Bool = true) -> Bool {
        let titles = Set(game.releases.map(\.title)).map(words)
        return searchQueries(for: query).contains { q in
            let wanted = words(q)
            return titles.contains { title in
                wanted.allSatisfy { w in title.contains { word in word.hasPrefix(w) || (allowTypos && isTypo(w, of: word)) } }
            }
        }
    }

    /// One substitution, insertion or deletion away from the start of `word`:
    /// "pokemno" → "pokemon", "emerad" → "emeraude".
    static func isTypo(_ typed: String, of word: String) -> Bool {
        guard typed.count >= 4 else { return false }
        return (typed.count - 1...typed.count + 1).contains { n in
            n <= word.count && distance(Array(typed), Array(word.prefix(n))) <= 1
        }
    }

    static func distance(_ a: [Character], _ b: [Character]) -> Int {
        var row = Array(0...b.count)
        for i in a.indices {
            var diagonal = row[0]
            row[0] = i + 1
            for j in b.indices {
                let above = row[j + 1]
                row[j + 1] = min(above + 1, row[j] + 1, diagonal + (a[i] == b[j] ? 0 : 1))
                diagonal = above
            }
        }
        return row[b.count]
    }

    /// "Legend of Zelda, The - The Minish Cap" → "The Legend of Zelda: The Minish Cap".
    public static func displayTitle(_ raw: String) -> String {
        var parts = raw.components(separatedBy: " - ")
        parts = parts.map { part in
            guard let m = part.wholeMatch(of: /(.+), (The|A|An|Les|Le|La|L')/) else { return part }
            return m.2 == "L'" ? "L'\(m.1)" : "\(m.2) \(m.1)"
        }
        return parts.joined(separator: ": ").replacingOccurrences(of: "Pokemon", with: "Pokémon")
    }

    // MARK: - Consoles

    private struct Keyed { let key: String; let release: Release; let bios: String? }

    static let hiddenTags: Set<String> = ["Unl", "Pirate", "Aftermarket", "Hack", "Program", "Test Program"]

    private static func consoleReleases(_ files: [CatalogFile]) -> [Keyed] {
        let visible = files.filter { file in
            let tags = file.tags
            return !tags.isBIOS && !tags.isPreRelease && hiddenTags.isDisjoint(with: tags.other)
        }
        return Dictionary(grouping: visible) { $0.name.replacing(/\ \(Disc \d+\)/, with: "") }
            .values.map { discs in
                let files = discs.sorted { ($0.tags.disc ?? 0) < ($1.tags.disc ?? 0) }
                let tags = files[0].tags
                let release = Release(files: files, title: displayTitle(tags.title), regions: tags.regions,
                                      languages: tags.languages.isEmpty ? implied(by: tags.regions) : tags.languages,
                                      isClone: false, revision: tags.revision ?? "",
                                      extraTags: tags.other.count)
                return Keyed(key: key(aliases[tags.title] ?? tags.title), release: release, bios: nil)
            }
    }

    // MARK: - Must-play games

    /// The console's must-play games that are in `games`, in the hand-made list's order
    /// (essentials.json, scripts/update-essentials.py).
    public static func essentials(_ games: [Game], platform: Platform) -> [Game] {
        let byId = Dictionary(games.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return (essentialTitles[platform.id] ?? []).compactMap { title in
            byId[platform.isArcade ? "arcade:" + (arcade.games[title]?.parent ?? title) : key(aliases[title] ?? title)]
        }
    }

    /// Platform id → No-Intro / Redump titles (zip names for arcade).
    static let essentialTitles: [String: [String]] = load("essentials", as: [String: [String]].self) ?? [:]

    // MARK: - Fan translations

    /// TOSEC files translated into the user's language ("Chrono Trigger (1995)(Square)(US)[tr fr Terminus].zip"),
    /// as extra releases of the game they translate. Bad dumps, hacks, trainers and overdumps stay out.
    /// They rank after an official release in that language (no region), before one in another language.
    private static func translationReleases(_ files: [CatalogFile], language: String) -> [Keyed] {
        let tag = "[tr \(language.lowercased())"
        return files.compactMap { file in
            guard file.name.contains(tag),
                  !["[b", "[h", "[t]", "[t ", "[o"].contains(where: file.name.contains) else { return nil }
            var title = file.name.firstRange(of: " (").map { String(file.name[..<$0.lowerBound]) } ?? file.name
            title = title.replacing(/\ (Rev \S+|v\d[\d.]*)$/, with: "")
            let release = Release(files: [file], title: displayTitle(title), regions: [], languages: [language],
                                  isClone: false, revision: "", extraTags: 1)
            return Keyed(key: key(aliases[title] ?? title), release: release, bios: nil)
        }
    }

    /// French → English No-Intro titles of the same game, e.g. "Pokemon - Version Emeraude".
    static let aliases: [String: String] = load("aliases-fr", as: [String: String].self) ?? [:]

    // MARK: - Arcade

    struct ArcadeEntry: Decodable {
        let title: String
        let parent: String?
        let bios: String?
        init(from decoder: any Decoder) throws {
            var c = try decoder.unkeyedContainer()
            title = try c.decode(String.self)
            parent = try c.decodeIfPresent(String.self)
            bios = try c.decodeIfPresent(String.self)
        }
    }

    struct ArcadeTitles: Decodable {
        let games: [String: ArcadeEntry]
        let bios: [String]
    }

    /// FinalBurn Neo's arcade DAT, reduced by scripts/update-arcade-titles.py.
    static let arcade: ArcadeTitles = load("fbneo-arcade", as: ArcadeTitles.self) ?? ArcadeTitles(games: [:], bios: [])
    /// MAME's arcade games FinalBurn Neo lacks, same shape (same script).
    static let mame: ArcadeTitles = load("mame-arcade", as: ArcadeTitles.self) ?? ArcadeTitles(games: [:], bios: [])

    static let arcadeRegions = ["World": "World", "Euro": "Europe", "Europe": "Europe", "US": "USA", "USA": "USA",
                                "Japan": "Japan", "Asia": "Asia", "Korea": "Korea", "Taiwan": "Taiwan", "Hong Kong": "Hong Kong"]

    private static func arcadeReleases(_ files: [CatalogFile]) -> [Keyed] {
        files.compactMap { file in
            let zip = file.name.replacing(/\.zip$/, with: "")
            let table = file.folder.hasPrefix("MAME/") ? mame : arcade
            guard let entry = table.games[zip] else { return nil }
            let lower = entry.title.lowercased()
            guard !["bootleg", "hack", "prototype", "input test", "test suite"].contains(where: lower.contains) else { return nil }
            // A clone under another name is a hack or a rename ("Hangly-Man" of "Puck Man"): only regional sets stay.
            // ponytail: so Pac-Man shows as its parent "Puck Man"; add an arcade alias table if that bothers someone.
            let parent = entry.parent.flatMap { table.games[$0] ?? arcade.games[$0] }
            if let parent, arcadeTitle(parent.title) != arcadeTitle(entry.title) { return nil }
            // "Street Fighter II: The World Warrior (World 910522)" → region "World".
            let paren = entry.title.firstMatch(of: /\(([^()]+)\)\s*$/).map { String($0.1) } ?? ""
            let regions = paren.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { arcadeRegions[String($0)] }
            let release = Release(files: [file], title: arcadeTitle(entry.title), regions: regions,
                                  languages: implied(by: regions), isClone: entry.parent != nil,
                                  revision: "", extraTags: 0)
            return Keyed(key: "arcade:" + (entry.parent ?? zip), release: release, bios: entry.bios ?? parent?.bios)
        }
    }

    /// "Metal Slug X - Super Vehicle-001 (NGM-2500 ~ NGH-2500)" → "Metal Slug X: Super Vehicle-001".
    static func arcadeTitle(_ description: String) -> String {
        displayTitle(description.firstRange(of: " (").map { String(description[..<$0.lowerBound]) } ?? description)
    }

    // MARK: - Ranking

    static let continent = ["France": "Europe", "Germany": "Europe", "Spain": "Europe", "Italy": "Europe",
                            "UK": "Europe", "Netherlands": "Europe", "Sweden": "Europe", "Scandinavia": "Europe",
                            "Portugal": "Europe", "Poland": "Europe", "Greece": "Europe", "Russia": "Europe",
                            "Canada": "USA"]

    static let regionLanguage = ["France": "Fr", "Germany": "De", "Spain": "Es", "Italy": "It", "Japan": "Ja",
                                 "Netherlands": "Nl", "Sweden": "Sv", "Korea": "Ko", "China": "Zh", "Taiwan": "Zh",
                                 "Hong Kong": "Zh", "Brazil": "Pt", "Portugal": "Pt", "Russia": "Ru"]

    static func implied(by regions: [String]) -> [String] {
        Array(Set(regions.map { regionLanguage[$0] ?? "En" })).sorted()
    }

    /// Lower is better: speaks the language, best region, original over clone, latest revision, fewest odd tags.
    private static func rank(_ r: Release, _ p: GamePreferences) -> Rank {
        let regionRank = r.regions.map { region -> Int in
            region == "World" ? 0 : p.regions.firstIndex(of: continent[region] ?? region) ?? p.regions.count
        }.min() ?? p.regions.count
        return Rank(language: r.languages.contains(p.language) ? 0 : 1, region: regionRank,
                    clone: r.isClone ? 1 : 0, revision: r.revision, extraTags: r.extraTags, name: r.files[0].name)
    }

    private struct Rank: Comparable {
        let language: Int, region: Int, clone: Int, revision: String, extraTags: Int, name: String
        static func < (a: Rank, b: Rank) -> Bool {
            if (a.language, a.region, a.clone) != (b.language, b.region, b.clone) {
                return (a.language, a.region, a.clone) < (b.language, b.region, b.clone)
            }
            if a.revision != b.revision {  // later revision first
                return a.revision.compare(b.revision, options: .numeric) == .orderedDescending
            }
            return (a.extraTags, a.name) < (b.extraTags, b.name)
        }
    }

    // MARK: - Helpers

    static func key(_ title: String) -> String { words(title).joined(separator: " ") }

    /// Lowercased words without accents: "Pokémon - Émeraude" → ["pokemon", "emeraude"].
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    private static func load<T: Decodable>(_ name: String, as type: T.Type) -> T? {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
