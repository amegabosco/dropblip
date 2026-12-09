import Foundation

/// A parsed key combo such as `command shift b`, `option 0x74` or `wait 50`.
public enum KeyStep: Equatable, Sendable {
    case press(KeyCombo)
    case wait(milliseconds: Int)
}

public struct KeyCombo: Equatable, Sendable {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        // Same bit values as NSEvent.ModifierFlags / CGEventFlags.
        public static let shift = Modifiers(rawValue: 1 << 17)
        public static let control = Modifiers(rawValue: 1 << 18)
        public static let option = Modifiers(rawValue: 1 << 19)
        public static let command = Modifiers(rawValue: 1 << 20)
        public static let numpad = Modifiers(rawValue: 1 << 21)
        public static let function = Modifiers(rawValue: 1 << 23)
    }

    public var keyCode: UInt16
    public var modifiers: Modifiers

    public enum ParseError: Error, CustomStringConvertible {
        case empty, unknownKey(String)
        public var description: String {
            switch self {
            case .empty: return "Empty key combo"
            case .unknownKey(let k): return "Unknown key: \(k)"
            }
        }
    }

    public static func parseStep(_ text: String) throws -> KeyStep {
        let words = text.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == " " }).map(String.init)
        if words.count == 2, words[0].lowercased() == "wait", let ms = Int(words[1]) {
            return .wait(milliseconds: ms)
        }
        return .press(try parse(text))
    }

    public static func parse(_ text: String) throws -> KeyCombo {
        var words = text.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0 == " " || $0 == "+" }).map(String.init)
        // A combo for the space bar or plus key could have been eaten by the separators.
        if text.hasSuffix(" ") || text == " " { words.append("space") }
        guard let keyWord = words.popLast() else { throw ParseError.empty }
        var mods: Modifiers = []
        for w in words {
            let lw = w.lowercased()
            if lw.hasPrefix("flags:"), let n = UInt(lw.dropFirst(6)) {
                mods.insert(Modifiers(rawValue: n & 0x00FF_0000))
                continue
            }
            switch lw {
            case "command", "cmd", "⌘": mods.insert(.command)
            case "option", "opt", "alt", "⌥": mods.insert(.option)
            case "control", "ctrl", "⌃": mods.insert(.control)
            case "shift", "⇧": mods.insert(.shift)
            case "numpad": mods.insert(.numpad)
            case "fn": mods.insert(.function)
            default: throw ParseError.unknownKey(w)
            }
        }
        // Symbol-prefixed forms like "⌘⇧B".
        var key = keyWord
        while let first = key.first, key.count > 1, "⌘⌥⌃⇧".contains(first) {
            switch first {
            case "⌘": mods.insert(.command)
            case "⌥": mods.insert(.option)
            case "⌃": mods.insert(.control)
            default: mods.insert(.shift)
            }
            key.removeFirst()
        }
        guard let code = keyCode(for: key, numpad: mods.contains(.numpad)) else { throw ParseError.unknownKey(key) }
        return KeyCombo(keyCode: code, modifiers: mods.subtracting(.numpad))
    }

    static func keyCode(for key: String, numpad: Bool) -> UInt16? {
        let lower = key.lowercased()
        if lower.hasPrefix("0x"), let n = UInt16(lower.dropFirst(2), radix: 16) { return n }
        if numpad, let code = numpadCodes[lower] { return code }
        if let code = namedKeys[lower] { return code }
        if key.count == 1, let code = ansiCharacterCodes[Character(lower)] { return code }
        return nil
    }

    // Virtual key codes from HIToolbox Events.h (US ANSI layout).
    static let namedKeys: [String: UInt16] = [
        "return": 0x24, "enter": 0x4C, "tab": 0x30, "space": 0x31, "delete": 0x33, "backspace": 0x33,
        "forwarddelete": 0x75, "escape": 0x35, "esc": 0x35, "left": 0x7B, "right": 0x7C, "down": 0x7D,
        "up": 0x7E, "home": 0x73, "end": 0x77, "pageup": 0x74, "pagedown": 0x79, "help": 0x72,
        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76, "f5": 0x60, "f6": 0x61, "f7": 0x62, "f8": 0x64,
        "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F, "f13": 0x69, "f14": 0x6B, "f15": 0x71,
        "f16": 0x6A, "f17": 0x40, "f18": 0x4F, "f19": 0x50, "f20": 0x5A,
    ]

    static let ansiCharacterCodes: [Character: UInt16] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
        "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
        "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18,
        "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20,
        "[": 0x21, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29,
        "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E, ".": 0x2F, "`": 0x32,
    ]

    static let numpadCodes: [String: UInt16] = [
        "0": 0x52, "1": 0x53, "2": 0x54, "3": 0x55, "4": 0x56, "5": 0x57, "6": 0x58, "7": 0x59,
        "8": 0x5B, "9": 0x5C, ".": 0x41, "*": 0x43, "+": 0x45, "/": 0x4B, "-": 0x4E, "=": 0x51,
        "enter": 0x4C, "clear": 0x47,
    ]
}
