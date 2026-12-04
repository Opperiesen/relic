import Foundation
import Testing
@testable import MinervaKit

/// Serves fixtures instead of minerva-archive.org and counts requests.
final class StubProtocol: URLProtocol {
    nonisolated(unsafe) static var routes: [String: Data] = [:]
    nonisolated(unsafe) static var hits: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        Self.hits.append(url.absoluteString)
        let body = Self.routes[url.absoluteString]
        let response = HTTPURLResponse(url: url, statusCode: body == nil ? 404 : 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite(.serialized) struct CatalogIndexerTests {
    let gba = "No-Intro/Nintendo - Game Boy Advance"

    func makeIndexer() throws -> (CatalogIndexer, URL) {
        StubProtocol.hits = []
        StubProtocol.routes = [
            BrowsePage.url(path: gba).absoluteString: Data(try fixtureText("browse-gba.html").utf8),
            RomPage.url(id: 2874734).absoluteString: Data(try fixtureText("rom-advance-wars.html").utf8),
            "https://minerva-archive.org/assets/Minerva_Myrient_v0.3/Minerva_Myrient%20-%20No-Intro%20-%20Nintendo%20-%20Game%20Boy%20Advance.torrent":
                try Data(contentsOf: fixtureURL("gba.torrent")),
        ]
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubProtocol.self]
        let cache = FileManager.default.temporaryDirectory.appending(path: "relic-\(UUID().uuidString)")
        let indexer = CatalogIndexer(
            store: try CatalogStore(),
            client: MinervaClient(session: URLSession(configuration: config), requestsPerSecond: 100),
            torrentCache: cache)
        return (indexer, cache)
    }

    @Test func syncIndexesFolderWithExactSizes() async throws {
        let (indexer, cache) = try makeIndexer()
        defer { try? FileManager.default.removeItem(at: cache) }

        try await indexer.sync(gba)

        let aw = try #require(try indexer.store.files(in: gba).first { $0.romId == 2877412 })
        #expect(aw.size == 3_315_902)
        #expect(aw.fileIndex == 158)
        #expect(StubProtocol.hits.count == 3)
    }

    @Test func secondSyncHitsNothing() async throws {
        let (indexer, cache) = try makeIndexer()
        defer { try? FileManager.default.removeItem(at: cache) }

        try await indexer.sync(gba)
        StubProtocol.hits = []
        try await indexer.sync(gba)
        #expect(StubProtocol.hits.isEmpty)
    }
}

/// Live Minerva (~3 MB). Opt-in: RELIC_NETWORK_TESTS=1.
@Test(.enabled(if: ProcessInfo.processInfo.environment["RELIC_NETWORK_TESTS"] == "1"))
func liveSyncOfGameBoyAdvance() async throws {
    let cache = FileManager.default.temporaryDirectory.appending(path: "relic-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: cache) }
    let indexer = CatalogIndexer(store: try CatalogStore(), torrentCache: cache)
    let gba = "No-Intro/Nintendo - Game Boy Advance"

    try await indexer.sync(gba)

    let files = try indexer.store.files(in: gba)
    print("indexed \(files.count) files, \(files.filter { $0.size != nil }.count) with exact size")
    #expect(files.count > 3000)
    #expect(files.allSatisfy { $0.size != nil && $0.fileIndex != nil })
    #expect(try indexer.store.search("golden sun").isEmpty == false)
}
