import AppKit
import Combine
import SwiftUI

/// Observable state for the command palette. The controller owns filtering/ranking and pushes the
/// already-filtered `items` here; the view is a pure render of this state (themed via `appearance`).
@MainActor
final class PaletteViewModel: ObservableObject {

    struct Item: Identifiable, Equatable {
        let id: CGWindowID
        let pid: pid_t
        let windowTitle: String
        let appName: String
        let icon: NSImage?
        let bounds: CGRect?
        /// The owning app's bundle id, for the "Most used" sort order. Not part of visual identity.
        var bundleId: String? = nil

        static func == (a: Item, b: Item) -> Bool {
            a.id == b.id && a.windowTitle == b.windowTitle && a.appName == b.appName
        }
    }

    @Published var query = ""
    @Published var items: [Item] = []
    @Published var selection = 0
    @Published var appearance: Appearance = .default
    @Published var isPresented = false
    @Published var isLoading = false
}
