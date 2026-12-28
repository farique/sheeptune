import AppKit
import ApplicationServices
import CoreGraphics

/// Writes dictated text into whatever app was focused when recording started.
///
/// The Accessibility path is preferred because it leaves the clipboard alone.
/// Many apps (Electron, terminals, most browsers) do not implement a settable
/// `AXSelectedText`, so we fall back to a synthetic paste and then restore the
/// previous clipboard contents.
enum TextInserter {
    enum Method {
        case accessibility
        case paste
        case clipboardOnly
    }

    @discardableResult
    static func insert(_ text: String, into target: DictationTarget) async -> Method {
        guard !text.isEmpty else { return .clipboardOnly }

        if let element = target.element, FocusTracker.isEditable(element) {
            if setSelectedText(text, on: element) {
                return .accessibility
            }
        }

        guard AXIsProcessTrusted() else {
            copyToClipboard(text)
            return .clipboardOnly
        }

        await paste(text, into: target)
        return .paste
    }

    private static func setSelectedText(_ text: String, on element: AXUIElement) -> Bool {
        let status = AXUIElementSetAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            text as CFTypeRef
        )
        return status == .success
    }

    /// Puts the text on the pasteboard, sends Command-V to the target app, then
    /// puts the old contents back.
    private static func paste(_ text: String, into target: DictationTarget) async {
        let pasteboard = NSPasteboard.general
        let saved = PasteboardBackup(capturing: pasteboard)

        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)

        // Re-focusing matters when the overlay or a settings window stole focus.
        if let pid = target.processID,
           let app = NSRunningApplication(processIdentifier: pid),
           !app.isActive {
            app.activate()
            try? await Task.sleep(for: .milliseconds(120))
        }

        sendCommandV(to: target.processID)

        // Long enough for the target app to service the paste before we swap the
        // clipboard back out from under it.
        try? await Task.sleep(for: .milliseconds(350))
        saved.restore(to: pasteboard)
    }

    private static func sendCommandV(to pid: pid_t?) {
        guard let source = CGEventSource(stateID: .combinedSessionState) else { return }
        // Suppress our own tap so the synthetic keystrokes cannot re-trigger a
        // hotkey.
        source.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents],
            state: .eventSuppressionStateSuppressionInterval
        )

        let vKeyCode: CGKeyCode = 9
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: vKeyCode, keyDown: false)
        else { return }
        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        if let pid {
            keyDown.postToPid(pid)
            keyUp.postToPid(pid)
        } else {
            keyDown.post(tap: .cgAnnotatedSessionEventTap)
            keyUp.post(tap: .cgAnnotatedSessionEventTap)
        }
    }

    static func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

}

/// A copy of every representation on a pasteboard, so a synthetic paste can put
/// the user's clipboard back exactly as it was.
///
/// `NSPasteboardItem`s cannot be re-written to a pasteboard once they have been
/// read from one, so the data has to be copied out per type.
struct PasteboardBackup {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    init(capturing pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            var stored: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    stored[type] = data
                }
            }
            return stored
        }
        .filter { !$0.isEmpty }
    }

    var isEmpty: Bool { items.isEmpty }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        guard !items.isEmpty else { return }
        pasteboard.writeObjects(items.map { stored in
            let item = NSPasteboardItem()
            for (type, data) in stored {
                item.setData(data, forType: type)
            }
            return item
        })
    }
}
