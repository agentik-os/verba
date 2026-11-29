import SwiftUI
import AppKit

/// Uses the surrounding Settings card and existing control styles. No credentials are shown,
/// copied or saved by Verba; Codex manages a separate local profile for this app.
struct CodexSettingsView: View {
    @ObservedObject private var settings = Settings.shared
    @State private var status: CodexClient.Status?
    @State private var working = false
    @State private var signingIn = false
    @State private var message: String?
    @State private var sample: String?
    @State private var work: Task<Void, Never>?
    @State private var attempt = UUID()

    private var selectedModel: CodexClient.Model? {
        status?.models.first { settings.codexModel.isEmpty ? $0.isDefault : $0.id == settings.codexModel }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let account = status?.account {
                Label(account.label, systemImage: "checkmark.seal.fill")
                    .font(.caption).foregroundStyle(.green).textSelection(.enabled)
            } else if CodexClient.binaryPath == nil {
                Label(L("Install Codex CLI, then refresh to connect."), systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                Link(L("Install Codex CLI"), destination: URL(string: "https://developers.openai.com/codex/cli")!)
                    .font(.caption)
            } else {
                Text(status?.usesAPIKey == true
                     ? L("Codex is using an API key. Sign in with ChatGPT to use your plan.")
                     : L("Connect your ChatGPT account to use Codex in Verba."))
                    .font(.caption).foregroundStyle(.secondary)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { connectionButtons }
                VStack(alignment: .leading, spacing: 8) { connectionButtons }
            }

            if status?.account != nil {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("Model")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Picker(L("Codex model"), selection: $settings.codexModel) {
                        Text(L("Codex default")).tag("")
                        if !settings.codexModel.isEmpty, status?.models.contains(where: { $0.id == settings.codexModel }) != true {
                            Text(settings.codexModel + " (" + L("unavailable") + ")").tag(settings.codexModel)
                        }
                        ForEach(status?.models ?? []) { model in Text(model.name).tag(model.id) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(working)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("Reasoning effort")).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Picker(L("Reasoning effort"), selection: $settings.codexReasoningEffort) {
                        Text(L("Codex default")).tag("")
                        if !settings.codexReasoningEffort.isEmpty,
                           selectedModel?.efforts.contains(settings.codexReasoningEffort) != true {
                            Text(settings.codexReasoningEffort + " (" + L("unavailable") + ")").tag(settings.codexReasoningEffort)
                        }
                        ForEach(selectedModel?.efforts ?? [], id: \.self) { effort in Text(effort.capitalized).tag(effort) }
                    }
                    .labelsHidden().pickerStyle(.menu).frame(maxWidth: .infinity, alignment: .leading)
                    .disabled(working)
                    Text(L("Lower effort is usually faster for dictation. Higher effort gives action planning more time."))
                        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Button(L("Test rewrite")) {
                    run {
                        sample = nil
                        let answer = try await CodexClient.complete(
                            system: "Correct spelling, punctuation and grammar. Return only the corrected text, in its original language.",
                            user: L("hello this is a test of rewriting with codex"),
                            model: settings.codexModel, effort: settings.codexReasoningEffort, timeout: 60)
                        try Task.checkCancellation()
                        sample = answer
                    }
                }
                .disabled(working)
            }

            if signingIn { Text(L("Finish signing in in your browser.")).font(.caption).foregroundStyle(.secondary) }
            if let message {
                Text(message).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if let sample {
                Text(sample).font(.callout).textSelection(.enabled)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.softFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            Text(L("Connects ChatGPT separately for Verba, without changing your other Codex clients. Usage counts toward your account's Codex limits. Transcription keeps its own engine."))
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { refresh() }
        .onDisappear { cancel() }
        .onChange(of: settings.codexModel) { _, _ in
            sample = nil
            // A synced preference can arrive before the catalog. Preserve it until this
            // account's model is known rather than clearing an effort while refresh is pending.
            if let selectedModel, !settings.codexReasoningEffort.isEmpty,
               !selectedModel.efforts.contains(settings.codexReasoningEffort) {
                settings.codexReasoningEffort = ""
            }
        }
    }

    @ViewBuilder private var connectionButtons: some View {
        if working {
            ProgressView().controlSize(.small)
            Button(L("Cancel")) { cancel() }
        } else {
            Button(L("Refresh")) { refresh() }
            Button(L("Sign in with ChatGPT")) {
                run {
                    signingIn = true
                    try await CodexClient.login { url in
                        await MainActor.run { _ = NSWorkspace.shared.open(url) }
                    }
                    let refreshed = try await CodexClient.status()
                    try Task.checkCancellation()
                    status = refreshed
                }
            }.disabled(CodexClient.binaryPath == nil)
            if status?.account != nil {
                Button(L("Disconnect Codex from Verba")) {
                    run {
                        try await CodexClient.logout()
                        let refreshed = try await CodexClient.status()
                        try Task.checkCancellation()
                        status = refreshed
                        sample = nil
                    }
                }
            }
        }
    }

    private func refresh() {
        run {
            status = nil
            let refreshed = try await CodexClient.status()
            try Task.checkCancellation()
            status = refreshed
        }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        cancel()
        let id = UUID(); attempt = id
        working = true; message = nil
        work = Task { @MainActor in
            do { try await operation() }
            catch is CancellationError { /* explicit cancellation preserves the previous result */ }
            catch { if attempt == id { message = error.localizedDescription } }
            if attempt == id { working = false; signingIn = false; work = nil }
        }
    }

    private func cancel() {
        attempt = UUID()
        work?.cancel(); work = nil
        working = false; signingIn = false
    }
}
