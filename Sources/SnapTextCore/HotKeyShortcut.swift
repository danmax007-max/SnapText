import AppKit
import Foundation

/// Represents a global keyboard shortcut stored as a Carbon virtual key code
/// and Carbon modifier bitmask.
public struct HotKeyShortcut: Codable, Equatable, Sendable {
    public static let carbonCmdKey: UInt32 = 1 << 8       // 0x0100
    public static let carbonShiftKey: UInt32 = 1 << 9     // 0x0200
    public static let carbonOptionKey: UInt32 = 1 << 11   // 0x0800
    public static let carbonControlKey: UInt32 = 1 << 12  // 0x1000

    public var keyCode: UInt32
    public var carbonModifiers: UInt32

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers & (
            Self.carbonCmdKey |
            Self.carbonShiftKey |
            Self.carbonOptionKey |
            Self.carbonControlKey
        )
    }

    /// Default shortcut: Command + Shift + 2 (⌘⇧2).
    public static let defaultShortcut = HotKeyShortcut(
        keyCode: 19, // kVK_ANSI_2 (0x13)
        carbonModifiers: carbonCmdKey | carbonShiftKey
    )

    private static let bareModifierKeyCodes: Set<UInt32> = [
        0x36, // Right Command
        0x37, // Command
        0x38, // Shift
        0x39, // Caps Lock
        0x3A, // Option
        0x3B, // Control
        0x3C, // Right Shift
        0x3D, // Right Option
        0x3E, // Right Control
        0x3F  // Function
    ]

    /// Requires at least one primary modifier (Command, Control, or Option)
    /// and disallows bare modifier keys.
    public var isValid: Bool {
        guard !Self.bareModifierKeyCodes.contains(keyCode) else {
            return false
        }
        let primaryMask = Self.carbonCmdKey | Self.carbonControlKey | Self.carbonOptionKey
        return (carbonModifiers & primaryMask) != 0
    }

    /// Human-readable symbol string ordered as Control, Option, Shift, Command, Key (e.g. "⌘⇧2").
    public var displayString: String {
        var result = ""
        if (carbonModifiers & Self.carbonControlKey) != 0 { result += "⌃" }
        if (carbonModifiers & Self.carbonOptionKey) != 0 { result += "⌥" }
        if (carbonModifiers & Self.carbonShiftKey) != 0 { result += "⇧" }
        if (carbonModifiers & Self.carbonCmdKey) != 0 { result += "⌘" }
        result += Self.keyLabel(for: keyCode)
        return result
    }

    public static func carbonModifiers(from modifierFlags: NSEvent.ModifierFlags) -> UInt32 {
        carbonModifiers(fromAppKitFlags: modifierFlags.rawValue)
    }

    public static func carbonModifiers(fromAppKitFlags rawFlags: UInt) -> UInt32 {
        let flags = NSEvent.ModifierFlags(rawValue: rawFlags)
        var result: UInt32 = 0
        if flags.contains(.command) { result |= carbonCmdKey }
        if flags.contains(.shift) { result |= carbonShiftKey }
        if flags.contains(.option) { result |= carbonOptionKey }
        if flags.contains(.control) { result |= carbonControlKey }
        return result
    }

    public static func keyLabel(for keyCode: UInt32) -> String {
        if let label = keyLabels[keyCode] {
            return label
        }
        return "Key \(keyCode)"
    }

    private static let keyLabels: [UInt32: String] = [
        0x00: "A", 0x01: "S", 0x02: "D", 0x03: "F", 0x04: "H",
        0x05: "G", 0x06: "Z", 0x07: "X", 0x08: "C", 0x09: "V",
        0x0B: "B", 0x0C: "Q", 0x0D: "W", 0x0E: "E", 0x0F: "R",
        0x10: "Y", 0x11: "T",
        0x12: "1", 0x13: "2", 0x14: "3", 0x15: "4", 0x17: "5",
        0x16: "6", 0x1A: "7", 0x1C: "8", 0x19: "9", 0x1D: "0",
        0x18: "=", 0x1B: "-", 0x1E: "]", 0x1F: "O", 0x20: "U",
        0x21: "[", 0x22: "I", 0x23: "P", 0x24: "↩", 0x25: "L",
        0x26: "J", 0x27: "'", 0x28: "K", 0x29: ";", 0x2A: "\\",
        0x2B: ",", 0x2C: "/", 0x2D: "N", 0x2E: "M", 0x2F: ".",
        0x30: "⇥", 0x31: "Space", 0x32: "`", 0x33: "⌫", 0x35: "⎋",
        0x75: "⌦",
        0x73: "Home", 0x74: "PgUp", 0x77: "End", 0x79: "PgDn",
        0x7B: "←", 0x7C: "→", 0x7D: "↓", 0x7E: "↑",
        0x7A: "F1", 0x78: "F2", 0x63: "F3", 0x76: "F4",
        0x60: "F5", 0x61: "F6", 0x62: "F7", 0x64: "F8",
        0x65: "F9", 0x6D: "F10", 0x67: "F11", 0x6F: "F12",
        0x69: "F13", 0x6B: "F14", 0x71: "F15", 0x6A: "F16",
        0x40: "F17", 0x4F: "F18", 0x50: "F19", 0x5A: "F20",
        0x52: "Num0", 0x53: "Num1", 0x54: "Num2", 0x55: "Num3",
        0x56: "Num4", 0x57: "Num5", 0x58: "Num6", 0x59: "Num7",
        0x5B: "Num8", 0x5C: "Num9",
        0x41: "Num.", 0x43: "Num*", 0x45: "Num+", 0x4B: "Num/",
        0x4C: "Num↩", 0x4E: "Num-", 0x51: "Num="
    ]
}
