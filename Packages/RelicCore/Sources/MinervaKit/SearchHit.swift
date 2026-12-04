import Foundation

/// One result of Minerva's search API (`/v1/api/rom/search`).
public struct SearchHit: Decodable, Sendable, Equatable {
    public let id: Int
    /// Relative to the archive root, without the leading "./".
    public let path: String
    /// File index in the folder torrent. Minerva sometimes returns null; the /rom page has it then.
    public let soId: Int?

    public var name: String { path.split(separator: "/").last.map(String.init) ?? path }
    public var folder: String { path.split(separator: "/").dropLast().joined(separator: "/") }

    enum CodingKeys: String, CodingKey { case id, fullPath, soId }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        soId = try c.decodeIfPresent(Int.self, forKey: .soId)
        let full = try c.decode(String.self, forKey: .fullPath)
        path = full.hasPrefix("./") ? String(full.dropFirst(2)) : full
    }

    /// The API returns up to 101 hits: the 101st only says there is a next page.
    public static let pageSize = 100

    public static func url(query: String, offset: Int = 0) -> URL {
        Minerva.baseURL.appending(path: "v1/api/rom/search").appending(queryItems: [
            URLQueryItem(name: "query", value: query.lowercased()),
            URLQueryItem(name: "offset", value: String(offset)),
        ])
    }

    public static func parse(_ data: Data) throws -> [SearchHit] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode([SearchHit].self, from: data)
    }
}
