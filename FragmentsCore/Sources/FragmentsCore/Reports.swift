import Foundation

extension Report {
    public enum Sign: Sendable { case needsYou, working }

    public var sign: Sign? {
        switch state {
        case .needsYou: return .needsYou
        case .working: return .working
        case .done, .idle: return nil
        }
    }

    public var words: String? {
        if let because, !because.isEmpty { return because }
        switch state {
        case .needsYou: return "needs you"
        case .done: return "done"
        case .working, .idle: return nil
        }
    }
}
