import Foundation
import Testing

@testable import Cowork
@testable import FragmentsAction
@testable import FragmentsCore
@testable import Rex
@testable import T3Code
@testable import WisprFlow

private struct Remind: RunAction {
    static let name = "Remind"
    static let chord: Chord = "cmd+control+return"

    @Setting("Project folder", kind: .folder) var folder = "~/code"
    @Setting("Model", placeholder: "default") var model: String?
    @Setting("Effort", choices: ["low", "high"]) var effort: String?
    @Setting("Notify") var notify = false

    func run(_ fragment: Fragment) throws {}
}

private let sample = Fragment(
    id: "20261111-090000-00ff", createdAt: Date(timeIntervalSince1970: 1_800_000_000), text: "buy stamps",
    action: "remind")

private func respond(
    _ verb: String?, _ input: ActionInput? = nil, perform: (Remind, Fragment) throws -> Void = { _, _ in }
) throws -> Data? {
    let data = try input.map { try ActionWire.encoder.encode($0) } ?? Data("nope".utf8)
    return try ActionProgram.respond(
        to: verb, input: { data }, as: Remind.self, type: .run,
        perform: { action, _, fragment in
            try perform(action, fragment)
            return nil
        })
}

private struct Ticket: LaunchAction {
    static let name = "Ticket"
    static let chord: Chord = "cmd+t"

    @Setting("Folder", kind: .folder) var folder = "/work"

    func start(_ fragment: Fragment) throws -> Session { Session(id: "T-\(fragment.text.count)", folder: folder) }
    func attach(_ fragment: Fragment, to session: Session) throws -> Session {
        Session(id: session.id + " again", folder: folder)
    }
}

private func launch(_ verb: String, _ fragment: Fragment) throws -> Data? {
    let data = try ActionWire.encoder.encode(ActionInput(fragment: fragment))
    return try ActionProgram.respond(
        to: verb, input: { data }, as: Ticket.self, type: .launch, perform: ActionProgram.launch)
}

private func launchTitles(_ fragments: [Fragment]) throws -> Data? {
    try launched("titles", fragments, as: Ticket.self)
}

private func launched<A: LaunchAction>(
    _ verb: String, _ fragments: [Fragment], as action: A.Type, emit: @escaping @Sendable (Data) -> Void = { _ in }
) throws -> Data? {
    let data = try ActionWire.encoder.encode(LaunchedInput(fragments: fragments))
    return try ActionProgram.respond(
        to: verb, input: { data }, as: A.self, type: .launch,
        launched: { action, verb, fragments, emit in
            try ActionProgram.launched(action, verb, fragments, emit: emit)
        }, emit: emit, perform: { action, verb, fragment in try ActionProgram.launch(action, verb, fragment) })
}

private struct Chore: ReportsState {
    static let name = "Chore"
    static let chord: Chord = "cmd+j"

    func start(_ fragment: Fragment) throws -> Session { Session(id: "C-\(fragment.id)") }
    func attach(_ fragment: Fragment, to session: Session) throws -> Session { session }
    func states(of fragments: [Fragment]) throws -> [Fragment.ID: Report] {
        Dictionary(uniqueKeysWithValues: fragments.map { ($0.id, Report(.needsYou, because: "due today")) })
    }
}

private struct Pager: WatchesState {
    static let name = "Pager"
    static let chord: Chord = "cmd+p"

    func start(_ fragment: Fragment) throws -> Session { Session(id: "P-\(fragment.id)") }
    func attach(_ fragment: Fragment, to session: Session) throws -> Session { session }
    func watch(_ fragments: [Fragment], report: @escaping @Sendable ([Fragment.ID: Report?]) -> Void) throws {
        report(Dictionary(uniqueKeysWithValues: fragments.map { ($0.id, Report(.working)) }))
        if let first = fragments.first { report([first.id: nil]) }
    }
}

private func watched<A: LaunchAction>(_ fragments: [Fragment], as action: A.Type) throws -> String {
    let url = FileManager.default.temporaryDirectory.appending(path: "watch-\(UUID().uuidString)")
    _ = FileManager.default.createFile(atPath: url.path, contents: nil)
    defer { try? FileManager.default.removeItem(at: url) }
    let stdout = try FileHandle(forWritingTo: url)
    _ = try? launched("watch", fragments, as: A.self, emit: { stdout.write($0) })
    try stdout.close()
    return try String(contentsOf: url, encoding: .utf8)
}

private struct Listen: DictationTool {
    static let name = "Listen"

    struct Started: Error, Equatable {
        let language: String
    }

    @Setting("Language", choices: ["en", "fr"]) var language = "en"

    func start() throws { throw Started(language: language) }
}

@Suite struct DictationProgramTests {
    @Test func theManifestHasNoChordAndAMicrophone() {
        let manifest = ActionProgram.manifest(of: Listen.self)
        #expect(manifest.type == "dictation")
        #expect(manifest.chord == "")
        #expect(manifest.icon == "mic")
        #expect(manifest.settings.map(\.key) == ["language"])
    }

    @Test func startGetsTheSettingsYouChanged() throws {
        let input = try ActionWire.encoder.encode(DictationInput(settings: ["language": "fr"]))
        #expect(throws: Listen.Started(language: "fr")) {
            try ActionProgram.respond(to: "start", input: { input }, as: Listen.self)
        }
    }

    @Test func aDictationToolOnlyStarts() {
        #expect(throws: (any Error).self) {
            try ActionProgram.respond(to: "attach", input: { Data() }, as: Listen.self)
        }
    }

    @Test func wisprFlowStartsHandsFree() {
        #expect(
            ActionProgram.manifest(of: WisprFlow.self)
                == Manifest(name: "Wispr Flow", chord: "", type: "dictation", icon: "mic"))
        #expect(WisprFlow.link.absoluteString == "wispr-flow://start-hands-free")
    }
}

@Suite struct ActionProgramTests {
    @Test func theManifestDescribesTheActionAndEverySetting() throws {
        let manifest = ActionProgram.manifest(of: Remind.self, type: .run)
        #expect(manifest.protocol == 1)
        #expect(manifest.name == "Remind")
        #expect(manifest.chord == "cmd+control+return")
        #expect(manifest.type == "run")
        #expect(manifest.icon == "bolt", "Remind names no icon, so it gets its kind's")
        #expect(
            manifest.settings == [
                SettingSpec(key: "folder", label: "Project folder", kind: .folder, defaultValue: "~/code"),
                SettingSpec(key: "model", label: "Model", kind: .text, placeholder: "default", optional: true),
                SettingSpec(key: "effort", label: "Effort", kind: .choice, choices: ["low", "high"], optional: true),
                SettingSpec(key: "notify", label: "Notify", kind: .toggle, defaultValue: "false"),
            ])
    }

    @Test func manifestIsTheJSONFragmentsCaches() throws {
        let data = try #require(try respond("manifest"))
        let manifest = try ActionWire.decoder.decode(Manifest.self, from: data)
        #expect(manifest == ActionProgram.manifest(of: Remind.self, type: .run))
    }

    @Test func startFillsTheSettingsAndPassesTheFragment() throws {
        let input = ActionInput(
            fragment: sample, settings: ["model": "opus", "notify": "true", "folder": "~/elsewhere", "gone": "x"])
        var seen: [String] = []
        let output = try respond("start", input) { action, fragment in
            seen = [
                fragment.text, action.folder, action.model ?? "nil", action.effort ?? "nil", String(action.notify),
            ]
        }
        #expect(output == nil)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(seen == ["buy stamps", home + "/elsewhere", "opus", "nil", "true"])
    }

    @Test func emptyMeansUnsetAndDefaultsExpandTheirTilde() throws {
        let input = ActionInput(fragment: sample, settings: ["model": ""])
        var seen: [String] = []
        _ = try respond("start", input) { action, _ in
            seen = [action.folder, action.model ?? "nil", String(action.notify)]
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        #expect(seen == [home + "/code", "nil", "false"])
    }

    @Test func unreadableInputAndUnknownVerbsFail() {
        #expect(throws: ActionProgram.Failure.self) { try respond("start") }
        #expect(throws: ActionProgram.Failure.self) { try respond(nil, ActionInput(fragment: sample)) }
    }

    @Test func anErrorTheActionThrowsComesBack() {
        struct Refused: Error {}
        let input = ActionInput(fragment: sample)
        #expect(throws: Refused.self) {
            try respond("start", input) { _, _ in throw Refused() }
        }
    }

    @Test func aLaunchPrintsTheSessionItStarted() throws {
        let output = try #require(try launch("start", sample))
        #expect(
            try ActionWire.decoder.decode(LaunchResult.self, from: output).session
                == Session(id: "T-10", folder: "/work"))
        #expect(ActionProgram.manifest(of: Ticket.self, type: .launch).type == "launch")
    }

    @Test func aLaunchNamesNoAppAndStartBringsNothingForwardUnlessItSaysSo() {
        let ticket = ActionProgram.manifest(of: Ticket.self, type: .launch)
        #expect(ticket.appBundleID == nil)
        #expect(ticket.startBringsAppForward == false)
        let remind = ActionProgram.manifest(of: Remind.self, type: .run)
        #expect(remind.appBundleID == nil)
        #expect(remind.startBringsAppForward == nil)
    }

    @Test func attachGetsTheSessionBackAndPrintsTheOneToKeep() throws {
        var started = sample
        started.session = Session(id: "T-7")
        let output = try #require(try launch("attach", started))
        #expect(
            try ActionWire.decoder.decode(LaunchResult.self, from: output).session
                == Session(id: "T-7 again", folder: "/work"))
    }

    @Test func titlesSayNothingAboutAnyFragmentUnlessTheActionWritesThem() throws {
        var started = sample
        started.session = Session(id: "T-7")
        let output = try #require(try launchTitles([started, sample]))
        #expect(try ActionWire.decoder.decode(TitlesResult.self, from: output) == TitlesResult(titles: [:]))
        #expect(throws: ActionProgram.Failure.self) { try respond("titles", ActionInput(fragment: sample)) }
    }

    @Test func theManifestSaysHowAnActionReports() {
        #expect(ActionProgram.manifest(of: Chore.self, type: .launch).reports == "asked")
        #expect(ActionProgram.manifest(of: Pager.self, type: .launch).reports == "told")
        #expect(ActionProgram.manifest(of: Ticket.self, type: .launch).reports == nil)
        #expect(ActionProgram.manifest(of: Remind.self, type: .run).reports == nil)
    }

    @Test func statesAnswerForEveryFragmentAtOnce() throws {
        var other = sample
        other.id = "20261111-090000-00fe"
        let output = try #require(try launched("states", [sample, other], as: Chore.self))
        #expect(
            try ActionWire.decoder.decode(StatesResult.self, from: output)
                == StatesResult(states: [
                    sample.id: Report(.needsYou, because: "due today"),
                    other.id: Report(.needsYou, because: "due today"),
                ]))
    }

    @Test func watchPrintsALineAtEachReport() throws {
        var other = sample
        other.id = "20261111-090000-00fe"
        #expect(try launched("watch", [sample], as: Pager.self) == nil)
        #expect(
            try watched([sample, other], as: Pager.self) == """
                {"states":{"\(other.id)":{"state":"working"},"\(sample.id)":{"state":"working"}}}
                {"states":{"\(sample.id)":null}}

                """)
    }

    @Test func anActionThatDoesNotReportRefusesStatesAndWatch() {
        #expect(throws: ActionProgram.Failure.self) { try launched("states", [sample], as: Ticket.self) }
        #expect(throws: ActionProgram.Failure.self) { try launched("watch", [sample], as: Ticket.self) }
        #expect(throws: ActionProgram.Failure.self) { try launched("states", [sample], as: Pager.self) }
        #expect(throws: ActionProgram.Failure.self) { try respond("states", ActionInput(fragment: sample)) }
    }

    @Test func reportsSurviveTheWire() throws {
        let result = StatesResult(states: ["a": Report(.needsYou, because: "asking to run ls"), "b": nil])
        let data = try ActionWire.encoder.encode(result)
        #expect(
            String(decoding: data, as: UTF8.self)
                == #"{"states":{"a":{"because":"asking to run ls","state":"needsYou"},"b":null}}"#)
        #expect(try ActionWire.decoder.decode(StatesResult.self, from: data) == result)
    }

    @Test func noTitleAndUnknownStayApartOnTheWire() throws {
        let result = TitlesResult(titles: ["a": "Login bug", "b": nil])
        let data = try ActionWire.encoder.encode(result)
        #expect(String(decoding: data, as: UTF8.self) == #"{"titles":{"a":"Login bug","b":null}}"#)
        let decoded = try ActionWire.decoder.decode(TitlesResult.self, from: data)
        #expect(decoded == result)
        #expect(decoded.titles["c"] == nil, "an absent id means can't tell")
        #expect(decoded.titles["b"] == .some(nil), "null means no title")
    }

    @Test func attachWithoutASessionSaysSo() {
        #expect(throws: ActionProgram.Failure.self) { try launch("attach", sample) }
        #expect(throws: ActionProgram.Failure.self) { try launch("retitle", sample) }
        #expect(throws: ActionProgram.Failure.self) { try launch("end", sample) }
    }

    @Test func retitleAndEndDoNothingUnlessTheActionWritesThem() throws {
        var started = sample
        started.session = Session(id: "T-7")
        #expect(try launch("retitle", started) == nil)
        #expect(try launch("end", started) == nil)
        #expect(throws: ActionProgram.Failure.self) { try respond("end", ActionInput(fragment: started)) }
    }

    @Test func onlyALaunchActionAttaches() {
        #expect(throws: ActionProgram.Failure.self) { try respond("attach", ActionInput(fragment: sample)) }
    }

    @Test func inputRoundTripsThroughTheWire() throws {
        let input = ActionInput(fragment: sample, settings: ["model": "opus"])
        let data = try ActionWire.encoder.encode(input)
        #expect(try ActionWire.decoder.decode(ActionInput.self, from: data) == input)
    }

    @Test func queryEscapingLeavesOnlyUnreservedCharacters() {
        #expect("1+1 & \"why\"?\n— caf\u{E9}".queryEscaped == "1%2B1%20%26%20%22why%22%3F%0A%E2%80%94%20caf%C3%A9")
        #expect("a-b_c.d~e".queryEscaped == "a-b_c.d~e")
    }
}

private func claudeCache(_ files: [String: Data]) throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(path: "claude-cache-\(UUID())")
    for (name, data) in files {
        let file = folder.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
    }
    return folder
}

private func bytes(_ parts: String...) -> Data {
    Data(parts.joined().utf8)
}

private func lengthPrefixed(_ id: String) -> String {
    "\"" + String(Unicode.Scalar(UInt8(id.utf8.count))) + id
}

@Suite struct CoworkTests {
    @Test func coworkIsALaunchActionOnCommandOptionReturn() {
        let manifest = ActionProgram.manifest(of: Cowork.self, type: .launch)
        #expect(
            manifest
                == Manifest(
                    name: "Cowork", chord: "cmd+option+return", type: "launch",
                    icon: "bubble.left.and.text.bubble.right", appBundleID: "com.anthropic.claudefordesktop",
                    startBringsAppForward: true))
    }

    @Test func theDraftLinkCarriesTheThoughtFullyEscaped() throws {
        let text = "Draft the Q2 update: 1+1 & \"why\"?\nsecond line — caf\u{E9}"
        var fragment = sample
        fragment.text = text
        let url = Cowork.draft(for: fragment)
        let escaped =
            "Draft%20the%20Q2%20update%3A%201%2B1%20%26%20%22why%22%3F%0A"
            + "second%20line%20%E2%80%94%20caf%C3%A9"
        #expect(url.absoluteString == "claude://cowork/new?q=" + escaped)
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(components.queryItems == [URLQueryItem(name: "q", value: text)])
        #expect(Cowork.task("cse_01AA").absoluteString == "claude://claude.ai/cowork/cse_01AA")
    }

    @Test func aTaskIsFoundByItsOpeningWordsNearestFirst() throws {
        let filler = String(repeating: "\u{1}x", count: 60)
        let first = "Draft the Q2 update for Arbor, then the deck"
        let cache = try claudeCache([
            "leveldb/000507.log": bytes(
                lengthPrefixed("cse_01AAAAAAAAAAAAAAAAAAAAAA"), "N", filler, first, filler,
                "e:cse_01BBBBBBBBBBBBBBBBBBBBBB\"", filler, "buy stamps on the way home"),
            "blob/a7/8f/8fea": bytes(
                lengthPrefixed("cse_01CCCCCCCCCCCCCCCCCCCCCC"), "N", String(repeating: filler, count: 9), "the end"),
        ])
        #expect(Cowork.taskID(startingWith: first + "\nmore", in: cache) == "cse_01AAAAAAAAAAAAAAAAAAAAAA")
        #expect(Cowork.taskID(startingWith: "buy stamps on the way home", in: cache) == "cse_01BBBBBBBBBBBBBBBBBBBBBB")
        #expect(Cowork.taskID(startingWith: "never sent", in: cache) == nil)
        #expect(Cowork.taskID(startingWith: "the end", in: cache) == nil, "no id within 1 KB")
        #expect(Cowork.taskID(startingWith: "  \n", in: cache) == nil)
    }

    @Test func aTaskIsFoundWhateverTheEncoding() throws {
        var twoByte = Data(lengthPrefixed("cse_01AAAAAAAAAAAAAAAAAAAAAA").utf8)
        twoByte.append("Café — the Q4 invoice".data(using: .utf16LittleEndian)!)
        let cache = try claudeCache([
            "a": twoByte, "b": bytes(#"{"id":"cse_01BBBBBBBBBBBBBBBBBBBBBB","prompt":"Ask \"Arbor\" why"}"#),
            "c": bytes(#"{"id":"cse_01CCCCCCCCCCCCCCCCCCCCCC","prompt":"Split C:\\Users in two"}"#),
        ])
        #expect(Cowork.taskID(startingWith: "Café — the Q4 invoice", in: cache) == "cse_01AAAAAAAAAAAAAAAAAAAAAA")
        #expect(Cowork.taskID(startingWith: "Ask \"Arbor\" why", in: cache) == "cse_01BBBBBBBBBBBBBBBBBBBBBB")
        #expect(Cowork.taskID(startingWith: #"Split C:\Users in two"#, in: cache) == "cse_01CCCCCCCCCCCCCCCCCCCCCC")
    }

    @Test func idsAreReadWholeAndNoFurther() {
        let cache = bytes(
            "cse_short ", lengthPrefixed("cse_01AAAAAAAAAAAAAAAAAAAAAA"), "N \"cse_01BBBBBBBBBBBBBBBBBBBBBB\" cse_")
        let ids = Cowork.taskIDs(in: cache)
        #expect(ids.map(\.id) == ["cse_01AAAAAAAAAAAAAAAAAAAAAA", "cse_01BBBBBBBBBBBBBBBBBBBBBB"])
        #expect(ids.first?.at == 12)
    }
}

@Suite struct CoworkLaunchTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "cowork-test-\(UUID())")
    private var opened: [String] {
        ((try? String(contentsOf: folder.appending(path: "log"), encoding: .utf8)) ?? "").split(separator: "\n").map(
            String.init)
    }

    private func cowork(cache: [String: Data] = [:]) throws -> Cowork {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let standIn = folder.appending(path: "open")
        try "printf '%s\\n' \"$*\" >> '\(folder.path)/log'".write(to: standIn, atomically: true, encoding: .utf8)
        var cowork = Cowork()
        cowork.environment["FRAGMENTS_OPEN"] = standIn.path
        cowork.environment["FRAGMENTS_CLAUDE_CACHE"] = try claudeCache(cache).path
        return cowork
    }

    @Test func startOpensADraftAndKeepsTheSessionAsOne() throws {
        let session = try cowork().start(sample)
        #expect(session == Session(id: "draft"))
        #expect(opened == ["-g claude://cowork/new?q=buy%20stamps"])
    }

    @Test func attachFindsTheSentTaskAndHandsItBack() throws {
        let cowork = try cowork(
            cache: ["log": bytes(lengthPrefixed("cse_01AAAAAAAAAAAAAAAAAAAAAA"), "S\u{4}", "buy stamps")])
        let kept = try cowork.attach(sample, to: Session(id: "draft"))
        #expect(kept == Session(id: "cse_01AAAAAAAAAAAAAAAAAAAAAA"))
        #expect(opened == ["-g claude://claude.ai/cowork/cse_01AAAAAAAAAAAAAAAAAAAAAA"])
    }

    @Test func attachOpensAKnownTask() throws {
        let kept = try cowork().attach(sample, to: Session(id: "cse_01BBBBBBBBBBBBBBBBBBBBBB"))
        #expect(kept == Session(id: "cse_01BBBBBBBBBBBBBBBBBBBBBB"))
        #expect(opened == ["-g claude://claude.ai/cowork/cse_01BBBBBBBBBBBBBBBBBBBBBB"])
    }

    @Test func attachOpensTheDraftAgainWhenClaudeHasNoTask() throws {
        let kept = try cowork().attach(sample, to: Session(id: "draft"))
        #expect(kept == Session(id: "draft"))
        #expect(opened == ["-g claude://cowork/new?q=buy%20stamps"])
    }
}

@Suite struct RexTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "rex-test-\(UUID())")
    private var log: String { (try? String(contentsOf: folder.appending(path: "log"), encoding: .utf8)) ?? "" }

    private func rex(settings: [String: String] = [:], _ flags: String...) throws -> Rex {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for flag in flags { FileManager.default.createFile(atPath: folder.appending(path: flag).path, contents: nil) }
        let fake = folder.appending(path: "rex")
        try """
        cd '\(folder.path)'
        printf '%s\\n' "$*" >> log
        case "$1 $2" in
        "new "*) echo '{"session_id": "session:new"}' ;;
        "session inspect") [ -e alive ] && echo '{"session_id": "session:alive"}' || { echo not found; exit 3; } ;;
        "session ls") [ -e ls-fails ] && { echo 'no server'; exit 1; } || cat sessions ;;
        "block ls") cat "blocks-$4" 2>/dev/null || { echo 'no such session'; exit 1; } ;;
        "block call") cat "status-$4-$6" 2>/dev/null || echo '{"records": []}' ;;
        "events --all") cat events 2>/dev/null ;;
        "client list") echo '{"clients": [{"client_id": "client:app", "info": {"kind": "app"},
            "connection_state": "connected"}]}' ;;
        "skill status") [ -e named ] && echo '{"session_naming": true}' || echo '{"session_naming": false}' ;;
        *) if [ -e select-fails ]; then echo 'Turn on Remote Control'; exit 1; fi ;;
        esac
        """.write(to: fake, atomically: true, encoding: .utf8)
        var rex = Rex()
        rex.environment["FRAGMENTS_REX"] = fake.path
        Settings.fill(rex, from: settings)
        return rex
    }

    @Test func rexIsALaunchActionOnCommandShiftReturnThatRunsYourCommand() {
        let manifest = ActionProgram.manifest(of: Rex.self, type: .launch)
        #expect(manifest.name == "Rex")
        #expect(manifest.chord == "cmd+shift+return")
        #expect(manifest.icon == "terminal")
        #expect(manifest.appBundleID == "com.superlogical.rex")
        #expect(manifest.startBringsAppForward == false)
        #expect(manifest.settings.map(\.key) == ["folder", "command", "naming"])
        #expect(manifest.settings[0].kind == .folder)
        #expect(manifest.settings[0].defaultValue == "~")
        #expect(manifest.settings[1].kind == .text)
        #expect(manifest.settings[1].placeholder == "claude")
        #expect(manifest.settings[1].optional)
        #expect(manifest.settings[1].defaultValue == nil)
        #expect(manifest.settings[2].kind == .toggle)
        #expect(manifest.settings[2].defaultValue == "true")
    }

    @Test func theScriptRunsYourCommandOnTheThoughtInTheFolderThenKeepsAShell() {
        let script = Rex.script(
            folder: "/Code/it's here", command: "claude --model opus", thought: "--fix it's\nbroken", path: "/a b")
        #expect(
            script == """
                export PATH="$PATH":'/a b'
                cd '/Code/it'\\''s here' || exit 1
                claude --model opus -- '--fix it'\\''s
                broken'
                exec "${SHELL:-/bin/zsh}" -l
                """)
    }

    @Test func startOpensASessionNamedAfterTheFragmentAndShowsIt() throws {
        let session = try rex(settings: ["folder": folder.path], "named").start(sample)
        #expect(session == Session(id: "session:new", folder: folder.path))
        #expect(log.hasPrefix("skill status --json\nnew frag-20261111-090000-00ff --cwd \(folder.path) --shell zsh"))
        #expect(log.contains("\nclaude -- 'buy stamps'\n"))
        let calls = log.split(separator: "\n")
        #expect(calls.suffix(2) == ["client list --json", "-C client:app do session.select session_id=session:new"])
    }

    @Test func startHandsBackASessionRexWontRename() throws {
        var titled = sample
        titled.title = "Login bug"
        let session = try rex("select-fails").start(titled)
        #expect(session.id == "session:new")
        #expect(log.contains("session rename -- session:new Login bug"))
    }

    @Test func startRunsTheCommandYouSet() throws {
        try _ = rex(settings: ["folder": folder.path, "command": "codex --model o3"], "named").start(sample)
        #expect(log.contains("\ncodex --model o3 -- 'buy stamps'\n"))
        #expect(!log.contains("\nclaude "))
    }

    @Test func startHasRexSetUpSessionNamingUntilItIsDone() throws {
        try _ = rex(settings: ["folder": folder.path]).start(sample)
        #expect(log.hasPrefix("skill status --json\nskill setup --session-naming\nnew frag-20261111-090000-00ff "))
    }

    @Test func withNamingOffRexIsNotAskedAboutIt() throws {
        try _ = rex(settings: ["folder": folder.path, "naming": "false"]).start(sample)
        #expect(log.hasPrefix("new frag-20261111-090000-00ff "))
        #expect(!log.contains("skill"))
    }

    @Test func aRexThatCantSetUpNamingStillStartsTheSession() throws {
        let session = try rex(settings: ["folder": folder.path], "select-fails").start(sample)
        #expect(session.id == "session:new")
        #expect(log.contains("skill setup --session-naming\nnew frag-20261111-090000-00ff "))
    }

    @Test func namingIsDoneOnlyWhenRexSaysSo() {
        #expect(Rex.namesSessions(in: #"{"agents": ["claude"], "session_naming": true}"#))
        #expect(Rex.namesSessions(in: #"{"session_naming":true}"#))
        #expect(!Rex.namesSessions(in: #"{"session_naming": false}"#))
        #expect(!Rex.namesSessions(in: "error: unrecognized subcommand 'skill'"))
    }

    @Test func attachShowsTheSessionWhileItIsAlive() throws {
        let fromBeforeResume = Session(id: "sid", folder: "/p")
        let kept = try rex("alive").attach(sample, to: fromBeforeResume)
        #expect(
            log.split(separator: "\n") == [
                "session inspect --json -- frag-20261111-090000-00ff", "client list --json",
                "-C client:app do session.select session_id=session:alive",
            ])
        #expect(kept == Session(id: "session:alive", folder: "/p"))
    }

    @Test func attachFindsTheSessionByRexsIdWhateverItIsCalled() throws {
        let kept = try rex("alive").attach(sample, to: Session(id: "session:started", resume: "sid"))
        #expect(log.hasPrefix("session inspect --json -- session:started\nclient list --json\n"))
        #expect(kept == Session(id: "session:alive"))
    }

    @Test func attachStartsTheThoughtAgainWhenTheSessionIsGone() throws {
        let kept = try rex("named").attach(sample, to: Session(id: "session:gone", folder: folder.path))
        #expect(
            log.hasPrefix(
                "session inspect --json -- session:gone\nsession inspect --json -- frag-20261111-090000-00ff\n"
                    + "skill status --json\nnew frag-20261111-090000-00ff --cwd \(folder.path)"))
        #expect(log.contains("\nclaude -- 'buy stamps'\n"))
        #expect(log.hasSuffix("do session.select session_id=session:new\n"))
        #expect(kept == Session(id: "session:new", folder: folder.path))
    }

    @Test func aSessionOpenedAgainIsKeptWhenRexWontShowIt() throws {
        let kept = try rex("select-fails").attach(sample, to: Session(id: "session:gone"))
        #expect(kept.id == "session:new")
    }

    @Test func aSessionOpenedAgainTakesTheTitleEvenOneThatStartsWithADash() throws {
        var titled = sample
        titled.title = "-fix it's broken"
        try _ = rex().attach(titled, to: Session(id: "sid", folder: folder.path))
        let calls = log.split(separator: "\n")
        #expect(
            calls.prefix(2) == [
                "session inspect --json -- -fix it's broken", "session inspect --json -- frag-20261111-090000-00ff",
            ])
        #expect(calls.first { $0.hasPrefix("new ") }?.hasPrefix("new frag-20261111-090000-00ff --cwd ") == true)
        #expect(calls.contains("session rename -- session:new -fix it's broken"))
    }

    @Test func retitleRenamesTheRunningSession() throws {
        var titled = sample
        titled.title = "Login bug"
        try rex("alive").retitle(titled, in: Session(id: "session:started"))
        #expect(
            log.split(separator: "\n") == [
                "session inspect --json -- session:started", "session rename -- session:alive Login bug",
            ])
        try rex("alive").retitle(sample, in: Session(id: "session:started"))
        #expect(log.hasSuffix("session rename -- session:alive frag-20261111-090000-00ff\n"))
    }

    @Test func retitleLeavesASessionThatIsGone() throws {
        var titled = sample
        titled.title = "Login bug"
        try rex().retitle(titled, in: Session(id: "session:gone"))
        #expect(!log.contains("rename"))
        #expect(!log.contains("new "))
    }

    @Test func endClosesTheRunningSession() throws {
        try rex("alive").end(sample, in: Session(id: "session:started"))
        #expect(
            log.split(separator: "\n") == [
                "session inspect --json -- session:started", "session kill -- session:alive",
            ])
    }

    @Test func endLeavesASessionThatIsGone() throws {
        try rex().end(sample, in: Session(id: "session:gone"))
        #expect(!log.contains("kill"))
        #expect(!log.contains("new "))
    }

    @Test func endSaysWhyRexWouldNotClose() throws {
        let rex = try rex("alive", "select-fails")
        #expect(throws: Rex.Problem.self) { try rex.end(sample, in: Session(id: "session:started")) }
    }

    @Test func titlesAreTheNamesRexListsNow() throws {
        let rex = try rex()
        try """
        {"sessions": [{"session_id": "session:a", "label": "Renamed in Rex"},
          {"session_id": "session:b", "label": "frag-20261111-090000-00ff"}]}
        """.write(to: folder.appending(path: "sessions"), atomically: true, encoding: .utf8)
        func launched(_ id: String, _ session: Session) -> Fragment {
            var fragment = sample
            fragment.id = id
            fragment.session = session
            return fragment
        }
        let titles = try rex.titles(of: [
            launched("x", Session(id: "session:a")),
            launched("20261111-090000-00ff", Session(id: "session:b")),
            launched("y", Session(id: "session:gone")),
            launched("z", Session(id: "sid")),
        ])
        #expect(titles == ["x": "Renamed in Rex", "20261111-090000-00ff": nil])
        #expect(log == "session ls --json\n", "one session ls answers for every fragment")
    }

    @Test func titlesSayNothingWhenRexIsntAnswering() throws {
        let titles = try rex("ls-fails").titles(of: [sample])
        #expect(titles.isEmpty)
    }

    @Test func retitleSaysWhyRexWouldNotRename() throws {
        let rex = try rex("alive", "select-fails")
        #expect(throws: Rex.Problem.self) { try rex.retitle(sample, in: Session(id: "sid")) }
    }

    @Test func attachSaysWhyRexWouldNotShowTheSession() throws {
        let rex = try rex("alive", "select-fails")
        #expect(throws: Rex.Problem.self) { try rex.attach(sample, to: Session(id: "sid")) }
        do {
            _ = try rex.attach(sample, to: Session(id: "sid"))
        } catch {
            #expect("\(error)".hasSuffix("Turn on Remote Control\n"))
        }
    }

    @Test func theSessionIdIsFoundInWhateverRexPrintsAroundIt() {
        let output =
            "{zprofile says hi}\n" + #"{"ok": true, "session_id" : "S-1", "label": "frag-1"}"# + "\n{bye}\n"
        #expect(Rex.sessionID(in: output) == "S-1")
        #expect(Rex.sessionID(in: "no session here") == nil)
    }

    @Test func theAppClientIsTheConnectedApp() {
        let output = """
            zprofile says hi
            {"clients": [
              {"client_id": "cli", "connection_state": "connected", "info": {"kind": "cli"}},
              {"client_id": "old", "connection_state": "disconnected", "info": {"kind": "app"}},
              {"client_id": "app", "connection_state": "connected", "info": {"kind": "app"}}
            ]}
            """
        #expect(Rex.appClientID(in: output) == "app")
        #expect(Rex.appClientID(in: #"{"clients": []}"#) == nil)
    }

    @Test(.timeLimit(.minutes(1))) func rexsOutputIsReadWhileItRunsSoAFullPipeCantStallIt() throws {
        let result = try Rex.run(["sh", "-c", "yes | head -c 200000"])
        #expect(result.status == 0)
        #expect(result.output.utf8.count == 200_000)
    }

    @Test func aProgramStatusBecomesAReport() {
        #expect(Rex.report(["state": "working", "msg": "Reading files"]) == Report(.working, because: "Reading files"))
        #expect(
            Rex.report(["state": "blocked", "kind": "permission", "msg": "approve Bash: ls"])
                == Report(.needsYou, because: "approve Bash: ls"))
        #expect(
            Rex.report(["state": "blocked", "kind": "question"]) == Report(.needsYou, because: "asking a question"))
        #expect(
            Rex.report(["state": "blocked", "kind": "auth", "msg": ""]) == Report(.needsYou, because: "needs a login"))
        #expect(Rex.report(["state": "blocked"]) == Report(.needsYou))
        #expect(
            Rex.report(["state": "error", "msg": "API overloaded"])
                == Report(.needsYou, because: "failed: API overloaded"))
        #expect(Rex.report(["state": "error"]) == Report(.needsYou, because: "failed"))
        #expect(Rex.report(["state": "done"]) == Report(.done))
        #expect(Rex.report(["state": "idle"]) == Report(.idle))
        #expect(Rex.report(["state": "asleep"]) == nil)
    }

    @Test func theRootRecordOfTheFirstBlockIsWhereClaudeStands() {
        let records = #"{"records": [{"id": "a1b2", "state": "working"}, {"state": "blocked", "kind": "question"}]}"#
        #expect(Rex.state(in: records) == Report(.needsYou, because: "asking a question"))
        #expect(Rex.state(in: #"{"records": [{"id": "a1b2", "state": "working"}]}"#) == nil)
        #expect(Rex.state(in: #"{"records": [{"id": "", "state": "done"}]}"#) == Report(.done))
        #expect(Rex.firstBlock(in: #"{"blocks": [{"block_id": "block:2"}, {"block_id": "block:1"}]}"#) == "block:1")
        #expect(Rex.firstBlock(in: "no server") == nil)
    }

    @Test func eventLinesThatChangeWhereAProgramStands() {
        func status(_ name: String, _ payload: String) -> String {
            #"{"type":"session_event","payload":{"session_id":"session:a","event":{"type":"block_event","payload":"#
                + #"{"block_id":"block:1","name":"\#(name)","payload":\#(payload)}}}}"#
        }
        let changed = status(
            "program_status_changed",
            #"{"id":"","record":{"state":"blocked","kind":"permission","msg":"approve Bash: ls"},"reason":"report"}"#)
        #expect(
            Rex.change(in: changed)
                == Rex.Change(
                    session: "session:a", block: "block:1", report: Report(.needsYou, because: "approve Bash: ls")))
        #expect(Rex.change(in: status("program_status_changed", #"{"id":"a1b2","record":{"state":"working"}}"#)) == nil)
        #expect(
            Rex.change(in: status("program_status_removed", #"{"ids":["","a1b2"],"reason":"child_exited"}"#))
                == Rex.Change(session: "session:a", block: "block:1", report: nil))
        #expect(Rex.change(in: status("program_status_removed", #"{"ids":["a1b2"],"reason":"clear"}"#)) == nil)
        #expect(Rex.change(in: status("pwd_changed", #"{"pwd":"/tmp"}"#)) == nil)
        let closed =
            #"{"type":"session_event","payload":{"session_id":"session:a","event":{"type":"block_closed","#
            + #""payload":{"block_id":"block:1"}}}}"#
        #expect(Rex.change(in: closed) == Rex.Change(session: "session:a", block: "block:1", report: nil))
        #expect(
            Rex.change(in: #"{"type":"session_destroyed","payload":{"session_id":"session:a"}}"#)
                == Rex.Change(session: "session:a", block: nil, report: nil))
        #expect(Rex.change(in: #"{"type":"client_joined","payload":{"client":{"client_id":"client:9"}}}"#) == nil)
        #expect(Rex.change(in: "rex: lost the server") == nil)
    }

    @Test func watchReportsEachSessionThenFollowsRexsEvents() throws {
        let rex = try rex()
        func launched(_ number: Int, _ session: Session) -> Fragment {
            var fragment = sample
            fragment.id = "20261111-090000-000\(number)"
            fragment.session = session
            return fragment
        }
        let a = launched(1, Session(id: "session:a"))
        let b = launched(2, Session(id: "session:b"))
        let old = launched(3, Session(id: "conversation-old"))
        let gone = launched(4, Session(id: "session:gone"))
        func write(_ text: String, to name: String) throws {
            try text.write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        }
        try write(#"{"blocks": [{"block_id": "block:2"}, {"block_id": "block:1"}]}"#, to: "blocks-session:a")
        try write(#"{"records": [{"state": "working", "msg": "Reading files"}]}"#, to: "status-session:a-block:1")
        try write(#"{"blocks": [{"block_id": "block:7"}]}"#, to: "blocks-session:b")
        func status(_ session: String, _ block: String, _ name: String, _ payload: String) -> String {
            #"{"type":"session_event","payload":{"session_id":"\#(session)","event":{"type":"block_event","#
                + #""payload":{"block_id":"\#(block)","name":"\#(name)","payload":\#(payload)}}}}"#
        }
        try write(
            [
                #"{"type":"client_joined","payload":{"client":{"client_id":"client:9"}}}"#,
                status("session:a", "block:2", "program_status_changed", #"{"id":"","record":{"state":"working"}}"#),
                status(
                    "session:a", "block:1", "program_status_changed",
                    #"{"id":"","record":{"state":"blocked","kind":"permission","msg":"approve Bash: ls"}}"#),
                status("session:b", "block:7", "program_status_changed", #"{"id":"","record":{"state":"idle"}}"#),
                status("session:gone", "block:1", "program_status_changed", #"{"id":"","record":{"state":"done"}}"#),
                status("session:a", "block:1", "program_status_removed", #"{"ids":[""],"reason":"child_exited"}"#),
                #"{"type":"session_destroyed","payload":{"session_id":"session:b"}}"#,
                "rex: lost the server",
            ].joined(separator: "\n") + "\n", to: "events")
        let url = folder.appending(path: "reports")
        _ = FileManager.default.createFile(atPath: url.path, contents: nil)
        let reports = try FileHandle(forWritingTo: url)
        #expect(throws: Rex.Problem.self) {
            try rex.watch([a, b, old, gone]) { states in
                reports.write((try? ActionWire.encoder.encode(StatesResult(states: states))) ?? Data())
                reports.write(Data("\n".utf8))
            }
        }
        try reports.close()
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
            try ActionWire.decoder.decode(StatesResult.self, from: Data($0.utf8)).states
        }
        #expect(
            lines == [
                [a.id: Report(.working, because: "Reading files")],
                [a.id: Report(.needsYou, because: "approve Bash: ls")],
                [b.id: Report(.idle)],
                [a.id: nil],
                [b.id: nil],
            ])
        let calls = log.split(separator: "\n")
        #expect(calls.contains("events --all --json"))
        #expect(calls.contains("block call -s session:a -b block:1 program_status"))
        #expect(calls.contains("block call -s session:b -b block:7 program_status"))
        #expect(calls.contains("block ls -s session:gone --json"))
        #expect(!calls.contains { $0.contains("conversation-old") })
    }
}

@Suite struct T3CodeTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "t3-test-\(UUID())")
    private var log: String { (try? String(contentsOf: folder.appending(path: "log"), encoding: .utf8)) ?? "" }
    private let link = "t3code://threads/env-1/mcp%3Aone"

    private func t3(settings: [String: String] = [:], _ answers: [String: String] = [:]) throws -> T3Code {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, answer) in answers {
            try answer.write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        }
        let fake = folder.appending(path: "t3")
        try """
        cd '\(folder.path)'
        printf '%s\\n' "$*" >> log
        if [ -e "$2-fails" ]; then cat "$2-fails" >&2; exit 1; fi
        if [ "$2 $7" = "show mcp:gone" ]; then echo "Thread $7 is no longer available." >&2; exit 1; fi
        case "$2" in
        start) echo '{"threadId": "mcp:one", "projectId": "p", "runId": null}' ;;
        show) echo '{"thread": {"link": "https://app.t3.codes/threads/env-1/mcp%3Aone"}, "messages": []}' ;;
        list) cat threads ;;
        esac
        """.write(to: fake, atomically: true, encoding: .utf8)
        let opener = folder.appending(path: "open")
        try "printf 'open %s\\n' \"$*\" >> '\(folder.path)/log'"
            .write(to: opener, atomically: true, encoding: .utf8)
        var t3 = T3Code()
        t3.environment["FRAGMENTS_T3"] = fake.path
        t3.environment["FRAGMENTS_OPEN"] = opener.path
        Settings.fill(t3, from: ["folder": folder.path].merging(settings) { $1 })
        return t3
    }

    private func launched(_ number: Int, _ text: String = "buy stamps", title: String? = nil) -> Fragment {
        var fragment = sample
        fragment.id = "20261111-090000-000\(number)"
        fragment.text = text
        fragment.title = title
        fragment.session = Session(id: "t3code://threads/env-1/mcp%3A\(number)", folder: folder.path)
        return fragment
    }

    @Test func t3CodeIsALaunchActionThatIsAskedWhereItsThreadsStand() {
        let manifest = ActionProgram.manifest(of: T3Code.self, type: .launch)
        #expect(manifest.name == "T3 Code")
        #expect(manifest.chord == "cmd+control+return")
        #expect(manifest.appBundleID == "com.t3tools.t3code")
        #expect(manifest.startBringsAppForward == false)
        #expect(manifest.reports == "asked")
        #expect(manifest.settings.map(\.key) == ["folder", "model"])
        #expect(manifest.settings[0].kind == .folder)
        #expect(manifest.settings.allSatisfy { $0.optional })
    }

    @Test func startAddsTheFolderAndKeepsTheThreadsLink() throws {
        var dashed = sample
        dashed.text = "--fix it's $HOME"
        let session = try t3().start(dashed)
        #expect(session == Session(id: link, folder: folder.path))
        #expect(
            log == """
                project add -- \(folder.path)
                thread start --json --generate-title -- \(folder.path) --fix it's $HOME
                thread show --json --messages 0 -- mcp:one

                """)
    }

    @Test func startPassesTheTitleAndTheModel() throws {
        var titled = sample
        titled.title = "-Stamps"
        try _ = t3(settings: ["model": "opencode/anthropic/claude"]).start(titled)
        #expect(
            log.contains(
                "start --json --title=-Stamps --provider=opencode --model=anthropic/claude -- \(folder.path) buy stamps\n"
            ))
    }

    @Test func startSaysWhatToFixInSettings() throws {
        func problem(_ settings: [String: String], _ answers: [String: String] = [:]) throws -> String {
            let t3 = try t3(settings: settings, answers)
            let error = #expect(throws: T3Code.Problem.self) { try t3.start(sample) }
            return error?.description ?? ""
        }
        #expect(try problem(["folder": ""]).hasPrefix("Choose a project folder"))
        #expect(try problem(["folder": "/no/such/folder"]) == "There's no folder at /no/such/folder.")
        #expect(try problem(["model": "opus"]).contains("claudeAgent/claude-opus-5-6"))
        #expect(!log.contains("thread start"))
        #expect(try problem([:], ["start-fails": "the project has no default model."]).contains("Set Model"))
        #expect(try problem([:], ["start-fails": "No running T3 Code server"]) == "No running T3 Code server")
    }

    @Test func attachOpensTheThreadEvenWhileT3CodeIsClosed() throws {
        let session = Session(id: link, folder: folder.path)
        #expect(try t3().attach(sample, to: session) == session)
        #expect(try t3(["show-fails": "No running T3 Code server"]).attach(sample, to: session) == session)
        #expect(log.components(separatedBy: "open -g \(link)\n").count == 3)
        #expect(!log.contains("thread start"))
    }

    @Test func attachStartsAThreadThatIsGoneAgainAndOpensTheNewOne() throws {
        let gone = Session(id: "t3code://threads/env-1/mcp%3Agone", folder: folder.path)
        #expect(try t3().attach(sample, to: gone) == Session(id: link, folder: folder.path))
        #expect(log.contains("thread start --json --generate-title -- \(folder.path) buy stamps\n"))
        #expect(log.hasSuffix("open -g \(link)\n"))
        #expect(!log.contains("open -g \(gone.id)"))
    }

    @Test func endSettlesTheThreadAndSaysWhenItStillRuns() throws {
        let session = Session(id: link)
        try t3().end(sample, in: session)
        #expect(log == "thread settle -- mcp:one\n")
        try t3(["settle-fails": "The thread was not found. Thread ids belong to one environment"]).end(
            sample, in: session)
        let running = try t3(["settle-fails": "Thread mcp:one is still running. Stop it before settling."])
        let error = #expect(throws: T3Code.Problem.self) { try running.end(sample, in: session) }
        #expect(error?.description.contains("still running") == true)
    }

    @Test func everyStatusShowsAsOneState() throws {
        let working = Report(.working)
        let expected: [(status: String, report: Report?)] = [
            ("preparing", working), ("queued", working), ("starting", working), ("running", working),
            ("waiting", working), ("completed", Report(.done)), ("failed", Report(.needsYou, because: "failed")),
            ("interrupted", Report(.idle, because: "interrupted")),
            ("cancelled", Report(.idle, because: "cancelled")), ("idle", Report(.idle)),
            ("rolled_back", Report(.idle)), ("something new", nil),
        ]
        let threads = expected.enumerated().map { index, thread in
            #"{"threadId": "mcp:\#(index)", "title": "a", "status": "\#(thread.status)", "waitingForInput": false}"#
        }
        let fragments = expected.indices.map { launched($0) }
        let states = try t3(["threads": "[\(threads.joined(separator: ","))]"]).states(of: fragments)
        for (fragment, thread) in zip(fragments, expected) {
            #expect(states[fragment.id] == thread.report, "\(thread.status)")
        }
        #expect(log == "thread list --json --project=\(folder.path)\n")
    }

    @Test func aQuestionNeedsYouAndAThreadNotListedSaysNothing() throws {
        let asking = #"[{"threadId": "mcp:1", "title": "a", "status": "running", "waitingForInput": true}]"#
        let fragments = [launched(1), launched(2)]
        let states = try t3(["threads": asking]).states(of: fragments)
        #expect(states == [fragments[0].id: Report(.needsYou, because: "waiting for your answer")])
    }

    @Test func aClosedT3CodeSaysNothingAboutItsThreads() throws {
        let t3 = try t3(["list-fails": "No running T3 Code server"])
        #expect(try t3.states(of: [launched(1)]).isEmpty)
        #expect(try t3.titles(of: [launched(1)]).isEmpty)
    }

    @Test func aThreadsTitleNamesOnlyAFragmentWithNone() throws {
        let threads = """
            [{"threadId": "mcp:1", "title": "Stamp errand", "status": "running"},
             {"threadId": "mcp:2", "title": "buy stamps", "status": "running"},
             {"threadId": "mcp:3", "title": "buy a very…", "status": "running"},
             {"threadId": "mcp:4", "title": "Renamed there", "status": "running"},
             {"threadId": "mcp:5", "title": "Fix login bug", "status": "running"}]
            """
        let fragments = [
            launched(1), launched(2), launched(3, "buy a very long roll of stamps"), launched(4, title: "Mine"),
            launched(5, "Fix login bug in the app"),
        ]
        #expect(
            try t3(["threads": threads]).titles(of: fragments) == [
                fragments[0].id: "Stamp errand", fragments[4].id: "Fix login bug",
            ])
    }
}

@Suite struct ActionCatalogTests {
    private func found(
        _ id: String, _ origin: FoundAction.Origin = .yours, chord: String = "cmd+r", type: String = "run",
        name: String? = nil
    ) -> FoundAction {
        FoundAction(
            id: id, origin: origin, program: URL(filePath: "/cache/\(origin.rawValue)/\(id)/action"),
            build: .built(Manifest(name: name ?? id.capitalized, chord: chord, type: type)))
    }

    @Test func bundledActionsArriveOffUnlessListedAndYoursArriveOn() {
        let actions = ActionCatalog.resolve(
            [
                found("cowork", .bundled, chord: "cmd+option+return"), found("draft", .bundled, chord: "cmd+1"),
                found("rex", .bundled, chord: "cmd+shift+return", type: "launch"), found("remind"),
            ],
            choices: [:])
        #expect(actions.map(\.id) == ["cowork", "draft", "rex", "remind"])
        #expect(actions.map(\.on) == [true, false, true, true])
        #expect(actions.allSatisfy { $0.problem == nil })
    }

    @Test func anActionIsCalledByItsFileNameLowercased() {
        #expect(FoundAction.id(ofFile: "Rex.swift") == "rex")
        #expect(FoundAction.id(ofFile: "MyCoolAction.swift") == "mycoolaction")
    }

    @Test func dictationToolsListFirstWithOnlyThePickedOneOn() {
        let found = [found("cowork", .bundled, chord: "cmd+option+return")]
        let tools = [
            self.found("murmur", chord: "", type: "dictation"),
            self.found("wisprflow", .bundled, chord: "", type: "dictation"),
        ]
        let actions = ActionCatalog.resolve(found, tools: tools, choices: [:])
        #expect(actions.map(\.id) == ["wisprflow", "murmur", "cowork"])
        #expect(actions.map(\.isDictation) == [true, true, false])
        #expect(actions.map(\.on) == [true, false, true])
        #expect(actions.allSatisfy { $0.problem == nil })
        #expect(actions.map(\.chord) == [nil, nil, KeyCombo("cmd+option+return")])
        let murmur = ["murmur": ActionChoice(on: true, settings: ["language": "Français"])]
        let picked = ActionCatalog.resolve(found, tools: tools, choices: [:], dictation: murmur)
        #expect(picked.map(\.on) == [false, true, true])
        #expect(picked[1].settings == ["language": "Français"])
        let none = ["wisprflow": ActionChoice(on: false)]
        #expect(
            ActionCatalog.resolve(found, tools: tools, choices: [:], dictation: none).map(\.on) == [false, false, true])
    }

    @Test func aToolAndAnActionWithOneNameKeepTheirOwnChoices() {
        let actions = ActionCatalog.resolve(
            [found("murmur")], tools: [found("murmur", chord: "", type: "dictation")],
            choices: ["murmur": ActionChoice(on: false)], dictation: ["murmur": ActionChoice(on: true)])
        #expect(actions.map(\.isDictation) == [true, false])
        #expect(actions.map(\.on) == [true, false])
    }

    @Test func theDefaultToolIsPickedUntilYouTurnOneOnOrOff() {
        #expect(ActionCatalog.picked(in: [:]) == "wisprflow")
        #expect(ActionCatalog.picked(in: ["murmur": ActionChoice(settings: ["language": "Deutsch"])]) == "wisprflow")
        #expect(ActionCatalog.picked(in: ["murmur": ActionChoice(on: true)]) == "murmur")
        #expect(ActionCatalog.picked(in: ["wisprflow": ActionChoice(on: false)]) == nil)
        #expect(ActionCatalog.picked(in: ["murmur": ActionChoice(on: false)]) == nil)
    }

    @Test func pickingAToolTurnsTheOthersOffAndKeepsSettings() {
        let saved = [
            "wisprflow": ActionChoice(on: true), "murmur": ActionChoice(settings: ["language": "Deutsch"]),
        ]
        let murmur = ActionCatalog.pick("murmur", on: true, in: saved)
        #expect(murmur == ["murmur": ActionChoice(on: true, settings: ["language": "Deutsch"])])
        #expect(ActionCatalog.picked(in: murmur) == "murmur")
        let none = ActionCatalog.pick("murmur", on: false, in: murmur)
        #expect(none == ["murmur": ActionChoice(on: false, settings: ["language": "Deutsch"])])
        #expect(ActionCatalog.picked(in: none) == nil)
    }

    @Test func eachFolderSaysWhereAFileOfTheOtherKindGoes() {
        let actions = ActionCatalog.resolve(
            [found("murmur", chord: "", type: "dictation")], tools: [found("remind")], choices: [:],
            dictation: ["remind": ActionChoice(on: true)])
        #expect(
            actions.map(\.problem) == [
                "It's an action, not a dictation tool: it goes in ~/.fragments/actions.",
                "It's a dictation tool: it goes in ~/.fragments/dictation.",
            ])
        #expect(actions.map(\.on) == [false, false])
    }

    @Test func yoursReplacesTheBundledActionWithItsId() {
        let actions = ActionCatalog.resolve(
            [found("cowork", .bundled, chord: "cmd+option+return"), found("cowork", chord: "cmd+k", name: "Mine")],
            choices: [:])
        #expect(actions.count == 1)
        #expect(actions.first?.origin == .yours)
        #expect(actions.first?.name == "Mine")
        #expect(actions.first?.program == URL(filePath: "/cache/yours/cowork/action"))
    }

    @Test func aChordClashTurnsTheLaterActionOffWithTheReason() {
        let actions = ActionCatalog.resolve(
            [found("remind", chord: "cmd+control+return"), found("standup", chord: "cmd+control+return")],
            choices: [:])
        #expect(actions.map(\.on) == [true, false])
        #expect(actions[1].problem == "Remind uses ⌘⌃↩.")
    }

    @Test func aLaunchSaysWhetherItIsAskedOrTells() {
        func reporting(_ id: String, chord: String, type: String = "launch", reports: String?) -> FoundAction {
            FoundAction(
                id: id, origin: .yours, program: URL(filePath: "/cache/yours/\(id)/action"),
                build: .built(Manifest(name: id, chord: chord, type: type, reports: reports)))
        }
        let actions = ActionCatalog.resolve(
            [
                reporting("asked", chord: "cmd+a", reports: "asked"),
                reporting("told", chord: "cmd+b", reports: "told"),
                reporting("quiet", chord: "cmd+d", reports: nil),
                reporting("newer", chord: "cmd+e", reports: "telepathy"),
                reporting("run", chord: "cmd+f", type: "run", reports: "asked"),
            ],
            choices: [:])
        let byID = Dictionary(uniqueKeysWithValues: actions.map { ($0.id, $0.reporting) })
        #expect(byID == ["asked": .asked, "told": .told, "quiet": nil, "newer": nil, "run": nil])
    }

    @Test func turningOneOffFreesItsChord() {
        let actions = ActionCatalog.resolve(
            [found("remind", chord: "cmd+control+return"), found("standup", chord: "cmd+control+return")],
            choices: ["remind": ActionChoice(on: false)])
        #expect(actions.map(\.on) == [false, true])
        #expect(actions.allSatisfy { $0.problem == nil })
    }

    @Test func rebindingReplacesTheDeclaredChord() {
        let actions = ActionCatalog.resolve(
            [found("remind", chord: "cmd+control+return"), found("standup", chord: "cmd+control+return")],
            choices: ["standup": ActionChoice(chord: "cmd+shift+u"), "remind": ActionChoice(chord: "")])
        #expect(actions.map(\.chord) == [KeyCombo("cmd+control+return"), KeyCombo("cmd+shift+u")])
        #expect(actions.map(\.on) == [true, true])
    }

    @Test func reservedChordsBelongToKeepTheEditorAndMacOS() {
        let actions = ActionCatalog.resolve(
            [found("a", chord: "cmd+return"), found("c", chord: "cmd+v"), found("d", chord: "cmd+q")], choices: [:])
        #expect(actions.map(\.on) == [false, false, false])
        #expect(actions.map(\.problem) == ["keep uses ⌘↩.", "the editor uses ⌘V.", "macOS uses ⌘Q."])
    }

    @Test func aChordNeedsCommandAndHasToParse() {
        let actions = ActionCatalog.resolve(
            [found("a", chord: "control+r"), found("b", chord: "hyper+r")], choices: [:])
        #expect(actions.map(\.on) == [false, false])
        #expect(actions[0].problem == "⌃R needs ⌘: without it the key types into the editor.")
        #expect(actions[1].problem == "“hyper+r” isn't a key combination.")
    }

    @Test func aManifestFromANewerFragmentsIsRefusedNotMisread() {
        var newer = found("a")
        newer.build = .built(Manifest(protocol: 2, name: "A", chord: "cmd+r", type: "run"))
        let actions = ActionCatalog.resolve([newer, found("b", chord: "cmd+j", type: "schedule")], choices: [:])
        #expect(actions.map(\.on) == [false, false])
        #expect(actions[0].problem == "It needs a newer Fragments (interface 2).")
        #expect(actions[1].problem == "This version of Fragments can't run “schedule” actions yet.")
    }

    @Test func buildingAndFailedActionsAreListedButOff() {
        let program = URL(filePath: "/p")
        let actions = ActionCatalog.resolve(
            [
                FoundAction(id: "a", origin: .yours, program: program, build: .building),
                FoundAction(id: "b", origin: .yours, program: program, build: .failed("B.swift:3: error")),
            ], choices: [:])
        #expect(actions.map(\.isBuilding) == [true, false])
        #expect(actions.map(\.on) == [false, false])
        #expect(actions.map(\.name) == ["a", "b"])
        #expect(actions[1].problem == "It didn't compile:\nB.swift:3: error")
    }

    @Test func storedSettingsTravelWithTheAction() {
        let actions = ActionCatalog.resolve(
            [found("remind")], choices: ["remind": ActionChoice(settings: ["model": "opus"])])
        #expect(actions.first?.settings == ["model": "opus"])
        #expect(actions.first?.hint == "⌘R Remind")
    }

    @Test func launchActionsAreAKindTheCatalogKnows() {
        let actions = ActionCatalog.resolve([found("ticket", chord: "cmd+t", type: "launch")], choices: [:])
        #expect(actions.first?.kind == .launch)
        #expect(actions.first?.on == true)
        #expect(actions.first?.problem == nil)
    }

    @Test func anActionsIconIsItsOwnElseItsKinds() {
        var named = found("rex", type: "launch")
        named.build = .built(Manifest(name: "Rex", chord: "cmd+r", type: "launch", icon: "terminal"))
        let building = FoundAction(
            id: "new", origin: .yours, program: URL(filePath: "/cache/yours/new/action"), build: .building)
        let actions = ActionCatalog.resolve(
            [named, found("ticket", chord: "cmd+t", type: "launch"), building], choices: [:])
        #expect(
            Dictionary(uniqueKeysWithValues: actions.map { ($0.id, $0.icon) })
                == ["rex": "terminal", "ticket": "arrow.uturn.backward.square", "new": "bolt"])
        #expect(ActionProgram.manifest(of: Ticket.self, type: .launch).icon == "arrow.uturn.backward.square")
    }

    @Test func aLaunchsAppComesForwardOnAttachAndOnStartOnlyWhenItSaysSo() {
        func launch(_ id: String, appBundleID: String?, startBringsAppForward: Bool?) -> FoundAction {
            FoundAction(
                id: id, origin: .yours, program: URL(filePath: "/cache/yours/\(id)/action"),
                build: .built(
                    Manifest(
                        name: id, chord: "cmd+\(id.prefix(1))", type: "launch", appBundleID: appBundleID,
                        startBringsAppForward: startBringsAppForward)))
        }
        let actions = ActionCatalog.resolve(
            [
                launch("behind", appBundleID: "com.example.behind", startBringsAppForward: false),
                launch("front", appBundleID: "com.example.front", startBringsAppForward: true),
                launch("old", appBundleID: nil, startBringsAppForward: nil),
                FoundAction(
                    id: "run", origin: .yours, program: URL(filePath: "/cache/yours/run/action"),
                    build: .built(Manifest(name: "Run", chord: "cmd+r", type: "run", appBundleID: "com.example.run"))),
            ],
            choices: [:])
        let byID = Dictionary(uniqueKeysWithValues: actions.map { ($0.id, $0) })
        let verbs: [ActionVerb] = [.start, .attach, .retitle, .titles, .end, .states, .watch]
        #expect(
            verbs.map { byID["behind"]?.appToBringForward(after: $0) } == [
                nil, "com.example.behind", nil, nil, nil, nil, nil,
            ])
        #expect(
            verbs.map { byID["front"]?.appToBringForward(after: $0) } == [
                "com.example.front", "com.example.front", nil, nil, nil, nil, nil,
            ])
        #expect(verbs.allSatisfy { byID["old"]?.appToBringForward(after: $0) == nil })
        #expect(verbs.allSatisfy { byID["run"]?.appToBringForward(after: $0) == nil })
    }

    @Test func aChordsOwnerIsAReservedNameOrAnotherActionThatIsOn() {
        let actions = ActionCatalog.resolve(
            [found("remind", chord: "cmd+r"), found("standup", chord: "cmd+u")],
            choices: ["standup": ActionChoice(on: false)])
        #expect(ActionCatalog.owner(of: KeyCombo("cmd+r")!, among: actions, except: "standup") == "Remind")
        #expect(ActionCatalog.owner(of: KeyCombo("cmd+r")!, among: actions, except: "remind") == nil)
        #expect(ActionCatalog.owner(of: KeyCombo("cmd+u")!, among: actions, except: "remind") == nil, "standup is off")
        #expect(ActionCatalog.owner(of: KeyCombo("cmd+k")!, among: actions, except: "remind") == "the kickoff list")
        #expect(ActionCatalog.owner(of: KeyCombo("cmd+return")!, among: actions, except: "remind") == "keep")
    }

    @Test func editsFromTheActionsViewKeepOnlyWhatDiffers() {
        var choice = ActionChoice()
        choice.apply(.on(false))
        choice.apply(.chord("cmd+shift+r"))
        choice.apply(.setting(key: "list", value: "Errands"))
        #expect(choice == ActionChoice(on: false, chord: "cmd+shift+r", settings: ["list": "Errands"]))
        choice.apply(.setting(key: "list", value: ""))
        #expect(choice.settings == nil)
        choice.apply(.setting(key: "list", value: nil))
        #expect(choice.settings == nil)
    }

    @Test func choicesAreStoredAsCompactJSON() throws {
        let choices = ["standup": ActionChoice(on: false, chord: "cmd+shift+u")]
        let json = String(decoding: try ActionWire.encoder.encode(choices), as: UTF8.self)
        #expect(json == #"{"standup":{"chord":"cmd+shift+u","on":false}}"#)
        #expect(try ActionWire.decoder.decode([String: ActionChoice].self, from: Data(json.utf8)) == choices)
    }
}

@Suite struct ActionBuildTests {
    @Test func theLibraryBuildsOnceAsAModule() {
        let argv = ActionBuild.libraryArguments(
            sources: [URL(filePath: "/app/FragmentsAction/Action.swift")], into: URL(filePath: "/cache/lib"))
        #expect(
            argv == [
                "xcrun", "swiftc", "-O", "-parse-as-library", "-emit-library", "-static", "-module-name",
                "FragmentsAction", "-emit-module", "-emit-module-path", "/cache/lib/FragmentsAction.swiftmodule", "-o",
                "/cache/lib/libFragmentsAction.a", "/app/FragmentsAction/Action.swift",
            ])
    }

    @Test func anActionLinksAgainstTheLibrary() {
        let argv = ActionBuild.actionArguments(
            sources: [URL(filePath: "/a/remind/Remind.swift"), URL(filePath: "/a/remind/More.swift")],
            library: URL(filePath: "/cache/lib"), program: URL(filePath: "/cache/yours/remind/action"))
        #expect(
            argv == [
                "xcrun", "swiftc", "-O", "-parse-as-library", "-I", "/cache/lib", "-L", "/cache/lib",
                "-lFragmentsAction", "-o", "/cache/yours/remind/action", "/a/remind/Remind.swift",
                "/a/remind/More.swift",
            ])
    }

    @Test func theStampChangesWithAnythingTheProgramIsBuiltFrom() {
        let stamp = ActionBuild.stamp(compiler: "swift 6.0", sources: ["lib", "action"])
        #expect(stamp == ActionBuild.stamp(compiler: "swift 6.0", sources: ["lib", "action"]))
        #expect(stamp != ActionBuild.stamp(compiler: "swift 6.1", sources: ["lib", "action"]))
        #expect(stamp != ActionBuild.stamp(compiler: "swift 6.0", sources: ["lib", "action changed"]))
        #expect(stamp != ActionBuild.stamp(compiler: "swift 6.0", sources: ["lib", "action", "more"]))
    }

    @Test func aLaunchsSessionIsReadThroughLoginShellNoise() {
        let output = "zprofile says hi\n{\"session\":{\"folder\":\"/p\",\"id\":\"T-1\"}}\n"
        #expect(ActionBuild.session(in: output) == Session(id: "T-1", folder: "/p"))
        #expect(ActionBuild.session(in: "no json here") == nil)
    }

    @Test func reportsAreReadThroughLoginShellNoise() {
        let output =
            "zprofile says hi\n" + #"{"states":{"a":{"because":"asking","state":"needsYou"},"b":null}}"# + "\n"
        let states = ActionBuild.states(in: output)
        #expect(states?["a"] == .some(Report(.needsYou, because: "asking")))
        #expect(states?["b"] == .some(nil))
        #expect(states?.count == 2)
        #expect(ActionBuild.states(in: "no json here") == nil)
    }

    @Test func theManifestIsReadThroughLoginShellNoise() {
        let output =
            "zprofile says hi\n" + #"{"chord":"cmd+r","name":"Remind","protocol":1,"settings":[],"type":"run"}"# + "\n"
        #expect(ActionBuild.manifest(in: output) == Manifest(name: "Remind", chord: "cmd+r", type: "run"))
        #expect(ActionBuild.manifest(in: "error: no such file") == nil)
        #expect(ActionBuild.manifest(in: "{not json}") == nil)
    }

    @Test func titlesAreReadThroughLoginShellNoise() {
        let output = "zprofile says hi\n" + #"{"titles":{"a":"Login bug","b":null}}"# + "\n"
        #expect(ActionBuild.titles(in: output) == ["a": "Login bug", "b": nil])
        #expect(ActionBuild.titles(in: "no json here") == nil)
    }
}
