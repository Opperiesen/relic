import MinervaKit
import SwiftUI

struct InspectorView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        switch model.selectedRow {
        case .file(let file): FileDetails(file: file, rom: model.rom)
        case .folder(let folder):
            Form {
                LabeledContent("Folder", value: folder.name)
                LabeledContent("Size", value: folder.displaySize)
                Button(model.pinned.contains(folder.path) ? String(localized: "Unpin") : String(localized: "Pin for offline index")) {
                    model.togglePin(folder.path)
                }
            }
            .formStyle(.grouped)
        case nil:
            ContentUnavailableView(model.selection.count > 1 ? String(localized: "\(model.selection.count) selected") : String(localized: "No selection"),
                                   systemImage: "doc.text.magnifyingglass")
        }
    }
}

private struct FileDetails: View {
    @Environment(AppModel.self) private var model
    let file: CatalogFile
    let rom: RomPage?
    @State private var verifying = false

    var body: some View {
        let tags = file.tags
        Form {
            Section {
                Text(tags.title).font(.title3.weight(.semibold))
                LabeledContent("File", value: file.name)
                if let size = file.size ?? rom?.size {
                    LabeledContent("Size", value: size.formatted(.byteCount(style: .file)))
                } else if !file.sizeText.isEmpty {
                    LabeledContent("Size", value: file.displaySize)
                }
                if !tags.regions.isEmpty { LabeledContent("Region", value: tags.regions.joined(separator: ", ")) }
                if !tags.languages.isEmpty { LabeledContent("Languages", value: tags.languages.joined(separator: ", ")) }
                if let disc = tags.disc { LabeledContent("Disc", value: "\(disc)") }
            }
            Section("Minerva") {
                if let rom {
                    LabeledContent("Console", value: rom.console)
                    LabeledContent("Torrent", value: "\(rom.torrents.split(separator: "/").last ?? "") · #\(rom.soId)")
                    LabeledContent("CRC32") { Text(rom.crc32).monospaced().textSelection(.enabled) }
                    LabeledContent("SHA-1") { Text(rom.sha1).monospaced().font(.caption).textSelection(.enabled) }
                } else if file.romId != nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            Section("My collection") {
                LabeledContent("Status") { StatusLabel(file: file) }
                if case .owned(let url) = model.library.status[file.path] {
                    LabeledContent("File") { Text(url.path).font(.caption).textSelection(.enabled) }
                    Button(verifying ? String(localized: "Verifying…") : String(localized: "Verify against Minerva"), systemImage: "checkmark.seal") {
                        verifying = true
                        Task { _ = await model.library.verify(file); verifying = false }
                    }
                    .disabled(verifying)
                }
            }
            Section {
                Button("Download", systemImage: "arrow.down.circle") { Task { await model.download([file]) } }
                    .buttonStyle(.borderedProminent)
                    .disabled(file.romId == nil)
                    .frame(maxWidth: .infinity)
                ForEach(model.devices.devices) { device in
                    Button("Download and copy to \(device.name)", systemImage: "sdcard") {
                        Task { await model.devices.add([file], to: device) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .formStyle(.grouped)
    }
}
