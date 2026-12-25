import Foundation
import os

/// Runs AppleScript via `osascript` off the main thread. Errors surface as
/// `nil` (stderr is dropped — sources treat any failure as "no data").
///
/// The output is drained while the child runs — reading only after exit
/// would deadlock on anything above the 64 KB pipe buffer — and a hard
/// timeout kills a stuck `osascript` so callers never hang.
enum AppleScriptRunner {
    static func run(_ script: String) async -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        // Without one, `Process` reports its end to this thread's run loop,
        // which never runs, and stays around with its pipe.
        process.terminationHandler = { _ in }
        guard (try? process.run()) != nil else { return nil }

        let output: Data? = await withTimeout(seconds: 10) { resume in
            let pipe = stdout.fileHandleForReading
            DispatchQueue.global(qos: .utility).async { resume(pipe.readDataToEndOfFile()) }
        }
        guard let output else {
            process.terminate()
            return nil
        }
        let text = String(bytes: output, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }
}

/// Bridges a callback into async with a deadline: when it never comes, the
/// caller gets `nil` instead of hanging forever. Resumes exactly once.
func withTimeout<T: Sendable>(
    seconds: Double, isolation: isolated (any Actor)? = #isolation,
    _ body: (@escaping @Sendable (T?) -> Void) -> Void
) async -> T? {
    await withCheckedContinuation { continuation in
        let pending = OSAllocatedUnfairLock<CheckedContinuation<T?, Never>?>(initialState: continuation)
        let resume: @Sendable (T?) -> Void = { value in
            pending.withLock { waiting in
                defer { waiting = nil }
                return waiting
            }?.resume(returning: value)
        }
        body(resume)
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { resume(nil) }
    }
}
