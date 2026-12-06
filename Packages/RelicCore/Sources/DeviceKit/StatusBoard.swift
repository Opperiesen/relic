import Foundation
import MinervaKit

/// Where a game the user put on a console stands.
public enum GameState: Equatable, Sendable {
    case onDevice
    case toCopy
    case toDownload
    /// The console can't take it, and why (the app words it in the user's language).
    case blocked(DeviceError)
}

/// The state of every game the user put on one console, computed once from what's known (the card's
/// manifest, what the Mac has, the console's profile) and read as often as needed. Rebuild it when one of
/// those changes; reading never touches the disk or the database.
public struct StatusBoard: Sendable {
    /// The console's games in the order they were added.
    public let files: [CatalogFile]
    private let states: [String: GameState]

    /// `onCard`: catalog paths the card's manifest lists. `owned`: catalog paths whose file is on the Mac.
    public init(files: [CatalogFile], onCard: Set<String>, owned: Set<String>, profile: DeviceProfile?) {
        self.files = files
        var blockers: [String: DeviceError?] = [:]
        var states: [String: GameState] = [:]
        for file in files {
            if onCard.contains(file.path) {
                states[file.path] = .onDevice
                continue
            }
            if let profile {
                // One answer per console folder: every game of a folder is blocked for the same reason.
                let blocker = blockers[file.folder] ?? DeviceCopier.blocker(for: file, profile: profile)
                blockers[file.folder] = blocker
                if let blocker {
                    states[file.path] = .blocked(blocker)
                    continue
                }
            }
            states[file.path] = owned.contains(file.path) ? .toCopy : .toDownload
        }
        self.states = states
    }

    public static let empty = StatusBoard(files: [], onCard: [], owned: [], profile: nil)

    /// nil when the file isn't one of the console's games.
    public func state(of path: String) -> GameState? { states[path] }

    public func contains(_ path: String) -> Bool { states[path] != nil }

    /// An edition (one file, or one per disc) is on the console's list when all its files are; then the
    /// worst file wins: blocked, then downloading, then to copy, then on the card. nil when not on the list.
    public func state(ofEdition paths: [String]) -> GameState? {
        let found = paths.compactMap { states[$0] }
        guard !found.isEmpty, found.count == paths.count else { return nil }
        if let blocked = found.first(where: { if case .blocked = $0 { true } else { false } }) { return blocked }
        if found.contains(.toDownload) { return .toDownload }
        if found.contains(.toCopy) { return .toCopy }
        return .onDevice
    }

    public func count(_ state: GameState) -> Int { states.values.count { $0 == state } }
}
