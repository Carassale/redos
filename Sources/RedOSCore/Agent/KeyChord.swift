import Foundation

/// A key with modifiers, as the agent writes it: "cmd+t", "cmd+shift+n", "return", "esc".
public struct KeyChord: Sendable, Equatable {
    public enum Modifier: String, Sendable, CaseIterable {
        case command, shift, option, control
    }

    public let modifiers: Set<Modifier>
    /// Normalized key name ("t", "return", "left").
    public let key: String

    private static let modifierNames: [String: Modifier] = [
        "cmd": .command, "command": .command, "⌘": .command,
        "shift": .shift, "⇧": .shift,
        "alt": .option, "opt": .option, "option": .option, "⌥": .option,
        "ctrl": .control, "control": .control, "⌃": .control,
    ]

    private static let aliases: [String: String] = [
        "enter": "return", "⏎": "return", "↩": "return", "escape": "esc", "backspace": "delete",
        "del": "forwarddelete", "arrowleft": "left", "arrowright": "right", "arrowup": "up", "arrowdown": "down",
        "pgup": "pageup", "pgdown": "pagedown", "spacebar": "space",
    ]

    /// macOS virtual key codes (kVK_*) of the keys the agent may press.
    public static let virtualKeys: [String: UInt16] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07, "c": 0x08,
        "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10, "t": 0x11, "1": 0x12,
        "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18, "9": 0x19, "7": 0x1A, "-": 0x1B,
        "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20, "[": 0x21, "i": 0x22, "p": 0x23, "l": 0x25,
        "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29, "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E,
        ".": 0x2F, "`": 0x32,
        "return": 0x24, "tab": 0x30, "space": 0x31, "delete": 0x33, "esc": 0x35, "forwarddelete": 0x75,
        "home": 0x73, "end": 0x77, "pageup": 0x74, "pagedown": 0x79,
        "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E,
        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76, "f5": 0x60, "f6": 0x61, "f7": 0x62, "f8": 0x64,
        "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F,
    ]

    /// nil when a part is not a known key or modifier, or there is not exactly one key.
    public init?(_ text: String) {
        let parts = text.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        // "cmd++" is the plus key.
        var names = parts
        if text.hasSuffix("++") { names = Array(parts.dropLast(2)) + ["="] }
        var modifiers: Set<Modifier> = []
        var key: String?
        for name in names {
            if let modifier = Self.modifierNames[name] {
                modifiers.insert(modifier)
                continue
            }
            let normalized = Self.aliases[name] ?? name
            guard key == nil, Self.virtualKeys[normalized] != nil else { return nil }
            key = normalized
        }
        guard let key else { return nil }
        self.modifiers = modifiers
        self.key = key
    }

    public var virtualKey: UInt16 {
        Self.virtualKeys[key] ?? 0
    }

    /// "cmd+shift+t", in a fixed modifier order.
    public var description: String {
        let names: [Modifier: String] = [.command: "cmd", .shift: "shift", .option: "alt", .control: "ctrl"]
        return (Modifier.allCases.filter(modifiers.contains).compactMap { names[$0] } + [key]).joined(separator: "+")
    }
}
