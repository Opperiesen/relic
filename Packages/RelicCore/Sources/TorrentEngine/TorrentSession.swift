import Foundation
import RelicTorrent

public struct TorrentError: Error, CustomStringConvertible {
    public let description: String
}

/// Torrent-level numbers (a Minerva torrent holds many files; we only download some).
public struct TorrentStatus: Sendable, Equatable {
    public let totalDone: Int64
    public let uploaded: Int64
    public let downloadRate: Int
    public let uploadRate: Int
    public let peers: Int
    public let seeds: Int
    public let isPaused: Bool
    public let hasError: Bool
}

public struct FileProgress: Sendable, Equatable {
    public let done: Int64
    public let size: Int64
    public var isComplete: Bool { size > 0 && done >= size }
    public var fraction: Double { size > 0 ? Double(done) / Double(size) : 0 }
}

/// One libtorrent session. Thread-safe: the C facade locks internally.
/// Torrents are identified by their infohash (40 hex characters).
public final class TorrentSession: @unchecked Sendable {
    private let raw: OpaquePointer

    /// `resumeDirectory`: torrents saved there by `saveResumeData` are re-added now.
    /// Interfaces follow libtorrent syntax: listen "utun3:6881", outgoing "utun3"; nil = all interfaces.
    public init(resumeDirectory: URL? = nil, listenInterfaces: String? = nil, outgoingInterfaces: String? = nil) throws {
        guard let raw = rt_session_create(resumeDirectory?.path, listenInterfaces, outgoingInterfaces) else {
            throw TorrentError(description: "could not create libtorrent session")
        }
        self.raw = raw
    }

    deinit { rt_session_destroy(raw) }

    public func setInterfaces(listen: String?, outgoing: String?) {
        rt_set_interfaces(raw, listen, outgoing)
    }

    /// Bytes per second; 0 = unlimited.
    public func setRateLimits(download: Int, upload: Int) {
        rt_set_rate_limits(raw, Int32(clamping: download), Int32(clamping: upload))
    }

    /// Pauses every transfer at once (kill switch).
    public func setPaused(_ paused: Bool) {
        rt_set_session_paused(raw, paused ? 1 : 0)
    }

    /// Index of the file whose path in the torrent ends with `relativePath`.
    public static func fileIndex(in torrent: URL, endingWith relativePath: String) throws -> Int {
        try withError { rt_file_index(torrent.path, relativePath, $0, $1) }
    }

    /// Downloads file `index` of `torrent` to `destination` (absolute). Returns the torrent id.
    @discardableResult
    public func want(file index: Int, of torrent: URL, to destination: URL) throws -> String {
        var id = [CChar](repeating: 0, count: 41)
        _ = try Self.withError { rt_want_file(raw, torrent.path, Int32(index), destination.path, &id, $0, $1) }
        return String(decoding: id.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
    }

    public func unwant(file index: Int, in torrent: String) {
        _ = rt_unwant_file(raw, torrent, Int32(index))
    }

    public func move(file index: Int, in torrent: String, to destination: URL) {
        _ = rt_rename_file(raw, torrent, Int32(index), destination.path)
    }

    public func progress(of index: Int, in torrent: String) -> FileProgress? {
        var done: Int64 = 0, size: Int64 = 0
        guard rt_get_file_progress(raw, torrent, Int32(index), &done, &size) == 0 else { return nil }
        return FileProgress(done: done, size: size)
    }

    public func status(of torrent: String) -> TorrentStatus? {
        var s = rt_status()
        guard rt_get_status(raw, torrent, &s) == 0 else { return nil }
        return TorrentStatus(
            totalDone: s.total_done, uploaded: s.uploaded,
            downloadRate: Int(s.download_rate), uploadRate: Int(s.upload_rate),
            peers: Int(s.peers), seeds: Int(s.seeds), isPaused: s.paused != 0, hasError: s.error != 0)
    }

    public func setPaused(_ paused: Bool, torrent: String) {
        _ = rt_set_torrent_paused(raw, torrent, paused ? 1 : 0)
    }

    /// Forgets the torrent; downloaded files stay on disk.
    public func remove(torrent: String) {
        _ = rt_remove_torrent(raw, torrent)
    }

    /// Writes resume data for every torrent. Returns how many were saved.
    @discardableResult
    public func saveResumeData(timeout: Duration = .seconds(5)) -> Int {
        Int(rt_save_resume(raw, Int32(timeout.components.seconds * 1000)))
    }

    private static func withError(_ body: (UnsafeMutablePointer<CChar>, Int) -> Int32) throws -> Int {
        var buffer = [CChar](repeating: 0, count: 512)
        let result = buffer.withUnsafeMutableBufferPointer { body($0.baseAddress!, $0.count) }
        guard result >= 0 else { throw TorrentError(description: String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)) }
        return Int(result)
    }
}
