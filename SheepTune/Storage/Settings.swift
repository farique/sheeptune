import Foundation
import Observation

/// Which engine turns audio into raw text.
enum TranscriptionEngine: String, CaseIterable, Codable, Identifiable {
    case whisperKit
    case openAI
    case deepgram

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .whisperKit: "On-device (WhisperKit)"
        case .openAI: "OpenAI"
        case .deepgram: "Deepgram"
        }
    }

    var needsAPIKey: Bool { self != .whisperKit }

    var keychainAccount: KeychainAccount? {
        switch self {
        case .whisperKit: nil
        case .openAI: .openAI
        case .deepgram: .deepgram
        }
    }
}

/// Which LLM cleans up the raw transcript.
enum PolishEngine: String, CaseIterable, Codable, Identifiable {
    case openAI
    case anthropic

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openAI: "OpenAI"
        case .anthropic: "Anthropic"
        }
    }

    var keychainAccount: KeychainAccount {
        switch self {
        case .openAI: .openAI
        case .anthropic: .anthropic
        }
    }

    var defaultModel: String {
        switch self {
        case .openAI: "gpt-4o-mini"
        case .anthropic: "claude-3-5-haiku-latest"
        }
    }
}

/// The modifier held down to dictate.
enum PushToTalkKey: String, CaseIterable, Codable, Identifiable {
    case rightOption
    case leftOption
    case rightCommand
    case fn

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .rightOption: "Right Option"
        case .leftOption: "Left Option"
        case .rightCommand: "Right Command"
        case .fn: "Fn / Globe"
        }
    }
}

/// User-facing preferences, persisted in `UserDefaults`. API keys live in the
/// Keychain instead; see `KeychainStore`.
@Observable
final class Settings {
    static let shared = Settings()

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        transcriptionEngine = defaults.decoded(TranscriptionEngine.self, forKey: Key.transcriptionEngine) ?? .whisperKit
        whisperModel = defaults.string(forKey: Key.whisperModel) ?? WhisperModelCatalog.defaultModel
        openAITranscriptionModel = defaults.string(forKey: Key.openAITranscriptionModel) ?? "gpt-4o-transcribe"
        deepgramModel = defaults.string(forKey: Key.deepgramModel) ?? "nova-3"
        language = defaults.string(forKey: Key.language) ?? "auto"
        microphoneUID = defaults.string(forKey: Key.microphoneUID)
        pushToTalkKey = defaults.decoded(PushToTalkKey.self, forKey: Key.pushToTalkKey) ?? .rightOption
        toggleShortcutEnabled = defaults.object(forKey: Key.toggleShortcutEnabled) as? Bool ?? true
        polishEnabled = defaults.object(forKey: Key.polishEnabled) as? Bool ?? true
        polishEngine = defaults.decoded(PolishEngine.self, forKey: Key.polishEngine) ?? .openAI
        polishModel = defaults.string(forKey: Key.polishModel) ?? PolishEngine.openAI.defaultModel
        playSounds = defaults.object(forKey: Key.playSounds) as? Bool ?? true
        launchAtLogin = defaults.object(forKey: Key.launchAtLogin) as? Bool ?? false
        historyLimit = defaults.object(forKey: Key.historyLimit) as? Int ?? 100
        appToneOverrides = defaults.decoded([String: DictationTone].self, forKey: Key.appToneOverrides) ?? [:]
    }

    var transcriptionEngine: TranscriptionEngine {
        didSet { defaults.encode(transcriptionEngine, forKey: Key.transcriptionEngine) }
    }

    var whisperModel: String {
        didSet { defaults.set(whisperModel, forKey: Key.whisperModel) }
    }

    var openAITranscriptionModel: String {
        didSet { defaults.set(openAITranscriptionModel, forKey: Key.openAITranscriptionModel) }
    }

    var deepgramModel: String {
        didSet { defaults.set(deepgramModel, forKey: Key.deepgramModel) }
    }

    /// BCP-47-ish language code, or `"auto"` to let the engine detect it.
    var language: String {
        didSet { defaults.set(language, forKey: Key.language) }
    }

    /// `nil` follows the macOS default input device.
    var microphoneUID: String? {
        didSet {
            if let microphoneUID {
                defaults.set(microphoneUID, forKey: Key.microphoneUID)
            } else {
                defaults.removeObject(forKey: Key.microphoneUID)
            }
        }
    }

    var pushToTalkKey: PushToTalkKey {
        didSet { defaults.encode(pushToTalkKey, forKey: Key.pushToTalkKey) }
    }

    /// Control-Option-D starts and stops a hands-free session.
    var toggleShortcutEnabled: Bool {
        didSet { defaults.set(toggleShortcutEnabled, forKey: Key.toggleShortcutEnabled) }
    }

    var polishEnabled: Bool {
        didSet { defaults.set(polishEnabled, forKey: Key.polishEnabled) }
    }

    var polishEngine: PolishEngine {
        didSet { defaults.encode(polishEngine, forKey: Key.polishEngine) }
    }

    var polishModel: String {
        didSet { defaults.set(polishModel, forKey: Key.polishModel) }
    }

    var playSounds: Bool {
        didSet { defaults.set(playSounds, forKey: Key.playSounds) }
    }

    var launchAtLogin: Bool {
        didSet { defaults.set(launchAtLogin, forKey: Key.launchAtLogin) }
    }

    var historyLimit: Int {
        didSet { defaults.set(historyLimit, forKey: Key.historyLimit) }
    }

    /// Bundle identifier to tone, for apps where the built-in guess is wrong.
    var appToneOverrides: [String: DictationTone] {
        didSet { defaults.encode(appToneOverrides, forKey: Key.appToneOverrides) }
    }

    var resolvedLanguage: String? {
        language == "auto" ? nil : language
    }

    func tone(forBundleID bundleID: String?) -> DictationTone {
        if let bundleID, let override = appToneOverrides[bundleID] { return override }
        return DictationTone.default(forBundleID: bundleID)
    }

    private enum Key {
        static let transcriptionEngine = "transcriptionEngine"
        static let whisperModel = "whisperModel"
        static let openAITranscriptionModel = "openAITranscriptionModel"
        static let deepgramModel = "deepgramModel"
        static let language = "language"
        static let microphoneUID = "microphoneUID"
        static let pushToTalkKey = "pushToTalkKey"
        static let toggleShortcutEnabled = "toggleShortcutEnabled"
        static let polishEnabled = "polishEnabled"
        static let polishEngine = "polishEngine"
        static let polishModel = "polishModel"
        static let playSounds = "playSounds"
        static let launchAtLogin = "launchAtLogin"
        static let historyLimit = "historyLimit"
        static let appToneOverrides = "appToneOverrides"
    }
}

extension UserDefaults {
    fileprivate func decoded<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        guard let data = data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    fileprivate func encode<T: Encodable>(_ value: T, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        set(data, forKey: key)
    }
}

/// Language options offered in Settings. `auto` lets the engine detect.
enum LanguageCatalog {
    static let options: [(code: String, name: String)] = [
        ("auto", "Detect automatically"),
        ("en", "English"),
        ("es", "Spanish"),
        ("pt", "Portuguese"),
        ("fr", "French"),
        ("de", "German"),
        ("it", "Italian"),
        ("nl", "Dutch"),
        ("ru", "Russian"),
        ("uk", "Ukrainian"),
        ("pl", "Polish"),
        ("tr", "Turkish"),
        ("ar", "Arabic"),
        ("hi", "Hindi"),
        ("zh", "Chinese"),
        ("ja", "Japanese"),
        ("ko", "Korean"),
    ]

    static func name(for code: String) -> String {
        options.first { $0.code == code }?.name ?? code
    }
}

/// The WhisperKit variants surfaced in Settings, fastest first.
enum WhisperModelCatalog {
    static let defaultModel = "openai_whisper-large-v3-v20240930_turbo"

    static let options: [(id: String, name: String, note: String)] = [
        ("openai_whisper-base", "Base", "Fastest, lowest accuracy"),
        ("openai_whisper-small", "Small", "Good balance for short phrases"),
        ("openai_whisper-large-v3-v20240930_turbo", "Large v3 Turbo", "Recommended on Apple Silicon"),
        ("openai_whisper-large-v3", "Large v3", "Most accurate, slowest"),
    ]

    static func name(for id: String) -> String {
        options.first { $0.id == id }?.name ?? id
    }
}
