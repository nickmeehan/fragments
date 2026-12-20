import Foundation
import FragmentsCore
import os

/// Runs an argv through a login shell so xcrun, the actions and whatever they call resolve from the user's real PATH.
enum Shell {
    private static let log = Logger(subsystem: "tech.meehan.fragments", category: "shell")

    /// `input`, when given, goes to the program's stdin. After `timeout` seconds the program is stopped and the
    /// status is -2. Blocks: call it off the main thread for anything slow.
    @discardableResult
    static func run(_ argv: [String], input: Data? = nil, timeout: TimeInterval? = nil) -> (
        status: Int32, output: String
    ) {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-lc", LoginShell.command(argv)]
        let pipe = Pipe()  // ponytail: blocks on >64KB of output; these commands print a screenful at most.
        process.standardOutput = pipe
        process.standardError = pipe
        let stdin = input.map { _ in Pipe() }
        if let stdin { process.standardInput = stdin }
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        if let stdin, let input {
            stdin.fileHandleForWriting.write(input)
            try? stdin.fileHandleForWriting.close()
        }
        if let timeout {
            let deadline = Date.now.addingTimeInterval(timeout)
            while process.isRunning, Date.now < deadline { Thread.sleep(forTimeInterval: 0.05) }
            if process.isRunning {
                process.terminate()
                process.waitUntilExit()
                log.info("\(argv.joined(separator: " "), privacy: .public) → stopped after \(timeout)s")
                return (-2, "It was still running after \(Int(timeout)) seconds, so Fragments stopped it.")
            }
        }
        process.waitUntilExit()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        log.info("\(argv.joined(separator: " "), privacy: .public) → \(process.terminationStatus)")
        return (process.terminationStatus, output)
    }

    /// Starts `argv` for as long as it runs, in the login shell's place so stopping the process stops the program.
    /// `input` goes to its stdin; `line` gets each line it prints, off the main thread; `ended` follows its last line.
    /// Nil when it couldn't start.
    static func stream(
        _ argv: [String], input: Data, line: @escaping @Sendable (String) -> Void,
        ended: @escaping @Sendable () -> Void
    ) -> Process? {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-lc", LoginShell.command(argv, replacingShell: true)]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        let stdin = Pipe()
        process.standardInput = stdin
        do {
            try process.run()
        } catch {
            log.info(
                "\(argv.joined(separator: " "), privacy: .public) → \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let writing = stdin.fileHandleForWriting
        let reading = output.fileHandleForReading
        let command = argv.joined(separator: " ")
        Task.detached(priority: .utility) {
            writing.write(input)  // here, not on the caller's thread: a long input waits until the program reads it
            try? writing.close()
            var last = ""
            do {
                for try await text in reading.bytes.lines {
                    last = text
                    line(text)
                }
            } catch {
                last = "\(error)"
            }
            Shell.log.info("\(command, privacy: .public) → ended after: \(last)")
            ended()
        }
        return process
    }
}
