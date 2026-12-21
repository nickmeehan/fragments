import XCTest

/// End-to-end flows against the real app: launch → type → chord → files and sessions appear.
/// Runs with a temp fragments folder, dictation off and action choices in memory, so no user data, preference or
/// Wispr Flow is touched.
final class CaptureFlowTests: XCTestCase {
    private var folder: URL!

    override func setUp() {
        continueAfterFailure = false
        folder = FileManager.default.temporaryDirectory.appending(path: "fragments-ui-\(UUID())")
    }

    private func launch(arguments: [String] = ["--capture"], defaults: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["FRAGMENTS_DIR"] = folder.path
        app.launchEnvironment["FRAGMENTS_NO_DICTATION"] = "1"
        app.launchEnvironment["FRAGMENTS_CHOICES_IN_MEMORY"] = "1"
        // Rex runs the stand-in `addFakeRex` writes, never the real one: no test starts a real session or Claude.
        app.launchEnvironment["FRAGMENTS_REX"] = folder.appending(path: "rex").path
        app.launchEnvironment["FRAGMENTS_OPEN"] = folder.appending(path: "open").path
        // `-key value` pairs land in UserDefaults' argument domain, overriding Settings for this launch.
        app.launchArguments = arguments + defaults.flatMap { ["-\($0.key)", $0.value] }
        app.launch()
        return app
    }

    /// The list of a new launch, once the app has listed `action`. A launch lists its actions in its first moments,
    /// and until it has, ↩ on a launched fragment opens the note and a new title isn't passed on. Waits in ⌘,.
    private func launchList(listing action: String) -> XCUIApplication {
        let app = launch(arguments: ["--list"])
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Actions"].appears(within: 5))
        XCTAssertTrue(app.staticTexts[action].appears(within: 90), "\(action) should be listed")
        app.typeKey(.escape, modifierFlags: [])
        return app
    }

    private func waitForMarkdown(timeout: TimeInterval = 5) -> [String] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { $0.hasSuffix(".md") }
            if !files.isEmpty { return files }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return []
    }

    /// Saves a PNG of the app's windows when FRAGMENTS_SHOT names a path (pass via TEST_RUNNER_FRAGMENTS_SHOT).
    private func snapshot(_ app: XCUIApplication, _ name: String) {
        guard let base = ProcessInfo.processInfo.environment["FRAGMENTS_SHOT"] else { return }
        try? app.screenshot().pngRepresentation.write(to: URL(filePath: "\(base)-\(name).png"))
    }

    func testKeepWritesMarkdown() throws {
        let app = launch()
        let editor = app.textViews["draft"]
        XCTAssertTrue(editor.appears(within: 5))
        editor.typeText("hello from the ui test")
        snapshot(app, "capture")
        editor.send(.return, modifierFlags: .command)

        let files = waitForMarkdown()
        XCTAssertEqual(files.count, 1, "expected one fragment in \(folder.path)")
        let contents = try String(contentsOf: folder.appending(path: files[0]), encoding: .utf8)
        XCTAssertTrue(contents.contains("hello from the ui test"))
        XCTAssertTrue(contents.contains("action: keep"))
        XCTAssertFalse(editor.exists, "panel should close after keep")
    }

    func testListShowsFragmentsWithJumps() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, text) in ["first thought", "second thought"].enumerated() {
            try "---\nid: 20260101-00000\(index)-0000\naction: keep\n---\n\n\(text)\n"
                .write(to: folder.appending(path: "20260101-00000\(index)-0000.md"), atomically: true, encoding: .utf8)
        }
        let app = launch(arguments: ["--list"])
        XCTAssertTrue(app.staticTexts["second thought"].appears(within: 5))
        XCTAssertTrue(app.staticTexts["first thought"].exists)
        snapshot(app, "list")
        app.typeKey("s", modifierFlags: [])  // a letter no longer opens a row
        XCTAssertFalse(app.textViews["draft"].exists)
        app.typeKey("2", modifierFlags: .command)  // ⌘2 = second row = the older fragment
        let editor = app.textViews["draft"]
        XCTAssertTrue(editor.appears(within: 3))
        XCTAssertEqual(editor.value as? String, "first thought")
        snapshot(app, "detail")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["second thought"].appears(within: 3))
    }

    /// Typing in the list filters it instead of jumping, and ↩ opens what's left.
    func testTypingFiltersTheList() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, text) in ["first thought", "second thought"].enumerated() {
            try "---\nid: 20260101-00000\(index)-0000\naction: keep\n---\n\n\(text)\n"
                .write(to: folder.appending(path: "20260101-00000\(index)-0000.md"), atomically: true, encoding: .utf8)
        }
        let app = launch(arguments: ["--list"])
        XCTAssertTrue(app.staticTexts["second thought"].appears(within: 5))
        XCTAssertTrue(app.textFields["filter"].appears(within: 3))
        app.typeText("fir")
        XCTAssertTrue(app.staticTexts["second thought"].isGone(within: 3))
        XCTAssertTrue(app.staticTexts["first thought"].exists)
        snapshot(app, "list-filter")
        app.typeKey(.return, modifierFlags: [])
        let editor = app.textViews["draft"]
        XCTAssertTrue(editor.appears(within: 3))
        XCTAssertEqual(editor.value as? String, "first thought")
    }

    func testCommandTTitlesTheRowUnderTheCursor() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, text) in ["first thought", "second thought"].enumerated() {
            try "---\nid: 20260101-00000\(index)-0000\naction: keep\n---\n\n\(text)\n"
                .write(to: folder.appending(path: "20260101-00000\(index)-0000.md"), atomically: true, encoding: .utf8)
        }
        let app = launch(arguments: ["--list"])
        XCTAssertTrue(app.staticTexts["second thought"].appears(within: 5))
        XCTAssertTrue(app.textFields["filter"].appears(within: 3))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey("t", modifierFlags: .command)
        XCTAssertTrue(app.textFields["title"].appears(within: 3))
        app.typeText("Errand")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Errand"].appears(within: 3))
        XCTAssertTrue(waitForFile("20260101-000000-0000.md", containing: "title: Errand"), "the second row is titled")
        XCTAssertTrue(app.staticTexts["second thought"].exists, "the first row keeps its text")
        XCTAssertFalse(
            try String(contentsOf: folder.appending(path: "20260101-000001-0000.md"), encoding: .utf8)
                .contains("title:"))
    }

    func testTheCursorStaysOnItsRowAfterACancelledTitleAndAnOpenedNote() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, text) in ["first thought", "second thought", "third thought"].enumerated() {
            try "---\nid: 20260101-00000\(index)-0000\naction: keep\n---\n\n\(text)\n"
                .write(to: folder.appending(path: "20260101-00000\(index)-0000.md"), atomically: true, encoding: .utf8)
        }
        let app = launch(arguments: ["--list"])
        XCTAssertTrue(app.staticTexts["third thought"].appears(within: 5))
        XCTAssertTrue(app.textFields["filter"].appears(within: 3))
        app.typeKey(.downArrow, modifierFlags: [])
        app.typeKey("t", modifierFlags: .command)
        XCTAssertTrue(app.textFields["title"].appears(within: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.textFields["title"].isGone(within: 3))
        app.typeKey(.return, modifierFlags: [])
        let editor = app.textViews["draft"]
        XCTAssertTrue(editor.appears(within: 3))
        XCTAssertEqual(editor.value as? String, "second thought", "a cancelled ⌘T leaves the cursor on its row")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["third thought"].appears(within: 3))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(editor.appears(within: 3))
        XCTAssertEqual(editor.value as? String, "second thought", "coming back from a note leaves the cursor on it")
    }

    /// A stand-in for `rex` that answers like Rex: a new session, a live one for `session inspect`, the file `sessions`
    /// for `session ls`, one connected app, a select that works, agents that don't name their sessions yet, and an
    /// event stream that says Claude in `session:alive` is waiting on a permission. It logs each call the actions make
    /// to `rex.log`, and each call `watch` makes, which runs alongside them, to `rex-watch.log`.
    private func addFakeRex() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let fake = folder.appending(path: "rex")
        let blocked =
            #"{"type":"session_event","payload":{"session_id":"session:alive","event":{"type":"block_event","#
            + #""payload":{"block_id":"block:1","name":"program_status_changed","payload":{"id":"","#
            + #""record":{"state":"blocked","kind":"permission","msg":"approve Bash: ls"}}}}}}"#
        try """
        case "$1" in
        events|block) printf '%s\\n' "$*" >> '\(folder.path)/rex-watch.log' ;;
        *) printf '%s\\n' "$*" >> '\(folder.path)/rex.log' ;;
        esac
        case "$1 $2" in
        "new "*) echo '{"session_id": "session:new"}' ;;
        "session inspect") echo '{"session_id": "session:alive"}' ;;
        "session ls") cat '\(folder.path)/sessions' 2> /dev/null || echo '{"sessions": []}' ;;
        "client list") echo '{"clients": [{"client_id": "c1", "info": {"kind": "app"},
            "connection_state": "connected"}]}' ;;
        "block ls") echo '{"blocks": [{"block_id": "block:1"}]}' ;;
        "block call") echo '{"records": []}' ;;
        "skill status") echo '{"session_naming": false}' ;;
        "events --all") echo '\(blocked)'; sleep 30 ;;
        esac
        """.write(to: fake, atomically: true, encoding: .utf8)
    }

    private func addFakeOpen() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try """
        printf '%s\\n' "$*" >> '\(folder.path)/open.log'
        """.write(to: folder.appending(path: "open"), atomically: true, encoding: .utf8)
    }

    /// Rex is the bundled launch action on ⌘⇧↩. Its folder starts from the old Settings → Claude Code value, which the
    /// launch arguments set; it has Rex set up session naming, the session it starts runs Claude Code and is all that's
    /// kept, ↩ in the list shows it again, its row says what Claude is waiting on, t names it, and a name changed in
    /// Rex comes back as the title.
    func testRexStartsASessionAndComesBackToIt() throws {
        try addFakeRex()
        try addFakeOpen()
        var app = launch(defaults: ["projectFolder": folder.path])
        let editor = app.textViews["draft"]
        XCTAssertTrue(editor.appears(within: 5))
        editor.typeText("say hello")
        editor.typeKey("k", modifierFlags: .command)  // wait in ⌘K until Rex has compiled
        XCTAssertTrue(app.staticTexts["Rex"].appears(within: 90), "Rex should compile and be listed")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(editor.appears(within: 3))
        editor.send(.return, modifierFlags: [.command, .shift])

        let file = try XCTUnwrap(waitForMarkdown().first)
        XCTAssertTrue(waitForFile(file, containing: "folder: \(folder.path)"), "the session should be kept")
        let contents = try String(contentsOf: folder.appending(path: file), encoding: .utf8)
        XCTAssertTrue(contents.contains("action: rex"))
        XCTAssertTrue(contents.contains("session: session:new\n"), "Rex's session in \(contents)")
        XCTAssertFalse(contents.contains("resume: "), "nothing of Claude's in \(contents)")
        let log = try String(contentsOf: folder.appending(path: "rex.log"), encoding: .utf8)
        let named = "skill status --json\nskill setup --session-naming\n"
        XCTAssertTrue(log.hasPrefix(named + "new frag-\(file.dropLast(3)) --cwd \(folder.path) "), log)
        XCTAssertTrue(log.contains("\nclaude -- 'say hello'\n"), log)
        XCTAssertTrue(log.hasSuffix("-C c1 do session.select session_id=session:new\n"), log)

        app = launchList(listing: "Rex")
        XCTAssertTrue(app.staticTexts["say hello"].appears(within: 5))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForFile("rex.log", containing: "session_id=session:alive"), "↩ should show the session")
        XCTAssertTrue(
            waitForFile(file, containing: "session: session:alive\n"), "attach hands back the session it showed")
        XCTAssertTrue(waitForFile("open.log", containing: "-b com.superlogical.rex\n"), "↩ should bring Rex forward")
        XCTAssertEqual(
            try String(contentsOf: folder.appending(path: "open.log"), encoding: .utf8), "-b com.superlogical.rex\n",
            "only ↩ brings Rex forward, not ⌘⇧↩")

        app = launchList(listing: "Rex")
        XCTAssertTrue(app.staticTexts["say hello"].appears(within: 5))
        XCTAssertTrue(
            app.staticTexts["approve Bash: ls"].appears(within: 10), "the row should say what Claude waits on")
        XCTAssertTrue(
            app.descendants(matching: .any).matching(
                NSPredicate(format: "identifier == 'sign' AND label == 'Needs you'")
            )
            .firstMatch.exists, "and mark it as needing you")
        XCTAssertTrue(waitForFile("rex-watch.log", containing: "events --all --json"), "Rex's events are watched")
        app.typeKey("t", modifierFlags: .command)
        XCTAssertTrue(app.textFields["title"].appears(within: 3))
        app.typeText("Greeting")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Greeting"].appears(within: 3), "the list should stay, titled")
        XCTAssertTrue(waitForFile(file, containing: "title: Greeting"), "the title should be saved")
        XCTAssertTrue(
            waitForFile(
                "rex.log",
                containing: "session inspect --json -- session:alive\nsession rename -- session:alive Greeting"
            ),
            "the session should be renamed after the title")

        try #"{"sessions": [{"session_id": "session:alive", "label": "Renamed in Rex"}]}"#
            .write(to: folder.appending(path: "sessions"), atomically: true, encoding: .utf8)
        app = launch(arguments: ["--list"])
        XCTAssertTrue(app.staticTexts["Renamed in Rex"].appears(within: 10), "Rex's name should come back")
        XCTAssertTrue(waitForFile(file, containing: "title: Renamed in Rex"), "and be saved as the title")
    }

    /// Every row ends at one right edge, and a dot is the last thing in its row. Each dot a row shows, whichever
    /// state it stands for, now or later, is a `sign`: each sits at that edge with the row's words to its left.
    func testEveryDotSitsAtTheRightEdgeOfItsRow() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "---\nid: 20260101-000000-0000\naction: keep\n---\n\na plain note\n"
            .write(to: folder.appending(path: "20260101-000000-0000.md"), atomically: true, encoding: .utf8)
        let launches = [
            ("waits on you", #"{"state": "blocked", "kind": "permission", "msg": "approve Bash: ls"}"#),
            ("works quietly", #"{"state": "working"}"#),
            ("works and says so", #"{"state": "working", "msg": "reading the tests"}"#),
        ]
        var statuses = ""
        for (index, (text, record)) in launches.enumerated() {
            let id = "20260101-00000\(index + 1)-0000"
            let session = "session: session:\(index + 1)"
            try "---\nid: \(id)\naction: rex\n\(session)\n---\n\n\(text)\n"
                .write(to: folder.appending(path: "\(id).md"), atomically: true, encoding: .utf8)
            statuses += "session:\(index + 1)) echo '{\"records\": [\(record)]}' ;;\n"
        }
        try """
        case "$1 $2" in
        "block ls") echo '{"blocks": [{"block_id": "block:1"}]}' ;;
        "block call")
          case "$4" in
          \(statuses)  esac ;;
        "session ls") echo '{"sessions": []}' ;;
        "events --all") sleep 30 ;;
        esac
        """.write(to: folder.appending(path: "rex"), atomically: true, encoding: .utf8)

        let app = launchList(listing: "Rex")
        XCTAssertTrue(app.staticTexts["approve Bash: ls"].appears(within: 10), "the launches should report")
        XCTAssertTrue(app.staticTexts["reading the tests"].appears(within: 10))
        let dots = app.descendants(matching: .any).matching(identifier: "sign")
        XCTAssertEqual(dots.count, 3, "a dot for each launch that needs you or works")
        let rows = app.descendants(matching: .any).matching(identifier: "row").allElementsBoundByIndex
        XCTAssertEqual(rows.count, 4)
        let ends = rows.map { $0.descendants(matching: .any).allElementsBoundByIndex.map(\.frame.maxX).max() ?? 0 }
        let edge = try XCTUnwrap(ends.max())
        for (row, end) in zip(rows, ends) {
            XCTAssertEqual(end, edge, accuracy: 1, "every row ends at the right edge: \(row.debugDescription)")
            for dot in row.descendants(matching: .any).matching(identifier: "sign").allElementsBoundByIndex {
                XCTAssertEqual(dot.frame.maxX, edge, accuracy: 1, "\(dot.label) sits at the right edge")
                for other in row.descendants(matching: .any).allElementsBoundByIndex where other.identifier != "sign" {
                    XCTAssertLessThanOrEqual(
                        other.frame.maxX, dot.frame.minX + 1, "\(other.label) comes before \(dot.label) in its row")
                }
            }
        }
    }

    // MARK: Actions

    /// Writes an action into the temp folder's `actions/`, where the app compiles it at launch.
    private func addAction(_ id: String, _ source: String) throws {
        let directory = folder.appending(path: "actions")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try source.write(to: directory.appending(path: "\(id.capitalized).swift"), atomically: true, encoding: .utf8)
        addTeardownBlock {
            let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            try? FileManager.default.removeItem(at: caches.appending(path: "Fragments/actions/yours/\(id)"))
        }
    }

    /// A run action that writes what it was sent, with its one setting in front, to `echo.txt` in the temp folder.
    private func addEcho() throws {
        try addAction(
            "echo",
            """
            import Foundation
            import FragmentsAction

            @main
            struct Echo: RunAction {
                static let name = "Echo"
                static let chord: Chord = "cmd+e"

                @Setting("Prefix", placeholder: "none") var prefix: String?

                func run(_ fragment: Fragment) throws {
                    try ((prefix ?? "") + fragment.text)
                        .write(toFile: "\(folder.path)/echo.txt", atomically: true, encoding: .utf8)
                }
            }
            """)
    }

    private func waitForFile(_ name: String, containing text: String, timeout: TimeInterval = 15) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let contents = try? String(contentsOf: folder.appending(path: name), encoding: .utf8),
                contents.contains(text)
            {
                return true
            }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return false
    }

    /// ⌘K lists the kickoffs that are on; typing filters and ↩ sends through the action's own path.
    func testCommandKSendsWithAKickoff() throws {
        try addEcho()
        let app = launch()
        let editor = app.textViews["draft"]
        XCTAssertTrue(editor.appears(within: 5))
        editor.typeText("sent from kickoffs")
        editor.typeKey("k", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Echo"].appears(within: 90), "Echo should compile and be listed")
        snapshot(app, "kickoffs")
        app.textFields.firstMatch.typeText("ech")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForFile("echo.txt", containing: "sent from kickoffs"))
        let fragment = try XCTUnwrap(waitForMarkdown().first)
        XCTAssertTrue(
            try String(contentsOf: folder.appending(path: fragment), encoding: .utf8).contains("action: echo"))
    }

    /// ⌘, in the list: space turns an action off and on, r refuses a taken chord and takes a free one, and ↩ edits a
    /// setting that then reaches the action. Choices stay in memory for this launch, never in your preferences.
    func testCommandCommaManagesActions() throws {
        try addEcho()
        let app = launch(arguments: ["--list"])
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.staticTexts["Actions"].appears(within: 5))
        XCTAssertTrue(app.staticTexts["Echo"].appears(within: 90), "Echo should compile and be listed")
        app.typeKey("j", modifierFlags: [])  // Echo is yours
        app.typeKey("j", modifierFlags: [])
        app.typeKey("j", modifierFlags: [])
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["off"].appears(within: 3), "space should turn Echo off")
        app.typeKey(" ", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["off"].isGone(within: 3), "space again should turn it back on")

        app.typeKey("r", modifierFlags: [])
        XCTAssertTrue(app.staticTexts["press a ⌘ chord…"].appears(within: 3))
        app.typeKey(.return, modifierFlags: [.command, .option])
        XCTAssertTrue(app.staticTexts["⌘⌥↩ is Cowork's. Press another."].appears(within: 3))
        snapshot(app, "actions-taken")
        app.typeKey("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(app.staticTexts["⌘⇧E"].appears(within: 3), "a free chord should be taken")

        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["Prefix"].appears(within: 3))
        app.typeKey(.return, modifierFlags: [])
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.appears(within: 3))
        field.typeText("pre-")
        snapshot(app, "setting-editing")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.staticTexts["pre-"].appears(within: 3))

        // Both reach the action: back to the list, ⌘N for a new fragment, and the new chord sends it with the prefix.
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey(.escape, modifierFlags: [])
        app.typeKey("n", modifierFlags: .command)
        let editor = app.textViews["draft"]
        XCTAssertTrue(editor.appears(within: 3))
        editor.typeText("echoed")
        editor.send("e", modifierFlags: [.command, .shift])
        XCTAssertTrue(waitForFile("echo.txt", containing: "pre-echoed"))
    }

    /// A launch action's start returns a session the fragment keeps; ↩ on that fragment in the list attaches.
    func testLaunchActionStartsThenAttachesFromTheList() throws {
        try addAction(
            "ticket",
            """
            import Foundation
            import FragmentsAction

            @main
            struct Ticket: LaunchAction {
                static let name = "Ticket"
                static let chord: Chord = "cmd+t"

                func start(_ fragment: Fragment) throws -> Session {
                    Session(id: "T-1")
                }

                func attach(_ fragment: Fragment, to session: Session) throws -> Session {
                    try "attach \\(session.id)"
                        .write(toFile: "\(folder.path)/attached.txt", atomically: true, encoding: .utf8)
                    return Session(id: "T-2")
                }
            }
            """)
        var app = launch()
        let editor = app.textViews["draft"]
        XCTAssertTrue(editor.appears(within: 5))
        editor.typeText("file a ticket")
        editor.typeKey("k", modifierFlags: .command)  // wait in ⌘K until Ticket has compiled
        XCTAssertTrue(app.staticTexts["Ticket"].appears(within: 90), "Ticket should compile and be listed")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(editor.appears(within: 3))
        editor.send("t", modifierFlags: .command)

        let fragment = try XCTUnwrap(waitForMarkdown().first)
        XCTAssertTrue(waitForFile(fragment, containing: "session: T-1"), "the session should be saved in the fragment")
        app = launchList(listing: "Ticket")
        XCTAssertTrue(app.staticTexts["file a ticket"].appears(within: 5))
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(waitForFile("attached.txt", containing: "attach T-1"))
        XCTAssertTrue(waitForFile(fragment, containing: "session: T-2"), "attach's session should replace start's")
    }

    /// The global hotkey is the real entry point: nothing else is frontmost when it fires.
    func testGlobalHotkeyOpensCapture() throws {
        let app = launch(arguments: [])
        XCTAssertFalse(app.textViews["draft"].exists)
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        app.typeKey(" ", modifierFlags: .option)
        XCTAssertTrue(app.textViews["draft"].appears(within: 5))
    }

    /// Its default chord, so a macOS shortcut taking ⌃⌥Space on a fresh Mac shows up here.
    func testQuietHotkeyOpensCapture() throws {
        let app = launch(arguments: [])
        XCTAssertFalse(app.textViews["draft"].exists)
        XCUIApplication(bundleIdentifier: "com.apple.finder").activate()
        app.typeKey(" ", modifierFlags: [.control, .option])
        XCTAssertTrue(app.textViews["draft"].appears(within: 5))
    }
}

extension XCUIElement {
    /// Whether the element is on screen within `timeout`. Looks at once: `waitForExistence` looks for the first time
    /// after a second, and most of what a test waits for is already there.
    fileprivate func appears(within timeout: TimeInterval) -> Bool {
        exists || waitForExistence(timeout: timeout)
    }

    /// Whether the element is off screen within `timeout`, looking at once for the same reason.
    fileprivate func isGone(within timeout: TimeInterval) -> Bool {
        !exists || waitForNonExistence(timeout: timeout)
    }

    /// Types a chord that sends the fragment, which hides the panel. `typeKey` alone comes back five seconds a
    /// modifier after the panel hides. With the modifiers held around it, it comes back at once.
    fileprivate func send(_ key: XCUIKeyboardKey, modifierFlags flags: XCUIElement.KeyModifierFlags) {
        XCUIElement.perform(withKeyModifiers: flags) { typeKey(key, modifierFlags: flags) }
    }

    /// The same for a chord on a letter.
    fileprivate func send(_ key: String, modifierFlags flags: XCUIElement.KeyModifierFlags) {
        XCUIElement.perform(withKeyModifiers: flags) { typeKey(key, modifierFlags: flags) }
    }
}
