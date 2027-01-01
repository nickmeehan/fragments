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
        if try show(session.threadID).saysThreadIsGone, let folder = session.folder ?? folder {
            let restarted = try start(fragment, in: folder)
            try open(restarted.id)
            return restarted
        }
        try open(session.id)
        return session
    }

    func end(_ fragment: Fragment, in session: Session) throws {
        let settled = try thread(["settle", "--", session.threadID])
        guard settled.succeeded || settled.saysThreadIsGone else { throw Problem(settled.errors) }
    }

    func titles(of fragments: [Fragment]) throws -> [Fragment.ID: String?] {
        var titles: [Fragment.ID: String?] = [:]
        for (fragment, thread) in try threads(of: fragments.filter { $0.title == nil })
        where !thread.isUntitled(for: fragment.text) {
            titles[fragment.id] = thread.title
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

    struct Ran {
        var status: Int32
        var output: String
        var errors: String

        var succeeded: Bool { status == 0 }

        var saysThreadIsGone: Bool {
            !succeeded && ["is no longer available", "thread was not found"].contains { errors.contains($0) }
        }
    }

    struct Started: Decodable {
        var threadId: String
    }

    struct Shown: Decodable {
        struct Linked: Decodable {
            var link: String?
        }
        var thread: Linked
    }

    struct Thread: Decodable {
        var threadId: String
        var title: String
        var status: String
        var waitingForInput: Bool?

        func isUntitled(for thought: String) -> Bool {
            let firstLine =
                thought.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline).first
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            return title == firstLine || (title.hasSuffix("…") && firstLine.hasPrefix(title.dropLast()))
        }

        var report: Report? {
            if waitingForInput == true { return Report(.needsYou, because: "waiting for your answer") }
            switch status {
            case "preparing", "queued", "starting", "running", "waiting": return Report(.working)
            case "completed": return Report(.done)
            case "failed": return Report(.needsYou, because: "failed")
            case "interrupted", "cancelled": return Report(.idle, because: status)
            case "idle", "rolled_back": return Report(.idle)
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
        let started = try thread(
            ["start", "--json"] + naming + modelArguments() + ["--", folder, fragment.text])
        guard started.succeeded else {
            throw Problem(
                started.errors.contains("has no default model")
                    ? "T3 Code has no default model for \(folder). Set Model in T3 Code's settings here, such as "
                        + "claudeAgent/claude-opus-5-6."
                    : started.errors)
        }
        guard let id = T3Code.decode(Started.self, from: started.output)?.threadId else {
            throw Problem("T3 Code didn't say which thread it started.\n" + started.output)
        }
        let shown = try show(id)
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
            let listed = try thread(["list", "--json", "--project=\(folder)"])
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
        guard opened.succeeded else {
            throw Problem("The T3 Code app didn't open the thread. Is it installed?\n" + opened.errors)
        }
    }

    private func show(_ id: String) throws -> Ran {
        try thread(["show", "--json", "--messages", "0", "--", id])
    }

    private func thread(_ arguments: [String]) throws -> Ran {
        let ran = try t3(["thread"] + arguments)
        let commandNotFound: Int32 = 127
        guard ran.status != commandNotFound else {
            throw Problem("There's no t3 command. Open T3 Code once: it installs it.")
        }
        return ran
    }

    private func t3(_ arguments: [String]) throws -> Ran {
        try T3Code.run((environment["FRAGMENTS_T3"].map { ["/bin/sh", $0] } ?? ["/usr/bin/env", "t3"]) + arguments)
    }

    private static func run(_ argv: [String]) throws -> Ran {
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
        return Ran(
            status: process.terminationStatus, output: String(decoding: printed, as: UTF8.self),
            errors: String(decoding: complained, as: UTF8.self))
    }
}

extension Session {
    fileprivate var threadID: String {
        let last = id.split(separator: "/").last.map(String.init) ?? id
        return last.removingPercentEncoding ?? last
    }
}
