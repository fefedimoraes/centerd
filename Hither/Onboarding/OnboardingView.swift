import Combine
import SwiftUI

/// Observable state for the first-run onboarding window. `AppDelegate` refreshes the granted flags
/// as it polls permissions, and wires the closures to the permission and settings actions.
@MainActor
public final class OnboardingViewModel: ObservableObject {

    @Published var accessibilityGranted = false

    var allGranted: Bool { accessibilityGranted }

    /// Requests the given permission: the system prompt on the first click, a deep link to the
    /// permission's System Settings pane on any later click (the prompt only ever shows once per app).
    var onGrant: ((Permission) -> Void)?
    /// Opens Hither's own Settings window (NOT System Settings).
    var onOpenSettings: (() -> Void)?
    /// Dismisses the onboarding window.
    var onClose: (() -> Void)?

    func granted(_ permission: Permission) -> Bool {
        switch permission {
        case .accessibility: return accessibilityGranted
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

            // Always rendered (never conditionally inserted) so the window — sized once from its
            // fitting height — doesn't leave dead space when the granted state removes a line. The copy
            // switches on `allGranted` instead.
            Label(
                model.allGranted
                    ? "You're all set — Hither is running in your menu bar. Close this window whenever you like."
                    : "When System Settings opens, switch Hither on in the list — this window updates automatically.",
                systemImage: model.allGranted ? "checkmark.circle" : "info.circle"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)

            Divider()

            footer
        }
        .padding(24)
        .frame(width: 460)
    }

    private var header: some View {
        HStack(spacing: 14) {
            // The shared brand mark (nested-windows glyph on the app-icon gradient), matching the
            // menu-bar icon and the menu dropdown so onboarding leads with the same identity.
            BrandTile(size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text("Welcome to Hither")
                    .font(.title2.weight(.semibold))
                Text("Jump straight to any app with a keyboard shortcut. Grant Accessibility and Hither starts working immediately — no restart needed.")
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
                    .buttonStyle(.primaryGradient)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.lg, style: .continuous)
                .fill(DesignSystem.Colors.fill))
    }

    private var footer: some View {
        HStack {
            if model.allGranted {
                Label("Hither is active", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
                    .font(.subheadline.weight(.medium))
            } else {
                Text("Waiting for permissions…")
                    .foregroundStyle(.secondary)
                    .font(.subheadline)
            }

            Spacer()

            // Opening Settings dismisses the setup box too — the user has moved on from onboarding, so
            // leaving it stacked behind the Settings window is clutter. "Hither Settings" (not just
            // "Settings") because the grant flow ALSO surfaces an "Open Settings" that means System
            // Settings — the two must not read identically.
            Button("Open Hither Settings") {
                model.onOpenSettings?()
                model.onClose?()
            }
            Button(model.allGranted ? "Done" : "Close") { model.onClose?() }
                .buttonStyle(.primaryGradient)
                .keyboardShortcut(.defaultAction)
        }
    }

}
