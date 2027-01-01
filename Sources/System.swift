import AppKit
import ApplicationServices
import Carbon.HIToolbox
import IOKit.hidsystem

/// Turns the mic (F5) key into F20, a key no Mac keyboard has, so macOS dictation no longer sees it.
/// The change lives in memory only: it is undone on quit and never survives a restart.
enum MicKey {
    private static let mic: UInt64 = 0xC_0000_00CF, f20: UInt64 = 0x7_0000_006F
    private static let client = IOHIDEventSystemClientCreateSimpleClient(kCFAllocatorDefault)
    private static let property = "UserKeyMapping" as CFString
    private static let src = "HIDKeyboardModifierMappingSrc", dst = "HIDKeyboardModifierMappingDst"

    @discardableResult
    static func set(_ on: Bool) -> Bool {
        let current = IOHIDEventSystemClientCopyProperty(client, property) as? [[String: Any]] ?? []
        var map = current.filter { ($0[src] as? NSNumber)?.uint64Value != mic }
        if on { map.append([src: NSNumber(value: mic), dst: NSNumber(value: f20)]) }
        return IOHIDEventSystemClientSetProperty(client, property, map as CFArray)
    }
}

/// System-wide keys through Carbon, which needs no special permission.
final class HotKeys {
    private var handlers: [UInt32: (Bool) -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]

    init() {
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let keys = Unmanaged<HotKeys>.fromOpaque(me!).takeUnretainedValue()
            keys.handlers[id.id]?(GetEventKind(event) == UInt32(kEventHotKeyPressed))
            return noErr
        }, types.count, &types, Unmanaged.passUnretained(self).toOpaque(), nil)
    }

    func register(_ id: UInt32, key: Int, modifiers: Int = 0, _ handler: @escaping (Bool) -> Void) {
        unregister(id)
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(key), UInt32(modifiers), EventHotKeyID(signature: 0x544F5445, id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        if status != noErr { NSLog("Tote: hot key %d failed: %d", id, status) }
        refs[id] = ref
        handlers[id] = handler
    }

    func unregister(_ id: UInt32) {
        if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
        handlers[id] = nil
    }
}

/// Permission to type into other apps. Since macOS 27.3 the user gives it app by app, and Tote asks only
/// for the app being dictated into, never for control of the whole Mac.
enum Access {
    static var front: NSRunningApplication? { NSWorkspace.shared.frontmostApplication }

    static func allowed(_ app: NSRunningApplication? = front) -> Bool { check(app, ask: false) }

    static func ask(_ app: NSRunningApplication?) { _ = check(app, ask: true) }

    private static func check(_ app: NSRunningApplication?, ask: Bool) -> Bool {
        var options: [String: Any] = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: ask]
        if #available(macOS 27.3, *) {
            guard let id = app?.bundleIdentifier else { return false }
            options[kAXTrustedCheckOptionTargetBundleIdentifier as String] = id
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }
}

/// Counts the keys pressed on the keyboard, not which ones. Needs no permission, and leaves out Tote's own typing.
enum Keyboard {
    static var presses: UInt32 { CGEventSource.counterForEventType(.hidSystemState, eventType: .keyDown) }
}

enum Focus {
    case textBox, nothing, unknown

    /// Electron apps (VS Code, Slack...) and browsers describe their text boxes only once asked to.
    static func wakeFrontApp() {
        guard Access.allowed(), let app = NSWorkspace.shared.frontmostApplication else { return }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.3)
        let known = AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success
        // Chrome and its relatives listen only to this one, and need a second or two. Other apps may misplace
        // their windows because of it, so it is only for those that show nothing otherwise.
        if !known, focused(in: app) == nil {
            AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
    }

    /// The box a dictation began in. All words go there, whatever is in front meanwhile.
    private static var pinned: (app: NSRunningApplication, element: AXUIElement)?

    /// The app that gets the words.
    static var app: NSRunningApplication? { pinned?.app ?? Access.front }
    static var isAway: Bool { pinned.map { $0.app != Access.front } ?? false }

    static func release() { pinned = nil }

    /// Remembers the focused text box, if there is one and none is remembered yet.
    static func pin() {
        guard pinned == nil, let app = Access.front, Access.allowed(app), let e = focused(in: app), kind(e) == .textBox else { return }
        pinned = (app, e)
    }

    /// Whether keys sent to the remembered app would end up in the remembered box.
    static func isReady() -> Bool {
        pin()
        guard let p = pinned, !p.app.isTerminated, Access.allowed(p.app), let now = focused(in: p.app) else { return false }
        if CFEqual(now, p.element) { return kind(now) == .textBox }
        // Web apps sometimes rebuild their text box: accept the new one only when the old one no longer exists.
        var role: CFTypeRef?
        guard !isAway, AXUIElementCopyAttributeValue(p.element, kAXRoleAttribute as CFString, &role) == .invalidUIElement,
              kind(now) == .textBox else { return false }
        pinned = (p.app, now)
        return true
    }

    private static func focused(in app: NSRunningApplication) -> AXUIElement? {
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.3)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXFocusedUIElementAttribute as CFString, &value) == .success, let value else { return nil }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.3)
        return element
    }

    static func element() -> AXUIElement? { pinned?.element ?? Access.front.flatMap(focused) }

    static func role() -> String {
        var role: CFTypeRef?
        if let e = element() { AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &role) }
        return role as? String ?? "none"
    }

    static func current() -> Focus {
        if pinned != nil { return isReady() ? .textBox : .nothing }
        return element().map(kind) ?? .unknown
    }

    /// Web editors without a proper role. Google Docs catches the keys in a hidden box that calls itself a group.
    private static func isEditable(_ element: AXUIElement) -> Bool {
        var value: CFTypeRef?
        for name in ["AXEditableAncestor", "AXHighestEditableAncestor"]
        where AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success && value != nil { return true }
        var e = element
        for _ in 0..<60 {
            if AXUIElementCopyAttributeValue(e, "AXURL" as CFString, &value) == .success, let url = value as? URL,
               url.host == "docs.google.com" { return true }
            guard AXUIElementCopyAttributeValue(e, kAXParentAttribute as CFString, &value) == .success, let value else { return false }
            e = value as! AXUIElement
        }
        return false
    }

    private static func kind(_ element: AXUIElement) -> Focus {
        var roleRef: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &roleRef)
        let role = roleRef as? String ?? ""
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        if subrole as? String == kAXSecureTextFieldSubrole { return .nothing } // never type speech into a password box
        if ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"].contains(role) { return .textBox }
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
           settable.boolValue { return .textBox }
        if role == "AXGroup", isEditable(element) { return .textBox }
        // Web pages and custom-drawn apps are often vague about what is focused.
        return ["", "AXWebArea", "AXGroup", "AXUnknown", "AXWindow", "AXScrollArea"].contains(role) ? .unknown : .nothing
    }
}

extension Focus {
    private static func text(_ element: AXUIElement) -> String? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value)
        return value as? String
    }

    /// Reads the remembered box, also after it has been released.
    static func reader() -> (() -> String?)? {
        guard let p = pinned else { return nil }
        return { p.app.isTerminated || !Access.allowed(p.app) ? nil : text(p.element) }
    }

    private static func selection(_ element: AXUIElement) -> CFRange? {
        var ref: CFTypeRef?, range = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &ref) == .success,
              let ref, AXValueGetValue(ref as! AXValue, .cfRange, &range) else { return nil }
        return range
    }

    static func state() -> BoxState? {
        guard let element = element(), let text = text(element), let at = selection(element) else { return nil }
        return BoxState(text: text, cursor: at.location, selected: at.length)
    }

    /// Nothing to read in the box, although something may have been typed.
    static var looksEmpty: Bool {
        guard let element = element() else { return true }
        return (text(element) ?? "").allSatisfy { $0.isWhitespace || $0 == "\u{200b}" || $0 == "\u{feff}" }
    }

    /// Whether the box is part of a web page.
    static var isInWebPage: Bool {
        guard var e = element() else { return false }
        for _ in 0..<60 {
            var role: CFTypeRef?, up: CFTypeRef?
            AXUIElementCopyAttributeValue(e, kAXRoleAttribute as CFString, &role)
            if role as? String == "AXWebArea" { return true }
            guard AXUIElementCopyAttributeValue(e, kAXParentAttribute as CFString, &up) == .success, let up else { return false }
            e = up as! AXUIElement
        }
        return false
    }

    static func moveToEnd() {
        guard let element = element(), let text = text(element) else { return }
        var units = Array(text.utf16)
        while units.last == 10 { units.removeLast() }
        _ = select(units.count, 0, in: element)
    }

    /// What the box looks like now, only to notice that it changed.
    static func snapshot() -> String? {
        guard let element = element() else { return nil }
        let text = text(element), at = selection(element)
        return text == nil && at == nil ? nil : "\(at?.location ?? -1)|\(at?.length ?? -1)|\(text ?? "")"
    }

    private static func select(_ location: Int, _ length: Int, in element: AXUIElement) -> Bool {
        var range = CFRange(location: location, length: length)
        guard let value = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
    }

    /// Puts text at the cursor through the app's own text box, without any key presses.
    static func insert(_ new: String, replacing count: Int, in element: AXUIElement) -> Bool {
        if count > 0 {
            guard let at = selection(element), at.location >= count, select(at.location - count, count, in: element) else { return false }
        }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, new as CFString) == .success
    }

    /// Rewrites the whole box. That would flatten mentions or formatting, so only when it holds nothing but `mine`.
    static func rewrite(_ mine: String, to new: String, in element: AXUIElement) -> Bool {
        func trim(_ s: String) -> String { s.replacingOccurrences(of: "\u{a0}", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
        guard trim(text(element) ?? "") == trim(mine),
              AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, new as CFString) == .success else { return false }
        _ = select((new as NSString).length, 0, in: element)
        return true
    }

    /// The `n` UTF-16 units before the cursor; nil when the app does not tell.
    static func before(_ n: Int) -> String? {
        guard let element = element() else { return nil }
        var rangeRef: CFTypeRef?, text: CFTypeRef?
        var range = CFRange()
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef, AXValueGetValue(rangeRef as! AXValue, .cfRange, &range) else { return nil }
        if range.location == 0 { return "" }
        let count = min(n, range.location)
        var wanted = CFRange(location: range.location - count, length: count)
        guard let arg = AXValueCreate(.cfRange, &wanted),
              AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, arg, &text) == .success
        else { return nil }
        return text as? String
    }

    /// Whether the cursor sits right after a word, so new text needs a space first.
    static func needsSpace() -> Bool {
        guard let c = before(1)?.unicodeScalars.last else { return false }
        return !CharacterSet.whitespacesAndNewlines.contains(c) && !"([{\"'“‘/@#".unicodeScalars.contains(c)
    }
}

enum Paster {
    private static var saved: [NSPasteboardItem]?
    private static var mark = -1

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Pastes at the cursor, then puts back whatever was on the clipboard.
    static func paste(_ text: String, post: (CGEvent) -> Void) {
        let board = NSPasteboard.general
        // Two dictations in quick succession: the clipboard still holds the first, so keep the original.
        if saved == nil || board.changeCount != mark {
            saved = (board.pasteboardItems ?? []).map { old in
                let item = NSPasteboardItem()
                for type in old.types { if let d = old.data(forType: type) { item.setData(d, forType: type) } }
                return item
            }
        }
        copy(text)
        board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        mark = board.changeCount
        let mine = mark
        let source = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: down)
            e?.flags = .maskCommand
            e?.setIntegerValueField(.eventSourceUserData, value: FocusedBox.mark)
            if let e { post(e) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            guard mine == mark else { return } // a newer dictation will do this
            defer { saved = nil }
            guard board.changeCount == mine else { return } // something newer was copied meanwhile
            board.clearContents()
            if let saved, !saved.isEmpty { board.writeObjects(saved) }
        }
    }
}
