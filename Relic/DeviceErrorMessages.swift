import DeviceKit
import MinervaKit

extension DeviceError {
    /// What the user reads, in their language.
    var message: String {
        switch self {
        case .noSystem(let folder):
            let name = Platform.platform(forFolder: folder)?.name ?? folder
            return String(localized: "This console doesn’t play \(name) games.")
        case .unsupported(let reason): return reason
        case .chdmanMissing: return String(localized: "This copy of Relic can’t convert discs: reinstall Relic.")
        case .nothingToConvert: return String(localized: "This disc image has nothing Relic can convert.")
        case .chdmanFailed: return String(localized: "Converting this disc failed.")
        case .cardFull(let needed, let free):
            return String(localized: "The card is full: \((needed - free).formatted(.byteCount(style: .file))) missing.")
        }
    }
}
