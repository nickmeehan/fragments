import Foundation
import Observation

@MainActor @Observable
public final class AppModel {
    public enum Mode: Equatable, Sendable {
        case capture
        case list
        case detail(Fragment.ID)
        case kickoffs
        case actions
        case actionSettings(String, dictation: Bool = false)
        case actionProblem(String, dictation: Bool = false)
        case update
    }

    public enum Command: Equatable, Sendable {
        case ignored
        case handled
        case close
        case keep
        case startDictation
        case start(ActionRun)
        case retitle(ActionRun)
        case end(ActionRun)
        case choose(String, ActionChoice.Change, dictation: Bool = false)
        case chooseDictation(String, on: Bool)
        case revealActions
        case revealDictation
        case install(Update)

        public var usage: Usage? {
            switch self {
            case .keep: .fragmentCreate(.note)
            case .start(let run): run.usage
            default: nil
            }
        }
    }

    public struct Kickoff: Equatable, Sendable {
        public var id: String
        public var name: String
        public var chord: KeyCombo
        public var icon: String
    }

    public static let keep = "keep"
    public static let kickoffsChord = KeyCombo(modifiers: .command, key: "k")
    public static let actionsChord = KeyCombo(modifiers: .command, key: ",")
    public static let jumpChords = (1...9).map { KeyCombo(modifiers: .command, key: "\($0)") }
    public static let newChord = KeyCombo(modifiers: .command, key: "n")
    public static let titleChord = KeyCombo(modifiers: .command, key: "t")
    public static let trashChord = KeyCombo(modifiers: .command, key: "d")

    public private(set) var mode: Mode = .capture
    public var draft = ""
    public private(set) var fragments: [Fragment] = []
    public private(set) var selection = 0
    public var actions: [ActionInfo] = []
    public let store: FragmentStore

    public private(set) var kickoffFilter = ""
    public private(set) var kickoffSelection = 0
    public private(set) var actionSelection = 0
    public private(set) var isRecording = false
    public private(set) var recordingProblem: String?
    public private(set) var settingSelection = 0
    public private(set) var isEditingSetting = false
    public var settingDraft = ""
    public private(set) var isTitling = false
    public var titleDraft = ""
    public private(set) var listFilter = ""
    public private(set) var update: Update?
    public private(set) var reports: [Fragment.ID: Report] = [:]
    public private(set) var isInstalling = false
    public private(set) var updateProblem: String?

    public init(store: FragmentStore) {
        self.store = store
    }

    public var captureHints: [String] {
        captureHints(actionLimit: nil)
    }

    public func captureHints(actionLimit: Int?) -> [String] {
        let hints = actions.filter { $0.on && !$0.isDictation }.map(\.hint)
        return ["⌘↩ keep"] + hints.prefix(actionLimit ?? hints.count) + ["⌘K all", "esc discard"]
    }

    public var kickoffs: [Kickoff] {
        let all = actions.compactMap { action -> Kickoff? in
            guard action.on, let chord = action.chord, action.kind != nil else { return nil }
            return Kickoff(id: action.id, name: action.name, chord: chord, icon: action.icon)
        }
        guard !kickoffFilter.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(kickoffFilter) }
    }

    public var shown: [Fragment] {
        guard !listFilter.isEmpty else { return fragments }
        return fragments.filter {
            $0.text.localizedCaseInsensitiveContains(listFilter)
                || ($0.title?.localizedCaseInsensitiveContains(listFilter) ?? false)
        }
    }

    public func icon(for fragment: Fragment) -> String {
        guard fragment.session != nil else { return "note.text" }
        return action(fragment.action)?.icon ?? ActionType.launch.icon
    }

    public func action(_ id: String, dictation: Bool = false) -> ActionInfo? {
        actions.first { $0.id == id && $0.isDictation == dictation }
    }

    public var selectedIsWorking: Bool {
        guard shown.indices.contains(selection) else { return false }
        let fragment = shown[selection]
        return action(fragment.action)?.reporting != nil && reports[fragment.id]?.state == .working
    }

    public var dictationTool: ActionInfo? {
        actions.first { $0.isDictation && $0.on }
    }

    public var selectedAction: ActionInfo? {
        actions.indices.contains(actionSelection) ? actions[actionSelection] : nil
    }

    private var revealFolder: Command {
        selectedAction?.isDictation == true ? .revealDictation : .revealActions
    }

    public func beginCapture(text: String = "") {
        mode = .capture
        draft = text
    }

    public func showList() {
        clearFilter()
        reload()
        selection = min(selection, max(fragments.count - 1, 0))
        isTitling = false
        mode = .list
    }

    public func reload() {
        fragments = (try? store.all()) ?? []
    }

    public func showUpdate(_ update: Update) {
        self.update = update
        mode = .update
    }

    public func installFailed(_ problem: String) {
        isInstalling = false
        updateProblem = problem
    }

    public func setKickoffFilter(_ text: String) {
        kickoffFilter = text
        kickoffSelection = 0
    }

    public func setListFilter(_ text: String) {
        guard text != listFilter else { return }
        listFilter = text
        selection = 0
    }

    public func started(_ id: Fragment.ID, session: Session) {
        guard var fragment = (try? store.all())?.first(where: { $0.id == id }), fragment.session != session else {
            return
        }
        fragment.session = session
        try? store.save(fragment)
        if mode == .list { reload() }
    }

    public var titleRuns: [LaunchedRun] {
        runs(.titles, for: actions.filter { $0.kind == .launch }, in: fragments)
    }

    public var stateRuns: [LaunchedRun] {
        runs(.states, for: actions.filter { $0.reporting == .asked }, in: (try? store.all()) ?? [])
    }

    public var watchRuns: [LaunchedRun] {
        runs(.watch, for: actions.filter { $0.reporting == .told }, in: (try? store.all()) ?? [])
    }

    private func runs(_ verb: ActionVerb, for actions: [ActionInfo], in fragments: [Fragment]) -> [LaunchedRun] {
        actions.compactMap { action in
            let launched = fragments.filter { $0.action == action.id && $0.session != nil }
            guard !launched.isEmpty else { return nil }
            return LaunchedRun(
                program: action.program, verb: verb,
                input: LaunchedInput(fragments: launched, settings: action.settings))
        }
    }

    public func adoptStates(_ states: [Fragment.ID: Report?], asked: [Fragment] = []) {
        for fragment in asked where states[fragment.id] == nil { reports[fragment.id] = nil }
        for (id, report) in states { reports[id] = report }
    }

    public func forgetStates(of fragments: [Fragment]) {
        for fragment in fragments { reports[fragment.id] = nil }
    }

    public func adoptTitles(_ titles: [Fragment.ID: String?], asked: [Fragment]) {
        let saved = (try? store.all()) ?? []
        var changed = false
        for question in asked {
            guard let title = titles[question.id], var fragment = saved.first(where: { $0.id == question.id }),
                fragment.title == question.title, fragment.title != title
            else { continue }
            fragment.title = title
            try? store.save(fragment)
            changed = true
        }
        if changed, mode == .list { reload() }
    }

    public func handle(_ key: Key) -> Command {
        switch mode {
        case .capture: return handleCapture(key)
        case .list: return isTitling ? handleTitling(key) : handleList(key)
        case .detail(let id): return handleDetail(key, id: id)
        case .kickoffs: return handleKickoffs(key)
        case .actions: return isRecording ? handleRecording(key) : handleActions(key)
        case .actionSettings(let id, let dictation):
            return isEditingSetting
                ? handleEditing(key, id: id, dictation: dictation) : handleSettings(key, id: id, dictation: dictation)
        case .actionProblem: return handleProblem(key)
        case .update: return handleUpdate(key)
        }
    }

    @discardableResult
    public func commit(action: String) -> Fragment? {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let fragment = Fragment(text: text, action: action)
        try? store.save(fragment)
        draft = ""
        return fragment
    }

    private func handleCapture(_ key: Key) -> Command {
        switch key {
        case .escape:
            return .close
        case .enter(.command):
            return commit(action: AppModel.keep) == nil ? .close : .keep
        case .enter(let modifiers) where modifiers.contains(.command):
            return start(KeyCombo(modifiers: modifiers, key: "return")) ?? .handled
        case .command(AppModel.kickoffsChord):
            kickoffFilter = ""
            kickoffSelection = 0
            mode = .kickoffs
            return .handled
        case .command(let chord):
            return start(chord) ?? .ignored
        default:
            return .ignored
        }
    }

    private func handleKickoffs(_ key: Key) -> Command {
        switch key {
        case .escape:
            mode = .capture
        case .up:
            kickoffSelection = max(kickoffSelection - 1, 0)
        case .down:
            kickoffSelection = min(kickoffSelection + 1, max(kickoffs.count - 1, 0))
        case .enter([]):
            let offered = kickoffs
            guard offered.indices.contains(kickoffSelection) else { return .handled }
            let id = offered[kickoffSelection].id
            return action(id).map { start($0) } ?? .handled
        case .enter:
            break
        default:
            return .ignored
        }
        return .handled
    }

    private func start(_ chord: KeyCombo) -> Command? {
        actions.first { $0.on && $0.chord == chord }.map { start($0) }
    }

    private func start(_ action: ActionInfo) -> Command {
        guard let fragment = commit(action: action.id) else { return .close }
        let input = ActionInput(fragment: fragment, settings: action.settings)
        return .start(
            ActionRun(
                name: action.name, program: action.program, input: input, returnsSession: action.kind == .launch,
                appToBringForward: action.appToBringForward(after: .start),
                usage: .fragmentCreate(Usage.Kind(action))))
    }

    private func handleList(_ key: Key) -> Command {
        switch key {
        case .escape:
            guard listFilter.isEmpty else {
                clearFilter()
                return .handled
            }
            return .close
        case .down:
            move(1)
        case .up:
            move(-1)
        case .enter:
            return open(selection)
        case .command(AppModel.actionsChord):
            actionSelection = min(actionSelection, max(actions.count - 1, 0))
            isRecording = false
            mode = .actions
        case .command(AppModel.newChord):
            beginCapture()
            return .startDictation
        case .command(AppModel.titleChord):
            guard shown.indices.contains(selection) else { break }
            titleDraft = shown[selection].title ?? ""
            isTitling = true
        case .command(AppModel.trashChord):
            return trashSelected()
        case .command(let chord):
            guard let index = AppModel.jumpChords.firstIndex(of: chord) else { return .ignored }
            return open(index)
        default:
            return .ignored
        }
        return .handled
    }

    private func handleDetail(_ key: Key, id: Fragment.ID) -> Command {
        switch key {
        case .escape: break
        case .enter(let modifiers) where modifiers.contains(.command): break
        default: return .ignored
        }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if var fragment = fragments.first(where: { $0.id == id }), fragment.text != text, !text.isEmpty {
            fragment.text = text
            try? store.save(fragment)
        }
        showList()
        return .handled
    }

    private func move(_ delta: Int) {
        selection = min(max(selection + delta, 0), max(shown.count - 1, 0))
    }

    private func open(_ index: Int) -> Command {
        guard shown.indices.contains(index) else { return .handled }
        let fragment = shown[index]
        selection = index
        if let run = launchRun(.attach, fragment) { return .start(run) }
        draft = fragment.text
        mode = .detail(fragment.id)
        return .handled
    }

    private func handleTitling(_ key: Key) -> Command {
        switch key {
        case .escape:
            isTitling = false
            return .handled
        case .enter:
            isTitling = false
            return retitleSelected()
        default:
            return .ignored
        }
    }

    private func retitleSelected() -> Command {
        guard shown.indices.contains(selection) else { return .handled }
        var fragment = shown[selection]
        let oneLineTitle = titleDraft.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        fragment.title = oneLineTitle.isEmpty ? nil : oneLineTitle
        guard fragment.title != shown[selection].title else { return .handled }
        try? store.save(fragment)
        reload()
        selection = min(selection, max(shown.count - 1, 0))
        return launchRun(.retitle, fragment).map { .retitle($0) } ?? .handled
    }

    private func launchRun(_ verb: ActionVerb, _ fragment: Fragment) -> ActionRun? {
        guard fragment.session != nil,
            let action = actions.first(where: { $0.id == fragment.action && $0.kind == .launch })
        else { return nil }
        let input = ActionInput(fragment: fragment, settings: action.settings)
        return ActionRun(
            name: action.name, program: action.program, verb: verb, input: input, returnsSession: verb == .attach,
            appToBringForward: action.appToBringForward(after: verb),
            usage: verb == .attach ? .sessionResume : nil)
    }

    private func trashSelected() -> Command {
        guard shown.indices.contains(selection), !selectedIsWorking else { return .handled }
        let fragment = shown[selection]
        let trashed = (try? store.trash(fragment)) != nil
        reload()
        selection = min(selection, max(shown.count - 1, 0))
        guard trashed else { return .handled }
        reports[fragment.id] = nil
        return launchRun(.end, fragment).map { .end($0) } ?? .handled
    }

    private func clearFilter() {
        let id = shown.indices.contains(selection) ? shown[selection].id : nil
        listFilter = ""
        selection = fragments.firstIndex { $0.id == id } ?? 0
    }

    private func handleActions(_ key: Key) -> Command {
        switch key {
        case .escape:
            showList()
        case .down:
            moveAction(1)
        case .up:
            moveAction(-1)
        case .enter([]):
            guard let action = selectedAction else { break }
            if action.manifest != nil {
                settingSelection = 0
                isEditingSetting = false
                mode = .actionSettings(action.id, dictation: action.isDictation)
            } else if action.didNotCompile {
                mode = .actionProblem(action.id, dictation: action.isDictation)
            }
        case .char(let character, let modifiers) where modifiers.isEmpty:
            switch character {
            case "j": moveAction(1)
            case "k": moveAction(-1)
            case "o": return revealFolder
            case " ":
                guard let action = selectedAction, action.manifest != nil else { break }
                if action.isDictation { return .chooseDictation(action.id, on: !action.on) }
                return .choose(action.id, .on(!action.on))
            case "r":
                guard let action = selectedAction, action.manifest != nil, !action.isDictation else { break }
                isRecording = true
                recordingProblem = nil
            default: break
            }
        default:
            break
        }
        return .handled
    }

    private func handleRecording(_ key: Key) -> Command {
        let chord: KeyCombo
        switch key {
        case .escape:
            isRecording = false
            recordingProblem = nil
            return .handled
        case .command(let pressed):
            chord = pressed
        case .enter(let modifiers) where modifiers.contains(.command):
            chord = KeyCombo(modifiers: modifiers, key: "return")
        default:
            return .handled
        }
        guard let action = selectedAction else { return .handled }
        if let owner = ActionCatalog.owner(of: chord, among: actions, except: action.id) {
            recordingProblem = "\(chord.symbols) is \(owner)'s. Press another."
            return .handled
        }
        isRecording = false
        recordingProblem = nil
        return .choose(action.id, .chord(chord.written))
    }

    private func moveAction(_ delta: Int) {
        actionSelection = min(max(actionSelection + delta, 0), max(actions.count - 1, 0))
    }

    private func settings(of id: String, dictation: Bool) -> (ActionInfo, [SettingSpec])? {
        guard let action = action(id, dictation: dictation), let specs = action.manifest?.settings else { return nil }
        return (action, specs)
    }

    private func handleSettings(_ key: Key, id: String, dictation: Bool) -> Command {
        guard let (action, specs) = settings(of: id, dictation: dictation) else {
            mode = .actions
            return .handled
        }
        switch key {
        case .escape:
            mode = .actions
        case .down, .char("j", []):
            settingSelection = min(settingSelection + 1, max(specs.count - 1, 0))
        case .up, .char("k", []):
            settingSelection = max(settingSelection - 1, 0)
        case .enter([]):
            guard specs.indices.contains(settingSelection) else { break }
            let spec = specs[settingSelection]
            let current = action.settings[spec.key] ?? spec.defaultValue ?? ""
            switch spec.kind {
            case .text, .folder:
                settingDraft = action.settings[spec.key] ?? ""
                isEditingSetting = true
            case .toggle:
                return choose(action, spec, current == "true" ? "false" : "true")
            case .choice:
                let options = (spec.optional ? [""] : []) + (spec.choices ?? [])
                guard !options.isEmpty else { break }
                let next = options[((options.firstIndex(of: current) ?? -1) + 1) % options.count]
                return choose(action, spec, next)
            }
        default:
            break
        }
        return .handled
    }

    private func handleEditing(_ key: Key, id: String, dictation: Bool) -> Command {
        switch key {
        case .escape:
            isEditingSetting = false
            return .handled
        case .enter:
            isEditingSetting = false
            guard let (action, specs) = settings(of: id, dictation: dictation),
                specs.indices.contains(settingSelection)
            else { return .handled }
            return choose(action, specs[settingSelection], settingDraft)
        default:
            return .ignored
        }
    }

    private func choose(_ action: ActionInfo, _ spec: SettingSpec, _ value: String) -> Command {
        .choose(
            action.id, .setting(key: spec.key, value: value == spec.defaultValue ? nil : value),
            dictation: action.isDictation)
    }

    private func handleProblem(_ key: Key) -> Command {
        switch key {
        case .escape: mode = .actions
        case .char("o", []): return revealFolder
        default: break
        }
        return .handled
    }

    private func handleUpdate(_ key: Key) -> Command {
        switch key {
        case .escape:
            return .close
        case .enter([]):
            guard let update, !isInstalling else { break }
            isInstalling = true
            updateProblem = nil
            return .install(update)
        default:
            break
        }
        return .handled
    }
}
