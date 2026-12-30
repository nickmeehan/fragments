import Foundation
import Testing

@testable import Cowork
@testable import FragmentsAction
@testable import FragmentsCore

private func temporaryStore() -> FragmentStore {
    var store = FragmentStore(
        directory: FileManager.default.temporaryDirectory.appending(path: "fragments-test-\(UUID())"))
    store.trashItem = { try FileManager.default.removeItem(at: $0) }
    return store
}

@Suite struct FragmentTests {
    @Test func markdownRoundTripWithSession() throws {
        let session = Session(id: "abc-123", folder: "/tmp/proj")
        let original = Fragment(
            id: "20261106-224512-00ff", createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            text: "look into: the thing\n\nsecond paragraph", action: "rex", session: session)
        let parsed = try #require(Fragment(markdown: original.markdown))
        #expect(parsed == original)
    }

    @Test func plainNoteHasNoSession() throws {
        let parsed = try #require(Fragment(markdown: "---\nid: x\naction: keep\n---\n\nhello\n"))
        #expect(parsed.id == "x")
        #expect(parsed.text == "hello")
        #expect(parsed.session == nil)
    }

    @Test func anActionIdSurvivesTheRoundTripEvenWhenNothingKnowsIt() throws {
        let original = Fragment(
            id: "20261111-090000-00ff", createdAt: Date(timeIntervalSince1970: 1_800_000_000),
            text: "draft the update", action: "gone-since")
        #expect(original.markdown.contains("action: gone-since"))
        let parsed = try #require(Fragment(markdown: original.markdown))
        #expect(parsed == original)
        #expect(parsed.session == nil)
    }

    @Test func aFileWithoutAnActionIsAKeptNote() throws {
        let parsed = try #require(Fragment(markdown: "---\nid: x\n---\n\nhello\n"))
        #expect(parsed.action == "keep")
        #expect(try #require(Fragment(markdown: "---\nid: x\naction:\n---\n\nhello\n")).action == "keep")
    }

    @Test func aRexFileFromBeforeLaunchActionsKeepsItsClaudeSession() throws {
        let old = "---\nid: x\naction: claude\nsession: frag-x\nclaude_session: abc-123\nfolder: /p\n---\n\nhi\n"
        let parsed = try #require(Fragment(markdown: old))
        #expect(parsed.action == "rex")
        #expect(parsed.session == Session(id: "abc-123", folder: "/p"))
        #expect(parsed.markdown.contains("action: rex\nsession: abc-123\nfolder: /p\n"))
        #expect(!parsed.markdown.contains("claude_session"))
        #expect(try #require(Fragment(markdown: parsed.markdown)) == parsed)
    }

    @Test func aSessionNeedNotHaveAFolder() throws {
        let original = Fragment(id: "x", text: "hi", action: "linear", session: Session(id: "ENG-42"))
        #expect(!original.markdown.contains("folder:"))
        #expect(try #require(Fragment(markdown: original.markdown)).session == Session(id: "ENG-42"))
    }

    @Test func theWireCarriesTheSessionOnlyWhenThereIsOne() throws {
        var fragment = Fragment(
            id: "20261111-090000-00ff", createdAt: Date(timeIntervalSince1970: 1_800_000_000), text: "a\nb",
            action: "cowork")
        let plain = String(decoding: try ActionWire.encoder.encode(fragment), as: UTF8.self)
        #expect(
            plain == #"{"action":"cowork","created":"2027-01-15T08:00:00Z","id":"20261111-090000-00ff","text":"a\nb"}"#)
        fragment.session = Session(id: "s-1", folder: "/p")
        let launched = try ActionWire.encoder.encode(fragment)
        #expect(String(decoding: launched, as: UTF8.self).contains(#""session":{"folder":"\/p","id":"s-1"}"#))
        #expect(try ActionWire.decoder.decode(Fragment.self, from: launched) == fragment)
    }

    @Test func rejectsFilesWithoutFrontMatter() {
        #expect(Fragment(markdown: "just text") == nil)
        #expect(Fragment(markdown: "---\naction: keep\n---\nno id") == nil)
    }

    @Test func idsSortChronologically() {
        let earlier = Fragment.newID(now: Date(timeIntervalSince1970: 1_800_000_000))
        let later = Fragment.newID(now: Date(timeIntervalSince1970: 1_800_000_100))
        #expect(earlier < later)
    }

    @Test func theHeadingIsTheTitleElseTheFirstLine() {
        #expect(Fragment(text: "first line\nsecond").heading == "first line")
        #expect(Fragment(text: "first line\nsecond", title: "Named").heading == "Named")
    }

    @Test func aTitleAndResumeRoundTrip() throws {
        let original = Fragment(
            id: "x", createdAt: Date(timeIntervalSince1970: 1_800_000_000), text: "hi", title: "Login: the bug",
            action: "rex", session: Session(id: "session:01a1", folder: "/p", resume: "sid"))
        #expect(
            original.markdown.contains(
                "action: rex\ntitle: Login: the bug\nsession: session:01a1\nresume: sid\nfolder: /p\n"))
        #expect(try #require(Fragment(markdown: original.markdown)) == original)
        #expect(try ActionWire.decoder.decode(Fragment.self, from: ActionWire.encoder.encode(original)) == original)
        let before = try #require(Fragment(markdown: "---\nid: x\naction: rex\nsession: sid\n---\n\nhi\n"))
        #expect(before.title == nil)
        #expect(before.session == Session(id: "sid"))
    }
}

@Suite struct FragmentStoreTests {
    @Test func savesAndListsNewestFirst() throws {
        let store = temporaryStore()
        #expect(try store.all().isEmpty)
        try store.save(Fragment(id: "20260101-000000-0001", text: "old"))
        try store.save(Fragment(id: "20260102-000000-0001", text: "new"))
        #expect(try store.all().map(\.text) == ["new", "old"])
    }
}

@Suite struct KeyComboTests {
    @Test func parsesModifiersAndKey() {
        #expect(KeyCombo("option+space") == KeyCombo(modifiers: .option, key: "space"))
        #expect(KeyCombo("Cmd+Shift+F")?.modifiers == [.command, .shift])
        #expect(KeyCombo("Cmd+Shift+F")?.key == "f")
    }

    @Test func rejectsUnknownModifiers() {
        #expect(KeyCombo("hyper+space") == nil)
        #expect(KeyCombo("") == nil)
    }

    @Test func modifierSymbolsFollowTheOrderChordsAreWrittenIn() {
        #expect(Modifiers.command.symbols == "⌘")
        #expect(Modifiers([.control, .option, .shift, .command]).symbols == "⌘⇧⌥⌃")
        #expect(Modifiers().symbols.isEmpty)
    }

    @Test func chordsNameReturnEitherWay() {
        #expect(KeyCombo("cmd+option+return") == KeyCombo(modifiers: [.command, .option], key: "return"))
        #expect(KeyCombo("cmd+enter") == KeyCombo(modifiers: .command, key: "return"))
    }

    @Test func aComboIsWrittenTheWaySettingsReadsIt() {
        let combo = KeyCombo(modifiers: [.control, .command, .shift], key: "r")
        #expect(combo.written == "cmd+shift+control+r")
        #expect(KeyCombo(combo.written) == combo)
        #expect(KeyCombo(modifiers: .command, key: "return").written == "cmd+return")
    }

    @Test func comboSymbolsAreWhatTheFooterShows() {
        #expect(KeyCombo("cmd+option+return")?.symbols == "⌘⌥↩")
        #expect(KeyCombo("cmd+r")?.symbols == "⌘R")
        #expect(KeyCombo("cmd+shift+f5")?.symbols == "⌘⇧F5")
        #expect(KeyCombo("option+space")?.symbols == "⌥Space")
    }
}

@Suite struct LoginShellTests {
    @Test func rexIsOnThePathTheAppBuilds() {
        #expect(LoginShell.pathLine.hasPrefix(#"export PATH="$HOME/Library/Application Support/com.superlogical.rex/"#))
    }

    @Test func theCommandQuotesEachArgumentAfterThePath() {
        #expect(LoginShell.command(["/a b/action", "it's"]) == LoginShell.pathLine + "; '/a b/action' 'it'\\''s'")
    }

    @Test func aProgramCanReplaceTheShell() {
        #expect(
            LoginShell.command(["/a/action", "watch"], replacingShell: true)
                == LoginShell.pathLine + "; exec '/a/action' 'watch'")
    }
}

@Suite struct ReportTests {
    @Test func aRowSaysTheActionsWordsElseTheStatesOwn() {
        #expect(Report(.needsYou, because: "asking to run ls").words == "asking to run ls")
        #expect(Report(.needsYou).words == "needs you")
        #expect(Report(.working, because: "reading the tests").words == "reading the tests")
        #expect(Report(.working, because: "").words == nil)
        #expect(Report(.working).words == nil)
        #expect(Report(.done).words == "done")
        #expect(Report(.idle).words == nil)
        #expect(Report(.idle, because: "waiting for a prompt").words == "waiting for a prompt")
    }

    @Test func aRowShowsADotWhenItNeedsYouOrWorks() {
        #expect(Report(.needsYou).sign == .needsYou)
        #expect(Report(.needsYou, because: "asking to run ls").sign == .needsYou)
        #expect(Report(.working).sign == .working)
        #expect(Report(.working, because: "reading the tests").sign == .working)
        #expect(Report(.done).sign == nil)
        #expect(Report(.idle, because: "waiting for a prompt").sign == nil)
    }
}

@MainActor @Suite struct AppModelTests {
    private func makeModel() -> AppModel {
        AppModel(store: temporaryStore())
    }

    private func makeModelWithActions() -> AppModel {
        let model = makeModel()
        let program = URL(filePath: "/cache/bundled/cowork/action")
        model.actions = ActionCatalog.resolve(
            [
                FoundAction(
                    id: "cowork", origin: .bundled, program: program,
                    build: .built(Manifest(name: "Cowork", chord: "cmd+option+return", type: "open"))),
                FoundAction(
                    id: "remind", origin: .yours, program: URL(filePath: "/cache/yours/remind/action"),
                    build: .built(Manifest(name: "Remind", chord: "cmd+r", type: "run"))),
                FoundAction(
                    id: "standup", origin: .yours, program: URL(filePath: "/cache/yours/standup/action"),
                    build: .built(Manifest(name: "Standup", chord: "cmd+u", type: "run"))),
            ],
            choices: ["remind": ActionChoice(settings: ["list": "Errands"]), "standup": ActionChoice(on: false)])
        return model
    }

    @Test func spacePicksOneDictationToolWhichTakesNoChord() {
        let model = makeModel()
        let language = SettingSpec(key: "language", label: "Language", kind: .choice, choices: ["fr"], optional: true)
        model.actions = ActionCatalog.resolve(
            [
                FoundAction(
                    id: "murmur", origin: .yours, program: URL(filePath: "/cache/actions/yours/murmur/action"),
                    build: .built(Manifest(name: "Murmur Notes", chord: "cmd+m", type: "run")))
            ],
            tools: [
                FoundAction(
                    id: "wisprflow", origin: .bundled, program: URL(filePath: "/cache/bundled/wisprflow/action"),
                    build: .built(Manifest(name: "Wispr Flow", chord: "", type: "dictation"))),
                FoundAction(
                    id: "murmur", origin: .yours, program: URL(filePath: "/cache/yours/murmur/action"),
                    build: .built(Manifest(name: "Murmur", chord: "", type: "dictation", settings: [language]))),
            ],
            choices: [:])
        #expect(model.dictationTool?.id == "wisprflow")
        #expect(model.action("murmur")?.name == "Murmur Notes")
        #expect(model.action("murmur", dictation: true)?.name == "Murmur")
        model.beginCapture()
        #expect(model.captureHints == ["⌘↩ keep", "⌘M Murmur Notes", "⌘K all", "esc discard"])
        model.showList()
        _ = model.handle(.command(AppModel.actionsChord))
        #expect(model.handle(.char(" ", [])) == .chooseDictation("wisprflow", on: false))
        _ = model.handle(.down)
        #expect(model.handle(.char(" ", [])) == .chooseDictation("murmur", on: true))
        _ = model.handle(.char("r", []))
        #expect(!model.isRecording)
        #expect(model.handle(.char("o", [])) == .revealDictation)
        _ = model.handle(.enter([]))
        #expect(model.mode == .actionSettings("murmur", dictation: true))
        #expect(model.handle(.enter([])) == .choose("murmur", .setting(key: "language", value: "fr"), dictation: true))
    }

    @Test func keepSavesAndCloses() throws {
        let model = makeModel()
        model.draft = "  remember the milk \n"
        #expect(model.handle(.enter(.command)) == .keep)
        let saved = try model.store.all()
        #expect(saved.map(\.text) == ["remember the milk"])
        #expect(saved.first?.action == "keep")
        #expect(model.draft.isEmpty)
    }

    @Test func emptyDraftJustCloses() throws {
        let model = makeModel()
        model.draft = "   "
        #expect(model.handle(.enter(.command)) == .close)
        #expect(try model.store.all().isEmpty)
        #expect(model.handle(.escape) == .close)
    }

    @Test func anActionsChordSavesTheFragmentAndStartsItsProgram() throws {
        let model = makeModelWithActions()
        model.draft = "plan the offsite"
        guard case .start(let run) = model.handle(.enter([.command, .option])) else {
            Issue.record("expected start")
            return
        }
        let saved = try #require(try model.store.all().first)
        #expect(saved.text == "plan the offsite")
        #expect(saved.action == "cowork")
        #expect(saved.session == nil)
        #expect(run.name == "Cowork")
        #expect(run.program == URL(filePath: "/cache/bundled/cowork/action"))
        #expect(run.input.fragment.id == saved.id)
        #expect(run.input.fragment.text == "plan the offsite")
        #expect(run.input.settings.isEmpty)
        #expect(model.draft.isEmpty)
    }

    @Test func aCommandLetterStartsTheActionThatOwnsIt() throws {
        let model = makeModelWithActions()
        model.draft = "buy stamps"
        guard case .start(let run) = model.handle(.command(KeyCombo(modifiers: .command, key: "r"))) else {
            Issue.record("expected start")
            return
        }
        #expect(run.name == "Remind")
        #expect(run.input.fragment.action == "remind")
        #expect(run.input.settings == ["list": "Errands"], "the run carries only the settings you changed")
    }

    @Test func aCommandChordNoActionOwnsGoesToTheEditor() throws {
        let model = makeModelWithActions()
        model.draft = "not yet"
        #expect(model.handle(.command(KeyCombo(modifiers: .command, key: "a"))) == .ignored, "⌘A still selects all")
        #expect(model.handle(.command(KeyCombo(modifiers: .command, key: "u"))) == .ignored, "Standup is off")
        #expect(model.draft == "not yet")
        #expect(try model.store.all().isEmpty)
    }

    @Test func anEmptyDraftStartsNothing() throws {
        let model = makeModelWithActions()
        model.draft = "  "
        #expect(model.handle(.enter([.command, .option])) == .close)
        #expect(try model.store.all().isEmpty)
    }

    @Test func theFooterListsKeepTheActionsThatAreOnAndCommandK() {
        let model = makeModelWithActions()
        #expect(model.captureHints == ["⌘↩ keep", "⌘⌥↩ Cowork", "⌘R Remind", "⌘K all", "esc discard"])
        #expect(
            model.captureHints(actionLimit: 1) == ["⌘↩ keep", "⌘⌥↩ Cowork", "⌘K all", "esc discard"],
            "when the line is full the last actions drop off; ⌘K and esc always stay")
        #expect(model.captureHints(actionLimit: 0) == ["⌘↩ keep", "⌘K all", "esc discard"])
    }

    @Test func commandChordNoActionOwnsLeavesTheDraftAlone() throws {
        let model = makeModel()
        model.draft = "not yet"
        #expect(model.handle(.enter([.command, .control])) == .handled)
        #expect(model.draft == "not yet")
        #expect(try model.store.all().isEmpty)
    }

    @Test func typingPassesThroughInCapture() {
        let model = makeModel()
        #expect(model.handle(.char("a", [])) == .ignored)
        #expect(model.handle(.enter([])) == .ignored)
    }

    @Test func listNavigationAndJumps() throws {
        let model = makeModel()
        for index in 1...3 {
            try model.store.save(Fragment(id: "20260101-00000\(index)-0000", text: "note \(index)"))
        }
        model.showList()
        #expect(model.mode == .list)
        #expect(model.selection == 0)
        #expect(model.handle(.down) == .handled)
        #expect(model.handle(.down) == .handled)
        #expect(model.handle(.down) == .handled)
        #expect(model.selection == 2)
        #expect(model.handle(.up) == .handled)
        #expect(model.selection == 1)
        #expect(model.handle(.command(AppModel.jumpChords[2])) == .handled)
        #expect(model.mode == .detail("20260101-000001-0000"))
        #expect(model.draft == "note 1")
    }

    @Test func onlyCommandNumbersJump() throws {
        let model = makeModel()
        for index in 10...19 {
            try model.store.save(Fragment(id: "20260101-0000\(index)-0000", text: "note \(index)"))
        }
        model.showList()
        #expect(AppModel.jumpChords.map(\.symbols) == ["⌘1", "⌘2", "⌘3", "⌘4", "⌘5", "⌘6", "⌘7", "⌘8", "⌘9"])
        for key: Key in [
            .char("a", []), .char("2", []), .command(KeyCombo(modifiers: [.command, .shift], key: "2")),
            .command(KeyCombo(modifiers: .command, key: "0")),
        ] {
            #expect(model.handle(key) == .ignored, "a letter or digit, ⌘⇧2 and ⌘0 go to the filter field")
            #expect(model.mode == .list)
        }
        #expect(model.handle(.command(KeyCombo(modifiers: .command, key: "9"))) == .handled)
        #expect(model.mode == .detail(model.fragments[8].id))
        #expect(model.selection == 8)
    }

    @Test func aJumpPastTheLastRowDoesNothing() throws {
        let model = makeModel()
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "only"))
        model.showList()
        #expect(model.handle(.command(AppModel.jumpChords[1])) == .handled)
        #expect(model.mode == .list)
        #expect(model.selection == 0)
    }

    @Test func escapeInDetailSavesEditAndReturnsToList() throws {
        let model = makeModel()
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "draft"))
        model.showList()
        #expect(model.handle(.enter([])) == .handled)
        model.draft = "draft, revised"
        #expect(model.handle(.escape) == .handled)
        #expect(model.mode == .list)
        #expect(try model.store.all().first?.text == "draft, revised")
    }

    @Test func captureChordsInDetailSaveLikeEscape() throws {
        let model = makeModel()
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "draft"))
        model.showList()
        #expect(model.handle(.enter([])) == .handled)
        model.draft = "draft, revised"
        #expect(model.handle(.enter([.command, .shift])) == .handled)
        #expect(model.mode == .list)
        #expect(try model.store.all().first?.text == "draft, revised")
        #expect(model.handle(.enter([])) == .handled)
        #expect(model.handle(.enter(.command)) == .handled)
        #expect(model.mode == .list)
        #expect(model.handle(.enter([])) == .handled)
        #expect(model.handle(.enter([.command, .option])) == .handled)
        #expect(model.mode == .list)
        #expect(model.handle(.enter([])) == .handled)
        #expect(model.handle(.command(KeyCombo(modifiers: .command, key: "a"))) == .ignored)
        #expect(model.mode == .detail("20260101-000001-0000"))
    }

    @Test func handedOffFragmentsOpenAsNotes() throws {
        let model = makeModel()
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "handed off", action: "cowork"))
        model.showList()
        #expect(model.handle(.enter([])) == .handled)
        #expect(model.mode == .detail("20260101-000001-0000"))
    }

    @Test func anOldRexFragmentAttachesThroughTheRexAction() throws {
        let model = makeModel()
        model.actions = ActionCatalog.resolve(
            [
                FoundAction(
                    id: "rex", origin: .bundled, program: URL(filePath: "/cache/bundled/rex/action"),
                    build: .built(Manifest(name: "Rex", chord: "cmd+shift+return", type: "launch")))
            ],
            choices: ["rex": ActionChoice(settings: ["effort": "high"])])
        let old = "---\nid: 20260101-000001-0000\naction: claude\nsession: frag-x\nclaude_session: sid\n---\n\nagent\n"
        try FileManager.default.createDirectory(at: model.store.directory, withIntermediateDirectories: true)
        try old.write(
            to: model.store.directory.appending(path: "20260101-000001-0000.md"), atomically: true, encoding: .utf8)
        model.showList()
        guard case .start(let run) = model.handle(.command(AppModel.jumpChords[0])) else {
            Issue.record("expected attach")
            return
        }
        #expect(run.verb == .attach)
        #expect(run.program == URL(filePath: "/cache/bundled/rex/action"))
        #expect(run.input.fragment.session == Session(id: "sid"))
        #expect(run.input.settings == ["effort": "high"])
    }

    private func makeFullModel() -> AppModel {
        let model = makeModel()
        func yours(_ id: String, _ build: FoundAction.Build) -> FoundAction {
            FoundAction(id: id, origin: .yours, program: URL(filePath: "/cache/yours/\(id)/action"), build: build)
        }
        let settings = [
            SettingSpec(key: "list", label: "List", kind: .text, defaultValue: "Inbox"),
            SettingSpec(key: "notify", label: "Notify when done", kind: .toggle, defaultValue: "false"),
            SettingSpec(key: "effort", label: "Effort", kind: .choice, choices: ["low", "high"], optional: true),
        ]
        model.actions = ActionCatalog.resolve(
            [
                FoundAction(
                    id: "cowork", origin: .bundled, program: URL(filePath: "/cache/bundled/cowork/action"),
                    build: .built(Manifest(name: "Cowork", chord: "cmd+option+return", type: "open"))),
                yours("post", .failed("Post.swift:12: cannot find 'send' in scope")),
                yours("remind", .built(Manifest(name: "Remind", chord: "cmd+r", type: "run", settings: settings))),
                yours("standup", .built(Manifest(name: "Standup", chord: "cmd+u", type: "run"))),
                yours(
                    "ticket",
                    .built(Manifest(name: "Ticket", chord: "cmd+t", type: "launch", appBundleID: "com.example.tracker"))
                ),
            ],
            choices: ["remind": ActionChoice(settings: ["list": "Errands"]), "standup": ActionChoice(on: false)])
        return model
    }

    @Test func aLaunchChordSavesTheFragmentAndKeepsTheSessionItReturns() throws {
        let model = makeFullModel()
        model.draft = "fix the login bug"
        guard case .start(let run) = model.handle(.command(KeyCombo(modifiers: .command, key: "t"))) else {
            Issue.record("expected start")
            return
        }
        #expect(run.verb == .start)
        #expect(run.returnsSession)
        #expect(run.appToBringForward == nil, "the chord leaves the tracker where it is")
        let saved = try #require(try model.store.all().first)
        #expect(saved.action == "ticket")
        #expect(saved.session == nil)
        model.started(saved.id, session: Session(id: "ENG-42"))
        #expect(try model.store.all().first?.session == Session(id: "ENG-42"))
    }

    @Test func enterOnALaunchedFragmentAttaches() throws {
        let model = makeFullModel()
        let session = Session(id: "ENG-42", folder: "/w")
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "bug", action: "ticket", session: session))
        model.showList()
        guard case .start(let run) = model.handle(.enter([])) else {
            Issue.record("expected attach")
            return
        }
        #expect(run.verb == .attach)
        #expect(run.returnsSession)
        #expect(run.appToBringForward == "com.example.tracker", "↩ brings the tracker to the front")
        #expect(run.name == "Ticket")
        #expect(run.input.fragment.session == session)
    }

    @Test func anAttachThatOpensANewSessionIsKept() throws {
        let model = makeFullModel()
        let fragment = Fragment(id: "20260101-000001-0000", text: "bug", action: "ticket", session: Session(id: "old"))
        try model.store.save(fragment)
        let modified = {
            try FileManager.default.attributesOfItem(atPath: model.store.url(for: fragment).path)[.modificationDate]
                as? Date
        }
        let before = try modified()
        model.started(fragment.id, session: Session(id: "old"))
        #expect(try modified() == before, "the same session leaves the file alone")
        model.started(fragment.id, session: Session(id: "new", resume: "conversation"))
        #expect(try model.store.all().first?.session == Session(id: "new", resume: "conversation"))
    }

    @Test func aRowsIconIsANoteOrItsActions() {
        let model = makeFullModel()
        #expect(model.icon(for: Fragment(text: "note")) == "note.text")
        #expect(model.icon(for: Fragment(text: "handed off", action: "cowork")) == "note.text")
        #expect(
            model.icon(for: Fragment(text: "bug", action: "ticket", session: Session(id: "1")))
                == "arrow.uturn.backward.square")
        #expect(
            model.icon(for: Fragment(text: "old", action: "gone", session: Session(id: "1")))
                == "arrow.uturn.backward.square", "a launch whose action is gone wears a launch's icon")
    }

    @Test func theListAsksEachLaunchActionForItsTitles() throws {
        let model = makeFullModel()
        try model.store.save(
            Fragment(id: "20260101-000001-0000", text: "a", action: "ticket", session: Session(id: "1")))
        try model.store.save(
            Fragment(id: "20260101-000002-0000", text: "b", action: "ticket", session: Session(id: "2")))
        try model.store.save(Fragment(id: "20260101-000003-0000", text: "note"))
        try model.store.save(Fragment(id: "20260101-000004-0000", text: "c", action: "cowork"))
        model.showList()
        let runs = model.titleRuns
        #expect(runs.map(\.program.path) == ["/cache/yours/ticket/action"])
        #expect(runs.first?.input.fragments.map(\.id) == ["20260101-000002-0000", "20260101-000001-0000"])
    }

    private func makeReportingModel() -> AppModel {
        let model = makeModel()
        func launch(_ id: String, chord: String, reports: Reporting?) -> FoundAction {
            FoundAction(
                id: id, origin: .yours, program: URL(filePath: "/cache/yours/\(id)/action"),
                build: .built(Manifest(name: id, chord: chord, type: "launch", reports: reports?.rawValue)))
        }
        model.actions = ActionCatalog.resolve(
            [
                launch("chore", chord: "cmd+j", reports: .asked), launch("pager", chord: "cmd+p", reports: .told),
                launch("ticket", chord: "cmd+t", reports: nil),
            ],
            choices: [:])
        return model
    }

    @Test func eachReportingActionIsAskedOrWatchedWithEveryFragmentItStarted() throws {
        let model = makeReportingModel()
        try model.store.save(
            Fragment(id: "20260101-000001-0000", text: "a", action: "chore", session: Session(id: "1")))
        try model.store.save(
            Fragment(id: "20260101-000002-0000", text: "b", action: "pager", session: Session(id: "2")))
        try model.store.save(
            Fragment(id: "20260101-000003-0000", text: "c", action: "pager", session: Session(id: "3")))
        try model.store.save(
            Fragment(id: "20260101-000004-0000", text: "d", action: "ticket", session: Session(id: "4")))
        try model.store.save(Fragment(id: "20260101-000005-0000", text: "e", action: "pager"))
        #expect(model.stateRuns.map(\.program.path) == ["/cache/yours/chore/action"])
        #expect(model.stateRuns.map(\.verb) == [.states])
        #expect(model.stateRuns.first?.input.fragments.map(\.id) == ["20260101-000001-0000"])
        #expect(model.watchRuns.map(\.program.path) == ["/cache/yours/pager/action"])
        #expect(model.watchRuns.map(\.verb) == [.watch])
        #expect(
            model.watchRuns.first?.input.fragments.map(\.id) == ["20260101-000003-0000", "20260101-000002-0000"])
    }

    @Test func reportsAreKeptUntilTakenBackLeftOutOrForgotten() {
        let model = makeReportingModel()
        let fragments = (1...3).map {
            Fragment(id: "20260101-00000\($0)-0000", text: "\($0)", action: "pager", session: Session(id: "\($0)"))
        }
        let ids = fragments.map(\.id)
        model.adoptStates(
            [ids[0]: Report(.working), ids[1]: Report(.needsYou, because: "asking"), ids[2]: Report(.done)],
            asked: fragments)
        model.adoptStates([ids[0]: Report(.needsYou, because: "asking to run ls"), ids[2]: nil])
        #expect(
            model.reports == [
                ids[0]: Report(.needsYou, because: "asking to run ls"), ids[1]: Report(.needsYou, because: "asking"),
            ])
        model.adoptStates([ids[1]: Report(.working)], asked: fragments)
        #expect(model.reports == [ids[1]: Report(.working)])
        model.forgetStates(of: [fragments[1]])
        #expect(model.reports.isEmpty)
    }

    @Test func trashingAFragmentForgetsItsReport() throws {
        let model = makeReportingModel()
        let fragment = Fragment(id: "20260101-000001-0000", text: "a", action: "pager", session: Session(id: "1"))
        try model.store.save(fragment)
        model.adoptStates([fragment.id: Report(.needsYou)])
        model.showList()
        guard case .end = model.handle(.command(AppModel.trashChord)) else {
            Issue.record("expected end")
            return
        }
        #expect(model.reports.isEmpty)
    }

    @Test func aWorkingFragmentIsKeptUntilItsActionReportsSomethingElse() throws {
        let model = makeReportingModel()
        for (reported, trashes) in [
            (Report(.working), false), (Report(.needsYou), true), (Report(.done), true), (Report(.idle), true),
            (nil, true),
        ] {
            let fragment = Fragment(id: "20260101-000001-0000", text: "a", action: "chore", session: Session(id: "1"))
            try model.store.save(fragment)
            model.adoptStates([fragment.id: reported])
            model.showList()
            #expect(model.selectedIsWorking == !trashes)
            _ = model.handle(.command(AppModel.trashChord))
            #expect(try model.store.all().isEmpty == trashes, "\(String(describing: reported))")
        }
    }

    @Test func aFragmentWhoseActionIsGoneCanBeTrashedWhateverItLastReported() throws {
        let model = makeReportingModel()
        let fragment = Fragment(id: "20260101-000001-0000", text: "a", action: "chore", session: Session(id: "1"))
        try model.store.save(fragment)
        model.adoptStates([fragment.id: Report(.working)])
        model.actions = []
        model.showList()
        _ = model.handle(.command(AppModel.trashChord))
        #expect(try model.store.all().isEmpty)
    }

    @Test func titlesFromTheActionAreSavedUnlessYouRetitledSince() throws {
        let model = makeFullModel()
        let ids = ["20260101-000001-0000", "20260101-000002-0000", "20260101-000003-0000", "20260101-000004-0000"]
        for (index, id) in ids.enumerated() {
            try model.store.save(
                Fragment(id: id, text: "t\(index)", title: "Old \(index)", action: "ticket", session: Session(id: id)))
        }
        model.showList()
        let asked = try #require(model.titleRuns.first).input.fragments
        var edited = try #require(try model.store.all().first { $0.id == ids[2] })
        edited.title = "Mine"
        try model.store.save(edited)
        model.adoptTitles([ids[0]: "From Rex", ids[1]: nil, ids[2]: "From Rex"], asked: asked)
        let titles = Dictionary(uniqueKeysWithValues: try model.store.all().map { ($0.id, $0.title) })
        #expect(titles == [ids[0]: "From Rex", ids[1]: nil, ids[2]: "Mine", ids[3]: "Old 3"])
        #expect(model.fragments.first { $0.id == ids[0] }?.heading == "From Rex")
    }

    @Test func tTitlesALaunchedFragmentAndTellsItsAction() throws {
        let model = makeFullModel()
        let session = Session(id: "ENG-42")
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "bug", action: "ticket", session: session))
        model.showList()
        #expect(model.handle(.command(AppModel.titleChord)) == .handled)
        #expect(model.isTitling)
        #expect(model.titleDraft == "")
        #expect(model.handle(.char("x", [])) == .ignored, "typing goes to the field, not to trash")
        model.titleDraft = "  Login\nbug  "
        guard case .retitle(let run) = model.handle(.enter([])) else {
            Issue.record("expected retitle")
            return
        }
        #expect(run.verb == .retitle)
        #expect(run.appToBringForward == nil)
        #expect(run.name == "Ticket")
        #expect(run.input.fragment.title == "Login bug")
        #expect(run.input.fragment.session == session)
        #expect(!model.isTitling)
        #expect(model.mode == .list)
        #expect(try model.store.all().first?.title == "Login bug")
        #expect(model.fragments.first?.heading == "Login bug")
    }

    @Test func escDropsATitleAndAnEmptyOneClearsIt() throws {
        let model = makeFullModel()
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "bug", title: "Old"))
        model.showList()
        _ = model.handle(.command(AppModel.titleChord))
        #expect(model.titleDraft == "Old")
        model.titleDraft = "New"
        #expect(model.handle(.escape) == .handled)
        #expect(model.mode == .list)
        #expect(try model.store.all().first?.title == "Old")
        _ = model.handle(.command(AppModel.titleChord))
        #expect(model.handle(.enter([])) == .handled, "an unchanged title tells no one")
        _ = model.handle(.command(AppModel.titleChord))
        model.titleDraft = " "
        #expect(model.handle(.enter([])) == .handled)
        #expect(try model.store.all().first?.title == nil)
    }

    @Test func typingFiltersTheListByTitleAndText() throws {
        let model = makeModel()
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "buy stamps"))
        try model.store.save(Fragment(id: "20260101-000002-0000", text: "why does it flicker?", title: "List bug"))
        try model.store.save(Fragment(id: "20260101-000003-0000", text: "the list of venues"))
        model.showList()
        #expect(model.fragments.map(\.heading) == ["the list of venues", "List bug", "buy stamps"])
        #expect(model.handle(.char("l", [])) == .ignored, "the field gets it")
        model.setListFilter("LIST")
        #expect(model.shown.map(\.id) == ["20260101-000003-0000", "20260101-000002-0000"])
        #expect(model.handle(.down) == .handled)
        #expect(model.handle(.down) == .handled)
        #expect(model.selection == 1)
        #expect(model.handle(.escape) == .handled, "the first esc clears the filter; a second closes")
        #expect(model.listFilter.isEmpty)
        #expect(model.fragments[model.selection].title == "List bug")
        #expect(model.handle(.escape) == .close)

        model.showList()
        model.setListFilter("nothing like it")
        #expect(model.shown.isEmpty)
        #expect(model.handle(.enter([])) == .handled)
        #expect(model.mode == .list)
        model.setListFilter("stamps")
        #expect(model.handle(.command(AppModel.jumpChords[1])) == .handled, "⌘2 opens nothing with only one match")
        #expect(model.mode == .list)
        #expect(model.handle(.enter([])) == .handled)
        #expect(model.mode == .detail("20260101-000001-0000"))
        #expect(model.handle(.escape) == .handled)
        #expect(model.listFilter.isEmpty)
        #expect(model.selection == 2)

        model.setListFilter("venues")
        model.showList()
        #expect(model.listFilter.isEmpty, "the panel opening again clears the filter")
        #expect(model.selection == 0)
    }

    @Test func tTitlesTheSelectedRowWhenTheFilterFieldWritesBackItsText() throws {
        let model = makeModel()
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "buy stamps"))
        try model.store.save(Fragment(id: "20260101-000002-0000", text: "the list of venues"))
        model.showList()
        #expect(model.handle(.down) == .handled)
        #expect(model.handle(.command(AppModel.titleChord)) == .handled)
        model.setListFilter("")
        #expect(model.selection == 1)
        model.titleDraft = "Errand"
        #expect(model.handle(.enter([])) == .handled)
        let titles = Dictionary(uniqueKeysWithValues: try model.store.all().map { ($0.id, $0.title) })
        #expect(titles == ["20260101-000001-0000": "Errand", "20260101-000002-0000": nil])
    }

    @Test func commandDTrashesAndTellsTheLaunchActionToEnd() throws {
        let model = makeFullModel()
        let session = Session(id: "ENG-42")
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "note"))
        try model.store.save(Fragment(id: "20260101-000002-0000", text: "orphan", action: "gone", session: session))
        try model.store.save(Fragment(id: "20260101-000003-0000", text: "bug", action: "ticket", session: session))
        model.showList()
        #expect(model.fragments.map(\.text) == ["bug", "orphan", "note"])
        guard case .end(let run) = model.handle(.command(AppModel.trashChord)) else {
            Issue.record("expected end")
            return
        }
        #expect(run.verb == .end)
        #expect(run.appToBringForward == nil)
        #expect(run.name == "Ticket")
        #expect(run.program == URL(filePath: "/cache/yours/ticket/action"))
        #expect(run.input.fragment.session == session)
        #expect(!run.returnsSession)
        #expect(model.mode == .list)
        #expect(model.fragments.map(\.text) == ["orphan", "note"])
        #expect(model.handle(.command(AppModel.trashChord)) == .handled)
        #expect(model.handle(.command(AppModel.trashChord)) == .handled)
        #expect(try model.store.all().isEmpty)
    }

    @Test func aFragmentThatWontTrashKeepsItsSession() throws {
        let model = makeFullModel()
        try model.store.save(
            Fragment(id: "20260101-000001-0000", text: "bug", action: "ticket", session: Session(id: "ENG-42")))
        model.showList()
        try FileManager.default.removeItem(at: model.store.directory)
        #expect(model.handle(.command(AppModel.trashChord)) == .handled, "no end: the session keeps running")
    }

    @Test func titleAndTrashActOnTheFilteredList() throws {
        let model = makeModel()
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "buy stamps"))
        try model.store.save(Fragment(id: "20260101-000002-0000", text: "the list of venues"))
        model.showList()
        model.setListFilter("stamps")
        _ = model.handle(.command(AppModel.titleChord))
        model.titleDraft = "Errand"
        #expect(model.handle(.enter([])) == .handled)
        #expect(model.fragments.first { $0.id == "20260101-000001-0000" }?.title == "Errand")
        model.setListFilter("nothing like it")
        #expect(model.handle(.command(AppModel.trashChord)) == .handled)
        #expect(model.fragments.count == 2)
    }

    @Test func aNewTitleThatNoLongerMatchesTheFilterKeepsTheSelectionInTheList() throws {
        let model = makeModel()
        try model.store.save(Fragment(id: "20260101-000001-0000", text: "stamps", title: "Errand A"))
        try model.store.save(Fragment(id: "20260101-000002-0000", text: "venues", title: "Errand B"))
        model.showList()
        model.setListFilter("errand")
        #expect(model.handle(.down) == .handled)
        #expect(model.selection == 1)
        _ = model.handle(.command(AppModel.titleChord))
        model.titleDraft = "Post office"
        #expect(model.handle(.enter([])) == .handled)
        #expect(model.shown.map(\.id) == ["20260101-000002-0000"])
        #expect(model.shown.indices.contains(model.selection))
    }

    @Test func aLaunchWhoseActionIsGoneOpensAsANote() throws {
        let model = makeFullModel()
        try model.store.save(
            Fragment(id: "20260101-000001-0000", text: "bug", action: "gone", session: Session(id: "ENG-42")))
        model.showList()
        #expect(model.handle(.enter([])) == .handled)
        #expect(model.mode == .detail("20260101-000001-0000"))
    }

    @Test func commandKListsTheKickoffsThatAreOnAndSendsTheSelectedOne() throws {
        let model = makeFullModel()
        model.draft = "buy stamps"
        #expect(model.handle(.command(AppModel.kickoffsChord)) == .handled)
        #expect(model.mode == .kickoffs)
        #expect(model.kickoffs.map(\.name) == ["Cowork", "Remind", "Ticket"])
        #expect(model.kickoffs.map(\.icon) == ["arrow.up.forward.app", "bolt", "arrow.uturn.backward.square"])
        #expect(model.handle(.char("r", [])) == .ignored, "typing goes to the filter field")
        _ = model.handle(.down)
        model.setKickoffFilter("REM")
        #expect(model.kickoffs.map(\.name) == ["Remind"])
        #expect(model.kickoffSelection == 0)
        guard case .start(let run) = model.handle(.enter([])) else {
            Issue.record("expected start")
            return
        }
        #expect(run.name == "Remind")
        #expect(try model.store.all().first?.action == "remind")
    }

    @Test func escapeFromKickoffsKeepsTheDraft() {
        let model = makeFullModel()
        model.draft = "not yet"
        _ = model.handle(.command(AppModel.kickoffsChord))
        _ = model.handle(.up)
        #expect(model.kickoffSelection == 0)
        for _ in 0..<9 { _ = model.handle(.down) }
        #expect(model.kickoffSelection == 2)
        #expect(model.handle(.escape) == .handled)
        #expect(model.mode == .capture)
        #expect(model.draft == "not yet")
    }

    @Test func commandCommaInTheListOpensActions() {
        let model = makeFullModel()
        model.showList()
        #expect(model.handle(.command(AppModel.actionsChord)) == .handled)
        #expect(model.mode == .actions)
        #expect(model.selectedAction?.id == "cowork")
        _ = model.handle(.char("j", []))
        _ = model.handle(.char("j", []))
        #expect(model.selectedAction?.id == "remind")
        #expect(model.handle(.char(" ", [])) == .choose("remind", .on(false)))
        _ = model.handle(.char("j", []))
        #expect(model.handle(.char(" ", [])) == .choose("standup", .on(true)))
        #expect(model.handle(.char("o", [])) == .revealActions)
        #expect(model.handle(.escape) == .handled)
        #expect(model.mode == .list)
    }

    @Test func rebindingWaitsForAChordNobodyHas() {
        let model = makeFullModel()
        model.showList()
        _ = model.handle(.command(AppModel.actionsChord))
        _ = model.handle(.down)
        _ = model.handle(.down)
        _ = model.handle(.char("r", []))
        #expect(model.isRecording)
        #expect(model.handle(.char("x", [])) == .handled, "only a ⌘ chord binds")
        #expect(model.handle(.enter([.command, .option])) == .handled)
        #expect(model.recordingProblem == "⌘⌥↩ is Cowork's. Press another.")
        #expect(model.handle(.command(AppModel.kickoffsChord)) == .handled)
        #expect(model.recordingProblem == "⌘K is the kickoff list's. Press another.")
        #expect(
            model.handle(.command(KeyCombo(modifiers: [.command, .shift], key: "r")))
                == .choose("remind", .chord("cmd+shift+r")))
        #expect(!model.isRecording)
        _ = model.handle(.char("r", []))
        #expect(model.handle(.escape) == .handled)
        #expect(!model.isRecording)
        #expect(model.mode == .actions)
    }

    @Test func settingsEditTextFlipSwitchesAndStepThroughMenus() {
        let model = makeFullModel()
        model.showList()
        _ = model.handle(.command(AppModel.actionsChord))
        _ = model.handle(.down)
        _ = model.handle(.down)
        _ = model.handle(.enter([]))
        #expect(model.mode == .actionSettings("remind"))
        _ = model.handle(.enter([]))
        #expect(model.isEditingSetting)
        #expect(model.settingDraft == "Errands")
        #expect(model.handle(.char("G", [])) == .ignored, "typing goes to the field")
        model.settingDraft = "Groceries"
        #expect(model.handle(.enter([])) == .choose("remind", .setting(key: "list", value: "Groceries")))
        _ = model.handle(.enter([]))
        model.settingDraft = "Inbox"
        #expect(
            model.handle(.enter([])) == .choose("remind", .setting(key: "list", value: nil)),
            "the default is stored as unset")
        _ = model.handle(.enter([]))
        #expect(model.handle(.escape) == .handled)
        #expect(!model.isEditingSetting)
        _ = model.handle(.char("j", []))
        #expect(model.handle(.enter([])) == .choose("remind", .setting(key: "notify", value: "true")))
        _ = model.handle(.down)
        #expect(model.handle(.enter([])) == .choose("remind", .setting(key: "effort", value: "low")))
        _ = model.handle(.escape)
        #expect(model.mode == .actions)
    }

    @Test func settingsGoBackToTheActionsWhenTheirActionStopsCompiling() {
        let model = makeFullModel()
        model.showList()
        _ = model.handle(.command(AppModel.actionsChord))
        _ = model.handle(.down)
        _ = model.handle(.down)
        _ = model.handle(.enter([]))
        #expect(model.mode == .actionSettings("remind"))
        model.actions = model.actions.map { action in
            var action = action
            if action.id == "remind" { action.manifest = nil }
            return action
        }
        #expect(model.handle(.down) == .handled)
        #expect(model.mode == .actions)
    }

    @Test func aBrokenActionCantBeTurnedOnAndSaysWhy() {
        let model = makeFullModel()
        model.showList()
        _ = model.handle(.command(AppModel.actionsChord))
        _ = model.handle(.down)
        #expect(model.selectedAction?.didNotCompile == true)
        #expect(model.handle(.char(" ", [])) == .handled)
        _ = model.handle(.char("r", []))
        #expect(!model.isRecording)
        _ = model.handle(.enter([]))
        #expect(model.mode == .actionProblem("post"))
        #expect(model.handle(.char("o", [])) == .revealActions)
        _ = model.handle(.escape)
        #expect(model.mode == .actions)
    }

    @Test func newFromListStartsCapture() {
        let model = makeModel()
        model.showList()
        #expect(model.handle(.command(AppModel.newChord)) == .startDictation)
        #expect(model.mode == .capture)
    }
}
