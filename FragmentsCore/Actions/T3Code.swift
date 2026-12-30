import Foundation
import FragmentsAction

@main
struct T3Code: LaunchAction, ReportsState {
    static let name = "T3 Code"
    static let chord: Chord = "cmd+control+return"
    static let icon = "chevron.left.forwardslash.chevron.right"
    static let appBundleID = "com.t3tools.t3code"

    @Setting("Project folder", placeholder: "choose one", kind: .folder) var folder: String?
    @Setting("Model", placeholder: "T3 Code's default") var model: String?

    var environment = ProcessInfo.processInfo.environment

    func start(_ fragment: Fragment) throws -> Session {
        guard let folder else {
            throw Problem("Choose a project folder first: ⌘, in the fragments list, then T3 Code.")
        }
        return try start(fragment, in: folder)
    }

    func attach(_ fragment: Fragment, to session: Session) throws -> Session {
        let shown = try run(["show", "--json", "--messages", "0", "--", session.threadID])
        if shown.status != 0, shown.errors.contains("is no longer available"), let folder = session.folder ?? folder {
            let restarted = try start(fragment, in: folder)
            try open(restarted.id)
            return restarted
        }
        try open(session.id)
        return session
    }

    func end(_ fragment: Fragment, in session: Session) throws {
        let settled = try run(["settle", "--", session.threadID])
        guard settled.status == 0 || settled.errors.contains("is no longer available") else {
            throw Problem(settled.errors)
        }
    }

    func titles(of fragments: [Fragment]) throws -> [Fragment.ID: String?] {
        var titles: [Fragment.ID: String?] = [:]
        for (fragment, thread) in try threads(of: fragments.filter { $0.title == nil }) {
            if let title = thread.title(unlessOpeningOf: fragment.text) { titles[fragment.id] = title }
        }
        return titles
    }

    func states(of fragments: [Fragment]) throws -> [Fragment.ID: Report] {
        var states: [Fragment.ID: Report] = [:]
        for (fragment, thread) in try threads(of: fragments) { states[fragment.id] = thread.report }
        return states
    }
}

extension T3Code {
    struct Problem: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    struct Started: Decodable {
        var threadId: String
    }

    struct Shown: Decodable {
        struct Thread: Decodable {
            var link: String?
        }
        var thread: Thread
    }

    struct Thread: Decodable {
        struct Task: Decodable {
            var kind: String
            var awaited: Bool?
        }

        var threadId: String
        var title: String
        var status: String
        var waitingForInput: Bool?
        var pendingBackgroundTasks: [Task]?

        func title(unlessOpeningOf text: String) -> String? {
            let opening = title.hasSuffix("…") ? String(title.dropLast()) : title
            return text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(opening) ? nil : title
        }

        private var isHeldByBackgroundWork: Bool {
            (pendingBackgroundTasks ?? []).contains {
                $0.awaited == true || !["command", "monitor"].contains($0.kind)
            }
        }

        var report: Report? {
            if waitingForInput == true { return Report(.needsYou, because: "waiting for your answer") }
            switch status {
            case "preparing", "queued", "starting", "running", "waiting": return Report(.working)
            case "completed": return Report(isHeldByBackgroundWork ? .working : .done)
            case "failed": return Report(.needsYou, because: "failed")
            case "idle", "interrupted", "cancelled", "rolled_back": return Report(.idle)
            default: return nil
            }
        }
    }

    static let scheme = "t3code://threads/"

    static func appLink(from hosted: String) -> String? {
        guard let path = hosted.firstRange(of: "/threads/") else { return nil }
        return scheme + hosted[path.upperBound...]
    }

    private func start(_ fragment: Fragment, in folder: String) throws -> Session {
        guard FileManager.default.fileExists(atPath: folder) else { throw Problem("There's no folder at \(folder).") }
        _ = try t3(["project", "add", "--", folder])
        let naming = fragment.title.map { ["--title=\($0)"] } ?? ["--generate-title"]
        let started = try run(
            ["start", "--json"] + naming + modelArguments() + ["--", folder, fragment.text])
        guard started.status == 0 else {
            throw Problem(
                started.errors.contains("has no default model")
                    ? "T3 Code has no default model for \(folder). Set Model in T3 Code's settings here, such as "
                        + "claudeAgent/claude-opus-5-6."
                    : started.errors)
        }
        guard let id = T3Code.decode(Started.self, from: started.output)?.threadId else {
            throw Problem("T3 Code didn't say which thread it started.\n" + started.output)
        }
        let shown = try run(["show", "--json", "--messages", "0", "--", id])
        guard let link = T3Code.decode(Shown.self, from: shown.output)?.thread.link.flatMap(T3Code.appLink) else {
            throw Problem("T3 Code started thread \(id), but didn't say how to open it.\n" + shown.errors)
        }
        return Session(id: link, folder: folder)
    }

    func modelArguments() throws -> [String] {
        guard let model else { return [] }
        guard let slash = model.firstIndex(of: "/") else {
            throw Problem("Model is a provider and a model, such as claudeAgent/claude-opus-5-6, not “\(model)”.")
        }
        return ["--provider=\(model[..<slash])", "--model=\(model[model.index(after: slash)...])"]
    }

    private func threads(of fragments: [Fragment]) throws -> [(Fragment, Thread)] {
        try Dictionary(grouping: fragments) { $0.session?.folder }.flatMap { folder, launched in
            guard let folder else { return [(Fragment, Thread)]() }
            let listed = try run(["list", "--json", "--project=\(folder)"])
            let threads = T3Code.decode([Thread].self, from: listed.output) ?? []
            let byID = Dictionary(threads.map { ($0.threadId, $0) }) { first, _ in first }
            return launched.compactMap { fragment in
                fragment.session.flatMap { byID[$0.threadID] }.map { (fragment, $0) }
            }
        }
    }

    static func decode<T: Decodable>(_ type: T.Type, from output: String) -> T? {
        try? JSONDecoder().decode(T.self, from: Data(output.utf8))
    }

    private func open(_ link: String) throws {
        let opener = environment["FRAGMENTS_OPEN"].map { ["/bin/sh", $0] } ?? ["/usr/bin/open"]
        let opened = try T3Code.run(opener + ["-g", link])
        guard opened.status == 0 else {
            throw Problem("The T3 Code app didn't open the thread. Is it installed?\n" + opened.errors)
        }
    }

    private func run(_ arguments: [String]) throws -> (status: Int32, output: String, errors: String) {
        let ran = try t3(["thread"] + arguments)
        let commandNotFound: Int32 = 127
        guard ran.status != commandNotFound else {
            throw Problem("There's no t3 command. Open T3 Code once: it installs it.")
        }
        return ran
    }

    private func t3(_ arguments: [String]) throws -> (status: Int32, output: String, errors: String) {
        try T3Code.run((environment["FRAGMENTS_T3"].map { ["/bin/sh", $0] } ?? ["/usr/bin/env", "t3"]) + arguments)
    }

    private static func run(_ argv: [String]) throws -> (status: Int32, output: String, errors: String) {
        let process = Process()
        process.executableURL = URL(filePath: argv[0])
        process.arguments = Array(argv.dropFirst())
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let printed = output.fileHandleForReading.readDataToEndOfFile()
        let complained = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (
            process.terminationStatus, String(decoding: printed, as: UTF8.self),
            String(decoding: complained, as: UTF8.self)
        )
    }
}

extension Session {
    fileprivate var threadID: String {
        let last = id.split(separator: "/").last.map(String.init) ?? id
        return last.removingPercentEncoding ?? last
    }
}
