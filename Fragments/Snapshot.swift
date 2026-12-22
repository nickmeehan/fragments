import AppKit
import FragmentsCore

@MainActor
enum Snapshot {
    static let sampleText =
        "Remind me to send the Q4 invoice to Arbor on Monday. Also look into why the staging deploy got slow."

    static func run(into directory: URL, panel: PanelController) {
        DispatchQueue.global().asyncAfter(deadline: .now() + 300) {
            log("snapshot failed: the tour took more than five minutes", in: directory)
            exit(1)
        }
        Task {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try await Tour(directory: directory, panel: panel).run()
                NSApp.terminate(nil)
            } catch {
                log("snapshot failed: \(error)", in: directory)
                exit(1)
            }
        }
    }

    private nonisolated static func log(_ line: String, in directory: URL) {
        try? Data((line + "\n").utf8).write(to: directory.appending(path: "error.txt"))
    }
}

@MainActor
private final class Tour {
    private static let checkpoint = "settled"

    private let directory: URL
    private let panel: PanelController
    private var model: AppModel { panel.model }
    private var profiles = 0
    private var undrawn = false
    private var lastProfileWasCheckpoint = false
    private let opened = OpenedMenu()
    private var menuProblem: (any Error)?

    private let remind = "remind"
    private let broken = "broken"
    private let murmur = "murmur"

    init(directory: URL, panel: PanelController) {
        self.directory = directory
        self.panel = panel
    }

    func run() async throws {
        guard ProcessInfo.processInfo.environment["FRAGMENTS_DIR"] != nil else {
            throw Problem("no folder to rearrange: point FRAGMENTS_DIR at a copy of fixtures/, as bin/renders does")
        }
        guard NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            throw Problem("a working dot would pulse in the pictures: turn on Reduce Motion, as CI's Macs have it")
        }
        try await actionsSettled()
        for _ in 0..<50 where ActionHost.shared.isWatchStarting { try await Task.sleep(for: .milliseconds(100)) }
        for _ in 0..<50 where Updater.shared.available == nil { try await Task.sleep(for: .milliseconds(100)) }
        guard let update = Updater.shared.available else {
            throw Problem("no update to draw: point FRAGMENTS_RELEASES at a newer release, as bin/renders does")
        }
        try saveProfile("launch")
        try await everyScreen(update)
        try await updateVariants(update)
        try await captureVariants()
        try await listVariants()
        try await actionsVariants()
        try await settingsVariants()
        try await outsideThePanel()
    }

    private func step(_ change: () throws -> Void) async throws {
        if undrawn {
            try await Task.sleep(for: .milliseconds(200))
            try saveProfile(Tour.checkpoint)
        }
        try change()
        undrawn = true
    }

    private func press(_ key: Key) async throws {
        try await step { _ = model.handle(key) }
    }

    private func select(_ id: String, dictation: Bool = false) async throws {
        guard let row = model.actions.firstIndex(where: { $0.id == id && $0.isDictation == dictation }) else {
            throw Problem("no \(id) among the actions: the tour draws the ones in fixtures/")
        }
        try await step {
            while model.actionSelection > row { _ = model.handle(.up) }
            while model.actionSelection < row { _ = model.handle(.down) }
        }
    }

    private func selectSetting(_ key: String) async throws {
        guard let row = model.action(remind)?.manifest?.settings.firstIndex(where: { $0.key == key }) else {
            throw Problem("no \(key) setting on \(remind): the tour draws the one in fixtures/actions")
        }
        try await step {
            while model.settingSelection > row { _ = model.handle(.up) }
            while model.settingSelection < row { _ = model.handle(.down) }
        }
    }

    private func choose() async throws {
        try await step {
            guard case .choose(let id, let change, let dictation) = model.handle(.enter([])) else { return }
            Prefs.updateChoice(for: id, dictation: dictation) { $0.apply(change) }
        }
    }

    private func actionsSettled() async throws {
        for _ in 0..<600 where ActionHost.shared.isRefreshing { try await Task.sleep(for: .milliseconds(200)) }
    }

    private func everyScreen(_ update: Update) async throws {
        try await step { panel.showCapture(text: Snapshot.sampleText) }
        try await picture("capture")
        try await press(.command(AppModel.kickoffsChord))
        try await picture("kickoffs")
        try await step { model.setKickoffFilter("co") }
        try await picture("kickoffs-filtered")
        try await step { panel.showList() }
        try await picture("list")
        try await press(.command(AppModel.titleChord))
        try await picture("list-title")
        try await press(.escape)
        try await press(.command(AppModel.actionsChord))
        try await picture("actions")
        let tools = model.actions.filter(\.isDictation).count
        try await step { for _ in 0..<tools { _ = model.handle(.down) } }
        try await press(.char("r", []))
        try await picture("actions-recording")
        try await press(.escape)
        try await step { for _ in 0..<tools { _ = model.handle(.up) } }
        for action in model.actions {
            try await press(.enter([]))
            try await picture("action-\(action.id)")
            if model.mode != .actions { try await press(.escape) }
            try await press(.down)
        }
        try await step {
            panel.showList()
            _ = model.handle(.enter([]))
        }
        try await picture("detail")
        try await step {
            _ = model.handle(.escape)
            model.setListFilter("list")
        }
        try await picture("list-filter")
        try await step { panel.showUpdate(update) }
        try await picture("update")
    }

    private func updateVariants(_ update: Update) async throws {
        try await press(.enter([]))
        try await picture("update-installing")
        let problem = "Couldn't install \(update.version): The network connection was lost. ↩ tries again."
        try await step { model.installFailed(problem) }
        try await picture("update-failed")
    }

    private func captureVariants() async throws {
        try await step { panel.showCapture(dictate: false) }
        try await picture("capture-empty")
        try await press(.command(AppModel.kickoffsChord))
        try await step { model.setKickoffFilter("zz") }
        try await picture("kickoffs-no-match")
        try await actionsSettled()
    }

    private func listVariants() async throws {
        try await step { model.showList() }
        try await step { model.setListFilter("zz") }
        try await picture("list-no-match")

        let files = FileManager.default
        let folder = Prefs.fragmentsDirectory
        let aside = folder.appending(path: "aside")
        let fragments = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" }
        try await step {
            try files.createDirectory(at: aside, withIntermediateDirectories: true)
            for file in fragments { try files.moveItem(at: file, to: aside.appending(path: file.lastPathComponent)) }
            model.showList()
        }
        try await picture("list-empty")

        let december20th2023 = Date(timeIntervalSince1970: 1_703_062_800)
        let older = (1...8).map { day in
            Fragment(
                id: "202312\(20 - day)-090000-0b0\(day)",
                createdAt: december20th2023.addingTimeInterval(Double(-day) * 86_400),
                text: "An older thought, \(day) of 8, so the list runs past its ninth row.")
        }
        try await step {
            for file in fragments { try files.moveItem(at: aside.appending(path: file.lastPathComponent), to: file) }
            try files.removeItem(at: aside)
            for fragment in older { try model.store.save(fragment) }
            model.showList()
        }
        try await step { for _ in 0..<(model.fragments.count - 1) { _ = model.handle(.down) } }
        try await picture("list-long", after: .seconds(3))
        try await step {
            for fragment in older { try files.removeItem(at: model.store.url(for: fragment)) }
            model.showList()
        }

        let working = "20240101-090000-0a01"
        try await step { model.adoptStates([working: Report(.working, because: "Reading the settings keys")]) }
        try await picture("list-working-words")
        try await step { model.adoptStates([working: Report(.working)]) }
    }

    private func actionsVariants() async throws {
        try await press(.command(AppModel.actionsChord))
        try await select(murmur, dictation: true)
        try await picture("actions-tool-off")
        try await select(broken)
        try await picture("actions-broken")
        try await select(remind)
        try await press(.char("r", []))
        try await press(.command(KeyCombo(modifiers: .command, key: "q")))
        try await picture("actions-recording-taken")
        try await press(.escape)
        try await step { Prefs.updateChoice(for: remind) { $0.chord = "r" } }
        try await picture("actions-chord-problem")
        try await press(.char("r", []))
        try await picture("actions-recording-unbound")
        try await press(.escape)
        try await step { Prefs.updateChoice(for: remind) { $0.chord = nil } }
        let actions = model.actions
        try await step {
            guard let row = actions.firstIndex(where: { $0.id == broken }) else { return }
            model.actions[row].isBuilding = true
            model.actions[row].problem = nil
        }
        try await picture("actions-compiling")
        try await step { model.actions = [] }
        try await picture("actions-empty")
        try await step { model.actions = actions }
    }

    private func settingsVariants() async throws {
        try await select(remind)
        try await press(.enter([]))
        try await selectSetting("when")
        try await choose()
        try await selectSetting("notify")
        try await choose()
        try await picture("action-remind-set")
        try await selectSetting("note")
        try await press(.enter([]))
        try await picture("action-remind-editing")
        try await press(.escape)
        try await step { Prefs.updateChoice(for: remind) { $0.settings = nil } }
        let actions = model.actions
        try await step { model.actions.removeAll { $0.id == remind } }
        try await picture("action-remind-gone")
        try await step { model.actions = actions }
        try await press(.escape)

        try await select(broken)
        try await press(.enter([]))
        try await step { model.actions.removeAll { $0.id == broken } }
        try await picture("action-broken-gone")
        try await step { model.actions = actions }
        try await press(.escape)
    }

    private func outsideThePanel() async throws {
        try await step { NSApp.window(withWindowNumber: panel.windowNumber)?.orderOut(nil) }
        let releases = Updater.shared.releases
        let none = FileManager.default.temporaryDirectory.appending(path: "fragments-no-releases.json")
        try Data("[]".utf8).write(to: none)
        try await step { Updater.shared.releases = none.path }
        await Updater.shared.check()
        _ = try await pictureOfMenu("menu")
        try await step { Updater.shared.releases = releases }
        await Updater.shared.check()
        let menu = try await pictureOfMenu("menu-update")
        try await pictureOfSettings("settings", from: menu)
    }

    private func pictureOfMenu(_ name: String) async throws -> NSMenu {
        try await Task.sleep(for: .milliseconds(500))
        guard let button = NSApp.windows.lazy.compactMap({ $0.contentView?.first(NSStatusBarButton.self) }).first
        else { throw Problem("no menu bar item to click") }
        opened.menu = nil
        menuProblem = Problem("the menu bar item's menu didn't open")
        NotificationCenter.default.addObserver(
            opened, selector: #selector(OpenedMenu.began), name: NSMenu.didBeginTrackingNotification, object: nil)
        let timer = Timer(timeInterval: 1, repeats: false) { _ in
            MainActor.assumeIsolated {
                do {
                    guard let window = self.menuWindow() else { throw Problem("no menu on screen to image") }
                    try self.image(window, as: name)
                    self.menuProblem = nil
                } catch {
                    self.menuProblem = error
                }
                self.opened.menu?.cancelTrackingWithoutAnimation()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        button.performClick(nil)
        try await Task.sleep(for: .milliseconds(1500))
        NotificationCenter.default.removeObserver(opened)
        if let menuProblem { throw menuProblem }
        guard let menu = opened.menu else { throw Problem("the menu bar item's menu never said it opened") }
        return menu
    }

    private func menuWindow() -> CGWindowID? {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let menus = windows.filter {
            $0[kCGWindowOwnerPID as String] as? Int == Int(getpid())
                && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow))
        }
        return menus.first.flatMap { $0[kCGWindowNumber as String] as? Int }.map { CGWindowID($0) }
    }

    private func pictureOfSettings(_ name: String, from menu: NSMenu) async throws {
        guard let item = menu.items.firstIndex(where: { $0.title.hasPrefix("Settings") })
        else { throw Problem("no Settings… item in the menu") }
        menu.performActionForItem(at: item)
        var window: NSWindow?
        for _ in 0..<50 where window == nil {
            try await Task.sleep(for: .milliseconds(100))
            window = NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }
        }
        guard let window else { throw Problem("the Settings window didn't open") }
        try await picture(name, of: window.windowNumber)
        window.close()
    }

    private func picture(_ name: String, of window: Int? = nil, after wait: Duration? = nil) async throws {
        let id = CGWindowID(window ?? panel.windowNumber)
        var image: CGImage
        if let wait {
            try await Task.sleep(for: wait)
            image = try await capture(id)
        } else {
            let latest = ContinuousClock.now + .milliseconds(700)
            try await Task.sleep(for: .milliseconds(150))
            image = try await capture(id)
            while ContinuousClock.now < latest {
                try await Task.sleep(for: .milliseconds(100))
                let next = try await capture(id)
                let still = !next.isClear && next.pixels == image.pixels
                image = next
                if still { break }
            }
        }
        for _ in 0..<20 where image.isClear {
            try await Task.sleep(for: .milliseconds(100))
            image = try await capture(id)
        }
        try save(image, as: name)
    }

    private func image(_ window: CGWindowID, as name: String) throws {
        guard let image = glimpse(window) else { throw unseen(window) }
        try save(image, as: name)
    }

    private func capture(_ window: CGWindowID) async throws -> CGImage {
        for _ in 0..<20 {
            if let image = glimpse(window) { return image }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw unseen(window)
    }

    private func glimpse(_ window: CGWindowID) -> CGImage? {
        CGWindowListCreateImage(.null, .optionIncludingWindow, window, [.boundsIgnoreFraming, .bestResolution])
    }

    private func unseen(_ window: CGWindowID) -> Problem {
        let isShown = NSApp.window(withWindowNumber: Int(window))?.isVisible ?? false
        let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "no app"
        return Problem("no picture of a window that is \(isShown ? "on screen" : "hidden"), with \(front) in front")
    }

    private func save(_ image: CGImage, as name: String) throws {
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: directory.appending(path: "\(name).png"))
        try saveProfile(name)
        undrawn = false
    }

    private func saveProfile(_ name: String) throws {
        guard let live = ProcessInfo.processInfo.environment["LLVM_PROFILE_FILE"] else { return }
        let profile = URL(filePath: live.replacingOccurrences(of: "%c", with: ""))
        let isCheckpoint = name == Tour.checkpoint
        if isCheckpoint, lastProfileWasCheckpoint { profiles -= 1 }
        let copy = profile.deletingLastPathComponent().appending(
            path: String(format: "%03d-", profiles) + name + ".profraw")
        try Data(contentsOf: profile).write(to: copy)
        profiles += 1
        lastProfileWasCheckpoint = isCheckpoint
    }
}

@MainActor
private final class OpenedMenu: NSObject {
    var menu: NSMenu?

    @objc func began(_ notification: Notification) {
        menu = notification.object as? NSMenu
    }
}

extension NSView {
    fileprivate func first<V: NSView>(_ kind: V.Type) -> V? {
        (self as? V) ?? subviews.lazy.compactMap { $0.first(kind) }.first
    }
}

extension CGImage {
    fileprivate var pixels: Data? {
        dataProvider?.data.map { $0 as Data }
    }

    fileprivate var isClear: Bool {
        guard let data = dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return false }
        return UnsafeBufferPointer(start: bytes, count: CFDataGetLength(data)).allSatisfy { $0 == 0 }
    }
}
