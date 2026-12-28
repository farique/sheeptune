import AppKit
import ApplicationServices

/// Where the dictated text should land. Captured *before* recording starts,
/// because showing the overlay or waiting on the network can change what is
/// frontmost.
struct DictationTarget {
    var bundleID: String?
    var appName: String?
    var processID: pid_t?
    /// The focused text element at capture time, if the app exposes one.
    var element: AXUIElement?

    var isKnown: Bool { processID != nil }
}

/// Reads the frontmost app and its focused UI element through the Accessibility
/// API.
enum FocusTracker {
    static func currentTarget() -> DictationTarget {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return DictationTarget()
        }

        var target = DictationTarget(
            bundleID: app.bundleIdentifier,
            appName: app.localizedName,
            processID: app.processIdentifier,
            element: nil
        )

        guard AXIsProcessTrusted() else { return target }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        var focused: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(appElement, kAXFocusedUIElementAttribute as CFString, &focused)
        if status == .success, let element = focused as! AXUIElement? {
            target.element = element
        }
        return target
    }

    /// True when the element accepts programmatic text edits, which lets us skip
    /// the clipboard path.
    static func isEditable(_ element: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        let status = AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable)
        return status == .success && settable.boolValue
    }
}

/// How much liberty the polish step should take, inferred from the target app.
enum DictationTone: String, Codable, CaseIterable, Identifiable {
    /// Email and documents: complete sentences, no slang.
    case formal
    /// Chat and messaging: contractions, light punctuation.
    case casual
    /// Terminals, editors, password fields: transcribe faithfully.
    case verbatim

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .formal: "Formal"
        case .casual: "Casual"
        case .verbatim: "Verbatim"
        }
    }

    static func `default`(forBundleID bundleID: String?) -> DictationTone {
        guard let bundleID else { return .casual }
        if verbatimApps.contains(bundleID) { return .verbatim }
        if formalApps.contains(bundleID) { return .formal }
        return .casual
    }

    /// Editors and terminals, where reflowing text or inventing punctuation does
    /// more harm than good.
    private static let verbatimApps: Set<String> = [
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.mitchellh.ghostty",
        "co.zeit.hyper",
        "com.microsoft.VSCode",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.apple.dt.Xcode",
        "com.sublimetext.4",
        "com.jetbrains.intellij",
        "org.vim.MacVim",
    ]

    private static let formalApps: Set<String> = [
        "com.apple.mail",
        "com.microsoft.Outlook",
        "com.google.Chrome.app.Default", // Gmail as an installed web app
        "com.apple.Pages",
        "com.microsoft.Word",
        "com.apple.Notes",
        "notion.id",
        "md.obsidian",
    ]
}
