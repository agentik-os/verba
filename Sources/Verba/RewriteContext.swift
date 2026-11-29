import Foundation

/// Shared writing preferences for capture, History, Adapt and Notes. App-specific examples are
/// included only when a destination is known; replay never borrows another application's tone.
enum RewriteContext {
    static func prompt(for profile: Profile, bundleID: String? = nil) -> String {
        prompt(base: profile.effectiveSystemPrompt, translates: profile.targetLanguage != nil,
               bundleID: bundleID, richText: Output.willPasteRich(bundleID))
    }

    static func prompt(base: String, translates: Bool = false, bundleID: String? = nil,
                       richText: Bool = false) -> String {
        let settings = Settings.shared
        var result = base
        if !translates, let directive = settings.languageDirective { result += "\n\n" + directive }
        let style = settings.activeStyle.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !style.isEmpty { result += "\n\nADDITIONAL STYLE PREFERENCES (apply while staying faithful): " + style }
        result += SnippetsStore.shared.promptContext()
        result += DictionaryStore.shared.preservePromptContext()
        if settings.toneMatch, let bundleID {
            let examples = ToneStore.examples(bundleID: bundleID)
            if !examples.isEmpty {
                result += "\n\nTONE MATCH: match the tone, vocabulary and formality of these examples, never their content:\n"
                    + examples.enumerated().map { "Example \($0.offset + 1):\n\($0.element)" }.joined(separator: "\n\n")
            }
        }
        if richText && !translates { result += markdownFormattingAddendum }
        return result
    }
}
