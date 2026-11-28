import AppKit
import Carbon.HIToolbox

/// Esc for update windows that leave it unassigned. Sparkle's "You're up to
/// date" and error alerts and its "Checking…" window each have a single
/// button and no Esc key equivalent; Esc presses that button.
enum EscapeCloses {
    /// The button Esc should press in `window`, if any: its only visible,
    /// enabled button. None for Pocket's own panels and for windows that
    /// already answer Esc themselves or offer a choice.
    @MainActor
    static func button(in window: NSWindow?, isOwnPanel: (NSWindow) -> Bool) -> NSButton? {
        guard let window, !isOwnPanel(window), let content = window.contentView else { return nil }
        let buttons = allButtons(in: content)
        if buttons.contains(where: { $0.keyEquivalent == "\u{1b}" }) { return nil }
        let usable = buttons.filter { !$0.isHiddenOrHasHiddenAncestor && $0.isEnabled }
        return usable.count == 1 ? usable[0] : nil
    }

    @MainActor
    private static func allButtons(in view: NSView) -> [NSButton] {
        view.subviews.flatMap { subview -> [NSButton] in
            (subview as? NSButton).map { [$0] } ?? allButtons(in: subview)
        }
    }
}

/// Watches Esc while update windows are up; see `EscapeCloses`.
struct EscapeKeyMonitor {
    let install: @MainActor () -> Void
    let remove: @MainActor () -> Void

    /// Watches nothing.
    static let off = EscapeKeyMonitor(install: {}, remove: {})

    /// A local key-down monitor: Esc without modifiers presses the only
    /// button of the modal or key window, unless `isOwnPanel` says it is
    /// one of Pocket's panels.
    @MainActor
    static func live(isOwnPanel: @escaping @MainActor (NSWindow) -> Bool) -> EscapeKeyMonitor {
        let monitor = MonitorToken()
        return EscapeKeyMonitor(
            install: {
                guard monitor.token == nil else { return }
                monitor.token = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                    let isBareEscape = event.keyCode == UInt16(kVK_Escape)
                        && event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
                    guard isBareEscape else { return event }
                    let pressed = MainActor.assumeIsolated {
                        let window = NSApp.modalWindow ?? NSApp.keyWindow
                        guard let button = EscapeCloses.button(in: window, isOwnPanel: isOwnPanel) else {
                            return false
                        }
                        button.performClick(nil)
                        return true
                    }
                    return pressed ? nil : event
                }
            },
            remove: {
                guard let token = monitor.token else { return }
                NSEvent.removeMonitor(token)
                monitor.token = nil
            }
        )
    }
}

@MainActor
private final class MonitorToken {
    var token: Any?
}
