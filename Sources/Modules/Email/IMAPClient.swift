import Foundation
import OSLog

/// Minimal IMAP4rev1 client for one authenticated session: login, mailbox
/// listing and selection, unseen search, header fetch, body fetch, mark
/// seen. Connection lifetime is `MailSession`'s job — this type owns the
/// wire protocol only.
actor IMAPClient {
    private let transport: any MailLineTransport
    private var tagCounter = 0
    private let log = Logger(subsystem: "com.dk2la.pocket", category: "email")
    /// Cap for the structure-free body fetch (256 KB).
    private static let bodyByteLimit = 262_144
    /// What the server advertised: the greeting's `[CAPABILITY …]` code, an
    /// untagged `* CAPABILITY` (Gmail pushes one right after LOGIN, Dovecot
    /// puts it in the tagged OK) or the reply to an explicit CAPABILITY.
    /// nil until the server has said anything at all.
    private(set) var capabilities: Set<String>?
    /// The mailbox the last successful SELECT opened; nil before the first
    /// one (or after a SELECT the server refused, which deselects).
    private(set) var selectedMailbox: String?

    init(host: String, port: UInt16) {
        self.init(transport: TLSTransport(host: host, port: port))
    }

    /// Wire the protocol onto any transport — tests pass a scripted one.
    init(transport: any MailLineTransport) {
        self.transport = transport
    }

    // MARK: - Session

    func connect() async throws {
        try await transport.connect()
        // Server greeting: "* OK ..."
        let greeting = try await transport.readLine(timeout: .seconds(15))
        let text = String(decoding: greeting, as: UTF8.self)
        guard text.uppercased().contains("OK") else {
            throw MailError.badResponse(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        noteCapabilities(in: greeting)
    }

    var supportsIdle: Bool { capabilities?.contains("IDLE") ?? false }
    /// Gmail's IMAP extensions (X-GM-RAW search, XLIST, label semantics).
    var isGmail: Bool { capabilities?.contains("X-GM-EXT-1") ?? false }

    /// Asks explicitly — for servers whose greeting and LOGIN reply carry no
    /// capability list.
    func fetchCapabilities() async throws {
        _ = try await command("CAPABILITY")
    }

    /// LOGIN for a password, AUTHENTICATE XOAUTH2 for an access key. A
    /// refusal of either is `MailError.authFailed`. Neither line is logged.
    func login(user: String, credential: MailCredential) async throws {
        do {
            switch credential {
            case .password(let password):
                _ = try await command("LOGIN \(quote(user)) \(quote(password))")
            case .accessToken(let token):
                // The initial response rides on the AUTHENTICATE line
                // itself (SASL-IR), saving a round trip.
                _ = try await command(
                    "AUTHENTICATE XOAUTH2 \(MailCredential.xoauth2(user: user, accessToken: token))",
                    answeringContinuations: true
                )
            }
        } catch let MailError.badResponse(message) {
            throw MailError.authFailed(message)
        }
    }

    /// Selects INBOX; returns the EXISTS count.
    func selectInbox() async throws -> Int {
        try await select("INBOX")
    }

    /// Selects a mailbox by its IMAP name; returns the EXISTS count. INBOX
    /// goes out bare (it is case-insensitive by spec); every other name is
    /// quoted — "[Gmail]/Sent Mail" has a space in it.
    func select(_ mailbox: String) async throws -> Int {
        let isInbox = mailbox.uppercased() == "INBOX"
        let units: [Data]
        do {
            units = try await command("SELECT \(isInbox ? "INBOX" : quote(mailbox))")
        } catch {
            // A refused SELECT leaves the connection in the authenticated
            // (no mailbox) state, whatever was open before.
            selectedMailbox = nil
            throw error
        }
        selectedMailbox = isInbox ? "INBOX" : mailbox
        return units.compactMap(IMAPParser.parseExists).first ?? 0
    }

    // MARK: - Mailbox roles

    /// Folder names for the roles the inbox sections need, as the server
    /// reported them; nil when the server has no such folder.
    struct SpecialFolders: Equatable, Sendable {
        var junk: String?
        var sent: String?
        var important: String?
    }

    /// Asks the server which folder plays which role. SPECIAL-USE (RFC
    /// 6154) attributes are the standard; Gmail predates it with XLIST and
    /// its own attribute names; a server that offers neither gets a plain
    /// LIST and the roles are guessed from the usual folder names.
    func listSpecialUse() async throws -> SpecialFolders {
        let caps = capabilities ?? []
        let hasSpecialUse = caps.contains("SPECIAL-USE") || caps.contains("LIST-EXTENDED")
        let list = !hasSpecialUse && isGmail ? "XLIST" : "LIST"
        let entries = try await command("\(list) \"\" \"*\"\(hasSpecialUse ? " RETURN (SPECIAL-USE)" : "")")
            .compactMap(IMAPParser.parseList)
            .filter { !$0.has("\\Noselect") }
        // No attributes (or none for a role): fall back to the names the
        // rest of the world uses.
        func folder(_ attributes: [String], or names: Set<String>) -> String? {
            let entry = entries.first { attributes.contains(where: $0.has) }
                ?? entries.first { names.contains($0.name.lowercased()) }
            return entry?.name
        }
        let folders = SpecialFolders(
            junk: folder(["\\Junk", "\\Spam"], or: Self.junkNames),
            sent: folder(["\\Sent"], or: Self.sentNames),
            important: folder(["\\Important"], or: ["[gmail]/important"])
        )
        // swiftlint:disable:next line_length
        log.info("folders junk=\(folders.junk ?? "-", privacy: .public) sent=\(folders.sent ?? "-", privacy: .public) important=\(folders.important ?? "-", privacy: .public)")
        return folders
    }

    private static let junkNames: Set<String> = ["junk", "spam", "junk e-mail", "junk email", "bulk mail", "[gmail]/spam"]
    private static let sentNames: Set<String> = ["sent", "sent messages", "sent items", "sent mail", "[gmail]/sent mail"]

    /// Unread count. STATUS answers with a single number; UID SEARCH would
    /// stream back every unread UID — on a neglected inbox that is a
    /// six-figure line of digits every poll.
    func searchUnseenCount() async throws -> Int {
        if let units = try? await command("STATUS INBOX (UNSEEN)"),
           let count = units.compactMap(IMAPParser.parseStatusUnseen).first {
            return count
        }
        let units = try await command("UID SEARCH UNSEEN")
        return units.compactMap(IMAPParser.parseSearch).first?.count ?? 0
    }

    /// Fetches ENVELOPE + FLAGS + BODYSTRUCTURE for the newest `limit`
    /// messages of the selected mailbox, which holds `exists` messages.
    func fetchHeaders(exists: Int, limit: Int) async throws -> [EmailMessage] {
        guard exists > 0 else { return [] }
        return try await fetchHeaders("FETCH \(max(1, exists - limit + 1)):*")
    }

    /// Same header fetch, addressed by UID — search results come as UIDs.
    func fetchHeaders(uids: [UInt32]) async throws -> [EmailMessage] {
        guard !uids.isEmpty else { return [] }
        return try await fetchHeaders("UID FETCH \(uids.map(String.init).joined(separator: ","))")
    }

    /// Headers of the newest `limit` messages matching a UID SEARCH key
    /// ("FLAGGED", Gmail's `X-GM-RAW "category:primary"`) in the selected
    /// mailbox: the search picks the UIDs, then they are fetched as a set
    /// instead of the last-N range.
    func fetchHeaders(searching criteria: String, limit: Int) async throws -> [EmailMessage] {
        try await fetchHeaders(uids: searchUIDs(criteria: criteria, limit: limit))
    }

    private func fetchHeaders(_ fetch: String) async throws -> [EmailMessage] {
        var messages: [EmailMessage] = []
        for unit in try await command("\(fetch) (UID FLAGS INTERNALDATE ENVELOPE BODYSTRUCTURE)") {
            guard let item = IMAPParser.parseFetch(unit), let uid = item.uid else { continue }
            let envelope = item.envelope ?? IMAPParser.Envelope()
            messages.append(EmailMessage(
                uid: uid,
                mailbox: selectedMailbox ?? "INBOX",
                subject: envelope.subject,
                fromName: envelope.fromName,
                fromAddress: envelope.fromAddress,
                replyTo: envelope.replyTo,
                to: envelope.to,
                toName: envelope.toName,
                cc: envelope.cc,
                date: envelope.date ?? item.internalDate.flatMap(MIMEDecode.parseDate) ?? .distantPast,
                isUnread: !item.flags.contains { $0.caseInsensitiveCompare("\\Seen") == .orderedSame },
                messageID: envelope.messageID,
                references: envelope.inReplyTo.map { [$0] } ?? [],
                textPart: item.textPart
            ))
        }
        messages.sort { $0.date > $1.date }
        // Counts only — a drop in either column means the parser lost ground.
        let named = messages.filter { !$0.subject.isEmpty }.count
        let structured = messages.filter { $0.textPart != nil }.count
        log.info("headers n=\(messages.count, privacy: .public) subjects=\(named, privacy: .public) parts=\(structured, privacy: .public)")
        return messages
    }

    /// Newest `limit` UIDs matching a raw UID SEARCH key in the selected
    /// mailbox. A `literal` rides as the key's last argument.
    func searchUIDs(criteria: String, literal: Data? = nil, limit: Int) async throws -> [UInt32] {
        let units = try await command("UID SEARCH \(criteria)", literal: literal)
        return Array((units.compactMap(IMAPParser.parseSearch).first ?? []).sorted(by: >).prefix(limit))
    }

    /// Server-side full-text search over the selected mailbox; newest
    /// `limit` UIDs. The local list only ever holds 30 headers, so "find
    /// yesterday's mail" has to ask the server.
    func searchUIDs(query: String, limit: Int) async throws -> [UInt32] {
        // Non-ASCII (Cyrillic…) cannot ride in a quoted string — RFC
        // requires a literal. The non-synchronizing `{n+}` form goes out
        // in one write; Gmail/Yandex/iCloud all speak LITERAL+.
        let isPlainASCII = query.utf8.allSatisfy { $0 >= 32 && $0 < 127 }
        return try await searchUIDs(
            criteria: "CHARSET UTF-8 TEXT \(isPlainASCII ? quote(query) : "")",
            literal: isPlainASCII ? nil : Data(query.utf8),
            limit: limit
        )
    }

    /// RFC 6851 UID MOVE — archive is "move out of INBOX" everywhere; on
    /// Gmail the destination is All Mail (labels, not folders).
    func move(uid: UInt32, to mailbox: String) async throws {
        _ = try await command("UID MOVE \(uid) \(quote(mailbox))")
    }

    /// The UID a message has in the selected mailbox, found by Message-ID.
    /// UIDs do not carry across folders, so a message listed from another
    /// folder (Gmail's Important) has to be re-found in INBOX before it can
    /// be moved out of it.
    func findUID(messageID: String) async throws -> UInt32? {
        try await searchUIDs(criteria: "HEADER Message-ID \(quote(messageID))", limit: 1).first
    }

    /// Fetches and decodes the readable text of one message: the part that
    /// BODYSTRUCTURE pointed at, or — when it pointed at nothing — the raw
    /// body plus its content headers, walked locally. The References header
    /// rides along; replies need it and ENVELOPE does not carry it.
    func fetchBody(uid: UInt32, part: EmailMessage.TextPartInfo?) async throws -> MessageBody {
        if let part {
            let units = try await command(
                "UID FETCH \(uid) (BODY.PEEK[\(part.section)] BODY.PEEK[HEADER.FIELDS (REFERENCES)])"
            )
            for unit in units {
                guard let item = IMAPParser.parseFetch(unit),
                      let payload = item.bodyPayloads[part.section.uppercased()]
                else { continue }
                let decoded = MIMEDecode.decodeBody(payload, encoding: part.encoding, charset: part.charset)
                // Senders routinely mislabel HTML as text/plain — detect by
                // content, not just by the declared subtype.
                let isHTML = part.isHTML || MIMEDecode.looksLikeHTML(decoded)
                // swiftlint:disable:next line_length
                log.info("body uid=\(uid, privacy: .public) section=\(part.section, privacy: .public) enc=\(part.encoding, privacy: .public) bytes=\(decoded.utf8.count, privacy: .public) html=\(isHTML, privacy: .public)")
                return MessageBody(
                    text: isHTML ? "" : decoded,
                    references: Self.references(in: item),
                    html: isHTML ? decoded : nil
                )
            }
        }
        return try await fetchWholeBody(uid: uid)
    }

    /// Structure-free fallback. Capped with a partial fetch so a message
    /// carrying a fat attachment cannot stall the panel.
    private func fetchWholeBody(uid: UInt32) async throws -> MessageBody {
        let headerFields = "BODY.PEEK[HEADER.FIELDS (CONTENT-TYPE CONTENT-TRANSFER-ENCODING REFERENCES)]"
        let units = try await command(
            "UID FETCH \(uid) (\(headerFields) BODY.PEEK[TEXT]<0.\(Self.bodyByteLimit)>)"
        )
        for unit in units {
            guard let item = IMAPParser.parseFetch(unit), let body = item.bodyPayloads["TEXT"] else { continue }
            let headers = Self.headerFields(in: item)
            var readable = MIMEDecode.extractReadable(
                rawBody: body,
                contentType: headers["content-type"] ?? "text/plain",
                transferEncoding: headers["content-transfer-encoding"] ?? "7bit"
            )
            log.info("body fallback uid=\(uid, privacy: .public) bytes=\(body.count, privacy: .public) chars=\(readable.text.count, privacy: .public)")
            readable.references = Self.references(in: item)
            return readable
        }
        return MessageBody()
    }

    /// Whichever HEADER.FIELDS payload came back.
    private static func headerFields(in item: IMAPParser.FetchItem) -> [String: String] {
        MIMEDecode.parseHeaders(item.bodyPayloads.first { $0.key.hasPrefix("HEADER.FIELDS") }?.value ?? Data())
    }

    /// "References: <a@x> <b@y>" → ["<a@x>", "<b@y>"]
    private static func references(in item: IMAPParser.FetchItem) -> [String] {
        (headerFields(in: item)["references"] ?? "").split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .filter { $0.hasPrefix("<") && $0.hasSuffix(">") }
    }

    /// Cheap liveness probe. A silently dropped socket only reveals itself
    /// on the next read, so a reused session is validated with a short-timeout
    /// NOOP rather than by stalling a real command for the full 15 seconds.
    func ping() async throws {
        _ = try await command("NOOP", timeout: .seconds(3))
    }

    func markSeen(uid: UInt32) async throws {
        _ = try await command("UID STORE \(uid) +FLAGS.SILENT (\\Seen)")
    }

    func logout() async {
        // A pending idle read owns the socket and would swallow LOGOUT's
        // reply; a session that is still idling is simply dropped.
        if idleTag == nil {
            _ = try? await command("LOGOUT")
        }
        await transport.close()
    }

    /// Closes the socket without LOGOUT. Used to unblock an idle read that
    /// DONE could not end (dead server) and to discard a dead connection.
    func dropConnection() async {
        await transport.close()
    }

    // MARK: - IDLE (RFC 2177)

    /// A mailbox change pushed by the server while idling.
    enum IdleEvent: Sendable, Equatable, CustomStringConvertible {
        /// `* n EXISTS` — message count is now n (new mail, usually).
        case exists(Int)
        /// `* n EXPUNGE` — message n is gone.
        case expunge(Int)
        /// `* n FETCH (FLAGS …)` — message n's flags changed (read elsewhere).
        case flags(Int)

        var description: String {
            switch self {
            case .exists(let n): "exists \(n)"
            case .expunge(let n): "expunge \(n)"
            case .flags(let n): "flags \(n)"
            }
        }
    }

    /// Tag of the IDLE command in flight; nil when not idling.
    private var idleTag: String?
    private var idleDoneSent = false
    /// Untagged updates the server pushed ahead of its `+` continuation.
    private var pendingIdleEvents: [IdleEvent] = []
    /// One slice of the open-ended idle wait. A timeout is not an error
    /// here — the loop just checks for cancellation and reads again — so
    /// this is only how often a cancelled idle notices.
    private static let idleReadTimeout: Duration = .seconds(60)

    /// Sends IDLE and waits for the server's `+` continuation. Split from
    /// `awaitIdle` so a caller can serialize the start against other commands
    /// and then leave the open-ended wait to a side task.
    func beginIdle() async throws {
        guard idleTag == nil else { throw MailError.badResponse("IDLE already running") }
        tagCounter += 1
        let tag = "A\(tagCounter)"
        idleTag = tag
        idleDoneSent = false
        pendingIdleEvents = []
        do {
            try await transport.send(Data("\(tag) IDLE\r\n".utf8))
            while true {
                let line = try await readIdleLine()
                if line.hasPrefix("+") {
                    return
                }
                if line.hasPrefix("\(tag) ") {
                    // OK without a continuation is as wrong as NO/BAD.
                    throw MailError.badResponse(Self.taggedMessage(line, tag: tag))
                }
                if let event = Self.idleEvent(in: line) {
                    pendingIdleEvents.append(event)
                }
            }
        } catch {
            idleTag = nil
            throw error
        }
    }

    /// The wait half of IDLE: reports mailbox changes through `onEvent` until
    /// `stopIdle()` ends it (returns on the tagged completion that DONE
    /// provokes) or the server goes away (throws). The actor is reentrant at
    /// the read, which is exactly how `stopIdle` gets in while this is blocked.
    func awaitIdle(onEvent: @escaping @Sendable (IdleEvent) -> Void) async throws {
        guard let tag = idleTag else { return }
        defer { idleTag = nil }
        for event in pendingIdleEvents {
            onEvent(event)
        }
        pendingIdleEvents = []
        while true {
            let line: String
            do {
                line = try await readIdleLine(timeout: Self.idleReadTimeout)
            } catch MailError.timeout {
                try Task.checkCancellation()
                continue
            }
            if line.hasPrefix("\(tag) ") {
                if line.uppercased().hasPrefix("\(tag) OK") {
                    return
                }
                throw MailError.badResponse(Self.taggedMessage(line, tag: tag))
            }
            if let event = Self.idleEvent(in: line) {
                onEvent(event)
            }
        }
    }

    /// Writes DONE; the running `awaitIdle` then returns on the tagged OK.
    /// Idempotent — a second call while the first is pending is a no-op.
    func stopIdle() async throws {
        guard idleTag != nil, !idleDoneSent else { return }
        idleDoneSent = true
        try await transport.send(Data("DONE\r\n".utf8))
    }

    /// The start of one unit. `* BYE` is the server hanging up.
    private func readIdleLine(timeout: Duration = .seconds(15)) async throws -> String {
        let line = String(decoding: try await readUnit(timeout: timeout).prefix(200), as: UTF8.self)
        if line.uppercased().hasPrefix("* BYE") { throw MailError.connectionClosed }
        return line
    }

    private static func taggedMessage(_ line: String, tag: String) -> String {
        line.dropFirst(tag.count + 1).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "* 5 EXISTS", "* 3 EXPUNGE", "* 2 FETCH (FLAGS (\\Seen))" → event.
    private static func idleEvent(in line: String) -> IdleEvent? {
        let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
        guard parts.count >= 3, parts[0] == "*", let number = Int(parts[1]) else { return nil }
        switch parts[2].trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "EXISTS": return .exists(number)
        case "EXPUNGE": return .expunge(number)
        case "FETCH": return line.uppercased().contains("FLAGS") ? .flags(number) : nil
        default: return nil
        }
    }

    // MARK: - Wire protocol

    /// Sends one tagged command and gathers complete response units (each a
    /// line with any `{n}` literals inlined) until the tagged completion.
    /// A `literal` rides as the last argument in its non-synchronizing form
    /// (LITERAL+, RFC 7888): `{n+}` needs no continuation round trip, so the
    /// whole command still goes out in one write.
    ///
    /// `answeringContinuations` is for AUTHENTICATE: a server that rejects
    /// the initial response sends a `+` continuation with its error (base64
    /// JSON for XOAUTH2) and waits for the client before the tagged NO. An
    /// empty line ends the exchange; without it the read would hang.
    private func command(
        _ text: String,
        literal: Data? = nil,
        answeringContinuations: Bool = false,
        timeout: Duration = .seconds(15)
    ) async throws -> [Data] {
        tagCounter += 1
        let tag = "A\(tagCounter)"
        var payload = Data("\(tag) \(text)".utf8)
        if let literal {
            payload.append(contentsOf: "{\(literal.count)+}\r\n".utf8)
            payload.append(literal)
        }
        payload.append(contentsOf: "\r\n".utf8)
        try await transport.send(payload)
        return try await readResponse(tag: tag, answeringContinuations: answeringContinuations, timeout: timeout)
    }

    private func readResponse(tag: String, answeringContinuations: Bool, timeout: Duration) async throws -> [Data] {
        var units: [Data] = []
        while true {
            let unit = try await readUnit(timeout: timeout)
            let line = String(decoding: unit.prefix(200), as: UTF8.self)
            if answeringContinuations, line.hasPrefix("+") {
                try await transport.send(Data("\r\n".utf8))
                continue
            }
            noteCapabilities(in: unit)
            if line.hasPrefix("\(tag) ") {
                if line.uppercased().hasPrefix("\(tag) OK") {
                    return units
                }
                throw MailError.badResponse(Self.taggedMessage(line, tag: tag))
            }
            units.append(unit)
        }
    }

    /// Reads one full response unit: a CRLF line plus any literal payloads
    /// (lines ending in "{n}" are continued by n raw bytes and more line
    /// data, repeatedly).
    private func readUnit(timeout: Duration = .seconds(15)) async throws -> Data {
        var unit = Data()
        while true {
            let line = try await transport.readLine(timeout: timeout)
            unit.append(line)
            guard let size = trailingLiteralSize(of: line) else {
                return unit
            }
            unit.append(try await transport.read(exactly: size))
        }
    }

    /// Picks a capability list out of `* CAPABILITY …` or a `[CAPABILITY …]`
    /// response code, wherever it appears. The 200-byte peek only decides
    /// whether to look; the list itself can run longer than that.
    private func noteCapabilities(in unit: Data) {
        let head = String(decoding: unit.prefix(200), as: UTF8.self).uppercased()
        guard head.hasPrefix("* CAPABILITY ") || head.contains("[CAPABILITY ") else { return }
        let end = unit.firstIndex(of: 13) ?? unit.endIndex
        let line = String(decoding: unit[unit.startIndex..<end], as: UTF8.self).uppercased()
        let list: Substring
        if line.hasPrefix("* CAPABILITY ") {
            list = line.dropFirst("* CAPABILITY ".count)
        } else if let open = line.range(of: "[CAPABILITY "),
                  let close = line[open.upperBound...].firstIndex(of: "]") {
            list = line[open.upperBound..<close]
        } else {
            return
        }
        capabilities = Set(list.split(separator: " ").map(String.init))
    }

    /// "… {123}\r\n" → 123
    private func trailingLiteralSize(of line: Data) -> Int? {
        guard let close = line.lastIndex(where: { $0 != 13 && $0 != 10 }), line[close] == UInt8(ascii: "}"),
              let open = line[..<close].lastIndex(of: UInt8(ascii: "{"))
        else { return nil }
        return Int(String(decoding: line[(open + 1)..<close], as: UTF8.self))
    }

    /// IMAP quoted string: escape backslash and double quote.
    private func quote(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
