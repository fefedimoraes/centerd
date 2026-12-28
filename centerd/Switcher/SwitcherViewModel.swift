import AppKit
import CoreGraphics
import Foundation
import Observation

/// A single row displayed inside the switcher HUD.
public struct SwitcherRowItem: Identifiable, Equatable {
    public let id: CGWindowID
    public let title: String
    public let isCurrentWindow: Bool
    public let isMinimized: Bool

    public init(id: CGWindowID, title: String, isCurrentWindow: Bool, isMinimized: Bool) {
        self.id = id
        self.title = title
        self.isCurrentWindow = isCurrentWindow
        self.isMinimized = isMinimized
    }
}

/// `@Observable` view model driving `SwitcherView`. Mutated exclusively by `SwitcherController`.
@MainActor
@Observable
public final class SwitcherViewModel {
    public var appName: String = ""
    public var appIcon: NSImage?
    public var items: [SwitcherRowItem] = []
    public var totalWindowCount: Int = 0
    public var selection: Int = 0
    public var filterQuery: String = ""
    public var isFilterPinned: Bool = false
    public var pickerConfig: PickerUIConfig = PickerUIConfig()

    public init() {}
}
