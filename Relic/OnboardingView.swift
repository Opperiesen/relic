import SwiftUI

/// First launch: where games go, how sharing works, which network to use.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var step = 1
    @AppStorage("downloadRoot") private var downloadRoot = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Games/Relic").path
    @AppStorage("ratioGoal") private var ratioGoal = 1.0
    @AppStorage("uploadLimitKB") private var uploadLimit = 0
    @AppStorage("bindInterface") private var bindInterface = ""
    @State private var added: [(name: String, ok: Bool)] = []
    @State private var adding = false

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 8) {
                ForEach([(1, String(localized: "Folders")), (2, String(localized: "Sharing")), (3, String(localized: "Network"))], id: \.0) { n, title in
                    Text("\(n)  \(title)")
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(n == step ? Color.accentColor : Color.secondary.opacity(0.15), in: .capsule)
                        .foregroundStyle(n == step ? .white : .secondary)
                }
            }
            Group {
                switch step {
                case 1: folders
                case 2: sharing
                default: network
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            HStack {
                if step > 1 { Button("Back") { step -= 1 } }
                Spacer()
                if step == 3 { Button("Skip") { finish() } }
                Button(step == 3 ? "Done" : "Continue") { step == 3 ? finish() : (step += 1) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 620, height: 520)
    }

    private var folders: some View {
        VStack(spacing: 14) {
            header("Where do your games go?", "Each system gets its own folder. Relic downloads there, recognises what you already have and shares from there.")
            Form {
                LabeledContent("Games folder") {
                    HStack {
                        Text(downloadRoot).font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
                        Button("Choose…") { if let url = pickFolder() { downloadRoot = url.path } }
                    }
                }
                LabeledContent("Folders you already have") {
                    Button(adding ? "Matching…" : "Add Folders…") { addExisting() }.disabled(adding)
                }
                ForEach(added, id: \.name) { item in
                    Label(item.name, systemImage: item.ok ? "checkmark.circle.fill" : "questionmark.circle")
                        .foregroundStyle(item.ok ? .teal : .orange)
                        .help(item.ok ? "" : String(localized: "No Minerva folder has this exact name."))
                }
            }
            .formStyle(.grouped)
        }
    }

    private var sharing: some View {
        VStack(spacing: 14) {
            header("You download, you share", "Minerva has no file servers: every game comes from other people over BitTorrent. Relic keeps sending what you downloaded until you reach your goal.")
            Form {
                Picker("Sharing goal (ratio)", selection: $ratioGoal) {
                    Text(verbatim: "0.5").tag(0.5)
                    Text(verbatim: "1.0").tag(1.0)
                    Text(verbatim: "2.0").tag(2.0)
                    Text("Forever").tag(0.0)
                }
                .pickerStyle(.segmented)
                Text("1.0 means you give back as much as you took, which is what Minerva asks.")
                    .font(.caption).foregroundStyle(.secondary)
                TextField("Upload limit (KB/s, 0 = none)", value: $uploadLimit, format: .number.grouping(.never))
            }
            .formStyle(.grouped)
        }
    }

    private var network: some View {
        VStack(spacing: 14) {
            header("Which network do transfers use?", "You can bind Relic to your VPN: if it drops, transfers stop instead of using your normal connection. Optional.")
            Form {
                Picker("Interface", selection: $bindInterface) {
                    Text("All interfaces").tag("")
                    ForEach(model.transfers.interfaces, id: \.self) { name in
                        Text(name.hasPrefix("utun") ? String(localized: "\(name) — probably a VPN") : name).tag(name)
                    }
                }
                .pickerStyle(.radioGroup)
            }
            .formStyle(.grouped)
        }
    }

    private func header(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.title.weight(.bold))
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 500)
        }
    }

    private func addExisting() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        adding = true
        Task {
            for url in panel.urls {
                let ok = await model.library.addFolder(url)
                added.append((url.lastPathComponent, ok))
            }
            adding = false
        }
    }

    private func finish() {
        if bindInterface.isEmpty { UserDefaults.standard.removeObject(forKey: "bindInterface") }
        UserDefaults.standard.set(true, forKey: "onboarded")
        model.showOnboarding = false
        Task { await model.library.scanAll() }
    }
}
