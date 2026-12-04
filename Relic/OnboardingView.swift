import DeviceKit
import SwiftUI

/// First launch: which console, which language, how sharing works. Folders and network stay in Settings.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var step = 1
    @State private var choice = Choice.all[0]
    @State private var otherProfile = DeviceProfile.builtIn.first { $0.id == "minui" }?.id ?? ""
    @AppStorage("gameLanguage") private var language = GamePreferencesDefaults.language
    @AppStorage("gameRegionOrder") private var regionOrder = "Europe,USA,Japan"

    /// A console as people know it, and the profile that puts games where it looks for them.
    struct Choice: Identifiable, Equatable {
        let id: String
        let name: String
        let detail: String
        /// nil: "just on my Mac"; "": pick a profile from the list.
        let profile: String?

        static let all = [
            Choice(id: "miyoo", name: "Miyoo Mini", detail: "Onion", profile: "onion"),
            Choice(id: "anbernic", name: "Anbernic", detail: "Knulli · Batocera", profile: "batocera"),
            Choice(id: "everdrive", name: "EverDrive GBA", detail: String(localized: "Flash cart"), profile: "everdrive-gba"),
            Choice(id: "other", name: String(localized: "Another console"), detail: "MinUI · ArkOS · MiSTer…", profile: ""),
            Choice(id: "mac", name: String(localized: "Just on my Mac"), detail: String(localized: "For an emulator"), profile: nil),
        ]
    }

    var body: some View {
        VStack(spacing: 20) {
            HStack(spacing: 8) {
                ForEach([(1, String(localized: "Your console")), (2, String(localized: "Your language")), (3, String(localized: "Sharing"))], id: \.0) { n, title in
                    Text("\(n)  \(title)")
                        .font(.callout.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 6)
                        .background(n == step ? Color.accentColor : Color.secondary.opacity(0.15), in: .capsule)
                        .foregroundStyle(n == step ? .white : .secondary)
                }
            }
            Group {
                switch step {
                case 1: console
                case 2: languages
                default: sharing
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            HStack {
                if step > 1 { Button("Back") { step -= 1 } }
                Spacer()
                Button(step == 3 ? "Let’s go" : "Continue") { step == 3 ? finish() : (step += 1) }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 680, height: 540)
    }

    private var console: some View {
        VStack(spacing: 16) {
            header("What do you play on?", "Relic puts each game where your console looks for it, in the format it reads.")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 12)], spacing: 12) {
                ForEach(Choice.all) { c in
                    Button { choice = c } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(c.name).font(.headline)
                            Text(c.detail).font(.callout).foregroundStyle(.secondary)
                            if let id = c.profile, let profile = DeviceProfile.builtIn.first(where: { $0.id == id }), !profile.verified {
                                Text("Not tested on this console yet").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 70, alignment: .topLeading)
                        .padding(12)
                        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(choice == c ? Color.accentColor : .clear, lineWidth: 2))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(choice == c ? .isSelected : [])
                }
            }
            if choice.profile == "" {
                Picker("System on the SD card", selection: $otherProfile) {
                    ForEach(DeviceProfile.builtIn) { Text("\($0.name) (\($0.devices))").tag($0.id) }
                }
                .frame(maxWidth: 420)
            }
            if choice.profile != nil {
                Text("Tip: plug in its SD card now, Relic will recognise it.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var languages: some View {
        VStack(spacing: 14) {
            header("Which language for your games?", "When a game exists in several versions, Relic picks the one in your language, then the closest region.")
            Form {
                Picker("Game language", selection: $language) {
                    Text(verbatim: "Français").tag("Fr")
                    Text(verbatim: "English").tag("En")
                    Text(verbatim: "Español").tag("Es")
                    Text(verbatim: "Deutsch").tag("De")
                    Text(verbatim: "Italiano").tag("It")
                }
                RegionOrderPicker(selection: $regionOrder)
            }
            .formStyle(.grouped)
        }
    }

    private var sharing: some View {
        VStack(spacing: 14) {
            header("You download, you share", "Minerva has no file servers: every game comes from other people. While Relic is open, it sends back what you downloaded, as much as you received. That’s what keeps Minerva alive.")
            Text("You can change this in Settings › Games.").font(.callout).foregroundStyle(.secondary)
        }
    }

    private func header(_ title: LocalizedStringKey, _ text: LocalizedStringKey) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.title.weight(.bold))
            Text(text).multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 520)
        }
    }

    private func finish() {
        switch choice.profile {
        case nil: model.devices.choose(profileId: nil, name: "")
        case "": model.devices.choose(profileId: otherProfile,
                                      name: DeviceProfile.builtIn.first { $0.id == otherProfile }.map(shortName) ?? choice.name)
        case let id?: model.devices.choose(profileId: id, name: choice.name)
        }
        UserDefaults.standard.set(true, forKey: "onboarded")
        model.showOnboarding = false
        Task {
            if let platform = model.platform { await model.load(platform) }
            await model.library.scanAll()
        }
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
