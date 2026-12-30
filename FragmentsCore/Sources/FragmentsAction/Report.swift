import Foundation

/// Where a launched thought stands, as its action tells it. Fragments keeps the last one for each fragment and shows
/// it on the fragment's row: `because`, and a mark when it needs you.
public struct Report: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        /// Busy on its own; nothing for you yet. ⌘D won't trash the fragment until this changes.
        case working
        /// Waiting on you: a question, a permission, a failure, something due.
        case needsYou
        /// Finished what it was given.
        case done
        /// Nothing going on.
        case idle
    }

    public var state: State
    /// Why, in the few words the row shows: "asking to run git push", "due today". Nil shows the state's own word.
    public var because: String?

    public init(_ state: State, because: String? = nil) {
        self.state = state
        self.because = because
    }
}

/// A launch whose state Fragments asks for: as the list opens, and every half minute while the app runs. For a source
/// that can only be asked, like a file or a web page.
public protocol ReportsState: LaunchAction {
    /// By fragment id, where each one stands now. Leave out any you can't tell about; Fragments then shows nothing for
    /// it.
    func states(of fragments: [Fragment]) throws -> [Fragment.ID: Report]
}

/// A launch that tells Fragments when its state changes, for a source that announces changes, like an event stream.
/// Fragments runs `watch` for as long as the app runs.
public protocol WatchesState: LaunchAction {
    /// Calls `report` first with where every fragment stands, then with each change as it happens; nil takes a report
    /// back. Returns, or throws, once it can't watch any longer: Fragments starts it again.
    func watch(_ fragments: [Fragment], report: @escaping @Sendable ([Fragment.ID: Report?]) -> Void) throws
}

/// How an action tells Fragments where its fragments stand, as its manifest names it.
public enum Reporting: String, Codable, Sendable {
    /// Fragments asks: `<program> states`.
    case asked
    /// The action tells: `<program> watch` prints a line at each change.
    case told
}

/// What `states` prints, and each line `watch` prints: by fragment id, its report; null takes one back.
public struct StatesResult: Codable, Equatable, Sendable {
    public var states: [String: Report?]

    public init(states: [String: Report?]) {
        self.states = states
    }
}
