import AppKit
import FragmentsCore

/// `--snapshot DIR`: walk the app through every screen it draws and every variant of each (the panel's modes, then
/// the menu bar item's menu and the Settings window), image our own windows into DIR and quit. Lets an agent look at
/// the UI without a Screen Recording grant, which macOS waives for a process imaging its own windows.
/// `bin/renders` checks the pictures: a branch of view code the tour doesn't reach fails CI.
@MainActor
enum Snapshot {
    static let sampleText =
        "Remind me to send the Q4 invoice to Arbor on Monday. Also look into why the staging deploy got slow."

    static func run(into directory: URL, panel: PanelController) {
        // A tour that hangs (a menu that never closes) fails here, not when CI's clock runs out.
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

    /// stderr is lost when the app is launched through `open`, so failures land next to the images.
    private nonisolated static func log(_ line: String, in directory: URL) {
        try? Data((line + "\n").utf8).write(to: directory.appending(path: "error.txt"))
    }
}

/// One walk through the app. The first sixteen pictures are each screen as you'd first meet it; the rest are the
/// variants: a list nothing matches, an empty one, a chord that's taken, an install that failed. A new branch in a view
/// wants a step here that reaches it and a picture of what that step drew.
@MainActor
private final class Tour {
    /// The name of a copy of the counters that goes with no picture.
    private static let checkpoint = "settled"

    private let directory: URL
    private let panel: PanelController
    private var model: AppModel { panel.model }
    private var profiles = 0
    /// A step changed what the app shows and SwiftUI hasn't drawn it yet.
    private var undrawn = false
    private var lastProfileWasCheckpoint = false
    private var fields: [String] = []
    private let opened = OpenedMenu()
    private var menuProblem: (any Error)?

    /// The fixtures the variants are drawn from: an action with a setting of each kind, one that doesn't compile, and
    /// a dictation tool that's off.
    private let remind = "remind"
    private let broken = "broken"
    private let murmur = "murmur"

    init(directory: URL, panel: PanelController) {
        self.directory = directory
        self.panel = panel
    }

    func run() async throws {
        // The tour empties and refills the fragments folder on its way, so it wants one made for it.
        guard ProcessInfo.processInfo.environment["FRAGMENTS_DIR"] != nil else {
            throw Problem("no folder to rearrange: point FRAGMENTS_DIR at a copy of fixtures/, as bin/renders does")
        }
        // The Actions views need the actions compiled; a first build takes a few seconds.
        try await actionsSettled()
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

    // MARK: Steps

    /// One change to what the app shows. Whatever the step before it left to draw is drawn first and kept out of the
    /// next picture's account, so a picture answers only for what its last step drew. Without that, a view the tour
    /// changes and then leaves would count for the screen that replaced it: SwiftUI evaluates it once more on its
    /// way out.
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

    /// Moves the Actions view's selection to one action, key by key.
    private func select(_ id: String, dictation: Bool = false) async throws {
        guard let row = model.actions.firstIndex(where: { $0.id == id && $0.isDictation == dictation }) else {
            throw Problem("no \(id) among the actions: the tour draws the ones in fixtures/")
        }
        try await step {
            while model.actionSelection > row { _ = model.handle(.up) }
            while model.actionSelection < row { _ = model.handle(.down) }
        }
    }

    /// Moves the settings view's selection to one of Remind's settings, key by key.
    private func selectSetting(_ key: String) async throws {
        guard let row = model.action(remind)?.manifest?.settings.firstIndex(where: { $0.key == key }) else {
            throw Problem("no \(key) setting on \(remind): the tour draws the one in fixtures/actions")
        }
        try await step {
            while model.settingSelection > row { _ = model.handle(.up) }
            while model.settingSelection < row { _ = model.handle(.down) }
        }
    }

    /// ↩ on a setting, with the choice it asks for stored the way the panel stores it.
    private func choose() async throws {
        try await step {
            guard case .choose(let id, let change, let dictation) = model.handle(.enter([])) else { return }
            Prefs.updateChoice(for: id, dictation: dictation) { $0.apply(change) }
        }
    }

    private func actionsSettled() async throws {
        for _ in 0..<600 where ActionHost.shared.isRefreshing { try await Task.sleep(for: .milliseconds(200)) }
    }

    // MARK: The panel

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
        // Each action's settings, or why it didn't compile.
        for action in model.actions {
            try await press(.enter([]))
            try await picture("action-\(action.id)")
            if model.mode != .actions { try await press(.escape) }
            try await press(.down)
        }
        // Straight to the first fragment: one step, so the list isn't drawn on the way and the editor's caret is
        // where a first focus puts it.
        try await step {
            panel.showList()
            _ = model.handle(.enter([]))
        }
        try await picture("detail")
        // Last, so the filter doesn't move the selection the detail screen opens. One step again: back in the list
        // with the filter already typed.
        try await step {
            _ = model.handle(.escape)
            model.setListFilter("list")
        }
        try await picture("list-filter")
        try await step { panel.showUpdate(update) }
        try await picture("update")
    }

    /// ↩ in the update view, stopped short of the install itself; then what a failed one leaves behind.
    private func updateVariants(_ update: Update) async throws {
        try await press(.enter([]))
        try await picture("update-installing")
        let problem = "Couldn't install \(update.version): The network connection was lost. ↩ tries again."
        try await step { model.installFailed(problem) }
        try await picture("update-failed")
    }

    /// Capture with nothing in it, as the quiet hotkey opens it; then ⌘K with a filter nothing matches.
    private func captureVariants() async throws {
        try await step { panel.showCapture(dictate: false) }
        try await picture("capture-empty")
        try await press(.command(AppModel.kickoffsChord))
        try await step { model.setKickoffFilter("zz") }
        try await picture("kickoffs-no-match")
        try await actionsSettled()  // opening capture looked for new actions; the variants below change them
    }

    private func listVariants() async throws {
        try await step { model.showList() }
        try await step { model.setListFilter("zz") }
        try await picture("list-no-match")

        // No fragments at all: the folder's own are set aside, then put back.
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

        // More than nine, scrolled to the last: past ⌘9 a row has no chord to show.
        let december = Date(timeIntervalSince1970: 1_703_062_800)  // 20 December 2023, before every fixture
        let older = (1...8).map { day in
            Fragment(
                id: "202312\(20 - day)-090000-0b0\(day)", createdAt: december.addingTimeInterval(Double(-day) * 86_400),
                text: "An older thought, \(day) of 8, so the list runs past its ninth row.")
        }
        try await step {
            for file in fragments { try files.moveItem(at: aside.appending(path: file.lastPathComponent), to: file) }
            try files.removeItem(at: aside)
            for fragment in older { try model.store.save(fragment) }
            model.showList()
        }
        try await step { for _ in 0..<(model.fragments.count - 1) { _ = model.handle(.down) } }
        // The list scrolled, so its scroll bar shows and then fades on its own clock: wait until it's gone.
        try await picture("list-long", after: .seconds(3))
        try await step {
            for fragment in older { try files.removeItem(at: model.store.url(for: fragment)) }
            model.showList()
        }
    }

    private func actionsVariants() async throws {
        try await press(.command(AppModel.actionsChord))
        // A dictation tool that's off; then an action that didn't compile, under the footer every action has.
        try await select(murmur, dictation: true)
        try await picture("actions-tool-off")
        try await select(broken)
        try await picture("actions-broken")
        // Rebinding to a chord that's taken says whose it is.
        try await select(remind)
        try await press(.char("r", []))
        try await press(.command(KeyCombo(modifiers: .command, key: "q")))
        try await picture("actions-recording-taken")
        try await press(.escape)
        // A chord without ⌘, as a preference written by hand can hold: the row says why, and rebinding has no chord
        // to keep.
        try await step { Prefs.updateChoice(for: remind) { $0.chord = "r" } }
        try await picture("actions-chord-problem")
        try await press(.char("r", []))
        try await picture("actions-recording-unbound")
        try await press(.escape)
        try await step { Prefs.updateChoice(for: remind) { $0.chord = nil } }
        // What only the moment gives: an action still compiling, and a folder with no actions in it.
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

    /// An action's settings with values chosen and a field being typed in, and the two views an action can vanish
    /// from under: its file was deleted while its settings, or why it didn't compile, were open.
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
        try await pictureOfFirstEdit("action-remind-editing")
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

    // MARK: Outside the panel

    /// As you'd reach them: the panel closed, then the menu bar item. The menu first without an update, which is how
    /// it is on most days, then with one; the updater reads its releases again for each.
    private func outsideThePanel() async throws {
        try await step { NSApp.window(withWindowNumber: panel.windowNumber)?.orderOut(nil) }
        let releases = ProcessInfo.processInfo.environment["FRAGMENTS_RELEASES"]
        let none = FileManager.default.temporaryDirectory.appending(path: "fragments-no-releases.json")
        try Data("[]".utf8).write(to: none)
        try await step { _ = setenv("FRAGMENTS_RELEASES", none.path, 1) }
        await Updater.shared.check()
        _ = try await pictureOfMenu("menu")
        try await step {
            if let releases {
                _ = setenv("FRAGMENTS_RELEASES", releases, 1)
            } else {
                _ = unsetenv("FRAGMENTS_RELEASES")
            }
        }
        await Updater.shared.check()
        let menu = try await pictureOfMenu("menu-update")
        try await pictureOfSettings("settings", from: menu)
    }

    /// The menu bar item's menu, as a click opens it. The click returns only once the menu has closed, so a timer that
    /// fires while it's open takes the picture and closes it.
    private func pictureOfMenu(_ name: String) async throws -> NSMenu {
        try await Task.sleep(for: .milliseconds(500))  // the menu bar item rebuilds its menu for the updater's news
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

    /// The window of this app's open menu, if one is on screen.
    private func menuWindow() -> CGWindowID? {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let menus = windows.filter {
            $0[kCGWindowOwnerPID as String] as? Int == Int(getpid())
                && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow))
        }
        return menus.first.flatMap { $0[kCGWindowNumber as String] as? Int }.map { CGWindowID($0) }
    }

    /// The Settings window, opened by the menu's own Settings… item.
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

    // MARK: Pictures

    /// A picture of the panel, or of another of the app's windows, once the window server has composited the new
    /// content.
    private func picture(
        _ name: String, of window: Int? = nil, after wait: Duration = .milliseconds(700)
    ) async throws {
        try await Task.sleep(for: wait)
        try image(CGWindowID(window ?? panel.windowNumber), as: name)
    }

    /// For now, while the settings field that sometimes comes out taller is looked into. It was as tall as the list's
    /// filter, the field that had the keyboard before it, so after the picture this goes from that filter into the
    /// setting's field forty times: how the field stands as it settles (every 5 ms in half the rounds, in case
    /// watching changes it), and every other round with the field laid over its text (`FieldProbe.overlaid`), to see
    /// whether that keeps the row as it was. In field-probe.txt beside the pictures, with a picture of each round in
    /// field-probe/.
    private func pictureOfFirstEdit(_ name: String) async throws {
        try await picture(name)
        noteField("first \(fieldState()) \(fieldDetail())")
        let specs = model.action(remind)?.manifest?.settings ?? []
        guard let note = specs.firstIndex(where: { $0.key == "note" }),
            let row = model.actions.firstIndex(where: { $0.id == remind && !$0.isDictation })
        else { throw Problem("no note setting on \(remind)") }
        for round in 0..<40 {
            FieldProbe.overlaid = !round.isMultiple(of: 2)
            let dense = round % 4 < 2
            panel.showList()
            try await Task.sleep(for: .milliseconds(300))
            let window = NSApp.window(withWindowNumber: panel.windowNumber)
            let before = (window?.firstResponder as? NSTextView)?.font?.pointSize ?? 0
            _ = model.handle(.command(AppModel.actionsChord))
            try await Task.sleep(for: .milliseconds(150))
            for _ in model.actions where model.actionSelection != row {
                _ = model.handle(model.actionSelection > row ? .up : .down)
            }
            _ = model.handle(.enter([]))
            for _ in specs where model.settingSelection != note {
                _ = model.handle(model.settingSelection > note ? .up : .down)
            }
            try await Task.sleep(for: .milliseconds(150))
            let shared = (window?.fieldEditor(false, for: nil) as? NSTextView)?.font?.pointSize ?? 0
            let start = ContinuousClock.now
            _ = model.handle(.enter([]))
            var seen = ""
            var watched: [String] = []
            for _ in 0..<140 {
                try await Task.sleep(for: .milliseconds(5))
                let now = fieldState()
                if dense, now != seen {
                    seen = now
                    watched.append("+\(Int((ContinuousClock.now - start) / .milliseconds(1))) \(now)")
                }
            }
            let layout = FieldProbe.overlaid ? "overlaid" : "as-is"
            noteField(
                "round \(round) \(layout) \(dense ? "dense" : "light") filterFont=\(before) sharedFont=\(shared) "
                    + "editing=\(model.isEditingSetting) \(fieldState()) \(fieldDetail())")
            for line in watched { noteField("  " + line) }
            try probePicture(String(format: "%02d-", round) + layout)
            if probedField?.frame.height != 16 {
                try await Task.sleep(for: .milliseconds(1500))
                noteField("  later \(fieldState()) \(fieldDetail())")
                model.settingDraft = "x"
                try await Task.sleep(for: .milliseconds(300))
                noteField("  typed \(fieldState()) \(fieldDetail())")
                try probePicture(String(format: "%02d-", round) + layout + "-typed")
                model.settingDraft = ""
                try await Task.sleep(for: .milliseconds(300))
                noteField("  emptied \(fieldState()) \(fieldDetail())")
            }
        }
        // As the tour was: typing into Note, the field as it is on main, what the probe drew counted for no picture.
        FieldProbe.overlaid = false
        panel.showList()
        _ = model.handle(.command(AppModel.actionsChord))
        for _ in model.actions where model.actionSelection != row {
            _ = model.handle(model.actionSelection > row ? .up : .down)
        }
        _ = model.handle(.enter([]))
        for _ in specs where model.settingSelection != note {
            _ = model.handle(model.settingSelection > note ? .up : .down)
        }
        _ = model.handle(.enter([]))
        undrawn = true
    }

    private var probedField: NSTextField? {
        NSApp.window(withWindowNumber: panel.windowNumber)?.contentView?.all(NSTextField.self).first { $0.isEditable }
    }

    /// Read without asking the field to measure itself.
    private func fieldState() -> String {
        guard let field = probedField else { return "no field" }
        let responder = field.window?.firstResponder as? NSTextView
        let mark = responder.map { $0.isFieldEditor ? "F" : "E" } ?? "-"
        var above: [String] = []
        var view = field.superview
        while let next = view, above.count < 4 {
            above.append("\(next.frame.height)")
            view = next.superview
        }
        return "\(mark) frame=\(field.frame.height) bordered=\(field.isBordered) bezeled=\(field.isBezeled) "
            + "editing=\(field.currentEditor() != nil) font=\(field.font?.pointSize ?? 0) "
            + "editorFont=\((field.currentEditor() as? NSTextView)?.font?.pointSize ?? 0) "
            + "above=\(above.joined(separator: ","))"
    }

    private func fieldDetail() -> String {
        guard let field = probedField else { return "" }
        let text = field.currentEditor() as? NSTextView
        let typing = text?.typingAttributes[.font] as? NSFont
        return "intrinsic=\(field.intrinsicContentSize.height) fitting=\(field.fittingSize.height) "
            + "cell=\(field.cell?.cellSize.height ?? 0) editor=\(text?.frame.height ?? 0) "
            + "editorFont=\(text?.font?.pointSize ?? 0) typing=\(typing?.pointSize ?? 0) "
            + "size=\(field.controlSize.rawValue) bezel=\(field.bezelStyle.rawValue) "
            + "background=\(field.drawsBackground) ring=\(field.focusRingType.rawValue) "
            + "lines=\(field.maximumNumberOfLines) single=\(field.usesSingleLineMode) "
            + "wraps=\(field.cell?.wraps ?? false) chars=\(field.stringValue.count)"
    }

    private func noteField(_ line: String) {
        fields.append(line)
        try? Data((fields.joined(separator: "\n") + "\n").utf8).write(to: directory.appending(path: "field-probe.txt"))
    }

    private func probePicture(_ name: String) throws {
        guard
            let image = CGWindowListCreateImage(
                .null, .optionIncludingWindow, CGWindowID(panel.windowNumber), [.boundsIgnoreFraming, .bestResolution]),
            let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { return }
        let folder = directory.appending(path: "field-probe")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try png.write(to: folder.appending(path: "\(name).png"))
    }

    private func image(_ window: CGWindowID, as name: String) throws {
        // ponytail: CGWindowListCreateImage is deprecated, but ScreenCaptureKit prompts for Screen Recording
        // even for our own window. Switch when Apple offers a permission-free replacement.
        guard
            let image = CGWindowListCreateImage(
                .null, .optionIncludingWindow, window, [.boundsIgnoreFraming, .bestResolution])
        else { throw CocoaError(.featureUnsupported) }
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        else { throw CocoaError(.fileWriteUnknown) }
        try png.write(to: directory.appending(path: "\(name).png"))
        try saveProfile(name)
        undrawn = false
    }

    /// With coverage on (`bin/renders` names the live profile in LLVM_PROFILE_FILE), a copy of the counters as they
    /// stand, beside that profile and numbered in the tour's order: what had run by the time of this picture. Whatever
    /// ran since the copy before it ran to draw this picture. A copy under a name no picture has is a checkpoint, and
    /// what ran up to it counts for no picture; only the last checkpoint before a picture matters, so one replaces the
    /// one before it.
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

/// Keeps the menu that opened last: the way to the one SwiftUI builds for the menu bar item.
@MainActor
private final class OpenedMenu: NSObject {
    var menu: NSMenu?

    @objc func began(_ notification: Notification) {
        menu = notification.object as? NSMenu
    }
}

extension NSView {
    /// This view, or the first one inside it, of the given class.
    fileprivate func first<V: NSView>(_ kind: V.Type) -> V? {
        (self as? V) ?? subviews.lazy.compactMap { $0.first(kind) }.first
    }

    /// This view and every one inside it, of the given class.
    fileprivate func all<V: NSView>(_ kind: V.Type) -> [V] {
        ((self as? V).map { [$0] } ?? []) + subviews.flatMap { $0.all(kind) }
    }
}
