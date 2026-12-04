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
            TableColumn("Size") { row in
                Text(row.sizeText)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .width(min: 70, ideal: 90)
        }
        .contextMenu(forSelectionType: Row.ID.self) { ids in
            let files = model.rows.filter { ids.contains($0.id) }.compactMap(\.file)
            if !files.isEmpty {
                Button(files.count == 1 ? "Download" : "Download \(files.count) Files") {
                    Task { await model.download(files) }
                }
            }
            if ids.count == 1, case .folder(let folder) = model.rows.first(where: { $0.id == ids.first }) {
                Button(model.pinned.contains(folder.path) ? "Unpin" : "Pin for offline index") {
                    model.togglePin(folder.path)
                }
            }
        } primaryAction: { ids in
            Task { await model.activate(ids) }
        }
        .overlay {
            if model.rows.isEmpty && model.status == nil {
                ContentUnavailableView(model.searchText.isEmpty ? "Empty folder" : "No results",
                                       systemImage: model.searchText.isEmpty ? "folder" : "magnifyingglass")
            }
        }
    }
}

extension Row {
    var isFolder: Bool { if case .folder = self { true } else { false } }
    var file: CatalogFile? { if case .file(let f) = self { f } else { nil } }

    var sizeText: String {
        switch self {
        case .folder(let f): f.sizeText
        case .file(let f): f.size.map { $0.formatted(.byteCount(style: .file)) } ?? f.sizeText
        }
    }
}
