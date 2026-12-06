import Foundation

/// What a game sheet says besides the title: year, genre, who made it, and for some consoles a summary.
public struct GameInfo: Codable, Sendable, Equatable {
    public var year: String?
    public var genre: String?
    public var developer: String?
    public var publisher: String?
    /// English; only PlayStation, PS2 and PSP have one in libretro-database.
    public var summary: String?

    public init(year: String? = nil, genre: String? = nil, developer: String? = nil, publisher: String? = nil,
                summary: String? = nil) {
        self.year = year
        self.genre = genre
        self.developer = developer
        self.publisher = publisher
        self.summary = summary
    }
}

/// Game sheets from libretro-database (no account, no key): one `.dat` per field and console
/// (`metadat/genre/Nintendo - Game Boy Advance.dat`…), plus a full one for Sony consoles. Entries are keyed
/// by the No-Intro / Redump name, so they line up with Minerva's files. Cached 30 days per console.
public struct GameInfoSource: Sendable {
    static let base = URL(string: "https://raw.githubusercontent.com/libretro/libretro-database/master/metadat")!
    static let fields = ["genre", "releaseyear", "developer", "publisher"]

    private let session: URLSession
    private let cache: URL

    public init(cacheDirectory: URL, session: URLSession = .shared) {
        self.session = session
        self.cache = cacheDirectory
    }

    /// Sheets of every game of the console, keyed by `GameInfoSource.key(_:)`.
    public func table(for platform: Platform, ttl: TimeInterval = 30 * 86_400) async -> [String: GameInfo] {
        let file = cache.appending(path: "info-\(platform.id).json")
        if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           Date.now.timeIntervalSince(date) < ttl,
           let cached = try? JSONDecoder().decode([String: GameInfo].self, from: Data(contentsOf: file)) {
            return cached
        }
        let name = platform.thumbnailRepo.replacingOccurrences(of: "_", with: " ")
        guard !name.isEmpty else { return [:] }
        var urls = Self.fields.map { Self.base.appending(path: $0).appending(path: name + ".dat") }
        urls.append(Self.base.appending(path: name + ".dat"))
        var table: [String: GameInfo] = [:]
        for url in urls {
            guard let (data, response) = try? await session.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            Self.merge(String(decoding: data, as: UTF8.self), into: &table)
        }
        guard !table.isEmpty else { return [:] }
        try? FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        try? JSONEncoder().encode(table).write(to: file, options: .atomic)
        return table
    }

    /// The sheet of the game's best release, else of any other release, else of any edition with the same title.
    public static func info(for game: Game, in table: [String: GameInfo]) -> GameInfo? {
        let files = game.releases.lazy.flatMap(\.files)
        return files.compactMap { table[key($0.name)] }.first ?? files.compactMap { table[titleKey($0.name)] }.first
    }

    /// Reads a clrmamepro `.dat` and adds what it says about each game. A game is named by its `comment`,
    /// `name` or its ROM's name, written with ":" or " - " depending on the file: `key` ignores both.
    static func merge(_ dat: String, into table: inout [String: GameInfo]) {
        for block in ("\n" + dat).components(separatedBy: "\ngame (").dropFirst() {
            var values: [String: String] = [:]
            var romName: String?
            for line in block.split(separator: "\n") {
                guard let m = line.firstMatch(of: /^\t+(\w+) "(.*)"\s*\)?\s*$/) else {
                    if romName == nil, let r = line.firstMatch(of: /rom \( name "([^"]+)"/) ?? line.firstMatch(of: /^\t+name "([^"]+)"/) {
                        romName = String(r.1)
                    }
                    continue
                }
                let field = String(m.1)
                // Inside "rom ( … )" a name is the file's; the first one at game level is the game's.
                if values[field] == nil { values[field] = String(m.2) }
            }
            let names = [values["comment"], values["name"], romName].compactMap(\.self)
            guard !names.isEmpty else { continue }
            for name in Set(names.map(key) + names.map(titleKey)) {
                var info = table[name] ?? GameInfo()
                info.year = info.year ?? values["releaseyear"]
                info.genre = info.genre ?? values["genre"]
                info.developer = info.developer ?? values["developer"]
                info.publisher = info.publisher ?? values["publisher"]
                info.summary = info.summary ?? values["description"].flatMap { $0 == values["name"] ? nil : $0 }
                table[name] = info
            }
        }
    }

    /// "007: NightFire (USA, Europe) (En,Fr,De).zip" and "007 - NightFire (USA, Europe) (En,Fr,De)" → the same key;
    /// "(Disc 1 of 3)" counts as "(Disc 1)".
    public static func key(_ name: String) -> String {
        simple(ArchiveSource.stem(of: name).replacing(/\ of \d+\)/, with: ")"))
    }

    /// The title alone, any edition: "t:goldensun".
    static func titleKey(_ name: String) -> String {
        let stem = ArchiveSource.stem(of: name)
        return "t:" + simple(stem.firstRange(of: " (").map { String(stem[..<$0.lowerBound]) } ?? stem)
    }

    private static func simple(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(Character.init))
    }
}

extension GameCatalog {
    /// In-game screenshots from libretro-thumbnails, named like the box art: the title screen's candidates,
    /// then the gameplay's, each best release first.
    public static func screenshotURLs(for game: Game, on platform: Platform) -> [[URL]] {
        let covers = coverURLs(for: game, on: platform)
        return ["Named_Titles", "Named_Snaps"].map { folder in
            covers.map { cover in
                cover.deletingLastPathComponent().deletingLastPathComponent()
                    .appending(path: folder).appending(path: cover.lastPathComponent)
            }
        }
    }
}
