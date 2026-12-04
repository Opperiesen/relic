import Foundation

/// One row of a `/browse/…` directory page.
public struct BrowseEntry: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        /// Path relative to the archive root, e.g. "No-Intro/Nintendo - Game Boy Advance".
        case folder(path: String)
        case file(romId: Int)
    }

    public let kind: Kind
    public let name: String
    /// Rounded size as displayed ("3.16 MB"). Exact sizes come from the torrent.
    public let sizeText: String
    /// Infohash of the torrent this entry belongs to.
    public let infohash: String?
}

public enum BrowsePage {
    public static func url(path: String) -> URL {
        var url = Minerva.baseURL.appending(path: "browse", directoryHint: .isDirectory)
        for component in path.split(separator: "/") {
            url.append(path: String(component), directoryHint: .isDirectory)
        }
        return url
    }

    public static func parse(html: String) throws -> [BrowseEntry] {
        let blocks = html.components(separatedBy: "<div class=\"entry\"").dropFirst()
        guard !blocks.isEmpty || html.contains("Directory") else {
            throw MinervaError.unexpectedPage("no directory entries")
        }
        return blocks.compactMap(entry)
    }

    private static func entry(_ block: String) -> BrowseEntry? {
        let size = block.firstMatch(of: /<span>([^<]*)<\/span>/).map { String($0.1) } ?? ""
        let infohash = block.firstMatch(of: /btih:([0-9a-fA-F]{40})/).map { String($0.1).lowercased() }

        if let m = block.firstMatch(of: /href="\/rom\?id=(\d+)"[^>]*>([^<]+)<\/a>/), let id = Int(m.1) {
            return BrowseEntry(kind: .file(romId: id), name: HTML.unescape(m.2), sizeText: size, infohash: infohash)
        }
        if let m = block.firstMatch(of: /href="\/browse\/(?:\.\/)?([^"]+)"[^>]*><strong>([^<]+)<\/strong>/) {
            let raw = HTML.unescape(m.1)
            let path = (raw.removingPercentEncoding ?? raw).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            let name = HTML.unescape(m.2).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            return BrowseEntry(kind: .folder(path: path), name: name, sizeText: size, infohash: infohash)
        }
        return nil
    }
}
