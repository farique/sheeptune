import Foundation
import Observation
import WhisperKit

/// Runs transcription on-device and keeps the loaded model resident between
/// dictations, so only the first one pays the load cost.
///
/// `WhisperKit` is neither `Sendable` nor an actor, so it cannot be stored as
/// actor state: every call would have to send a non-`Sendable` value across an
/// isolation boundary. Instead the model lives in a `LoadedModel` box that is
/// only ever touched from non-isolated async code, and a small actor holds the
/// box reference so concurrent callers share one load.
final class WhisperKitProvider: TranscriptionProvider, @unchecked Sendable {
    nonisolated let engineLabel = "whisperkit"

    private let status: WhisperModelStatus
    private let state = LoadState()

    init(status: WhisperModelStatus) {
        self.status = status
    }

    /// Loads (downloading first if needed) the given variant.
    func prepare(model: String) async throws {
        _ = try await loadedModel(for: model)
    }

    func unload() async {
        let discarded = await state.takeAll()
        for model in discarded {
            await model.kit.unloadModels()
        }
        await status.update(.notLoaded)
    }

    func transcribe(_ request: TranscriptionRequest) async throws -> String {
        let model = await status.requestedModel
        let loaded = try await loadedModel(for: model)

        let options = DecodingOptions(
            verbose: false,
            task: .transcribe,
            language: request.language,
            temperature: 0,
            usePrefillPrompt: true,
            detectLanguage: request.language == nil,
            skipSpecialTokens: true,
            withoutTimestamps: true,
            wordTimestamps: false,
            chunkingStrategy: .vad
        )

        let results = try await loaded.kit.transcribe(audioArray: request.samples, decodeOptions: options)
        let text = results
            .map(\.text)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw TranscriptionError.emptyResult }
        return text
    }

    private func loadedModel(for model: String) async throws -> LoadedModel {
        if let ready = await state.ready(for: model) {
            return ready
        }

        // Switching variants: drop the old weights before pulling in new ones.
        for stale in await state.takeMismatched(against: model) {
            await stale.kit.unloadModels()
        }

        let status = self.status
        let task = await state.loadTask(for: model) {
            try await Self.load(model: model, status: status)
        }

        do {
            let loaded = try await task.value
            await state.store(loaded)
            await status.update(.ready(model: model))
            return loaded
        } catch {
            await state.clearTask(for: model)
            await status.update(.failed(message: error.localizedDescription))
            throw error
        }
    }

    /// Downloads and instantiates the model. Deliberately non-isolated: the
    /// `WhisperKit` value never crosses an isolation boundary.
    private static func load(model: String, status: WhisperModelStatus) async throws -> LoadedModel {
        await status.update(.loading(progress: 0, detail: "Preparing \(WhisperModelCatalog.name(for: model))"))

        let folder = try await WhisperKit.download(
            variant: model,
            downloadBase: AppPaths.modelsDirectory
        ) { progress in
            let fraction = progress.fractionCompleted
            Task { @MainActor in
                status.update(.loading(progress: fraction, detail: "Downloading model"))
            }
        }

        await status.update(.loading(progress: 1, detail: "Loading into memory"))

        let config = WhisperKitConfig(
            model: model,
            downloadBase: AppPaths.modelsDirectory,
            modelFolder: folder.path(percentEncoded: false),
            verbose: false,
            logLevel: .error,
            prewarm: true,
            load: true,
            download: false
        )
        let kit = try await WhisperKit(config)
        return LoadedModel(model: model, kit: kit)
    }
}

/// Sendable handle to a loaded model. The `WhisperKit` inside is only used from
/// non-isolated async contexts, which is what makes the `@unchecked` safe.
final class LoadedModel: @unchecked Sendable {
    let model: String
    let kit: WhisperKit

    init(model: String, kit: WhisperKit) {
        self.model = model
        self.kit = kit
    }
}

/// Serialises loading so two dictations arriving at once share a single
/// download and a single set of weights.
private actor LoadState {
    private var loaded: LoadedModel?
    private var tasks: [String: Task<LoadedModel, Error>] = [:]

    func ready(for model: String) -> LoadedModel? {
        loaded?.model == model ? loaded : nil
    }

    func store(_ model: LoadedModel) {
        loaded = model
        tasks[model.model] = nil
    }

    func loadTask(
        for model: String,
        operation: @Sendable @escaping () async throws -> LoadedModel
    ) -> Task<LoadedModel, Error> {
        if let existing = tasks[model] { return existing }
        // Detached so the load does not inherit this actor's isolation.
        let task = Task.detached(priority: .userInitiated) { try await operation() }
        tasks[model] = task
        return task
    }

    func clearTask(for model: String) {
        tasks[model] = nil
    }

    /// Everything currently held, so the caller can unload it.
    func takeAll() -> [LoadedModel] {
        for task in tasks.values {
            task.cancel()
        }
        tasks.removeAll()
        defer { loaded = nil }
        return [loaded].compactMap { $0 }
    }

    func takeMismatched(against model: String) -> [LoadedModel] {
        guard let loaded, loaded.model != model else { return [] }
        self.loaded = nil
        return [loaded]
    }
}

/// Observable mirror of the on-device model's state, for Settings and the menu.
@MainActor
@Observable
final class WhisperModelStatus {
    enum State: Equatable, Sendable {
        case notLoaded
        case loading(progress: Double, detail: String)
        case ready(model: String)
        case failed(message: String)
    }

    var state: State = .notLoaded
    /// The variant the user has selected; the provider reads this at transcribe time.
    var requestedModel: String = WhisperModelCatalog.defaultModel

    var isReady: Bool {
        if case .ready = state { return true }
        return false
    }

    var summary: String {
        switch state {
        case .notLoaded:
            "Not loaded"
        case let .loading(progress, detail):
            progress > 0 && progress < 1
                ? "\(detail) \(Int(progress * 100))%"
                : detail
        case let .ready(model):
            "\(WhisperModelCatalog.name(for: model)) ready"
        case let .failed(message):
            "Failed: \(message)"
        }
    }

    func update(_ newState: State) {
        state = newState
    }
}

extension AppPaths {
    /// WhisperKit downloads CoreML weights here rather than into the app bundle.
    nonisolated static var modelsDirectory: URL {
        let directory = supportDirectory.appending(path: "Models", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
