import Foundation
import Testing
@testable import MinervaKit

private let gba = Platform.all.first { $0.id == "gba" }!

private func entry(_ name: String) -> BrowseEntry {
    BrowseEntry(kind: .file(romId: 1), name: name, sizeText: "1 MB", infohash: nil)
}

/// A local index with fresh GBA listings (no network needed) and an empty cache folder.
private func setUp() throws -> (Catalog, CatalogStore, URL, (String) -> Catalog) {
    let store = try CatalogStore()
    try store.replaceListing(of: gba.folders[0], with: [entry("Golden Sun (Europe).zip"), entry("Advance Wars (Europe) (En,Fr,De,Es).zip")])
    for path in gba.translations { try store.replaceListing(of: path, with: []) }
    let indexer = CatalogIndexer(store: store, torrentCache: FileManager.default.temporaryDirectory)
    let cache = FileManager.default.temporaryDirectory.appending(path: "relic-catalog-\(UUID().uuidString)")
    let make = { (version: String) in Catalog(indexer: indexer, cacheDirectory: cache, version: version) }
    return (make("1"), store, cache, make)
}

@Test func secondLaunchReadsTheSavedGames() async throws {
    let (catalog, _, cache, make) = try setUp()
    defer { try? FileManager.default.removeItem(at: cache) }
    let french = GamePreferences(language: "Fr")
    #expect(await catalog.cached(gba, preferences: french) == nil)
    let first = try await catalog.games(for: gba, preferences: french)
    #expect(first.games.map(\.title) == ["Advance Wars", "Golden Sun"])
    // A new launch (new Catalog, same folder) answers from disk, identically.
    let saved = await make("1").cached(gba, preferences: french)
    #expect(saved == first)
    #expect(try await make("1").games(for: gba, preferences: french) == first)
}

@Test func savedGamesAreDroppedWhenListingsPreferencesOrVersionChange() async throws {
    let (catalog, store, cache, make) = try setUp()
    defer { try? FileManager.default.removeItem(at: cache) }
    let french = GamePreferences(language: "Fr")
    let first = try await catalog.games(for: gba, preferences: french)

    #expect(await catalog.cached(gba, preferences: GamePreferences(language: "En")) == nil)
    #expect(await make("2").cached(gba, preferences: french) == nil)

    // A new listing (later date) with one more game: the saved copy no longer applies.
    try store.replaceListing(of: gba.folders[0], with: [entry("Golden Sun (Europe).zip"), entry("Advance Wars (Europe) (En,Fr,De,Es).zip"),
                                                       entry("Metroid Fusion (Europe) (En,Fr,De,Es,It).zip")], at: .now.addingTimeInterval(60))
    #expect(await catalog.cached(gba, preferences: french) == nil)
    let second = try await catalog.games(for: gba, preferences: french)
    #expect(second.key != first.key)
    #expect(second.games.count == 3)
}
