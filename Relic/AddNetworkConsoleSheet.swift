import Network
import SwiftUI

/// Steam Deck, Linux or Android over SFTP; a Windows PC through a shared folder. Bonjour suggests what's
/// on the network; any name or IP works.
struct AddNetworkConsoleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    enum Kind: String, CaseIterable { case sftp, smb }
    @State private var kind = Kind.sftp
    @State private var host = ""
    @State private var user = "deck"
    @State private var share = "Emulation"
    @State private var password = ""
    @State private var working = false
    @State private var error: String?
    @State private var browser = Discovery()

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add a console over the network").font(.title2.bold())
            Text("Turn it on, on the same Wi-Fi as this Mac.").foregroundStyle(.secondary)

            Picker("Console", selection: $kind) {
                Text("Steam Deck, Linux or Android").tag(Kind.sftp)
                Text("Windows PC (shared folder)").tag(Kind.smb)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .onChange(of: kind) { user = kind == .sftp ? "deck" : "" }

            let found = kind == .sftp ? browser.sftp : browser.smb
            if !found.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("On your network").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(found, id: \.self) { name in
                        Button { host = name } label: {
                            Label(name, systemImage: host == name ? "checkmark.circle.fill" : "circle")
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Form {
                TextField("Name or IP address", text: $host, prompt: Text(kind == .sftp ? "steamdeck.local" : "PC-SALON"))
                if kind == .smb { TextField("Shared folder", text: $share) }
                TextField("User", text: $user)
                SecureField("Password", text: $password)
            }
            .formStyle(.grouped)

            if kind == .sftp {
                VStack(alignment: .leading, spacing: 6) {
                    Text("On the Steam Deck, once (Desktop Mode, Konsole app):").font(.callout.weight(.semibold))
                    Text("1. Choose a password: type `passwd`").font(.callout)
                    Text("2. Open access: type `sudo systemctl enable --now sshd`").font(.callout)
                    Text("Android: install an SFTP server app and use its address, user and password.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .textSelection(.enabled)
            } else {
                Text("On the PC, share the folder that holds Emulation (EmuDeck) or ROMs (ES-DE).")
                    .font(.callout).foregroundStyle(.secondary)
            }

            if let error { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(working ? "Looking…" : "Add") { Task { await add() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(working || host.isEmpty || user.isEmpty || password.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 520)
        .onAppear { browser.start() }
        .onDisappear { browser.stop() }
    }

    private func add() async {
        working = true
        error = nil
        defer { working = false }
        do {
            let name = host.trimmingCharacters(in: .whitespaces)
            if kind == .sftp {
                _ = try await model.devices.addNetwork(host: name, user: user, password: password)
            } else {
                _ = try await model.devices.addShare(host: name, share: share, user: user, password: password)
            }
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

/// Bonjour: SSH/SFTP servers (Linux, Steam Deck with Avahi, Android apps) and SMB shares nearby.
@MainActor @Observable
final class Discovery {
    private(set) var sftp: [String] = []
    private(set) var smb: [String] = []
    private var browsers: [NWBrowser] = []

    func start() {
        guard browsers.isEmpty else { return }
        for (type, smbKind) in [("_sftp-ssh._tcp", false), ("_ssh._tcp", false), ("_smb._tcp", true)] {
            let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
            browser.browseResultsChangedHandler = { [weak self] results, _ in
                // A service's name is the machine's name: reachable as "<name>.local".
                let names = results.compactMap { result -> String? in
                    if case .service(let name, _, _, _) = result.endpoint { return name + ".local" }
                    return nil
                }
                Task { @MainActor in
                    guard let self else { return }
                    if smbKind { self.smb = Array(Set(self.smb + names)).sorted() }
                    else { self.sftp = Array(Set(self.sftp + names)).sorted() }
                }
            }
            browser.start(queue: .main)
            browsers.append(browser)
        }
    }

    func stop() {
        browsers.forEach { $0.cancel() }
        browsers = []
    }
}
