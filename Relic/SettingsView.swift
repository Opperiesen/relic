import MinervaKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("General", systemImage: "gearshape") { GeneralSettings() }
            Tab("Folders", systemImage: "folder") { FolderSettings() }
            Tab("Network", systemImage: "network") { NetworkSettings() }
            Tab("Index", systemImage: "list.bullet.rectangle") { IndexSettings() }
        }
        .frame(width: 620, height: 460)
    }
}

enum Appearance {
    static func apply(_ value: String) {
        NSApp.appearance = switch value {
        case "light": NSAppearance(named: .aqua)
        case "dark": NSAppearance(named: .darkAqua)
        default: nil
        }
    }
}

private struct GeneralSettings: View {
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage("notifyOnComplete") private var notify = true
    @AppStorage("advancedMode") private var advanced = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginError: String?
    @State private var language = (UserDefaults.standard.array(forKey: "AppleLanguages") as? [String])?.first.flatMap { ["fr", "en"].contains(String($0.prefix(2))) ? String($0.prefix(2)) : nil } ?? "system"

    var body: some View {
        Form {
            Picker("Appearance", selection: $appearance) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .onChange(of: appearance) { Appearance.apply(appearance) }
            Picker("Language", selection: $language) {
                Text("System").tag("system")
                Text(verbatim: "Français").tag("fr")
                Text(verbatim: "English").tag("en")
            }
            .onChange(of: language) {
                if language == "system" { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
                else { UserDefaults.standard.set([language], forKey: "AppleLanguages") }
            }
            Text("Language changes apply the next time Relic opens.").font(.caption).foregroundStyle(.secondary)
            Toggle("Open Relic at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) {
                    do {
                        if launchAtLogin { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        loginError = nil
                    } catch {
                        loginError = error.localizedDescription
                    }
                }
            if let loginError { Text(loginError).font(.caption).foregroundStyle(.orange) }
            Toggle("Notify when a download finishes", isOn: $notify)
            Toggle(isOn: $advanced) {
                Text("Advanced mode")
                Text("Shows every Minerva collection (TOSEC, MAME…) and every file, for collectors.")
            }
            LabeledContent("When the window is closed") {
                Text("Relic keeps seeding from the menu bar while transfers run, and quits otherwise.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
        }
        .formStyle(.grouped)
    }
}

private struct FolderSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("downloadRoot") private var downloadRoot = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Games/Relic").path

    var body: some View {
        let library = model.library
        Form {
            Section {
                LabeledContent("Games folder") {
                    HStack {
                        Text(downloadRoot).font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
                        Button("Choose…") { if let url = pickFolder() { downloadRoot = url.path } }
                    }
                }
            } footer: {
                Text("Each system gets a sub-folder named like Minerva’s, e.g. “Nintendo - Game Boy Advance”, unless you set another folder below.")
            }
            Section("Folders set by hand") {
                if library.folders.isEmpty {
                    Text("None. Use Set Local Folder… on a Minerva folder, or Add Folder… in My Collection.")
                        .foregroundStyle(.secondary)
                }
                ForEach(library.folders.keys.sorted(), id: \.self) { path in
                    LabeledContent(path.split(separator: "/").last.map(String.init) ?? path) {
                        HStack {
                            Text(library.folders[path] ?? "").font(.caption.monospaced()).lineLimit(1).truncationMode(.head)
                            Button("Remove", systemImage: "minus.circle") { library.removeLocalFolder(for: path) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                }
            }
            Section("Pinned systems (full offline index)") {
                if model.pinned.isEmpty { Text("None.").foregroundStyle(.secondary) }
                ForEach(model.pinned, id: \.self) { path in
                    LabeledContent(path.split(separator: "/").last.map(String.init) ?? path) {
                        Button("Unpin") { model.togglePin(path) }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct NetworkSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("bindInterface") private var bindInterface = ""
    @AppStorage("listenPort") private var listenPort = 6881
    @AppStorage("maxActive") private var maxActive = 3
    @AppStorage("ratioGoal") private var ratioGoal = 1.0
    @AppStorage("downloadLimitKB") private var downloadLimit = 0
    @AppStorage("uploadLimitKB") private var uploadLimit = 0

    var body: some View {
        Form {
            Section {
                Picker("Bind transfers to", selection: Binding(
                    get: { bindInterface },
                    set: { bindInterface = $0; if $0.isEmpty { UserDefaults.standard.removeObject(forKey: "bindInterface") } })) {
                    Text("All interfaces").tag("")
                    ForEach(model.transfers.interfaces, id: \.self) { Text(verbatim: $0).tag($0) }
                }
            } footer: {
                Text("Pick your VPN’s interface (often utun…). If it disappears, every transfer pauses until it comes back.")
            }
            Section {
                TextField("Listening port", value: $listenPort, format: .number.grouping(.never))
                Stepper("Simultaneous downloads: \(maxActive)", value: $maxActive, in: 1...10)
                Picker("Seed until ratio", selection: $ratioGoal) {
                    Text(verbatim: "0.5").tag(0.5)
                    Text(verbatim: "1.0").tag(1.0)
                    Text(verbatim: "2.0").tag(2.0)
                    Text("Forever").tag(0.0)
                }
                TextField("Download limit (KB/s, 0 = none)", value: $downloadLimit, format: .number.grouping(.never))
                TextField("Upload limit (KB/s, 0 = none)", value: $uploadLimit, format: .number.grouping(.never))
            } footer: {
                Text("Minerva has no download servers: every file comes from other people. Seeding to ratio 1.0 gives back what you took.")
            }
        }
        .formStyle(.grouped)
    }
}

private struct IndexSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage("listingTTLDays") private var ttlDays = 7
    @AppStorage("requestsPerSecond") private var requestsPerSecond = 2.0
    @State private var counts: (folders: Int, files: Int)?
    @State private var cacheSize: Int64 = 0

    private var cache: URL { URL.cachesDirectory.appending(path: "Relic/torrents") }

    var body: some View {
        Form {
            Section("Local index") {
                LabeledContent("Indexed", value: counts.map { String(localized: "\($0.folders) folders · \($0.files) files") } ?? "…")
                Button("Re-index pinned systems") {
                    Task { for path in model.pinned { try? await model.indexer.sync(path) } }
                }
                .disabled(model.pinned.isEmpty)
            }
            Section {
                Stepper("Refresh visited folders after \(ttlDays) days", value: $ttlDays, in: 1...60)
                Picker("Requests to Minerva", selection: $requestsPerSecond) {
                    Text("1 per second").tag(1.0)
                    Text("2 per second").tag(2.0)
                    Text("4 per second").tag(4.0)
                }
            } footer: {
                Text("Kept low on purpose: Minerva is run by volunteers. Applies the next time Relic opens.")
            }
            Section("Torrent cache") {
                LabeledContent("Size", value: cacheSize.formatted(.byteCount(style: .file)))
                Button("Empty Cache") {
                    try? FileManager.default.removeItem(at: cache)
                    refresh()
                }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: refresh)
    }

    private func refresh() {
        counts = try? model.indexer.store.counts()
        let files = (try? FileManager.default.contentsOfDirectory(at: cache, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        cacheSize = files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

@MainActor
func pickFolder() -> URL? {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.canCreateDirectories = true
    return panel.runModal() == .OK ? panel.url : nil
}
