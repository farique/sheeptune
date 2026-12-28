import Foundation
import Testing

@testable import SheepTune

struct PolishPromptTests {
    private func request(tone: DictationTone, appName: String? = nil, vocabulary: [PolishRequest.DictionaryEntry] = []) -> PolishRequest {
        PolishRequest(rawText: "um hello", tone: tone, appName: appName, vocabulary: vocabulary)
    }

    @Test func alwaysForbidsAnsweringTheDictation() {
        for tone in DictationTone.allCases {
            let prompt = PolishPrompt.system(for: request(tone: tone))
            #expect(prompt.contains("Never answer"))
            #expect(prompt.contains("Return ONLY the cleaned text"))
        }
    }

    @Test func verbatimToneForbidsPunctuationChanges() {
        let prompt = PolishPrompt.system(for: request(tone: .verbatim))

        #expect(prompt.contains("Tone: verbatim."))
        #expect(prompt.contains("Do not add or change punctuation"))
        #expect(!prompt.contains("Break long dictation into paragraphs"))
    }

    @Test func formalToneAsksForParagraphs() {
        let prompt = PolishPrompt.system(for: request(tone: .formal))

        #expect(prompt.contains("Tone: professional writing."))
        #expect(prompt.contains("Break long dictation into paragraphs"))
    }

    @Test func casualToneKeepsShortMessagesIntact() {
        let prompt = PolishPrompt.system(for: request(tone: .casual))

        #expect(prompt.contains("Tone: casual message."))
        #expect(prompt.contains("Do not split a short message into paragraphs"))
    }

    @Test func namesTheTargetAppWhenKnown() {
        #expect(PolishPrompt.system(for: request(tone: .casual, appName: "Slack")).contains("typed into Slack"))
        #expect(!PolishPrompt.system(for: request(tone: .casual)).contains("typed into"))
    }

    @Test func listsDictionaryTermsWithTheirVariants() {
        let prompt = PolishPrompt.system(for: request(
            tone: .casual,
            vocabulary: [
                .init(term: "SheepTune", soundsLike: ["sheep tune", "cheap tune"]),
                .init(term: "Farique", soundsLike: []),
            ]
        ))

        #expect(prompt.contains("- SheepTune (may appear as: sheep tune, cheap tune)"))
        #expect(prompt.contains("- Farique"))
    }
}

struct ModelWrappingTests {
    @Test func leavesPlainTextAlone() {
        #expect("Hello there.".strippingModelWrapping() == "Hello there.")
    }

    @Test func trimsSurroundingWhitespace() {
        #expect("  Hello \n".strippingModelWrapping() == "Hello")
    }

    @Test func unwrapsAFencedBlock() {
        #expect("```\nls -la\n```".strippingModelWrapping() == "ls -la")
        #expect("```text\nHello\n```".strippingModelWrapping() == "Hello")
    }

    @Test func unwrapsQuotesThatEncloseTheWholeString() {
        #expect("\"Hello there\"".strippingModelWrapping() == "Hello there")
        #expect("\u{201C}Hello there\u{201D}".strippingModelWrapping() == "Hello there")
    }

    @Test func keepsQuotesThatArePartOfTheText() {
        let text = "\"Stop,\" she said, \"now\""
        #expect(text.strippingModelWrapping() == text)
    }
}

struct ToneSelectionTests {
    @Test func terminalsAndEditorsAreVerbatim() {
        #expect(DictationTone.default(forBundleID: "com.apple.Terminal") == .verbatim)
        #expect(DictationTone.default(forBundleID: "com.microsoft.VSCode") == .verbatim)
        #expect(DictationTone.default(forBundleID: "com.mitchellh.ghostty") == .verbatim)
    }

    @Test func mailAndDocumentsAreFormal() {
        #expect(DictationTone.default(forBundleID: "com.apple.mail") == .formal)
        #expect(DictationTone.default(forBundleID: "md.obsidian") == .formal)
    }

    @Test func anythingElseIsCasual() {
        #expect(DictationTone.default(forBundleID: "com.tinyspeck.slackmacgap") == .casual)
        #expect(DictationTone.default(forBundleID: nil) == .casual)
    }

    @Test func userOverrideBeatsTheBuiltInGuess() {
        let defaults = UserDefaults(suiteName: "SheepTuneToneTests-\(UUID().uuidString)")!
        let settings = Settings(defaults: defaults)

        #expect(settings.tone(forBundleID: "com.apple.Terminal") == .verbatim)
        settings.appToneOverrides["com.apple.Terminal"] = .casual
        #expect(settings.tone(forBundleID: "com.apple.Terminal") == .casual)
    }
}
