#if os(macOS)
import AppKit
import ApplicationServices
import Carbon

/// Keep one instance on the main thread. Only Option+Space is registered.
/// Carbon delivers the two events to the application event loop.
final class Shortcut {
    private let identifier = EventHotKeyID(signature: 0x534B4559, id: 1) // SKEY
    private var handler: EventHandlerRef?
    private var hotKey: EventHotKeyRef?
    private var pressed = false
    private var press: (() -> Void)?
    private var release: (() -> Void)?

    @discardableResult
    func start(onPress: @escaping () -> Void, onRelease: @escaping () -> Void) -> Bool {
        precondition(Thread.isMainThread)
        stop()
        let target = GetApplicationEventTarget()
        var events = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))
        ]
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = InstallEventHandler(target, { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            let shortcut = Unmanaged<Shortcut>.fromOpaque(context).takeUnretainedValue()
            return shortcut.receive(event)
        }, 2, &events, context, &handler)
        guard status == noErr, RegisterEventHotKey(
            UInt32(kVK_Space), UInt32(optionKey), identifier, target, 0, &hotKey
        ) == noErr else {
            stop()
            return false
        }
        press = onPress
        release = onRelease
        return true
    }

    private func receive(_ event: EventRef) -> OSStatus {
        var id = EventHotKeyID()
        guard GetEventParameter(
            event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
            nil, numericCast(MemoryLayout<EventHotKeyID>.size), nil, &id
        ) == noErr, id.signature == identifier.signature, id.id == identifier.id
        else { return OSStatus(eventNotHandledErr) }

        let down = GetEventKind(event) == UInt32(kEventHotKeyPressed)
        guard down != pressed else { return noErr }
        pressed = down
        if down { press?() } else { release?() }
        return noErr
    }

    func stop() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
        hotKey = nil
        handler = nil
        press = nil
        release = nil
        pressed = false
    }

    deinit { stop() }
}

/// A single-use destination for opt-in insertion. No clipboard, synthetic key
/// events, document text reads or activation of other apps.
@MainActor
final class InsertionTarget {
    private let pid: pid_t
    private let field: AXUIElement
    private let caret: CFIndex
    private var used = false

    private init(pid: pid_t, field: AXUIElement, caret: CFIndex) {
        self.pid = pid
        self.field = field
        self.caret = caret
    }

    static var hasPermission: Bool { AXIsProcessTrusted() }

    /// Call only from an explicit user action. The system prompt is asynchronous.
    static func requestPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Snapshot the foreground app and an empty insertion point at key down.
    static func capture() -> InsertionTarget? {
        guard hasPermission, !IsSecureEventInputEnabled(),
              let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier
        else { return nil }

        let pid = app.processIdentifier
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.25)
        guard let item = attribute(application, kAXFocusedUIElementAttribute),
              CFGetTypeID(item) == AXUIElementGetTypeID() else { return nil }
        let field = item as! AXUIElement
        AXUIElementSetMessagingTimeout(field, 0.25)
        var owner: pid_t = 0
        var writable = DarwinBoolean(false)
        guard AXUIElementGetPid(field, &owner) == .success, owner == pid,
              let role = attribute(field, kAXRoleAttribute) as? String,
              role == kAXTextFieldRole || role == kAXTextAreaRole,
              isOrdinaryField(field),
              AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString, &writable) == .success,
              writable.boolValue,
              let selection = attribute(field, kAXSelectedTextRangeAttribute),
              CFGetTypeID(selection) == AXValueGetTypeID()
        else { return nil }
        var range = CFRange(location: 0, length: 0)
        guard AXValueGetValue(selection as! AXValue, .cfRange, &range),
              range.location >= 0, range.length == 0,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
        else { return nil }
        return InsertionTarget(pid: pid, field: field, caret: range.location)
    }

    /// On failure keep the transcript available for the user to review and copy.
    func insert(_ text: String) -> Bool {
        guard !used else { return false }
        used = true
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              text.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil,
              let current = Self.capture(), current.pid == pid,
              CFEqual(field, current.field), current.caret == caret,
              !IsSecureEventInputEnabled() else { return false }
        return AXUIElementSetAttributeValue(
            field, kAXSelectedTextAttribute as CFString, text as CFString
        ) == .success
    }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    // These attributes are optional. Reject transport errors and malformed replies.
    private static func isOrdinaryField(_ field: AXUIElement) -> Bool {
        for key in [kAXSubroleAttribute, "AXProtectedContent"] {
            var value: CFTypeRef?
            switch AXUIElementCopyAttributeValue(field, key as CFString, &value) {
            case .noValue, .attributeUnsupported:
                continue
            case .success:
                if key == kAXSubroleAttribute {
                    guard let role = value as? String, role != kAXSecureTextFieldSubrole else { return false }
                } else if (value as? Bool) != false {
                    return false
                }
            default:
                return false
            }
        }
        return true
    }
}
#endif
