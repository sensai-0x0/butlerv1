import ApplicationServices
import CoreGraphics
import Foundation

/// Sendable wrapper over `AXUIElement`. AX elements are CF objects that are safe to pass
/// between threads; every call below is a short, timeout-bounded IPC request.
public struct AXElement: @unchecked Sendable, Equatable {
    public let raw: AXUIElement

    /// Per-call timeout so an unresponsive app can never stall Butler (task-uiux 4.1).
    public static let messagingTimeout: Float = 0.1

    public init(_ raw: AXUIElement) {
        self.raw = raw
    }

    public static func application(pid: pid_t) -> AXElement {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        return AXElement(app)
    }

    public static func == (lhs: AXElement, rhs: AXElement) -> Bool {
        CFEqual(lhs.raw, rhs.raw)
    }

    public func attribute(_ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        let status = AXUIElementCopyAttributeValue(raw, name as CFString, &value)
        return status == .success ? value : nil
    }

    public func string(_ name: String) -> String? {
        attribute(name) as? String
    }

    public func element(_ name: String) -> AXElement? {
        guard let value = attribute(name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        // Safe: type checked above.
        return AXElement(value as! AXUIElement) // swiftlint:disable:this force_cast
    }

    public func bool(_ name: String) -> Bool? {
        (attribute(name) as? NSNumber)?.boolValue
    }

    public func range(_ name: String) -> CFRange? {
        guard let value = attribute(name), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        // Safe: type checked above.
        return AXValueGetValue(value as! AXValue, .cfRange, &range) ? range : nil // swiftlint:disable:this force_cast
    }

    /// Screen bounds (top-left origin) of a text range, via the parameterized attribute.
    public func bounds(for range: CFRange) -> CGRect? {
        var mutable = range
        guard let param = AXValueCreate(.cfRange, &mutable) else { return nil }
        var value: CFTypeRef?
        let status = AXUIElementCopyParameterizedAttributeValue(
            raw, kAXBoundsForRangeParameterizedAttribute as CFString, param, &value
        )
        guard status == .success, let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        // Safe: type checked above.
        return AXValueGetValue(value as! AXValue, .cgRect, &rect) ? rect : nil // swiftlint:disable:this force_cast
    }

    /// Element frame (top-left origin), used as a fallback anchor.
    public func frame() -> CGRect? {
        guard let posValue = attribute(kAXPositionAttribute), let sizeValue = attribute(kAXSizeAttribute),
              CFGetTypeID(posValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        // Safe: type checked above.
        guard AXValueGetValue(posValue as! AXValue, .cgPoint, &point), // swiftlint:disable:this force_cast
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return nil } // swiftlint:disable:this force_cast
        return CGRect(origin: point, size: size)
    }

    public func isSettable(_ name: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(raw, name as CFString, &settable) == .success && settable.boolValue
    }

    @discardableResult
    public func set(_ name: String, _ value: CFTypeRef) -> Bool {
        AXUIElementSetAttributeValue(raw, name as CFString, value) == .success
    }

    @discardableResult
    public func setRange(_ name: String, _ range: CFRange) -> Bool {
        var mutable = range
        guard let value = AXValueCreate(.cfRange, &mutable) else { return false }
        return set(name, value)
    }
}
