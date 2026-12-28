import AppKit
import SwiftUI

/// Owns SheepTune's auxiliary windows.
///
/// SwiftUI's `Window` scenes cannot be opened from outside a view's
/// environment, which a menu bar app needs to do (from the delegate, from the
/// overlay, from an error). Hosting the SwiftUI views in `NSWindow`s directly
/// keeps that simple and lets each window be reused rather than duplicated.
@MainActor
final class WindowManager {
    static let shared = WindowManager()

    /// Set once at launch so hosted views can reach the controller.
    var controller: DictationController?

    private var settingsWindow: NSWindow?
    private var historyWindow: NSWindow?
    private var onboardingWindow: NSWindow?

    private static let hasOnboardedKey = "hasCompletedOnboarding"

    func showSettings(initialTab: SettingsTab = .general) {
        guard let controller else { return }
        if let settingsWindow {
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let view = SettingsView(initialTab: initialTab)
            .environment(Settings.shared)
            .environment(PermissionsModel.shared)
            .environment(DictionaryStore.shared)
            .environment(HistoryStore.shared)
            .environment(controller)

        let window = makeWindow(title: "SheepTune Settings", size: NSSize(width: 640, height: 540), content: view)
        window.onClose = { [weak self] in self?.settingsWindow = nil }
        settingsWindow = window
        present(window)
    }

    func showHistory() {
        if let historyWindow {
            historyWindow.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let view = HistoryView()
            .environment(HistoryStore.shared)
            .environment(Settings.shared)

        let window = makeWindow(title: "Dictation History", size: NSSize(width: 620, height: 520), content: view)
        window.onClose = { [weak self] in self?.historyWindow = nil }
        historyWindow = window
        present(window)
    }

    func showOnboarding() {
        guard let controller else { return }
        if let onboardingWindow {
            onboardingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let view = OnboardingView(onFinish: { [weak self] in
            Self.markOnboarded()
            self?.onboardingWindow?.close()
        })
        .environment(PermissionsModel.shared)
        .environment(controller)

        let window = makeWindow(title: "Welcome to SheepTune", size: NSSize(width: 480, height: 520), content: view)
        window.onClose = { [weak self] in self?.onboardingWindow = nil }
        onboardingWindow = window
        present(window)
    }

    /// Shown on a first run, and on any later launch where a required
    /// permission has been revoked.
    func showOnboardingIfNeeded() {
        let onboarded = UserDefaults.standard.bool(forKey: Self.hasOnboardedKey)
        PermissionsModel.shared.refresh()
        guard !onboarded || !PermissionsModel.shared.allGranted else { return }
        showOnboarding()
    }

    static func markOnboarded() {
        UserDefaults.standard.set(true, forKey: hasOnboardedKey)
    }

    private func makeWindow<Content: View>(title: String, size: NSSize, content: Content) -> ManagedWindow {
        let window = ManagedWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: content)
        window.setContentSize(size)
        window.center()
        return window
    }

    private func present(_ window: NSWindow) {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

/// An `NSWindow` that reports its own close so `WindowManager` can drop the
/// reference and rebuild fresh state next time.
private final class ManagedWindow: NSWindow, NSWindowDelegate {
    var onClose: (() -> Void)?

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        delegate = self
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
