import AppKit
import FragmentsCore
import SwiftUI

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class PanelController {
    private enum KeyRouting {
        case passOn
        case swallow
    }

    private static let editorFocusDelay: TimeInterval = 0.3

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
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: PanelRoot(model: model))
        model.actions = ActionHost.shared.actions
        ActionHost.shared.onChange = { [weak self] actions in
            guard let self else { return }
            model.actions = actions
            syncWatches()
            if panel.isVisible, model.mode == .list {
                syncTitles()
                syncStates()
            }
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            switch self.handle(event) {
            case .passOn: return event
            case .swallow: return nil
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel, queue: .main)
        {
            [weak self] _ in MainActor.assumeIsolated { self?.hide() }
        }
    }

    func showCapture(text: String = "", dictate: Bool = true) {
        model.beginCapture(text: text)
        show()
        if dictate { startDictationSoon() }
        ActionHost.shared.refresh()
    }

    func showList() {
        model.showList()
        show()
        syncTitles()
        syncStates()
    }

    func startReporting() {
        guard reportTimer == nil else { return }
        reportTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncStates()
                self?.syncWatches()
            }
        }
    }

    func showUpdate(_ update: Update) {
        model.showUpdate(update)
        show()
    }

    private func syncTitles() {
        for run in model.titleRuns {
            ActionHost.shared.titles(run) { [model] titles in model.adoptTitles(titles, asked: run.input.fragments) }
        }
    }

    private func syncStates() {
        for run in model.stateRuns {
            let asked = run.input.fragments
            ActionHost.shared.states(run) { [model] states in
                if let states { model.adoptStates(states, asked: asked) } else { model.forgetStates(of: asked) }
            }
        }
    }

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
        panel.makeKeyAndOrderFront(nil)
        becomeFrontmostForDictation()
    }

    private func becomeFrontmostForDictation() {
        NSApp.activate()
    }

    private func hide() {
        panel.orderOut(nil)
        if NSApp.isActive { NSApp.hide(nil) }
    }

    private func startDictationSoon() {
        guard Prefs.dictationAllowed, let tool = model.dictationTool else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + PanelController.editorFocusDelay) {
            ActionHost.shared.startDictation(tool)
        }
    }

    private var aPassedOnKeyWouldBeep: Bool {
        let theEditorIsItsOnlyTaker = panel.firstResponder is NSTextView
        return !theEditorIsItsOnlyTaker
    }

    private func handle(_ event: NSEvent) -> KeyRouting {
        guard event.window === panel else { return .passOn }
        let command = Key(event).map { model.handle($0) } ?? .ignored
        command.usage?.send()
        switch command {
        case .ignored:
            return aPassedOnKeyWouldBeep ? .swallow : .passOn
        case .handled:
            break
        case .close, .keep:
            hide()
        case .startDictation:
            startDictationSoon()
        case .start(let run):
            hide()
            let id = run.input.fragment.id
            ActionHost.shared.start(run) { [weak self, model] session in
                model.started(id, session: session)
                self?.syncWatches()
            }
        case .retitle(let run):
            ActionHost.shared.start(run) { _ in }
        case .end(let run):
            ActionHost.shared.start(run) { _ in }
            syncWatches()
        case .choose(let id, let change, let dictation):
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
        return .swallow
    }
}

extension Key {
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
                let key = HotKey.keyNames[event.keyCode] ?? String(character).lowercased()
                self = .command(KeyCombo(modifiers: modifiers, key: key))
                return
            }
            guard !modifiers.contains(.control) else { return nil }
            self = .char(character, modifiers)
        }
    }
}
