import SwiftUI

/// Shows what is missing before AI can be used, with the button that fixes it.
struct AISetupView: View {
    @Environment(AppState.self) private var appState

    @State private var isEnteringServer = false
    @State private var newURL = OllamaServer.cloudURL
    @State private var newKey = ""
    @State private var serverError: String?

    private var ollama: OllamaSetup { appState.ollama }
    private var model: String { appState.ollamaModel }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch ollama.status {
            case .unknown, .checking:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Checking Ollama…").foregroundStyle(.secondary)
                }
            case .unreachable where server.isRemote:
                step("exclamationmark.triangle.fill", .orange, "Can't reach \(host)",
                     "Check the server address and your internet connection.")
                Button("Check Again") { check() }
                    .buttonStyle(.borderedProminent)
            case .unreachable:
                step("exclamationmark.triangle.fill", .orange, "Ollama isn't running",
                     "MetaEnricher uses the free Ollama app to run AI on your Mac. Install or open it, then check again.")
                HStack {
                    Link("Open ollama.com", destination: URL(string: "https://ollama.com/download/mac")!)
                        .buttonStyle(.bordered)
                    Button("Check Again") { check() }
                        .buttonStyle(.borderedProminent)
                }
            case .unauthorized:
                step("key.fill", .orange, "The API key wasn't accepted",
                     "\(host) needs a valid API key. Enter it below.")
            case .reachable where ollama.isInstalled(model) && server.isRemote:
                step("checkmark.circle.fill", .green, "AI is ready",
                     "Photos you enrich are sent to \(host) and described by the model \(model).")
            case .reachable where ollama.isInstalled(model):
                step("checkmark.circle.fill", .green, "AI is ready", "Ollama is running with the model \(model).")
            case .reachable where server.isCloud:
                step("sparkles", .appAmber, "Choose an AI model", "The model \(model) isn't available on \(host).")
                installedModels
            case .reachable:
                step("arrow.down.circle.fill", .appAmber, "Download the AI model",
                     "The model \(model) isn't downloaded yet. It takes several gigabytes. You can pick another one in Settings.")
                download
            }

            if ollama.status != .unknown && ollama.status != .checking || isEnteringServer {
                Divider()
                serverChoice
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await ollama.refresh(server) }
    }

    private var server: OllamaServer { appState.ollamaServer }
    private var host: String { server.host ?? server.url }

    // MARK: - Server with an API key

    @ViewBuilder
    private var serverChoice: some View {
        DisclosureGroup("Use a server with an API key", isExpanded: $isEnteringServer) {
            VStack(alignment: .leading, spacing: 10) {
                Text("No need to install Ollama: AI can run in Ollama Cloud or on your own server. Photos you enrich are sent there.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("Server URL", text: $newURL)
                SecureField("API Key", text: $newKey)
                if let serverError {
                    Text(verbatim: serverError).font(.caption).foregroundStyle(.red)
                }
                HStack {
                    Button("Connect") { connect() }
                        .buttonStyle(.borderedProminent)
                        .disabled(newURL.isEmpty || newKey.isEmpty)
                    Link("Get an API key", destination: URL(string: "https://ollama.com/settings/keys")!)
                        .buttonStyle(.bordered)
                }
            }
            .textFieldStyle(.roundedBorder)
            .padding(.top, 8)
        }
        if server.isRemote {
            Button("Use Ollama on This Mac") { use(OllamaServer(url: "http://localhost:11434")) }
        }
    }

    private func connect() {
        use(OllamaServer(url: newURL, apiKey: newKey))
    }

    private func use(_ server: OllamaServer) {
        do {
            try appState.useServer(server)
        } catch {
            serverError = error.localizedDescription
            return
        }
        serverError = nil
        Task {
            await ollama.refresh(server)
            guard ollama.status == .reachable, server == appState.ollamaServer else { return }
            newKey = ""
            isEnteringServer = false
            if !ollama.isInstalled(model) {
                let suggested = server.isCloud ? OllamaServer.cloudModel : "qwen3-vl:8b"
                if ollama.isInstalled(suggested) { appState.useModel(suggested) }
            }
        }
    }

    // MARK: - Local models

    @ViewBuilder
    private var download: some View {
        let pull = ollama.pulls[model]
        if let pull, pull.isRunning {
            PullProgressView(progress: pull.progress)
        } else {
            if let error = pull?.error {
                Text(verbatim: error).font(.caption).foregroundStyle(.red)
            }
            Button("Download Model") {
                Task { await appState.downloadModel(model, server: server) }
            }
            .buttonStyle(.borderedProminent)

            if !ollama.visionModels.isEmpty {
                Text("Or use a model you already have:")
                    .foregroundStyle(.secondary)
                installedModels
            }
        }
    }

    private var installedModels: some View {
        Menu("Choose a Model") {
            ForEach(ollama.visionModels, id: \.self) { installed in
                Button(installed) { appState.useModel(installed) }
            }
        }
        .fixedSize()
    }

    private func step(_ icon: String, _ color: Color, _ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.title)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func check() {
        Task { await ollama.refresh(server) }
    }
}

struct AISetupSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Set Up AI").font(.title2.weight(.semibold))
            AISetupView()
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}

struct PullProgressView: View {
    let progress: OllamaService.PullProgress

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ProgressView(value: progress.total > 0 ? progress.fraction : nil)
                .progressViewStyle(.linear)
            Text(verbatim: progress.total > 0
                ? "\(progress.completed.formatted(.byteCount(style: .file))) / \(progress.total.formatted(.byteCount(style: .file)))"
                : progress.status)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
