import Foundation
import Testing
@testable import MinervaKit

private let metadata = Data("""
{"files": [
 {"name": "Advance Wars (Europe) (En,Fr,De,Es).7z", "source": "original", "size": "2511234", "md5": "aa"},
 {"name": "Advance Wars (Europe) (En,Fr,De,Es).7z", "source": "derivative", "size": "1", "md5": "bb"},
 {"name": "nointro.gba_meta.xml", "source": "original", "size": "900", "md5": "cc"},
 {"name": "Nintendo - Game Boy Advance/Golden Sun (Europe).zip", "source": "original", "size": "4000", "md5": "dd"},
 {"name": "Nintendo - Game Boy/Golden Sun (Europe).zip", "source": "original", "size": "1", "md5": "ee"},
 {"name": "Metroid Fusion (Europe).chd", "source": "original", "size": "1", "md5": "ff"}
]}
""".utf8)

private func gba(_ name: String) -> CatalogFile {
    CatalogFile(path: "No-Intro/Nintendo - Game Boy Advance/\(name)", folder: "No-Intro/Nintendo - Game Boy Advance",
                name: name, romId: 1, sizeText: "", size: nil, torrent: nil, fileIndex: nil)
}

@Test func metadataKeepsOriginalGameArchives() throws {
    let files = try ArchiveSource.parseMetadata(metadata, item: "x")
    #expect(files.map(\.md5) == ["aa", "dd", "ee", "ff"])
    #expect(files[0].stem == "Advance Wars (Europe) (En,Fr,De,Es)")
    #expect(files[0].url.absoluteString == "https://archive.org/download/x/Advance%20Wars%20(Europe)%20(En,Fr,De,Es).7z")
    #expect(files[1].url.path() == "/download/x/Nintendo%20-%20Game%20Boy%20Advance/Golden%20Sun%20(Europe).zip")
}

@Test func mirrorMatchesByNameAndSystemFolder() async throws {
    let cache = FileManager.default.temporaryDirectory.appending(path: "relic-ia-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: cache) }
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    // A fresh cache file stands in for the network.
    try JSONEncoder().encode(try ArchiveSource.parseMetadata(metadata, item: "x"))
        .write(to: cache.appending(path: "archive-x.json"))
    let source = ArchiveSource(cacheDirectory: cache, items: ["No-Intro/Nintendo - Game Boy Advance": ["x"]])

    #expect(await source.mirror(for: gba("Advance Wars (Europe) (En,Fr,De,Es).zip"))?.md5 == "aa")
    #expect(await source.mirror(for: gba("Golden Sun (Europe).zip"))?.md5 == "dd")
    #expect(await source.mirror(for: gba("Missing (USA).zip")) == nil)
    // A CHD can't become a zip: no mirror rather than a broken file.
    #expect(await source.mirror(for: gba("Metroid Fusion (Europe).zip")) == nil)
}
