import Foundation

/// A file listed in a `.torrent`. `index` is the libtorrent file index (pad files count).
public struct TorrentFile: Sendable, Equatable {
    public let index: Int
    /// Path inside the torrent, without the torrent's root folder:
    /// "No-Intro/Nintendo - Game Boy Advance/Advance Wars (Europe) (En,Fr,De,Es).zip".
    public let path: String
    public let size: Int64
    public let isPadding: Bool
}

public enum TorrentFileList {
    /// Reads the file list of a v1 (or hybrid) multi-file torrent.
    public static func parse(_ data: Data) throws -> [TorrentFile] {
        var decoder = Bencode(bytes: [UInt8](data))
        guard case .dict(let root) = try decoder.value(),
              case .dict(let info) = root["info"],
              case .list(let files) = info["files"]
        else { throw MinervaError.unexpectedPage("not a multi-file torrent") }

        return try files.enumerated().map { index, entry in
            guard case .dict(let file) = entry,
                  case .int(let length) = file["length"],
                  case .list(let parts) = file["path"]
            else { throw MinervaError.unexpectedPage("bad file entry \(index)") }
            let path = parts.compactMap { if case .bytes(let b) = $0 { String(decoding: b, as: UTF8.self) } else { nil } }
            let isPad: Bool = if case .bytes(let attr) = file["attr"] { attr.contains(UInt8(ascii: "p")) } else { false }
            return TorrentFile(index: index, path: path.joined(separator: "/"), size: length, isPadding: isPad)
        }
    }
}

/// Minimal bencode reader: enough for a torrent's file list.
struct Bencode {
    indirect enum Value {
        case int(Int64), bytes([UInt8]), list([Value]), dict([String: Value])
    }

    let bytes: [UInt8]
    var pos = 0

    mutating func value() throws -> Value {
        guard pos < bytes.count else { throw MinervaError.unexpectedPage("truncated torrent") }
        switch bytes[pos] {
        case UInt8(ascii: "i"):
            pos += 1
            return .int(try integer(until: UInt8(ascii: "e")))
        case UInt8(ascii: "l"):
            pos += 1
            var items: [Value] = []
            while try peek() != UInt8(ascii: "e") { items.append(try value()) }
            pos += 1
            return .list(items)
        case UInt8(ascii: "d"):
            pos += 1
            var dict: [String: Value] = [:]
            while try peek() != UInt8(ascii: "e") {
                guard case .bytes(let key) = try value() else { throw MinervaError.unexpectedPage("bad torrent key") }
                dict[String(decoding: key, as: UTF8.self)] = try value()
            }
            pos += 1
            return .dict(dict)
        default:
            let length = Int(try integer(until: UInt8(ascii: ":")))
            guard length >= 0, pos + length <= bytes.count else { throw MinervaError.unexpectedPage("truncated torrent") }
            defer { pos += length }
            return .bytes(Array(bytes[pos..<pos + length]))
        }
    }

    private func peek() throws -> UInt8 {
        guard pos < bytes.count else { throw MinervaError.unexpectedPage("truncated torrent") }
        return bytes[pos]
    }

    private mutating func integer(until end: UInt8) throws -> Int64 {
        guard let stop = bytes[pos...].firstIndex(of: end),
              let n = Int64(String(decoding: bytes[pos..<stop], as: UTF8.self))
        else { throw MinervaError.unexpectedPage("bad integer in torrent") }
        pos = stop + 1
        return n
    }
}
