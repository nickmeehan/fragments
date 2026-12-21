import Foundation
import FragmentsAction

/// Starts a coding agent on the thought in a Rex (Superlogical) session, and comes back to it: ↩ in the list shows the
/// session, or resumes the conversation in a new one when the session is gone (reboot, closed). The session's name
/// and the fragment's title follow each other, trashing the fragment closes the session, and the fragment's row says
/// what the agent is doing, or what it's waiting on you for. The agent keeps its own settings (model, effort,
/// permissions): this action only knows how to start it and resume it (`Agent`).
@main
struct Rex: LaunchAction, WatchesState {
    static let name = "Rex"
    static let chord: Chord = "cmd+shift+return"
    static let icon = "terminal"
    static let appBundleID = "com.superlogical.rex"

    @Setting("Project folder", kind: .folder) var folder = "~"
    @Setting("Agent", choices: Agent.allCases.map(\.rawValue)) var agent = Agent.claudeCode.rawValue

    /// The environment the action runs in, Fragments' own. `FRAGMENTS_REX` in it names a shell script to run in place
    /// of `rex`, so tests need neither Rex nor Claude. Tests hand theirs in here: a `setenv` while another test starts
    /// a process can make that start fail.
    var environment = ProcessInfo.processInfo.environment

    /// The session is Rex's, found again by its id whatever it is called. The conversation is the agent's, its id
    /// chosen here, so attach can resume it whatever happened to Rex.
    func start(_ fragment: Fragment) throws -> Session {
        let conversation = UUID().uuidString.lowercased()
        let id = try open(fragment, in: folder, running: chosen.start(fragment.text, conversation: conversation))
        _ = show(id)
        return Session(id: id, folder: folder, resume: conversation)
    }

    /// Hands back the session it showed: the one found, or a new one resuming the conversation, so Fragments keeps
    /// Rex's id for it.
    func attach(_ fragment: Fragment, to session: Session) throws -> Session {
        let found = try running(fragment, in: session)
        let id =
            try found
            ?? open(fragment, in: session.folder ?? folder, running: chosen.resume(session.conversation))
        if let problem = show(id), found != nil {
            throw Problem("The session is running in Rex, but Rex couldn't show it.\n" + problem)
        }
        return Session(id: id, folder: session.folder, resume: session.conversation)
    }

    /// Names the session after the new title. One that isn't running takes the title when attach opens it again.
    func retitle(_ fragment: Fragment, in session: Session) throws {
        guard let id = try running(fragment, in: session) else { return }
        try name(id, after: fragment)
    }

    /// Closes the session ↩ would show, Claude with it. The conversation stays on disk, so a fragment taken back out of
    /// the Trash resumes it in a new session (attach). Killed, not quit: a quit Claude asks whether to keep a worktree
    /// with work in it, and nobody is there to answer. A worktree is left as it was.
    func end(_ fragment: Fragment, in session: Session) throws {
        guard let id = try running(fragment, in: session) else { return }
        let killed = try Rex.run(kill(sessionID: id))
        guard killed.status == 0 else { throw Problem("Rex couldn't close the session.\n" + killed.output) }
    }

    /// What each fragment's session is called in Rex now, with one `rex session ls`; `frag-<id>` reads as no title.
    /// Says nothing when Rex isn't answering, or for a session it doesn't list.
    func titles(of fragments: [Fragment]) throws -> [Fragment.ID: String?] {
        let listed = try Rex.run(rex(["session", "ls", "--json"]))
        guard listed.status == 0 else { return [:] }
        let labels = Rex.labels(in: listed.output)
        var titles: [Fragment.ID: String?] = [:]
        for fragment in fragments {
            guard let id = fragment.session?.rexID, let label = labels[id] else { continue }
            titles[fragment.id] = label == "frag-\(fragment.id)" ? nil : label
        }
        return titles
    }

    /// Where Claude stands in each fragment's session, then each change Rex announces, until Rex's event stream ends.
    /// Claude tells Rex (its program status); Rex tells everyone watching its events. The events start first, so a
    /// change between the look and the watch isn't lost. Only the session's first block counts: Claude's, since the
    /// session was started to run it. A session Rex doesn't know has nothing to report.
    func watch(_ fragments: [Fragment], report: @escaping @Sendable ([Fragment.ID: Report?]) -> Void) throws {
        let events = try Rex.Lines(rex(["events", "--all", "--json"]))
        defer { events.stop() }
        var agents: [String: (fragment: Fragment.ID, block: String)] = [:]
        var now: [Fragment.ID: Report?] = [:]
        for fragment in fragments {
            guard let id = fragment.session?.rexID else { continue }
            let listed = try Rex.run(rex(["block", "ls", "-s", id, "--json"]))
            guard listed.status == 0, let block = Rex.firstBlock(in: listed.output) else { continue }
            agents[id] = (fragment.id, block)
            let status = try Rex.run(rex(["block", "call", "-s", id, "-b", block, "program_status"]))
            if status.status == 0, let state = Rex.state(in: status.output) { now[fragment.id] = state }
        }
        report(now)
        while let line = events.next() {
            guard let change = Rex.change(in: line), let agent = agents[change.session],
                change.block == nil || change.block == agent.block
            else { continue }
            report([agent.fragment: change.report])
        }
        throw Problem("Rex's event stream ended.\n" + events.last)
    }

    /// The agent chosen in Settings; Claude Code when the one stored is no longer offered.
    private var chosen: Agent { Agent(rawValue: agent) ?? .claudeCode }

    /// Starts a session named after the fragment that runs `command` in `folder`; returns Rex's id for it. A title is
    /// set by a rename, because `rex new` would read one that starts with a dash as a flag.
    private func open(_ fragment: Fragment, in folder: String, running command: [String]) throws -> String {
        let script = Rex.script(folder: folder, command: command, path: environment["PATH"])
        let created = try Rex.run(new(label: "frag-\(fragment.id)", folder: folder, script: script))
        guard created.status == 0 else { throw Problem("Rex couldn't start the session.\n" + created.output) }
        guard let id = Rex.sessionID(in: created.output) else {
            throw Problem("Rex didn't say which session it started.\n" + created.output)
        }
        if fragment.title != nil { try? name(id, after: fragment) }  // a session under its old name still works
        return id
    }

    /// Rex's id for the session the conversation runs in: by the id Fragments kept, else by the fragment's name (a
    /// session saved before Fragments kept Rex's id). Nil when none is running.
    private func running(_ fragment: Fragment, in session: Session) throws -> String? {
        for target in [session.rexID, fragment.title, "frag-\(fragment.id)"].compactMap({ $0 }) {
            let found = try Rex.run(rex(["session", "inspect", "--json", "--", target]))
            if found.status == 0, let id = Rex.sessionID(in: found.output) { return id }
        }
        return nil
    }

    private func name(_ id: String, after fragment: Fragment) throws {
        let renamed = try Rex.run(rename(sessionID: id, label: Rex.label(for: fragment)))
        guard renamed.status == 0 else { throw Problem("Rex couldn't rename the session.\n" + renamed.output) }
    }

    /// Shows the session in the Rex app; nil when it did, else Rex's reason (no app connected, Remote Control off).
    private func show(_ id: String) -> String? {
        let clients = try? Rex.run(rex(["client", "list", "--json"]))
        let client = clients.flatMap { Rex.appClientID(in: $0.output) }
        guard let selected = try? Rex.run(select(sessionID: id, client: client)) else { return "rex didn't run." }
        return selected.status == 0 ? nil : selected.output
    }
}

extension Rex {
    /// The agents the action can start, by the name Settings offers. Their two command lines are all the action knows
    /// about them: anything else (model, effort, permissions) is the agent's own setting. Another agent is a case here.
    enum Agent: String, CaseIterable {
        case claudeCode = "Claude Code"

        /// Starts the agent on the thought, in a conversation with id `conversation`. The thought goes after `--`, so
        /// one that starts with a dash is a prompt, not an option.
        func start(_ thought: String, conversation: String) -> [String] {
            switch self {
            case .claudeCode: ["claude", "--session-id", conversation, "--", thought]
            }
        }

        /// Takes up the conversation again in a new session.
        func resume(_ conversation: String) -> [String] {
            switch self {
            case .claudeCode: ["claude", "--resume", conversation]
            }
        }
    }
}

extension Session {
    /// Rex's id for the session; nil in one saved before `resume:`, whose id is Claude's.
    fileprivate var rexID: String? { resume == nil ? nil : id }
    /// Claude's conversation: `resume`, or the id itself in a session saved before `resume:`.
    fileprivate var conversation: String { resume ?? id }
}

// MARK: The commands Rex runs, apart from the action so the tests can read them
// Verified against Rex Beta 0.1.0 (1853) on 2026-11-09, the client listing against (1925) on 2026-11-10, the
// inline script against (1925) on 2026-11-11, and the kill against (2042) on 2026-11-19. The block listing, program
// status and event stream that `watch` reads haven't been run against Rex by `bin/check-rex` yet.

extension Rex {
    struct Problem: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    /// What the Rex session is called: the fragment's title, else `frag-<id>`. A name changed in Rex comes back as the
    /// title when the list next opens (`titles`).
    static func label(for fragment: Fragment) -> String {
        fragment.title ?? "frag-\(fragment.id)"
    }

    /// `rex` and its arguments, or the script `FRAGMENTS_REX` names (`environment`) and the same arguments. Run through
    /// `sh`, because macOS won't execute a file the sandboxed UI test runner wrote.
    func rex(_ arguments: [String]) -> [String] {
        (environment["FRAGMENTS_REX"].map { ["/bin/sh", $0] } ?? ["rex"]) + arguments
    }

    /// Runs `command` in `folder`, then drops into a login shell so the window survives. Rex's own PATH comes first,
    /// as in any terminal it opens (nvm, asdf…); the one this action got from Fragments follows, so whatever found
    /// `rex` here also finds `claude` there.
    static func script(folder: String, command: [String], path: String?) -> String {
        """
        \(path.map { #"export PATH="$PATH":"# + $0.quoted } ?? "")
        cd \(folder.quoted) || exit 1
        \(command.map(\.quoted).joined(separator: " "))
        exec "${SHELL:-/bin/zsh}" -l
        """
    }

    /// Starts a session that runs the script through zsh's login environment, and prints the session as JSON. The
    /// script goes inline: Rex passes arguments through unchanged, so there's no file to write or clean up.
    func new(label: String, folder: String, script: String) -> [String] {
        rex(["new", label, "--cwd", folder, "--shell", "zsh", "--keep-open", "--json", "--", "/bin/sh", "-c", script])
    }

    /// Renames a session by Rex's id. `--`, so a label that starts with a dash isn't read as a flag.
    func rename(sessionID: String, label: String) -> [String] {
        rex(["session", "rename", "--", sessionID, label])
    }

    /// Closes a session by Rex's id, ending what runs in it.
    func kill(sessionID: String) -> [String] {
        rex(["session", "kill", "--", sessionID])
    }

    /// Shows the session in the Rex app; `rex focus` only moves focus inside a session. Names the app client when
    /// known, so a stale client left by an update never makes Rex's default target ambiguous. Needs Remote Control
    /// on in Rex's settings; Rex says so when it is off.
    func select(sessionID: String, client: String? = nil) -> [String] {
        rex((client.map { ["-C", $0] } ?? []) + ["do", "session.select", "session_id=\(sessionID)"])
    }

    /// The `session_id` in `rex new --json` or `rex session inspect --json` output. A regex, not a JSON parse, so
    /// noise around it can't hide it.
    static func sessionID(in output: String) -> String? {
        output.firstMatch(of: #/"session_id"\s*:\s*"([^"]+)"/#).map { String($0.1) }
    }

    /// The `client_id` of the live Rex app in `rex client list --json` output; nil when none is connected. A real
    /// parse, because kind and state are sibling keys a regex can't tie to one client.
    static func appClientID(in output: String) -> String? {
        guard let clients = json(in: output)?["clients"] as? [[String: Any]] else { return nil }
        let live = clients.first { client in
            let info = client["info"] as? [String: Any]
            return info?["kind"] as? String == "app" && client["connection_state"] as? String == "connected"
        }
        return live?["client_id"] as? String
    }

    /// The session's first block, from `rex block ls --json` output: the one it was started with.
    static func firstBlock(in output: String) -> String? {
        let blocks = json(in: output)?["blocks"] as? [[String: Any]] ?? []
        return blocks.compactMap { $0["block_id"] as? String }.min()
    }

    /// Where the block's program stands, from `rex block call … program_status` output: its root record, the one with
    /// no `id`. Its children (a sub-agent, a background shell) are the program's own business.
    static func state(in output: String) -> Report? {
        let records = json(in: output)?["records"] as? [[String: Any]] ?? []
        return records.first(where: isRoot).flatMap(report)
    }

    /// One line of `rex events --all --json` that changes where a session's program stands: its session, the block
    /// (nil when the whole session went), and the report, nil when there's no longer one.
    struct Change: Equatable {
        var session: String
        var block: String?
        var report: Report?
    }

    /// The change in one event line; nil for the rest (clients joining, windows, other blocks' output…). A block's
    /// status comes wrapped twice: in `session_event`, then `block_event`.
    static func change(in line: String) -> Change? {
        guard let outer = json(in: line), let payload = outer["payload"] as? [String: Any],
            let session = payload["session_id"] as? String
        else { return nil }
        switch outer["type"] as? String {
        case "session_destroyed":
            return Change(session: session, block: nil, report: nil)
        case "session_event":
            guard let event = payload["event"] as? [String: Any], let inner = event["payload"] as? [String: Any],
                let block = inner["block_id"] as? String
            else { return nil }
            if event["type"] as? String == "block_closed" { return Change(session: session, block: block, report: nil) }
            guard event["type"] as? String == "block_event", let status = inner["payload"] as? [String: Any] else {
                return nil
            }
            switch inner["name"] as? String {
            case "program_status_changed":
                guard isRoot(status), let record = status["record"] as? [String: Any] else { return nil }
                return Change(session: session, block: block, report: report(record))
            case "program_status_removed":
                guard (status["ids"] as? [String])?.contains("") == true else { return nil }
                return Change(session: session, block: block, report: nil)
            default:
                return nil
            }
        default:
            return nil
        }
    }

    /// The program's own record, not one of its children's: no `id`, or an empty one.
    private static func isRoot(_ record: [String: Any]) -> Bool {
        (record["id"] as? String ?? "").isEmpty
    }

    /// A program status record as the row shows it: blocked and error need you, with Claude's words when it sent some.
    /// Nil for a state Rex may add later.
    static func report(_ record: [String: Any]) -> Report? {
        let message = (record["msg"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        switch record["state"] as? String {
        case "working": return Report(.working, because: message)
        case "done": return Report(.done, because: message)
        case "idle": return Report(.idle, because: message)
        case "error": return Report(.needsYou, because: "failed" + (message.map { ": " + $0 } ?? ""))
        case "blocked":
            let asking: String? =
                switch record["kind"] as? String {
                case "permission": "asking permission"
                case "question": "asking a question"
                case "auth": "needs a login"
                default: nil
                }
            return Report(.needsYou, because: message ?? asking)
        default: return nil
        }
    }

    /// Every session's name by its id, from `rex session ls --json` output.
    static func labels(in output: String) -> [String: String] {
        let sessions = json(in: output)?["sessions"] as? [[String: Any]] ?? []
        var labels: [String: String] = [:]
        for session in sessions {
            if let id = session["session_id"] as? String, let label = session["label"] as? String { labels[id] = label }
        }
        return labels
    }

    /// The JSON object in a command's output, ignoring anything printed around it.
    private static func json(in output: String) -> [String: Any]? {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end else {
            return nil
        }
        return try? JSONSerialization.jsonObject(with: Data(output[start...end].utf8)) as? [String: Any]
    }

    /// A program found on the PATH that runs until it's stopped, read a line at a time as it prints them, stdout and
    /// stderr together.
    final class Lines {
        private let process = Process()
        private let output: FileHandle
        private var buffer = Data()
        /// The last line read, for saying why it stopped.
        private(set) var last = ""

        init(_ argv: [String]) throws {
            process.executableURL = URL(filePath: "/usr/bin/env")
            process.arguments = argv
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            output = pipe.fileHandleForReading
            try process.run()
        }

        /// The next line; nil once the program has ended and every line is read.
        func next() -> String? {
            while true {
                if let newline = buffer.firstIndex(of: 0x0A) {
                    let line = String(decoding: buffer[..<newline], as: UTF8.self)
                    buffer = Data(buffer[buffer.index(after: newline)...])
                    last = line
                    return line
                }
                let chunk = output.availableData
                guard !chunk.isEmpty else {
                    guard !buffer.isEmpty else { return nil }
                    defer { buffer = Data() }
                    last = String(decoding: buffer, as: UTF8.self)
                    return last
                }
                buffer += chunk
            }
        }

        func stop() {
            if process.isRunning { process.terminate() }
        }
    }

    /// Runs a program found on the PATH, with stdout and stderr together.
    static func run(_ argv: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = argv
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()  // before waiting, so a full pipe can't stall it
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
}

extension String {
    /// Single-quoted for POSIX sh.
    fileprivate var quoted: String {
        "'" + replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
