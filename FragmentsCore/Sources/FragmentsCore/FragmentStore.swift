import Foundation

public struct FragmentStore: Sendable {
    public let directory: URL
    public var trashItem: @Sendable (URL) throws -> Void = {
        try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
    }

    public init(directory: URL) {
        self.directory = directory
    }

    public func url(for fragment: Fragment) -> URL {
        url(forID: fragment.id)
    }

    public func all() throws -> [Fragment] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        return try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" }
            .compactMap { try? String(contentsOf: $0, encoding: .utf8) }
            .compactMap(Fragment.init(markdown:))
            .sorted { $0.id > $1.id }
    }

    func fragment(_ id: Fragment.ID) -> Fragment? {
        (try? String(contentsOf: url(forID: id), encoding: .utf8)).flatMap(Fragment.init(markdown:))
    }

    public func save(_ fragment: Fragment) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try fragment.markdown.write(to: url(for: fragment), atomically: true, encoding: .utf8)
    }

    public func trash(_ fragment: Fragment) throws {
        try trashItem(url(for: fragment))
    }

    private func url(forID id: Fragment.ID) -> URL {
        directory.appending(path: "\(id).md")
    }
}
