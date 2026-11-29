import ApplicationServices
import CoreGraphics
import Foundation

/// Walks one app's Accessibility tree and collects what can be acted on.
/// Plain synchronous AX calls, meant to run off the main actor: every
/// attribute read is a round trip to the target app's main thread.
///
/// One `AXUIElementCopyMultipleAttributeValues` per node keeps it to a single
/// round trip each; every node gets a short messaging timeout, and the first
/// `cannotComplete` (app hung or quit) ends the walk. Depth, node count and
/// wall time are all capped.
struct AXTreeWalker {
    struct Candidate: Sendable {
        var element: ScreenElement
        var handle: AXHandle
    }

    struct Result: Sendable {
        var windowTitle: String?
        var candidates: [Candidate]
    }

    private static let maxDepth = 30
    private static let maxVisits = 2000

    private static let attributes = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
        kAXValueAttribute, kAXPlaceholderValueAttribute, kAXHelpAttribute, kAXEnabledAttribute,
        kAXSelectedAttribute, kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute,
    ]

    /// Containers whose rows can run into the thousands: walk only the
    /// rows on screen.
    private static let rowContainers: Set<String> = ["Table", "Outline", "List"]

    private let screens: [CGRect]
    private let deadline: Date
    private let isCancelled: @Sendable () -> Bool
    private var focused: AXUIElement?
    private var visited = 0
    private var failed = false
    private var candidates: [Candidate] = []

    private init(screens: [CGRect], deadline: Date, isCancelled: @escaping @Sendable () -> Bool) {
        self.screens = screens
        self.deadline = deadline
        self.isCancelled = isCancelled
    }

    /// Open context menus, the menu bar (top-level items plus an open menu)
    /// and the focused window with its sheets and popovers.
    /// `isCancelled` is checked before every node: true ends the walk with
    /// what was found so far.
    static func walk(
        app: AXHandle,
        screens: [CGRect],
        budget: TimeInterval,
        isCancelled: @escaping @Sendable () -> Bool = { false }
    ) -> Result {
        var walker = AXTreeWalker(screens: screens, deadline: Date().addingTimeInterval(budget), isCancelled: isCancelled)
        let app = app.element
        AXUIElementSetMessagingTimeout(app, AXCall.timeout)
        walker.focused = AXCall.element(app, kAXFocusedUIElementAttribute)

        let window = AXCall.element(app, kAXFocusedWindowAttribute)
            ?? AXCall.element(app, kAXMainWindowAttribute)
            ?? AXCall.elements(app, kAXWindowsAttribute).first
        let windowTitle = window.flatMap { AXCall.string($0, kAXTitleAttribute) }

        // Context and pop-up menus hang off the application element.
        for child in AXCall.elements(app, kAXChildrenAttribute) where AXCall.string(child, kAXRoleAttribute) == kAXMenuRole {
            _ = walker.visit(child, depth: 0, clip: nil, inRow: false)
        }
        if let menuBar = AXCall.element(app, kAXMenuBarAttribute) {
            _ = walker.visit(menuBar, depth: 0, clip: nil, inRow: false)
        }
        if let window {
            _ = walker.visit(window, depth: 0, clip: AXCall.frame(of: window), inRow: false)
        }
        return Result(windowTitle: ScreenElementRules.clean(windowTitle, limit: ScreenElementRules.labelLimit), candidates: walker.candidates)
    }

    /// Visits one node and its subtree; returns the first static text found
    /// in it, the label of last resort for the node's ancestors.
    private mutating func visit(_ node: AXUIElement, depth: Int, clip: CGRect?, inRow: Bool) -> String? {
        guard !failed, visited < Self.maxVisits, Date() < deadline, !isCancelled() else { return nil }
        visited += 1
        AXUIElementSetMessagingTimeout(node, AXCall.timeout)
        var raw: CFArray?
        let error = AXUIElementCopyMultipleAttributeValues(node, Self.attributes as CFArray, AXCopyMultipleAttributeOptions(), &raw)
        guard error == .success, let values = raw as? [Any], values.count == Self.attributes.count else {
            if error == .cannotComplete { failed = true }
            return nil
        }
        let role = ScreenElementRules.role(fromAX: values[0] as? String ?? "")
        let subrole = values[1] as? String
        let title = values[2] as? String
        let value = values[4] as? String
        if role == "StaticText" {
            return ScreenElementRules.clean(value ?? title, limit: ScreenElementRules.labelLimit)
        }
        let frame = AXCall.frame(position: values[9] as CFTypeRef, size: values[10] as CFTypeRef)
        let selected = (values[8] as? NSNumber)?.boolValue ?? false
        let isTextInput = ScreenElementRules.isTextInput(role: role, subrole: subrole)

        // Rows scrolled out of view: neither the row nor what is inside.
        if role == "Row", let frame, let clip, !clip.intersects(frame) { return nil }

        var childClip = clip
        if role == "ScrollArea", let frame {
            childClip = clip.map { $0.intersection(frame) } ?? frame
        }

        var firstText: String?
        if shouldDescend(role: role, selected: selected, isTextInput: isTextInput), depth + 1 < Self.maxDepth {
            for child in Self.children(of: node, role: role, all: values[11] as? [AXUIElement]) {
                let text = visit(child, depth: depth + 1, clip: childClip, inRow: inRow || role == "Row")
                if firstText == nil { firstText = text }
            }
        }

        // A cell inside a row is the row's business; cells stand alone only
        // in grids and collection views.
        guard ScreenElementRules.actionableRoles.contains(role), !(role == "Cell" && inRow) else { return firstText }
        if let enabled = values[7] as? NSNumber, !enabled.boolValue { return firstText }
        // Menu bar items are always there; some apps (Chrome) report them at
        // a position on no screen, and AXPress works on them regardless.
        guard let frame else { return firstText }
        let onScreen = role == "MenuBarItem"
            ? frame.width >= 1 && frame.height >= 1
            : ScreenElementRules.isVisible(frame: frame, screens: screens, clip: clip)
        guard onScreen else { return firstText }
        guard let label = ScreenElementRules.label(
            role: role,
            isTextInput: isTextInput,
            sources: .init(
                title: title,
                description: values[3] as? String,
                value: value,
                placeholder: values[5] as? String,
                help: values[6] as? String,
                firstText: firstText
            )
        ) else { return firstText }

        let element = ScreenElement(
            id: candidates.count,
            role: role,
            label: label,
            value: isTextInput ? Self.fieldValue(value) : nil,
            frame: frame,
            isTextInput: isTextInput,
            isFocused: focused.map { CFEqual($0, node) } ?? false
        )
        candidates.append(Candidate(element: element, handle: AXHandle(element: node)))
        return firstText
    }

    /// A table's on-screen rows when it reports them, else all children.
    private static func children(of node: AXUIElement, role: String, all: [AXUIElement]?) -> [AXUIElement] {
        if rowContainers.contains(role) {
            let rows = AXCall.elements(node, kAXVisibleRowsAttribute)
            if !rows.isEmpty { return rows }
        }
        return all ?? []
    }

    /// Menus are read only when open (their item is selected); a closed
    /// menu's items are not on screen. Text inputs hold content, not controls.
    private func shouldDescend(role: String, selected: Bool, isTextInput: Bool) -> Bool {
        if role == "MenuBarItem" || role == "MenuItem" { return selected }
        return !isTextInput
    }

    private static func fieldValue(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return value == nil ? nil : "" }
        return value.count > ScreenElementRules.valueLimit ? String(value.prefix(ScreenElementRules.valueLimit)) + "…" : value
    }
}
