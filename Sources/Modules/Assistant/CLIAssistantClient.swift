import Foundation
import OSLog
import os

/// The CLI backends speak plain text, not the tool-call wire format, so tool
/// use rides on a marker the model is asked to emit verbatim. A model that
/// ignores it simply produces a normal chat answer — the degradation is a
/// missing capability, never a broken turn. The tool list itself lives in
/// `AssistantToolbox.cliInstructions`, generated from the one registry.
enum CLIToolProtocol {
    static let marker = "<<TOOL "

    struct Call: Equatable {
        var name: String
        var argumentsJSON: String
    }

    /// Extracts a call from a model turn, if it emitted one. The marker must
    /// open the (trimmed) turn: the protocol asks for ONLY that line, and a
    /// marker buried in prose is far more likely quoted text — an email or
    /// note the model is relaying — than an intent to act.
    static func parse(_ text: String) -> Call? {
        let turn = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let call = turn.prefixMatch(of: /<<TOOL\s+([^\s{>]+)\s*(.*?)\s*>>/.dotMatchesNewlines()) else { return nil }
        return Call(name: String(call.1), argumentsJSON: call.2.isEmpty ? "{}" : String(call.2))
    }
}

/// Drives a locally installed coding CLI (`claude`, `codex`) as the chat
/// backend, so answers are covered by the user's existing subscription
/// instead of metered API credits.
///
/// Stateless by design: every turn ships the whole (already capped)
/// transcript as one prompt. CLI session resume would save tokens but adds
/// a second failure mode — stale session ids — for a chat this short.
struct CLIAssistantClient: Sendable {
    var provider: AssistantProvider
    /// Optional model override passed to the CLI.
    var model: String
    /// Decides where the CLI is found and which `PATH` it is started with.
    var commandLine: CommandLineEnvironment = .shared
    /// Seconds the CLI gets to answer before it is stopped.
    var timeLimit: TimeInterval = 180

    private static let log = Logger(subsystem: "com.dk2la.pocket", category: "assistant")

    enum CLIError: Error, LocalizedError {
        case notInstalled(String)
        /// The program itself says nobody is signed in.
        case notSignedIn
        case failed(String)
        case timedOut
        case emptyOutput

        var errorDescription: String? {
            switch self {
            case .notInstalled(let name): "\(name) CLI not found — install it and sign in"
            case .notSignedIn: "Not signed in"
            case .failed(let message): message
            case .timedOut: "The CLI did not answer in time"
            case .emptyOutput: "The CLI returned nothing"
            }
        }
    }

    // MARK: - Chat

    /// Runs one turn. `prompt` already contains the flattened transcript.
    func send(system: String, prompt: String) async throws -> String {
        let program = try await program()
        let safeMode = !Self.withoutSafeMode.withLock { $0.contains(program.executable) }
        var result = try await run(program, arguments(system: system, prompt: prompt, safeMode: safeMode))
        // `claude` before 2.1.169 does not know `--safe-mode` and refuses to
        // start. An older program still answers, just without that guard.
        if safeMode, provider == .claudeCode, result.exitCode != 0, Self.rejectsSafeMode(stderr: result.stderr) {
            Self.log.info("claude does not know --safe-mode, running without it")
            // Remembered until relaunch, so later turns start once, not twice.
            Self.withoutSafeMode.withLock { _ = $0.insert(program.executable) }
            result = try await run(program, arguments(system: system, prompt: prompt, safeMode: false))
        }
        let events = events(in: result.stdout)
        // Both CLIs write the conversation to disk under the user's home.
        // The widget is an ephemeral surface, so its own trace is removed
        // before the answer is even shown.
        discardStoredTranscript(of: events)
        let text = try answer(in: events, of: result).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw CLIError.emptyOutput }
        return text
    }

    private typealias Program = (executable: URL, path: String)

    /// Where the CLI is and the `PATH` it starts with. Looked up off the
    /// cooperative pool: the first lookup after launch waits for the login
    /// shell, which can take seconds. The shell is asked once per launch.
    private func program() async throws -> Program {
        let commandLine = commandLine
        guard let name = provider.executableName,
              let program = await Task.detached(operation: {
                  commandLine.locate(name).map { ($0, commandLine.path(for: $0)) }
              }).value
        else { throw CLIError.notInstalled(provider.executableName ?? "CLI") }
        return program
    }

    private func arguments(system: String, prompt: String, safeMode: Bool) -> [String] {
        guard provider == .claudeCode else {
            return ["exec", "--json"] + (model.isEmpty ? [] : ["--model", model]) + [system + "\n\n" + prompt]
        }
        return Self.claudeArguments(system: system, prompt: prompt, model: model, safeMode: safeMode)
    }

    static func claudeArguments(system: String, prompt: String, model: String, safeMode: Bool) -> [String] {
        var flags = [
            "-p", prompt,
            "--output-format", "json",
            "--append-system-prompt", system,
            // The widget is a chat surface: no file edits, no shell.
            "--disallowed-tools", "Bash", "Edit", "Write", "NotebookEdit", "Task",
        ]
        // Ignore project CLAUDE.md/hooks/MCP — answers must not depend on
        // whichever directory the app happens to run in.
        if safeMode { flags.append("--safe-mode") }
        if !model.isEmpty { flags += ["--model", model] }
        return flags
    }

    /// Programs found too old for `--safe-mode` since launch.
    private static let withoutSafeMode = OSAllocatedUnfairLock(initialState: Set<URL>())

    /// What a `claude` too old for `--safe-mode` prints before exiting.
    static func rejectsSafeMode(stderr: String) -> Bool {
        stderr.contains("unknown option '--safe-mode'")
    }

    /// Probe for the setup form: cheapest possible round-trip.
    func check() async throws {
        if provider == .codex { try await requireCodexSignIn() }
        _ = try await send(system: "Answer with a single word.", prompt: "Say: ok")
    }

    /// `codex exec` without a sign-in retries the network for some twenty
    /// seconds before giving up, while `codex login status` answers at once
    /// from local files. Only its plain "Not logged in" counts: an older
    /// program without the command falls through to the real request.
    private func requireCodexSignIn() async throws {
        let status = try await run(program(), ["login", "status"])
        if status.exitCode != 0, (status.stderr + status.stdout).contains("Not logged in") {
            throw CLIError.notSignedIn
        }
    }

    // MARK: - Leaving no trace

    /// Finds the session id in the CLI's own output and deletes the log it
    /// just wrote. Only the file named after that id is touched, so sessions
    /// the user started themselves are never at risk.
    private func discardStoredTranscript(of events: [[String: Any]]) {
        guard let id = Self.sessionID(in: events), !id.isEmpty else { return }
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard provider == .claudeCode else {
            return Self.removeFiles(named: id, under: home.appendingPathComponent(".codex/sessions"))
        }
        // Fast path first: Claude Code shards logs by a slug of the cwd we
        // pinned, so the file's location is deterministic. The recursive walk
        // is the fallback — for a heavy CLI user that tree holds thousands
        // of entries, too many to scan after every widget turn.
        let root = home.appendingPathComponent(".claude/projects")
        let direct = root
            .appendingPathComponent(Self.claudeProjectSlug(for: FileManager.default.temporaryDirectory))
            .appendingPathComponent("\(id).jsonl")
        if (try? FileManager.default.removeItem(at: direct)) != nil {
            Self.log.info("discarded cli transcript")
        } else {
            Self.removeFiles(named: id, under: root)
        }
    }

    /// Claude Code names a project folder by its cwd with every
    /// non-alphanumeric character replaced by "-", symlinks resolved
    /// (observed: /private/var/… → "-private-var-…").
    static func claudeProjectSlug(for directory: URL) -> String {
        var resolved = directory.resolvingSymlinksInPath().path
        // The CLI sees getcwd's "/private/var/…", but Foundation strips that
        // prefix when resolving — put it back or the slug never matches.
        for prefix in ["/var/", "/tmp/", "/etc/"] where resolved.hasPrefix(prefix) {
            resolved = "/private" + resolved
        }
        return String(resolved.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }

    private static func sessionID(in events: [[String: Any]]) -> String? {
        for event in events {
            for holder in [event, event["item"] as? [String: Any] ?? [:]] {
                if let id = (holder["thread_id"] ?? holder["session_id"]) as? String { return id }
            }
        }
        return nil
    }

    /// Removes every file whose name contains `id` beneath `root`. Both CLIs
    /// shard logs into dated or slugified subfolders, so the id — a UUID —
    /// is the only reliable handle.
    private static func removeFiles(named id: String, under root: URL) {
        let manager = FileManager.default
        guard manager.fileExists(atPath: root.path),
              let walker = manager.enumerator(
                  at: root,
                  includingPropertiesForKeys: [.isRegularFileKey],
                  options: [.skipsHiddenFiles]
              )
        else { return }
        for case let url as URL in walker where url.lastPathComponent.contains(id) {
            do {
                try manager.removeItem(at: url)
                Self.log.info("discarded cli transcript")
            } catch {
                Self.log.error("could not discard cli transcript: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // MARK: - Output parsing

    /// `claude --output-format json` prints one object, `codex --json` one
    /// event per line. Anything else in the output is skipped.
    private func events(in stdout: String) -> [[String: Any]] {
        (provider == .claudeCode ? [stdout[...]] : stdout.split(separator: "\n")).compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any]
        }
    }

    private func answer(in events: [[String: Any]], of result: ProcessResult) throws -> String {
        if provider == .claudeCode, let json = events.first {
            // `result` holds either the answer or, when is_error is set, the
            // failure text.
            let text = (json["result"] as? String) ?? ""
            if (json["is_error"] as? Bool) == true || result.exitCode != 0 {
                throw CLIError.failed(text.isEmpty ? Self.failureText(result) : text)
            }
            return text
        }
        guard result.exitCode == 0 else { throw CLIError.failed(Self.failureText(result)) }
        guard provider == .codex else { return result.stdout }
        // The answer is the last agent message. Shapes differ between
        // versions, so this walks for a text-bearing agent event and falls
        // back to raw stdout.
        if let text = events.lazy.reversed().compactMap(Self.agentText).first, !text.isEmpty { return text }
        Self.log.info("codex: no JSON event matched, using raw stdout")
        return result.stdout
    }

    /// Finds an assistant-authored text payload in one Codex event.
    private static func agentText(in json: [String: Any]) -> String? {
        let type = (json["type"] as? String ?? "").lowercased()
        if type.contains("error"), let message = json["message"] as? String {
            return message
        }
        let item = (json["item"] as? [String: Any]) ?? (json["msg"] as? [String: Any]) ?? json
        let itemType = (item["type"] as? String ?? type).lowercased()
        guard itemType.contains("agent") || itemType.contains("assistant") || itemType.contains("message") else {
            return nil
        }
        for key in ["text", "message", "content"] {
            if let text = item[key] as? String, !text.isEmpty { return text }
        }
        if let blocks = item["content"] as? [[String: Any]] {
            let joined = blocks.compactMap { $0["text"] as? String }.joined()
            if !joined.isEmpty { return joined }
        }
        return nil
    }

    private static func failureText(_ result: ProcessResult) -> String {
        let stderr = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        let stdout = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        let detail = stderr.isEmpty ? stdout : stderr
        return detail.isEmpty ? "exit code \(result.exitCode)" : String(detail.prefix(300))
    }

    // MARK: - Process plumbing

    struct ProcessResult: Sendable {
        var exitCode: Int32
        var stdout: String
        var stderr: String
    }

    /// Runs to completion off the main actor. No termination handler: a
    /// blocking wait on a detached thread keeps every Apple callback out of
    /// an isolated context.
    private func run(_ program: Program, _ arguments: [String]) async throws -> ProcessResult {
        let timeLimit = timeLimit
        return try await withCheckedThrowingContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(with: Result { try Self.runBlocking(program, arguments, timeLimit: timeLimit) })
            }
        }
    }

    private static func runBlocking(_ program: Program, _ arguments: [String], timeLimit: TimeInterval) throws -> ProcessResult {
        let process = Process()
        process.executableURL = program.executable
        process.arguments = arguments
        // Neutral working directory: never inherit a project context.
        process.currentDirectoryURL = FileManager.default.temporaryDirectory
        var environment = ProcessInfo.processInfo.environment
        environment["CLAUDE_CODE_ENTRYPOINT"] = "pocket"
        // The person's real PATH, not the short one Finder gives an app:
        // an npm-installed CLI needs it to find `node`.
        environment["PATH"] = program.path
        process.environment = environment

        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        try process.run()
        let finished = DispatchGroup()
        finished.enter()
        let isLate = OSAllocatedUnfairLock(initialState: false)
        let queue = DispatchQueue.global(qos: .userInitiated)
        // Wall time: a Mac that slept through the limit has waited it out.
        let stop = DispatchSource.makeTimerSource(queue: queue)
        stop.schedule(wallDeadline: .now() + timeLimit)
        stop.setEventHandler {
            isLate.withLock { $0 = true }
            process.terminate()
            // A child that ignores SIGTERM keeps its pipes open and this
            // thread blocked forever. SIGKILL cannot be ignored.
            if finished.wait(timeout: .now() + 3) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        stop.resume()
        // Drain both pipes before waiting, and drain them at the same time:
        // a full pipe buffer (64 KB) blocks the child, and reading stdout to
        // EOF first would never return for a child stuck writing to stderr.
        // `drained` orders these writes before the reads below.
        nonisolated(unsafe) var (stdout, stderr) = (Data(), Data())
        let drained = DispatchGroup()
        queue.async(group: drained) { stdout = out.fileHandleForReading.readDataToEndOfFile() }
        queue.async(group: drained) { stderr = err.fileHandleForReading.readDataToEndOfFile() }
        drained.wait()
        // On the thread that started the child: anywhere else this can miss
        // the exit and never return.
        process.waitUntilExit()
        finished.leave()
        stop.cancel()
        guard !isLate.withLock({ $0 }) else { throw CLIError.timedOut }
        let texts = [stdout, stderr].map { String(decoding: $0, as: UTF8.self) }
        return ProcessResult(exitCode: process.terminationStatus, stdout: texts[0], stderr: texts[1])
    }
}
