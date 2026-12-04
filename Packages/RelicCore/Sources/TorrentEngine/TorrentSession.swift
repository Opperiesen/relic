import Foundation
import RelicTorrent

public struct TorrentError: Error, CustomStringConvertible {
    public let description: String
}

public struct TorrentStatus: Sendable {
    public let wanted: Int64
    public let wantedDone: Int64
    public let uploaded: Int64
    public let downloadRate: Int
    public let uploadRate: Int
    public let peers: Int
    public let seeds: Int
    public let isFinished: Bool

    public var progress: Double { wanted > 0 ? Double(wantedDone) / Double(wanted) : 0 }
}

/// One libtorrent session. Thread-safe: the C facade locks internally.
public final class TorrentSession: @unchecked Sendable {
    private let raw: OpaquePointer

    /// `listenInterfaces` / `outgoingInterfaces` follow libtorrent syntax, e.g. "0.0.0.0:51413" or "utun3".
    public init(listenInterfaces: String? = nil, outgoingInterfaces: String? = nil) throws {
        guard let raw = rt_session_create(listenInterfaces, outgoingInterfaces) else {
            throw TorrentError(description: "could not create libtorrent session")
        }
        self.raw = raw
    }

    deinit { rt_session_destroy(raw) }

    /// Index of the file whose path in the torrent ends with `relativePath`
    /// (e.g. "Nintendo - Game Boy Advance/Advance Wars (Europe) (En,Fr,De,Es).zip").
    public static func fileIndex(in torrent: URL, endingWith relativePath: String) throws -> Int {
        try withError { rt_file_index(torrent.path, relativePath, $0, $1) }
    }

    /// Downloads only that file, written as `directory/<file name>`, then seeds it from there.
    public func addFile(at index: Int, of torrent: URL, to directory: URL) throws -> Int {
        try Self.withError { rt_add_file(raw, torrent.path, Int32(index), directory.path, $0, $1) }
    }

    public func status(of handle: Int) -> TorrentStatus? {
        var s = rt_status()
        guard rt_get_status(raw, Int32(handle), &s) == 0 else { return nil }
        return TorrentStatus(
            wanted: s.wanted, wantedDone: s.wanted_done, uploaded: s.uploaded,
            downloadRate: Int(s.download_rate), uploadRate: Int(s.upload_rate),
            peers: Int(s.peers), seeds: Int(s.seeds), isFinished: s.finished != 0
        )
    }

    private static func withError(_ body: (UnsafeMutablePointer<CChar>, Int) -> Int32) throws -> Int {
        var buffer = [CChar](repeating: 0, count: 512)
        let result = buffer.withUnsafeMutableBufferPointer { body($0.baseAddress!, $0.count) }
        guard result >= 0 else { throw TorrentError(description: String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)) }
        return Int(result)
    }
}
