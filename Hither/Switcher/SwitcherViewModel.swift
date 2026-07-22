import Combine
import SwiftUI

/// A single selectable row in the switcher.
public struct SwitcherItem: Identifiable {
    public let id: CGWindowID
    let title: String
}

/// Observable state backing the switcher UI. Mutated by `SwitcherController` on the main actor;
/// the SwiftUI view is a pure function of this state.
@MainActor
public final class SwitcherViewModel: ObservableObject {

    @Published var appName: String = ""
    @Published var appIcon: Image?
    @Published var items: [SwitcherItem] = []
    @Published var selection: Int = 0

    /// The window that is currently active/frontmost, marked in the list as "current".
    @Published var currentWindowId: CGWindowID?

    /// Cosmetic settings applied to the HUD (scale, theme, truncation).
    @Published var appearance: Appearance = .default

    /// Drives the HUD entrance/exit animation. The panel flips this (rather than `SwitcherView`
    /// owning `@State`) because the hosting view is reused across shows, so `onAppear` fires only
    /// once. `false` = collapsed + transparent; `true` = settled. `SwitcherView` springs on change.
    @Published var isPresented: Bool = false

    /// Height budget for the whole card on the destination screen. The controller sets this BEFORE
    /// the panel's first layout (the value must be in place when the fresh hosting view measures
    /// itself, not one tick later); the view derives its list cap from it. Very large by default so
    /// the settings preview and prewarm never scroll.
    @Published var maxPanelHeight: CGFloat = 10_000

}
