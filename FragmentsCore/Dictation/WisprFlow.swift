import Foundation
import FragmentsAction

@main
struct WisprFlow: DictationTool {
    static let name = "Wispr Flow"
    static let link = "wispr-flow://start-hands-free"

    func start() throws {
        guard let link = URL(string: WisprFlow.link) else { throw CocoaError(.featureUnsupported) }
        try openInBackground(link)
    }
}
