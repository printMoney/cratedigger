import Foundation

/// A global keyboard shortcut as data (the app registers it with the system).
public struct HotKey: Codable, Sendable, Hashable {
    public struct Modifiers: OptionSet, Codable, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    /// Virtual key code (the physical key).
    public var keyCode: UInt32
    public var modifiers: Modifiers
    /// What the key is called on the keyboard it was chosen with: "D", "F5", "Space".
    public var keyLabel: String

    public init(keyCode: UInt32, modifiers: Modifiers, keyLabel: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyLabel = keyLabel
    }

    /// ⌥⌘D (SPEC §14).
    public static let standard = HotKey(keyCode: 2, modifiers: [.option, .command], keyLabel: "D")
    /// macOS itself uses ⌥⌘D to hide the Dock unless the user switched that off; a system
    /// shortcut never reaches an app.
    public static let alternative = HotKey(keyCode: 2, modifiers: [.control, .option, .command], keyLabel: "D")

    /// The default on this Mac: the first one macOS doesn't use.
    public static func preferred(isTaken: (HotKey) -> Bool) -> HotKey {
        [standard, alternative].first { !isTaken($0) } ?? alternative
    }

    /// "⌥⌘D", in Apple's order.
    public var display: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + keyLabel
    }

    /// Function keys work alone; every other key needs ⌘, ⌥ or ⌃, or it couldn't be typed
    /// any more. Plain ⌘ combinations belong to the app in front (⌘C, ⌘Q …).
    public var problem: String? {
        if Self.functionKeys.contains(keyCode) { return nil }
        if modifiers.isDisjoint(with: [.control, .option, .command]) { return localized("Use ⌘, ⌥ or ⌃ with another key.") }
        if modifiers == .command || modifiers == [.command, .shift] { return localized("Add ⌥ or ⌃: ⌘ shortcuts belong to the app in front.") }
        return nil
    }

    /// F1…F20.
    static let functionKeys: Set<UInt32> = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
}
