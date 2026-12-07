import Foundation

/// Something to do with a captured thought, chosen by a chord in the capture panel. Write one as a type with
/// `@main` that conforms to `OpenAction`, `RunAction` or `LaunchAction`; the protocol is its interaction type. Fragments compiles
/// the folder it lives in and runs it as its own program, so a crash or a hang stays in the action.
public protocol Action {
    /// What the capture footer shows beside the chord: `⌘⌥↩ Cowork`.
    static var name: String { get }
    /// The key that sends a thought here: any key held with ⌘. Settings can rebind it.
    static var chord: Chord { get }
    /// The SF Symbol drawn beside it in ⌘K and ⌘, Actions, and on the list rows of what a launch started: `terminal`.
    /// Leave it out for its kind's (`ActionType.icon`). A name macOS doesn't have draws nothing.
    static var icon: String { get }
    init()
}

/// Hands the thought to another app by link. The library opens the link; nothing comes back to Fragments.
public protocol OpenAction: Action {
    func link(for fragment: Fragment) throws -> URL
}

/// Does something with the thought and is done.
public protocol RunAction: Action {
    func run(_ fragment: Fragment) throws
}

/// Starts something to come back to. The chord calls `start`; ↩ on the fragment's row in the list calls `attach` with
/// the session `start` returned, which Fragments keeps in the fragment's file; ⌘D, which trashes the fragment, calls
/// `end`.
public protocol LaunchAction: Action {
    static var appBundleID: String { get }
    static var startBringsAppForward: Bool { get }
    func start(_ fragment: Fragment) throws -> Session
    /// Returns the session to keep: the same one, or the one it opened in its place.
    func attach(_ fragment: Fragment, to session: Session) throws -> Session
    /// t in the list gave the fragment a new title, or took it away. Does nothing unless you write it.
    func retitle(_ fragment: Fragment, in session: Session) throws
    /// The list opened: by fragment id, the title each one's session has now, nil for one with no name of its own.
    /// Leave out any you can't tell about; Fragments saves the titles that changed. Nothing unless you write it.
    func titles(of fragments: [Fragment]) throws -> [Fragment.ID: String?]
    /// ⌘D put the fragment in the Trash: stop what `start` began, so nothing is left running for a thought that's
    /// gone. The fragment can come back out of the Trash, so leave what `attach` needs to open it again. Does nothing
    /// unless you write it.
    func end(_ fragment: Fragment, in session: Session) throws
}

extension LaunchAction {
    public static var appBundleID: String { "" }
    public static var startBringsAppForward: Bool { false }
    public func retitle(_ fragment: Fragment, in session: Session) throws {}
    public func titles(of fragments: [Fragment]) throws -> [Fragment.ID: String?] { [:] }
    public func end(_ fragment: Fragment, in session: Session) throws {}
}

/// Starts a dictation tool as a fragment opens, so you can talk instead of type: what the tool hears lands in the
/// fragment. It takes no chord, and ⌘, keeps one on at a time. Write one as a type with `@main` in a file of its own
/// in `~/.fragments/dictation/`, apart from the actions; Fragments compiles it and runs it as its own program.
public protocol DictationTool {
    /// What ⌘, shows: `Wispr Flow`.
    static var name: String { get }
    /// The SF Symbol drawn beside it in ⌘,. Leave it out for a microphone.
    static var icon: String { get }
    init()
    /// The panel is up and its editor has focus: start listening, and return. Fragments doesn't wait for the words.
    func start() throws
}

extension DictationTool {
    public static var icon: String { ActionType.dictation.icon }

    public static func main() {
        ActionProgram.finish {
            try ActionProgram.respond(
                to: CommandLine.arguments.dropFirst().first,
                input: { FileHandle.standardInput.readDataToEndOfFile() }, as: Self.self)
        }
    }

    /// Opens a link without bringing its app forward, so the editor keeps focus and the tool types into it.
    public func openInBackground(_ url: URL) throws {
        try ActionProgram.open(url, background: true)
    }
}

/// A key combination written the way Settings writes hotkeys: `cmd+option+return`, `cmd+r`, `cmd+1`.
/// Fragments checks it when it loads the action, so a typo shows up in its Actions view rather than here.
public struct Chord: Equatable, Sendable, ExpressibleByStringLiteral {
    public let rawValue: String

    public init(stringLiteral value: String) {
        rawValue = value
    }
}

/// The interaction types, as the manifest names them.
public enum ActionType: String, Codable, Sendable {
    case open, run, launch, dictation

    /// The icon of an action of this kind that names none: out of the app, done in a flash, back to it with ↩, or
    /// listening.
    public var icon: String {
        switch self {
        case .open: "arrow.up.forward.app"
        case .run: "bolt"
        case .launch: "arrow.uturn.backward.square"
        case .dictation: "mic"
        }
    }
}

// MARK: Entry points

extension OpenAction {
    public static var icon: String { ActionType.open.icon }

    public static func main() {
        ActionProgram.main(Self.self, type: .open) { action, _, fragment in
            try ActionProgram.open(action.link(for: fragment))
            return nil
        }
    }
}

extension RunAction {
    public static var icon: String { ActionType.run.icon }

    public static func main() {
        ActionProgram.main(Self.self, type: .run) { action, _, fragment in
            try action.run(fragment)
            return nil
        }
    }
}

extension LaunchAction {
    public static var icon: String { ActionType.launch.icon }

    public static func main() {
        ActionProgram.main(Self.self, type: .launch, titles: ActionProgram.titles) { action, verb, fragment in
            try ActionProgram.launch(action, verb, fragment)
        }
    }
}

extension String {
    /// Escaped for a URL query: everything but RFC 3986's unreserved characters, so a `+` or `&` in a thought
    /// arrives intact however the receiving app decodes its query.
    public var queryEscaped: String {
        addingPercentEncoding(withAllowedCharacters: .unreserved) ?? ""
    }
}

extension CharacterSet {
    /// RFC 3986's unreserved characters: the only ones every query decoder leaves alone.
    fileprivate static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
}
