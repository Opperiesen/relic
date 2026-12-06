import AppKit
import MinervaKit

/// Playing on the Mac itself: OpenEmu when it's installed, else RetroArch with a core it already has.
enum MacEmulators {
    static let openEmu = "org.openemu.OpenEmu"
    static let retroArch = ["com.libretro.dist.RetroArch", "com.libretro.RetroArch"]

    /// Libretro cores that play each console, best first (file names without "_libretro.dylib").
    static let cores: [String: [String]] = [
        "gb": ["gambatte", "sameboy", "mgba"], "gbc": ["gambatte", "sameboy", "mgba"], "gba": ["mgba", "vba_next"],
        "nes": ["mesen", "nestopia", "fceumm"], "fds": ["mesen", "fceumm"], "snes": ["snes9x", "bsnes"],
        "n64": ["mupen64plus_next", "parallel_n64"], "nds": ["melonds", "desmume"], "vb": ["mednafen_vb"],
        "pokemini": ["pokemini"], "gc": ["dolphin"], "wii": ["dolphin"],
        "psx": ["swanstation", "pcsx_rearmed", "mednafen_psx_hw"], "ps2": ["pcsx2"], "psp": ["ppsspp"],
        "sg1000": ["genesis_plus_gx"], "sms": ["genesis_plus_gx", "picodrive"], "md": ["genesis_plus_gx", "picodrive"],
        "32x": ["picodrive"], "gg": ["genesis_plus_gx"], "segacd": ["genesis_plus_gx", "picodrive"],
        "saturn": ["mednafen_saturn", "yabause"], "dc": ["flycast"],
        "pce": ["mednafen_pce_fast", "mednafen_pce"], "sgx": ["mednafen_supergrafx"], "pcecd": ["mednafen_pce_fast", "mednafen_pce"],
        "ngp": ["mednafen_ngp"], "ngpc": ["mednafen_ngp"], "neocd": ["neocd"],
        "a2600": ["stella"], "lynx": ["handy", "mednafen_lynx"], "jaguar": ["virtualjaguar"],
        "ws": ["mednafen_wswan"], "wsc": ["mednafen_wswan"], "coleco": ["gearcoleco", "bluemsx"], "arcade": ["fbneo", "mame"],
    ]

    enum Outcome: Equatable {
        case opened(String)
        /// RetroArch is there but has none of these cores.
        case missingCore([String])
        /// No emulator: the files are shown in the Finder.
        case shownInFinder
    }

    static func play(_ files: [URL], platform: Platform) async -> Outcome {
        let workspace = NSWorkspace.shared
        if let app = workspace.urlForApplication(withBundleIdentifier: openEmu) {
            _ = try? await workspace.open(files, withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
            return .opened("OpenEmu")
        }
        if let app = retroArch.lazy.compactMap({ workspace.urlForApplication(withBundleIdentifier: $0) }).first, let rom = files.first {
            let wanted = cores[platform.id] ?? []
            let folder = URL.applicationSupportDirectory.appending(path: "RetroArch/cores")
            guard let core = wanted.lazy.map({ folder.appending(path: "\($0)_libretro.dylib") })
                .first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { return .missingCore(wanted) }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.arguments = ["-L", core.path, rom.path]
            configuration.createsNewApplicationInstance = true
            _ = try? await workspace.openApplication(at: app, configuration: configuration)
            return .opened("RetroArch")
        }
        workspace.activateFileViewerSelecting(files)
        return .shownInFinder
    }
}
