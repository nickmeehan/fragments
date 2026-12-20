import AppKit
import FragmentsCore
import SwiftUI

/// Borderless panels refuse key status by default; this one takes it so the editor can receive typing.
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// Owns the one floating panel and routes keystrokes: NSEvent → Key → AppModel → Command → side effect.
@MainActor
final class PanelController {
    let model: AppModel
    private let panel: FloatingPanel
    var windowNumber: Int { panel.windowNumber }
    private var reportTimer: Timer?

    init() {
        let store = FragmentStore(directory: Prefs.fragmentsDirectory)
        model = AppModel(store: store)
        panel = FloatingPanel(
            contentRect: NSRect(x: 0, y: 0, width: 680, height: 400), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false  // we never activate; the panel takes key focus on its own
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: PanelRoot(model: model))
        model.actions = ActionHost.shared.actions
        ActionHost.shared.onChange = { [weak self] actions in
            guard let self else { return }
            model.actions = actions
            syncWatches()
            // The list may have opened before the actions were compiled (right after launch); ask now.
            if panel.isVisible, model.mode == .list {
                syncTitles()
                syncStates()
            }
        }
        // `self?.handle(event) ?? event` would also resurrect the keys handle() swallows (nil means both
        // "no self" and "consumed"), handing them to AppKit to beep at; keep the two cases apart.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
        // Clicking anywhere else dismisses the panel, like Spotlight.
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main)
        {
            [weak self] _ in MainActor.assumeIsolated { self?.hide() }
        }
    }

    /// `dictate: false` for the quiet hotkey: in a meeting, or while Wispr Flow is already listening for something else.
    func showCapture(text: String = "", dictate: Bool = true) {
        model.beginCapture(text: text)
        show()
        if dictate { startDictationSoon() }
        ActionHost.shared.refresh()  // picks up an action saved since the last capture
    }

    func showList() {
        model.showList()
        show()
        syncTitles()
        syncStates()
    }

    /// Keeps where each launched fragment stands current while the app runs, panel open or not: an action that tells
    /// is watched from the moment it's compiled, and one Fragments asks is asked every half minute.
    func startReporting() {
        guard reportTimer == nil else { return }
        reportTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncStates()
                self?.syncWatches()  // starts again a watch that stopped
            }
        }
    }

    func showUpdate(_ update: Update) {
        model.showUpdate(update)
        show()
    }

    /// Asks each launch action what its sessions are called now; a name changed there becomes the title here.
    private func syncTitles() {
        for run in model.titleRuns {
            ActionHost.shared.titles(run) { [model] titles in model.adoptTitles(titles, asked: run.input.fragments) }
        }
    }

    /// Asks each action Fragments asks where its fragments stand. One that can't say shows nothing, rather than what it
    /// said before.
    private func syncStates() {
        for run in model.stateRuns {
            let asked = run.input.fragments
            ActionHost.shared.states(run) { [model] states in
                if let states { model.adoptStates(states, asked: asked) } else { model.forgetStates(of: asked) }
            }
        }
    }

    /// Keeps one watch running for each action that tells, with the fragments it started now.
    private func syncWatches() {
        ActionHost.shared.watch(
            model.watchRuns, report: { [model] states, asked in model.adoptStates(states, asked: asked) },
            ended: { [model] fragments in model.forgetStates(of: fragments) })
    }

    private func show() {
        if let screen = NSScreen.main {
            let visible = screen.visibleFrame
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2 + 80))
        }
        // A non-activating panel takes keyboard focus without activating the app, so it appears even when
        // macOS 14 refuses activation (launched from a script). Activation is still requested so that tools
        // which target the frontmost app (Wispr Flow's text insertion) see us when the system allows it.
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    private func hide() {
        panel.orderOut(nil)
        if NSApp.isActive { NSApp.hide(nil) }  // hands focus back to whatever was in front
    }

    /// Wispr types into the focused field, so the editor must be first responder before the trigger fires.
    private func startDictationSoon() {
        guard Prefs.dictationAllowed, let tool = model.dictationTool else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { ActionHost.shared.startDictation(tool) }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        // isKeyWindow can read false for a non-activating panel while the app is inactive; the event's window
        // says where AppKit will deliver it.
        guard event.window === panel else { return event }
        let command = Key(event).map { model.handle($0) } ?? .ignored
        switch command {
        case .ignored:
            // A pass-through has one taker, the editor (typing; ⌘A, ⌘V… via the menu). Anywhere else, the list or
            // the editor before focus lands, the key would run off the end of the responder chain and beep.
            return panel.firstResponder is NSTextView ? event : nil
        case .handled:
            break
        case .close:
            hide()
        case .startDictation:
            startDictationSoon()
        case .start(let run):
            hide()
            let id = run.input.fragment.id
            ActionHost.shared.start(run) { [weak self, model] session in
                model.started(id, session: session)
                self?.syncWatches()  // a new session to watch, or the one attach opened in place of a gone one
            }
        case .retitle(let run):
            ActionHost.shared.start(run) { _ in }
        case .end(let run):
            ActionHost.shared.start(run) { _ in }
            syncWatches()  // one fragment fewer to watch
        case .choose(let id, let change, let dictation):
            // ActionHost re-resolves on the defaults change.
            Prefs.updateChoice(for: id, dictation: dictation) { $0.apply(change) }
        case .chooseDictation(let id, let on):
            Prefs.updateChoices(Prefs.dictation) { ActionCatalog.pick(id, on: on, in: $0) }
        case .revealActions:
            ActionHost.shared.reveal(ActionHost.yoursDirectory)
        case .revealDictation:
            ActionHost.shared.reveal(ActionHost.yoursDictationDirectory)
        case .install(let update):
            Updater.shared.install(update, model: model)
        }
        return nil
    }
}

extension Key {
    /// Control chords stay with AppKit. Command chords become `.command` so an action can own one; the model hands
    /// back the ones it doesn't (⌘A, ⌘V…).
    init?(_ event: NSEvent) {
        var modifiers = Modifiers()
        let flags = event.modifierFlags
        if flags.contains(.command) { modifiers.insert(.command) }
        if flags.contains(.shift) { modifiers.insert(.shift) }
        if flags.contains(.option) { modifiers.insert(.option) }
        if flags.contains(.control) { modifiers.insert(.control) }
        switch event.keyCode {
        case 53: self = .escape
        case 36, 76: self = .enter(modifiers)
        case 126: self = .up
        case 125: self = .down
        default:
            guard let character = event.charactersIgnoringModifiers?.first else { return nil }
            if modifiers.contains(.command) {
                // By key code, so ⌘⇧1 is `cmd+shift+1` and not `!`.
                let key = HotKey.keyNames[event.keyCode] ?? String(character).lowercased()
                self = .command(KeyCombo(modifiers: modifiers, key: key))
                return
            }
            guard !modifiers.contains(.control) else { return nil }
            self = .char(character, modifiers)
        }
    }
}
