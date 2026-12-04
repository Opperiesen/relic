import Foundation
import Testing
@testable import MinervaKit

@Suite struct CatalogStoreTests {
    let gba = "No-Intro/Nintendo - Game Boy Advance"

    func storeWithGBA() throws -> CatalogStore {
        let store = try CatalogStore()
        try store.replaceListing(of: "No-Intro", with: BrowsePage.parse(html: fixtureText("browse-no-intro.html")))
        try store.replaceListing(of: gba, with: BrowsePage.parse(html: fixtureText("browse-gba.html")))
        return store
    }

    @Test func storesFoldersAndFiles() throws {
        let store = try storeWithGBA()
        let names = try store.folders(in: "No-Intro").map(\.name)
        #expect(names.first == "Acorn - Archimedes")
        let files = try store.files(in: gba)
        #expect(files.count == 6)
        #expect(files.contains { $0.romId == 2877412 && $0.path == "\(gba)/Advance Wars (Europe) (En,Fr,De,Es).zip" })
    }

    @Test func torrentAddsExactSizesAndIndex() throws {
        let store = try storeWithGBA()
        let files = try TorrentFileList.parse(Data(contentsOf: fixtureURL("gba.torrent")))
        let torrent = "Minerva_Myrient_v0.3/Minerva_Myrient - No-Intro - Nintendo - Game Boy Advance.torrent"
        #expect(try store.apply(torrent: torrent, files: files) == 6)

        let aw = try #require(try store.files(in: gba).first { $0.romId == 2877412 })
        #expect(aw.size == 3_315_902)
        #expect(aw.fileIndex == 158)
        #expect(aw.torrent == torrent)
    }

    @Test func relistingKeepsExactSizesAndDropsVanishedFiles() throws {
        let store = try storeWithGBA()
        try store.apply(torrent: "t", files: TorrentFileList.parse(Data(contentsOf: fixtureURL("gba.torrent"))))
        let entries = try BrowsePage.parse(html: fixtureText("browse-gba.html"))
        try store.replaceListing(of: gba, with: Array(entries.suffix(2)))

        let files = try store.files(in: gba)
        #expect(files.count == 2)
        #expect(files.allSatisfy { $0.size != nil })
    }

    @Test func searchMatchesWordPrefixes() throws {
        let store = try storeWithGBA()
        #expect(try store.search("adv war").map(\.romId) == [2877412])
        #expect(try store.search("   ").isEmpty)
    }

    @Test func listingExpiresAfterTTL() throws {
        let store = try CatalogStore()
        let day: TimeInterval = 86_400
        #expect(try store.needsListing(gba))
        try store.replaceListing(of: gba, with: [], at: Date(timeIntervalSince1970: 0))
        #expect(try !store.needsListing(gba, now: Date(timeIntervalSince1970: 6 * day)))
        #expect(try store.needsListing(gba, now: Date(timeIntervalSince1970: 8 * day)))
    }

    @Test func parsesBrowseSizes() {
        #expect(bytes(fromSizeText: "5.48 MB") == 5_746_196)
        #expect(bytes(fromSizeText: "1.94 KB") == 1986)
        #expect(bytes(fromSizeText: "12 B") == 12)
        #expect(bytes(fromSizeText: "") == nil)
        #expect(bytes(fromSizeText: "3 parsecs") == nil)
    }
}
