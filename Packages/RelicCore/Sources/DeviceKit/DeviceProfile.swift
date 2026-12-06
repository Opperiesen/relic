import Foundation

/// How a device (or its firmware) wants games laid out. One JSON file per profile in `Profiles/`;
/// keys of `systems` are Minerva folder paths. Contributions welcome: profiles are data, not code.
public struct DeviceProfile: Codable, Identifiable, Sendable, Equatable {
    public enum Transform: String, Codable, Sendable {
        /// The Minerva .zip as is.
        case copy
        /// The .zip's contents.
        case unzip
        /// BIN/CUE or ISO inside the .zip, converted to CHD with chdman.
        case chd
    }

    public struct System: Codable, Sendable, Equatable {
        /// Relative to the volume root, e.g. "Roms/GBA".
        public let folder: String
        public let transform: Transform
        /// Multi-disc games also get a "<title>.m3u" listing their discs.
        public var playlist: Bool?
        /// Each game in its own numbered folder (02, 03…), as GDEMU expects.
        public var numbered: Bool?
        /// Set when the device can't use Minerva's files yet; the reason is shown to the user.
        public var unsupported: String?
    }

    public let id: String
    public let name: String
    public let devices: String
    /// Paths that must all exist at the volume root.
    public let markers: [String]
    /// Volume name that identifies the device when it has no marker files.
    public var volumeName: String?
    public let systems: [String: System]
    /// Folders holding save files, relative to the volume root, copied whole to the Mac.
    public var saves: [String]?
    /// Save files kept next to the games (".srm"…), looked for in the systems' folders.
    public var saveExtensions: [String]?
    /// False until someone checked the layout on real hardware.
    public let verified: Bool

    public static let builtIn: [DeviceProfile] = {
        let urls = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Profiles") ?? []
        return urls.compactMap { try? JSONDecoder().decode(DeviceProfile.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name < $1.name }
    }()

    public func matches(volume: URL) -> Bool {
        if let volumeName { return volume.lastPathComponent == volumeName }
        return !markers.isEmpty && markers.allSatisfy {
            FileManager.default.fileExists(atPath: volume.appending(path: $0).path)
        }
    }

    /// The first built-in profile whose markers are on that volume.
    public static func detect(volume: URL, among profiles: [DeviceProfile] = builtIn) -> DeviceProfile? {
        profiles.first { $0.matches(volume: volume) }
    }
}
