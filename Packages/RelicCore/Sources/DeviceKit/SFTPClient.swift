import Foundation

/// A console reached over the network with SFTP (Steam Deck, Linux, an Android SFTP server app).
public struct SFTPTarget: Codable, Sendable, Hashable {
    public var host: String
    public var user: String
    public var port: Int
    /// Remote folder that plays the SD card's role: profile paths are relative to it.
    public var root: String

    public init(host: String, user: String, port: Int = 22, root: String = "") {
        self.host = host
        self.user = user
        self.port = port
        self.root = root
    }

    public var id: String { "sftp://\(user)@\(host):\(port)" }
}

public enum SFTPError: Error, Equatable, CustomStringConvertible {
    case unreachable(String)
    case failed(String)

    public var description: String {
        switch self {
        case .unreachable(let output): "Couldn’t connect: \(output)"
        case .failed(let output): "SFTP failed: \(output)"
        }
    }
}

/// Runs macOS's own `/usr/bin/sftp` in batch mode: no shell needed on the other side (Android SFTP apps
/// have none), nothing to install on the Mac. The password goes through SSH_ASKPASS from memory;
/// tests use a key instead. Host keys are remembered in Relic's own known_hosts.
public struct SFTPClient: Sendable {
    public let target: SFTPTarget
    let password: String?
    let identity: URL?
    let knownHosts: URL

    public init(target: SFTPTarget, password: String?, identity: URL? = nil, knownHosts: URL) {
        self.target = target
        self.password = password
        self.identity = identity
        self.knownHosts = knownHosts
    }

    // MARK: Operations

    /// True when the server answers and accepts the login.
    public func check() -> Bool { (try? batch(["pwd"])) != nil }

    /// The login's home folder.
    public func home() throws -> String {
        let out = try batch(["pwd"])
        guard let line = out.split(separator: "\n").first(where: { $0.contains("Remote working directory:") }) else {
            throw SFTPError.failed(out)
        }
        return line.split(separator: ":", maxSplits: 1)[1].trimmingCharacters(in: .whitespaces)
    }

    /// Which of `paths` exist (absolute, no globs). Each parent folder is listed once: sftp prints a plain
    /// folder's entries reliably, while a path or a glob that names one folder prints that folder's content.
    public func existing(_ paths: [String]) throws -> Set<String> {
        let parents = Array(Set(paths.map { ($0 as NSString).deletingLastPathComponent })).sorted()
        let names = try entries(of: parents)
        return Set(paths.filter { path in
            names[(path as NSString).deletingLastPathComponent]?.contains((path as NSString).lastPathComponent) ?? false
        })
    }

    /// Entry names of each folder (missing folders: none), in one connection.
    public func entries(of folders: [String]) throws -> [String: Set<String>] {
        guard !folders.isEmpty else { return [:] }
        // sftp echoes each command before its output: that says which folder the next lines belong to.
        let out = try batch(folders.map { "-ls -1a \(quote($0))" })
        var result: [String: Set<String>] = [:]
        var current: String?
        for line in out.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) {
            if line.hasPrefix("sftp> ") {
                current = folders.first { line == "sftp> -ls -1a \(quote($0))" }
                continue
            }
            guard let folder = current else { continue }
            let trimmed = line.hasSuffix("/") ? String(line.dropLast()) : line
            let name = trimmed.split(separator: "/").last.map(String.init) ?? trimmed
            if name != "." && name != ".." { result[folder, default: []].insert(name) }
        }
        return result
    }

    /// Free bytes under the root, when the server supports it (OpenSSH does).
    public func freeSpace() -> Int64? {
        guard let out = try? batch(["df \(quote(target.root))"]) else { return nil }
        // "        Size         Used        Avail       (root)    %Capacity" then the numbers, in KiB.
        let numbers = out.split(separator: "\n").last { $0.contains("%") && $0.first?.isWhitespace ?? false }?
            .split(separator: " ").compactMap { Int64($0) }
        return numbers.flatMap { $0.count >= 3 ? $0[2] * 1024 : nil }
    }

    /// A file's content, nil when it doesn't exist.
    public func read(_ path: String) -> Data? {
        let local = FileManager.default.temporaryDirectory.appending(path: "relic-sftp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: local) }
        guard (try? batch(["get \(quote(absolute(path))) \(quote(local.path))"])) != nil else { return nil }
        return try? Data(contentsOf: local)
    }

    public func write(_ data: Data, to path: String) throws {
        let local = FileManager.default.temporaryDirectory.appending(path: "relic-sftp-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: local) }
        try data.write(to: local)
        try batch(mkdirs(for: [(path as NSString).deletingLastPathComponent]) + ["put \(quote(local.path)) \(quote(absolute(path)))"])
    }

    /// Sends every file under `folder` to the same relative paths under the root, creating folders as needed.
    public func upload(_ folder: URL) throws {
        let fm = FileManager.default
        let base = folder.standardizedFileURL.path + "/"
        let files = (fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])?.compactMap { $0 as? URL } ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .map { String($0.standardizedFileURL.path.dropFirst(base.count)) }
            .filter { !$0.split(separator: "/").contains { $0.hasPrefix("._") || $0 == ".DS_Store" } }
        guard !files.isEmpty else { return }
        let dirs = Set(files.map { ($0 as NSString).deletingLastPathComponent }).filter { !$0.isEmpty }
        try batch(mkdirs(for: Array(dirs)) + files.map { "put \(quote(base + $0)) \(quote(absolute($0)))" })
    }

    /// Copies remote folders (relative to the root) into `local`, keeping their paths. Missing ones are skipped.
    public func download(_ folders: [String], into local: URL) throws {
        var commands: [String] = []
        for folder in folders {
            let target = local.appending(path: folder).deletingLastPathComponent()
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            commands.append("-get -R \(quote(absolute(folder))) \(quote(target.path))")
        }
        guard !commands.isEmpty else { return }
        try batch(commands)
    }

    public func remove(_ paths: [String]) throws {
        guard !paths.isEmpty else { return }
        try batch(paths.map { "-rm \(quote(absolute($0)))" })
    }

    // MARK: Plumbing

    func absolute(_ path: String) -> String {
        guard !path.hasPrefix("/") else { return path }
        return target.root.isEmpty ? path : (target.root as NSString).appendingPathComponent(path)
    }

    /// "mkdir" for every level of every folder, parents first; errors (already there) ignored.
    func mkdirs(for folders: [String]) -> [String] {
        var levels = Set<String>()
        for folder in folders {
            var parts: [Substring] = []
            for part in folder.split(separator: "/") {
                parts.append(part)
                levels.insert(parts.joined(separator: "/"))
            }
        }
        return levels.sorted { ($0.count, $0) < ($1.count, $1) }.map { "-mkdir \(quote(absolute($0)))" }
    }

    /// sftp's batch syntax: double quotes, with quotes and backslashes escaped.
    func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    func arguments(batch script: String) -> [String] {
        // With -b, sftp turns ssh's BatchMode on, which never asks for a password: ssh keeps the first value
        // it reads, so this one, placed first, wins.
        var args = (identity == nil && password != nil ? ["-o", "BatchMode=no"] : [])
            + ["-b", script, "-P", String(target.port), "-o", "StrictHostKeyChecking=accept-new",
               "-o", "UserKnownHostsFile=\(knownHosts.path)", "-o", "ConnectTimeout=8", "-o", "ServerAliveInterval=15"]
        if let identity {
            args += ["-i", identity.path, "-o", "IdentitiesOnly=yes", "-o", "PreferredAuthentications=publickey"]
        } else if password != nil {
            args += ["-o", "PreferredAuthentications=password,keyboard-interactive", "-o", "PubkeyAuthentication=no",
                     "-o", "NumberOfPasswordPrompts=1"]
        }
        return args + ["\(target.user)@\(target.host)"]
    }

    @discardableResult
    func batch(_ commands: [String]) throws -> String {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appending(path: "relic-sftp-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }
        let script = work.appending(path: "batch")
        try commands.joined(separator: "\n").write(to: script, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/sftp")
        let args = arguments(batch: script.path)
        var env = ProcessInfo.processInfo.environment
        if identity == nil, let password {
            // ssh asks this script for the password; it reads it from the environment, never from disk.
            let askpass = work.appending(path: "askpass")
            try "#!/bin/sh\nprintf '%s\\n' \"$RELIC_SFTP_PASSWORD\"\n".write(to: askpass, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: askpass.path)
            env["SSH_ASKPASS"] = askpass.path
            env["SSH_ASKPASS_REQUIRE"] = "force"
            env["RELIC_SFTP_PASSWORD"] = password
        }
        try fm.createDirectory(at: knownHosts.deletingLastPathComponent(), withIntermediateDirectories: true)
        process.arguments = args
        process.environment = env
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let output = out.fileHandleForReading.readDataToEndOfFile()
        let error = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: output, as: UTF8.self)
        guard process.terminationStatus == 0 else {
            let message = String(decoding: error, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            if message.contains("Connection") || message.contains("timed out") || message.contains("Permission denied")
                || message.contains("resolve") {
                throw SFTPError.unreachable(message)
            }
            throw SFTPError.failed(message.isEmpty ? text : message)
        }
        return text
    }
}

extension DeviceProfile {
    /// Folders where a network console may keep its games: the login's home, the Steam Deck's SD card
    /// mounts, Android's shared storage.
    public static func candidateRoots(home: String) -> [String] {
        [home, "/run/media/mmcblk0p1", "/run/media/deck/*", "/run/media/*", "/storage/emulated/0", "/sdcard", "/"]
    }

    /// The first profile whose markers are all under one of the roots, and that root. A root ending in "/*"
    /// stands for each folder in it.
    public static func detect(over sftp: SFTPClient, roots: [String], among profiles: [DeviceProfile] = builtIn)
        throws -> (profile: DeviceProfile, root: String)? {
        let globs = roots.filter { $0.hasSuffix("/*") }.map { String($0.dropLast(2)) }
        let listed = try sftp.entries(of: globs)
        let expanded = roots.flatMap { root -> [String] in
            guard root.hasSuffix("/*") else { return [root] }
            return (listed[String(root.dropLast(2))] ?? []).sorted().map { String(root.dropLast(2)) + "/" + $0 }
        }
        var paths: [String] = []
        for root in expanded { for profile in profiles { for marker in profile.markers { paths.append(join(root, marker)) } } }
        let found = try sftp.existing(paths)
        for root in expanded {
            for profile in profiles where !profile.markers.isEmpty && profile.markers.allSatisfy({ found.contains(join(root, $0)) }) {
                return (profile, root)
            }
        }
        return nil
    }

    static func join(_ root: String, _ path: String) -> String {
        root.isEmpty || root == "/" ? "/" + path : root + "/" + path
    }
}
