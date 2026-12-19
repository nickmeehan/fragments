import AppKit
import FragmentsCore

/// `--snapshot DIR`: walk the app through every screen it draws (the panel's modes, then the menu bar item's menu and
/// the Settings window), image our own windows into DIR and quit. Lets an agent look at the UI without a Screen
/// Recording grant, which macOS waives for a process imaging its own windows.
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
                // The Actions views need the actions compiled; a first build takes a few seconds.
                for _ in 0..<600 where ActionHost.shared.isRefreshing { try await Task.sleep(for: .milliseconds(200)) }
                for _ in 0..<50 where Updater.shared.available == nil { try await Task.sleep(for: .milliseconds(100)) }
                guard let update = Updater.shared.available else {
                    throw Problem("no update to draw: point FRAGMENTS_RELEASES at a newer release, as bin/renders does")
                }
                try saveProfile("launch")
                let model = panel.model
                panel.showCapture(text: sampleText)
                try await capture("capture", into: directory, window: panel.windowNumber)
                _ = model.handle(.command(AppModel.kickoffsChord))
                try await capture("kickoffs", into: directory, window: panel.windowNumber)
                model.setKickoffFilter("co")
                try await capture("kickoffs-filtered", into: directory, window: panel.windowNumber)
                panel.showList()
                try await capture("list", into: directory, window: panel.windowNumber)
                _ = model.handle(.command(AppModel.titleChord))
                try await capture("list-title", into: directory, window: panel.windowNumber)
                _ = model.handle(.escape)
                _ = model.handle(.command(AppModel.actionsChord))
                try await capture("actions", into: directory, window: panel.windowNumber)
                let tools = model.actions.filter(\.isDictation).count
                for _ in 0..<tools { _ = model.handle(.down) }
                _ = model.handle(.char("r", []))
                try await capture("actions-recording", into: directory, window: panel.windowNumber)
                _ = model.handle(.escape)
                for _ in 0..<tools { _ = model.handle(.up) }
                // Each action's settings, or why it didn't compile.
                for action in model.actions {
                    _ = model.handle(.enter([]))
                    try await capture("action-\(action.id)", into: directory, window: panel.windowNumber)
                    if model.mode != .actions { _ = model.handle(.escape) }
                    _ = model.handle(.down)
                }
                panel.showList()
                _ = model.handle(.enter([]))
                try await capture("detail", into: directory, window: panel.windowNumber)
                // Last, so the filter doesn't move the selection the detail screen opens.
                _ = model.handle(.escape)
                model.setListFilter("list")
                try await capture("list-filter", into: directory, window: panel.windowNumber)
                panel.showUpdate(update)
                try await capture("update", into: directory, window: panel.windowNumber)
                // Outside the panel, as you'd reach them: the panel closed, then the menu bar item.
                NSApp.window(withWindowNumber: panel.windowNumber)?.orderOut(nil)
                try await Task.sleep(for: .milliseconds(500))
                note("after panel: active \(NSApp.isActive) hidden \(NSApp.isHidden)", in: directory)
                let menu = try await captureMenu("menu", into: directory)
                try await captureSettings("settings", from: menu, into: directory)
                _ = try await captureMenu("menu-again", into: directory)
                try await captureSettings("settings-again", from: menu, into: directory)
                NSApp.terminate(nil)
            } catch {
                log("snapshot failed: \(error)", in: directory)
                exit(1)
            }
        }
    }

    private static func capture(_ name: String, into directory: URL, window: Int) async throws {
        try await Task.sleep(for: .milliseconds(700))  // let the window server composite the new content
        try image(CGWindowID(window), as: name, into: directory)
    }

    private static func image(_ window: CGWindowID, as name: String, into directory: URL) throws {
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
    }

    private static var profiles = 0

    /// With coverage on (`bin/renders` names the live profile in LLVM_PROFILE_FILE), a copy of the counters as they
    /// stand, beside that profile and numbered in the tour's order: what ran up to this picture.
    private static func saveProfile(_ name: String) throws {
        guard let live = ProcessInfo.processInfo.environment["LLVM_PROFILE_FILE"] else { return }
        let profile = URL(filePath: live.replacingOccurrences(of: "%c", with: ""))
        let copy = profile.deletingLastPathComponent().appending(
            path: String(format: "%02d-", profiles) + name + ".profraw")
        try Data(contentsOf: profile).write(to: copy)
        profiles += 1
    }

    private static let opened = OpenedMenu()
    private static var menuProblem: (any Error)?

    /// The menu bar item's menu, as a click opens it. The click returns only once the menu has closed, so a timer that
    /// fires while it's open takes the picture and closes it.
    private static func captureMenu(_ name: String, into directory: URL) async throws -> NSMenu {
        for window in NSApp.windows {
            note("window \(window.className) \(window.windowNumber) visible \(window.isVisible)", in: directory)
        }
        guard let button = NSApp.windows.lazy.compactMap({ $0.contentView?.first(NSStatusBarButton.self) }).first
        else { throw Problem("no menu bar item to click") }
        opened.menu = nil
        menuProblem = Problem("the menu bar item's menu didn't open")
        NotificationCenter.default.addObserver(
            opened, selector: #selector(OpenedMenu.began), name: NSMenu.didBeginTrackingNotification, object: nil)
        let timer = Timer(timeInterval: 1, repeats: false) { _ in
            MainActor.assumeIsolated {
                for line in ownWindows() { note("on screen \(line)", in: directory) }
                do {
                    guard let window = menuWindow() else { throw Problem("no menu on screen to image") }
                    try image(window, as: name, into: directory)
                    menuProblem = nil
                } catch {
                    menuProblem = error
                }
                note("menu \(String(describing: opened.menu?.items.map(\.title)))", in: directory)
                opened.menu?.cancelTrackingWithoutAnimation()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        note("clicking", in: directory)
        button.performClick(nil)
        note("clicked", in: directory)
        try await Task.sleep(for: .milliseconds(1500))
        NotificationCenter.default.removeObserver(opened)
        if let menuProblem { throw menuProblem }
        guard let menu = opened.menu else { throw Problem("the menu bar item's menu never said it opened") }
        return menu
    }

    /// The window of this app's open menu, if one is on screen.
    private static func menuWindow() -> CGWindowID? {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let menus = windows.filter {
            $0[kCGWindowOwnerPID as String] as? Int == Int(getpid())
                && $0[kCGWindowLayer as String] as? Int == Int(CGWindowLevelForKey(.popUpMenuWindow))
        }
        return menus.first.flatMap { $0[kCGWindowNumber as String] as? Int }.map { CGWindowID($0) }
    }

    private static func ownWindows() -> [String] {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        return windows.filter { $0[kCGWindowOwnerPID as String] as? Int == Int(getpid()) }.map {
            "\($0[kCGWindowNumber as String] ?? "") layer \($0[kCGWindowLayer as String] ?? "") "
                + "\($0[kCGWindowBounds as String] ?? "")"
        }
    }

    /// The Settings window, opened by the menu's own Settings… item.
    private static func captureSettings(_ name: String, from menu: NSMenu, into directory: URL) async throws {
        for item in menu.items { note("item '\(item.title)' key '\(item.keyEquivalent)'", in: directory) }
        guard let item = menu.items.firstIndex(where: { $0.keyEquivalent == "," || $0.title.hasPrefix("Settings") })
        else { throw Problem("no Settings… item in the menu") }
        menu.performActionForItem(at: item)
        var window: NSWindow?
        for _ in 0..<50 where window == nil {
            try await Task.sleep(for: .milliseconds(100))
            window = NSApp.windows.first { $0.isVisible && $0.styleMask.contains(.titled) }
        }
        for window in NSApp.windows {
            note(
                "window \(window.className) '\(window.title)' visible \(window.isVisible) key \(window.isKeyWindow)",
                in: directory)
        }
        note("settings: active \(NSApp.isActive) hidden \(NSApp.isHidden)", in: directory)
        guard let window else { throw Problem("the Settings window didn't open") }
        try await capture(name, into: directory, window: window.windowNumber)
        window.close()
        try await Task.sleep(for: .milliseconds(300))
    }

    /// stderr is lost when the app is launched through `open`, so failures land next to the images.
    private nonisolated static func log(_ line: String, in directory: URL) {
        try? Data((line + "\n").utf8).write(to: directory.appending(path: "error.txt"))
    }

    /// What the tour saw on the way, for working out a failure.
    private nonisolated static func note(_ line: String, in directory: URL) {
        let file = directory.appending(path: "tour.log")
        let before = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        try? Data((before + line + "\n").utf8).write(to: file)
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
}
