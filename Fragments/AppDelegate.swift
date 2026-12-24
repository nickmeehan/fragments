import AppKit
import FragmentsCore
import UserNotifications

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    private(set) lazy var panel = PanelController()
    private var hotKeys: [HotKey] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        quitOtherCopies()
        Prefs.register()
        Prefs.moveClaudeCodeSettingsToRex()
        registerHotKeys()
        if !CommandLine.arguments.contains("--snapshot") { panel.startReporting() }
        ActionHost.shared.refresh()
        UNUserNotificationCenter.current().delegate = self
        Updater.shared.start()
        let arguments = CommandLine.arguments
        Usage.sendLaunch(
            openedByAnUpdater: arguments.contains("--list"), updated: arguments.contains(Updater.relaunchedByAnUpdate))
        NotificationCenter.default.addObserver(
            self, selector: #selector(prefsChanged), name: UserDefaults.didChangeNotification, object: nil)
        if arguments.contains("--capture") { panel.showCapture() }
        if arguments.contains("--list") { panel.showList() }
        if let i = arguments.firstIndex(of: "--snapshot"), i + 1 < arguments.count {
            Snapshot.run(into: URL(filePath: arguments[i + 1]), panel: panel)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        ActionHost.shared.stopWatching()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        await showUpdate()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    private func showUpdate() async {
        if Updater.shared.available == nil { await Updater.shared.check() }
        if let update = Updater.shared.available { panel.showUpdate(update) }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let text =
                URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first { $0.name == "text" }?.value ?? ""
            switch url.host {
            case "new": panel.showCapture(text: text, dictate: text.isEmpty)
            case "list": panel.showList()
            default: break
            }
        }
    }

    private func quitOtherCopies() {
        guard ProcessInfo.processInfo.environment["FRAGMENTS_DIR"] == nil, let id = Bundle.main.bundleIdentifier
        else { return }
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier)
            .filter { $0 != getpid() }
        for pid in others { kill(pid, SIGTERM) }
        waitUntilExited(others, upTo: 2)
    }

    private func waitUntilExited(_ pids: [pid_t], upTo seconds: TimeInterval) {
        let deadline = Date.now + seconds
        while pids.contains(where: { kill($0, 0) == 0 }), Date.now < deadline { usleep(20_000) }
    }

    @objc private func prefsChanged() {
        registerHotKeys()
        ActionHost.shared.resolve()
        Usage.dropWaitingIfSharingOff()
    }

    private func registerHotKeys() {
        for hotKey in hotKeys { hotKey.unregister() }
        let bindings: [(String, () -> Void)] = [
            (Prefs.dictateStartHotKey, { [weak self] in self?.panel.showCapture() }),
            (Prefs.listHotKey, { [weak self] in self?.panel.showList() }),
            (Prefs.quietStartHotKey, { [weak self] in self?.panel.showCapture(dictate: false) }),
        ]
        hotKeys = bindings.compactMap { key, action in
            KeyCombo(Prefs.string(key)).flatMap { HotKey($0, action: action) }
        }
    }
}
