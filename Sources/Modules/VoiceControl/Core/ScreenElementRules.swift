import Carbon.HIToolbox
import CoreGraphics
import Foundation

// The pure half of the Accessibility screen reader and the step performer:
// which roles count, what an element is called, what is visible, in which
// order the model sees elements, and the shapes of synthesized input. No AX
// calls here, so it runs in unit tests.
//
// Coordinates: AX and CGEvent both use global top-left-origin coordinates
// (origin at the top-left of the primary screen, y grows downward). Only
// AppKit (NSScreen, NSWindow) is bottom-left; `axFrame(cocoa:primaryHeight:)`
// is the one place that flips.

enum ScreenElementRules {
    /// Most elements a snapshot hands the model.
    static let elementCap = 200
    /// Longest label / value kept; anything longer is noise for the model.
    static let labelLimit = 120
    static let valueLimit = 500

    /// Roles (without the "AX" prefix) Pocket can act on.
    static let actionableRoles: Set<String> = [
        "Button", "MenuButton", "MenuItem", "MenuBarItem",
        "TextField", "TextArea", "SearchField", "ComboBox",
        "CheckBox", "RadioButton", "PopUpButton", "Link",
        "Tab", "Row", "Cell", "DisclosureTriangle",
    ]

    /// Roles that take text.
    static let textInputRoles: Set<String> = ["TextField", "TextArea", "SearchField", "ComboBox"]

    /// "AXButton" → "Button".
    static func role(fromAX raw: String) -> String {
        raw.hasPrefix("AX") ? String(raw.dropFirst(2)) : raw
    }

    static func isTextInput(role: String, subrole: String? = nil) -> Bool {
        textInputRoles.contains(role) || subrole == "AXSearchField"
    }

    /// The attributes a label may come from.
    struct LabelSources {
        var title: String?
        var description: String?
        var value: String?
        var placeholder: String?
        var help: String?
        /// First static text inside the element.
        var firstText: String?
    }

    /// What a person would call the element: title → description → value
    /// (not for text inputs, whose value is their content) → placeholder →
    /// help → first text inside. Text inputs without any of these are
    /// "text field"; anything else without a label is nil (dropped).
    static func label(role: String, isTextInput: Bool, sources: LabelSources) -> String? {
        let candidates = [
            sources.title, sources.description, isTextInput ? nil : sources.value,
            sources.placeholder, sources.help, sources.firstText,
        ]
        for candidate in candidates {
            if let cleaned = clean(candidate, limit: labelLimit) { return cleaned }
        }
        if isTextInput { return role == "SearchField" ? "search field" : "text field" }
        return nil
    }

    /// Collapses whitespace and newlines, trims, caps length; nil when empty.
    static func clean(_ text: String?, limit: Int) -> String? {
        guard let text else { return nil }
        let collapsed = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard !collapsed.isEmpty else { return nil }
        return collapsed.count > limit ? String(collapsed.prefix(limit)) + "…" : collapsed
    }

    /// On screen: bigger than a pixel (skip links are 1×1), touches some screen, and (when the element sits
    /// inside a window or scroll area) touches that clip rect too.
    static func isVisible(frame: CGRect, screens: [CGRect], clip: CGRect?) -> Bool {
        guard frame.width >= 2, frame.height >= 2, frame.origin.x.isFinite, frame.origin.y.isFinite else { return false }
        guard screens.contains(where: { $0.intersects(frame) }) else { return false }
        if let clip, !clip.intersects(frame) { return false }
        return true
    }

    /// An AppKit screen frame (bottom-left origin) in AX space (top-left
    /// origin of the primary screen, whose height is `primaryHeight`).
    static func axFrame(cocoa frame: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Focused first, then text inputs, then reading order: top to bottom,
    /// left to right, with elements whose tops are within a few points on
    /// one line. Capped. Ids are left as they were; the reader renumbers.
    static func ordered(_ elements: [ScreenElement], cap: Int = elementCap) -> [ScreenElement] {
        let sorted = elements.sorted { lhs, rhs in
            if lhs.isFocused != rhs.isFocused { return lhs.isFocused }
            if lhs.isTextInput != rhs.isTextInput { return lhs.isTextInput }
            let lineL = (lhs.frame.minY / 8).rounded(.down)
            let lineR = (rhs.frame.minY / 8).rounded(.down)
            if lineL != lineR { return lineL < lineR }
            if lhs.frame.minX != rhs.frame.minX { return lhs.frame.minX < rhs.frame.minX }
            return lhs.id < rhs.id
        }
        return Array(sorted.prefix(cap))
    }

    /// Chromium and Electron apps build their Accessibility tree only when
    /// asked (AXManualAccessibility / AXEnhancedUserInterface). Recognized by
    /// the frameworks they ship or a known browser bundle id.
    static func isChromiumLike(bundleID: String?, frameworkNames: [String]) -> Bool {
        if let bundleID, chromiumBundleIDs.contains(bundleID) { return true }
        return frameworkNames.contains { name in
            name.hasPrefix("Electron Framework") || name.hasPrefix("Chromium Embedded Framework")
                || (name.hasSuffix(" Framework.framework") && name.contains("Chrom"))
        }
    }

    private static let chromiumBundleIDs: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "org.chromium.Chromium", "com.microsoft.edgemac", "com.brave.Browser",
        "com.operasoftware.Opera", "com.vivaldi.Vivaldi", "company.thebrowser.Browser",
        "com.yandex.desktop.yandex-browser",
    ]

    // MARK: - Synthesized input

    /// UTF-16 chunks of at most `size` units for CGEvent unicode typing,
    /// never splitting a character (surrogate pairs, emoji sequences).
    static func typingChunks(_ text: String, size: Int = 20) -> [[UniChar]] {
        var chunks: [[UniChar]] = []
        var current: [UniChar] = []
        for character in text {
            let units = Array(String(character).utf16)
            if !current.isEmpty, current.count + units.count > size {
                chunks.append(current)
                current = []
            }
            current += units
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// Cursor positions for a visible glide from `start` to `end`: `steps`
    /// points with ease-in-out, ending exactly on `end`.
    static func glidePath(from start: CGPoint, to end: CGPoint, steps: Int) -> [CGPoint] {
        guard steps > 0 else { return [end] }
        return (1...steps).map { step in
            let t = Double(step) / Double(steps)
            let eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
            return CGPoint(
                x: start.x + (end.x - start.x) * eased,
                y: start.y + (end.y - start.y) * eased
            )
        }
    }

    /// Virtual key codes (HIToolbox Events.h).
    static func keyCode(for key: VoiceKey) -> CGKeyCode {
        switch key {
        case .returnKey: CGKeyCode(kVK_Return)
        case .tab: CGKeyCode(kVK_Tab)
        case .escape: CGKeyCode(kVK_Escape)
        case .down: CGKeyCode(kVK_DownArrow)
        case .up: CGKeyCode(kVK_UpArrow)
        case .addressBar: CGKeyCode(kVK_ANSI_L)
        case .find: CGKeyCode(kVK_ANSI_F)
        case .newTab: CGKeyCode(kVK_ANSI_T)
        }
    }

    /// The modifiers a key step is pressed with: ⌘ for the shortcuts.
    static func usesCommand(_ key: VoiceKey) -> Bool {
        switch key {
        case .addressBar, .find, .newTab: true
        case .returnKey, .tab, .escape, .down, .up: false
        }
    }

    /// The A key, for ⌘A.
    static let selectAllKeyCode = CGKeyCode(kVK_ANSI_A)
}
