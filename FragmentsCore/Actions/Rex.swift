import Foundation
import FragmentsAction

@main
struct Rex: LaunchAction, WatchesState {
    static let name = "Rex"
    static let chord: Chord = "cmd+shift+return"
    static let icon = "terminal"
    static let appBundleID = "com.superlogical.rex"

    @Setting("Project folder", kind: .folder) var folder = "~"
    @Setting("Model", placeholder: "default") var model: String?
    @Setting("Effort", choices: ["low", "medium", "high", "xhigh", "max"]) var effort: String?
    @Setting("Permission mode", placeholder: "default") var permissionMode: String?

    var environment = ProcessInfo.processInfo.environment

    func start(_ fragment: Fragment) throws -> Session {
        let conversation = UUID().uuidString.lowercased()
        let id = try open(fragment, in: folder, running: claude(fragment, sessionID: conversation))
        _ = show(id)
        return Session(id: id, folder: folder, resume: conversation)
    }

    func attach(_ fragment: Fragment, to session: Session) throws -> Session {
        let found = try running(fragment, in: session)
        let id =
            try found
            ?? open(fragment, in: session.folder ?? folder, running: ["claude", "--resume", session.conversation])
        if let problem = show(id), found != nil {
            throw Problem("The session is running in Rex, but Rex couldn't show it.\n" + problem)
        }
        return Session(id: id, folder: session.folder, resume: session.conversation)
    }

    func retitle(_ fragment: Fragment, in session: Session) throws {
        guard let id = try running(fragment, in: session) else { return }
        try name(id, after: fragment)
    }

    func end(_ fragment: Fragment, in session: Session) throws {
        guard let id = try running(fragment, in: session) else { return }
        let killed = try Rex.run(kill(sessionID: id))
        guard killed.status == 0 else { throw Problem("Rex couldn't close the session.\n" + killed.output) }
    }

    func titles(of fragments: [Fragment]) throws -> [Fragment.ID: String?] {
        let listed = try Rex.run(rex(["session", "ls", "--json"]))
        guard listed.status == 0 else { return [:] }
        let labels = Rex.labels(in: listed.output)
        var titles: [Fragment.ID: String?] = [:]
        for fragment in fragments {
            guard let id = fragment.session?.rexID, let label = labels[id] else { continue }
            titles[fragment.id] = label == Rex.untitledLabel(for: fragment) ? nil : label
        }
        return titles
    }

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

    func claude(_ fragment: Fragment, sessionID: String) -> [String] {
        var claude = ["claude", "--session-id", sessionID]
        if let model { claude += ["--model", model] }
        if let effort { claude += ["--effort", effort] }
        if let permissionMode { claude += ["--permission-mode", permissionMode] }
        return claude + ["--", fragment.text]
    }

    private func open(_ fragment: Fragment, in folder: String, running command: [String]) throws -> String {
        let script = Rex.script(folder: folder, command: command, path: environment["PATH"])
        let created = try Rex.run(new(label: Rex.untitledLabel(for: fragment), folder: folder, script: script))
        guard created.status == 0 else { throw Problem("Rex couldn't start the session.\n" + created.output) }
        guard let id = Rex.sessionID(in: created.output) else {
            throw Problem("Rex didn't say which session it started.\n" + created.output)
        }
        if fragment.title != nil { try? name(id, after: fragment) }
        return id
    }

    private func running(_ fragment: Fragment, in session: Session) throws -> String? {
        for target in [session.rexID, fragment.title, Rex.untitledLabel(for: fragment)].compactMap({ $0 }) {
            let found = try Rex.run(rex(["session", "inspect", "--json", "--", target]))
            if found.status == 0, let id = Rex.sessionID(in: found.output) { return id }
        }
        return nil
    }

    private func name(_ id: String, after fragment: Fragment) throws {
        let renamed = try Rex.run(rename(sessionID: id, label: Rex.label(for: fragment)))
        guard renamed.status == 0 else { throw Problem("Rex couldn't rename the session.\n" + renamed.output) }
    }

    private func show(_ id: String) -> String? {
        let clients = try? Rex.run(rex(["client", "list", "--json"]))
        let client = clients.flatMap { Rex.appClientID(in: $0.output) }
        guard let selected = try? Rex.run(select(sessionID: id, client: client)) else { return "rex didn't run." }
        return selected.status == 0 ? nil : selected.output
    }
}

extension Session {
    fileprivate var rexID: String? { resume == nil ? nil : id }
    fileprivate var conversation: String { resume ?? id }
}

extension Rex {
    struct Problem: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    static func label(for fragment: Fragment) -> String {
        fragment.title ?? untitledLabel(for: fragment)
    }

    static func untitledLabel(for fragment: Fragment) -> String {
        "frag-\(fragment.id)"
    }

    func rex(_ arguments: [String]) -> [String] {
        (environment["FRAGMENTS_REX"].map { ["/bin/sh", $0] } ?? ["rex"]) + arguments
    }

    static func script(folder: String, command: [String], path: String?) -> String {
        """
        \(path.map { #"export PATH="$PATH":"# + $0.quoted } ?? "")
        cd \(folder.quoted) || exit 1
        \(command.map(\.quoted).joined(separator: " "))
        exec "${SHELL:-/bin/zsh}" -l
        """
    }

    func new(label: String, folder: String, script: String) -> [String] {
        rex(["new", label, "--cwd", folder, "--shell", "zsh", "--keep-open", "--json", "--", "/bin/sh", "-c", script])
    }

    func rename(sessionID: String, label: String) -> [String] {
        rex(["session", "rename", "--", sessionID, label])
    }

    func kill(sessionID: String) -> [String] {
        rex(["session", "kill", "--", sessionID])
    }

    func select(sessionID: String, client: String? = nil) -> [String] {
        rex((client.map { ["-C", $0] } ?? []) + ["do", "session.select", "session_id=\(sessionID)"])
    }

    static func sessionID(in output: String) -> String? {
        output.firstMatch(of: #/"session_id"\s*:\s*"([^"]+)"/#).map { String($0.1) }
    }

    static func appClientID(in output: String) -> String? {
        guard let clients = json(in: output)?["clients"] as? [[String: Any]] else { return nil }
        let live = clients.first { client in
            let info = client["info"] as? [String: Any]
            return info?["kind"] as? String == "app" && client["connection_state"] as? String == "connected"
        }
        return live?["client_id"] as? String
    }

    static func firstBlock(in output: String) -> String? {
        let blocks = json(in: output)?["blocks"] as? [[String: Any]] ?? []
        return blocks.compactMap { $0["block_id"] as? String }.min()
    }

    static func state(in output: String) -> Report? {
        let records = json(in: output)?["records"] as? [[String: Any]] ?? []
        return records.first(where: isRoot).flatMap(report)
    }

    struct Change: Equatable {
        var session: String
        var block: String?
        var report: Report?
    }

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

    private static func isRoot(_ record: [String: Any]) -> Bool {
        (record["id"] as? String ?? "").isEmpty
    }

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

    static func labels(in output: String) -> [String: String] {
        let sessions = json(in: output)?["sessions"] as? [[String: Any]] ?? []
        var labels: [String: String] = [:]
        for session in sessions {
            if let id = session["session_id"] as? String, let label = session["label"] as? String { labels[id] = label }
        }
        return labels
    }

    private static func json(in output: String) -> [String: Any]? {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end else {
            return nil
        }
        return try? JSONSerialization.jsonObject(with: Data(output[start...end].utf8)) as? [String: Any]
    }

    final class Lines {
        private let process = Process()
        private let output: FileHandle
        private var buffer = Data()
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

    static func run(_ argv: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/env")
        process.arguments = argv
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: output, as: UTF8.self))
    }
}

extension String {
    fileprivate var quoted: String {
        "'" + replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
