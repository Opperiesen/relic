import MinervaKit
import SwiftUI

struct FileTableView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Table(model.rows, selection: $model.selection) {
            TableColumn("Name") { row in
                Label(row.name, systemImage: row.isFolder ? "folder" : "doc")
                    .lineLimit(1)
                    .help(row.name)
            }
            .width(min: 240, ideal: 460)
            TableColumn("Region") { row in
                Text(row.file?.tags.regions.joined(separator: ", ") ?? "")
                    .foregroundStyle(.secondary)
            }
            .width(min: 70, ideal: 110)
            TableColumn("Status") { row in
                if let file = row.file { StatusLabel(file: file) }
            }
            .width(min: 90, ideal: 120)
            TableColumn("Size") { row in
                Text(row.sizeText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 90)
        }
        // Empty stripes behind "No results" read as rows still loading.
        .alternatingRowBackgrounds(model.rows.isEmpty ? .disabled : .enabled)
        .contextMenu(forSelectionType: Row.ID.self) { ids in
            let files = model.rows.filter { ids.contains($0.id) }.compactMap(\.file)
            if !files.isEmpty {
                Button(files.count == 1 ? String(localized: "Download") : String(localized: "Download \(files.count) Files")) {
                    Task { await model.download(files) }
                }
                AddToDeviceMenu(files: files)
            }
            if ids.count == 1, case .folder(let folder) = model.rows.first(where: { $0.id == ids.first }) {
                Button("Set Local Folder…") { pickLocalFolder(for: folder.path, library: model.library) }
                Button(model.pinned.contains(folder.path) ? String(localized: "Unpin") : String(localized: "Pin for offline index")) {
                    model.togglePin(folder.path)
                }
            }
        } primaryAction: { ids in
            Task { await model.activate(ids) }
        }
        .overlay {
            if model.rows.isEmpty && model.status == nil {
                ContentUnavailableView(model.searchText.isEmpty ? String(localized: "Empty folder") : String(localized: "No results"),
                                       systemImage: model.searchText.isEmpty ? "folder" : "magnifyingglass")
            }
        }
    }
}

/// "Add to <device>" for each known device: downloads what's missing, copies when plugged in.
struct AddToDeviceMenu: View {
    @Environment(AppModel.self) private var model
    let files: [CatalogFile]

    var body: some View {
        if !model.devices.devices.isEmpty {
            Menu("Add to Device") {
                ForEach(model.devices.devices) { device in
                    Button(device.name) { Task { await model.devices.add(files, to: device) } }
                }
            }
        }
    }
}

/// Owned / different size / missing, or the transfer state when it's being downloaded.
struct StatusLabel: View {
    @Environment(AppModel.self) private var model
    let file: CatalogFile

    var body: some View {
        let (text, color) = describe()
        Label(text, systemImage: "circle.fill")
            .labelStyle(StatusDotStyle(color: color))
            .foregroundStyle(color)
    }

    private func describe() -> (String, Color) {
        if let t = model.transfers.transfers.first(where: { $0.romId == file.romId }),
           t.state == .downloading || t.state == .queued {
            return (t.state == .queued ? String(localized: "Queued") : "\(Int(t.fraction * 100)) %", .secondary)
        }
        switch model.library.status[file.path] {
        case .owned:
            return model.library.verification(of: file) == false ? (String(localized: "Bad hash"), .red) : (String(localized: "Owned"), .teal)
        case .mismatch: return (String(localized: "Other size"), .orange)
        case .missing: return (String(localized: "Missing"), .orange)
        case nil: return ("", .secondary)
        }
    }
}

private struct StatusDotStyle: LabelStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 6))
            configuration.title
        }
    }
}

@MainActor
func pickLocalFolder(for path: String, library: LibraryModel) {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    panel.message = "Choose where your \(path.split(separator: "/").last ?? "") files are."
    guard panel.runModal() == .OK, let url = panel.url else { return }
    Task { await library.setLocalFolder(url, for: path) }
}

extension Row {
    var isFolder: Bool { if case .folder = self { true } else { false } }
    var file: CatalogFile? { if case .file(let f) = self { f } else { nil } }

    var sizeText: String {
        switch self {
        case .folder(let f): f.displaySize
        case .file(let f): f.displaySize
        }
    }
}
