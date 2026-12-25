import Foundation
import Observation

/// State of the edge widget that SwiftUI animates on. Frames are set by the
/// controller in window-local SwiftUI coordinates, in the same runloop tick
/// as the window frame — the two must never disagree (see the two-phase
/// open in WidgetWindowController.openPanel).
@MainActor
@Observable
final class WidgetViewModel {
    /// Open module panel; nil = collapsed to the icon strip.
    private(set) var selectedTab: ModuleTab?
    /// Widget rolled up to its grip plus the first module button (⌃⌥H);
    /// no panel. See WidgetGeometry.stripLength.
    var isMinimized = false

    /// Pocket is locked: the strip is one lock button and the panel is the
    /// lock screen.
    var isLocked = false

    /// Page shown by the Settings module; deep links set it before opening.
    let settingsPage = SettingsPageSelection()
    /// Settings was opened from the welcome tour: its page list then leads
    /// with "‹ Back" to the tour page it left.
    var cameFromOnboarding = false
    /// The Settings slot shows the welcome tour instead of Settings (see
    /// WidgetPanelContent).
    var showsTour = false
    /// The tour's page. Kept here rather than in the view so a detour into
    /// Settings (connecting an account) comes back to the same page.
    var onboardingStep: OnboardingStep = .welcome

    /// What the open panel shows; nil while collapsed.
    var panelContent: WidgetPanelContent? {
        WidgetPanelContent.resolve(selectedTab: selectedTab, showsTour: showsTour, locked: isLocked)
    }

    var edge: WidgetEdge = .right
    var stripFrame: CGRect = .zero
    var panelFrame: CGRect = .zero

    /// Takes the clicks and drags of the strip and the panel.
    @ObservationIgnored weak var controller: WidgetWindowController?

    func setSelectedTab(_ tab: ModuleTab?) {
        guard tab != selectedTab else { return }
        selectedTab = tab
    }
}
