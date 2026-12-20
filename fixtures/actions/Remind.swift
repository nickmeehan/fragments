import Foundation
import FragmentsAction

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
