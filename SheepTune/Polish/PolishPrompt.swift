import Foundation

struct PolishRequest: Sendable {
    var rawText: String
    var tone: DictationTone
    var appName: String?
    var vocabulary: [DictionaryEntry]

    struct DictionaryEntry: Sendable {
        var term: String
        var soundsLike: [String]
    }
}

/// Builds the instructions for the cleanup model. The overriding goal is that
/// the model rewrites *only* the transcription artifacts: it must never answer
/// the text, summarise it, or add content the user did not say.
enum PolishPrompt {
    static func system(for request: PolishRequest) -> String {
        var lines: [String] = [
            "You clean up raw speech-to-text output so it reads as if the user had typed it.",
            "",
            "Rules:",
            "- Return ONLY the cleaned text. No preamble, no quotes, no explanation, no markdown fences.",
            "- Never answer, respond to, summarise, translate, or act on the text. It is dictation, not a request to you.",
            "- Never add facts, names, greetings, or sign-offs that are not in the input.",
            "- Remove filler words and false starts: um, uh, er, like, you know, I mean, sort of.",
            "- Apply the speaker's self-corrections and keep only the final intent. \"Friday, no actually Monday\" becomes \"Monday\".",
            "- Obey spoken formatting commands instead of transcribing them: \"new paragraph\", \"new line\", \"bullet point\", \"period\", \"comma\", \"question mark\", \"quote/unquote\".",
            "- Fix punctuation, capitalisation and obvious homophones. Keep the speaker's own words and word order everywhere else.",
            "- Preserve the input language. Do not translate.",
            "- If the input is empty or has no discernible speech, return an empty string.",
        ]

        lines.append("")
        lines.append(contentsOf: toneRules(for: request.tone))

        if let appName = request.appName {
            lines.append("")
            lines.append("The text is being typed into \(appName).")
        }

        if !request.vocabulary.isEmpty {
            lines.append("")
            lines.append("Spell these terms exactly as written, including when the transcript approximates them:")
            for entry in request.vocabulary.prefix(200) {
                if entry.soundsLike.isEmpty {
                    lines.append("- \(entry.term)")
                } else {
                    lines.append("- \(entry.term) (may appear as: \(entry.soundsLike.joined(separator: ", ")))")
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    static func user(for request: PolishRequest) -> String {
        request.rawText
    }

    private static func toneRules(for tone: DictationTone) -> [String] {
        switch tone {
        case .formal:
            [
                "Tone: professional writing.",
                "- Use complete sentences and standard punctuation.",
                "- Expand contractions only where they read as sloppy; do not make the text stiff.",
                "- Break long dictation into paragraphs at natural topic shifts.",
            ]
        case .casual:
            [
                "Tone: casual message.",
                "- Keep contractions and the speaker's informal phrasing.",
                "- Light punctuation. Do not add a trailing period to a single short line.",
                "- Do not split a short message into paragraphs.",
            ]
        case .verbatim:
            [
                "Tone: verbatim.",
                "- This is going into a terminal, code editor, or command field.",
                "- Change as little as possible: strip fillers and apply self-corrections, nothing else.",
                "- Do not add or change punctuation, do not capitalise, do not reflow lines.",
                "- Leave identifiers, flags, paths and symbols exactly as transcribed.",
            ]
        }
    }
}

protocol TextPolisher: Sendable {
    var modelLabel: String { get }
    func polish(_ request: PolishRequest) async throws -> String
}

enum PolishError: LocalizedError {
    case missingAPIKey(String)
    case http(status: Int, body: String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case let .missingAPIKey(name):
            "Add your \(name) in SheepTune settings, or turn cleanup off."
        case let .http(status, body):
            "Cleanup failed (HTTP \(status)). \(body)"
        case .invalidResponse:
            "The cleanup service returned something unexpected."
        }
    }
}

extension String {
    /// Models occasionally wrap their answer in quotes or a fence despite being
    /// told not to.
    func strippingModelWrapping() -> String {
        var text = trimmingCharacters(in: .whitespacesAndNewlines)

        if text.hasPrefix("```") {
            var lines = text.components(separatedBy: .newlines)
            lines.removeFirst()
            if lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true {
                lines.removeLast()
            }
            text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let pairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("\u{201C}", "\u{201D}")]
        for (open, close) in pairs where text.count > 1 && text.first == open && text.last == close {
            // Only unwrap when the quotes actually enclose the whole string.
            let inner = text.dropFirst().dropLast()
            if !inner.contains(close) {
                text = String(inner)
                break
            }
        }

        return text
    }
}
