import Foundation

/// HTTP access to minerva-archive.org, rate limited (2 requests/s by default) and identified as Relic.
public struct MinervaClient: Sendable {
    private let session: URLSession
    private let limiter: RateLimiter
    private let userAgent: String

    public init(session: URLSession = .shared, requestsPerSecond: Double = 2, version: String = "0.1") {
        self.session = session
        self.limiter = RateLimiter(requestsPerSecond: requestsPerSecond)
        self.userAgent = "Relic/\(version)"
    }

    /// `path` is relative to the archive root ("" for the root, "No-Intro" …).
    public func browse(path: String) async throws -> [BrowseEntry] {
        try BrowsePage.parse(html: try await text(BrowsePage.url(path: path)))
    }

    public func rom(id: Int) async throws -> RomPage {
        try RomPage(html: try await text(RomPage.url(id: id)))
    }

    /// One page of results; `hasMore` is true when another page follows.
    public func search(_ query: String, offset: Int = 0) async throws -> (hits: [SearchHit], hasMore: Bool) {
        let hits = try SearchHit.parse(try await data(SearchHit.url(query: query, offset: offset)))
        return (Array(hits.prefix(SearchHit.pageSize)), hits.count > SearchHit.pageSize)
    }

    public func data(_ url: URL) async throws -> Data {
        try await limiter.wait()
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw MinervaError.http(status: status, url: url) }
        return data
    }

    private func text(_ url: URL) async throws -> String {
        String(decoding: try await data(url), as: UTF8.self)
    }
}
