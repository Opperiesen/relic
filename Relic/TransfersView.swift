import SwiftUI

struct TransfersView: View {
    @Environment(AppModel.self) private var model
    private var manager: TransferManager { model.transfers }
    @AppStorage("advancedMode") private var advanced = false

    var body: some View {
        List {
            if manager.killSwitchEngaged {
                Label("\(manager.boundInterface ?? "") is down: every transfer is paused until it comes back.",
                      systemImage: "network.slash")
                    .foregroundStyle(.orange)
            }
            section(String(localized: "Downloading"), [.downloading, .queued, .paused, .failed])
            section(advanced && manager.ratioGoal > 0 ? String(localized: "Seeding · goal ratio \(manager.ratioGoal.formatted())") : String(localized: "Seeding"), [.seeding])
            section(String(localized: "Done"), [.done])
        }
        .overlay {
            if manager.transfers.isEmpty {
                ContentUnavailableView("No transfers", systemImage: "arrow.down.circle",
                                       description: Text("Select files and choose Download."))
            }
        }
        .navigationTitle("Transfers")
        .navigationSubtitle(advanced
            ? "↓ \(rate(manager.downloadRate)) · ↑ \(rate(manager.uploadRate)) · ratio \(manager.globalRatio.formatted(.number.precision(.fractionLength(2))))"
            : "↓ \(rate(manager.downloadRate)) · ↑ \(rate(manager.uploadRate))")
        .toolbar {
            ToolbarItem { InterfaceMenu() }
            ToolbarItem {
                Button("Pause All", systemImage: "pause.circle") { manager.pauseAll() }
                    .disabled(manager.activeCount == 0)
            }
            ToolbarItem {
                Button("Clear Finished", systemImage: "checkmark.circle") { manager.clearFinished() }
                    .disabled(!manager.transfers.contains { $0.state == .done })
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, _ states: Set<Transfer.State>) -> some View {
        let items = manager.transfers.filter { states.contains($0.state) }
        if !items.isEmpty {
            Section(title) {
                ForEach(items) { TransferRow(transfer: $0) }
            }
        }
    }
}

private struct TransferRow: View {
    @Environment(AppModel.self) private var model
    let transfer: Transfer

    var body: some View {
        let manager = model.transfers
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(transfer.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            if transfer.state == .downloading || transfer.state == .paused || transfer.state == .queued {
                ProgressView(value: transfer.fraction)
            }
            Text(transfer.message ?? transfer.system).font(.caption)
                .foregroundStyle(transfer.state == .failed ? .orange : .secondary)
        }
        .padding(.vertical, 4)
        .contextMenu {
            switch transfer.state {
            case .downloading, .queued: Button("Pause") { manager.pause(transfer) }
            case .paused, .failed: Button("Resume") { manager.resume(transfer) }
            default: EmptyView()
            }
            Button("Show in Finder") {
                let path = FileManager.default.fileExists(atPath: transfer.destination) ? transfer.destination : transfer.partPath
                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
            }
            Divider()
            Button("Remove", role: .destructive) { manager.remove(transfer) }
        }
    }

    private var detail: String {
        let size = transfer.size.formatted(.byteCount(style: .file))
        switch transfer.state {
        case .queued: return String(localized: "Queued · \(size)")
        case .downloading: return String(localized: "\(Int(transfer.fraction * 100)) % of \(size)")
        case .paused: return String(localized: "Paused · \(Int(transfer.fraction * 100)) %")
        case .seeding: return String(localized: "Seeding · \(size)")
        case .done: return size
        case .failed: return String(localized: "Failed")
        }
    }
}

/// Binds every transfer to one network interface (e.g. the VPN's utun) — the kill switch.
struct InterfaceMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let manager = model.transfers
        Menu("Network", systemImage: manager.boundInterface == nil ? "network" : "lock.shield") {
            Picker("Bind transfers to", selection: Binding(get: { manager.boundInterface }, set: { manager.boundInterface = $0 })) {
                Text("All interfaces").tag(String?.none)
                ForEach(manager.interfaces, id: \.self) { Text($0).tag(String?.some($0)) }
            }
            .pickerStyle(.inline)
        }
    }
}

func rate(_ bytesPerSecond: Int) -> String {
    "\(Int64(bytesPerSecond).formatted(.byteCount(style: .file)))/s"
}
