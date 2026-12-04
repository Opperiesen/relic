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

    /// Its libretro-thumbnails repository, e.g. "Nintendo_-_Game_Boy_Advance".
    public var thumbnailRepo: String { Self.thumbnailRepos[id] ?? "" }

    static let thumbnailRepos = [
        "gb": "Nintendo_-_Game_Boy", "gbc": "Nintendo_-_Game_Boy_Color", "gba": "Nintendo_-_Game_Boy_Advance",
        "nes": "Nintendo_-_Nintendo_Entertainment_System", "fds": "Nintendo_-_Family_Computer_Disk_System",
        "snes": "Nintendo_-_Super_Nintendo_Entertainment_System", "n64": "Nintendo_-_Nintendo_64",
        "nds": "Nintendo_-_Nintendo_DS", "vb": "Nintendo_-_Virtual_Boy", "pokemini": "Nintendo_-_Pokemon_Mini",
        "gc": "Nintendo_-_GameCube", "wii": "Nintendo_-_Wii",
        "psx": "Sony_-_PlayStation", "ps2": "Sony_-_PlayStation_2", "psp": "Sony_-_PlayStation_Portable",
        "sg1000": "Sega_-_SG-1000", "sms": "Sega_-_Master_System_-_Mark_III", "md": "Sega_-_Mega_Drive_-_Genesis",
        "32x": "Sega_-_32X", "gg": "Sega_-_Game_Gear", "segacd": "Sega_-_Mega-CD_-_Sega_CD", "saturn": "Sega_-_Saturn",
        "dc": "Sega_-_Dreamcast",
        "pce": "NEC_-_PC_Engine_-_TurboGrafx_16", "sgx": "NEC_-_PC_Engine_SuperGrafx",
        "pcecd": "NEC_-_PC_Engine_CD_-_TurboGrafx-CD",
        "ngp": "SNK_-_Neo_Geo_Pocket", "ngpc": "SNK_-_Neo_Geo_Pocket_Color", "neocd": "SNK_-_Neo_Geo_CD",
        "a2600": "Atari_-_2600", "lynx": "Atari_-_Lynx", "jaguar": "Atari_-_Jaguar",
        "ws": "Bandai_-_WonderSwan", "wsc": "Bandai_-_WonderSwan_Color", "coleco": "Coleco_-_ColecoVision",
        "arcade": "FBNeo_-_Arcade_Games",
    ]

    /// Makers in sidebar order.
    public static var makers: [String] {
        all.map(\.maker).reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }
}
