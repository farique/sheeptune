import AppKit
import SwiftUI

@main
struct SheepTuneApp: App {
    @State private var controller = DictationController()

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuContentView()
                .environment(Settings.shared)
                .environment(PermissionsModel.shared)
                .environment(HistoryStore.shared)
                .environment(controller)
        } label: {
            HStack(spacing: 4) {
                Image("MenuBarSheep")
                    .renderingMode(.template)
                if let menuBarStatusSymbol {
                    Image(systemName: menuBarStatusSymbol)
                }
            }
                .accessibilityLabel("SheepTune")
                .accessibilityValue(controller.phase.label)
                .task {
                    WindowManager.shared.controller = controller
                    controller.start()
                    WindowManager.shared.showOnboardingIfNeeded()
                }
        }
        .menuBarExtraStyle(.menu)
    }

    private var menuBarStatusSymbol: String? {
        switch controller.phase {
        case .idle: nil
        case .listening: "mic.fill"
        case .transcribing, .polishing, .inserting: "ellipsis"
        case .error: "exclamationmark.circle.fill"
        }
    }
}

/// A `MenuBarExtra`-only app still needs a delegate to stay alive with no
/// windows open and to keep itself out of the Dock and app switcher.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationWillTerminate(_ notification: Notification) {
        PermissionsModel.shared.stopPolling()
    }
}
