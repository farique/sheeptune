import AVFoundation
import AppKit
import ApplicationServices
import Observation

/// Tracks the two permissions SheepTune cannot work without: Microphone (to
/// record) and Accessibility (to watch for the hotkey and to write text into
/// other apps).
@Observable
final class PermissionsModel {
    static let shared = PermissionsModel()

    var microphoneGranted: Bool = false
    var accessibilityGranted: Bool = false

    private var pollTask: Task<Void, Never>?

    init() {
        refresh()
    }

    var allGranted: Bool { microphoneGranted && accessibilityGranted }

    func refresh() {
        microphoneGranted = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        accessibilityGranted = AXIsProcessTrusted()
    }

    /// Shows the system microphone prompt the first time; afterwards the status
    /// only changes via System Settings, so we just re-read it.
    func requestMicrophone() async {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        } else if AVCaptureDevice.authorizationStatus(for: .audio) == .denied {
            openMicrophoneSettings()
        }
        refresh()
    }

    /// Adds SheepTune to the Accessibility list and opens the pane. macOS never
    /// grants this programmatically, so we poll until the user flips the switch.
    func requestAccessibility() {
        // The constant `kAXTrustedCheckOptionPrompt` is an unsafe global, so use
        // its documented value directly.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(options)
        accessibilityGranted = trusted
        if !trusted {
            openAccessibilitySettings()
            startPolling()
        }
    }

    func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func openMicrophoneSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
    }

    /// Watches for the user granting Accessibility while the app stays running.
    /// There is no notification for this, so polling is the only option.
    func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                refresh()
                if allGranted {
                    stopPolling()
                    return
                }
            }
        }
    }

    func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func open(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }
}
