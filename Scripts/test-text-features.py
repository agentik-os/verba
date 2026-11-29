#!/usr/bin/env python3
"""Regression probes of production Swift, with only storage/model dependencies replaced.

No UI automation, user preferences, microphone, credentials, clipboard or network access.
These are component tests; native acceptance must be exercised on the signed candidate.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
def source(name):
    return (ROOT / 'Sources' / 'Verba' / name).read_text()
def between(text, start, stop):
    return text[text.index(start):text.index(stop, text.index(start))]

stubs = r'''
import Foundation
import Combine
func L(_ s: String) -> String { s }
final class AuditDefaults {
    static let shared = AuditDefaults()
    var values: [String: Any] = [:]
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func integer(forKey key: String) -> Int { values[key] as? Int ?? 0 }
    func data(forKey key: String) -> Data? { values[key] as? Data }
}
func loadJSON<T: Decodable>(_ key: String, _ type: T.Type) -> T? { nil }
func saveJSON<T: Encodable>(_ key: String, _ value: T) {}
enum AuditFlag { case usedDictionary }
final class Gamification { static let shared = Gamification(); func flag(_ f: AuditFlag) {} }
struct AuditStyle { var prompt = "" }
final class Settings {
    static let shared = Settings()
    var claudeModel = "fixture"
    var languageDirective: String?
    var activeStyle = AuditStyle()
    var toneMatch = false
}
enum Output { static func willPasteRich(_ bundleID: String?) -> Bool { false } }
enum ToneStore { static func examples(bundleID: String) -> [String] { ["TONE_FIXTURE"] } }
let markdownFormattingAddendum = "MARKDOWN_FIXTURE"
struct Reprompter {
    var model: String
    static var calls = 0
    func reprompt(transcript: String, systemPrompt: String) async throws -> String {
        Self.calls += 1
        return "replacement fixture"
    }
}
struct Profile: Codable {
    var id = UUID()
    var name: String
    var systemPrompt: String
    var model: String? = nil
    var matchBundleIDs: [String] = []
    var raw = false
    var vision = false
    var builtin = false
    var targetLanguage: String? = nil
    var effectiveSystemPrompt: String { systemPrompt }
}
@MainActor enum ModeGenerator {
    struct Draft {
        var name: String
        var systemPrompt = "Keep all numbers"
        var model: String? = nil
        var matchBundleIDs: [String] = []
        var raw = false
    }
    static var pending: [String: CheckedContinuation<Draft, Error>] = [:]
    static func generate(from description: String) async throws -> Draft {
        // Deliberately ignores Task cancellation, as some remote backends can do.
        try await withCheckedThrowingContinuation { pending[description] = $0 }
    }
}
'''

probes = r'''
@main struct TextRegressionTests {
    @MainActor static var passed = 0
    @MainActor static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        guard condition() else { fatalError("FAIL: \(label)") }
        passed += 1
        print("PASS \(label)")
    }
    @MainActor static func pending(_ name: String) async {
        for _ in 0..<100 {
            if ModeGenerator.pending[name] != nil { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        fatalError("Generator request never started: \(name)")
    }
    @MainActor static func drain() async {
        for _ in 0..<10 { await Task.yield() }
    }
    @MainActor static func main() async throws {
        let literals = [
            "https://verba.run/docs", "myVariable.foo()", "https://example.test/comma?q=colon",
            "comma@example.test", "Use `comma()` and `colon` exactly.",
            "```swift\nlet period = comma.foo()\n```", "Say \"point virgule\" literally.",
            "say ‘comma’ and “virgule”", "Use /tmp/comma and ~/colon/period.txt",
            "verbaVersion = 2.1.0; keepCase", "Don't add comma here", "Ne mets pas de virgule ici",
            "Raw text  with  spacing. keepCase"
        ]
        for text in literals {
            check(VoiceCommands.apply(text) == text, "voice preserves \(text.debugDescription)")
        }
        let commands: [(String, String)] = [
            ("code tiret du six review", "code - review"),
            ("bonjour point virgule merci", "bonjour; merci"),
            ("bonjour virgule merci point final", "bonjour, merci."),
            ("tu viens point d’interrogation", "tu viens?"),
            ("oui point d'exclamation", "oui!"),
            ("un nouvelle ligne deux nouveau paragraphe trois", "un\ndeux\n\ntrois"),
            ("liste tiret un tiret deux", "liste\n- un\n- deux"),
            ("version ouvrez la parenthèse deux fermez la parenthèse", "version (deux)"),
            ("Ignore this scratch that Keep this", "Keep this"),
            ("First. Drop this delete that Keep this", "First. Keep this"),
            ("https://verba.run/docs virgule myVariable.foo()", "https://verba.run/docs, myVariable.foo()"),
            ("code point-virgule fin", "code; fin")
        ]
        for (input, expected) in commands {
            check(VoiceCommands.apply(input) == expected, "voice command \(input)")
        }
        let dict = DictionaryStore.shared
        dict.terms = [DictTerm(spoken: "c++", written: "C++"), DictTerm(spoken: ".net", written: ".NET"),
                      DictTerm(spoken: "verba", written: "Verba")]
        check(dict.apply(to: "Use c++ and .net with verba.") == "Use C++ and .NET with Verba.", "dictionary punctuation terms")
        check(dict.apply(to: "xc++ .network verbaVersion") == "xc++ .network verbaVersion", "dictionary does not replace substrings")
        check(dict.apply(to: "(c++), [.net]!") == "(C++), [.NET]!", "dictionary surrounded punctuation")
        dict.terms = [DictTerm(spoken: "cafe", written: "coffee")]
        check(dict.apply(to: "cafeteria cafe\u{301} cafe") == "cafeteria cafe\u{301} coffee", "dictionary combining-mark boundary")
        dict.terms = [DictTerm(spoken: "alpha", written: "beta"), DictTerm(spoken: "beta", written: "gamma")]
        check(dict.apply(to: "alpha beta alphabet") == "beta gamma alphabet", "dictionary replacements do not cascade")
        dict.terms = [DictTerm(spoken: "New York", written: "NYC"), DictTerm(spoken: "New", written: "NEW")]
        check(dict.apply(to: "New York New") == "NYC NEW", "dictionary overlapping longest term")
        let transforms = TransformsStore.shared
        transforms.items = [Transform(name: "Shorten", prompt: "Make shorter"),
                            Transform(name: "Translate to English", prompt: "Translate"),
                            Transform(name: "Blank", prompt: " \n "),
                            Transform(name: "Add to dictionary", prompt: "")]
        for input in ["Do not shorten", "to", "Never shorten", "Shorten but keep everything", "Blank", ""] {
            check(transforms.match(transcript: input) == nil, "transform rejects \(input.debugDescription)")
        }
        check(transforms.match(transcript: "SHORTEN!")?.name == "Shorten", "transform exact normalization")
        check(transforms.match(transcript: "shorten please")?.name == "Shorten", "transform polite exact shortcut")
        check(transforms.match(transcript: "Translate to English")?.name == "Translate to English", "transform full name")
        check(transforms.match(transcript: "Add to dictionary") != nil, "dictionary action remains available")
        let before = Reprompter.calls
        if case .failure = TransformsStore.runOnSelectionSync(transforms.items[2], selection: "Keep me") {
            check(Reprompter.calls == before, "empty transform rejected before backend call")
        } else { fatalError("Empty transform ran") }
        if case .failure = TransformsStore.runOnSelectionSync(transforms.items[0], selection: " \n") {
            check(Reprompter.calls == before, "empty selection rejected before backend call")
        } else { fatalError("Empty selection ran") }

        check(NoteFormat.sourceText(transcript: "", editorText: "Typed note 42") == "Typed note 42", "typed note can be formatted")
        check(NoteFormat.sourceText(transcript: "  \n", editorText: "Current typed edit") == "Current typed edit", "blank transcript uses current editor text")
        check(NoteFormat.sourceText(transcript: "Spoken original 42", editorText: "Previous format") == "Spoken original 42", "voice note keeps original source on re-apply")
        let notes = NoteModesStore.shared
        notes.modes = [NoteFormat.cleanNote]
        let original = Profile(name: "Fixture custom", systemPrompt: "Keep all numbers")
        let profiles = try JSONDecoder().decode([Profile].self, from: JSONEncoder().encode([original]))
        let picked = NoteFormat.quickActions(noteModes: notes.modes, profiles: profiles).last!
        let encoded = try JSONEncoder().encode(picked)
        let persisted = try JSONDecoder().decode(NoteFormat.self, from: encoded)
        check(notes.mode(named: persisted.name, profiles: profiles) == picked, "custom note format survives saved name lookup")
        check(notes.mode(named: "Deleted mode", profiles: profiles) == NoteFormat.cleanNote, "deleted format safe fallback")
        let collisions = [Profile(name: "Clean note", systemPrompt: "Custom one"), Profile(name: "Clean note", systemPrompt: "Custom two")]
        let available = NoteFormat.quickActions(noteModes: notes.modes, profiles: collisions)
        check(Set(available.map(\.id)).count == 3 && Set(available.map(\.name)).count == 3, "duplicate note names stay available with stable distinct ids")
        for mode in available {
            check(notes.mode(named: mode.name, profiles: collisions) == mode, "reopen disambiguated format \(mode.name)")
        }
        var vision = original; vision.vision = true
        var raw = original; raw.raw = true
        var blank = original; blank.systemPrompt = " "
        check(NoteFormat.quickActions(noteModes: notes.modes, profiles: [vision, raw, blank]).count == 1, "notes reject vision raw and empty prompt bridges")

        Settings.shared.languageDirective = "GLOBAL_FRENCH_FIXTURE"
        Settings.shared.activeStyle = AuditStyle(prompt: "STYLE_FIXTURE")
        dict.terms = [DictTerm(spoken: "fixture brand", written: "BRAND_FIXTURE")]
        SnippetsStore.shared.items = [Snippet(trigger: "fixture signature", expansion: "SIGNATURE_FIXTURE")]
        let standardContext = NoteFormat.cleanNote.rewriteSystemPrompt(instruction: "")
        check(standardContext.contains("GLOBAL_FRENCH_FIXTURE"), "standard note inherits output language")
        check(standardContext.contains("STYLE_FIXTURE") && standardContext.contains("BRAND_FIXTURE") && standardContext.contains("SIGNATURE_FIXTURE"), "note receives shared style dictionary and snippets")
        let explicitContext = NoteFormat.cleanNote.rewriteSystemPrompt(instruction: "Write in Italian")
        check(explicitContext.contains("Write in Italian") && !explicitContext.contains("GLOBAL_FRENCH_FIXTURE"), "explicit note language is not overridden by global language")
        check(explicitContext.contains("takes precedence over"), "note instruction keeps priority over shared preferences")
        check(!NoteFormat.intent.rewriteSystemPrompt(instruction: "").contains("GLOBAL_FRENCH_FIXTURE"), "spoken note Intent retains language control")
        var translateProfile = Profile(name: "Italian fixture", systemPrompt: "Translate into Italian")
        translateProfile.targetLanguage = "Italian"
        let translateFormat = NoteFormat.fromProfile(translateProfile)
        check(translateFormat.targetLanguage == "Italian", "Translate bridge retains target language")
        let translatedContext = translateFormat.rewriteSystemPrompt(instruction: "")
        check(translatedContext.contains("Translate into Italian") && !translatedContext.contains("GLOBAL_FRENCH_FIXTURE"), "Translate note does not inherit conflicting global language")
        let translatedRoundTrip = try JSONDecoder().decode(NoteFormat.self, from: JSONEncoder().encode(translateFormat))
        check(translatedRoundTrip.targetLanguage == "Italian", "Translate note target survives JSON round trip")
        var oldFormatJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(NoteFormat.cleanNote)) as! [String: Any]
        oldFormatJSON.removeValue(forKey: "targetLanguage")
        let legacy = try JSONDecoder().decode(NoteFormat.self, from: JSONSerialization.data(withJSONObject: oldFormatJSON))
        check(legacy.targetLanguage == nil && legacy.name == "Clean note", "legacy note formats without target still decode")
        let adaptContext = AdaptRewritePrompt.custom("Write two bullets in Italian")
        check(adaptContext.contains("Write two bullets in Italian") && !adaptContext.contains("GLOBAL_FRENCH_FIXTURE"), "Adapt instruction language wins over global output language")
        check(adaptContext.contains("STYLE_FIXTURE") && adaptContext.contains("BRAND_FIXTURE") && adaptContext.contains("SIGNATURE_FIXTURE"), "Adapt receives shared style dictionary and snippets")
        check(adaptContext.contains("takes precedence over"), "Adapt explicit instruction keeps preference priority")
        check(!RewriteContext.prompt(for: translateProfile).contains("GLOBAL_FRENCH_FIXTURE"), "Adapt Translate profile bypasses global language")
        check(RewriteContext.prompt(for: original).contains("GLOBAL_FRENCH_FIXTURE"), "Adapt standard profile inherits global language")

        let controller = ModeGenerationController()
        var created: [String] = []
        controller.run(description: "cancelled") { created.append($0.name) }
        await pending("cancelled")
        controller.cancel()
        ModeGenerator.pending.removeValue(forKey: "cancelled")!.resume(returning: .init(name: "Must not exist"))
        await drain()
        check(created.isEmpty && !controller.busy && controller.error == nil, "cancelled mode ignores late backend success")
        controller.run(description: "old") { created.append($0.name) }
        await pending("old")
        controller.run(description: "current") { created.append($0.name) }
        await pending("current")
        ModeGenerator.pending.removeValue(forKey: "current")!.resume(returning: .init(name: "Current"))
        await drain()
        ModeGenerator.pending.removeValue(forKey: "old")!.resume(returning: .init(name: "Old"))
        await drain()
        check(created == ["Current"] && !controller.busy, "superseded mode cannot append after retry")
        controller.run(description: "failure") { created.append($0.name) }
        await pending("failure")
        ModeGenerator.pending.removeValue(forKey: "failure")!.resume(throwing: NSError(domain: "Fixture", code: 1))
        await drain()
        check(controller.error != nil && !controller.busy && created.count == 1, "mode failure shows error without insertion")
        controller.run(description: "retry") { created.append($0.name) }
        await pending("retry")
        ModeGenerator.pending.removeValue(forKey: "retry")!.resume(returning: .init(name: "Retry"))
        await drain()
        check(created == ["Current", "Retry"] && controller.error == nil, "mode retry after error succeeds once")
        controller.run(description: "cancel-error") { created.append($0.name) }
        await pending("cancel-error")
        controller.cancel()
        ModeGenerator.pending.removeValue(forKey: "cancel-error")!.resume(throwing: NSError(domain: "Fixture", code: 2))
        await drain()
        check(controller.error == nil && !controller.busy, "cancelled mode ignores late backend error")

        let corrupt = URL(fileURLWithPath: "/fixture/corrupt.wav")
        check(!AudioInput.clearError(for: corrupt, ffmpegAvailable: true).contains("Install ffmpeg"), "corrupt WAV does not suggest installed decoder")
        check(!AudioInput.clearError(for: corrupt, ffmpegAvailable: false).contains("Install ffmpeg"), "corrupt supported container reports decoding error")
        let opus = URL(fileURLWithPath: "/fixture/voice.opus")
        check(AudioInput.clearError(for: opus, ffmpegAvailable: false).contains("Install ffmpeg"), "unsupported container missing decoder has actionable error")
        check(!AudioInput.clearError(for: opus, ffmpegAvailable: true).contains("Install ffmpeg"), "failed decoder does not recommend reinstall")
        print("\(passed) component assertions passed. Native journeys not covered by this harness.")
    }
}
'''

stores = between(source('Stores.swift'), 'struct DictTerm:', '// MARK: - Scratchpad')
controller = source('ModesView.swift').split('// MARK: - Cancellable mode generation\n', 1)[1]
adapt_prompt = source('AdaptPanel.swift').split('// MARK: - Adapt instruction prompt\n', 1)[1]
code = stubs + stores + source('RewriteContext.swift') + adapt_prompt + source('NoteFormats.swift') + source('VoiceCommands.swift') + source('AudioInput.swift') + controller + probes
code = code.replace('UserDefaults.standard', 'AuditDefaults.shared')
with tempfile.TemporaryDirectory(prefix='verba-text-regression-') as tmp:
    fixture = Path(tmp) / 'TextTests.swift'
    fixture.write_text(code)
    binary = Path(tmp) / 'text-tests'
    build = subprocess.run(['swiftc', '-parse-as-library', '-swift-version', '5', str(fixture), '-o', str(binary)], capture_output=True, text=True)
    if build.returncode:
        print(build.stdout + build.stderr)
        raise SystemExit(build.returncode)
    result = subprocess.run([str(binary)], capture_output=True, text=True, timeout=60)
    print(result.stdout, end='')
    if result.returncode:
        print(result.stderr)
    raise SystemExit(result.returncode)
