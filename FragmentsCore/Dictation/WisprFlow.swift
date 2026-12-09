import Foundation
import FragmentsAction

@main
struct WisprFlow: DictationTool {
    static let name = "Wispr Flow"
    static let link = URL(string: "wispr-flow://start-hands-free")!

    func start() throws {
        try openInBackground(WisprFlow.link)
    }
}
