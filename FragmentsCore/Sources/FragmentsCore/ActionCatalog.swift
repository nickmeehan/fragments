import Foundation

/// An action or dictation tool file Fragments found, bundled in the app or in `~/.fragments/actions/` or
/// `~/.fragments/dictation/`, and what building it gave.
public struct FoundAction: Equatable, Sendable {
    public enum Origin: String, Sendable {
        case bundled, yours
    }

    public enum Build: Equatable, Sendable {
        case building
        case failed(String)
        case built(Manifest)
    }

    /// The file's name, lowercased and without `.swift` (`id(ofFile:)`): what fragments and your choices call it.
    public var id: String
    public var origin: Origin
    public var program: URL
    public var build: Build

    public init(id: String, origin: Origin, program: URL, build: Build) {
        self.id = id
        self.origin = origin
        self.program = program
        self.build = build
    }

    /// `Rex.swift` is `rex`, so a fragment that says `action: rex` finds it.
    public static func id(ofFile name: String) -> String {
        (name as NSString).deletingPathExtension.lowercased()
    }
}

/// What you chose for one action in the Actions view. Anything unset falls back to the action's own default,
/// so only real choices are stored and a new action needs no migration.
public struct ActionChoice: Codable, Equatable, Sendable {
    public var on: Bool?
    /// Rebinds the action; empty or nil keeps the chord it declares.
    public var chord: String?
    public var settings: [String: String]?

    public init(on: Bool? = nil, chord: String? = nil, settings: [String: String]? = nil) {
        self.on = on
        self.chord = chord
        self.settings = settings
    }
}

/// An action as capture and Settings see it: what it says about itself merged with what you chose.
public struct ActionInfo: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var origin: FoundAction.Origin
    public var program: URL
    /// Nil while it compiles or when it didn't.
    public var manifest: Manifest?
    public var isBuilding: Bool
    /// The chord in effect: yours if you rebound it, else the action's.
    public var chord: KeyCombo?
    /// Offered in capture. False when you turned it off, and when a problem keeps it off.
    public var on: Bool
    /// Why it can't be on, in words for the Actions view.
    public var problem: String?
    /// Only the values you changed; the action supplies its own defaults for the rest.
    public var settings: [String: String]
    /// A dictation tool, from a dictation folder: it starts as a fragment opens rather than on a chord, and only one
    /// is on.
    public var isDictation = false

    /// The capture footer's entry: `⌘⌥↩ Cowork`.
    public var hint: String {
        (chord?.symbols ?? "") + " " + name
    }

    /// Open, run or launch; nil until it has compiled and answered its manifest.
    public var kind: ActionType? {
        manifest.flatMap { ActionType(rawValue: $0.type) }
    }

    /// The SF Symbol it's drawn with: its own, else its kind's, and a run's bolt until it has compiled.
    public var icon: String {
        manifest?.icon ?? kind?.icon ?? ActionType.run.icon
    }

    /// It never answered a manifest: the build failed, and `problem` says how.
    public var didNotCompile: Bool {
        manifest == nil && !isBuilding && problem != nil
    }

    public func appToBringForward(after verb: ActionVerb) -> String? {
        guard kind == .launch, let manifest, let app = manifest.appBundleID else { return nil }
        switch verb {
        case .attach: return app
        case .start: return manifest.startBringsAppForward == true ? app : nil
        case .retitle, .titles, .end: return nil
        }
    }
}

extension ActionChoice {
    /// One edit from the Actions view.
    public enum Change: Equatable, Sendable {
        case on(Bool)
        case chord(String)
        /// Nil or empty goes back to the action's default.
        case setting(key: String, value: String?)
    }

    /// Applies an edit, keeping only what differs from the defaults so the stored JSON stays small.
    public mutating func apply(_ change: Change) {
        switch change {
        case .on(let on):
            self.on = on
        case .chord(let chord):
            self.chord = chord
        case .setting(let key, let value):
            var settings = self.settings ?? [:]
            settings[key] = value.flatMap { $0.isEmpty ? nil : $0 }
            self.settings = settings.isEmpty ? nil : settings
        }
    }
}

/// What the shell runs: `<program> start` when a chord starts an action, `<program> attach` when ↩ in the list comes
/// back to a launch, `<program> retitle` when ⌘T titles one, `<program> end` when ⌘D trashes one. The input goes on
/// stdin.
public struct ActionRun: Equatable, Sendable {
    public var name: String
    public var program: URL
    public var verb: ActionVerb
    public var input: ActionInput
    /// A launch's start and attach print the session to keep; the shell reads it and hands it to `AppModel.started`.
    public var returnsSession: Bool
    public var appToBringForward: String?

    public init(
        name: String, program: URL, verb: ActionVerb = .start, input: ActionInput, returnsSession: Bool = false,
        appToBringForward: String? = nil
    ) {
        self.name = name
        self.program = program
        self.verb = verb
        self.input = input
        self.returnsSession = returnsSession
        self.appToBringForward = appToBringForward
    }
}

/// What the shell runs when the list opens: `<program> titles`, with every fragment that launch action started.
public struct TitlesRun: Equatable, Sendable {
    public var program: URL
    public var input: TitlesInput
}

/// Decides which actions capture offers: merges the bundled ones with yours, applies your choices, and keeps
/// every chord to one action.
public enum ActionCatalog {
    /// Bundled actions arrive off unless they are listed here; one of yours arrives on.
    public static let onByDefault: Set<String> = ["cowork", "rex"]

    /// Chords no action may take, with what owns them.
    public static let reserved: [KeyCombo: String] = {
        var owners: [KeyCombo: String] = [
            KeyCombo(modifiers: .command, key: "return"): "keep",
            KeyCombo(modifiers: [.command, .shift], key: "z"): "the editor",
        ]
        for key in ["a", "c", "v", "x", "z"] { owners[KeyCombo(modifiers: .command, key: key)] = "the editor" }
        for key in ["q", "w", "h", ","] { owners[KeyCombo(modifiers: .command, key: key)] = "macOS" }
        owners[KeyCombo(modifiers: .command, key: "k")] = "the kickoff list"
        return owners
    }()

    /// Who already has this chord, for the Actions view while it records a new one: a reserved owner, or another
    /// action that is on. Nil when it's free.
    public static func owner(of chord: KeyCombo, among actions: [ActionInfo], except id: String) -> String? {
        reserved[chord] ?? actions.first { $0.id != id && $0.on && $0.chord == chord }?.name
    }

    /// The dictation tool a fragment opens with until you turn one on or off.
    public static let defaultDictation = "wisprflow"

    /// The tool that starts as a fragment opens: the one saved on; else, until you've turned any on or off, the
    /// default. Nil is none.
    public static func picked(in dictation: [String: ActionChoice]) -> String? {
        if let on = dictation.first(where: { $0.value.on == true }) { return on.key }
        return dictation.values.contains { $0.on != nil } ? nil : defaultDictation
    }

    /// Your dictation choices after space on a tool in ⌘,: on turns every other off, so at most one is ever on; off
    /// leaves none. Settings stay as they were.
    public static func pick(_ id: String, on: Bool, in dictation: [String: ActionChoice]) -> [String: ActionChoice] {
        var choices = dictation.mapValues { ActionChoice(settings: $0.settings) }
        choices[id, default: ActionChoice()].on = on
        return choices.filter { $0.value != ActionChoice() }
    }

    /// The dictation tools (`tools`, with your `dictation` choices), then the actions (`found`, with `choices`); within
    /// each, bundled ones first, then yours, in file order. One of yours replaces a bundled one with the same id. An
    /// earlier action that is on keeps a chord a later one also wants. Of the tools, only `picked(in:)` is on.
    public static func resolve(
        _ found: [FoundAction], tools: [FoundAction] = [], choices: [String: ActionChoice],
        dictation: [String: ActionChoice] = [:]
    ) -> [ActionInfo] {
        let picked = picked(in: dictation)
        let resolvedTools = ordered(tools).map { tool in
            describe(tool, choice: dictation[tool.id] ?? ActionChoice(), isDictation: true, picked: picked)
        }
        var taken = reserved
        let resolved = ordered(found).map { action in
            var info = describe(action, choice: choices[action.id] ?? ActionChoice(), isDictation: false)
            if info.on, let chord = info.chord {
                if let owner = taken[chord] {
                    info.on = false
                    info.problem = "\(owner) uses \(chord.symbols)."
                } else {
                    taken[chord] = info.name
                }
            }
            return info
        }
        return resolvedTools + resolved
    }

    private static func ordered(_ found: [FoundAction]) -> [FoundAction] {
        let yours = Dictionary(found.filter { $0.origin == .yours }.map { ($0.id, $0) }) { first, _ in first }
        let bundled = found.filter { $0.origin == .bundled }.sorted { $0.id < $1.id }
        return bundled.map { yours[$0.id] ?? $0 }
            + found.filter { $0.origin == .yours && !bundled.map(\.id).contains($0.id) }.sorted { $0.id < $1.id }
    }

    /// `picked` is the tool that's on, for a tool; an action ignores it.
    private static func describe(
        _ action: FoundAction, choice: ActionChoice, isDictation: Bool, picked: String? = nil
    ) -> ActionInfo {
        var info = ActionInfo(
            id: action.id, name: action.id, origin: action.origin, program: action.program, manifest: nil,
            isBuilding: false, chord: nil, on: false, problem: nil, settings: choice.settings ?? [:],
            isDictation: isDictation)
        let wanted = choice.on ?? (action.origin == .yours || onByDefault.contains(action.id))
        switch action.build {
        case .building:
            info.isBuilding = true
        case .failed(let log):
            info.problem = "It didn't compile:\n" + log
        case .built(let manifest):
            info.manifest = manifest
            info.name = manifest.name
            if let problem = problem(with: manifest) ?? folderProblem(manifest, isDictation: info.isDictation) {
                info.problem = problem
                break
            }
            if isDictation {
                info.on = action.id == picked
                break
            }
            let written = choice.chord.flatMap { $0.isEmpty ? nil : $0 } ?? manifest.chord
            switch chordProblem(written) {
            case .some(let problem): info.problem = problem
            case .none:
                info.chord = KeyCombo(written)
                info.on = wanted
            }
        }
        return info
    }

    private static func problem(with manifest: Manifest) -> String? {
        if manifest.protocol > Manifest.currentProtocol {
            return "It needs a newer Fragments (interface \(manifest.protocol))."
        }
        if ActionType(rawValue: manifest.type) == nil {
            return "This version of Fragments can't run “\(manifest.type)” actions yet."
        }
        return nil
    }

    /// The folder says what it is, so a file in the other kind's folder says where it goes instead.
    private static func folderProblem(_ manifest: Manifest, isDictation: Bool) -> String? {
        switch (isDictation, manifest.type == ActionType.dictation.rawValue) {
        case (true, false): "It's an action, not a dictation tool: it goes in ~/.fragments/actions."
        case (false, true): "It's a dictation tool: it goes in ~/.fragments/dictation."
        default: nil
        }
    }

    /// Nil when the chord can be bound. Reserved chords are reported later with their owner, like any clash.
    static func chordProblem(_ written: String) -> String? {
        guard let chord = KeyCombo(written) else { return "“\(written)” isn't a key combination." }
        guard chord.modifiers.contains(.command) else {
            return "\(chord.symbols) needs ⌘: without it the key types into the editor."
        }
        return nil
    }
}
