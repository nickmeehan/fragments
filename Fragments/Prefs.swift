import Foundation
import FragmentsCore

/// Settings keys shared by SettingsView (@AppStorage) and the launch code. Environment variables override
/// the folder, dictation and action choices so tests and scripts never touch real data, preferences or Wispr Flow.
enum Prefs {
    static let fragmentsDir = "fragmentsDir"
    static let dictateStartHotKey = "dictateStartHotKey"
    static let quietStartHotKey = "quietStartHotKey"
    static let listHotKey = "listHotKey"
    /// What you chose per action in ⌘, Actions, as JSON: `{"remind": {"on": true}}`.
    static let actions = "actions"
    static let dictation = "dictation"
    /// The newest version a notification has told you about, so each is announced once.
    static let announcedUpdate = "announcedUpdate"

    enum Default {
        static let fragmentsDir = "~/.fragments"
        static let dictateStartHotKey = "option+space"
        /// macOS gives it to "Select next source in Input menu" when that shortcut is on.
        static let quietStartHotKey = "control+option+space"
        static let listHotKey = "option+shift+space"
    }

    static func register() {
        UserDefaults.standard.register(defaults: [
            fragmentsDir: Default.fragmentsDir, dictateStartHotKey: Default.dictateStartHotKey,
            quietStartHotKey: Default.quietStartHotKey, listHotKey: Default.listHotKey, actions: "{}", dictation: "{}",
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

    /// `FRAGMENTS_CHOICES_IN_MEMORY` (UI tests): choices last only for this launch, so a test never changes yours.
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
            // What a real write would trigger: AppDelegate re-resolves the actions.
            NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil)
            return
        }
        UserDefaults.standard.set(text, forKey: key)
    }

    /// Changes one action's choices and stores them; ActionHost re-resolves on the defaults change.
    @MainActor static func updateChoice(
        for id: String, dictation: Bool = false, _ change: (inout ActionChoice) -> Void
    ) {
        updateChoices(dictation ? Self.dictation : actions) { choices in
            var choices = choices
            change(&choices[id, default: ActionChoice()])
            return choices
        }
    }

    /// Settings → Claude Code, from before Rex was an action: each old key and the Rex setting it became. Model, effort
    /// and permission mode became none: they are Claude Code's own settings.
    private static let claudeCode = ["projectFolder": "folder"]

    /// Moves what you set in Settings → Claude Code into Rex's settings, once: the old key goes after. With choices
    /// in memory (UI tests) it copies into memory and removes nothing, so a test can set them without touching yours.
    @MainActor static func moveClaudeCodeSettingsToRex() {
        for (old, setting) in claudeCode {
            guard let value = UserDefaults.standard.string(forKey: old), !value.isEmpty else { continue }
            updateChoice(for: "rex") { $0.apply(.setting(key: setting, value: value)) }
            if choicesInMemory == nil { UserDefaults.standard.removeObject(forKey: old) }
        }
    }
}
