import Foundation

public enum ActionBuild {
    public static let moduleName = "FragmentsAction"

    public static func libraryArguments(sources: [URL], into directory: URL) -> [String] {
        [
            "xcrun", "swiftc", "-O", "-parse-as-library", "-emit-library", "-static", "-module-name", moduleName,
            "-emit-module", "-emit-module-path", directory.appending(path: "\(moduleName).swiftmodule").path,
            "-o", directory.appending(path: "lib\(moduleName).a").path,
        ] + sources.map(\.path)
    }

    public static func actionArguments(sources: [URL], library: URL, program: URL) -> [String] {
        [
            "xcrun", "swiftc", "-O", "-parse-as-library", "-I", library.path, "-L", library.path,
            "-l\(moduleName)", "-o", program.path,
        ] + sources.map(\.path)
    }

    public static func stamp(compiler: String, sources: [String]) -> String {
        ([compiler] + sources).joined(separator: "\n\u{1F}\n")
    }

    public static func manifest(in output: String) -> Manifest? {
        decode(Manifest.self, in: output)
    }

    public static func session(in output: String) -> Session? {
        decode(LaunchResult.self, in: output)?.session
    }

    public static func titles(in output: String) -> [String: String?]? {
        decode(TitlesResult.self, in: output)?.titles
    }

    public static func states(in output: String) -> [String: Report?]? {
        decode(StatesResult.self, in: output)?.states
    }

    private static func decode<T: Decodable>(_ type: T.Type, in output: String) -> T? {
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}"), start < end else {
            return nil
        }
        return try? ActionWire.decoder.decode(T.self, from: Data(output[start...end].utf8))
    }
}
