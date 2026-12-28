import SwiftUI

struct SidebarView: View {
    @Environment(AppState.self) private var appState

    private var sessionsByYear: [(String, [PhotoSession])] {
        let grouped = Dictionary(grouping: appState.sessions) {
            String($0.dateString.prefix(4))
        }
        return grouped.sorted { $0.key > $1.key }
    }

    var body: some View {
        @Bindable var appState = appState

        List(selection: Bindable(appState).selectedSession) {
            if appState.sessions.isEmpty {
                emptyContent
            } else {
                ForEach(sessionsByYear, id: \.0) { (year, sessions) in
                    Section(year) {
                        ForEach(sessions) { session in
                            SessionRowView(session: session)
                                .tag(session)
                                .listRowSeparator(.hidden)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Sessions")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    appState.pickCameraRoot()
                } label: {
                    Label("Choose Library Folder", systemImage: "folder.badge.gearshape")
                }
                .help(appState.cameraRoot.map { "Library: \($0.lastPathComponent)\nClick to change" } ?? "Choose library folder")
            }
        }
        .onChange(of: appState.selectedSession?.id) {
            if let session = appState.selectedSession {
                Task { await appState.selectSession(session) }
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack(spacing: 0) {
                Button {
                    appState.showImport = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.down.to.line")
                        Text("Import")
                    }
                    .font(.callout)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Import from SD card")

                Divider().frame(height: 20)

                Button {
                    appState.showSettings = true
                } label: {
                    Image(systemName: "gear")
                        .font(.callout)
                        .frame(width: 44)
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Settings")
            }
            .foregroundStyle(.secondary)
            .background(.bar)
            .overlay(alignment: .top) { Divider() }
        }
    }

    @ViewBuilder
    private var emptyContent: some View {
        if appState.cameraRoot == nil {
            VStack(spacing: 12) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.largeTitle)
                    .foregroundStyle(.quaternary)
                Text("No library selected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Choose…") { appState.pickCameraRoot() }
                    .buttonStyle(.borderless)
                    .font(.caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        } else {
            VStack(spacing: 8) {
                Image(systemName: "tray")
                    .font(.largeTitle)
                    .foregroundStyle(.quaternary)
                Text("No sessions found")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
        }
    }
}

// MARK: - SessionRowView

struct SessionRowView: View {
    let session: PhotoSession
    @Environment(AppState.self) private var appState

    @State private var thumbURL: URL? = nil
    @State private var count: (enriched: Int, total: Int)?

    var body: some View {
        HStack(spacing: 10) {
            // Thumbnail
            Group {
                if let url = thumbURL {
                    ThumbnailView(url: url, size: 120, contentMode: .fill)
                } else {
                    Rectangle()
                        .fill(.fill.tertiary)
                        .overlay {
                            Image(systemName: "photo")
                                .font(.system(size: 14))
                                .foregroundStyle(.quaternary)
                        }
                }
            }
            .frame(width: 56, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 7))

            // Text
            VStack(alignment: .leading, spacing: 3) {
                Text(session.dateString)
                    .font(.system(.callout, design: .monospaced))
                    .fontWeight(.medium)

                if let label = session.label, !label.isEmpty {
                    Text(label)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                progress
            }

            Spacer(minLength: 0)

            if isProcessing {
                Image(systemName: "sparkles")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.appAmber)
                    .symbolEffect(.pulse, options: .repeating)
                    .accessibilityLabel("Enriching…")
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 2)
        .accessibilityElement(children: .combine)
        .task(id: RefreshID(session: session, revision: appState.metadataRevision)) {
            async let thumb = PhotoScanner.shared.firstPhotoURL(
                in: session,
                picksFolderName: appState.effectivePicksFolderName
            )
            async let status = PhotoScanner.shared.enrichmentCount(
                for: session,
                picksFolderName: appState.effectivePicksFolderName
            )
            thumbURL = await thumb
            let loaded = await status
            if !Task.isCancelled { count = loaded }
        }
    }

    private struct RefreshID: Equatable {
        let session: PhotoSession
        let revision: Int
    }

    private var isProcessing: Bool {
        appState.enrichingIDs.contains { $0.hasPrefix(session.id + "/") }
    }

    @ViewBuilder
    private var progress: some View {
        if session.editedCount == 0 {
            if session.originalsCount > 0 {
                Text("Originals only: \(session.originalsCount)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if let count, count.total > 0 {
            Text("\(count.enriched) of \(count.total) enriched")
                .font(.caption)
                .foregroundStyle(.secondary)
            ProgressView(value: Double(count.enriched), total: Double(count.total))
                .progressViewStyle(.linear)
                .controlSize(.small)
                .accessibilityHidden(true)
        }
    }
}
