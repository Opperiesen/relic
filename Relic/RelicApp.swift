import SwiftUI

@main
struct RelicApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel? = try? AppModel()

    var body: some Scene {
        WindowGroup(id: "main") {
            if let model {
                ContentView()
                    .environment(model)
                    .frame(minWidth: 960, minHeight: 600)
            } else {
                ContentUnavailableView("Relic can’t open its index", systemImage: "externaldrive.badge.exclamationmark",
                                       description: Text("~/Library/Application Support/Relic is not writable."))
            }
        }
        Settings {
            if let model { SettingsView().environment(model) }
        }
        MenuBarExtra("Relic", systemImage: "arrow.down.circle") {
            if let model { MenuBarView().environment(model) }
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Closing the last window quits, unless something is downloading or seeding (the menu bar keeps it alive).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        MainActor.assumeIsolated { !(TransferManager.current?.hasActivity ?? false) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { TransferManager.current?.shutdown() }
    }
}
