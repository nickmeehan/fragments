import AppKit
import FragmentsCore
import Observation
import UserNotifications

@MainActor @Observable
final class Updater {
    static let shared = Updater()
    static let relaunchedByAnUpdate = "--updated"

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    private(set) var available: Update?

    var releases = ProcessInfo.processInfo.environment["FRAGMENTS_RELEASES"]

    private var current: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    func start() {
        Task {
            while true {
                await check()
                try? await Task.sleep(for: .seconds(6 * 60 * 60))
            }
        }
    }

    func check() async {
        var answer: Data?
        if let path = releases {
            answer = FileManager.default.contents(atPath: path)
        } else {
            #if !DEBUG
                var request = URLRequest(url: Update.releasesAPI)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                if let answered = try? await Updater.session.data(for: request),
                    (answered.1 as? HTTPURLResponse)?.statusCode == 200
                {
                    answer = answered.0
                }
            #endif
        }
        guard let answer else { return }
        available = Update(releases: answer, current: current)
        if let available { await announce(available) }
    }

    private func announce(_ update: Update) async {
        guard !CommandLine.arguments.contains("--snapshot"),
            UserDefaults.standard.string(forKey: Prefs.announcedUpdate) != update.version
        else { return }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert])) == true else { return }
        let content = UNMutableNotificationContent()
        content.title = "New version drop, \(update.version) is out!"
        let oneIDSoANewerUpdateReplacesTheOldNotice = "update"
        let request = UNNotificationRequest(
            identifier: oneIDSoANewerUpdateReplacesTheOldNotice, content: content, trigger: nil)
        guard (try? await center.add(request)) != nil else { return }
        UserDefaults.standard.set(update.version, forKey: Prefs.announcedUpdate)
    }

    func install(_ update: Update, model: AppModel) {
        let app = Bundle.main.bundleURL
        let isTranslocated = app.path.contains("/AppTranslocation/")
        guard !isTranslocated,
            FileManager.default.isWritableFile(atPath: app.deletingLastPathComponent().path)
        else {
            NSWorkspace.shared.open(update.page)
            model.installFailed(
                "Fragments can't replace itself where it is. Move it to Applications, or get \(update.version) "
                    + "from the release page.")
            return
        }
        Task {
            do {
                let new = try await download(update, beside: app)
                _ = try FileManager.default.replaceItemAt(app, withItemAt: new)
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.createsNewApplicationInstance = true
                configuration.arguments = ["--list", Updater.relaunchedByAnUpdate]
                _ = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
                NSApp.terminate(nil)
            } catch {
                model.installFailed("Couldn't install \(update.version): \(error.localizedDescription) ↩ tries again.")
            }
        }
    }

    private func download(_ update: Update, beside app: URL) async throws -> URL {
        let folderOnTheAppsVolumeSoTheSwapIsARename = try FileManager.default.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: app, create: true)
        let (zip, response) = try await Updater.session.download(from: update.zip)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Problem("GitHub answered \(status).") }
        let unzipped = await Task.detached {
            Shell.run(["/usr/bin/ditto", "-x", "-k", zip.path, folderOnTheAppsVolumeSoTheSwapIsARename.path])
        }.value
        guard unzipped.status == 0 else { throw Problem(unzipped.output) }
        let new = folderOnTheAppsVolumeSoTheSwapIsARename.appending(path: "Fragments.app")
        let bundle = Bundle(url: new)
        guard bundle?.bundleIdentifier == Bundle.main.bundleIdentifier,
            bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == update.version
        else { throw Problem("the download isn't Fragments \(update.version).") }
        return new
    }
}

struct Problem: LocalizedError {
    let errorDescription: String?

    init(_ description: String) {
        errorDescription = description
    }
}
