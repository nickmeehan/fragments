import Foundation
import FragmentsAction

/// Wispr Flow, hands-free: it listens from the moment a fragment opens and types what it hears into it. Wispr ignores
/// the link unless it's idle, so a dictation it's already doing for something else carries on. From Wispr Flow
/// 1.6.1483's own link handler, which needs Wispr running.
@main
struct WisprFlow: DictationAction {
    static let name = "Wispr Flow"
    static let link = URL(string: "wispr-flow://start-hands-free")!

    func start() throws {
        try openInBackground(WisprFlow.link)
    }
}
