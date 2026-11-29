import Foundation

/// Converts explicit spoken formatting commands without reformatting the rest of the transcript.
/// Literal URLs, code, addresses and quoted command names keep their original bytes and casing.
enum VoiceCommands {
    private enum Edit {
        case punctuation(String), breakLine(String), openingParen, dash, scratch
    }
    private static let commands: [(String, Edit)] = [
        (#"new paragraph|nouveau paragraphe"#, .breakLine("\n\n")),
        (#"retour à la ligne|nouvelle ligne|new line|à la ligne"#, .breakLine("\n")),
        (#"tiret du six|hyphen|dash"#, .dash),
        (#"bullet point|new bullet|nouvelle puce|à la puce|tiret"#, .breakLine("\n- ")),
        (#"semicolon|semi colon|point[- ]virgule"#, .punctuation(";")),
        (#"question mark|point d['’]interrogation"#, .punctuation("?")),
        (#"exclamation mark|exclamation point|point d['’]exclamation"#, .punctuation("!")),
        (#"period|full stop|point final"#, .punctuation(".")),
        (#"colon|deux points"#, .punctuation(":")),
        (#"comma|virgule"#, .punctuation(",")),
        (#"open parenthesis|open paren|ouvrez la parenthèse"#, .openingParen),
        (#"close parenthesis|close paren|fermez la parenthèse"#, .punctuation(")")),
        (#"scratch that|delete that|oublie ça|supprime ça"#, .scratch),
    ]
    // Every command is matched against the original input, not another rule's replacement.
    // Long forms precede shorter forms sharing their prefix ("tiret du six" before "tiret").
    private static let commandRegex = try! NSRegularExpression(
        pattern: #"(?<![\p{L}\p{N}_])(?:"# + commands.map { "(" + $0.0 + ")" }.joined(separator: "|")
            + #")(?![\p{L}\p{N}_])"#,
        options: [.caseInsensitive])
    private static let literalRegex = try! NSRegularExpression(pattern:
        #"```[\s\S]*?(?:```|\z)|`[^`\n]*(?:`|$)|"[^"\n]*"|“[^”\n]*”|'[^'\n]*'|‘[^’\n]*’|\b[a-z][a-z0-9+.-]*://[^\s]+|\b[\p{L}\p{N}_.+%-]+@[\p{L}\p{N}.-]+|(?<!\S)(?:[~./\\]|[A-Za-z]:[\\/])[^\s]+|\b[\p{L}\p{N}_]+(?:\.[\p{L}\p{N}_]+)+(?:\([^\n)]*\))?|\b[\p{L}_][\p{L}\p{N}_]*\([^\n)]*\)"#,
        options: [.caseInsensitive, .anchorsMatchLines])
    private static let negativeRegex = try! NSRegularExpression(pattern:
        #"\b(?:not|never|don['’]t|sans|pas|jamais)\b(?:\s+[\p{L}'’]+){0,3}\s*$"#,
        options: [.caseInsensitive])

    static func apply(_ text: String) -> String {
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        let protected = literalRegex.matches(in: text, range: range).map(\.range)
        var edits: [(NSRange, Edit)] = []
        for match in commandRegex.matches(in: text, range: range) {
            guard !protected.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) else { continue }
            let prefix = ns.substring(to: match.range.location)
            if negativeRegex.firstMatch(in: prefix, range: NSRange(prefix.startIndex..., in: prefix)) != nil { continue }
            guard let index = commands.indices.first(where: { match.range(at: $0 + 1).location != NSNotFound }) else { continue }
            edits.append((match.range, commands[index].1))
        }
        guard !edits.isEmpty else { return text }

        var result = ""
        var cursor = 0
        var trimLeadingSpaces = false
        for (range, edit) in edits {
            var untouched = ns.substring(with: NSRange(location: cursor, length: range.location - cursor))
            if trimLeadingSpaces { untouched = String(untouched.drop(while: { $0 == " " || $0 == "\t" })) }
            result += untouched
            trimLeadingSpaces = false
            switch edit {
            case .punctuation(let mark):
                trimSpaces(&result)
                result += mark
            case .breakLine(let separator):
                trimSpaces(&result)
                result += separator
                trimLeadingSpaces = true
            case .openingParen:
                trimSpaces(&result)
                if !result.isEmpty, result.last != "\n" { result += " " }
                result += "("
                trimLeadingSpaces = true
            case .dash:
                trimSpaces(&result)
                if !result.isEmpty, result.last != "\n" { result += " " }
                result += "- "
                trimLeadingSpaces = true
            case .scratch:
                // A scratch command removes the current sentence, not earlier sentences.
                if let boundary = result.lastIndex(where: { ".!?\n".contains($0) }) {
                    result = String(result[...boundary])
                    if result.last != "\n" { result += " " }
                } else { result = "" }
                trimLeadingSpaces = true
            }
            cursor = range.location + range.length
        }
        var tail = ns.substring(from: cursor)
        if trimLeadingSpaces { tail = String(tail.drop(while: { $0 == " " || $0 == "\t" })) }
        result += tail
        return result
    }

    private static func trimSpaces(_ text: inout String) {
        while text.last == " " || text.last == "\t" { text.removeLast() }
    }
}
