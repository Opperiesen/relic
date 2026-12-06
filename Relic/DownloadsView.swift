import MinervaKit
import SwiftUI

/// What's downloading, then what's done, and one sentence about sharing.
struct DownloadsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let transfers = model.transfers.transfers
        let active = transfers.filter { [.queued, .downloading, .paused, .failed].contains($0.state) }
        let done = transfers.filter { $0.state == .seeding || $0.state == .done }.reversed()
        List {
            if !active.isEmpty {
                Section("In progress") {
                    ForEach(active) { ActiveRow(transfer: $0) }
                }
            }
            if !done.isEmpty {
                Section {
                    ForEach(Array(done)) { transfer in
                        HStack {
                            Text(GameCatalog.displayTitle(NameTags(fileName: transfer.name).title)).font(.callout.weight(.semibold))
                            Spacer()
                            Text(transfer.system).font(.caption).foregroundStyle(.secondary)
                            Button("Show in Finder", systemImage: "magnifyingglass") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: transfer.destination)])
                            }
                            .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                } header: {
                    HStack {
                        Text("Done")
                        Spacer()
                        Button("Clear") { model.transfers.clearFinished() }.buttonStyle(.link).font(.caption)
                    }
                }
            }
            Section {
                Text("While Relic is open, you share your games with others, as they did for you.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .overlay {
            if transfers.isEmpty {
                ContentUnavailableView("Nothing downloading", systemImage: "arrow.down.circle",
                                       description: Text("Games you put on a console or get on your Mac show up here."))
            }
        }
        .navigationTitle("Downloads")
    }
}

private struct ActiveRow: View {
    @Environment(AppModel.self) private var model
    let transfer: Transfer

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(GameCatalog.displayTitle(NameTags(fileName: transfer.name).title)).font(.callout.weight(.semibold))
                    Spacer()
                    Text(detail).font(.caption).foregroundStyle(transfer.state == .failed ? .orange : .secondary)
                }
                ProgressView(value: transfer.fraction).progressViewStyle(.linear)
                Text(transfer.system).font(.caption).foregroundStyle(.secondary)
            }
            switch transfer.state {
            case .paused, .failed:
                Button("Resume", systemImage: "play.fill") { model.transfers.resume(transfer) }.labelStyle(.iconOnly)
            default:
                Button("Pause", systemImage: "pause.fill") { model.transfers.pause(transfer) }.labelStyle(.iconOnly)
            }
            Button("Remove", systemImage: "xmark") { model.transfers.remove(transfer) }.labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 4)
    }

    private var detail: String {
        switch transfer.state {
        case .queued: String(localized: "Waiting")
        case .paused: String(localized: "Paused")
        case .failed: transfer.message ?? String(localized: "Failed")
        default: "\(Int(transfer.fraction * 100)) %"
        }
    }
}
