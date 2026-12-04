import Foundation

/// A file's detail page (`/rom?id=…`). The page embeds everything as JSON in `window.rom`.
public struct RomPage: Decodable, Sendable, Equatable {
    public let id: Int
    public let fullPath: String
    public let fileName: String
    public let size: Int64
    public let crc32: String
    public let md5: String
    public let sha1: String
    public let sha256: String
    /// Path of the folder torrent under `/assets/`.
    public let torrents: String
    /// Index of this file in that torrent (libtorrent file index).
    public let soId: Int
    public let magnet: String
    public let group: String
    public let console: String
    public let region: String

    public var torrentURL: URL {
        Minerva.baseURL.appending(path: "assets").appending(path: torrents)
    }

    public static func url(id: Int) -> URL {
        Minerva.baseURL.appending(path: "rom").appending(queryItems: [URLQueryItem(name: "id", value: String(id))])
    }

    public init(html: String) throws {
        guard let match = html.firstMatch(of: /window\.rom = (\{.*?\});\s*$/.anchorsMatchLineEndings()) else {
            throw MinervaError.unexpectedPage("window.rom not found")
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self = try decoder.decode(RomPage.self, from: Data(match.1.utf8))
    }
}

public enum MinervaError: Error, Equatable {
    case unexpectedPage(String)
    case http(status: Int, url: URL)
}
