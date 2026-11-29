#!/usr/bin/env python3
"""Execute real Profile/capture/routing code with isolated screen and AI transports.

No user screen, credentials, microphone or network is used. Not native UI acceptance.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
settings = (root / 'Sources/Verba/Settings.swift').read_text()
profile = settings[settings.index('struct Profile:'):settings.index('/// A reusable tone/')]
defaults = settings[settings.index('extension Profile {'):settings.index('enum FeatureFlags {')]
merge = settings[settings.index('                    var u = D '):settings.index('                    mergedBuiltins.append(u)')]
pipeline = (root / 'Sources/Verba/Pipeline.swift').read_text()
pipeline_result = pipeline[pipeline.index('struct PipelineResult {'):pipeline.index('/// record →')]
pipeline_run = pipeline[pipeline.index('    static func run(audioURL:'):pipeline.index('    // MARK: - Agentic actions (Context mode, Labs)')]
generator = (root / 'Sources/Verba/ModeGenerator.swift').read_text()
explain = generator[generator.index('    static func explain('):generator.index('    /// Extract the JSON object')]
pipeline_fixture = r'''
enum Engine: String { case openAI, whisper, parakeet; var isLocal: Bool { false } }
final class Settings {
    static let shared = Settings()
    var engine = Engine.openAI, transcriptionLanguage: String? = nil
    var voiceCommands = false, repromptEnabled = true, agenticActions = true, languageGuard = false
    var claudeModel = "fixture"
    func profile(forBundleID: String?) -> Profile { .polish }
    func isActionEnabled(_ kind: String) -> Bool { true }
}
protocol Transcriber { func transcribe(fileURL: URL, language: String?, hint: String) async throws -> String }
struct OpenAITranscriber: Transcriber {
    static var text = "source fixture"
    func transcribe(fileURL: URL, language: String?, hint: String) async throws -> String { Self.text }
}
enum LocalTranscriber { static let shared = OpenAITranscriber() }
enum ParakeetTranscriber { static let shared = OpenAITranscriber() }
struct PipelineTiming { func mark(_ name: String, detail: String = "") {} }
struct VerbaAction { var kind = "fixture" }
enum RewriteContext { static func prompt(for p: Profile, bundleID: String?) -> String { p.effectiveSystemPrompt } }
final class DictionaryStore {
    static let shared = DictionaryStore()
    func hint() -> String { "" }; func apply(to value: String) -> String { value }
    func addUserTerm(_ value: String) -> Bool { true }
}
enum VoiceCommands { static func apply(_ value: String) -> String { value } }
final class SnippetsStore { static let shared = SnippetsStore(); func apply(to value: String) -> String { value } }
final class TransformsStore {
    static let shared = TransformsStore(); static var selected: String?
    func match(transcript: String) -> String? { Self.selected }
    static func isAddToDictionary(_ value: String) -> Bool { value == "dictionary" }
    static func selectionSystemPrompt(for value: String) -> String { "TRANSFORM FIXTURE" }
}
struct ActionExecutor { func availableShortcuts() -> [String] { [] } }
final class ComposioStore { static let shared = ComposioStore(); var connectedTools: [String] = [] }
enum Quips { static func current() -> String { "Working" } }
'''
pipeline_helpers = r'''
    static func engineLabel(_ s: Settings) -> String { "fixture" }
    static func commandNeedsScreen(_ text: String) -> Bool { text.contains("screen") }
    static func agenticActionsAddendum(shortcuts: [String], actionFirst: Bool, connectedTools: [String]) -> String { "AGENTIC FIXTURE" }
    static func parseAgenticAction(_ text: String) -> VerbaAction? { nil }
    static func extractAgenticText(_ text: String) -> String { text }
    static func stripLeadingPreamble(_ text: String) -> String { text }
    static func isMixedLanguage(_ text: String) -> Bool { false }
    static func normalizeLanguage(_ text: String, model: String) async throws -> String { text }
'''
code = r'''
import Foundation
let kCtrlOpt: UInt32 = 0
enum RepromptError: Error { case unavailable(String), empty(String) }
enum ScreenCapture {
    static var allowed = true
    static var requests = 0
    static var settingsOpened = 0
    static var captures: [String?] = []
    static var png: Data? = Data([1, 2, 3])
    static func hasPermission() -> Bool { allowed }
    static func requestPermission() { requests += 1 }
    static func openPrivacySettings() { settingsOpened += 1 }
    static func capturePNG(frontmostBundleID: String?) async -> Data? {
        captures.append(frontmostBundleID); return png
    }
}
struct Reprompter {
    var model: String
    static var backendSupportsVision = true
    static var calls: [(String, String, Data?)] = []
    static var pending: CheckedContinuation<String, Never>?
    static var delayed = false
    func reprompt(transcript: String, systemPrompt: String) async throws -> String {
        Self.calls.append((transcript, systemPrompt, nil)); return "TEXT"
    }
    func repromptVision(transcript: String, systemPrompt: String, imagePNG: Data) async throws -> String {
        Self.calls.append((transcript, systemPrompt, imagePNG))
        if Self.delayed { return await withCheckedContinuation { Self.pending = $0 } }
        return "IMAGE"
    }
}
''' + settings[settings.index('private let faithfulCore'):settings.index('let markdownFormattingAddendum')] + profile + defaults + pipeline_fixture + pipeline_result + 'enum Pipeline {\n' + pipeline_run + pipeline_helpers + '\n}\nenum ModeGenerator {\n' + explain + '\n}\n' + '''
func migrate(_ D: Profile, _ S: Profile) -> Profile {
''' + merge + '''
    return u
}
''' + (root / 'Sources/Verba/ModeScreenCapture.swift').read_text() + r'''
@main struct ModeCaptureTests {
    static var count = 0
    static func check(_ result: Bool, _ label: String) {
        guard result else { fatalError("FAIL: \(label)") }; count += 1; print("PASS \(label)")
    }
    static func main() async throws {
        let fixtureName = "verba-mode-capture-" + UUID().uuidString
        let disk = UserDefaults(suiteName: fixtureName)!
        defer { disk.removePersistentDomain(forName: fixtureName) }
        var modes = Profile.defaults + [Profile(name: "Custom fixture", systemPrompt: "Keep the user's instructions")]
        check(modes.filter(\.vision).map(\.name) == ["Context"], "only Context starts with capture enabled")
        for i in modes.indices {
            let originalPrompt = modes[i].effectiveSystemPrompt
            let wasContext = modes[i].name == "Context"
            modes[i].setScreenCapture(true)
            if modes[i].raw {
                check(!modes[i].vision, "Raw stays free of screenshot/AI work")
                continue
            }
            check(modes[i].vision && modes[i].effectiveSystemPrompt == originalPrompt, "capture preserves \(modes[i].name) instructions")
            check(modes[i].allowsContextActions == wasContext, "observation does not enable actions in \(modes[i].name)")
            disk.set(try JSONEncoder().encode(modes[i]), forKey: "mode")
            var reloaded = try JSONDecoder().decode(Profile.self, from: disk.data(forKey: "mode")!)
            check(reloaded.vision && reloaded.contextActions == modes[i].contextActions, "\(modes[i].name) persists enabled")
            reloaded.setScreenCapture(false)
            disk.set(try JSONEncoder().encode(reloaded), forKey: "mode")
            reloaded = try JSONDecoder().decode(Profile.self, from: disk.data(forKey: "mode")!)
            check(!reloaded.vision && !reloaded.allowsContextActions, "\(modes[i].name) persists disabled")
            let merged = migrate(modes[i], reloaded)
            check(!merged.vision && merged.contextActions == reloaded.contextActions, "prompt migration preserves \(modes[i].name) capture choice")
        }
        var legacy = try JSONSerialization.jsonObject(with: JSONEncoder().encode(Profile.context)) as! [String: Any]
        legacy.removeValue(forKey: "contextActions")
        let context = try JSONDecoder().decode(Profile.self, from: JSONSerialization.data(withJSONObject: legacy))
        check(context.vision && context.allowsContextActions, "legacy Context keeps capture and its existing Labs capability")
        var syncedCustom = Profile(name: "Imported mode", systemPrompt: "Rewrite", vision: true)
        check(!syncedCustom.allowsContextActions, "custom mode cloud vision flag does not authorize actions")
        syncedCustom.setScreenCapture(false); syncedCustom.setScreenCapture(true)
        check(!syncedCustom.allowsContextActions, "custom mode stays observational after toggling")

        Reprompter.backendSupportsVision = false; ScreenCapture.allowed = false
        let off = try await ModeScreenCapture.capture(enabled: false, frontmostBundleID: "fixture.editor")
        check(off == nil && ScreenCapture.captures.isEmpty && ScreenCapture.requests == 0, "off never captures or requests permission")
        do { _ = try await ModeScreenCapture.capture(enabled: true, frontmostBundleID: "fixture.editor"); fatalError("unsupported AI accepted") }
        catch { check(ScreenCapture.captures.isEmpty && ScreenCapture.requests == 0, "unsupported AI fails before screen access") }
        Reprompter.backendSupportsVision = true
        do { _ = try await ModeScreenCapture.capture(enabled: true, frontmostBundleID: "fixture.editor"); fatalError("missing permission accepted") }
        catch { check(ScreenCapture.captures.isEmpty && ScreenCapture.requests == 1 && ScreenCapture.settingsOpened == 1, "permission denial is explicit and makes no AI call") }
        ScreenCapture.allowed = true; ScreenCapture.png = nil
        do { _ = try await ModeScreenCapture.capture(enabled: true, frontmostBundleID: "fixture.editor"); fatalError("missing window accepted") }
        catch { check(Reprompter.calls.isEmpty, "missing window fails before model call") }
        ScreenCapture.png = Data()
        do { _ = try await ModeScreenCapture.capture(enabled: true, frontmostBundleID: "fixture.editor"); fatalError("empty PNG accepted") }
        catch { check(Reprompter.calls.isEmpty, "empty PNG fails before model call") }
        ScreenCapture.png = Data([1, 2, 3])
        let png = try await ModeScreenCapture.capture(enabled: true, frontmostBundleID: "fixture.editor")
        check(png == ScreenCapture.png && ScreenCapture.captures.last! == "fixture.editor", "retry requests the specified target application")
        for mode in modes where !mode.raw {
            let out = try await ModeScreenCapture.rewrite(transcript: "SELECTED fixture C++ 80%", systemPrompt: mode.effectiveSystemPrompt, model: "fixture", imagePNG: png)
            let call = Reprompter.calls.last!
            check(out == "IMAGE" && call.0 == "SELECTED fixture C++ 80%" && call.1.hasPrefix(mode.effectiveSystemPrompt) && call.2 == png, "\(mode.name) routes actual prompt, source and PNG together")
        }
        let text = try await ModeScreenCapture.rewrite(transcript: "typed source", systemPrompt: context.effectiveSystemPrompt, model: "fixture", imagePNG: nil)
        check(text == "TEXT" && Reprompter.calls.last!.2 == nil && Reprompter.calls.last!.1.contains("No screenshot is attached"), "disabled Context is text-only and cannot claim to see an image")
        Reprompter.delayed = true
        let task = Task { try await ModeScreenCapture.rewrite(transcript: "fixture", systemPrompt: "Keep numbers", model: "fixture", imagePNG: png) }
        while Reprompter.pending == nil { await Task.yield() }
        task.cancel(); Reprompter.pending!.resume(returning: "LATE"); Reprompter.pending = nil
        do { _ = try await task.value; fatalError("late result accepted") }
        catch is CancellationError { check(true, "cancelled image request discards late model result") }

        // The actual Pipeline.run entry, with synthetic transcript transport only. No STT is run.
        Reprompter.delayed = false
        func run(_ p: Profile, selection: String? = nil, editLast: Bool = false, action: Bool = false) async throws -> PipelineResult {
            ScreenCapture.captures = []; Reprompter.calls = []
            return try await Pipeline.run(audioURL: URL(fileURLWithPath: "/fixture/unused.wav"),
                frontmostBundleID: "fixture.editor", forcedProfile: p, selection: selection,
                editLast: editLast, actionMode: action, status: { _ in })
        }
        var polish = Profile.polish; polish.setScreenCapture(true)
        _ = try await run(polish)
        check(Reprompter.calls.count == 1 && Reprompter.calls[0].2 == png && !Reprompter.calls[0].1.contains("AGENTIC FIXTURE"), "Pipeline Polish plus capture keeps writing even when Labs actions are enabled")
        var intent = Profile.intent; intent.setScreenCapture(true)
        _ = try await run(intent, selection: "SELECTED C++ 80%")
        check(Reprompter.calls[0].0.contains("SELECTED C++ 80%") && Reprompter.calls[0].1.contains("SELECTION MODE") && Reprompter.calls[0].2 == png, "Pipeline selection keeps its instruction path and image")
        TransformsStore.selected = "fixture"
        _ = try await run(intent, selection: "SELECTED C++ 80%")
        check(Reprompter.calls[0].0 == "SELECTED C++ 80%" && Reprompter.calls[0].1.hasPrefix("TRANSFORM FIXTURE") && Reprompter.calls[0].2 == png, "Pipeline Transform preserves its own prompt with screen enabled")
        TransformsStore.selected = nil
        var translate = Profile.translate; translate.setScreenCapture(true)
        _ = try await run(translate, selection: "UNRELATED SELECTION")
        check(Reprompter.calls[0].0 == "source fixture" && !Reprompter.calls[0].1.contains("SELECTION MODE") && Reprompter.calls[0].2 == png, "Pipeline Translate translates speech even when text is selected")
        _ = try await run(intent, selection: "previous result", editLast: true)
        check(ScreenCapture.captures.isEmpty && Reprompter.calls[0].2 == nil && Reprompter.calls[0].1.contains("EDIT-LAST MODE"), "Pipeline edit-last uses saved text without a new capture")
        var contextOff = Profile.context; contextOff.setScreenCapture(false)
        _ = try await run(contextOff)
        check(ScreenCapture.captures.isEmpty && Reprompter.calls[0].2 == nil && Reprompter.calls[0].1.contains("No screenshot is attached"), "Pipeline Context off does not capture or plan actions")
        Settings.shared.repromptEnabled = false
        let disabled = try await run(intent)
        check(disabled.notice != nil && ScreenCapture.captures.isEmpty && Reprompter.calls.isEmpty, "Pipeline AI globally off never captures")
        Settings.shared.repromptEnabled = true
        _ = try await run(Profile.flow)
        check(ScreenCapture.captures.isEmpty && Reprompter.calls.isEmpty, "Pipeline Raw remains screenless and makes no AI call")
        _ = try await run(Profile.context)
        check(ScreenCapture.captures.count == 1 && Reprompter.calls[0].1.contains("AGENTIC FIXTURE"), "Pipeline legacy Context Labs still plans with one screenshot")
        let action = try await run(Profile.intent, action: true)
        check(action.screenPNG == nil && ScreenCapture.captures.isEmpty && Reprompter.calls.isEmpty, "Pipeline dedicated JARVIS preserves its separate screenless planning handoff")
        TransformsStore.selected = "dictionary"
        ScreenCapture.allowed = false
        let local = try await run(intent, selection: "Verba")
        check(local.notice != nil && Reprompter.calls.isEmpty && ScreenCapture.captures.isEmpty, "Pipeline local dictionary shortcut requires neither screenshot nor AI")
        _ = try await ModeGenerator.explain(name: "Polish", systemPrompt: polish.systemPrompt, raw: false, vision: true, targetLanguage: nil)
        check(Reprompter.calls.last!.0.contains(String(polish.systemPrompt.prefix(100))) && Reprompter.calls.last!.0.contains("Screen capture is enabled"), "mode explanation includes original purpose and optional capture")
        _ = try await ModeGenerator.explain(name: "Translate", systemPrompt: "translate", raw: false, vision: true, targetLanguage: "French")
        check(Reprompter.calls.last!.0.contains("French") && Reprompter.calls.last!.0.contains("Screen capture is enabled"), "Translate explanation includes target language and capture")
        _ = try await ModeGenerator.explain(name: "Raw", systemPrompt: "", raw: true, vision: true, targetLanguage: nil)
        check(!Reprompter.calls.last!.0.contains("Screen capture is enabled"), "Raw explanation never promises screen input")
        print("\(count) component checks passed; native UI and real screen/model acceptance remain separate.")
    }
}
'''
with tempfile.TemporaryDirectory(prefix='verba-mode-capture-') as tmp:
    source = Path(tmp) / 'ModeCapture.swift'
    source.write_text(code)
    binary = Path(tmp) / 'mode-capture'
    subprocess.run(['swiftc', '-parse-as-library', '-swift-version', '5', str(source), '-o', str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
