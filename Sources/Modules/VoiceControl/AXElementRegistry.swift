import ApplicationServices
import CoreGraphics

/// An AXUIElement that may cross actors. The Accessibility C API is
/// thread-safe (each call is an IPC round trip to the target app), so moving
/// the reference between threads is fine; Swift just can't know that.
struct AXHandle: @unchecked Sendable {
    let element: AXUIElement
}

/// The bridge between the screen reader and the performer: the last
/// snapshot's element ids mapped back to their AXUIElements. Each snapshot
/// replaces the whole map, so an id is only good until the next snapshot.
@MainActor
final class AXElementRegistry {
    private var elements: [Int: AXUIElement] = [:]
    /// The app the current map belongs to.
    private(set) var pid: pid_t?

    init() {}

    func replace(with handles: [Int: AXHandle], pid: pid_t?) {
        elements = handles.mapValues(\.element)
        self.pid = pid
    }

    func clear() {
        elements = [:]
        pid = nil
    }

    /// The live element behind a snapshot element, nil when the id is
    /// unknown or now points at something of another role (stale snapshot).
    func element(for screenElement: ScreenElement) -> AXUIElement? {
        guard let element = elements[screenElement.id] else { return nil }
        if let role = AXCall.string(element, kAXRoleAttribute), ScreenElementRules.role(fromAX: role) != screenElement.role {
            return nil
        }
        return element
    }
}

/// Small Accessibility helpers shared by the reader and the performer.
enum AXCall {
    /// Per-element messaging timeout: a hung app must not stall voice control.
    static let timeout: Float = 0.25

    static func copy(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        AXUIElementSetMessagingTimeout(element, timeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        copy(element, attribute) as? String
    }

    static func bool(_ element: AXUIElement, _ attribute: String) -> Bool? {
        (copy(element, attribute) as? NSNumber)?.boolValue
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let value = copy(element, attribute), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        (copy(element, attribute) as? [AXUIElement]) ?? []
    }

    /// Frame in AX (global top-left) coordinates from position + size values.
    static func frame(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        guard let position, let size,
              CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID()
        else { return nil }
        var point = CGPoint.zero
        var extent = CGSize.zero
        // swiftlint:disable force_cast
        guard AXValueGetValue(position as! AXValue, .cgPoint, &point),
              AXValueGetValue(size as! AXValue, .cgSize, &extent)
        else { return nil }
        // swiftlint:enable force_cast
        return CGRect(origin: point, size: extent)
    }

    static func frame(of element: AXUIElement) -> CGRect? {
        frame(position: copy(element, kAXPositionAttribute), size: copy(element, kAXSizeAttribute))
    }

    static func actions(_ element: AXUIElement) -> [String] {
        AXUIElementSetMessagingTimeout(element, timeout)
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return (names as? [String]) ?? []
    }

    @discardableResult
    static func perform(_ element: AXUIElement, _ action: String) -> Bool {
        AXUIElementSetMessagingTimeout(element, timeout)
        return AXUIElementPerformAction(element, action as CFString) == .success
    }

    @discardableResult
    static func set(_ element: AXUIElement, _ attribute: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetMessagingTimeout(element, timeout)
        return AXUIElementSetAttributeValue(element, attribute as CFString, value) == .success
    }
}
