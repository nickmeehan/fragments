import Foundation

public struct Crash: Equatable, Sendable {
    struct Frame: Equatable, Sendable {
        var image: String?
        var address: UInt64
        var imageAddress: UInt64?
        var symbol: String?
        var symbolAddress: UInt64?
        var inApp: Bool
    }

    struct Image: Equatable, Sendable {
        var name: String
        var uuid: String
        var address: UInt64
        var size: UInt64
        var arch: String?
    }

    var type: String
    var value: String
    var mechanism: String
    var version: String
    var system: String
    var time: Date?
    var frames: [Frame]
    var images: [Image]

    static let frameLimit = 100
    static let unreleasedVersion = "0.1.0"

    init?(report: String, bundleID: String) {
        let lines = report.split(separator: "\n", maxSplits: 1)
        let decoder = JSONDecoder()
        guard lines.count == 2,
            let header = try? decoder.decode(Header.self, from: Data(lines[0].utf8)), header.bugType == "309",
            let body = try? decoder.decode(Body.self, from: Data(lines[1].utf8)),
            (header.bundleID ?? body.bundleInfo?.identifier) == bundleID
        else { return nil }
        let notes = (try? decoder.decode(Notes.self, from: Data(lines[1].utf8)))?.asi ?? [:]
        let backtrace = (try? decoder.decode(Backtrace.self, from: Data(lines[1].utf8)))?.lastExceptionBacktrace
        let thrown = Crash.thrown(in: notes)
        type = thrown ?? body.exception?.type ?? "crash"
        value = [body.exception?.signal, body.exception?.subtype].compactMap { $0 }.joined(separator: ": ")
        mechanism = thrown == nil ? "signal" : "nsexception"
        version = body.bundleInfo?.version ?? header.appVersion ?? ""
        system = body.osVersion?.train.map { $0.replacingOccurrences(of: "macOS ", with: "") } ?? ""
        time = body.captureTime.flatMap(Crash.date)

        let used = body.usedImages ?? []
        let crashed = body.faultingThread.flatMap {
            body.threads?.indices.contains($0) == true ? body.threads?[$0] : nil
        }
        let stack = backtrace.flatMap { $0.isEmpty ? nil : $0 } ?? crashed?.frames ?? []
        var frames: [Frame] = []
        var images: [Image] = []
        for raw in stack.prefix(Crash.frameLimit) {
            let image = raw.imageIndex.flatMap { used.indices.contains($0) ? used[$0] : nil }
            let address = (image?.base ?? 0) &+ (raw.imageOffset ?? 0)
            frames.append(
                Frame(
                    image: image?.name, address: address, imageAddress: image?.base, symbol: raw.symbol,
                    symbolAddress: raw.symbol == nil ? nil : address &- (raw.symbolLocation ?? 0),
                    inApp: image.map { $0.identifier == bundleID || $0.name == body.procName } ?? false))
            if let image, let name = image.name, let uuid = image.uuid, let base = image.base,
                !images.contains(where: { $0.uuid == uuid })
            {
                images.append(Image(name: name, uuid: uuid, address: base, size: image.size ?? 0, arch: image.arch))
            }
        }
        self.frames = frames
        self.images = images
    }

    public static func reported(in folder: URL, since: Date?, sharing: Bool, bundleID: String) -> [Crash] {
        guard let since, sharing else { return [] }
        let files =
            (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return
            files
            .compactMap { file -> (Date, Crash)? in
                guard file.pathExtension == "ips",
                    let written = try? file.resourceValues(forKeys: [.contentModificationDateKey])
                        .contentModificationDate,
                    written > since,
                    let report = try? String(contentsOf: file, encoding: .utf8),
                    let crash = Crash(report: report, bundleID: bundleID), crash.version != unreleasedVersion
                else { return nil }
                return (written, crash)
            }
            .sorted { $0.0 < $1.0 }
            .map(\.1)
    }

    var properties: [String: Any] {
        let frames = frames.reversed().map { frame -> [String: Any] in
            var raw: [String: Any] = [
                "platform": "apple", "instruction_addr": Crash.hex(frame.address), "in_app": frame.inApp,
            ]
            raw["module"] = frame.image
            raw["image_addr"] = frame.imageAddress.map(Crash.hex)
            raw["function"] = frame.symbol
            raw["symbol_addr"] = frame.symbolAddress.map(Crash.hex)
            return raw
        }
        let exception: [String: Any] = [
            "type": type, "value": value,
            "mechanism": ["type": mechanism, "handled": false, "synthetic": false],
            "stacktrace": ["type": "raw", "frames": frames],
        ]
        let images = images.map { image -> [String: Any] in
            var debug: [String: Any] = [
                "type": "macho", "code_file": image.name, "debug_id": image.uuid,
                "image_addr": Crash.hex(image.address), "image_size": image.size,
            ]
            debug["arch"] = image.arch
            return debug
        }
        return [
            "$exception_level": "fatal", "$exception_list": [exception], "$debug_images": images,
            "$app_version": version, "$os_version": system,
        ]
    }

    static func thrown(in notes: [String: [String]]) -> String? {
        let marker = "uncaught exception '"
        for note in notes.values.joined() {
            guard let start = note.range(of: marker)?.upperBound,
                let end = note[start...].firstIndex(of: "'"), start < end
            else { continue }
            return String(note[start..<end])
        }
        return nil
    }

    static func date(_ text: String) -> Date? {
        let parts = text.split(separator: " ")
        guard parts.count == 3 else { return nil }
        let clock = parts[1].split(separator: ".", maxSplits: 1)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        guard let whole = formatter.date(from: "\(parts[0]) \(clock[0]) \(parts[2])") else { return nil }
        return whole.addingTimeInterval(clock.count == 2 ? Double("0.\(clock[1])") ?? 0 : 0)
    }

    static func hex(_ address: UInt64) -> String {
        let digits = String(address, radix: 16)
        return "0x" + String(repeating: "0", count: max(0, 16 - digits.count)) + digits
    }

    private struct Header: Decodable {
        var bugType: String?
        var bundleID: String?
        var appVersion: String?

        enum CodingKeys: String, CodingKey {
            case bugType = "bug_type"
            case bundleID
            case appVersion = "app_version"
        }
    }

    private struct Body: Decodable {
        struct Exception: Decodable {
            var type: String?
            var signal: String?
            var subtype: String?
        }
        struct Thread: Decodable {
            var frames: [RawFrame]?
        }
        struct UsedImage: Decodable {
            var name: String?
            var uuid: String?
            var base: UInt64?
            var size: UInt64?
            var arch: String?
            var identifier: String?

            enum CodingKeys: String, CodingKey {
                case name, uuid, base, size, arch
                case identifier = "CFBundleIdentifier"
            }
        }
        struct OS: Decodable {
            var train: String?
        }
        struct BundleInfo: Decodable {
            var version: String?
            var identifier: String?

            enum CodingKeys: String, CodingKey {
                case version = "CFBundleShortVersionString"
                case identifier = "CFBundleIdentifier"
            }
        }

        var exception: Exception?
        var faultingThread: Int?
        var threads: [Thread]?
        var usedImages: [UsedImage]?
        var osVersion: OS?
        var bundleInfo: BundleInfo?
        var captureTime: String?
        var procName: String?
    }

    private struct Notes: Decodable {
        var asi: [String: [String]]?
    }

    private struct Backtrace: Decodable {
        var lastExceptionBacktrace: [RawFrame]?
    }

    private struct RawFrame: Decodable {
        var imageIndex: Int?
        var imageOffset: UInt64?
        var symbol: String?
        var symbolLocation: UInt64?
    }
}
