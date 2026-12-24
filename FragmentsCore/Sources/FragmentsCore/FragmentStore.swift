import Foundation

public struct FragmentStore: Sendable {
    public let directory: URL
    public var trashItem: @Sendable (URL) throws -> Void = {
        #if canImport(Darwin)
            try FileManager.default.trashItem(at: $0, resultingItemURL: nil)
        #else
            throw CocoaError(.featureUnsupported, userInfo: [NSURLErrorKey: $0])
        #endif
    }

    public init(directory: URL) {
        self.directory = directory
    }

    public func url(for fragment: Fragment) -> URL {
        directory.appending(path: "\(fragment.id).md")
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

    public func save(_ fragment: Fragment) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try fragment.markdown.write(to: url(for: fragment), atomically: true, encoding: .utf8)
    }

    public func trash(_ fragment: Fragment) throws {
        try trashItem(url(for: fragment))
    }
}
