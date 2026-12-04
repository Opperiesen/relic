import Foundation

/// A console as a beginner names it, mapped to the Minerva folders that hold its games.
/// No-Intro covers cartridges, Redump discs; the user never sees which.
public struct Platform: Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let maker: String
    /// Minerva folder paths, best source first.
    public let folders: [String]

    public var isArcade: Bool { id == "arcade" }

    public static func platform(forFolder folder: String) -> Platform? {
        all.first { $0.folders.contains(folder) }
    }

    static func ni(_ s: String) -> String { "No-Intro/" + s }
    static func rd(_ s: String) -> String { "Redump/" + s }

    // ponytail: hand-picked list, extend it when someone asks for a console.
    public static let all: [Platform] = [
        Platform(id: "gb", name: "Game Boy", maker: "Nintendo", folders: [ni("Nintendo - Game Boy")]),
        Platform(id: "gbc", name: "Game Boy Color", maker: "Nintendo", folders: [ni("Nintendo - Game Boy Color")]),
        Platform(id: "gba", name: "Game Boy Advance", maker: "Nintendo", folders: [ni("Nintendo - Game Boy Advance")]),
        Platform(id: "nes", name: "NES", maker: "Nintendo", folders: [ni("Nintendo - Nintendo Entertainment System (Headered)")]),
        Platform(id: "fds", name: "Famicom Disk System", maker: "Nintendo", folders: [ni("Nintendo - Family Computer Disk System (FDS)")]),
        Platform(id: "snes", name: "Super Nintendo", maker: "Nintendo", folders: [ni("Nintendo - Super Nintendo Entertainment System")]),
        Platform(id: "n64", name: "Nintendo 64", maker: "Nintendo", folders: [ni("Nintendo - Nintendo 64 (BigEndian)")]),
        Platform(id: "nds", name: "Nintendo DS", maker: "Nintendo", folders: [ni("Nintendo - Nintendo DS (Decrypted)")]),
        Platform(id: "vb", name: "Virtual Boy", maker: "Nintendo", folders: [ni("Nintendo - Virtual Boy")]),
        Platform(id: "pokemini", name: "Pokémon Mini", maker: "Nintendo", folders: [ni("Nintendo - Pokemon Mini")]),
        Platform(id: "gc", name: "GameCube", maker: "Nintendo", folders: [rd("Nintendo - GameCube - NKit RVZ [zstd-19-128k]")]),
        Platform(id: "wii", name: "Wii", maker: "Nintendo", folders: [rd("Nintendo - Wii - NKit RVZ [zstd-19-128k]")]),

        Platform(id: "psx", name: "PlayStation", maker: "Sony", folders: [rd("Sony - PlayStation")]),
        Platform(id: "ps2", name: "PlayStation 2", maker: "Sony", folders: [rd("Sony - PlayStation 2")]),
        Platform(id: "psp", name: "PSP", maker: "Sony", folders: [rd("Sony - PlayStation Portable")]),

        Platform(id: "sg1000", name: "SG-1000", maker: "Sega", folders: [ni("Sega - SG-1000")]),
        Platform(id: "sms", name: "Master System", maker: "Sega", folders: [ni("Sega - Master System - Mark III")]),
        Platform(id: "md", name: "Mega Drive", maker: "Sega", folders: [ni("Sega - Mega Drive - Genesis")]),
        Platform(id: "32x", name: "32X", maker: "Sega", folders: [ni("Sega - 32X")]),
        Platform(id: "gg", name: "Game Gear", maker: "Sega", folders: [ni("Sega - Game Gear")]),
        Platform(id: "segacd", name: "Mega-CD", maker: "Sega", folders: [rd("Sega - Mega CD & Sega CD")]),
        Platform(id: "saturn", name: "Saturn", maker: "Sega", folders: [rd("Sega - Saturn")]),
        Platform(id: "dc", name: "Dreamcast", maker: "Sega", folders: [rd("Sega - Dreamcast")]),

        Platform(id: "pce", name: "PC Engine", maker: "NEC", folders: [ni("NEC - PC Engine - TurboGrafx-16")]),
        Platform(id: "sgx", name: "PC Engine SuperGrafx", maker: "NEC", folders: [ni("NEC - PC Engine SuperGrafx")]),
        Platform(id: "pcecd", name: "PC Engine CD", maker: "NEC", folders: [rd("NEC - PC Engine CD & TurboGrafx CD")]),

        Platform(id: "ngp", name: "Neo Geo Pocket", maker: "SNK", folders: [ni("SNK - NeoGeo Pocket")]),
        Platform(id: "ngpc", name: "Neo Geo Pocket Color", maker: "SNK", folders: [ni("SNK - NeoGeo Pocket Color")]),
        Platform(id: "neocd", name: "Neo Geo CD", maker: "SNK", folders: [rd("SNK - Neo Geo CD")]),

        Platform(id: "a2600", name: "Atari 2600", maker: "Atari", folders: [ni("Atari - Atari 2600")]),
        Platform(id: "lynx", name: "Lynx", maker: "Atari", folders: [ni("Atari - Atari Lynx (LNX)")]),
        Platform(id: "jaguar", name: "Jaguar", maker: "Atari", folders: [ni("Atari - Atari Jaguar (J64)")]),

        Platform(id: "ws", name: "WonderSwan", maker: "Bandai", folders: [ni("Bandai - WonderSwan")]),
        Platform(id: "wsc", name: "WonderSwan Color", maker: "Bandai", folders: [ni("Bandai - WonderSwan Color")]),
        Platform(id: "coleco", name: "ColecoVision", maker: "Coleco", folders: [ni("Coleco - ColecoVision")]),

        Platform(id: "arcade", name: "Arcade", maker: "Arcade", folders: ["FinalBurn Neo/arcade"]),
    ]

    /// Makers in sidebar order.
    public static var makers: [String] {
        all.map(\.maker).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
