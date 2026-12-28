import SwiftUI

struct DetailView: View {
    @Environment(AppState.self) private var appState
    let photo: Photo

    @State private var newKeyword  = ""

    @State private var isSaving    = false
    @State private var isEnriching = false
    @State private var enrichTask: Task<Void, Never>?
    @State private var saveError: String?
    @State private var enrichError: Error?

    @State private var enrichFields: Set<EnrichField> = Set(EnrichField.allCases)

    private var form: MetaForm { appState.form(for: photo) }
    private var formBinding: Binding<MetaForm> {
        Binding(get: { appState.form(for: photo) }, set: { appState.setForm($0, for: photo) })
    }
    private var isUnsaved: Bool { appState.unsavedIDs.contains(photo.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                previewSection
                metadataSection
                cameraSection
            }
            .padding(.bottom, 12)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
        .onChange(of: photo.id) {
            // The result belongs to the previous photo and must not land in this form.
            enrichTask?.cancel()
            isEnriching = false
            newKeyword = ""
        }
        .onDisappear { enrichTask?.cancel() }
        .alert("Save Error", isPresented: isPresented($saveError), presenting: saveError) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: $0) }
        .alert("AI could not fill in this photo", isPresented: isPresented($enrichError), presenting: enrichError) { error in
            if AppState.needsAISetup(error) {
                Button("Set Up AI…") { appState.showAISetup = true }
            }
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: String($0.localizedDescription.prefix(300))) }
    }

    private func isPresented<Value>(_ value: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    // MARK: - Preview

    private var previewSection: some View {
        ZStack(alignment: .bottom) {
            ThumbnailView(url: photo.url, size: 1200, contentMode: .fill)
                .frame(maxWidth: .infinity)
                .frame(height: 280)
                .clipped()
                .onTapGesture { openFullscreen() }

            // Bottom frosted nav bar — no gradient
            HStack(spacing: 8) {
                Button { navigatePrev() } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.semibold))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Previous photo")
                .disabled(prevPhoto == nil)
                .opacity(prevPhoto == nil ? 0.3 : 1)

                Text(photo.url.lastPathComponent)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity)

                Button { navigateNext() } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .frame(width: 26, height: 26)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next photo")
                .disabled(nextPhoto == nil)
                .opacity(nextPhoto == nil ? 0.3 : 1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)

            // Fullscreen button
            Button { openFullscreen() } label: {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("View full size")
            .help("View full size")
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(8)
        }
        .frame(height: 280)
        .clipped()
    }

    // MARK: - Metadata Section

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorSectionHeader(title: "Metadata", icon: "tag")

            VStack(alignment: .leading, spacing: 12) {
                MetaField(label: "Rating") {
                    ratingPicker
                }

                MetaField(label: "Title", enrichSelected: enrichBinding(.title)) {
                    TextField("Title", text: formBinding.title)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .inspectorField()
                }

                MetaField(label: "Description", enrichSelected: enrichBinding(.description)) {
                    TextEditor(text: formBinding.description)
                        .font(.callout)
                        .frame(minHeight: 56, maxHeight: 80)
                        .scrollContentBackground(.hidden)
                        .inspectorField()
                }

                MetaField(label: "Keywords", enrichSelected: enrichBinding(.keywords)) {
                    keywordsEditor
                }

                MetaField(label: "Location", enrichSelected: enrichBinding(.location)) {
                    TextField("City, Country", text: formBinding.location)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .inspectorField()
                }

                MetaField(label: "Creator") {
                    TextField("Photographer name", text: formBinding.creator)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .inspectorField()
                }

                MetaField(label: "Copyright") {
                    TextField("© Your Name", text: formBinding.copyright)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .inspectorField()
                }
            }
            .padding(12)
            .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 12)
            .padding(.bottom, 4)
        }
    }

    private var ratingPicker: some View {
        HStack(spacing: 4) {
            Button { formBinding.rating.wrappedValue = 0 } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(form.rating == 0 ? Color.appAmber : .secondary)
                    .frame(width: 18, height: 18)
                    .background(form.rating == 0 ? Color.appAmber.opacity(0.15) : Color.clear, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("No rating")
            .accessibilityAddTraits(form.rating == 0 ? .isSelected : [])

            ForEach(1...5, id: \.self) { star in
                Button { formBinding.rating.wrappedValue = star } label: {
                    Image(systemName: star <= form.rating ? "star.fill" : "star")
                        .font(.system(size: 14))
                        .foregroundStyle(star <= form.rating ? Color.yellow : Color.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Rating: \(star) of 5")
                .accessibilityAddTraits(star == form.rating ? .isSelected : [])
            }
        }
    }

    private var keywordsEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !form.keywords.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(Array(form.keywords.enumerated()), id: \.offset) { _, kw in
                        HStack(spacing: 3) {
                            Text(kw)
                                .font(.caption)
                            Button {
                                formBinding.keywords.wrappedValue.removeAll { $0 == kw }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .frame(width: 14, height: 14)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Remove keyword \(kw)")
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.appAmber.opacity(0.12), in: Capsule())
                        .foregroundStyle(Color.appAmber)
                    }
                }
            }

            HStack(spacing: 6) {
                TextField("Add keyword…", text: $newKeyword)
                    .textFieldStyle(.plain)
                    .font(.callout)
                    .inspectorField()
                    .onSubmit { addKeyword() }

                Button("Add") { addKeyword() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(newKeyword.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    // MARK: - Camera Section

    private var cameraSection: some View {
        let rows = cameraRows
        guard !rows.isEmpty else { return AnyView(EmptyView()) }

        return AnyView(
            VStack(alignment: .leading, spacing: 0) {
                InspectorSectionHeader(title: "Camera", icon: "camera")

                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { idx, row in
                        VStack(spacing: 0) {
                            HStack {
                                Text(row.label)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 80, alignment: .leading)
                                Text(row.value)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)

                            if idx < rows.count - 1 {
                                Divider().padding(.leading, 10)
                            }
                        }
                    }
                }
                .background(.fill.quinary, in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 12)
                .padding(.bottom, 4)
            }
        )
    }

    private var cameraRows: [(label: LocalizedStringKey, value: String)] {
        let exif = photo.meta
        var rows: [(LocalizedStringKey, String)] = []
        if let make = exif.make, let model = exif.model { rows.append(("Camera", "\(make) \(model)")) }
        if let fl = exif.focalLength                    { rows.append(("Focal",   fl)) }
        if let ap = exif.aperture                       { rows.append(("Aperture", ap)) }
        if let ss = exif.shutterSpeed                   { rows.append(("Shutter",  ss)) }
        if let iso = exif.iso                           { rows.append(("ISO",     "ISO \(iso)")) }
        if let date = exif.dateTimeOriginal             { rows.append(("Date",    date)) }
        if let lat = exif.gpsLat, let lon = exif.gpsLon {
            rows.append(("GPS", String(format: "%.5f, %.5f", lat, lon)))
        }
        return rows
    }

    // MARK: - Action Bar

    private var actionBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isUnsaved {
                HStack(spacing: 6) {
                    Circle().fill(Color.appAmber).frame(width: 6, height: 6)
                    Text("Unsaved changes")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Revert") { appState.discardDraft(photo.id) }
                        .buttonStyle(.link)
                }
                .font(.caption)
            }

            HStack(spacing: 8) {
                Button {
                    Task { await save() }
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small).frame(width: 60)
                    } else {
                        Label("Save", systemImage: "square.and.arrow.down")
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("s", modifiers: .command)
                .disabled(isSaving || form.changes(from: photo.meta) == nil)

                Button {
                    appState.withPermissionToSendPhotos {
                        enrichTask = Task { await enrichWithAI() }
                    }
                } label: {
                    if isEnriching {
                        ProgressView().controlSize(.small).frame(width: 70)
                    } else if enrichFields.count == EnrichField.allCases.count {
                        Label("Suggest with AI", systemImage: "wand.and.stars")
                    } else {
                        Label("Suggest with AI (\(enrichFields.count))", systemImage: "wand.and.stars")
                    }
                }
                .buttonStyle(.bordered)
                .help("Fills in the checked fields so you can review them. Nothing is written until you save.")
                .disabled(isEnriching || enrichFields.isEmpty)

                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    // MARK: - Navigation

    private var photoIndex: Int? { appState.photos.firstIndex(where: { $0.id == photo.id }) }
    private var prevPhoto: Photo? {
        guard let idx = photoIndex, idx > 0 else { return nil }
        return appState.photos[idx - 1]
    }
    private var nextPhoto: Photo? {
        guard let idx = photoIndex, idx < appState.photos.count - 1 else { return nil }
        return appState.photos[idx + 1]
    }
    private func navigatePrev() { if let p = prevPhoto { appState.select(p) } }
    private func navigateNext() { if let p = nextPhoto { appState.select(p) } }

    // MARK: - Actions

    private func addKeyword() {
        let kw = newKeyword.trimmingCharacters(in: .whitespaces)
        newKeyword = ""
        guard !kw.isEmpty, !form.keywords.contains(kw) else { return }
        formBinding.keywords.wrappedValue.append(kw)
    }

    private func openFullscreen() {
        appState.fullscreenPhoto = photo
        appState.showFullscreen  = true
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            try await appState.save(photo)
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func enrichWithAI() async {
        isEnriching = true
        defer { if !Task.isCancelled { isEnriching = false } }

        do {
            // The form is context for the fields we're NOT regenerating
            let form = form
            var context = photo.meta
            context.title       = form.title.isEmpty       ? nil : form.title
            context.description = form.description.isEmpty ? nil : form.description
            context.keywords    = form.keywords
            context.location    = form.location.isEmpty    ? nil : form.location

            let suggestion = try await EnrichmentService.suggest(
                for: photo.url,
                meta: context,
                fields: enrichFields,
                server: appState.ollamaServer,
                model: appState.ollamaModel,
                sessionNotes: appState.sessionNotes
            )
            guard !Task.isCancelled else { return }

            var updated = self.form
            if enrichFields.contains(.title)       { updated.title       = suggestion.title       ?? updated.title }
            if enrichFields.contains(.description) { updated.description = suggestion.description ?? updated.description }
            if enrichFields.contains(.keywords), !suggestion.keywords.isEmpty { updated.keywords = suggestion.keywords }
            if enrichFields.contains(.location)    { updated.location    = suggestion.location    ?? updated.location }
            appState.setForm(updated, for: photo)
        } catch {
            guard !Task.isCancelled else { return }
            enrichError = error
        }
    }

    private func enrichBinding(_ field: EnrichField) -> Binding<Bool> {
        Binding(
            get: { enrichFields.contains(field) },
            set: { if $0 { enrichFields.insert(field) } else { enrichFields.remove(field) } }
        )
    }

}

// MARK: - Inspector Section Header

private struct InspectorSectionHeader: View {
    let title: LocalizedStringKey
    let icon: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.appAmber)
            Text(title)
                .textCase(.uppercase)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .tracking(0.6)
        }
        .padding(.horizontal, 12)
        .padding(.top, 16)
        .padding(.bottom, 6)
    }
}

// MARK: - Meta Field Row (Label on Top)

private struct MetaField<Content: View>: View {
    let label: LocalizedStringKey
    var enrichSelected: Binding<Bool>? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                if let sel = enrichSelected {
                    Button { sel.wrappedValue.toggle() } label: {
                        Image(systemName: sel.wrappedValue ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 14))
                            .foregroundStyle(sel.wrappedValue ? Color.appAmber : Color.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Let AI suggest this field")
                    .accessibilityLabel("Let AI suggest this field")
                    .accessibilityAddTraits(sel.wrappedValue ? .isSelected : [])
                }

                Text(label)
                    .textCase(.uppercase)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .tracking(0.5)
            }

            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(enrichSelected?.wrappedValue == false ? 0.4 : 1.0)
                .animation(.easeInOut(duration: 0.15), value: enrichSelected?.wrappedValue)
        }
    }
}

// MARK: - Flow Layout

struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
