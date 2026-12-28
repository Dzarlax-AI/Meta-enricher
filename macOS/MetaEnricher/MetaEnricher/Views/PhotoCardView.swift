import SwiftUI

// MARK: - PhotoCardView

struct PhotoCardView: View {
    @Environment(AppState.self) private var appState
    let photo: Photo

    @State private var isHovered = false

    private var isSelected: Bool {
        appState.selectedPhotoIDs.contains(photo.id)
    }
    private var isEnriching: Bool { appState.enrichingIDs.contains(photo.id) }

    var body: some View {
        ThumbnailView(url: photo.url, size: 1200)
            .frame(maxWidth: .infinity)
            .background(Color.black.opacity(0.9))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            // All overlays are inside .overlay so they never expand the card's height
            .overlay {
                ZStack {
                    // Bottom frosted bar + meta on hover
                    if isHovered {
                        VStack(alignment: .leading, spacing: 2) {
                            if let title = photo.meta.title, !title.isEmpty {
                                Text(title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                            }
                            if let location = photo.meta.location, !location.isEmpty {
                                HStack(spacing: 3) {
                                    Image(systemName: "mappin.circle.fill")
                                        .font(.system(size: 8))
                                    Text(location)
                                        .font(.caption2)
                                }
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            }
                            Text(photo.url.lastPathComponent)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.ultraThinMaterial)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                    }

                    // Top-left: checkbox
                    if isHovered || appState.selectedPhotoIDs.count > 1 {
                        checkboxOverlay
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .transition(.scale(scale: 0.5, anchor: .topLeading).combined(with: .opacity))
                    }

                    // Top-right: enrichment badge
                    HStack(spacing: 4) {
                        if appState.unsavedIDs.contains(photo.id) { unsavedBadge }
                        enrichmentBadge
                    }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(6)

                    // Bottom-left: star rating
                    if let rating = photo.meta.rating, rating > 0 {
                        ratingBadge(rating: rating)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                            .padding(6)
                    }

                    // Selected ring
                    if isSelected {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(Color.appAmber, lineWidth: 2.5)
                    }

                    // Enriching scan animation
                    if isEnriching {
                        EnrichmentScanOverlay()
                    }
                }
            }
            .shadow(
                color: isSelected
                    ? Color.appAmber.opacity(0.4)
                    : .black.opacity(isHovered ? 0.28 : 0.14),
                radius: isSelected ? 10 : (isHovered ? 8 : 3),
                y: isHovered ? 4 : 1
            )
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .onTapGesture(perform: click)
            .simultaneousGesture(TapGesture(count: 2).onEnded(openFullscreen))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: photo.meta.title ?? photo.url.lastPathComponent))
            .accessibilityValue(accessibilityStatus)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { appState.select(photo) }
            .accessibilityAction(named: "Add to or remove from selection") { appState.toggleSelection(of: photo) }
            .accessibilityAction(named: "View full size", openFullscreen)
            .animation(.easeInOut(duration: 0.15), value: isHovered)
            .animation(.easeInOut(duration: 0.15), value: isSelected)
    }

    // MARK: - Actions

    private func click() {
        let modifiers = NSEvent.modifierFlags
        if modifiers.contains(.command) {
            appState.toggleSelection(of: photo)
        } else if modifiers.contains(.shift) {
            appState.extendSelection(to: photo)
        } else {
            appState.select(photo)
        }
    }

    private func openFullscreen() {
        guard NSEvent.modifierFlags.isDisjoint(with: [.command, .shift]) else { return }
        appState.select(photo)
        appState.fullscreenPhoto = photo
        appState.showFullscreen = true
    }

    private var accessibilityStatus: Text {
        if appState.unsavedIDs.contains(photo.id) { return Text("Unsaved changes") }
        if photo.isEnriched { return Text("Enriched") }
        return photo.hasPartialMeta ? Text("Partly enriched") : Text("Not enriched")
    }

    // MARK: - Subviews

    private var unsavedBadge: some View {
        Image(systemName: "pencil")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(.black)
            .padding(4)
            .background(.white, in: Circle())
            .help("Unsaved changes")
    }

    private var checkboxOverlay: some View {
        Button { appState.toggleSelection(of: photo) } label: {
            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(isSelected ? Color.appAmber : .white)
                .shadow(color: .black.opacity(0.5), radius: 2)
        }
        .buttonStyle(.plain)
        .padding(6)
    }

    @ViewBuilder
    private var enrichmentBadge: some View {
        if photo.isEnriched {
            Image(systemName: "sparkles")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.onAmber)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(Color.appAmber, in: Capsule())
        } else if photo.hasPartialMeta {
            Image(systemName: "sparkles")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(Color.appAmber)
                .padding(.horizontal, 5)
                .padding(.vertical, 3)
                .background(.black.opacity(0.65), in: Capsule())
        }
    }

    private func ratingBadge(rating: Int) -> some View {
        HStack(spacing: 1) {
            ForEach(1...5, id: \.self) { star in
                Image(systemName: star <= rating ? "star.fill" : "star")
                    .font(.system(size: 7))
                    .foregroundStyle(star <= rating ? .yellow : .white.opacity(0.4))
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 3)
        .background(.ultraThinMaterial, in: Capsule())
    }
}

// MARK: - ThumbnailView

struct ThumbnailView: View {
    @Environment(AppState.self) private var appState
    let url: URL
    let size: CGFloat
    var contentMode: ContentMode = .fit

    @State private var image: NSImage? = nil
    @State private var isLoading = true

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else if isLoading {
                Rectangle()
                    .fill(.fill.tertiary)
                    .frame(minHeight: 120)
                    .overlay { ProgressView().scaleEffect(0.6) }
            } else {
                Rectangle()
                    .fill(.fill.secondary)
                    .frame(minHeight: 120)
                    .overlay { Image(systemName: "photo").foregroundStyle(.quaternary) }
            }
        }
        .task(id: LoadID(url: url, revision: appState.imageRevisions[url] ?? 0)) {
            isLoading = true
            let loaded = await ThumbnailService.shared.thumbnail(for: url, size: size)
            guard !Task.isCancelled else { return }
            image = loaded
            isLoading = false
        }
    }

    private struct LoadID: Equatable {
        let url: URL
        let revision: Int
    }
}
