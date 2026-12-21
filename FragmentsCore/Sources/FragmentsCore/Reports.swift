import Foundation

extension Report {
    /// The dot a list row shows at its right edge, after its words.
    public enum Sign: Sendable { case needsYou, working }

    /// Which dot a row shows for this report: one when its launch needs you, another while it works. Done and idle
    /// have none.
    public var sign: Sign? {
        switch state {
        case .needsYou: return .needsYou
        case .working: return .working
        case .done, .idle: return nil
        }
    }

    /// What a list row says in words about where its fragment stands: the action's words, else the state's own. Nil
    /// when it's working or idle with nothing to say: a working row's dot says it works.
    public var words: String? {
        if let because, !because.isEmpty { return because }
        switch state {
        case .needsYou: return "needs you"
        case .done: return "done"
        case .working, .idle: return nil
        }
    }
}
