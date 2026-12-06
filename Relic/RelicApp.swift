import Sparkle
import SwiftUI

@main
struct RelicApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel? = try? AppModel()
    /// Sparkle only starts in builds that carry an EdDSA public key (release builds); dev builds have none.
    private let updater = SPUStandardUpdaterController(
        startingUpdater: !(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "").isEmpty,
        updaterDelegate: nil, userDriverDelegate: nil)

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
        .commands {
            CommandGroup(after: .newItem) {
                Button("Import Games…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = false
                    panel.message = String(localized: "Choose the folder that holds your games. Relic copies the ones it recognises.")
                    guard panel.runModal() == .OK, let folder = panel.url, let model else { return }
                    Task { await model.importGames(from: folder) }
                }
                .disabled(model == nil)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.checkForUpdates(nil) }
                    .disabled(!updater.updater.canCheckForUpdates)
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
