import Foundation
import Testing
@testable import DeviceKit

@Test func sftpQuotingAndFolders() {
    let client = SFTPClient(target: SFTPTarget(host: "deck", user: "deck", root: "/home/deck"), password: nil,
                            knownHosts: URL(filePath: "/tmp/kh"))
    #expect(client.quote(#"Zelda "Minish" C:\x"#) == #""Zelda \"Minish\" C:\\x""#)
    #expect(client.absolute("Emulation/roms/gba") == "/home/deck/Emulation/roms/gba")
    // A password needs BatchMode off before -b, or ssh never asks for it.
    let withPassword = SFTPClient(target: SFTPTarget(host: "deck", user: "deck"), password: "x", knownHosts: URL(filePath: "/tmp/kh"))
    #expect(Array(withPassword.arguments(batch: "b").prefix(3)) == ["-o", "BatchMode=no", "-b"])
    #expect(withPassword.arguments(batch: "b").last == "deck@deck")
    #expect(!client.arguments(batch: "b").contains("BatchMode=no"))
    #expect(client.mkdirs(for: ["a/b/c", "a/d"]) ==
            ["-mkdir \"/home/deck/a\"", "-mkdir \"/home/deck/a/b\"", "-mkdir \"/home/deck/a/d\"", "-mkdir \"/home/deck/a/b/c\""])
}

/// Against a real OpenSSH server run as this user on 127.0.0.1:2299 (no system setting touched):
/// RELIC_LIVE=1 swift test --filter liveSFTP
@Test(.enabled(if: ProcessInfo.processInfo.environment["RELIC_LIVE"] == "1"))
func liveSFTPDetectsUploadsAndReads() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appending(path: "relic-sshd-\(UUID().uuidString)")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    func run(_ tool: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(filePath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        p.waitUntilExit()
    }
    try run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", dir.appending(path: "host").path])
    try run("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-f", dir.appending(path: "client").path])
    try fm.copyItem(at: dir.appending(path: "client.pub"), to: dir.appending(path: "authorized_keys"))
    let config = """
        Port 2299
        ListenAddress 127.0.0.1
        HostKey \(dir.appending(path: "host").path)
        AuthorizedKeysFile \(dir.appending(path: "authorized_keys").path)
        PidFile \(dir.appending(path: "sshd.pid").path)
        PasswordAuthentication no
        KbdInteractiveAuthentication no
        UsePAM no
        StrictModes no
        Subsystem sftp internal-sftp
        """
    try config.write(to: dir.appending(path: "sshd_config"), atomically: true, encoding: .utf8)
    let sshd = Process()
    sshd.executableURL = URL(filePath: "/usr/sbin/sshd")
    sshd.arguments = ["-D", "-f", dir.appending(path: "sshd_config").path]
    sshd.standardError = FileHandle.nullDevice
    try sshd.run()
    defer { sshd.terminate() }
    Thread.sleep(forTimeInterval: 1)

    // A Steam Deck's SD card with EmuDeck, and a save.
    let card = dir.appending(path: "media/SDCARD")
    try fm.createDirectory(at: card.appending(path: "Emulation/roms/gba"), withIntermediateDirectories: true)
    try fm.createDirectory(at: dir.appending(path: "media/OTHER CARD/DCIM"), withIntermediateDirectories: true)
    try fm.createDirectory(at: dir.appending(path: "media/MY GAMES/Emulation/roms"), withIntermediateDirectories: true)
    try fm.createDirectory(at: card.appending(path: "Emulation/saves/retroarch"), withIntermediateDirectories: true)
    try Data("save".utf8).write(to: card.appending(path: "Emulation/saves/retroarch/Golden Sun.srm"))

    var target = SFTPTarget(host: "127.0.0.1", user: NSUserName(), port: 2299)
    let probe = SFTPClient(target: target, password: nil, identity: dir.appending(path: "client"),
                           knownHosts: dir.appending(path: "known_hosts"))
    #expect(probe.check())
    #expect(try probe.home().hasPrefix("/"))
    let found = try #require(try DeviceProfile.detect(over: probe, roots: [dir.path, dir.appending(path: "media").path + "/*"]))
    #expect(found.profile.id == "emudeck")
    #expect(found.root == dir.appending(path: "media/MY GAMES").path)  // first card in name order, spaces fine
    #expect(try probe.existing([card.path + "/Emulation/roms", card.path + "/Emulation/nothing"]) == [card.path + "/Emulation/roms"])

    target.root = card.path
    let sftp = SFTPClient(target: target, password: nil, identity: dir.appending(path: "client"),
                          knownHosts: dir.appending(path: "known_hosts"))
    #expect((sftp.freeSpace() ?? 0) > 0)
    // Upload a staged copy, as DevicesModel does: folders are created on the way.
    let staging = dir.appending(path: "staging")
    try fm.createDirectory(at: staging.appending(path: "Emulation/roms/gba"), withIntermediateDirectories: true)
    try Data("rom".utf8).write(to: staging.appending(path: "Emulation/roms/gba/Advance Wars (Europe).zip"))
    try Data().write(to: staging.appending(path: "Emulation/roms/gba/._Advance Wars (Europe).zip"))
    try sftp.upload(staging)
    #expect(try Data(contentsOf: card.appending(path: "Emulation/roms/gba/Advance Wars (Europe).zip")) == Data("rom".utf8))
    #expect(!fm.fileExists(atPath: card.appending(path: "Emulation/roms/gba/._Advance Wars (Europe).zip").path))
    // The manifest round-trips; a missing file reads as nil.
    try sftp.write(Data("{}".utf8), to: ".relic/manifest.json")
    #expect(sftp.read(".relic/manifest.json") == Data("{}".utf8))
    #expect(sftp.read(".relic/nothing.json") == nil)
    // Saves come back to the Mac with their paths.
    let saves = dir.appending(path: "saves")
    try sftp.download(["Emulation/saves", "Emulation/missing"], into: saves)
    #expect(try Data(contentsOf: saves.appending(path: "Emulation/saves/retroarch/Golden Sun.srm")) == Data("save".utf8))
    try sftp.remove(["Emulation/roms/gba/Advance Wars (Europe).zip"])
    #expect(!fm.fileExists(atPath: card.appending(path: "Emulation/roms/gba/Advance Wars (Europe).zip").path))
}
