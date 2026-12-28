import Foundation
import FragmentsAction

@main
struct Cowork: LaunchAction {
    static let name = "Cowork"
    static let chord: Chord = "cmd+option+return"
    static let icon = "bubble.left.and.text.bubble.right"
    static let appBundleID = "com.anthropic.claudefordesktop"
    static let startBringsAppForward = true

    var environment = ProcessInfo.processInfo.environment

    func start(_ fragment: Fragment) throws -> Session {
        try open(Cowork.draft(for: fragment))
        return Session(id: Cowork.draftID)
    }

    func attach(_ fragment: Fragment, to session: Session) throws -> Session {
        if let task = Cowork.task(session.id) {
            try open(task)
            return session
        }
        guard let id = Cowork.taskID(startingWith: fragment.text, in: cache), let task = Cowork.task(id) else {
            try open(Cowork.draft(for: fragment))
            return session
        }
        try open(task)
        return Session(id: id)
    }
}

extension Cowork {
    struct Problem: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    static let draftID = "draft"
    private static let taskPrefix = "cse_"

    private static let escapedInJSON: Set<Character> = ["\"", "\\"]

    static func draft(for fragment: Fragment) throws -> URL {
        guard let link = URL(string: "claude://cowork/new?q=" + fragment.text.queryEscaped) else {
            throw Problem("The thought doesn't fit in a link.")
        }
        return link
    }

    static func task(_ id: String) -> URL? {
        let afterPrefix = id.utf8.dropFirst(taskPrefix.utf8.count)
        guard id.hasPrefix(taskPrefix), !afterPrefix.isEmpty, afterPrefix.allSatisfy(isAlphanumeric) else { return nil }
        return URL(string: "claude://claude.ai/cowork/" + id)
    }

    var cache: URL {
        environment["FRAGMENTS_CLAUDE_CACHE"].map { URL(filePath: $0) }
            ?? URL(filePath: NSHomeDirectory()).appending(path: "Library/Application Support/Claude/IndexedDB")
    }

    static func taskID(startingWith text: String, in folder: URL) -> String? {
        let line = text.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces) ?? ""
        let opening = String(line.prefix(40).prefix { !escapedInJSON.contains($0) })
        guard !opening.isEmpty, let utf16 = opening.data(using: .utf16LittleEndian) else { return nil }
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap {
            $0 as? URL
        }
        var best: (distance: Int, id: String)?
        for file in files ?? [] {
            guard let data = try? Data(contentsOf: file), case let ids = taskIDs(in: data), !ids.isEmpty else {
                continue
            }
            for needle in [Data(opening.utf8), utf16] {
                var from = data.startIndex
                while let found = data.range(of: needle, in: from..<data.endIndex) {
                    for (at, id) in ids {
                        let distance = abs(at - found.lowerBound)
                        if distance <= 1024, distance < best?.distance ?? .max { best = (distance, id) }
                    }
                    from = found.upperBound
                }
            }
        }
        return best?.id
    }

    static func taskIDs(in data: Data) -> [(at: Int, id: String)] {
        let prefix = Data(taskPrefix.utf8)
        var ids: [(at: Int, id: String)] = []
        var from = data.startIndex
        while let found = data.range(of: prefix, in: from..<data.endIndex) {
            var end = found.upperBound
            while end < data.endIndex, end - found.lowerBound < 128, isAlphanumeric(data[end]) { end += 1 }
            var length = end - found.lowerBound
            if found.lowerBound > data.startIndex, case let lengthPrefix = Int(data[found.lowerBound - 1]),
                (24...68).contains(lengthPrefix)
            {
                length = min(length, lengthPrefix)
            }
            if length >= 24 {
                let id = data[found.lowerBound..<found.lowerBound + length]
                ids.append((found.lowerBound, String(decoding: id, as: UTF8.self)))
            }
            from = found.upperBound
        }
        return ids
    }

    private static func isAlphanumeric(_ byte: UInt8) -> Bool {
        (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
    }

    func open(_ url: URL) throws {
        let process = Process()
        if let standIn = environment["FRAGMENTS_OPEN"] {
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = [standIn, "-g", url.absoluteString]
        } else {
            process.executableURL = URL(filePath: "/usr/bin/open")
            process.arguments = ["-g", url.absoluteString]
        }
        let errors = Pipe()
        process.standardError = errors
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let detail = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            throw Problem("The Claude app didn't open \(url.scheme ?? "")://… Is it installed?\n" + detail)
        }
    }
}
