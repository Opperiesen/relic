import LibraryKit
import SwiftUI

struct CollectionView: View {
    @Environment(AppModel.self) private var model
    @State private var notFound: String?

    var body: some View {
        let library = model.library
        let systems = library.systems
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                    StatCard(title: "Owned", value: "\(systems.reduce(0) { $0 + $1.owned })", note: "by name and size")
                    StatCard(title: "Verified", value: "\(systems.reduce(0) { $0 + $1.verified })", note: "CRC32 + SHA-1")
                    StatCard(title: "Other size", value: "\(systems.reduce(0) { $0 + $1.mismatched })", note: "another dump or damaged")
                    StatCard(title: "Unknown", value: "\(systems.reduce(0) { $0 + $1.unknown })", note: "not in Minerva's folder")
                }
                Text("Compared with Minerva's sets, using the current region and pre-release filters.")
                    .font(.callout).foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12)], spacing: 12) {
                    ForEach(systems) { SystemCard(system: $0) }
                }
            }
            .padding(20)
        }
        .overlay {
            if systems.isEmpty && library.progress == nil {
                ContentUnavailableView("No folders yet", systemImage: "books.vertical",
                                       description: Text("Add a folder named like a Minerva system, e.g. “Nintendo - Game Boy Advance”."))
            }
        }
        .overlay(alignment: .bottom) {
            if let progress = library.progress {
                Label(progress, systemImage: "magnifyingglass").padding(.horizontal, 14).padding(.vertical, 8)
                    .glassEffect().padding(12)
            }
        }
        .navigationTitle("My Collection")
        .toolbar {
            ToolbarItem {
                Button("Rescan", systemImage: "arrow.clockwise") { Task { await library.scanAll() } }
            }
            ToolbarItem {
                Button("Add Folder…", systemImage: "folder.badge.plus") { addFolder() }
            }
        }
        .alert("No matching Minerva folder", isPresented: Binding(get: { notFound != nil }, set: { if !$0 { notFound = nil } })) {
        } message: {
            Text("No indexed Minerva folder is named “\(notFound ?? "")”. Open the matching Minerva folder, then choose Set Local Folder… from its context menu.")
        }
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { if await !model.library.addFolder(url) { notFound = url.lastPathComponent } }
    }
}

private struct StatCard: View {
    let title: LocalizedStringKey
    let value: String
    let note: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(value).font(.title.weight(.semibold)).monospacedDigit()
            Text(note).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
    }
}

private struct SystemCard: View {
    @Environment(AppModel.self) private var model
    let system: LibraryModel.System

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(system.name).font(.headline).lineLimit(1)
                Spacer()
                Text(system.collection).font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: system.fraction).tint(.teal)
            HStack {
                Text("\(system.owned) / \(system.total) · \(system.fraction.formatted(.percent.precision(.fractionLength(1))))")
                    .monospacedDigit()
                Spacer()
                Text(system.local.path).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            }
            .font(.callout)
            HStack {
                Button("\(system.missing) missing") { Task { await model.showMissing(in: system.path) } }
                    .buttonStyle(.link)
                Spacer()
                Button("Verify All") { Task { await model.library.verifyAll(system) } }
                    .controlSize(.small)
                    .disabled(system.owned == system.verified)
            }
        }
        .padding(16)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
    }
}
