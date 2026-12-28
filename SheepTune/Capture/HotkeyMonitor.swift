import AppKit
import CoreGraphics

/// Watches the whole system for the dictation hotkeys using a `CGEventTap`.
///
/// A tap is used rather than `NSEvent.addGlobalMonitorForEvents` because we need
/// key-*up* for a held modifier and the ability to swallow Escape while a
/// dictation is in flight. This requires the Accessibility permission.
final class HotkeyMonitor {
    enum Signal {
        case pushToTalkBegan
        case pushToTalkEnded
        case toggle
        case cancel
    }

    /// Holds shorter than this are treated as an accidental tap of the modifier.
    static let minimumHoldDuration: TimeInterval = 0.15

    var onSignal: ((Signal) -> Void)?

    /// Set by the controller so Escape is only swallowed while dictating.
    var isDictating: Bool = false

    private(set) var isRunning = false
    private var pushToTalkKey: PushToTalkKey
    private var toggleEnabled: Bool

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var holdStartedAt: Date?

    init(pushToTalkKey: PushToTalkKey, toggleEnabled: Bool) {
        self.pushToTalkKey = pushToTalkKey
        self.toggleEnabled = toggleEnabled
    }

    func configure(pushToTalkKey: PushToTalkKey, toggleEnabled: Bool) {
        self.pushToTalkKey = pushToTalkKey
        self.toggleEnabled = toggleEnabled
        holdStartedAt = nil
    }

    @discardableResult
    func start() -> Bool {
        guard !isRunning else { return true }
        guard AXIsProcessTrusted() else { return false }

        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: hotkeyTapCallback,
            userInfo: refcon
        ) else { return false }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.tap = tap
        runLoopSource = source
        isRunning = true
        return true
    }

    func stop() {
        guard isRunning else { return }
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        runLoopSource = nil
        tap = nil
        isRunning = false
        holdStartedAt = nil
    }

    /// Re-arms the tap after macOS disables it (which it does if our callback is
    /// ever too slow to return).
    fileprivate func reenable() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// - Returns: `true` when the event should be swallowed.
    ///
    /// Takes the key code and flags rather than the `CGEvent` itself, because
    /// `CGEvent` is not `Sendable` and the tap callback is not main-isolated.
    fileprivate func handle(type: CGEventType, keyCode: Int64, flags: CGEventFlags) -> Bool {
        switch type {
        case .flagsChanged:
            handleFlagsChanged(keyCode: keyCode, flags: flags)
            return false
        case .keyDown:
            return handleKeyDown(keyCode: keyCode, flags: flags)
        default:
            return false
        }
    }

    private func handleFlagsChanged(keyCode: Int64, flags: CGEventFlags) {
        guard keyCode == pushToTalkKey.keyCode else { return }

        let isDown = flags.contains(pushToTalkKey.flag)
        if isDown {
            guard holdStartedAt == nil else { return }
            holdStartedAt = Date()
            onSignal?(.pushToTalkBegan)
        } else {
            guard let startedAt = holdStartedAt else { return }
            holdStartedAt = nil
            if Date().timeIntervalSince(startedAt) < Self.minimumHoldDuration {
                onSignal?(.cancel)
            } else {
                onSignal?(.pushToTalkEnded)
            }
        }
    }

    private func handleKeyDown(keyCode: Int64, flags: CGEventFlags) -> Bool {
        if keyCode == KeyCode.escape, isDictating {
            onSignal?(.cancel)
            return true
        }

        guard toggleEnabled, keyCode == KeyCode.d else { return false }
        let modifiers = flags.intersection([.maskControl, .maskAlternate, .maskCommand, .maskShift])
        guard modifiers == [.maskControl, .maskAlternate] else { return false }
        onSignal?(.toggle)
        return true
    }

    private enum KeyCode {
        static let escape: Int64 = 53
        static let d: Int64 = 2
    }
}

extension PushToTalkKey {
    /// Virtual key code reported in `flagsChanged` for this modifier.
    var keyCode: Int64 {
        switch self {
        case .rightOption: 61
        case .leftOption: 58
        case .rightCommand: 54
        case .fn: 63
        }
    }

    var flag: CGEventFlags {
        switch self {
        case .rightOption, .leftOption: .maskAlternate
        case .rightCommand: .maskCommand
        case .fn: .maskSecondaryFn
        }
    }
}

/// C-compatible trampoline. The tap is installed on the main run loop, so the
/// callback always lands on the main thread, which is what makes
/// `assumeIsolated` sound here.
private nonisolated func hotkeyTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    refcon: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let refcon else { return Unmanaged.passUnretained(event) }
    let monitor = Unmanaged<HotkeyMonitor>.fromOpaque(refcon).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        MainActor.assumeIsolated { monitor.reenable() }
        return Unmanaged.passUnretained(event)
    }

    // Read what we need off the event here; `CGEvent` cannot cross into the
    // main actor.
    let keyCode = Int64(event.getIntegerValueField(.keyboardEventKeycode))
    let flags = event.flags
    let swallow = MainActor.assumeIsolated {
        monitor.handle(type: type, keyCode: keyCode, flags: flags)
    }
    return swallow ? nil : Unmanaged.passUnretained(event)
}
