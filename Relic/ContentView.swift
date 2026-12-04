import MinervaKit
import SwiftUI

struct ContentView: View {
    @Environment(AppModel.self) private var model
    @State private var showInspector = true

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        } detail: {
            if model.showsTransfers {
                TransfersView()
            } else if model.showsCollection {
                CollectionView()
            } else if let device = model.selectedDevice {
                DeviceView(device: device)
            } else if let platform = model.platform {
                ConsoleView(platform: platform).overlay(alignment: .bottom) { StatusBar() }
            } else {
                browser
            }
        }
        .task { await model.start() }
        .sheet(isPresented: $model.showOnboarding) { OnboardingView() }
        .onChange(of: model.sidebarSelection) { _, path in
            if let path { Task { await model.open(path) } }
        }
        .onChange(of: model.selection) { Task { await model.inspectSelection() } }
        .onAppear { NSApp.setActivationPolicy(.regular) }
        .onDisappear {
            // Window closed while transfers run: keep going from the menu bar, without a Dock icon.
            if model.transfers.hasActivity { NSApp.setActivationPolicy(.accessory) }
        }
    }

    @ViewBuilder private var browser: some View {
        @Bindable var model = model
        FileTableView()
                .navigationTitle(model.title)
                .navigationSubtitle(model.subtitle)
                .searchable(text: $model.searchText, placement: .toolbar, prompt: "Search Minerva")
                .onChange(of: model.searchText) { model.searchChanged() }
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        Button("Up", systemImage: "chevron.up") { Task { await model.goUp() } }
                            .disabled(model.path.isEmpty)
                    }
                    ToolbarItem {
                        Button("Download", systemImage: "arrow.down.circle") {
                            Task { await model.download(model.selectedFiles) }
                        }
                        .disabled(model.selectedFiles.isEmpty)
                    }
                    ToolbarItem {
                        FilterMenu(filter: $model.filter)
                    }
                    ToolbarItem {
                        Button("Inspector", systemImage: "sidebar.trailing") { showInspector.toggle() }
                    }
                }
                .inspector(isPresented: $showInspector) {
                    InspectorView()
                        .inspectorColumnWidth(min: 260, ideal: 300)
                }
                .overlay(alignment: .bottom) { StatusBar() }
    }
}

private struct FilterMenu: View {
    @Binding var filter: FileFilter

    var body: some View {
        Menu("Filters", systemImage: "line.3.horizontal.decrease") {
            Section("Regions") {
                ForEach(FileFilter.regions, id: \.self) { region in
                    Toggle(region, isOn: Binding(
                        get: { filter.regions.contains(region) },
                        set: { on in if on { filter.regions.insert(region) } else { filter.regions.remove(region) } }))
                }
            }
            Toggle("Hide demos, betas and prototypes", isOn: $filter.hidePreRelease)
            Toggle("Missing from my collection only", isOn: $filter.missingOnly)
        }
    }
}

private struct StatusBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        if let text = model.error ?? model.status {
            HStack(spacing: 8) {
                if model.error == nil { ProgressView().controlSize(.small) }
                else { Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange) }
                Text(text).lineLimit(1)
            }
            .font(.callout)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .glassEffect()
            .padding(12)
        }
    }
}
