import Foundation

/// Finds games by title across every console, without the caller knowing how.
///
/// Interface: hand it each console's games when they're ready (`update`), ask it with what the user typed
/// (`search`). Matching: every typed word starts a word of the game's titles (any edition, or the
/// French/English alias), accents and case ignored; when that finds fewer than `typoThreshold` games,
/// one typo per word of 4+ letters is tolerated too. Ranking: exact matches before typo ones; then a console
/// the user plays, a title that starts with the query, a must-play, a shorter title, alphabetical order.
///
/// Implementation: per console, the sorted list of distinct title words and, for each word, the games
/// that have it; a prefix is a binary search, a typo a scan of distinct words (thousands), never of games.
public actor GameSearch {
    public struct Hit: Sendable, Hashable {
        public let platform: String
        public let game: Game.ID
    }

    struct Entry {
        let id: Game.ID
        /// Display title, for the final ordering.
        let title: String
        /// Normalised words of the best title, joined by spaces: "starts with the query" is checked on it.
        let key: String
        let essential: Bool
    }

    struct Index {
        var entries: [Entry] = []
        /// Distinct words, sorted; `postings[i]` lists the entries holding `words[i]`.
        var words: [String] = []
        /// The same words as UTF-8, for typo checks without allocating.
        var bytes: [[UInt8]] = []
        var postings: [[Int]] = []

        init(games: [Game], essentials: Set<Game.ID>) {
            var byWord: [String: [Int]] = [:]
            for (n, game) in games.enumerated() {
                entries.append(Entry(id: game.id, title: game.title, key: GameCatalog.words(game.title).joined(separator: " "),
                                     essential: essentials.contains(game.id)))
                var seen = Set<String>()
                for title in GameSearch.titles(of: game) {
                    for word in GameCatalog.words(title) where seen.insert(word).inserted { byWord[word, default: []].append(n) }
                }
            }
            words = byWord.keys.sorted()
            bytes = words.map { Array($0.utf8) }
            postings = words.map { byWord[$0]! }
        }

        /// Entries holding a word that starts with `prefix`.
        func withPrefix(_ prefix: String) -> Set<Int> {
            var lo = 0, hi = words.count
            while lo < hi {
                let mid = (lo + hi) / 2
                if words[mid] < prefix { lo = mid + 1 } else { hi = mid }
            }
            var found = Set<Int>()
            while lo < words.count, words[lo].hasPrefix(prefix) {
                found.formUnion(postings[lo])
                lo += 1
            }
            return found
        }

        /// Entries holding a word that starts with `typed` give or take one typo.
        /// Same rule as `GameCatalog.isTypo`: a prefix of the word, one character longer or shorter, is at most one
        /// edit away.
        func withTypo(_ typed: String) -> Set<Int> {
            guard typed.count >= 4 else { return withPrefix(typed) }
            let t = Array(typed.utf8)
            var found = Set<Int>()
            for (i, word) in bytes.enumerated() where word.count >= t.count - 1 {
                for n in (t.count - 1)...(t.count + 1) where n <= word.count {
                    if GameSearch.oneEditAway(t[...], word[..<n]) {
                        found.formUnion(postings[i])
                        break
                    }
                }
            }
            return found
        }
    }

    public static let typoThreshold = 20

    private var indexes: [String: Index] = [:]

    public init() {}

    /// Replaces a console's games in the index.
    public func update(_ platform: Platform, games: [Game]) {
        let essentials = Set(GameCatalog.essentials(games, platform: platform).map(\.id))
        indexes[platform.id] = Index(games: games, essentials: essentials)
    }

    /// Games matching `text`, best first, at most `limit`. `platform` limits the search to one console;
    /// `preferred` consoles (the user's) rank first.
    public func search(_ text: String, in platform: String? = nil, preferred: Set<String> = [], limit: Int = 200) -> [Hit] {
        let typed = GameCatalog.words(text)
        guard !typed.isEmpty else { return [] }
        let query = typed.joined(separator: " ")
        let scope = platform.map { id in indexes.filter { $0.key == id } } ?? indexes

        // Each hit's rank is computed once; the sort then only compares integers and plain strings.
        struct Ranked { let rank: Int; let key: String; let hit: Hit }
        func ranked(_ id: String, _ entry: Entry, typo: Bool) -> Ranked {
            // A console the user can play comes first: an edition they can't run is no top result.
            let rank = (typo ? 16 : 0) + (preferred.contains(id) ? 0 : 8) + (entry.key.hasPrefix(query) ? 0 : 4)
                + (entry.essential ? 0 : 2)
            return Ranked(rank: rank * 1_000 + min(entry.key.count, 999), key: entry.key, hit: Hit(platform: id, game: entry.id))
        }
        var results: [Ranked] = []
        var exactIds: [String: Set<Int>] = [:]
        for (id, index) in scope {
            let found = Self.intersect(typed.map { index.withPrefix($0) })
            exactIds[id] = found
            for n in found { results.append(ranked(id, index.entries[n], typo: false)) }
        }
        if results.count < Self.typoThreshold {
            for (id, index) in scope {
                let exactHere = exactIds[id] ?? []
                for n in Self.intersect(typed.map { index.withTypo($0) }) where !exactHere.contains(n) {
                    results.append(ranked(id, index.entries[n], typo: true))
                }
            }
        }
        results.sort { $0.rank != $1.rank ? $0.rank < $1.rank : $0.key < $1.key }
        return results.prefix(limit).map(\.hit)
    }

    /// Every title a game answers to: each edition's, and the other-language title of an aliased game.
    static func titles(of game: Game) -> [String] {
        var titles = Set(game.releases.map(\.title))
        for release in game.releases {
            let raw = release.files[0].tags.title
            if let english = GameCatalog.aliases[raw] { titles.insert(english) }
            if let french = frenchTitles[raw] { titles.formUnion(french) }
        }
        return Array(titles)
    }

    /// English No-Intro title → its French aliases.
    static let frenchTitles: [String: [String]] = Dictionary(grouping: GameCatalog.aliases, by: \.value).mapValues { $0.map(\.key) }

    /// At most one insertion, deletion or substitution between the two.
    static func oneEditAway(_ a: ArraySlice<UInt8>, _ b: ArraySlice<UInt8>) -> Bool {
        if abs(a.count - b.count) > 1 { return false }
        var i = a.startIndex, j = b.startIndex, edited = false
        while i < a.endIndex && j < b.endIndex {
            if a[i] == b[j] { i += 1; j += 1; continue }
            if edited { return false }
            edited = true
            if a.count > b.count { i += 1 } else if a.count < b.count { j += 1 } else { i += 1; j += 1 }
        }
        return !edited || (i == a.endIndex && j == b.endIndex)
    }

    static func intersect(_ sets: [Set<Int>]) -> Set<Int> {
        guard var result = sets.min(by: { $0.count < $1.count }) else { return [] }
        for set in sets where result.count > 0 { result.formIntersection(set) }
        return result
    }
}
