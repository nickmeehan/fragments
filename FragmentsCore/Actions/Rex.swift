import Foundation
import FragmentsAction

@main
struct Rex: LaunchAction {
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
