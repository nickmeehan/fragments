import Foundation

public enum LoginShell {
    private static let rexBinDir =
        "$HOME/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/"
        + "Rex Server.app/Contents/MacOS"

    public static let pathLine =
        #"export PATH="\#(rexBinDir):$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH""#

    public static func command(_ argv: [String], replacingShell: Bool = false) -> String {
        pathLine + "; " + (replacingShell ? "exec " : "") + argv.map(\.shellQuoted).joined(separator: " ")
    }
}

extension String {
    public var shellQuoted: String {
        "'" + replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
