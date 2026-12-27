import Foundation

public struct Update: Equatable, Sendable {
    public struct Release: Equatable, Sendable {
        public var version: String
        public var notes: [String]
    }

    public static let releasesAPI = URL(literal: "https://api.github.com/repos/nickmeehan/fragments/releases")
    static let releasesPage = URL(literal: "https://github.com/nickmeehan/fragments/releases")

    public let releases: [Release]
    public let current: String

    public var version: String { releases[0].version }

    public var zip: URL {
        Update.releasesPage.appending(path: "download/v\(version)/Fragments.zip")
    }

    public var page: URL {
        Update.releasesPage.appending(path: "tag/v\(version)")
    }

    public init?(releases json: Data, current: String) {
        struct Published: Decodable {
            var tagName: String
            var body: String?
            var draft: Bool?
            var prerelease: Bool?
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let published = try? decoder.decode([Published].self, from: json) else { return nil }
        let newer = published.compactMap { release -> Release? in
            guard release.draft != true, release.prerelease != true,
                let version = Update.version(ofTag: release.tagName), Update.isNewer(version, than: current)
            else { return nil }
            return Release(version: version, notes: Update.notes(release.body ?? ""))
        }
        guard !newer.isEmpty else { return nil }
        releases = newer.sorted { Update.isNewer($0.version, than: $1.version) }
        self.current = current
    }

    static func version(ofTag tag: String) -> String? {
        guard tag.hasPrefix("v") else { return nil }
        let version = tag.dropFirst()
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && $0.allSatisfy { ("0"..."9").contains($0) } }) else { return nil }
        return String(version)
    }

    static func isNewer(_ version: String, than other: String) -> Bool {
        let a = version.split(separator: ".").map { Int($0) ?? 0 }
        let b = other.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(a.count, b.count) {
            let x = index < a.count ? a[index] : 0
            let y = index < b.count ? b[index] : 0
            if x != y { return x > y }
        }
        return false
    }

    static func notes(_ body: String) -> [String] {
        body.split(whereSeparator: \.isNewline).compactMap { line in
            guard
                let match = String(line).wholeMatch(
                    of: /\* (?:feat|fix|perf)(?:\([^)]*\))?!?: (.+?)(?: by @\S+ in \S+)?/)
            else { return nil }
            let text = match.1
            return text.prefix(1).uppercased() + text.dropFirst()
        }
    }
}
