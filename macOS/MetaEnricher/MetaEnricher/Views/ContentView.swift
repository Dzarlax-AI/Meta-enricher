import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @State private var inspectorPresented = false
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    @State private var enrichConflict: EnrichConflict? = nil

    var body: some View {
        @Bindable var appState = appState

        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 420)
        } detail: {
            if appState.selectedSession != nil {
                GalleryView()
                    .frame(minWidth: 280)
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if let progress = appState.bulkEnrichment { enrichmentBar(progress) }
                    }
                    .inspector(isPresented: $inspectorPresented) {
                        if appState.selectedPhotoIDs.count > 1 {
                            BulkInspectorView { fields in
                                enrichSelected(fields: fields)
                            }
                            .inspectorColumnWidth(min: 280, ideal: 320, max: 420)
                        } else if let photo = appState.selectedPhoto {
                            DetailView(photo: photo)
                                .inspectorColumnWidth(min: 300, ideal: 360, max: 480)
                        } else {
                            Text("Select a photo")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .toolbar {
                        toolbarContent
                    }
                    .onChange(of: appState.selectedPhoto) { _, newValue in
                        if newValue != nil {
                            withAnimation { inspectorPresented = true }
                        }
                    }
                    .onChange(of: appState.selectedPhotoIDs) { _, newValue in
                        if newValue.count > 1 {
                            withAnimation { inspectorPresented = true }
                        }
                    }
                    .confirmationDialog(
                        "Some photos already have metadata",
                        isPresented: Binding(
                            get: { enrichConflict != nil },
                            set: { if !$0 { enrichConflict = nil } }
                        ),
                        titleVisibility: .visible,
                        presenting: enrichConflict
                    ) { conflict in
                        Button("Fill Empty Only") {
                            appState.startBulkEnrichment(conflict.photos, fields: conflict.fields, overwrite: false)
                        }
                        .keyboardShortcut(.defaultAction)
                        Button("Overwrite All", role: .destructive) {
                            appState.startBulkEnrichment(conflict.photos, fields: conflict.fields, overwrite: true)
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: { conflict in
                        let fields = EnrichField.allCases
                            .filter(conflict.filledFields.contains)
                            .map(\.displayName)
                            .formatted(.list(type: .and))
                        if conflict.photos.count == 1 {
                            Text("Already filled in: \(fields).")
                        } else {
                            Text("\(conflict.conflictCount) of \(conflict.photos.count) photos already have some of these fields: \(fields).")
                        }
                    }
            } else {
                emptyState
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if let progress = appState.bulkEnrichment { enrichmentBar(progress) }
                    }
            }
        }
        .alert(
            "Some photos were not enriched",
            isPresented: Binding(
                get: { appState.bulkEnrichmentReport != nil },
                set: { if !$0 { appState.bulkEnrichmentReport = nil } }
            ),
            presenting: appState.bulkEnrichmentReport
        ) { report in
            if report.setupProblem != nil {
                Button("Set Up AI…") { appState.showAISetup = true }
            }
            Button("OK", role: .cancel) {}
        } message: { report in
            Text(verbatim: reportText(report))
        }
        .alert(
            "Send photos to \(appState.pendingSend?.host ?? "")?",
            isPresented: Binding(
                get: { appState.pendingSend != nil },
                set: { if !$0 { appState.pendingSend = nil } }
            ),
            presenting: appState.pendingSend
        ) { pending in
            Button("Send Photos") { appState.approve(pending) }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text("AI runs on this server, not on your Mac. It receives a reduced copy of each photo you enrich, your session notes and the photo's title, description, keywords and location. You are asked once for each server.")
        }
        .sheet(isPresented: Bindable(appState).showImport) {
            ImportView()
                .environment(appState)
        }
        .sheet(isPresented: Bindable(appState).showSettings) {
            SettingsView()
                .environment(appState)
        }
        .sheet(isPresented: Bindable(appState).showAISetup) {
            AISetupSheet()
                .environment(appState)
        }
        .accessibilityHidden(appState.showFullscreen)
        .toolbar(appState.showFullscreen ? .hidden : .automatic, for: .windowToolbar)
        .overlay {
            if appState.showFullscreen, let photo = appState.fullscreenPhoto {
                FullscreenView(photo: photo)
                    .environment(appState)
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        @Bindable var appState = appState

        ToolbarItem(placement: .navigation) {
            Picker("View", selection: Binding(
                get: { appState.viewMode },
                set: { mode in Task { await appState.setViewMode(mode) } }
            )) {
                Text("Edited").tag(ViewMode.edited)
                Text("Originals").tag(ViewMode.originals)
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                enrichSelected()
            } label: {
                Label("Enrich and Save", systemImage: "sparkles")
            }
            .disabled(appState.isBulkEnriching || appState.selectedPhotoIDs.isEmpty)
            .help("Fill in the selected photos with AI and save to the files right away")
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                appState.selectAllPhotos()
            } label: {
                Label("Select All", systemImage: "checkmark.circle")
            }
            .help("Select all photos")
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                withAnimation { inspectorPresented.toggle() }
            } label: {
                Label("Inspector", systemImage: "sidebar.right")
            }
            .help("Toggle inspector panel")
        }

    }

    // MARK: - Empty State

    private var emptyState: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 64))
                .foregroundStyle(.quaternary)

            if appState.cameraRoot == nil {
                VStack(spacing: 8) {
                    Text("No Photo Library Selected")
                        .font(.title2)
                        .fontWeight(.semibold)

                    Text("Set your camera library root folder to get started.")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)

                    Button("Choose Library Folder") {
                        appState.pickCameraRoot()
                    }
                    .buttonStyle(.borderedProminent)
                    .padding(.top, 4)
                }
            } else {
                VStack(spacing: 8) {
                    Text("Select a Session")
                        .font(.title2)
                        .fontWeight(.semibold)

                    Text("Choose a shooting session from the sidebar.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }

    // MARK: - Enrichment

    private func enrichmentBar(_ progress: BulkEnrichment) -> some View {
        HStack(spacing: 12) {
            ProgressView(value: Double(progress.processed), total: Double(progress.total))
                .frame(minWidth: 60, maxWidth: 160)
            Text("\(progress.processed) of \(progress.total)")
                .font(.caption.monospacedDigit())
                .fixedSize()
            Text(verbatim: progress.currentFile)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            Button("Cancel") { appState.cancelBulkEnrichment() }
                .controlSize(.small)
                .fixedSize()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private func reportText(_ report: BulkEnrichment) -> String {
        let done = report.processed - report.failures.count
        var lines = [String(localized: "\(done) of \(report.total) photos enriched.")]
        if let problem = report.setupProblem { return lines[0] + "\n" + problem }
        lines += report.failures.prefix(5).map { "\($0.fileName): \($0.message.prefix(200))" }
        if report.failures.count > 5 { lines.append("…") }
        return lines.joined(separator: "\n")
    }

    private func enrichSelected() {
        enrichSelected(fields: Set(EnrichField.allCases))
    }

    private func enrichSelected(fields: Set<EnrichField>) {
        let photos = appState.photos.filter { appState.selectedPhotoIDs.contains($0.id) }
        guard !photos.isEmpty else { return }

        let filled = photos.map { $0.meta.filledFields.intersection(fields) }.filter { !$0.isEmpty }
        if !filled.isEmpty {
            enrichConflict = EnrichConflict(
                fields: fields,
                filledFields: filled.reduce([]) { $0.union($1) },
                conflictCount: filled.count,
                photos: photos
            )
            return
        }

        appState.startBulkEnrichment(photos, fields: fields, overwrite: true)
    }

}

// MARK: - EnrichConflict

private struct EnrichConflict: Identifiable {
    let id = UUID()
    let fields: Set<EnrichField>
    let filledFields: Set<EnrichField>
    let conflictCount: Int
    let photos: [Photo]
}
