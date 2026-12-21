public struct Modifiers: OptionSet, Hashable, Sendable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let command = Modifiers(rawValue: 1)
    public static let shift = Modifiers(rawValue: 2)
    public static let option = Modifiers(rawValue: 4)
    public static let control = Modifiers(rawValue: 8)

    public var symbols: String {
        var symbols = ""
        if contains(.command) { symbols += "⌘" }
        if contains(.shift) { symbols += "⇧" }
        if contains(.option) { symbols += "⌥" }
        if contains(.control) { symbols += "⌃" }
        return symbols
    }
}

public enum Key: Equatable, Sendable {
    case char(Character, Modifiers)
    case enter(Modifiers)
    case command(KeyCombo)
    case escape
    case up
    case down
}

public struct KeyCombo: Hashable, Sendable {
    public var modifiers: Modifiers
    public var key: String

    public init(modifiers: Modifiers, key: String) {
        self.modifiers = modifiers
        self.key = key
    }

    public init?(_ string: String) {
        let parts = string.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.last, !last.isEmpty else { return nil }
        var modifiers = Modifiers()
        for part in parts.dropLast() {
            switch part {
            case "cmd", "command", "⌘": modifiers.insert(.command)
            case "shift", "⇧": modifiers.insert(.shift)
            case "option", "opt", "alt", "⌥": modifiers.insert(.option)
            case "control", "ctrl", "⌃": modifiers.insert(.control)
            default: return nil
            }
        }
        self.modifiers = modifiers
        key = ["enter": "return", "esc": "escape"][last] ?? last
    }

    public var written: String {
        let names: [(Modifiers, String)] = [
            (.command, "cmd"), (.shift, "shift"), (.option, "option"), (.control, "control"),
        ]
        return (names.filter { modifiers.contains($0.0) }.map(\.1) + [key]).joined(separator: "+")
    }

    public var symbols: String {
        let glyphs = ["return": "↩", "space": "Space", "tab": "⇥", "delete": "⌫", "escape": "esc"]
        return modifiers.symbols + (glyphs[key] ?? key.uppercased())
    }
}
