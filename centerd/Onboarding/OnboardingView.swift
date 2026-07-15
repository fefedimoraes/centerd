import Combine
import SwiftUI

/// Observable state for the first-run onboarding window. `AppDelegate` refreshes the granted flags
/// as it polls permissions, and wires the closures to the permission and settings actions.
@MainActor
public final class OnboardingViewModel: ObservableObject {

    @Published var accessibilityGranted = false
    @Published var inputMonitoringGranted = false

    var allGranted: Bool { accessibilityGranted && inputMonitoringGranted }

    /// Requests the given permission (system prompt + opens System Settings).
    var onGrant: ((Permission) -> Void)?
    /// Opens the app's own Settings window.
    var onOpenSettings: (() -> Void)?
    /// Dismisses the onboarding window.
    var onClose: (() -> Void)?

    func granted(_ permission: Permission) -> Bool {
        switch permission {
        case .accessibility: return accessibilityGranted
        case .inputMonitoring: return inputMonitoringGranted
        }
    }
}

struct OnboardingView: View {

    @ObservedObject var model: OnboardingViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            header

            VStack(spacing: 12) {
                ForEach(Permission.allCases, id: \.self) { permission in
                    permissionRow(permission)
                }
            }

            if !model.allGranted {
                Label(
                    "When System Settings opens, switch centerd on in the list — this window updates automatically.",
                    systemImage: "info.circle"
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Divider()

            footer
        }
        .padding(24)
        .frame(width: 460)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "rectangle.center.inset.filled")
                .font(.system(size: 34))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text("Welcome to centerd")
                    .font(.title2.weight(.semibold))
                Text("Jump straight to any app with a keyboard shortcut. Grant these two permissions and centerd starts working immediately — no restart needed.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func permissionRow(_ permission: Permission) -> some View {
        let isGranted = model.granted(permission)
        return HStack(spacing: 12) {
            Image(systemName: isGranted ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(isGranted ? Color.green : Color.orange)

            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title).font(.headline)
                Text(permission.explanation)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if isGranted {
                Text("Granted")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.green)
            } else {
                Button("Grant…") { model.onGrant?(permission) }
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
    }

    private var footer: some View {
        HStack {
            if model.allGranted {
                Label("centerd is active", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                    .font(.subheadline.weight(.medium))
            } else {
                Text("Waiting for permissions…")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }

            Spacer()

            Button("Open Settings") { model.onOpenSettings?() }
            Button(model.allGranted ? "Done" : "Close") { model.onClose?() }
                .keyboardShortcut(.defaultAction)
        }
    }

}
