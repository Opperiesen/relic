import DeviceKit
import MinervaKit
import Sparkle
import SwiftUI

/// One page, eight settings: games, consoles, this Mac, updates.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    let updater: SPUUpdater
    @AppStorage("gameLanguage") private var language = GamePreferencesDefaults.language
    @AppStorage("gameRegionOrder") private var regionOrder = "Europe,USA,Japan"
    @AppStorage("downloadRoot") private var downloadRoot = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Games/Relic").path
    @AppStorage("shareGames") private var share = true
    @AppStorage("freeSpaceAfterCopy") private var freeSpace = false
    @AppStorage("downloadBIOS") private var downloadBIOS = false

    var body: some View {
        Form {
            Section("Games") {
                Picker("Game language", selection: $language) {
                    Text(verbatim: "Français").tag("Fr")
                    Text(verbatim: "English").tag("En")
                    Text(verbatim: "Español").tag("Es")
                    Text(verbatim: "Deutsch").tag("De")
                    Text(verbatim: "Italiano").tag("It")
                }
                RegionOrderPicker(selection: $regionOrder)
            }
            .onChange(of: language) { Task { await model.reloadCatalogs() } }
            .onChange(of: regionOrder) { Task { await model.reloadCatalogs() } }

            Section("My consoles") {
                if model.devices.devices.isEmpty {
                    Text("None yet: plug in your console’s SD card.").foregroundStyle(.secondary)
                }
                ForEach(model.devices.devices) { device in
                    LabeledContent {
                        Button("Remove") { model.devices.forget(device) }
                    } label: {
                        Text(device.name)
                        Text(model.devices.profile(of: device)?.name ?? "")
                    }
                }
            }

            Section("On this Mac") {
                LabeledContent("Games folder") {
                    HStack {
                        Text(downloadRoot).font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
                        Button("Change…") { if let url = pickFolder() { downloadRoot = url.path } }
                    }
                }
                Toggle(isOn: $share) {
                    Text("Share my games")
                    Text("While Relic is open, others download from your Mac. That’s what keeps Minerva alive.")
                }
                Toggle(isOn: $freeSpace) {
                    Text("Free up space after copying")
                    Text("Deletes from your Mac the games already copied to a console.")
                }
                Toggle(isOn: $downloadBIOS) {
                    Text("Add arcade BIOS files")
                    Text("For Neo Geo games and others. Only for machines you own.")
                }
            }

            Section("Updates") {
                LabeledContent("Relic \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")") {
                    Button("Check Now") { updater.checkForUpdates() }
                        .disabled(!updater.canCheckForUpdates)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 560)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The game language Relic starts with: the Mac's, if it's one Relic knows.
enum GamePreferencesDefaults {
    static var language: String {
        let code = Locale.current.language.languageCode?.identifier ?? "en"
        return ["fr", "es", "de", "it"].contains(code) ? code.prefix(1).uppercased() + code.dropFirst() : "En"
    }
}

/// Region order, best first, stored as "Europe,USA,Japan".
struct RegionOrderPicker: View {
    @Binding var selection: String

    var body: some View {
        Picker("Then the region", selection: $selection) {
            Text("Europe → USA → Japan").tag("Europe,USA,Japan")
            Text("USA → Europe → Japan").tag("USA,Europe,Japan")
            Text("Japan → USA → Europe").tag("Japan,USA,Europe")
        }
    }
}

/// "Miyoo Mini, Mini Plus" → "Miyoo Mini": what goes after "Put on my…".
func shortName(_ profile: DeviceProfile) -> String {
    profile.devices.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? profile.name
}

@MainActor
func pickFolder() -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    return panel.runModal() == .OK ? panel.url : nil
}
