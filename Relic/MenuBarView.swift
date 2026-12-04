import SwiftUI

struct MenuBarView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let manager = model.transfers
        let active = manager.transfers.filter { $0.state == .downloading }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Relic").font(.headline)
                Spacer()
                Text("↓ \(rate(manager.downloadRate))  ↑ \(rate(manager.uploadRate))")
                    .font(.callout).monospacedDigit().foregroundStyle(.secondary)
            }
            if manager.killSwitchEngaged {
                Label("Network interface down: paused", systemImage: "network.slash").foregroundStyle(.orange)
            }
            if active.isEmpty {
                Text(manager.hasActivity ? String(localized: "Seeding \(manager.transfers.count { $0.state == .seeding }) files") : String(localized: "Nothing in progress"))
                    .foregroundStyle(.secondary)
            }
            ForEach(active.prefix(4)) { t in
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.name).lineLimit(1).truncationMode(.middle).font(.callout)
                    ProgressView(value: t.fraction)
                }
            }
            // ponytail: "ratio" stays in advanced views; here it reads as what the user gave back.
            Text("You gave back \(min(manager.globalRatio, 9.99).formatted(.percent.precision(.fractionLength(0)))) of what you downloaded.")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Button("Pause All") { manager.pauseAll() }.disabled(manager.activeCount == 0)
                Spacer()
                Button("Open Relic") {
                    NSApp.setActivationPolicy(.regular)
                    openWindow(id: "main")
                    NSApp.activate()
                }
                .buttonStyle(.borderedProminent)
            }
            Divider()
            Button("Quit Relic (stops seeding)") { NSApp.terminate(nil) }
                .buttonStyle(.plain).foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(width: 320)
    }
}
