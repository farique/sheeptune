import SwiftUI

/// First-run flow. Both permissions here are hard requirements, and macOS only
/// grants Accessibility through System Settings, so this walks the user there
/// and waits for the switch to flip.
struct OnboardingView: View {
    @Environment(PermissionsModel.self) private var permissions
    @Environment(DictationController.self) private var controller

    let onFinish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                PermissionRow(
                    title: "Microphone",
                    detail: "Records your voice while you hold the dictation key.",
                    granted: permissions.microphoneGranted,
                    actionTitle: "Allow"
                ) {
                    Task { await permissions.requestMicrophone() }
                }

                PermissionRow(
                    title: "Accessibility",
                    detail: "Lets SheepTune see the dictation key and type text into other apps.",
                    granted: permissions.accessibilityGranted,
                    actionTitle: "Open Settings"
                ) {
                    permissions.requestAccessibility()
                }

                if !permissions.accessibilityGranted {
                    Text("In System Settings, turn on SheepTune under Privacy & Security \u{203A} Accessibility. This window updates on its own once you do.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(20)

            Divider()

            footer
        }
        .frame(width: 480)
        .onAppear {
            permissions.refresh()
            permissions.startPolling()
        }
        .onDisappear {
            permissions.stopPolling()
        }
        .onChange(of: permissions.allGranted) { _, granted in
            if granted { controller.applySettings() }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "waveform")
                .font(.system(size: 34, weight: .regular))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 6) {
                Text("SheepTune")
                    .font(.title2.weight(.semibold))
                Text("Hold a key, talk, let go. Your words land as clean text in whatever app you were already typing in.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(20)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if permissions.allGranted {
                Label("Hold Right Option anywhere and start talking.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.callout)
            }

            HStack {
                Button("Open Settings\u{2026}") {
                    WindowManager.shared.showSettings()
                }
                Spacer()
                Button(permissions.allGranted ? "Start dictating" : "Skip for now") {
                    onFinish()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
    }
}

private struct PermissionRow: View {
    let title: String
    let detail: String
    let granted: Bool
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 18))
                .foregroundStyle(granted ? .green : .secondary)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if granted {
                Text("Granted")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                Button(actionTitle, action: action)
            }
        }
    }
}
