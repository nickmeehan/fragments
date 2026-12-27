import Foundation
import FragmentsCore
import os

enum Shell {
    private static let log = Logger(subsystem: "tech.meehan.fragments", category: "shell")

    @discardableResult
    static func run(_ argv: [String], input: Data? = nil, timeout: TimeInterval? = nil) -> (
        status: Int32, output: String
    ) {
        assert(!Thread.isMainThread, "Shell.run waits for the program to exit")
        let process = Process()
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = ["-lc", LoginShell.command(argv)]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        let stdin = input.map { _ in Pipe() }
        if let stdin { process.standardInput = stdin }
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let read = readWhileItRuns(pipe.fileHandleForReading)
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
        let output = String(decoding: read(), as: UTF8.self)
        log.info("\(argv.joined(separator: " "), privacy: .public) → \(process.terminationStatus)")
        return (process.terminationStatus, output)
    }

    private static func readWhileItRuns(_ handle: FileHandle) -> () -> Data {
        let all = OSAllocatedUnfairLock(initialState: Data())
        let ended = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            let data = handle.readDataToEndOfFile()
            all.withLock { $0 = data }
            ended.signal()
        }
        return {
            ended.wait()
            return all.withLock { $0 }
        }
    }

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
            writing.write(input)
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
