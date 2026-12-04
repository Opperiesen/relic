import Foundation

/// What a No-Intro / Redump / TOSEC file name says about the file:
/// `Advance Wars (Europe) (En,Fr,De,Es) (Rev 1).zip` → title, regions, languages, revision…
public struct NameTags: Sendable, Equatable {
    public var title: String
    public var regions: [String] = []
    public var languages: [String] = []
    public var disc: Int?
    public var revision: String?
    public var isBIOS = false
    public var isDemo = false
    public var isBeta = false
    public var isProto = false
    /// Tags not understood above, e.g. "Virtual Console", "Unl".
    public var other: [String] = []

    /// Hidden by the default "sans démos ni bêtas" filter.
    public var isPreRelease: Bool { isDemo || isBeta || isProto }

    static let knownRegions: Set<String> = [
        "World", "Europe", "USA", "Japan", "Asia", "Australia", "Brazil", "Canada", "China", "France",
        "Germany", "Hong Kong", "Italy", "Korea", "Netherlands", "Russia", "Scandinavia", "Spain",
        "Sweden", "Taiwan", "UK", "Unknown", "Latin America", "Portugal", "Poland", "Greece",
    ]

    public init(fileName: String) {
        var name = fileName
        if let dot = name.lastIndex(of: "."), name[dot...].count <= 5, !name[dot...].contains(" ") {
            name = String(name[..<dot])
        }
        if name.hasPrefix("[BIOS] ") {
            isBIOS = true
            name.removeFirst("[BIOS] ".count)
        }
        title = name.firstRange(of: " (").map { String(name[..<$0.lowerBound]) } ?? name

        for match in name.matches(of: /\(([^()]+)\)/) {
            let tag = String(match.1)
            let parts = tag.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.allSatisfy(Self.knownRegions.contains) {
                regions += parts
            } else if parts.allSatisfy({ $0.wholeMatch(of: /[A-Z][a-z](-[A-Z][A-Za-z]+)?/) != nil }) {
                languages += parts
            } else if let n = tag.wholeMatch(of: /Disc (\d+)/) {
                disc = Int(n.1)
            } else if let r = tag.wholeMatch(of: /Rev (.+)/) {
                revision = String(r.1)
            } else if tag.wholeMatch(of: /(Demo|Sample|Kiosk)( \d+)?/) != nil {
                isDemo = true
            } else if tag.wholeMatch(of: /Beta( \d+)?/) != nil {
                isBeta = true
            } else if tag.wholeMatch(of: /Proto( \d+)?/) != nil {
                isProto = true
            } else {
                other.append(tag)
            }
        }
    }
}
