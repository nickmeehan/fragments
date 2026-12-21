import AppKit
import FragmentsCore
import Observation

@MainActor @Observable
final class ActionHost {
    static let shared = ActionHost()

    private(set) var actions: [ActionInfo] = []
    @ObservationIgnored var onChange: ((_ actions: [ActionInfo]) -> Void)?

    @ObservationIgnored private var found: [FoundAction] = []
    @ObservationIgnored private var foundTools: [FoundAction] = []
    @ObservationIgnored private var compiler: String?
    @ObservationIgnored private var refreshing = false
    var isRefreshing: Bool { refreshing }
    @ObservationIgnored private var refreshAgain = false

    private struct Watcher {
        var run: LaunchedRun
        var process: Process
        var id: Int
        var heard = false
    }

    @ObservationIgnored private var watchers: [URL: Watcher] = [:]
    @ObservationIgnored private var watchersStarted = 0
    var isWatchStarting: Bool { watchers.values.contains { !$0.heard } }

    static var yoursDirectory: URL { Prefs.fragmentsDirectory.appending(path: "actions") }
    static var yoursDictationDirectory: URL { Prefs.fragmentsDirectory.appending(path: "dictation") }

    private func locations(_ name: String, yours: URL) -> ActionFolders {
        let resources = Bundle.main.resourceURL
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return ActionFolders(
            bundled: resources?.appending(path: name.capitalized),
            library: resources?.appending(path: "FragmentsAction"), yours: yours,
            cache: caches.appending(path: "Fragments/\(name)"))
    }

    func refresh() {
        guard !refreshing else {
            refreshAgain = true
            return
        }
        refreshing = true
        let folders = locations("actions", yours: ActionHost.yoursDirectory)
        let toolFolders = locations("dictation", yours: ActionHost.yoursDictationDirectory)
        let known = compiler
        Task.detached(priority: .utility) {
            let compiler = known ?? ActionFolders.compilerVersion()
            let found = folders.scan(compiler: compiler)
            let tools = toolFolders.scan(compiler: compiler)
            await self.publish(found, tools, compiler: compiler)
            if (found + tools).contains(where: { $0.build == .building }) {
                await self.publish(
                    folders.buildStale(found, compiler: compiler), toolFolders.buildStale(tools, compiler: compiler),
                    compiler: compiler)
            }
            await self.finishRefresh()
        }
    }

    func resolve() {
        actions = ActionCatalog.resolve(
            found, tools: foundTools, choices: Prefs.actionChoices, dictation: Prefs.dictationChoices)
        onChange?(actions)
    }

    func startDictation(_ tool: ActionInfo) {
        let input = (try? ActionWire.encoder.encode(DictationInput(settings: tool.settings))) ?? Data()
        Task.detached(priority: .userInitiated) {
            _ = Shell.run([tool.program.path, ActionVerb.start.rawValue], input: input, timeout: 10)
        }
    }

    func start(_ run: ActionRun, started: @escaping @MainActor @Sendable (Session) -> Void) {
        Task.detached(priority: .userInitiated) {
            let input = (try? ActionWire.encoder.encode(run.input)) ?? Data()
            let result = Shell.run([run.program.path, run.verb.rawValue], input: input, timeout: 10)
            guard result.status == 0 else {
                let message =
                    run.verb == .end
                    ? "\(run.name) couldn't stop what it started. The fragment is in the Trash."
                    : "\(run.name) didn't finish. The fragment is kept."
                await ActionHost.fail(message, result.output)
                return
            }
            if run.returnsSession {
                guard let session = ActionBuild.session(in: result.output) else {
                    await ActionHost.fail(
                        "\(run.name) started, but didn't say what, so ↩ in the list can't come back to it.",
                        result.output)
                    return
                }
                await started(session)
            }
            if let app = run.appToBringForward { ActionHost.bringForward(bundleID: app) }
        }
    }

    nonisolated private static func bringForward(bundleID: String) {
        let open = ProcessInfo.processInfo.environment["FRAGMENTS_OPEN"].map { ["/bin/sh", $0] } ?? ["/usr/bin/open"]
        Shell.run(open + ["-b", bundleID])
    }

    func titles(_ run: LaunchedRun, adopt: @escaping @MainActor @Sendable ([String: String?]) -> Void) {
        Task.detached(priority: .utility) {
            let input = (try? ActionWire.encoder.encode(run.input)) ?? Data()
            let result = Shell.run([run.program.path, run.verb.rawValue], input: input, timeout: 10)
            guard result.status == 0, let titles = ActionBuild.titles(in: result.output) else { return }
            await adopt(titles)
        }
    }

    func states(_ run: LaunchedRun, answer: @escaping @MainActor @Sendable ([String: Report?]?) -> Void) {
        Task.detached(priority: .utility) {
            let input = (try? ActionWire.encoder.encode(run.input)) ?? Data()
            let result = Shell.run([run.program.path, run.verb.rawValue], input: input, timeout: 10)
            await answer(result.status == 0 ? ActionBuild.states(in: result.output) : nil)
        }
    }

    func watch(
        _ runs: [LaunchedRun], report: @escaping @MainActor @Sendable ([String: Report?], _ asked: [Fragment]) -> Void,
        ended: @escaping @MainActor @Sendable ([Fragment]) -> Void
    ) {
        let wanted = Dictionary(runs.map { ($0.program, $0) }, uniquingKeysWith: { first, _ in first })
        for (program, watcher) in watchers where wanted[program] != watcher.run {
            watcher.process.terminate()
            watchers[program] = nil
            if wanted[program] == nil { ended(watcher.run.input.fragments) }
        }
        for (program, run) in wanted where watchers[program] == nil {
            watchersStarted += 1
            let id = watchersStarted
            let input = (try? ActionWire.encoder.encode(run.input)) ?? Data()
            let process = Shell.stream(
                [program.path, run.verb.rawValue], input: input,
                line: { line in
                    guard let states = ActionBuild.states(in: line) else { return }
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self.heard(states, from: run, watch: id, report: report) }
                    }
                },
                ended: {
                    DispatchQueue.main.async {
                        MainActor.assumeIsolated { self.watchEnded(run, watch: id, ended: ended) }
                    }
                })
            guard let process else {
                ended(run.input.fragments)
                continue
            }
            watchers[program] = Watcher(run: run, process: process, id: id)
        }
    }

    func stopWatching() {
        for watcher in watchers.values { watcher.process.terminate() }
        watchers = [:]
    }

    private func heard(
        _ states: [String: Report?], from run: LaunchedRun, watch id: Int,
        report: @MainActor ([String: Report?], _ asked: [Fragment]) -> Void
    ) {
        guard var watcher = watchers[run.program], watcher.id == id else { return }
        report(states, watcher.heard ? [] : run.input.fragments)
        watcher.heard = true
        watchers[run.program] = watcher
    }

    private func watchEnded(_ run: LaunchedRun, watch id: Int, ended: @MainActor ([Fragment]) -> Void) {
        guard watchers[run.program]?.id == id else { return }
        watchers[run.program] = nil
        ended(run.input.fragments)
    }

    private static func fail(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    func reveal(_ directory: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSWorkspace.shared.open(directory)
    }

    private func publish(_ found: [FoundAction], _ tools: [FoundAction], compiler: String) {
        self.found = found
        foundTools = tools
        self.compiler = compiler
        resolve()
    }

    private func finishRefresh() {
        refreshing = false
        guard refreshAgain else { return }
        refreshAgain = false
        refresh()
    }
}

struct ActionFolders: Sendable {
    let bundled: URL?
    let library: URL?
    let yours: URL
    let cache: URL

    private struct Source {
        let file: URL
        let origin: FoundAction.Origin
        var id: String { FoundAction.id(ofFile: file.lastPathComponent) }
        var sources: [URL] { [file] }
    }

    private var libraryDirectory: URL { cache.appending(path: "lib") }

    static func compilerVersion() -> String {
        Shell.run(["xcrun", "swiftc", "--version"]).output
    }

    func scan(compiler: String) -> [FoundAction] {
        sources().map { source in
            FoundAction(
                id: source.id, origin: source.origin, program: program(for: source),
                build: current(source, compiler: compiler) ?? .building)
        }
    }

    func buildStale(_ found: [FoundAction], compiler: String) -> [FoundAction] {
        let libraryFailure = buildLibrary(compiler: compiler)
        let byKey = Dictionary(sources().map { ("\($0.origin.rawValue)/\($0.id)", $0) }) { first, _ in first }
        return found.map { action in
            guard action.build == .building, let source = byKey["\(action.origin.rawValue)/\(action.id)"] else {
                return action
            }
            var built = action
            built.build = libraryFailure.map { .failed($0) } ?? build(source, compiler: compiler)
            return built
        }
    }

    private func sources() -> [Source] {
        func list(_ directory: URL?, _ origin: FoundAction.Origin) -> [Source] {
            directory.map { swiftFiles(in: $0).map { Source(file: $0, origin: origin) } } ?? []
        }
        return list(bundled, .bundled) + list(yours, .yours)
    }

    private func entries(of directory: URL) -> [URL] {
        let entries = try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)
        return (entries ?? []).sorted { $0.path < $1.path }
    }

    private func swiftFiles(in directory: URL) -> [URL] {
        entries(of: directory).filter { $0.pathExtension == "swift" }
    }

    private func program(for source: Source) -> URL {
        cache.appending(path: "\(source.origin.rawValue)/\(source.id)/action")
    }

    private func read(_ url: URL) -> String {
        (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    private func stamp(for sources: [URL], compiler: String) -> String {
        ActionBuild.stamp(compiler: compiler, sources: sources.map(read))
    }

    private func librarySources() -> [URL] {
        library.map(swiftFiles(in:)) ?? []
    }

    private func current(_ source: Source, compiler: String) -> FoundAction.Build? {
        let directory = program(for: source).deletingLastPathComponent()
        guard
            read(directory.appending(path: "stamp"))
                == stamp(for: librarySources() + source.sources, compiler: compiler),
            let manifest = ActionBuild.manifest(in: read(directory.appending(path: "manifest.json")))
        else { return nil }
        return .built(manifest)
    }

    private func buildLibrary(compiler: String) -> String? {
        let stampFile = libraryDirectory.appending(path: "stamp")
        let stamp = stamp(for: librarySources(), compiler: compiler)
        guard read(stampFile) != stamp else { return nil }
        try? FileManager.default.createDirectory(at: libraryDirectory, withIntermediateDirectories: true)
        let compiled = Shell.run(ActionBuild.libraryArguments(sources: librarySources(), into: libraryDirectory))
        guard compiled.status == 0 else {
            return "Fragments couldn't compile its action library. Actions need Xcode or the Command Line Tools "
                + "(xcode-select --install).\n" + String(compiled.output.prefix(2000))
        }
        try? stamp.write(to: stampFile, atomically: true, encoding: .utf8)
        return nil
    }

    private func build(_ source: Source, compiler: String) -> FoundAction.Build {
        let program = program(for: source)
        let directory = program.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let compiled = Shell.run(
            ActionBuild.actionArguments(sources: source.sources, library: libraryDirectory, program: program))
        guard compiled.status == 0 else { return .failed(String(compiled.output.prefix(2000))) }
        let answer = Shell.run([program.path, "manifest"])
        guard answer.status == 0, let manifest = ActionBuild.manifest(in: answer.output) else {
            return .failed("It compiled, but didn't answer `action manifest`:\n" + String(answer.output.prefix(2000)))
        }
        if let json = try? ActionWire.encoder.encode(manifest) {
            try? json.write(to: directory.appending(path: "manifest.json"))
        }
        let stamp = stamp(for: librarySources() + source.sources, compiler: compiler)
        try? stamp.write(to: directory.appending(path: "stamp"), atomically: true, encoding: .utf8)
        return .built(manifest)
    }
}
