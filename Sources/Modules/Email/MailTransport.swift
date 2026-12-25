import Foundation
import Network
import os

/// The slice of a transport that `IMAPClient` drives: connect, write a
/// command, read CRLF lines and raw literal bytes, close. Production uses
/// `TLSTransport`; tests substitute a scripted fake.
protocol MailLineTransport: Sendable {
    func connect() async throws
    func send(_ data: Data) async throws
    /// One CRLF-terminated line, terminator included.
    func readLine(timeout: Duration) async throws -> Data
    /// Exactly `count` raw bytes — the payload of a `{n}` literal.
    func read(exactly count: Int) async throws -> Data
    func close() async
}

/// Bytes read off a socket and not handed out yet. Consumed bytes only move
/// a cursor and a searched stretch is not searched again, so a long reply
/// costs no more per line than a short one.
struct ReceiveBuffer {
    private var data = Data()
    private var start = 0
    /// Bytes after `start` known to hold no line break.
    private var searched = 0

    mutating func append(_ chunk: some Sequence<UInt8>) {
        if start > 0 {
            data = Data(data[start...])
            start = 0
        }
        data.append(contentsOf: chunk)
    }

    /// The next CRLF-terminated line, terminator included.
    mutating func line() -> Data? {
        guard let end = data[(start + searched)...].range(of: Data("\r\n".utf8))?.upperBound else {
            // The buffer may end between CR and LF.
            searched = max(0, data.count - start - 1)
            return nil
        }
        return take(end - start)
    }

    /// Exactly `count` bytes.
    mutating func take(_ count: Int) -> Data? {
        guard data.count - start >= count else { return nil }
        let taken = Data(data[start..<(start + count)])
        start += count
        searched = 0
        // Nothing left: give the memory back, a letter can be megabytes.
        if start == data.count { self = ReceiveBuffer() }
        return taken
    }
}

/// Buffered TLS connection for IMAP. Implicit TLS only (993); no plaintext
/// mode exists.
actor TLSTransport: MailLineTransport {
    private let host: String
    private let port: UInt16
    private var connection: NWConnection?
    private var buffer = ReceiveBuffer()

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    func connect() async throws {
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port)!, using: .tls)
        self.connection = connection

        try await withTimeout(.seconds(15)) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                // The state changes again after the first outcome; only that
                // one may resume.
                let pending = OSAllocatedUnfairLock(initialState: true)
                connection.stateUpdateHandler = { @Sendable state in
                    let outcome: Result<Void, Error>
                    switch state {
                    case .ready: outcome = .success(())
                    case .failed(let error): outcome = .failure(MailError.tls(error.localizedDescription))
                    case .cancelled: outcome = .failure(MailError.connectionClosed)
                    default: return
                    }
                    if pending.withLock({ exchange(&$0, with: false) }) { continuation.resume(with: outcome) }
                }
                connection.start(queue: .global(qos: .userInitiated))
            }
        }
    }

    func close() {
        connection?.cancel()
        connection = nil
        buffer = ReceiveBuffer()
    }

    func send(_ data: Data) async throws {
        guard let connection else { throw MailError.connectionClosed }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: data, completion: .contentProcessed { @Sendable error in
                continuation.resume(with: error.map { .failure(MailError.tls($0.localizedDescription)) } ?? .success(()))
            })
        }
    }

    func readLine(timeout: Duration) async throws -> Data {
        try await withTimeout(timeout) { try await self.received { $0.line() } }
    }

    func read(exactly count: Int) async throws -> Data {
        try await withTimeout(.seconds(30)) { try await self.received { $0.take(count) } }
    }

    /// What `extract` finds in the buffer, reading on until it finds it.
    private func received(_ extract: @Sendable (inout ReceiveBuffer) -> Data?) async throws -> Data {
        while true {
            if let found = extract(&buffer) { return found }
            try await receiveMore()
        }
    }

    private func receiveMore() async throws {
        guard let connection else { throw MailError.connectionClosed }
        let chunk: Data = try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { @Sendable data, _, isComplete, error in
                if let error {
                    continuation.resume(throwing: MailError.tls(error.localizedDescription))
                } else if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if isComplete {
                    continuation.resume(throwing: MailError.connectionClosed)
                } else {
                    continuation.resume(returning: Data())
                }
            }
        }
        buffer.append(chunk)
    }

    private func withTimeout<T: Sendable>(
        _ timeout: Duration,
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(for: timeout)
                throw MailError.timeout
            }
            guard let result = try await group.next() else { throw MailError.timeout }
            group.cancelAll()
            return result
        }
    }
}

/// What `SMTPClient` needs from a connection: the line protocol plus
/// raising TLS mid-session for STARTTLS. Tests pass a scripted one.
protocol SMTPLineTransport: Sendable {
    func connect(useTLS: Bool) async throws
    func startTLS() async throws
    func send(_ data: Data) async throws
    func readLine(timeout: Duration) async throws -> Data
    func close() async
}

/// Stream-backed transport for SMTP. Unlike NWConnection, CFStream can raise
/// TLS on a socket that is already open, which is exactly what STARTTLS (587)
/// needs; implicit TLS (465) just switches it on before opening. The streams
/// run unscheduled and are polled, so no run loop is involved.
actor StreamTransport: SMTPLineTransport {
    private let host: String
    private let port: UInt16
    private var input: InputStream?
    private var output: OutputStream?
    private var buffer = ReceiveBuffer()

    init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }

    private static let minTick = Duration.milliseconds(5)
    private static let maxTick = Duration.milliseconds(100)
    /// For connecting and for sending.
    private static let timeout = Duration.seconds(15)

    func connect(useTLS: Bool) async throws {
        var readStream: Unmanaged<CFReadStream>?
        var writeStream: Unmanaged<CFWriteStream>?
        CFStreamCreatePairWithSocketToHost(kCFAllocatorDefault, host as CFString, UInt32(port), &readStream, &writeStream)
        guard let read = readStream?.takeRetainedValue(), let write = writeStream?.takeRetainedValue() else {
            throw MailError.connectionClosed
        }
        let input = read as InputStream
        let output = write as OutputStream
        self.input = input
        self.output = output
        if useTLS { enableTLS() }
        input.open()
        output.open()

        let deadline = ContinuousClock.now + Self.timeout
        var wait = Self.minTick
        while input.streamStatus == .opening || output.streamStatus == .opening {
            try await tick(deadline: deadline, delay: &wait)
        }
        guard input.streamStatus != .error, output.streamStatus != .error else {
            throw MailError.tls(streamErrorText())
        }
    }

    /// Upgrades an open plaintext socket. Any bytes already buffered are
    /// dropped — the server must not have sent any past its STARTTLS reply.
    func startTLS() throws {
        guard input != nil, output != nil else { throw MailError.connectionClosed }
        buffer = ReceiveBuffer()
        enableTLS()
        guard input?.streamStatus != .error, output?.streamStatus != .error else {
            throw MailError.tls(streamErrorText())
        }
    }

    func close() {
        input?.close()
        output?.close()
        input = nil
        output = nil
        buffer = ReceiveBuffer()
    }

    func send(_ data: Data) async throws {
        guard let output else { throw MailError.connectionClosed }
        let deadline = ContinuousClock.now + Self.timeout
        // Cursor, not removeFirst: shifting Data is O(n) per chunk.
        var offset = data.startIndex
        var wait = Self.minTick
        while offset < data.endIndex {
            while !output.hasSpaceAvailable {
                if output.streamStatus == .error { throw MailError.tls(streamErrorText()) }
                try await tick(deadline: deadline, delay: &wait)
            }
            let written = data[offset...].withUnsafeBytes { raw -> Int in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
                return output.write(base, maxLength: raw.count)
            }
            guard written > 0 else { throw MailError.tls(streamErrorText()) }
            offset = data.index(offset, offsetBy: written)
            wait = Self.minTick
        }
    }

    func readLine(timeout: Duration) async throws -> Data {
        let deadline = ContinuousClock.now + timeout
        while true {
            if let line = buffer.line() { return line }
            try await receiveMore(deadline: deadline)
        }
    }

    private func enableTLS() {
        let level = StreamSocketSecurityLevel.negotiatedSSL.rawValue
        input?.setProperty(level, forKey: .socketSecurityLevelKey)
        output?.setProperty(level, forKey: .socketSecurityLevelKey)
    }

    private func receiveMore(deadline: ContinuousClock.Instant) async throws {
        guard let input else { throw MailError.connectionClosed }
        var wait = Self.minTick
        while !input.hasBytesAvailable {
            switch input.streamStatus {
            case .atEnd, .closed: throw MailError.connectionClosed
            case .error: throw MailError.tls(streamErrorText())
            default: try await tick(deadline: deadline, delay: &wait)
            }
        }
        var chunk = [UInt8](repeating: 0, count: 8192)
        let count = input.read(&chunk, maxLength: chunk.count)
        if count < 0 { throw MailError.tls(streamErrorText()) }
        if count == 0 { throw MailError.connectionClosed }
        buffer.append(chunk[..<count])
    }

    /// Waits with exponential backoff so a slow SMTP reply does not spin the
    /// actor at 100 Hz — the first misses stay snappy, long waits go quiet.
    private func tick(deadline: ContinuousClock.Instant, delay: inout Duration) async throws {
        guard ContinuousClock.now < deadline else { throw MailError.timeout }
        try await Task.sleep(for: delay)
        delay = min(delay * 2, Self.maxTick)
    }

    private func streamErrorText() -> String {
        (input?.streamError ?? output?.streamError)?.localizedDescription ?? "stream failed"
    }
}
