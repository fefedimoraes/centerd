import SwiftUI

/// Guided first-run onboarding view with live Accessibility permission monitoring and
/// drag-and-drop installation into System Settings — no restart required.
struct OnboardingView: View {

    let permissionManager: PermissionManager
    let onOpenSettings: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header

            Divider()

            accessibilitySection

            if permissionManager.needsInputMonitoringFallback {
                inputMonitoringFallbackSection
            }

            statusBanner

            Spacer(minLength: 0)

            footer
        }
        .padding(24)
        .frame(width: 520, alignment: .topLeading)
        .onAppear {
            permissionManager.checkNow()
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to centerd")
                    .font(.title2.weight(.semibold))
                Text("Grant Accessibility permission so centerd can listen for your shortcuts, list windows across Spaces, and center your cursor.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var accessibilitySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Accessibility Permission", systemImage: "hand.raised.fill")
                    .font(.headline)
                Spacer()
                permissionBadge(granted: permissionManager.accessibilityGranted)
            }

            VStack(alignment: .leading, spacing: 6) {
                stepRow(number: "1", text: "Open Accessibility in System Settings.")
                stepRow(number: "2", text: "Drag centerd below into the list (or enable its toggle if already listed).")
                stepRow(number: "3", text: "centerd activates automatically — no restart needed.")
            }
            .font(.callout)
            .foregroundStyle(.secondary)

            DraggableAppTile(subtitle: "Drag and drop onto System Settings → Accessibility")

            HStack(spacing: 10) {
                Button("Open Accessibility Settings") {
                    permissionManager.openAccessibilitySettings()
                }
                .buttonStyle(.borderedProminent)

                Button("Reveal in Finder") {
                    permissionManager.revealAppInFinder()
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var inputMonitoringFallbackSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()

            HStack {
                Label("Input Monitoring (Fallback)", systemImage: "keyboard.badge.eye")
                    .font(.headline)
                Spacer()
                permissionBadge(granted: permissionManager.tapArmed)
            }

            Text("Accessibility is granted, but macOS blocked the global shortcut listener. Drag centerd into Input Monitoring as well:")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            DraggableAppTile(subtitle: "Drag and drop onto System Settings → Input Monitoring")

            Button("Open Input Monitoring Settings") {
                permissionManager.openInputMonitoringSettings()
            }
            .buttonStyle(.bordered)
        }
    }

    private var statusBanner: some View {
        HStack(spacing: 10) {
            if permissionManager.isReady {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ready — Shortcuts Are Active")
                        .font(.callout.weight(.semibold))
                    Text("centerd is live in your menu bar. Open Settings to bind your favorite apps.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                ProgressView()
                    .controlSize(.small)
                Text("Waiting for permission… centerd will activate automatically as soon as you grant access.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(permissionManager.isReady ? Color.green.opacity(0.1) : Color.secondary.opacity(0.08))
        )
    }

    private var footer: some View {
        HStack {
            if !permissionManager.isReady {
                Button("Check Now") {
                    permissionManager.checkNow()
                }
            }
            Spacer()
            if permissionManager.isReady {
                Button("Done") {
                    onDismiss()
                }
                Button("Open Settings") {
                    onDismiss()
                    onOpenSettings()
                }
                .buttonStyle(.borderedProminent)
            } else {
                Button("Continue Later") {
                    onDismiss()
                }
            }
        }
    }

    private func stepRow(number: String, text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(number)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 18, height: 18)
                .background(Circle().fill(Color.accentColor.opacity(0.15)))
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func permissionBadge(granted: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: granted ? "checkmark.circle.fill" : "clock.fill")
            Text(granted ? "Granted" : "Required")
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(granted ? .green : .orange)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule().fill((granted ? Color.green : Color.orange).opacity(0.14))
        )
    }
}
