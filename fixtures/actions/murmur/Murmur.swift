import Foundation
import FragmentsAction

/// A dictation tool of yours with one setting, so the renders show one beside the bundled Wispr Flow. Murmur is made
/// up, and renders never run it.
@main
struct Murmur: DictationAction {
    static let name = "Murmur"

    @Setting("Language", choices: ["English", "Français", "Deutsch"]) var language: String?

    func start() throws {
        try openInBackground(URL(string: "murmur://listen")!)
    }
}
