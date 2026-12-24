import Foundation
import Testing

@testable import FragmentsCore

@Suite struct UsageTests {
    private let launch = UUID(uuidString: "6F9619FF-8B86-D011-B42D-00C04FC964FF")!
    private let date = Date(timeIntervalSince1970: 1_797_000_000.125)

    private func body(_ usage: Usage) throws -> [String: Any] {
        let request = usage.request(key: "phc_test", launch: launch, version: "0.9.0", system: "15.1.0", at: date)
        let data = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func event(_ usage: Usage) throws -> [String: Any] {
        let batch = try #require(try body(usage)["batch"] as? [[String: Any]])
        #expect(batch.count == 1)
        return try #require(batch.first)
    }

    @Test func anEventGoesToPostHogsUSCloudWithItsHeaders() throws {
        let request = Usage.fragmentCreate(.launch).request(
            key: "phc_test", launch: launch, version: "0.9.0", system: "15.1.0", at: date)
        #expect(request.url?.absoluteString == "https://us.i.posthog.com/i/v1/analytics/events")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer phc_test")
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Fragments/0.9.0")
        #expect(request.value(forHTTPHeaderField: "PostHog-Sdk-Info") == "fragments/0.9.0")
        #expect(request.value(forHTTPHeaderField: "PostHog-Attempt") == "1")
        #expect(request.value(forHTTPHeaderField: "PostHog-Request-Timestamp") == "2026-12-11T14:40:00.125Z")
        let id = try #require(request.value(forHTTPHeaderField: "PostHog-Request-Id"))
        #expect(UUID(uuidString: id) != nil)
    }

    @Test func anEventSaysOnlyWhatItCounts() throws {
        #expect(try body(.fragmentCreate(.launch))["created_at"] as? String == "2026-12-11T14:40:00.125Z")
        let event = try event(.fragmentCreate(.launch))
        #expect(Set(event.keys) == ["event", "uuid", "distinct_id", "timestamp", "options", "properties"])
        #expect(event["event"] as? String == "fragment_create")
        #expect(event["distinct_id"] as? String == "6f9619ff-8b86-d011-b42d-00c04fc964ff")
        #expect(event["timestamp"] as? String == "2026-12-11T14:40:00.125Z")
        #expect(
            event["options"] as? [String: Bool] == ["process_person_profile": false, "disable_skew_correction": true])
        let properties = try #require(event["properties"] as? [String: Any])
        #expect(Set(properties.keys) == ["kind", "$app_version", "$os", "$os_version", "$geoip_disable"])
        #expect(properties["kind"] as? String == "launch")
        #expect(properties["$app_version"] as? String == "0.9.0")
        #expect(properties["$os"] as? String == "macOS")
        #expect(properties["$os_version"] as? String == "15.1.0")
        #expect(properties["$geoip_disable"] as? Bool == true)
    }

    @Test func onlyAFragmentSaysAKind() throws {
        for (usage, name) in [
            (Usage.appInstall, "app_install"), (.appStart, "app_start"), (.appUpdate, "app_update"),
            (.sessionResume, "session_resume"),
        ] {
            let event = try event(usage)
            #expect(event["event"] as? String == name)
            #expect((event["properties"] as? [String: Any])?["kind"] == nil)
        }
    }

    @Test func onlyAMacThatNeverRanAReleaseAndWasntOpenedByAnUpdaterCountsAnInstall() {
        for (lastLaunched, openedByAnUpdater, updated, events) in [
            (nil, false, false, [Usage.appInstall, .appStart]), (nil, true, false, [.appStart]),
            (date, false, false, [.appStart]), (date, true, true, [.appStart, .appUpdate]),
        ] {
            #expect(
                Usage.onLaunch(lastLaunched: lastLaunched, openedByAnUpdater: openedByAnUpdater, updated: updated)
                    == events)
        }
    }

    @Test func eachEventHasItsOwnTimeOrderedID() throws {
        let first = try #require(try event(.appStart)["uuid"] as? String)
        let second = try #require(try event(.appStart)["uuid"] as? String)
        #expect(first != second)
        #expect(first == first.lowercased())
        let hex = first.replacingOccurrences(of: "-", with: "")
        #expect(hex.prefix(12) == String(1_797_000_000_125, radix: 16, uppercase: false).leftPadded(to: 12))
        #expect(Array(hex)[12] == "7")
        #expect("89ab".contains(Array(hex)[16]))
    }

    @Test func aFragmentSaysItsActionsKindNeverItsName() throws {
        let actions = ActionCatalog.resolve(
            [
                FoundAction(
                    id: "cowork", origin: .bundled, program: URL(filePath: "/cache/bundled/cowork/action"),
                    build: .built(Manifest(name: "Cowork", chord: "cmd+option+return", type: "open"))),
                FoundAction(
                    id: "rex", origin: .bundled, program: URL(filePath: "/cache/bundled/rex/action"),
                    build: .built(Manifest(name: "Rex", chord: "cmd+shift+return", type: "launch"))),
                FoundAction(
                    id: "rex", origin: .yours, program: URL(filePath: "/cache/yours/rex/action"),
                    build: .built(Manifest(name: "My Rex", chord: "cmd+shift+return", type: "launch"))),
                FoundAction(
                    id: "payroll-acme", origin: .yours, program: URL(filePath: "/cache/yours/payroll-acme/action"),
                    build: .built(Manifest(name: "Payroll", chord: "cmd+p", type: "run"))),
            ],
            choices: [:])
        let kinds = actions.map(Usage.Kind.init)
        #expect(kinds == [.open, .launch, .run])
        for (action, kind) in zip(actions, kinds) {
            let body = String(
                decoding: try #require(
                    Usage.fragmentCreate(kind).request(
                        key: "phc_test", launch: launch, version: "0.9.0", system: "15.1.0", at: date
                    ).httpBody), as: UTF8.self)
            #expect(!body.contains(action.id) && !body.contains(action.name), "sent \(action.id)")
        }
    }
}

@MainActor @Suite struct UsageCommandTests {
    private func model() -> AppModel {
        var store = FragmentStore(
            directory: FileManager.default.temporaryDirectory.appending(path: "fragments-usage-\(UUID())"))
        store.trashItem = { try FileManager.default.removeItem(at: $0) }
        let model = AppModel(store: store)
        model.actions = ActionCatalog.resolve(
            [
                FoundAction(
                    id: "cowork", origin: .bundled, program: URL(filePath: "/cache/bundled/cowork/action"),
                    build: .built(Manifest(name: "Cowork", chord: "cmd+option+return", type: "open"))),
                FoundAction(
                    id: "ticket", origin: .yours, program: URL(filePath: "/cache/yours/ticket/action"),
                    build: .built(Manifest(name: "Ticket", chord: "cmd+t", type: "launch"))),
            ],
            choices: [:])
        return model
    }

    @Test func keepingCountsAFragmentAndDiscardingCountsNothing() {
        let model = model()
        model.draft = "remember the milk"
        let kept = model.handle(.enter(.command))
        #expect(kept == .keep)
        #expect(kept.usage == .fragmentCreate(.note))
        model.draft = "  "
        #expect(model.handle(.enter(.command)).usage == nil)
        model.draft = "never mind"
        #expect(model.handle(.escape).usage == nil)
    }

    @Test func startingAnActionCountsAFragmentOfItsKind() {
        let model = model()
        model.draft = "plan the offsite"
        #expect(model.handle(.enter([.command, .option])).usage == .fragmentCreate(.open))
        model.draft = "fix the login bug"
        #expect(model.handle(.command(KeyCombo(modifiers: .command, key: "t"))).usage == .fragmentCreate(.launch))
    }

    @Test func goingBackToASessionCountsAResume() throws {
        let model = model()
        try model.store.save(
            Fragment(id: "20260101-000001-0000", text: "bug", action: "ticket", session: Session(id: "ENG-42")))
        model.showList()
        #expect(model.handle(.enter([])).usage == .sessionResume)
        model.showList()
        _ = model.handle(.command(AppModel.titleChord))
        model.titleDraft = "Login bug"
        guard case .retitle(let run) = model.handle(.enter([])) else {
            Issue.record("expected retitle")
            return
        }
        #expect(run.usage == nil)
        guard case .end(let ended) = model.handle(.command(AppModel.trashChord)) else {
            Issue.record("expected end")
            return
        }
        #expect(ended.usage == nil)
    }
}

extension String {
    fileprivate func leftPadded(to length: Int) -> String {
        String(repeating: "0", count: max(length - count, 0)) + self
    }
}
