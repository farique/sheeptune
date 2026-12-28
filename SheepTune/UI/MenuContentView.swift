import AppKit
import SwiftUI

/// The menu bar dropdown. Kept to status plus the handful of actions worth
/// reaching without opening Settings.
struct MenuContentView: View {
    @Environment(Settings.self) private var settings
    @Environment(PermissionsModel.self) private var permissions
    @Environment(HistoryStore.self) private var history
    @Environment(DictationController.self) private var controller

    var body: some View {
        Text(statusLine)

        if !permissions.allGranted {
            Button("Finish setup\u{2026}") { WindowManager.shared.showOnboarding() }
        }

        if let warning = controller.warning {
            Divider()
            Text(warning)
            Button("Open cleanup settings\u{2026}") {
                WindowManager.shared.showSettings(initialTab: .cleanup)
            }
        }

        Divider()

        Text("Hold \(settings.pushToTalkKey.displayName) to dictate")
        if settings.toggleShortcutEnabled {
            Text("\u{2303}\u{2325}D toggles hands-free")
        }

        Divider()

        Toggle("Clean up with AI", isOn: Binding(
            get: { settings.polishEnabled },
            set: { settings.polishEnabled = $0 }
        ))

        Divider()

        if let last = controller.lastText, !last.isEmpty {
            Button("Copy last dictation") {
                TextInserter.copyToClipboard(last)
            }
            Text(last.prefix(60) + (last.count > 60 ? "\u{2026}" : ""))
        }

        Button("History\u{2026}") { WindowManager.shared.showHistory() }

        Divider()

        Text("\(history.wordsThisWeek) words this week")
        Text("\(history.totalWords) words all time")

        Divider()

        Button("Settings\u{2026}") { WindowManager.shared.showSettings() }
            .keyboardShortcut(",")
        Button("Quit SheepTune") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        if !permissions.allGranted {
            return "Setup incomplete"
        }
        if !controller.isHotkeyActive {
            return "Hotkey inactive"
        }
        switch settings.transcriptionEngine {
        case .whisperKit:
            return "On-device \u{2014} \(controller.whisperStatus.summary)"
        case .openAI, .deepgram:
            return "\(settings.transcriptionEngine.displayName) \u{2014} \(controller.phase.label)"
        }
    }
}
