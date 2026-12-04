import Foundation
import Testing
@testable import MinervaKit

private func fixture(_ name: String) throws -> String {
    let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "html")!
    return try String(contentsOf: url, encoding: .utf8)
}

@Test func parsesRomPage() throws {
    let rom = try RomPage(html: fixture("rom-advance-wars"))
    #expect(rom.id == 2877412)
    #expect(rom.fileName == "Advance Wars (Europe) (En,Fr,De,Es).zip")
    #expect(rom.size == 3_315_902)
    #expect(rom.crc32 == "53dfe5ca")
    #expect(rom.soId == 158)
    #expect(rom.group == "No-Intro")
    #expect(rom.torrentURL.absoluteString ==
        "https://minerva-archive.org/assets/Minerva_Myrient_v0.3/Minerva_Myrient%20-%20No-Intro%20-%20Nintendo%20-%20Game%20Boy%20Advance.torrent")
}

@Test func rejectsPageWithoutRomData() {
    #expect(throws: MinervaError.self) { try RomPage(html: "<html></html>") }
}
