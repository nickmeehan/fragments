import Foundation
import FragmentsAction

/// A run action with one setting of each kind, and two with nothing of their own to show (a text with no placeholder,
/// a choice whose default is empty), so the renders show every row the settings view can draw. Renders never run it.
@main
struct Remind: RunAction {
    static let name = "Remind"
    static let chord: Chord = "cmd+r"

    @Setting("List", placeholder: "Inbox") var list: String?
    @Setting("Folder", kind: .folder) var folder = "~/Notes"
    @Setting("When", choices: ["today", "tomorrow", "next week"]) var when: String?
    @Setting("Notify when done") var notify = false
    @Setting("Note") var note: String?
    @Setting("Sound", choices: ["chime", "bell"]) var sound = ""

    func run(_ fragment: Fragment) throws {}
}
