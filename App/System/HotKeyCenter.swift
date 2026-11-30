import AppKit
import Carbon
import CratediggerKit

/// Registers one global shortcut with the system (Carbon: no Accessibility permission needed).
final class HotKeyCenter {
    var action: () -> Void = {}
    private var registered: EventHotKeyRef?
    private var handler: EventHandlerRef?

    /// nil switches it off. false: the system refused it.
    @discardableResult
    func register(_ hotKey: HotKey?) -> Bool {
        if let registered { UnregisterEventHotKey(registered) }
        registered = nil
        guard let hotKey, hotKey.problem == nil else { return true }
        installHandler()
        let id = EventHotKeyID(signature: 0x4352_4447, id: 1) // "CRDG"
        return RegisterEventHotKey(hotKey.keyCode, Self.carbonModifiers(hotKey.modifiers), id, GetApplicationEventTarget(), 0, &registered) == noErr
    }

    private func installHandler() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, center in
            guard let center else { return OSStatus(eventNotHandledErr) }
            // Carbon delivers hot keys on the main thread.
            MainActor.assumeIsolated { Unmanaged<HotKeyCenter>.fromOpaque(center).takeUnretainedValue().action() }
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }

    static func carbonModifiers(_ modifiers: HotKey.Modifiers) -> UInt32 {
        var result = 0
        if modifiers.contains(.command) { result |= cmdKey }
        if modifiers.contains(.option) { result |= optionKey }
        if modifiers.contains(.control) { result |= controlKey }
        if modifiers.contains(.shift) { result |= shiftKey }
        return UInt32(result)
    }

    /// macOS uses this combination itself (System Settings ▸ Keyboard): it would never arrive here.
    static func isUsedByMacOS(_ hotKey: HotKey) -> Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr, let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains { key in
            key[kHISymbolicHotKeyEnabled as String] as? Bool == true
                && key[kHISymbolicHotKeyCode as String] as? Int == Int(hotKey.keyCode)
                && key[kHISymbolicHotKeyModifiers as String] as? Int == Int(carbonModifiers(hotKey.modifiers))
        }
    }
}

extension HotKey {
    /// The combination of a key press, or nil for a bare modifier.
    init?(event: NSEvent) {
        guard event.type == .keyDown else { return nil }
        var modifiers: Modifiers = []
        if event.modifierFlags.contains(.control) { modifiers.insert(.control) }
        if event.modifierFlags.contains(.option) { modifiers.insert(.option) }
        if event.modifierFlags.contains(.shift) { modifiers.insert(.shift) }
        if event.modifierFlags.contains(.command) { modifiers.insert(.command) }
        self.init(keyCode: UInt32(event.keyCode), modifiers: modifiers, keyLabel: Self.label(of: event))
    }

    private static func label(of event: NSEvent) -> String {
        let named: [UInt16: String] = [
            36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 76: "⌤", 115: "↖", 116: "⇞", 117: "⌦", 119: "↘", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
            105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        ]
        return named[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased() ?? "?"
    }
}
