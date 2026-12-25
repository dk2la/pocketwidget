import Foundation
import OSLog

/// What one tool run produced. Typed, because sniffing an "Error:" prefix
/// would break the moment a tool result legitimately starts with that word.
/// Thrown by an argument that is missing or unusable.
struct ToolOutcome: Error, ExpressibleByStringInterpolation {
    var text: String
    var isError = false
    /// Set by `run_playbook`: the playbook waits for the user's confirmation
    /// instead of running — a playbook can close every open app.
    var playbookToConfirm: Playbook?

    init(text: String, isError: Bool = false, playbookToConfirm: Playbook? = nil) {
        (self.text, self.isError, self.playbookToConfirm) = (text, isError, playbookToConfirm)
    }

    init(stringLiteral text: String) {
        self.init(text: text)
    }

    static func failure(_ text: String) -> ToolOutcome {
        ToolOutcome(text: text, isError: true)
    }
}

/// The arguments a model sent with a call; anything but a JSON object
/// counts as none.
struct ToolArguments {
    private let values: [String: Any]

    init(json: String) {
        values = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [String: Any] ?? [:]
    }

    /// A required string, trimmed; missing or blank is a failure.
    func text(_ key: String) throws -> String {
        let value = string(key).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { throw ToolOutcome.failure("'\(key)' is required.") }
        return value
    }

    /// A string as sent; empty when missing.
    func string(_ key: String) -> String {
        values[key] as? String ?? ""
    }

    /// Models send numbers as Int, Double or even quoted strings.
    func number(_ key: String) -> Double? {
        values[key] as? Double ?? Double(string(key))
    }

    /// The values alone, for the transcript: `25`, `"Focus", 60`.
    var label: String {
        values.sorted { $0.key < $1.key }.map { _, value in
            switch value {
            case let text as String: text.count > 40 ? "\"\(text.prefix(40))…\"" : "\"\(text)\""
            case let number as Double where number == number.rounded(): String(Int(number))
            default: "\(value)"
            }
        }
        .joined(separator: ", ")
    }
}

/// The assistant's hands: a fixed registry of tools executed on the main
/// actor against the live module services. One `tools` table holds what each
/// tool does and feeds both wire formats — the OpenAI function schema and
/// the CLI prose list — so a new tool cannot ship in one and silently miss
/// the other.
@MainActor
final class AssistantToolbox {
    // The toolbox is owned by AssistantService inside ModuleServices, so a
    // strong back-reference would cycle.
    private unowned let services: ModuleServices
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "assistant")

    init(services: ModuleServices) {
        self.services = services
    }

    /// Runs one tool.
    func execute(name: String, arguments: ToolArguments) -> ToolOutcome {
        log.info("tool \(name, privacy: .public)")
        guard let tool = Self.tools.first(where: { $0.name == name }) else { return .failure("Unknown tool \"\(name)\".") }
        do {
            return try tool.run(services, arguments)
        } catch {
            return error as? ToolOutcome ?? .failure(error.localizedDescription)
        }
    }

    /// The confirmed half of `run_playbook`.
    func runPlaybook(_ playbook: Playbook) {
        log.info("tool run_playbook confirmed")
        services.playbookRunner.run(playbook)
    }

    // MARK: - Registry

    private struct Tool {
        var name: String
        var description: String
        /// Example arguments shown to CLI-backed models, e.g. `{"minutes": 25}`.
        var example = "{}"
        var parameters: [String: [String: String]] = [:]
        /// Parameters the model may leave out.
        var optional: Set<String> = []
        var run: @MainActor (ModuleServices, ToolArguments) throws -> ToolOutcome
    }

    private static func string(_ description: String) -> [String: String] {
        ["type": "string", "description": description]
    }

    private static func number(_ description: String) -> [String: String] {
        ["type": "number", "description": description]
    }

    /// OpenAI function-calling declarations for the HTTP backend.
    static let declarations: [[String: Any & Sendable]] = tools.map { tool in
        let schema: [String: Any & Sendable] = [
            "type": "object",
            "properties": tool.parameters,
            "required": tool.parameters.keys.filter { !tool.optional.contains($0) }.sorted(),
        ]
        let function: [String: Any & Sendable] = [
            "name": tool.name,
            "description": tool.description,
            "parameters": schema,
        ]
        return ["type": "function", "function": function]
    }

    /// Prose tool list for the CLI backends, which speak plain text and use
    /// the `CLIToolProtocol` marker instead of the tool-calling wire format.
    static let cliInstructions = """
        To act on the widget, reply with ONLY this one line and nothing else:
        \(CLIToolProtocol.marker)tool_name {"arg": "value"}>>
        Available tools:
        \(tools.map { "- \($0.name) \($0.example) — \($0.description)" }.joined(separator: "\n"))
        You will then receive a TOOL RESULT line; after it, answer the user in \
        prose. Never claim a tool ran unless you saw its TOOL RESULT.
        """

    private static let tools: [Tool] = [
        Tool(
            name: "set_timer",
            description: "Start a countdown timer in the widget.",
            example: #"{"minutes": 25}"#,
            parameters: ["minutes": number("Duration in minutes (1-240)")]
        ) { services, arguments in
            guard let minutes = arguments.number("minutes"), minutes > 0 else {
                return .failure("'minutes' must be a positive number.")
            }
            let clamped = min(max(minutes, 1), 240)
            let timer = services.timerService
            // setDuration/start are no-ops on a running timer: stop it first,
            // and report only what actually happened.
            timer.reset()
            timer.setDuration(clamped * 60)
            timer.start()
            return timer.isRunning ? "Timer started for \(Int(clamped)) minutes." : .failure("The timer could not be started.")
        },
        Tool(
            name: "run_playbook",
            description: "Run one of the user's playbooks (opens/arranges/closes apps, runs a shortcut, starts a timer, opens links) by name.",
            example: #"{"name": "Focus"}"#,
            parameters: ["name": string("Playbook name, exact or approximate")]
        ) { services, arguments in
            let query = try arguments.text("name")
            let all = services.playbookStore.playbooks
            guard !all.isEmpty else { return "The user has no playbooks yet." }
            guard let match = match(query, in: all, by: \.name) else {
                return "No playbook matches \"\(query)\". Available: \(all.map(\.name).joined(separator: ", "))."
            }
            // Never run silently: the service shows a Confirm/Cancel row and
            // calls `runPlaybook` only on the user's say-so.
            return ToolOutcome(
                text: "Asked the user to confirm running playbook \"\(match.name)\". Do not claim it ran.",
                playbookToConfirm: match
            )
        },
        Tool(
            name: "timer_control",
            description: "Pause, resume or stop the running timer.",
            example: #"{"action": "stop"}"#,
            parameters: ["action": string("One of: pause, resume, stop")]
        ) { services, arguments in
            let timer = services.timerService
            switch arguments.string("action").lowercased() {
            case "pause":
                guard timer.isRunning else { return "No timer is running." }
                timer.pause()
                return "Timer paused with \(Int(timer.remaining / 60)) minutes left."
            case "resume", "continue", "start":
                guard !timer.isRunning else { return "The timer is already running." }
                guard timer.remaining > 0 else { return "There is no paused timer to resume." }
                timer.start()
                return "Timer resumed, \(Int(timer.remaining / 60)) minutes left."
            case "stop", "cancel", "reset":
                guard timer.isRunning || timer.remaining != timer.duration else { return "No timer is running." }
                timer.reset()
                return "Timer stopped."
            default:
                return .failure("'action' must be pause, resume or stop.")
            }
        },
        Tool(name: "now_playing", description: "What music is currently playing.") { services, _ in
            guard let track = services.mediaCenter.track else { return "Nothing is playing." }
            return "\(track.title) — \(track.artist) (\(track.isPlaying ? "playing" : "paused"))."
        },
        Tool(
            name: "media_control",
            description: "Control music playback: play/pause toggle, next or previous track.",
            example: #"{"action": "pause"}"#,
            parameters: ["action": string("One of: play, pause, next, previous")]
        ) { services, arguments in
            let media = services.mediaCenter
            guard let track = media.track else { return "Nothing is playing." }
            switch arguments.string("action").lowercased() {
            case "play":
                guard !track.isPlaying else { return "Already playing \(track.title)." }
                media.togglePlayPause()
                return "Resumed \(track.title)."
            case "pause", "stop":
                guard track.isPlaying else { return "Already paused." }
                media.togglePlayPause()
                return "Paused \(track.title)."
            case "next", "skip":
                media.next()
                return "Skipped to the next track."
            case "previous", "back":
                media.previous()
                return "Went back to the previous track."
            default:
                return .failure("'action' must be play, pause, next or previous.")
            }
        },
        Tool(name: "today_events", description: "The user's calendar events for today.") { services, _ in
            guard services.calendarService.access == .granted else { return "Calendar access is not granted in the widget." }
            let events = services.calendarService.events(forDay: Date())
            return events.isEmpty ? "No events today." : ToolOutcome(text: lines(for: events))
        },
        Tool(
            name: "events_on",
            description: "The user's calendar events on a given date.",
            example: #"{"date": "2026-09-18"}"#,
            parameters: ["date": string("Date as YYYY-MM-DD, or 'tomorrow'")]
        ) { services, arguments in
            guard let day = parseDay(arguments.string("date")) else {
                return .failure("'date' must be YYYY-MM-DD, 'today' or 'tomorrow'.")
            }
            let events = services.calendarService.events(forDay: day)
            let dayName = dayFormatter.string(from: day)
            return events.isEmpty ? "No events on \(dayName)." : "\(dayName):\n\(lines(for: events))"
        },
        Tool(
            name: "create_event",
            description: "Create a calendar event. Asks the user to confirm before saving.",
            example: #"{"title": "Dentist", "start": "2026-09-18T15:00", "minutes": 60}"#,
            parameters: [
                "title": string("Event title"),
                "start": string("Start as YYYY-MM-DDTHH:MM in the user's local time"),
                "minutes": number("Duration in minutes (default 60)"),
            ],
            optional: ["minutes"]
        ) { services, arguments in
            let title = try arguments.text("title")
            guard let start = parseDateTime(arguments.string("start")) else {
                return .failure("'start' must be YYYY-MM-DDTHH:MM.")
            }
            let calendar = services.calendarService
            guard calendar.access == .granted else { return "Calendar access is not granted in the widget." }
            guard let calendarID = calendar.defaultCalendarIdentifier else { return "No writable calendar is available." }
            let minutes = min(max(arguments.number("minutes") ?? 60, 5), 24 * 60)
            // Writing to the user's calendar is not something a model does
            // silently: the form opens prefilled and the user presses Save.
            calendar.pendingDraft = EventDraft(
                title: title,
                calendarIdentifier: calendarID,
                start: start,
                end: start.addingTimeInterval(minutes * 60)
            )
            calendar.startCreating(on: start)
            // Bring the calendar module forward so the form is actually seen.
            requestModule(.calendar)
            let when = dateTimeFormatter.string(from: start)
            return "Opened a new event \"\(title)\" at \(when) for the user to confirm. Do not claim it is saved."
        },
        Tool(
            name: "create_note",
            description: "Save a note to the user's notes folder.",
            example: #"{"text": "buy milk"}"#,
            parameters: ["text": string("Note text; the first line becomes the title")]
        ) { services, arguments in
            services.notesStore.quickCapture(try arguments.text("text"))
            return "Note saved."
        },
        Tool(name: "unread_email_count", description: "How many unread emails the user has.") { services, _ in
            "\(try mail(services).unreadCount) unread emails."
        },
        Tool(name: "unread_emails", description: "The newest unread emails: sender, subject, time.") { services, _ in
            let unread = try mail(services).cachedMessages.filter(\.isUnread).prefix(10)
            return unread.isEmpty ? "No unread emails." : ToolOutcome(text: unread.map(describe).joined(separator: "\n"))
        },
        Tool(
            name: "search_email",
            description: "Search the user's mail by sender or subject; also opens the search in the Mail module.",
            example: #"{"query": "invoice"}"#,
            parameters: ["query": string("Words to look for in sender or subject")]
        ) { services, arguments in
            let mail = try mail(services)
            let query = try arguments.text("query")
            let hits = matches(query, in: mail.cachedMessages).prefix(10)
            mail.search(query)
            requestModule(.email)
            if hits.isEmpty {
                return "Nothing cached matches \"\(query)\"; a server search is running in the Mail module."
            }
            return "Matches for \"\(query)\" (server search also opened in Mail):\n\(hits.map(describe).joined(separator: "\n"))"
        },
        Tool(
            name: "open_email",
            description: "Open an email in the widget by sender or subject.",
            example: #"{"query": "Frank invitation"}"#,
            parameters: ["query": string("Sender or subject words identifying the message")]
        ) { services, arguments in
            let mail = try mail(services)
            let query = try arguments.text("query")
            guard let match = matches(query, in: mail.cachedMessages).first else { return "No email matches \"\(query)\"." }
            mail.open(match)
            requestModule(.email)
            return "Opened: \(describe(match))"
        },
        Tool(
            name: "open_note",
            description: "Open one of the user's notes by title.",
            example: #"{"title": "Meeting notes"}"#,
            parameters: ["title": string("Note title, exact or approximate")]
        ) { services, arguments in
            let title = try arguments.text("title")
            let store = services.notesStore
            guard let match = match(title, in: store.notes, by: \.title) else {
                let names = store.notes.prefix(10).map(\.title).joined(separator: ", ")
                return names.isEmpty ? "There are no notes yet." : "No note matches \"\(title)\". Notes: \(names)."
            }
            store.open(match)
            requestModule(.notes)
            return "Opened note \"\(match.title)\"."
        },
        Tool(
            name: "append_note",
            description: "Append text to the note that is open in the widget (or save it as a new note if none is open).",
            example: #"{"text": "- call the dentist"}"#,
            parameters: ["text": string("Text to add at the end")]
        ) { services, arguments in
            let text = try arguments.text("text")
            let notes = services.notesStore
            guard let open = notes.openNote else {
                notes.quickCapture(text)
                return "No note was open; saved the text as a new note."
            }
            notes.editorText += (notes.editorText.isEmpty || notes.editorText.hasSuffix("\n") ? "" : "\n") + text
            notes.editorChanged()
            return "Added to \"\(open.title)\"."
        },
        Tool(name: "list_playbooks", description: "The user's playbooks and what each one does.") { services, _ in
            let lines = services.playbookStore.playbooks.map { playbook in
                let steps = playbook.summaryLines.joined(separator: ", ")
                return "- \(playbook.name): \(steps.isEmpty ? "does nothing yet" : steps)"
            }
            return lines.isEmpty ? "The user has no playbooks yet." : ToolOutcome(text: lines.joined(separator: "\n"))
        },
    ]

    // MARK: - Helpers

    /// Mail, once an account is set up.
    private static func mail(_ services: ModuleServices) throws -> EmailService {
        guard services.emailService.config != nil else { throw ToolOutcome(text: "Mail is not set up in the widget.") }
        return services.emailService
    }

    /// The item with this name, else the first whose name contains it.
    private static func match<Item>(_ query: String, in items: [Item], by name: (Item) -> String) -> Item? {
        items.first { name($0).caseInsensitiveCompare(query) == .orderedSame }
            ?? items.first { name($0).range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// "Frank Greeff — Invitation: … (Tue 15:00)".
    private static func describe(_ message: EmailMessage) -> String {
        let when = dateTimeFormatter.string(from: message.date)
        let subject = message.subject.isEmpty ? "(no subject)" : message.subject
        return "\(message.isUnread ? "• " : "")\(message.fromName) — \(subject) (\(when))"
    }

    /// Every word of the query must appear in the sender or the subject.
    private static func matches(_ query: String, in messages: [EmailMessage]) -> [EmailMessage] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        return messages.filter { message in
            let haystack = (message.fromName + " " + message.fromAddress + " " + message.subject).lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    private static let dayFormatter = DateFormatter(template: "EEEE d MMMM")

    private static let dateTimeFormatter = DateFormatter(template: "EEE d MMM HH:mm")

    /// "today", "tomorrow", "yesterday" or YYYY-MM-DD → local midnight.
    private static func parseDay(_ text: String) -> Date? {
        let calendar = Calendar.current
        switch text.trimmingCharacters(in: .whitespaces).lowercased() {
        case "today": return calendar.startOfDay(for: Date())
        case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))
        case "yesterday": return calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date()))
        default:
            let parts = text.split(separator: "-").compactMap { Int($0) }
            guard parts.count == 3 else { return nil }
            return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
        }
    }

    /// YYYY-MM-DDTHH:MM (or with a space) in local time.
    private static func parseDateTime(_ text: String) -> Date? {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "T")
        let halves = cleaned.split(separator: "T", maxSplits: 1).map(String.init)
        guard halves.count == 2, let day = parseDay(halves[0]) else { return nil }
        let time = halves[1].split(separator: ":").compactMap { Int($0) }
        guard time.count >= 2 else { return nil }
        return Calendar.current.date(bySettingHour: time[0], minute: time[1], second: 0, of: day)
    }

    private static func lines(for events: [CalendarEvent]) -> String {
        events.map { event in
            event.isAllDay
                ? "all day — \(event.title)"
                : "\(eventTimeFormatter.string(from: event.start))–\(eventTimeFormatter.string(from: event.end)) \(event.title)"
        }
        .joined(separator: "\n")
    }

    private static let eventTimeFormatter = DateFormatter(format: "HH:mm")
}
