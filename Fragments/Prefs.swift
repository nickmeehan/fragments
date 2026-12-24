import Foundation
import FragmentsCore

enum Prefs {
    static let fragmentsDir = "fragmentsDir"
    static let dictateStartHotKey = "dictateStartHotKey"
    static let quietStartHotKey = "quietStartHotKey"
    static let listHotKey = "listHotKey"
    static let actions = "actions"
    static let dictation = "dictation"
    static let announcedUpdate = "announcedUpdate"
    static let shareUsage = "shareUsage"
    static let crashesSince = "crashesSince"
    static let crashOnUncaughtExceptions = "NSApplicationCrashOnExceptions"

    enum Default {
        static let fragmentsDir = "~/.fragments"
        static let dictateStartHotKey = "option+space"
        static let quietStartHotKey = "control+option+space"
        static let listHotKey = "option+shift+space"
    }

    static func register() {
        UserDefaults.standard.register(defaults: [
            fragmentsDir: Default.fragmentsDir, dictateStartHotKey: Default.dictateStartHotKey,
            quietStartHotKey: Default.quietStartHotKey, listHotKey: Default.listHotKey, actions: "{}", dictation: "{}",
            shareUsage: true,
            crashOnUncaughtExceptions: true,
        ])
    }

    static func string(_ key: String) -> String {
        UserDefaults.standard.string(forKey: key) ?? ""
    }

    static var fragmentsDirectory: URL {
        let path = ProcessInfo.processInfo.environment["FRAGMENTS_DIR"] ?? string(fragmentsDir)
        return URL(filePath: (path as NSString).expandingTildeInPath)
    }

    static var dictationAllowed: Bool {
        ProcessInfo.processInfo.environment["FRAGMENTS_NO_DICTATION"] == nil
    }

    @MainActor private static var choicesInMemory: [String: String]? =
        ProcessInfo.processInfo.environment["FRAGMENTS_CHOICES_IN_MEMORY"] == nil ? nil : [:]

    @MainActor private static func choices(_ key: String) -> [String: ActionChoice] {
        let json = choicesInMemory.map { $0[key] ?? "{}" } ?? string(key)
        return (try? ActionWire.decoder.decode([String: ActionChoice].self, from: Data(json.utf8))) ?? [:]
    }

    @MainActor static var actionChoices: [String: ActionChoice] { choices(actions) }
    @MainActor static var dictationChoices: [String: ActionChoice] { choices(dictation) }

    @MainActor static func updateChoices(
        _ key: String, _ change: ([String: ActionChoice]) -> [String: ActionChoice]
    ) {
        guard let json = try? ActionWire.encoder.encode(change(choices(key))) else { return }
        let text = String(decoding: json, as: UTF8.self)
        guard choicesInMemory == nil else {
            choicesInMemory?[key] = text
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
            return
        }
        UserDefaults.standard.set(text, forKey: key)
    }

    @MainActor static func updateChoice(
        for id: String, dictation: Bool = false, _ change: (inout ActionChoice) -> Void
    ) {
        updateChoices(dictation ? Self.dictation : actions) { choices in
            var choices = choices
            change(&choices[id, default: ActionChoice()])
            return choices
        }
    }

    private static let rexSettingByClaudeCodeKey = ["projectFolder": "folder"]

    @MainActor static func moveClaudeCodeSettingsToRex() {
        for (old, setting) in rexSettingByClaudeCodeKey {
            guard let value = UserDefaults.standard.string(forKey: old), !value.isEmpty else { continue }
            updateChoice(for: "rex") { $0.apply(.setting(key: setting, value: value)) }
            if choicesInMemory == nil { UserDefaults.standard.removeObject(forKey: old) }
        }
    }
}
