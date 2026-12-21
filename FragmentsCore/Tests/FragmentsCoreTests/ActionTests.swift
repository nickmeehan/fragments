import Foundation
import Testing

@testable import Cowork
@testable import FragmentsAction
@testable import FragmentsCore
@testable import Rex
@testable import WisprFlow

/// An action with one setting of every kind, the way someone would write it in ~/.fragments/actions.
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

/// Answers one verb as the Remind program would, with `input` on its stdin.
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

/// A launch action, the way someone would write one: it starts a session and can come back to it. It writes neither
/// retitle nor titles.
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

/// Answers a verb for every fragment at once, as `A`'s program would; `emit` gets each line `watch` prints.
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

/// A launch that can only be asked, the way a reminder would be: due ones need you.
private struct Chore: ReportsState {
    static let name = "Chore"
    static let chord: Chord = "cmd+j"

    func start(_ fragment: Fragment) throws -> Session { Session(id: "C-\(fragment.id)") }
    func attach(_ fragment: Fragment, to session: Session) throws -> Session { session }
    func states(of fragments: [Fragment]) throws -> [Fragment.ID: Report] {
        Dictionary(uniqueKeysWithValues: fragments.map { ($0.id, Report(.needsYou, because: "due today")) })
    }
}

/// A launch that tells: it reports every fragment working, then takes the first one's report back.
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

/// What `watch` prints before it returns or throws, as a program's stdout would hold it.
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
        #expect(manifest.icon == "bolt")  // Remind names no icon, so it gets its kind's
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

    /// Stored values fill the properties; anything not stored keeps the default the action declares.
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

    /// Attach gets the session and prints the one to keep in its place.
    @Test func attachGetsTheSessionBackAndPrintsTheOneToKeep() throws {
        var started = sample
        started.session = Session(id: "T-7")
        let output = try #require(try launch("attach", started))
        #expect(
            try ActionWire.decoder.decode(LaunchResult.self, from: output).session
                == Session(id: "T-7 again", folder: "/work"))
    }

    /// One run answers for every fragment; an action that doesn't write titles says nothing about any of them.
    @Test func titlesAnswerForEveryFragmentAtOnce() throws {
        var started = sample
        started.session = Session(id: "T-7")
        let output = try #require(try launchTitles([started, sample]))
        #expect(try ActionWire.decoder.decode(TitlesResult.self, from: output) == TitlesResult(titles: [:]))
        #expect(throws: ActionProgram.Failure.self) { try respond("titles", ActionInput(fragment: sample)) }
    }

    /// The manifest says who reports and how, so Fragments asks only those that answer and watches only those that
    /// tell.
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

    /// Watch prints a line at each report, and nothing once it returns.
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

    /// One that doesn't report says so, rather than answering with nothing.
    @Test func anActionThatDoesNotReportRefusesStatesAndWatch() {
        #expect(throws: ActionProgram.Failure.self) { try launched("states", [sample], as: Ticket.self) }
        #expect(throws: ActionProgram.Failure.self) { try launched("watch", [sample], as: Ticket.self) }
        #expect(throws: ActionProgram.Failure.self) { try launched("states", [sample], as: Pager.self) }
        #expect(throws: ActionProgram.Failure.self) { try respond("states", ActionInput(fragment: sample)) }
    }

    /// A state, a because, and a report taken back all survive the wire.
    @Test func reportsSurviveTheWire() throws {
        let result = StatesResult(states: ["a": Report(.needsYou, because: "asking to run ls"), "b": nil])
        let data = try ActionWire.encoder.encode(result)
        #expect(
            String(decoding: data, as: UTF8.self)
                == #"{"states":{"a":{"because":"asking to run ls","state":"needsYou"},"b":null}}"#)
        #expect(try ActionWire.decoder.decode(StatesResult.self, from: data) == result)
    }

    /// Null means "no title" and an absent id means "can't tell": both survive the wire.
    @Test func noTitleAndUnknownStayApartOnTheWire() throws {
        let result = TitlesResult(titles: ["a": "Login bug", "b": nil])
        let data = try ActionWire.encoder.encode(result)
        #expect(String(decoding: data, as: UTF8.self) == #"{"titles":{"a":"Login bug","b":null}}"#)
        let decoded = try ActionWire.decoder.decode(TitlesResult.self, from: data)
        #expect(decoded == result)
        #expect(decoded.titles["c"] == nil)
        #expect(decoded.titles["b"] == .some(nil))
    }

    @Test func attachWithoutASessionSaysSo() {
        #expect(throws: ActionProgram.Failure.self) { try launch("attach", sample) }
        #expect(throws: ActionProgram.Failure.self) { try launch("retitle", sample) }
        #expect(throws: ActionProgram.Failure.self) { try launch("end", sample) }
    }

    /// Ticket writes neither retitle nor end: it still compiles, and each does nothing.
    @Test func retitleAndEndDoNothingUnlessTheActionWritesThem() throws {
        var started = sample
        started.session = Session(id: "T-7")
        #expect(try launch("retitle", started) == nil)
        #expect(try launch("end", started) == nil)
        #expect(throws: ActionProgram.Failure.self) { try respond("end", ActionInput(fragment: started)) }
    }

    /// Open and run actions hand the thought off; there is nothing to come back to.
    @Test func onlyALaunchActionAttaches() {
        #expect(throws: ActionProgram.Failure.self) { try respond("attach", ActionInput(fragment: sample)) }
    }

    @Test func inputRoundTripsThroughTheWire() throws {
        let input = ActionInput(fragment: sample, settings: ["model": "opus"])
        let data = try ActionWire.encoder.encode(input)
        #expect(try ActionWire.decoder.decode(ActionInput.self, from: data) == input)
    }

    /// `+`, `&` and `?` would each change the text under one query decoder or another if left bare.
    @Test func queryEscapingLeavesOnlyUnreservedCharacters() {
        #expect("1+1 & \"why\"?\n— caf\u{E9}".queryEscaped == "1%2B1%20%26%20%22why%22%3F%0A%E2%80%94%20caf%C3%A9")
        #expect("a-b_c.d~e".queryEscaped == "a-b_c.d~e")
    }
}

/// A folder standing in for Claude's IndexedDB: each file is written as given, bytes and all.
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

    /// Shaped like Claude's cache on 2026-11-17: an id as a length-prefixed string (`"`, 28, the id, then the next
    /// field's type letter), a hundred-odd bytes from the prompt the task began with.
    @Test func aTaskIsFoundByItsOpeningWordsNearestFirst() throws {
        let filler = String(repeating: "\u{1}x", count: 60)
        let first = "Draft the Q2 update for Arbor, then the deck"
        let cache = try claudeCache([
            "leveldb/000507.log": bytes(
                "\"\u{1c}cse_01AAAAAAAAAAAAAAAAAAAAAAN", filler, first, filler,
                "e:cse_01BBBBBBBBBBBBBBBBBBBBBB\"", filler, "buy stamps on the way home"),
            "blob/a7/8f/8fea": bytes(String(repeating: filler, count: 9), "the end"),
        ])
        #expect(Cowork.taskID(startingWith: first + "\nmore", in: cache) == "cse_01AAAAAAAAAAAAAAAAAAAAAA")
        #expect(Cowork.taskID(startingWith: "buy stamps on the way home", in: cache) == "cse_01BBBBBBBBBBBBBBBBBBBBBB")
        #expect(Cowork.taskID(startingWith: "never sent", in: cache) == nil)
        #expect(Cowork.taskID(startingWith: "the end", in: cache) == nil)  // no id within 1 KB
        #expect(Cowork.taskID(startingWith: "  \n", in: cache) == nil)
    }

    /// A prompt kept as two-byte text, or as JSON that escapes its quotes, is still found by its opening words.
    @Test func aTaskIsFoundWhateverTheEncoding() throws {
        var twoByte = Data("\"\u{1c}cse_01AAAAAAAAAAAAAAAAAAAAAA".utf8)
        twoByte.append("Café — the Q4 invoice".data(using: .utf16LittleEndian)!)
        let cache = try claudeCache([
            "a": twoByte, "b": bytes(#"{"id":"cse_01BBBBBBBBBBBBBBBBBBBBBB","prompt":"Ask \"Arbor\" why"}"#),
        ])
        #expect(Cowork.taskID(startingWith: "Café — the Q4 invoice", in: cache) == "cse_01AAAAAAAAAAAAAAAAAAAAAA")
        #expect(Cowork.taskID(startingWith: "Ask \"Arbor\" why", in: cache) == "cse_01BBBBBBBBBBBBBBBBBBBBBB")
    }

    /// The length byte caps an id the next field's letter follows; a JSON id ends at its quote; a stub is no id.
    @Test func idsAreReadWholeAndNoFurther() {
        let ids = Cowork.taskIDs(
            in: bytes("cse_short \"\u{1c}cse_01AAAAAAAAAAAAAAAAAAAAAAN \"cse_01BBBBBBBBBBBBBBBBBBBBBB\" cse_"))
        #expect(ids.map(\.id) == ["cse_01AAAAAAAAAAAAAAAAAAAAAA", "cse_01BBBBBBBBBBBBBBBBBBBBBB"])
        #expect(ids.first?.at == 12)
    }
}

/// Cowork against a stand-in `open` (`FRAGMENTS_OPEN`) that logs each link, and a stand-in cache
/// (`FRAGMENTS_CLAUDE_CACHE`), both named in the environment Cowork is handed. Never the process's: a `setenv` while
/// another test starts a process can make that start fail.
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

    /// Sent since: found by its opening words, opened, and handed back to be kept.
    @Test func attachFindsTheSentTaskAndHandsItBack() throws {
        let cowork = try cowork(cache: ["log": bytes("\"\u{1c}cse_01AAAAAAAAAAAAAAAAAAAAAAS\u{4}", "buy stamps")])
        let kept = try cowork.attach(sample, to: Session(id: "draft"))
        #expect(kept == Session(id: "cse_01AAAAAAAAAAAAAAAAAAAAAA"))
        #expect(opened == ["-g claude://claude.ai/cowork/cse_01AAAAAAAAAAAAAAAAAAAAAA"])
    }

    /// A known task opens straight away, with no look in the cache.
    @Test func attachOpensAKnownTask() throws {
        let kept = try cowork().attach(sample, to: Session(id: "cse_01BBBBBBBBBBBBBBBBBBBBBB"))
        #expect(kept == Session(id: "cse_01BBBBBBBBBBBBBBBBBBBBBB"))
        #expect(opened == ["-g claude://claude.ai/cowork/cse_01BBBBBBBBBBBBBBBBBBBBBB"])
    }

    /// Never sent, or no longer cached: the thought opens as a draft again, and stays one.
    @Test func attachOpensTheDraftAgainWhenClaudeHasNoTask() throws {
        let kept = try cowork().attach(sample, to: Session(id: "draft"))
        #expect(kept == Session(id: "draft"))
        #expect(opened == ["-g claude://cowork/new?q=buy%20stamps"])
    }
}

/// Rex against a stand-in `rex` (`FRAGMENTS_REX`) that logs what it was asked and answers like Rex Beta 1925, named in
/// the environment Rex is handed, never the process's (see `CoworkLaunchTests`).
@Suite struct RexTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "rex-test-\(UUID())")
    private var log: String { (try? String(contentsOf: folder.appending(path: "log"), encoding: .utf8)) ?? "" }

    /// `alive` makes `session inspect` find the session; `select-fails` makes Rex refuse everything else (show, rename,
    /// kill, naming's setup); `ls-fails` makes `session ls` fail; `named` makes `skill status` say your agents name
    /// their sessions. `session ls` prints the file `sessions`, `block ls -s S` the file `blocks-S` (no file: no such
    /// session), `block call -s S -b B` the file `status-S-B`, and `events` the file `events`.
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

    /// Three settings: where the session runs, what runs in it, and whether agents name their sessions. The agent's
    /// model, effort and permissions are its own settings.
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

    /// Your command as you wrote it, flags and all; the thought after `--` as one argument, exactly as typed.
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

    /// The session is Rex's, and all the fragment keeps. What runs in it is Claude Code unless you say otherwise.
    @Test func startOpensASessionNamedAfterTheFragmentAndShowsIt() throws {
        let session = try rex(settings: ["folder": folder.path], "named").start(sample)
        #expect(session == Session(id: "session:new", folder: folder.path))
        #expect(log.hasPrefix("skill status --json\nnew frag-20261111-090000-00ff --cwd \(folder.path) --shell zsh"))
        #expect(log.contains("\nclaude -- 'buy stamps'\n"))
        let calls = log.split(separator: "\n")
        #expect(calls.suffix(2) == ["client list --json", "-C client:app do session.select session_id=session:new"])
    }

    /// Your command, read by the shell as you wrote it: another agent, or Claude Code with flags of its own.
    @Test func startRunsTheCommandYouSet() throws {
        try _ = rex(settings: ["folder": folder.path, "command": "codex --model o3"], "named").start(sample)
        #expect(log.contains("\ncodex --model o3 -- 'buy stamps'\n"))
        #expect(!log.contains("\nclaude "))
    }

    /// Rex's own setup has your agents name their sessions: run before a session starts while Rex says it isn't done.
    @Test func startHasRexSetUpSessionNamingUntilItIsDone() throws {
        try _ = rex(settings: ["folder": folder.path]).start(sample)
        #expect(log.hasPrefix("skill status --json\nskill setup --session-naming\nnew frag-20261111-090000-00ff "))
    }

    /// Off, Rex isn't asked about naming at all.
    @Test func withNamingOffRexIsNotAskedAboutIt() throws {
        try _ = rex(settings: ["folder": folder.path, "naming": "false"]).start(sample)
        #expect(log.hasPrefix("new frag-20261111-090000-00ff "))
        #expect(!log.contains("skill"))
    }

    /// Naming is a nicety: a Rex that can't set it up still starts the session.
    @Test func aRexThatCantSetUpNamingStillStartsTheSession() throws {
        let session = try rex(settings: ["folder": folder.path], "select-fails").start(sample)
        #expect(session.id == "session:new")
        #expect(log.contains("skill setup --session-naming\nnew frag-20261111-090000-00ff "))
    }

    /// Done only when Rex says so; anything else, an older Rex's error included, runs the setup again.
    @Test func namingIsDoneOnlyWhenRexSaysSo() {
        #expect(Rex.namesSessions(in: #"{"agents": ["claude"], "session_naming": true}"#))
        #expect(Rex.namesSessions(in: #"{"session_naming":true}"#))
        #expect(!Rex.namesSessions(in: #"{"session_naming": false}"#))
        #expect(!Rex.namesSessions(in: "error: unrecognized subcommand 'skill'"))
    }

    /// A fragment from before Fragments kept Rex's id kept Claude's conversation as its session: found by the name it
    /// was started under, and handed back in the new shape.
    @Test func attachShowsTheSessionWhileItIsAlive() throws {
        let kept = try rex("alive").attach(sample, to: Session(id: "sid", folder: "/p"))
        #expect(
            log.split(separator: "\n") == [
                "session inspect --json -- frag-20261111-090000-00ff", "client list --json",
                "-C client:app do session.select session_id=session:alive",
            ])
        #expect(kept == Session(id: "session:alive", folder: "/p"))
    }

    /// By Rex's id first, so a session renamed in Rex is still found. A Claude conversation kept beside it, from when
    /// this action resumed conversations itself, is left behind.
    @Test func attachFindsTheSessionByRexsIdWhateverItIsCalled() throws {
        let kept = try rex("alive").attach(sample, to: Session(id: "session:started", resume: "sid"))
        #expect(log.hasPrefix("session inspect --json -- session:started\nclient list --json\n"))
        #expect(kept == Session(id: "session:alive"))
    }

    /// Gone (closed in Rex): a new session starts the thought again, and its id is handed back to be kept.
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

    /// The session it opened is open whether or not Rex will show it, so the fragment keeps it.
    @Test func aSessionOpenedAgainIsKeptWhenRexWontShowIt() throws {
        let kept = try rex("select-fails").attach(sample, to: Session(id: "session:gone"))
        #expect(kept.id == "session:new")
    }

    /// Opened again, a titled fragment's session takes the title by a rename, so one that starts with a dash is safe.
    @Test func aSessionOpenedAgainTakesTheTitle() throws {
        var titled = sample
        titled.title = "-fix it's broken"
        try _ = rex().attach(titled, to: Session(id: "sid", folder: folder.path))
        let calls = log.split(separator: "\n")
        #expect(
            calls.prefix(2) == [
                "session inspect --json -- -fix it's broken", "session inspect --json -- frag-20261111-090000-00ff",
            ])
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

    /// Nothing running: nothing to rename. Attach opens it again under the new title.
    @Test func retitleLeavesASessionThatIsGone() throws {
        var titled = sample
        titled.title = "Login bug"
        try rex().retitle(titled, in: Session(id: "session:gone"))
        #expect(!log.contains("rename"))
        #expect(!log.contains("new "))
    }

    /// The session ↩ would show is the one that closes: found by Rex's id, killed by it.
    @Test func endClosesTheRunningSession() throws {
        try rex("alive").end(sample, in: Session(id: "session:started"))
        #expect(
            log.split(separator: "\n") == [
                "session inspect --json -- session:started", "session kill -- session:alive",
            ])
    }

    /// Nothing running (closed): nothing to close, and nothing is opened to close it.
    @Test func endLeavesASessionThatIsGone() throws {
        try rex().end(sample, in: Session(id: "session:gone"))
        #expect(!log.contains("kill"))
        #expect(!log.contains("new "))
    }

    @Test func endSaysWhyRexWouldNotClose() throws {
        let rex = try rex("alive", "select-fails")
        #expect(throws: Rex.Problem.self) { try rex.end(sample, in: Session(id: "session:started")) }
    }

    /// One `rex session ls` answers for every fragment. A name of its own is the title, `frag-<id>` is none, and a
    /// session Rex doesn't list or a fragment from before Fragments kept Rex's id says nothing.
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
        #expect(log == "session ls --json\n")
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

    /// Claude's program status as the row shows it: blocked and failed need you, with Claude's words or the kind's.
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

    /// The root record speaks for the block: a sub-agent's or a background shell's is Claude's own business. Claude's
    /// block is the session's first.
    @Test func theRootRecordOfTheFirstBlockIsWhereClaudeStands() {
        let records = #"{"records": [{"id": "a1b2", "state": "working"}, {"state": "blocked", "kind": "question"}]}"#
        #expect(Rex.state(in: records) == Report(.needsYou, because: "asking a question"))
        #expect(Rex.state(in: #"{"records": [{"id": "a1b2", "state": "working"}]}"#) == nil)
        #expect(Rex.state(in: #"{"records": [{"id": "", "state": "done"}]}"#) == Report(.done))
        #expect(Rex.firstBlock(in: #"{"blocks": [{"block_id": "block:2"}, {"block_id": "block:1"}]}"#) == "block:1")
        #expect(Rex.firstBlock(in: "no server") == nil)
    }

    /// The event lines that matter: the root's status changing or going, a block closing, a session going.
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

    /// Where each session stands first, as one report, then each change to the agent's block as Rex announces it,
    /// until Rex's event stream ends, which ends the watch with a reason. A session Rex doesn't know, or one saved
    /// before Rex's id was kept, has nothing to say.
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

    /// Two actions that are on can't share a chord: the earlier keeps it and the later says why it is off.
    @Test func aChordClashTurnsTheLaterActionOffWithTheReason() {
        let actions = ActionCatalog.resolve(
            [found("remind", chord: "cmd+control+return"), found("standup", chord: "cmd+control+return")],
            choices: [:])
        #expect(actions.map(\.on) == [true, false])
        #expect(actions[1].problem == "Remind uses ⌘⌃↩.")
    }

    /// Only a launch reports, and only in a way this Fragments knows; anything else is read as not reporting.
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

    /// An action is drawn with the icon it names; a manifest from before icons gets its kind's, and one still
    /// building gets a run's bolt.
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

    /// The Actions view records a new chord only when nobody else has it.
    @Test func aChordsOwnerIsAReservedNameOrAnotherActionThatIsOn() {
        let actions = ActionCatalog.resolve(
            [found("remind", chord: "cmd+r"), found("standup", chord: "cmd+u")],
            choices: ["standup": ActionChoice(on: false)])
        #expect(ActionCatalog.owner(of: KeyCombo("cmd+r")!, among: actions, except: "standup") == "Remind")
        #expect(ActionCatalog.owner(of: KeyCombo("cmd+r")!, among: actions, except: "remind") == nil)
        #expect(ActionCatalog.owner(of: KeyCombo("cmd+u")!, among: actions, except: "remind") == nil)  // off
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

    /// Any change to the compiler, the library or the action's own source means a rebuild.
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
}
