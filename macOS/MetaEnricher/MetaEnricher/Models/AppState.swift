import SwiftUI
import Foundation

nonisolated enum ViewMode: String, CaseIterable, Sendable {
    case edited = "Edited"
    case originals = "Originals"
}

nonisolated enum LibrarySchema: String, Sendable {
    case metaEnricher = "metaEnricher"
    case custom       = "custom"
}

@Observable
@MainActor
final class AppState {
    // Onboarding
    var hasCompletedOnboarding: Bool = UserDefaults.standard.bool(forKey: "hasCompletedOnboarding")
    var librarySchema: LibrarySchema = LibrarySchema(rawValue: UserDefaults.standard.string(forKey: "librarySchema") ?? "") ?? .metaEnricher
    var picksFolder: URL? = {
        guard let p = UserDefaults.standard.string(forKey: "picksFolder") else { return nil }
        return URL(filePath: p)
    }()
    var picksFolderName: String = UserDefaults.standard.string(forKey: "picksFolderName") ?? "Edited export"
    /// The custom name stays in settings after switching back to the built-in schema.
    var effectivePicksFolderName: String { librarySchema == .custom ? picksFolderName : "Edited export" }

    /// A custom library without a picks folder: photos with a rating are the picks.
    var picksAreRatedPhotos: Bool { librarySchema == .custom && picksFolderName.isEmpty }

    // Settings
    var cameraRoot: URL? {
        didSet {
            if let url = cameraRoot {
                Self.saveBookmark(for: url, key: "cameraRootBookmark")
            }
            Task { await loadSessions() }
        }
    }
    var aiProvider = AppState.initialProvider(
        stored: UserDefaults.standard.string(forKey: "aiProvider"),
        isSetUp: UserDefaults.standard.bool(forKey: "hasCompletedOnboarding"),
        apple: AppleModelService.status
    )
    private(set) var ollamaServer = OllamaServer(
        url: UserDefaults.standard.string(forKey: "ollamaURL") ?? "http://localhost:11434"
    )
    var ollamaModel: String = UserDefaults.standard.string(forKey: "ollamaModel")
        // Users who set the app up before the default changed keep the model they have
        ?? (UserDefaults.standard.bool(forKey: "hasCompletedOnboarding") ? "qwen2.5vl" : "qwen3-vl:8b")
    var defaultCreator: String = UserDefaults.standard.string(forKey: "defaultCreator") ?? ""
    var defaultCopyright: String = UserDefaults.standard.string(forKey: "defaultCopyright") ?? ""

    // Sessions
    var sessions: [PhotoSession] = []
    var selectedSession: PhotoSession?

    // Photos
    var photos: [Photo] = []
    var selectedPhoto: Photo?
    var selectedPhotoIDs: Set<String> = []
    private(set) var viewMode: ViewMode = .edited
    private var isShowingOriginalsAutomatically = false
    var isLoadingPhotos = false
    private var photoLoad: Task<[Photo], Never>?

    // Unsaved inspector edits, by photo id. `unsavedIDs` changes less often than the drafts.
    var drafts: [String: PhotoDraft] = [:]
    var unsavedIDs: Set<String> = []
    @ObservationIgnored var saves: [String: Task<Void, Error>] = [:]

    /// Bumped when file contents change, so views that read files directly reload.
    private(set) var metadataRevision = 0
    private(set) var imageRevisions: [URL: Int] = [:]

    // UI state
    var showSettings = false
    var showImport = false
    var showAISetup = false
    var showFullscreen = false
    var fullscreenPhoto: Photo?

    // Enrichment
    let ollama = OllamaSetup()
    var pendingSend: PendingSend?
    var enrichingIDs: Set<String> = []
    var bulkEnrichment: BulkEnrichment?
    var bulkEnrichmentReport: BulkEnrichment?
    var bulkEnrichmentTask: Task<Void, Never>?

    // Session notes (context for AI enrichment)
    var sessionNotes: String = "" {
        didSet {
            guard let id = selectedSession?.id else { return }
            UserDefaults.standard.set(sessionNotes, forKey: "sessionNotes_\(id)")
        }
    }

    /// Tests pass false: they run in the app's own container and must not touch the user's library.
    init(restoresLibrary: Bool = true) {
        guard restoresLibrary else { return }
        ollamaServer = OllamaServer(url: ollamaServer.url, apiKey: APIKeyStore.key(for: ollamaServer.url))
        cameraRoot = Self.restoreBookmark(key: "cameraRootBookmark")
        Task { await loadSessions() }
    }

    // MARK: - Security-Scoped Bookmarks

    static func saveBookmark(for url: URL, key: String) {
        do {
            let bookmark = try url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            UserDefaults.standard.set(bookmark, forKey: key)
        } catch {
            NSLog("[AppState] Failed to save bookmark for %@: %@", key, error.localizedDescription)
        }
    }

    static func restoreBookmark(key: String) -> URL? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        var isStale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: .withSecurityScope,
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) else { return nil }
        guard url.startAccessingSecurityScopedResource() else {
            NSLog("[AppState] Failed to start accessing security-scoped resource for %@", key)
            return nil
        }
        if isStale {
            NSLog("[AppState] Bookmark for %@ was stale, refreshing", key)
            saveBookmark(for: url, key: key)
        }
        return url
    }

    func useServer(_ server: OllamaServer) throws {
        guard server.host != nil else { throw OllamaError.invalidURL }
        guard server.apiKey.isEmpty || server.canSendKey else { throw OllamaError.insecureKey }
        try APIKeyStore.save(server.apiKey, for: server.url)
        ollamaServer = server
        UserDefaults.standard.set(server.url, forKey: "ollamaURL")
    }

    func loadSessions() async {
        guard let root = cameraRoot else { sessions = []; return }
        let found = await PhotoScanner.shared.findSessions(
            in: root,
            schema: librarySchema,
            picksFolderName: picksFolderName
        )
        guard root == cameraRoot else { return }  // the library was switched meanwhile
        sessions = found

        // Keep the selection on the refreshed value; a session from another library is dropped
        if let selected = selectedSession {
            selectedSession = found.first { $0.id == selected.id }
            if selectedSession == nil { clearPhotos() }
        }
    }

    private func clearPhotos() {
        photoLoad?.cancel()
        photoLoad = nil
        isLoadingPhotos = false
        photos = []
        clearSelection()
    }

    func selectSession(_ session: PhotoSession) async {
        // A session without edited photos would open empty, so show its originals
        if isShowingOriginalsAutomatically { viewMode = .edited }
        isShowingOriginalsAutomatically = !picksAreRatedPhotos
            && viewMode == .edited && session.editedCount == 0 && session.originalsCount > 0
        if isShowingOriginalsAutomatically { viewMode = .originals }
        await loadPhotos(of: session, showsOriginalsIfNoneRated: true)
    }

    func setViewMode(_ mode: ViewMode) async {
        isShowingOriginalsAutomatically = false
        viewMode = mode
        if let session = selectedSession { await loadPhotos(of: session) }
    }

    private func loadPhotos(of session: PhotoSession, showsOriginalsIfNoneRated: Bool = false) async {
        clearPhotos()
        selectedSession = session
        sessionNotes = UserDefaults.standard.string(forKey: "sessionNotes_\(session.id)") ?? ""
        isLoadingPhotos = true

        let load = Task { [viewMode, librarySchema, picksFolderName] in
            await PhotoScanner.shared.loadPhotos(
                in: session,
                mode: viewMode,
                schema: librarySchema,
                picksFolderName: picksFolderName
            )
        }
        photoLoad = load
        let loaded = await load.value
        guard photoLoad == load else { return }  // another session was selected meanwhile
        if picksAreRatedPhotos && viewMode == .edited {
            let picks = loaded.filter(\.isRated)
            if picks.isEmpty && showsOriginalsIfNoneRated {
                isShowingOriginalsAutomatically = true
                viewMode = .originals
                photos = loaded
            } else {
                photos = picks
            }
        } else {
            photos = loaded
        }
        isLoadingPhotos = false
        loaded.forEach(rebaseDraft)
    }

    func pickCameraRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Select your photo library root folder")
        panel.prompt = String(localized: "Select")
        if panel.runModal() == .OK {
            cameraRoot = panel.url
        }
    }

    func updatePhoto(_ updated: Photo) {
        if let idx = photos.firstIndex(where: { $0.id == updated.id }) {
            photos[idx] = updated
        }
        if selectedPhoto?.id == updated.id {
            selectedPhoto = updated
        }
        if picksAreRatedPhotos && viewMode == .edited && !updated.isRated {
            deselect(updated)
            photos.removeAll { $0.id == updated.id }
        }
        rebaseDraft(onto: updated)
        metadataRevision += 1
    }

    func imageDidChange(at url: URL) {
        imageRevisions[url, default: 0] += 1
    }
}
