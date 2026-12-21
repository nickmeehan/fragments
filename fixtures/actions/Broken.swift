import Foundation
import FragmentsAction

@main
struct Broken: RunAction {
    static let name = "Broken"
    static let chord: Chord = "cmd+b"

    func run(_ fragment: Fragment) throws {
        let doesNotCompile: Int = fragment.text
    }
}
