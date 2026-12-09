import Foundation
import FragmentsAction

@main
struct Murmur: DictationTool {
    static let name = "Murmur"

    @Setting("Language", choices: ["English", "Français", "Deutsch"]) var language: String?

    func start() throws {
        try openInBackground(URL(string: "murmur://listen")!)
    }
}
