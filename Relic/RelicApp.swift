import SwiftUI
import MinervaKit

@main
struct RelicApp: App {
    var body: some Scene {
        WindowGroup {
            Text("Relic — \(Minerva.baseURL.host() ?? "")")
                .frame(minWidth: 900, minHeight: 600)
        }
    }
}
