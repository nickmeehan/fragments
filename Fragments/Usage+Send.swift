import Foundation
import FragmentsCore

extension Usage {
    private static let launch = UUID()
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = true
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    #if DEBUG
        private static let isRelease = false
    #else
        private static let isRelease = true
    #endif

    @MainActor func send() {
        guard Usage.isRelease, UserDefaults.standard.bool(forKey: Prefs.shareUsage),
            let key = Bundle.main.object(forInfoDictionaryKey: "PostHogProjectKey") as? String, !key.isEmpty
        else { return }
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let capture = request(
            key: key, launch: Usage.launch, version: version,
            system: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)")
        Task { _ = try? await Usage.session.data(for: capture) }
    }

    @MainActor static func dropWaitingIfSharingOff() {
        guard !UserDefaults.standard.bool(forKey: Prefs.shareUsage) else { return }
        Usage.session.getAllTasks { tasks in
            for task in tasks { task.cancel() }
        }
    }

    @MainActor static func sendLaunch(openedByAnUpdater: Bool, updated: Bool) {
        guard Usage.isRelease, let bundleID = Bundle.main.bundleIdentifier else { return }
        let defaults = UserDefaults.standard
        let since = defaults.object(forKey: Prefs.crashesSince) as? Date
        let sharing = defaults.bool(forKey: Prefs.shareUsage)
        defaults.set(Date.now, forKey: Prefs.crashesSince)
        for usage in Usage.onLaunch(lastLaunched: since, openedByAnUpdater: openedByAnUpdater, updated: updated) {
            usage.send()
        }
        let folder = URL.homeDirectory.appending(path: "Library/Logs/DiagnosticReports")
        Task {
            let crashes = await Task.detached(priority: .utility) {
                Crash.reported(in: folder, since: since, sharing: sharing, bundleID: bundleID)
            }.value
            for crash in crashes { Usage.crash(crash).send() }
        }
    }
}
