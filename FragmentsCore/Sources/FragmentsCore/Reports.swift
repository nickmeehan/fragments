import Foundation

extension Report {
    /// What a list row says about where its fragment stands: the action's words, else the state's own. Nil when it's
    /// idle with nothing to say.
    public var words: String? {
        if let because, !because.isEmpty { return because }
        switch state {
        case .working: return "working"
        case .needsYou: return "needs you"
        case .done: return "done"
        case .idle: return nil
        }
    }
}
