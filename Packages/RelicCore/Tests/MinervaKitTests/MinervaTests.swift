import Testing
@testable import MinervaKit

@Test func baseURLPointsToMinerva() {
    #expect(Minerva.baseURL.host() == "minerva-archive.org")
}
