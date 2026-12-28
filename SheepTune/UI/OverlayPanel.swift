import AppKit
import SwiftUI

/// A small always-on-top pill near the bottom of the active screen showing what
/// SheepTune is doing.
///
/// It lives in a non-activating `NSPanel` so that showing it never takes focus
/// away from the app the user is dictating into.
@MainActor
final class OverlayController {
    private var panel: NSPanel?

    /// The pill's contents come from `controller.phase`, so showing it is the
    /// only thing callers need to do, whatever the phase.
    func show(controller: DictationController) {
        let panel = ensurePanel(controller: controller)
        reposition(panel)
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
    }

    private func ensurePanel(controller: DictationController) -> NSPanel {
        if let panel { return panel }

        let panel = NonActivatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: OverlayView.panelWidth, height: OverlayView.panelHeight),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.contentView = NSHostingView(rootView: OverlayView(controller: controller))
        self.panel = panel
        return panel
    }

    private func reposition(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
            ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let origin = NSPoint(
            x: visible.midX - OverlayView.panelWidth / 2,
            y: visible.minY + 96 - OverlayView.shadowMargin
        )
        panel.setFrame(NSRect(origin: origin, size: NSSize(width: OverlayView.panelWidth, height: OverlayView.panelHeight)), display: false)
    }
}

/// `.borderless` panels refuse key status by default, which would swallow the
/// user's typing; this keeps the panel purely decorative.
private final class NonActivatingPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

struct OverlayView: View {
    static let maxPillWidth: CGFloat = 320
    static let pillHeight: CGFloat = 52
    /// The panel is padded beyond the pill so the shadow isn't clipped.
    static let shadowMargin: CGFloat = 24
    static let panelWidth = maxPillWidth + shadowMargin * 2
    static let panelHeight = pillHeight + shadowMargin * 2

    let controller: DictationController

    var body: some View {
        pill
            .frame(maxWidth: Self.maxPillWidth)
            .animation(.easeOut(duration: 0.15), value: title)
            .frame(width: Self.panelWidth, height: Self.panelHeight)
    }

    private var pill: some View {
        HStack(spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if case .listening = controller.phase {
                    LevelMeter(level: controller.level)
                } else if case let .error(message) = controller.phase {
                    Text(message)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                } else {
                    Text(subtitle)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: Self.pillHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
    }

    private var icon: some View {
        Group {
            switch controller.phase {
            case .listening:
                Image(systemName: "waveform")
                    .foregroundStyle(.red)
            case .transcribing, .polishing, .inserting:
                ProgressView()
                    .controlSize(.small)
            case .error:
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
            case .idle:
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        }
        .font(.system(size: 16, weight: .semibold))
        .frame(width: 20)
    }

    private var title: String {
        switch controller.phase {
        case .idle: "Done"
        case .listening: "Listening"
        case .transcribing: "Transcribing"
        case .polishing: "Polishing"
        case .inserting: "Inserting"
        case .error: "SheepTune"
        }
    }

    private var subtitle: String {
        switch controller.phase {
        case .listening: "Release to insert"
        case .transcribing: "Turning speech into text"
        case .polishing: "Cleaning up"
        default: ""
        }
    }
}

/// Twelve bars driven off the smoothed RMS level, so silence is visibly
/// different from speech.
struct LevelMeter: View {
    let level: Float

    private let barCount = 12

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0 ..< barCount, id: \.self) { index in
                let threshold = Float(index + 1) / Float(barCount)
                RoundedRectangle(cornerRadius: 1)
                    .fill(scaled >= threshold ? Color.red : Color.secondary.opacity(0.25))
                    .frame(width: 3, height: height(for: index))
            }
        }
        .frame(height: 12, alignment: .center)
        .animation(.linear(duration: 0.08), value: level)
    }

    /// The raw RMS of speech sits well below 1, so boost it into a usable range.
    private var scaled: Float {
        min(1, level * 8)
    }

    private func height(for index: Int) -> CGFloat {
        let middle = Double(barCount - 1) / 2
        let distance = abs(Double(index) - middle) / middle
        return 5 + (1 - distance) * 7
    }
}
