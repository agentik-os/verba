import SwiftUI

/// JARVIS shares the connected Codex account, but owns its model and speed preferences.
struct ActionModelSettingsView: View {
    @ObservedObject private var settings = Settings.shared
    @State private var status: CodexClient.Status?
    @State private var error: String?
    private var selected: CodexClient.Model? {
        status?.models.first { settings.actionCodexModel.isEmpty ? $0.isDefault : $0.id == settings.actionCodexModel }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker(L("Model"), selection: $settings.actionCodexModel) {
                Text(L("Codex default")).tag("")
                if !settings.actionCodexModel.isEmpty,
                   status?.models.contains(where: { $0.id == settings.actionCodexModel }) != true {
                    Text(settings.actionCodexModel).tag(settings.actionCodexModel)
                }
                ForEach(status?.models ?? []) { Text($0.name).tag($0.id) }
            }.pickerStyle(.menu)
            Picker(L("Reasoning effort"), selection: $settings.actionCodexEffort) {
                Text(L("Codex default")).tag("")
                if !settings.actionCodexEffort.isEmpty,
                   selected?.efforts.contains(settings.actionCodexEffort) != true {
                    Text(settings.actionCodexEffort.capitalized).tag(settings.actionCodexEffort)
                }
                ForEach(selected?.efforts ?? [], id: \.self) { Text($0.capitalized).tag($0) }
            }.pickerStyle(.menu)
            Picker(L("Speed"), selection: $settings.actionCodexFast) {
                Text(L("Standard")).tag(false)
                Text(L("Fast")).tag(true)
            }.pickerStyle(.segmented)
            Text(L("Fast keeps the same model and reasoning effort, with higher Codex credit usage. Availability depends on your account and model."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if let error { Text(error).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
        }
        .task {
            do {
                let value = try await CodexClient.status()
                try Task.checkCancellation()
                status = value
                if value.account == nil { error = L("Connect Codex in Settings ▸ AI rewriting.") }
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
        .onChange(of: settings.actionCodexModel) { _, _ in
            if let selected, !settings.actionCodexEffort.isEmpty,
               !selected.efforts.contains(settings.actionCodexEffort) {
                settings.actionCodexEffort = ""
            }
        }
    }
}
