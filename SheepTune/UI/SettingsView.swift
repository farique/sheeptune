import ServiceManagement
import SwiftUI

enum SettingsTab: String, Hashable, CaseIterable {
    case general
    case transcription
    case cleanup
    case dictionary

    var title: String {
        switch self {
        case .general: "General"
        case .transcription: "Transcription"
        case .cleanup: "Cleanup"
        case .dictionary: "Dictionary"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .transcription: "waveform"
        case .cleanup: "wand.and.sparkles"
        case .dictionary: "character.book.closed"
        }
    }
}

struct SettingsView: View {
    @State private var tab: SettingsTab

    init(initialTab: SettingsTab = .general) {
        _tab = State(initialValue: initialTab)
    }

    var body: some View {
        TabView(selection: $tab) {
            ForEach(SettingsTab.allCases, id: \.self) { item in
                content(for: item)
                    .tabItem { Label(item.title, systemImage: item.symbol) }
                    .tag(item)
            }
        }
        .frame(minWidth: 620, minHeight: 500)
    }

    @ViewBuilder
    private func content(for tab: SettingsTab) -> some View {
        switch tab {
        case .general: GeneralSettings()
        case .transcription: TranscriptionSettings()
        case .cleanup: CleanupSettings()
        case .dictionary: DictionarySettings()
        }
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @Environment(Settings.self) private var settings
    @Environment(PermissionsModel.self) private var permissions
    @Environment(DictationController.self) private var controller

    @State private var loginItemError: String?
    @State private var inputDevices: [AudioInputDevice] = []

    var body: some View {
        Form {
            Section("Dictation key") {
                Picker("Hold to talk", selection: Binding(
                    get: { settings.pushToTalkKey },
                    set: { settings.pushToTalkKey = $0; controller.applySettings() }
                )) {
                    ForEach(PushToTalkKey.allCases) { key in
                        Text(key.displayName).tag(key)
                    }
                }

                Toggle("Control-Option-D toggles hands-free dictation", isOn: Binding(
                    get: { settings.toggleShortcutEnabled },
                    set: { settings.toggleShortcutEnabled = $0; controller.applySettings() }
                ))

                Text("Escape cancels a dictation in progress. A tap shorter than \(Int(HotkeyMonitor.minimumHoldDuration * 1000)) ms is ignored so the key stays usable.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Microphone") {
                HStack {
                    Picker("Input", selection: Binding(
                        get: { settings.microphoneUID },
                        set: { settings.microphoneUID = $0 }
                    )) {
                        Text(systemDefaultLabel).tag(String?.none)
                        ForEach(inputDevices) { device in
                            Text(device.name).tag(Optional(device.id))
                        }
                        if let selectedUID = settings.microphoneUID,
                           !inputDevices.contains(where: { $0.id == selectedUID }) {
                            Text("Unavailable (using System Default)")
                                .tag(Optional(selectedUID))
                        }
                    }

                    Button {
                        refreshInputDevices()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.borderless)
                    .help("Refresh microphones")
                }

                Text("If this microphone is disconnected, SheepTune uses the current macOS system default.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Behaviour") {
                Toggle("Play sounds", isOn: Binding(
                    get: { settings.playSounds },
                    set: { settings.playSounds = $0 }
                ))

                Toggle("Launch at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { setLaunchAtLogin($0) }
                ))

                if let loginItemError {
                    Text(loginItemError)
                        .font(.callout)
                        .foregroundStyle(.orange)
                }

                Stepper(
                    "Keep \(settings.historyLimit) dictations in history",
                    value: Binding(get: { settings.historyLimit }, set: { settings.historyLimit = $0 }),
                    in: 10 ... 1000,
                    step: 10
                )
            }

            Section("Permissions") {
                LabeledContent("Microphone") {
                    PermissionBadge(granted: permissions.microphoneGranted) {
                        Task { await permissions.requestMicrophone() }
                    }
                }
                LabeledContent("Accessibility") {
                    PermissionBadge(granted: permissions.accessibilityGranted) {
                        permissions.requestAccessibility()
                    }
                }
                LabeledContent("Hotkey") {
                    Text(controller.isHotkeyActive ? "Listening" : "Inactive")
                        .foregroundStyle(controller.isHotkeyActive ? .green : .orange)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            permissions.refresh()
            refreshInputDevices()
        }
    }

    private var systemDefaultLabel: String {
        guard let current = AudioInputDevices.systemDefault else {
            return "System Default"
        }
        return "System Default (\(current.name))"
    }

    private func refreshInputDevices() {
        inputDevices = AudioInputDevices.available
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            settings.launchAtLogin = enabled
            loginItemError = nil
        } catch {
            loginItemError = "Could not update the login item: \(error.localizedDescription)"
        }
    }
}

private struct PermissionBadge: View {
    let granted: Bool
    let action: () -> Void

    var body: some View {
        if granted {
            Label("Granted", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
        } else {
            Button("Grant\u{2026}", action: action)
        }
    }
}

// MARK: - Transcription

private struct TranscriptionSettings: View {
    @Environment(Settings.self) private var settings
    @Environment(DictationController.self) private var controller

    var body: some View {
        Form {
            Section("Engine") {
                Picker("Transcribe with", selection: Binding(
                    get: { settings.transcriptionEngine },
                    set: { engine in
                        settings.transcriptionEngine = engine
                        if engine == .whisperKit {
                            controller.preloadWhisperModel()
                        } else {
                            controller.unloadWhisperModel()
                        }
                    }
                )) {
                    ForEach(TranscriptionEngine.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }

                Picker("Language", selection: Binding(
                    get: { settings.language },
                    set: { settings.language = $0 }
                )) {
                    ForEach(LanguageCatalog.options, id: \.code) { option in
                        Text(option.name).tag(option.code)
                    }
                }
            }

            switch settings.transcriptionEngine {
            case .whisperKit:
                whisperSection
            case .openAI:
                Section("OpenAI") {
                    TextField("Model", text: Binding(
                        get: { settings.openAITranscriptionModel },
                        set: { settings.openAITranscriptionModel = $0 }
                    ))
                    APIKeyField(account: .openAI)
                }
            case .deepgram:
                Section("Deepgram") {
                    TextField("Model", text: Binding(
                        get: { settings.deepgramModel },
                        set: { settings.deepgramModel = $0 }
                    ))
                    APIKeyField(account: .deepgram)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var whisperSection: some View {
        Section("On-device model") {
            Picker("Model", selection: Binding(
                get: { settings.whisperModel },
                set: { settings.whisperModel = $0; controller.preloadWhisperModel() }
            )) {
                ForEach(WhisperModelCatalog.options, id: \.id) { option in
                    Text("\(option.name) \u{2014} \(option.note)").tag(option.id)
                }
            }

            LabeledContent("Status") {
                HStack(spacing: 8) {
                    if case let .loading(progress, _) = controller.whisperStatus.state, progress > 0, progress < 1 {
                        ProgressView(value: progress).frame(width: 90)
                    }
                    Text(controller.whisperStatus.summary)
                        .foregroundStyle(controller.whisperStatus.isReady ? .green : .secondary)
                }
            }

            HStack {
                Button("Load now") { controller.preloadWhisperModel() }
                Button("Unload") { controller.unloadWhisperModel() }
                Spacer()
                Button("Show model files") {
                    NSWorkspace.shared.open(AppPaths.modelsDirectory)
                }
            }

            Text("Models are downloaded from Hugging Face on first use and cached in Application Support. Audio never leaves this Mac with this engine.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

/// Reads and writes one Keychain-backed API key. The stored value is never
/// shown back; the field only reports whether a key is present.
private struct APIKeyField: View {
    let account: KeychainAccount

    @State private var entry: String = ""
    @State private var stored: Bool = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SecureField(account.displayName, text: $entry)
                Button("Save") { save() }
                    .disabled(entry.trimmingCharacters(in: .whitespaces).isEmpty)
                if stored {
                    Button("Remove") { remove() }
                }
            }
            HStack(spacing: 6) {
                Image(systemName: stored ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(stored ? .green : .orange)
                Text(message ?? (stored ? "Stored in your Keychain." : "No key saved yet."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .onAppear { stored = KeychainStore.has(account) }
    }

    private func save() {
        do {
            try KeychainStore.save(entry, for: account)
            entry = ""
            stored = KeychainStore.has(account)
            message = "Saved."
        } catch {
            message = error.localizedDescription
        }
    }

    private func remove() {
        do {
            try KeychainStore.delete(account)
            stored = false
            message = "Removed."
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: - Cleanup

private struct CleanupSettings: View {
    @Environment(Settings.self) private var settings

    var body: some View {
        Form {
            Section("AI cleanup") {
                Toggle("Clean up transcripts before inserting", isOn: Binding(
                    get: { settings.polishEnabled },
                    set: { settings.polishEnabled = $0 }
                ))

                Text("Removes filler words, applies your spoken corrections, and fixes punctuation. Turning this off inserts the raw transcript.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Model") {
                Picker("Provider", selection: Binding(
                    get: { settings.polishEngine },
                    set: { engine in
                        settings.polishEngine = engine
                        settings.polishModel = engine.defaultModel
                    }
                )) {
                    ForEach(PolishEngine.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                .disabled(!settings.polishEnabled)

                TextField("Model", text: Binding(
                    get: { settings.polishModel },
                    set: { settings.polishModel = $0 }
                ))
                .disabled(!settings.polishEnabled)

                APIKeyField(account: settings.polishEngine.keychainAccount)
                    .id(settings.polishEngine)
            }

            Section("Tone by app") {
                Text("SheepTune guesses a tone from the app you are typing into: casual for chat, formal for mail and documents, verbatim for terminals and editors. Add an override when the guess is wrong.")
                    .font(.callout)
                    .foregroundStyle(.secondary)

                ToneOverrideEditor()
            }
        }
        .formStyle(.grouped)
    }
}

private struct ToneOverrideEditor: View {
    @Environment(Settings.self) private var settings

    @State private var newBundleID: String = ""
    @State private var newTone: DictationTone = .casual

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(settings.appToneOverrides.sorted(by: { $0.key < $1.key }), id: \.key) { bundleID, tone in
                HStack {
                    Text(bundleID)
                        .font(.system(.callout, design: .monospaced))
                    Spacer()
                    Picker("", selection: Binding(
                        get: { tone },
                        set: { settings.appToneOverrides[bundleID] = $0 }
                    )) {
                        ForEach(DictationTone.allCases) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 120)
                    Button {
                        settings.appToneOverrides.removeValue(forKey: bundleID)
                    } label: {
                        Image(systemName: "minus.circle")
                    }
                    .buttonStyle(.borderless)
                }
            }

            HStack {
                TextField("Bundle identifier, e.g. com.tinyspeck.slackmacgap", text: $newBundleID)
                    .font(.system(.callout, design: .monospaced))
                Picker("", selection: $newTone) {
                    ForEach(DictationTone.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 120)
                Button("Add") {
                    let trimmed = newBundleID.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    settings.appToneOverrides[trimmed] = newTone
                    newBundleID = ""
                }
                .disabled(newBundleID.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            Button("Use the frontmost app") {
                if let bundleID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier {
                    newBundleID = bundleID
                }
            }
            .buttonStyle(.link)
            .font(.callout)
        }
    }
}

// MARK: - Dictionary

private struct DictionarySettings: View {
    @Environment(DictionaryStore.self) private var dictionary

    @State private var selection: Set<UUID> = []
    @State private var newTerm: String = ""
    @State private var newSoundsLike: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Names and jargon SheepTune should always spell your way. \"Sounds like\" entries are corrected into the term even when cleanup is off.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(16)

            Table(dictionary.terms, selection: $selection) {
                TableColumn("Term") { term in
                    Text(term.term)
                }
                TableColumn("Sounds like") { term in
                    TextField("", text: Binding(
                        get: { term.soundsLikeText },
                        set: { text in
                            var updated = term
                            updated.soundsLike = text.split(separator: ",").map {
                                $0.trimmingCharacters(in: .whitespaces)
                            }
                            dictionary.update(updated)
                        }
                    ))
                    .textFieldStyle(.plain)
                }
            }

            Divider()

            HStack {
                TextField("Term", text: $newTerm)
                    .frame(width: 160)
                TextField("Sounds like (comma separated)", text: $newSoundsLike)
                Button("Add") { add() }
                    .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                Button {
                    dictionary.remove(ids: selection)
                    selection = []
                } label: {
                    Image(systemName: "minus")
                }
                .disabled(selection.isEmpty)
            }
            .padding(12)
        }
    }

    private func add() {
        let variants = newSoundsLike.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        dictionary.add(term: newTerm, soundsLike: variants)
        newTerm = ""
        newSoundsLike = ""
    }
}
