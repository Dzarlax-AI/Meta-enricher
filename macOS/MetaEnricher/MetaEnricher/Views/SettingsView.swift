import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var cameraRootPath   = ""
    @State private var aiProvider       = AIProvider.ollama
    @State private var ollamaURL        = ""
    @State private var apiKey           = ""
    @State private var ollamaModel      = ""
    @State private var saveError: String?
    @State private var defaultCreator   = ""
    @State private var defaultCopyright = ""
    @State private var checkedServer: OllamaServer?
    @State private var isOllamaSetupExpanded = false

    private var ollama: OllamaSetup { appState.ollama }
    private var server: OllamaServer { OllamaServer(url: ollamaURL, apiKey: apiKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Title bar
            HStack {
                Text("Settings")
                    .font(.title2)
                    .fontWeight(.semibold)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding([.horizontal, .top], 20)
            .padding(.bottom, 16)

            Divider()

            // Content
            Form {
                Section("Photo Library") {
                    LabeledContent("Camera Root") {
                        HStack {
                            Text(cameraRootPath.isEmpty ? String(localized: "Not chosen") : cameraRootPath)
                                .foregroundStyle(cameraRootPath.isEmpty ? .secondary : .primary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)

                            Button("Browse…") { browseCameraRoot() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                    }
                }

                if AppleModelService.status != .unsupported {
                    Section("AI") {
                        AIProviderPicker(selection: $aiProvider)
                        if aiProvider == .apple { AppleModelStatusView() }
                    }
                }

                if aiProvider == .ollama {
                    ollamaSections
                }

                Section {
                    LabeledContent("Creator") {
                        field("Photographer name", text: $defaultCreator)
                    }
                    LabeledContent("Copyright") {
                        field("© Your Name", text: $defaultCopyright)
                    }
                } header: {
                    Text("Metadata Defaults")
                } footer: {
                    Text("Creator and Copyright will be pre-filled for every photo. You can still override them individually in the photo inspector.")
                        .foregroundStyle(.secondary)
                }

                Section("Place Names") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("When AI describes a photo with GPS data, its coordinates are sent to OpenStreetMap to find the city and country.")
                            .foregroundStyle(.secondary)
                        Link("© OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                    }
                    .font(.caption)
                }

                Section("Advanced") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Thumbnail Cache")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("Clears cached previews (~400 MB max)")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer()
                        Button("Clear Cache") {
                            Task { await ThumbnailService.shared.purgeAll() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Button("Reset Onboarding") {
                        appState.hasCompletedOnboarding = false
                        UserDefaults.standard.set(false, forKey: "hasCompletedOnboarding")
                        dismiss()
                    }
                    .foregroundStyle(.secondary)
                    .font(.caption)
                }
            }
            .formStyle(.grouped)
            .padding(.horizontal, 4)

            Divider()

            // Footer buttons
            HStack {
                if aiProvider == .ollama {
                    Button("Test Connection") {
                        refresh()
                    }
                    .buttonStyle(.bordered)
                }

                Spacer()

                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])

                Button("Save") { save() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: [])
            }
            .padding(20)
        }
        .frame(width: 480)
        .onAppear {
            populateFields()
            refresh()
        }
        .onChange(of: appState.ollamaModel) { _, model in ollamaModel = model }
        .onChange(of: ollamaURL) { old, new in
            // A key belongs to one server and must not follow the address to another
            guard OllamaServer(url: old).identifier != OllamaServer(url: new).identifier else { return }
            apiKey = APIKeyStore.key(for: new)
        }
        .onDisappear {
            // Another address was tested but not saved
            guard let checked = appState.ollama.server, checked != appState.ollamaServer else { return }
            Task { await appState.ollama.refresh(appState.ollamaServer) }
        }
        .alert("Save Error", isPresented: Binding(get: { saveError != nil }, set: { if !$0 { saveError = nil } }), presenting: saveError) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text(verbatim: $0) }
    }

    // MARK: - Ollama

    @ViewBuilder
    private var ollamaSections: some View {
        Section("Ollama AI") {
            LabeledContent("Server URL") {
                HStack {
                    field("http://localhost:11434", text: $ollamaURL)

                    // Reachability indicator
                    if let reachable {
                        Image(systemName: reachable ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .foregroundStyle(reachable ? .green : .red)
                            .accessibilityLabel(reachable ? "Connected" : "Not connected")
                            .help(reachable ? "Connected" : "Not connected")
                    }
                }
            }

            LabeledContent("API Key") {
                SecureField("", text: $apiKey, prompt: Text("Optional"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
            }

            if let warning = serverWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if let host = server.photoServer(model: ollamaModel)?.host {
                Label("Photos you enrich are sent to \(host).", systemImage: "arrow.up.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("For Ollama Cloud, enter \(OllamaServer.cloudURL) as the server and your API key.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            LabeledContent("Model") {
                HStack {
                    field("Model name", text: $ollamaModel)

                    Picker("", selection: $ollamaModel) {
                        if !ollama.models.contains(ollamaModel) && !ollamaModel.isEmpty {
                            Text(ollamaModel).tag(ollamaModel)
                        }
                        ForEach(ollama.models, id: \.self) { model in
                            Text(model).tag(model)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 44)

                    Button {
                        refresh()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Refresh models list")
                    .accessibilityLabel("Refresh models list")
                }
            }

            DisclosureGroup(isExpanded: $isOllamaSetupExpanded) {
                VStack(alignment: .leading, spacing: 12) {
                    SetupStep(number: "1", title: "Download & install Ollama", detail: "Go to ollama.com and download the macOS app. Open it — it runs in the menu bar.") {
                        Button("Open ollama.com") {
                            NSWorkspace.shared.open(URL(string: "https://ollama.com/download/mac")!)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    SetupStep(number: "2", title: "Make sure Ollama is running", detail: "You should see the llama icon in your menu bar. If not — launch Ollama from Applications.") {
                        EmptyView()
                    }
                    SetupStep(number: "3", title: "Download a model below", detail: "Use the \"Pull\" buttons in the Recommended Models section. qwen3-vl:8b is a good starting point (~6 GB).") {
                        EmptyView()
                    }
                    SetupStep(number: "4", title: "That's it!", detail: "The server URL stays at http://localhost:11434 by default. Click \"Use\" next to any downloaded model.") {
                        EmptyView()
                    }
                }
                .padding(.vertical, 8)
            } label: {
                Text("How to set up Ollama")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { isOllamaSetupExpanded.toggle() }
            }
        }

        if !server.isCloud {
            Section("Recommended Models") {
                ForEach(recommendedModels, id: \.name) { model in
                    ModelRowView(
                        model: model,
                        installed: ollama.isInstalled(model.name),
                        isSelected: ollamaModel == model.name,
                        pull: ollama.pull(of: model.name, on: server),
                        onPull: { download(model.name) },
                        onSelect: { ollamaModel = model.name }
                    )
                }
            }
        }
    }

    // MARK: - Actions

    private func populateFields() {
        cameraRootPath   = appState.cameraRoot?.path ?? ""
        aiProvider       = appState.aiProvider
        ollamaURL        = appState.ollamaServer.url
        apiKey           = appState.ollamaServer.apiKey
        ollamaModel      = appState.ollamaModel
        defaultCreator   = appState.defaultCreator
        defaultCopyright = appState.defaultCopyright
    }

    private func browseCameraRoot() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories  = true
        panel.canChooseFiles        = false
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "Select your photo library root folder")
        panel.prompt  = String(localized: "Select")
        if panel.runModal() == .OK, let url = panel.url {
            cameraRootPath = url.path
        }
    }

    private func save() {
        do {
            if server != appState.ollamaServer { try appState.useServer(server) }
        } catch {
            saveError = error.localizedDescription
            return
        }
        if !cameraRootPath.isEmpty {
            appState.cameraRoot = URL(filePath: cameraRootPath)
        }
        appState.useProvider(aiProvider)
        appState.ollamaModel      = ollamaModel
        appState.defaultCreator   = defaultCreator
        appState.defaultCopyright = defaultCopyright

        UserDefaults.standard.set(ollamaModel,      forKey: "ollamaModel")
        UserDefaults.standard.set(defaultCreator,   forKey: "defaultCreator")
        UserDefaults.standard.set(defaultCopyright, forKey: "defaultCopyright")

        dismiss()
    }

    /// Known only for the address that was checked last.
    private var reachable: Bool? {
        guard server == checkedServer else { return nil }
        switch ollama.status {
        case .reachable: return true
        case .unreachable, .unauthorized: return false
        case .unknown, .checking: return nil
        }
    }

    private var serverWarning: LocalizedStringKey? {
        if !server.apiKey.isEmpty && !server.canSendKey {
            return "The API key is only sent over a secure connection. Use an address that starts with https://."
        }
        if server == checkedServer && ollama.status == .unauthorized {
            return server.apiKey.isEmpty ? "This server needs an API key" : "The API key wasn't accepted"
        }
        return nil
    }

    private func download(_ model: String) {
        let target = server
        Task {
            // Only the form changes until Save
            await ollama.pull(model, server: target)
            if target == server, ollama.shouldSwitch(from: ollamaModel, to: model, on: target) { ollamaModel = model }
        }
    }

    private func refresh() {
        checkedServer = server
        Task { await ollama.refresh(server) }
    }

    /// In a form, a text field shows its title next to itself, so pass it as a prompt instead.
    private func field(_ prompt: LocalizedStringKey, text: Binding<String>) -> some View {
        TextField("", text: text, prompt: Text(prompt))
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
    }

    private let recommendedModels: [RecommendedModel] = [
        RecommendedModel(name: "qwen3-vl:8b",        size: "~6 GB",  description: "⭐ Recommended — fast, great quality"),
        RecommendedModel(name: "qwen3-vl:32b",       size: "~20 GB", description: "High quality, needs 24+ GB RAM"),
        RecommendedModel(name: "gemma4:cloud",        size: "Cloud",  description: "Runs in Ollama Cloud — no download needed", isCloud: true),
        RecommendedModel(name: "llama3.2-vision:11b",size: "~8 GB",  description: "Meta's latest vision model"),
        RecommendedModel(name: "moondream",           size: "~1.7 GB",description: "Tiny & fast, lower quality"),
    ]
}

struct RecommendedModel {
    let name: String
    let size: String
    let description: LocalizedStringKey
    var isCloud: Bool = false
}

private struct ModelRowView: View {
    let model: RecommendedModel
    let installed: Bool
    let isSelected: Bool
    let pull: OllamaSetup.Pull?
    let onPull: () -> Void
    let onSelect: () -> Void

    private var isPulling: Bool { pull?.isRunning == true }

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(model.name)
                        .font(.callout.weight(.medium))
                    Text(model.size)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(.fill.tertiary, in: Capsule())
                }
                Text(model.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let pull, pull.isRunning {
                    PullProgressView(progress: pull.progress)
                        .padding(.top, 2)
                }

                if let err = pull?.error {
                    Text(err)
                        .font(.caption2)
                        .foregroundStyle(.red)
                }
            }

            Spacer()

            if isSelected && (installed || model.isCloud) {
                Label("In use", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
            } else if model.isCloud {
                Button("Use") { onSelect() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                Image(systemName: "cloud.fill")
                    .foregroundStyle(.secondary)
                    .font(.callout)
            } else if installed && !isPulling {
                Button("Use") { onSelect() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Select this model. First enrichment may be slow while Ollama loads it into memory.")
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            } else if !isPulling {
                Button("Pull") { onPull() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            } else {
                ProgressView()
                    .scaleEffect(0.7)
                    .frame(width: 20)
            }
        }
        .padding(.vertical, 2)
    }

}

// MARK: - Setup helpers

private struct SetupStep<Content: View>: View {
    let number: String
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.onAmber)
                .frame(width: 18, height: 18)
                .background(Color.appAmber, in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption.weight(.semibold))
                Text(detail).font(.caption).foregroundStyle(.secondary)
                content()
            }
        }
    }
}
