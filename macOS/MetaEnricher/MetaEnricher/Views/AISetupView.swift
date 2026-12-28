import SwiftUI

/// Shows what is missing before AI can be used, with the button that fixes it.
struct AISetupView: View {
    @Environment(AppState.self) private var appState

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
            case .unreachable:
                step("exclamationmark.triangle.fill", .orange, "Ollama isn't running",
                     "MetaEnricher uses the free Ollama app to run AI on your Mac. Install or open it, then check again.")
                HStack {
                    Link("Open ollama.com", destination: URL(string: "https://ollama.com/download/mac")!)
                        .buttonStyle(.bordered)
                    Button("Check Again") { check() }
                        .buttonStyle(.borderedProminent)
                }
            case .reachable where ollama.isInstalled(model):
                step("checkmark.circle.fill", .green, "AI is ready", "Ollama is running with the model \(model).")
            case .reachable:
                step("arrow.down.circle.fill", .appAmber, "Download the AI model",
                     "The model \(model) isn't on this Mac yet. It takes several gigabytes. You can pick another one in Settings.")
                download
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await ollama.refresh(baseURL: appState.ollamaURL) }
    }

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
                Task { await appState.downloadModel(model, baseURL: appState.ollamaURL) }
            }
            .buttonStyle(.borderedProminent)

            if !ollama.visionModels.isEmpty {
                Text("Or use a model you already have:")
                    .foregroundStyle(.secondary)
                ForEach(ollama.visionModels, id: \.self) { installed in
                    Button("Use \(installed)") { appState.useModel(installed) }
                }
            }
        }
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
        Task { await ollama.refresh(baseURL: appState.ollamaURL) }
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
