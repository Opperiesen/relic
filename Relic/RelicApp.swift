import SwiftUI

@main
struct RelicApp: App {
    @State private var model: AppModel? = try? AppModel()

    var body: some Scene {
        WindowGroup {
            if let model {
                ContentView()
                    .environment(model)
                    .frame(minWidth: 960, minHeight: 600)
            } else {
                ContentUnavailableView("Relic can’t open its index", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text("~/Library/Application Support/Relic is not writable."))
            }
        }
    }
}
