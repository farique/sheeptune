import AppKit
import Observation

enum DictationPhase: Equatable {
    case idle
    case listening
    case transcribing
    case polishing
    case inserting
    case error(String)

    var isBusy: Bool {
        switch self {
        case .idle, .error: false
        case .listening, .transcribing, .polishing, .inserting: true
        }
    }

    var label: String {
        switch self {
        case .idle: "Ready"
        case .listening: "Listening"
        case .transcribing: "Transcribing"
        case .polishing: "Polishing"
        case .inserting: "Inserting"
        case let .error(message): message
        }
    }
}

/// Drives one dictation from keypress to inserted text, and owns the pieces that
/// have to outlive a single dictation (hotkey tap, loaded model, overlay).
@Observable
final class DictationController {
    private(set) var phase: DictationPhase = .idle
    private(set) var level: Float = 0
    /// Text of the most recent dictation, shown in the menu.
    private(set) var lastText: String?
    /// A non-fatal problem from the last dictation, such as cleanup failing
    /// while the raw transcript still went in.
    private(set) var warning: String?

    let whisperStatus: WhisperModelStatus

    private let settings: Settings
    private let dictionary: DictionaryStore
    private let history: HistoryStore
    private let permissions: PermissionsModel
    private let recorder = AudioRecorder()
    private let overlay = OverlayController()
    private let whisperProvider: WhisperKitProvider
    private var hotkeys: HotkeyMonitor

    private var target = DictationTarget()
    private var pipeline: Task<Void, Never>?
    private var levelTask: Task<Void, Never>?
    private var maximumDurationTask: Task<Void, Never>?
    private var isToggleSession = false
    private var recordingStartedAt: Date?

    init(
        settings: Settings = .shared,
        dictionary: DictionaryStore = .shared,
        history: HistoryStore = .shared,
        permissions: PermissionsModel = .shared
    ) {
        self.settings = settings
        self.dictionary = dictionary
        self.history = history
        self.permissions = permissions
        let status = WhisperModelStatus()
        whisperStatus = status
        whisperProvider = WhisperKitProvider(status: status)
        hotkeys = HotkeyMonitor(
            pushToTalkKey: settings.pushToTalkKey,
            toggleEnabled: settings.toggleShortcutEnabled
        )
        whisperStatus.requestedModel = settings.whisperModel
        hotkeys.onSignal = { [weak self] signal in
            self?.handle(signal)
        }
    }

    var isHotkeyActive: Bool { hotkeys.isRunning }

    // MARK: - Lifecycle

    func start() {
        permissions.refresh()
        applySettings()
        if settings.transcriptionEngine == .whisperKit {
            preloadWhisperModel()
        }
    }

    /// Re-reads settings that the hotkey tap and model loader care about.
    func applySettings() {
        hotkeys.configure(
            pushToTalkKey: settings.pushToTalkKey,
            toggleEnabled: settings.toggleShortcutEnabled
        )
        whisperStatus.requestedModel = settings.whisperModel

        if permissions.accessibilityGranted {
            hotkeys.start()
        } else {
            hotkeys.stop()
            permissions.startPolling()
        }
    }

    func preloadWhisperModel() {
        let model = settings.whisperModel
        Task { [whisperProvider] in
            try? await whisperProvider.prepare(model: model)
        }
    }

    func unloadWhisperModel() {
        Task { [whisperProvider] in
            await whisperProvider.unload()
        }
    }

    // MARK: - Hotkey handling

    private func handle(_ signal: HotkeyMonitor.Signal) {
        switch signal {
        case .pushToTalkBegan:
            guard !isToggleSession else { return }
            beginRecording(toggle: false)
        case .pushToTalkEnded:
            guard !isToggleSession else { return }
            finishRecording()
        case .toggle:
            if isToggleSession {
                finishRecording()
            } else {
                beginRecording(toggle: true)
            }
        case .cancel:
            cancelRecording()
        }
    }

    // MARK: - Recording

    private func beginRecording(toggle: Bool) {
        guard !phase.isBusy else { return }

        guard permissions.microphoneGranted else {
            report("Microphone access is off")
            Task { await permissions.requestMicrophone() }
            return
        }

        // Capture the destination before the overlay appears.
        target = FocusTracker.currentTarget()

        do {
            try recorder.start(preferredDeviceUID: settings.microphoneUID)
        } catch {
            report(error.localizedDescription)
            return
        }

        isToggleSession = toggle
        recordingStartedAt = Date()
        hotkeys.isDictating = true
        phase = .listening
        overlay.show(controller: self)
        startLevelTimer()
        Feedback.start(enabled: settings.playSounds)

        maximumDurationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(AudioRecorder.maximumDuration))
            guard !Task.isCancelled else { return }
            self?.finishRecording()
        }
    }

    private func finishRecording() {
        guard phase == .listening else { return }
        stopTimers()
        let samples = recorder.stop()
        let duration = Double(samples.count) / AudioRecorder.sampleRate
        isToggleSession = false
        hotkeys.isDictating = false

        guard duration >= AudioRecorder.minimumDuration else {
            Feedback.cancel(enabled: settings.playSounds)
            overlay.hide()
            phase = .idle
            return
        }

        Feedback.stop(enabled: settings.playSounds)
        run(samples: samples, duration: duration)
    }

    private func cancelRecording() {
        pipeline?.cancel()
        pipeline = nil
        stopTimers()
        recorder.cancel()
        isToggleSession = false
        hotkeys.isDictating = false
        if phase != .idle {
            Feedback.cancel(enabled: settings.playSounds)
        }
        overlay.hide()
        phase = .idle
    }

    /// Drives the overlay meter at 20 fps while recording.
    private func startLevelTimer() {
        stopLevelTimer()
        levelTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(50))
                guard let self, !Task.isCancelled else { return }
                level = recorder.level
            }
        }
    }

    private func stopLevelTimer() {
        levelTask?.cancel()
        levelTask = nil
        level = 0
    }

    private func stopTimers() {
        stopLevelTimer()
        maximumDurationTask?.cancel()
        maximumDurationTask = nil
    }

    // MARK: - Pipeline

    private func run(samples: [Float], duration: TimeInterval) {
        pipeline?.cancel()
        let startedAt = Date()
        let target = target
        let tone = settings.tone(forBundleID: target.bundleID)
        let language = settings.resolvedLanguage
        let terms = dictionary.terms
        // Verbatim still goes through the model; its tone rules just tell it to
        // strip fillers and leave everything else alone.
        let shouldPolish = settings.polishEnabled

        pipeline = Task { [weak self] in
            guard let self else { return }
            do {
                phase = .transcribing
                let provider = try makeTranscriptionProvider()
                let request = TranscriptionRequest(
                    samples: samples,
                    language: language,
                    vocabulary: terms.map(\.term)
                )
                var text = try await provider.transcribe(request)
                try Task.checkCancellation()

                let raw = text
                var polishedBy: String?
                warning = nil

                if shouldPolish {
                    phase = .polishing
                    do {
                        let polisher = try makePolisher()
                        let polished = try await polisher.polish(
                            PolishRequest(
                                rawText: raw,
                                tone: tone,
                                appName: target.appName,
                                vocabulary: terms.map {
                                    PolishRequest.DictionaryEntry(term: $0.term, soundsLike: $0.soundsLike)
                                }
                            )
                        )
                        if !polished.isEmpty {
                            text = polished
                            polishedBy = polisher.modelLabel
                        }
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        // Never lose a dictation to a cleanup failure: insert the
                        // raw transcript and tell the user why it looks rough.
                        warning = "Inserted without cleanup: \(error.localizedDescription)"
                    }
                }
                try Task.checkCancellation()

                // Applied last so a dictionary spelling always wins, whether or
                // not the polish step ran.
                text = dictionary.applySubstitutions(to: text)

                phase = .inserting
                overlay.hide()
                await TextInserter.insert(text, into: target)

                lastText = text
                phase = .idle
                Feedback.success(enabled: settings.playSounds)

                history.add(
                    DictationRecord(
                        date: startedAt,
                        rawText: raw,
                        finalText: text,
                        appName: target.appName,
                        appBundleID: target.bundleID,
                        engine: provider.engineLabel,
                        polishModel: polishedBy,
                        audioDuration: duration,
                        latency: Date().timeIntervalSince(startedAt)
                    ),
                    limit: settings.historyLimit
                )
            } catch is CancellationError {
                overlay.hide()
                phase = .idle
            } catch {
                report(error.localizedDescription)
            }
        }
    }

    private func makeTranscriptionProvider() throws -> any TranscriptionProvider {
        switch settings.transcriptionEngine {
        case .whisperKit:
            return whisperProvider
        case .openAI:
            let key = KeychainStore.load(.openAI)
            guard key != nil else { throw TranscriptionError.missingAPIKey(KeychainAccount.openAI.displayName) }
            return OpenAITranscriptionProvider(model: settings.openAITranscriptionModel, apiKey: key)
        case .deepgram:
            let key = KeychainStore.load(.deepgram)
            guard key != nil else { throw TranscriptionError.missingAPIKey(KeychainAccount.deepgram.displayName) }
            return DeepgramProvider(model: settings.deepgramModel, apiKey: key)
        }
    }

    private func makePolisher() throws -> any TextPolisher {
        switch settings.polishEngine {
        case .openAI:
            let key = KeychainStore.load(.openAI)
            guard key != nil else { throw PolishError.missingAPIKey(KeychainAccount.openAI.displayName) }
            return OpenAIPolisher(model: settings.polishModel, apiKey: key)
        case .anthropic:
            let key = KeychainStore.load(.anthropic)
            guard key != nil else { throw PolishError.missingAPIKey(KeychainAccount.anthropic.displayName) }
            return AnthropicPolisher(model: settings.polishModel, apiKey: key)
        }
    }

    private func report(_ message: String) {
        stopTimers()
        recorder.cancel()
        hotkeys.isDictating = false
        isToggleSession = false
        phase = .error(message)
        Feedback.failure(enabled: settings.playSounds)
        overlay.show(controller: self)

        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, case .error = phase else { return }
            overlay.hide()
            phase = .idle
        }
    }
}

/// Short system sounds marking the edges of a dictation. Kept quiet and
/// distinct so they are usable without looking at the overlay.
enum Feedback {
    static func start(enabled: Bool) { play("Tink", enabled: enabled) }
    static func stop(enabled: Bool) { play("Pop", enabled: enabled) }
    static func success(enabled: Bool) { play("Morse", enabled: enabled) }
    static func cancel(enabled: Bool) { play("Bottle", enabled: enabled) }
    static func failure(enabled: Bool) { play("Basso", enabled: enabled) }

    private static func play(_ name: String, enabled: Bool) {
        guard enabled, let sound = NSSound(named: name) else { return }
        sound.volume = 0.35
        sound.play()
    }
}
