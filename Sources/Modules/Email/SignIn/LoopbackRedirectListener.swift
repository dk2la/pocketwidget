import Foundation
import Network

/// A one-shot HTTP listener on the Mac's loopback interface that catches the
/// provider's redirect back from the browser. It answers the first request
/// to its path with a small "return to Pocket" page, hands over the query,
/// and stops. It also stops on `stop()` and when nothing came in time.
///
/// Requests to any other path (a browser asking for `/favicon.ico`) get a
/// 404 and do not end the wait.
final class LoopbackRedirectListener: @unchecked Sendable {
    enum Failure: Error, Equatable {
        /// The port is taken or the listener could not start.
        case unavailable
        case timedOut
        case stopped
    }

    // Everything mutable is touched on `queue` only.
    private let queue = DispatchQueue(label: "com.dk2la.pocket.mail-signin.listener")
    private let redirect: MailSignInProvider.Redirect
    private let timeout: Duration
    /// The return page, with the text it was given.
    private let page: String
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var startContinuation: CheckedContinuation<URL, Error>?
    private var callbackContinuation: CheckedContinuation<[String: String], Error>?
    /// An outcome that arrived before anyone waited for it.
    private var outcome: Result<[String: String], Error>?
    private var isFinished = false

    /// - Parameter returnMessage: the line on the return page, in the app's
    ///   language.
    init(
        redirect: MailSignInProvider.Redirect,
        timeout: Duration,
        returnMessage: String = LoopbackRedirectListener.defaultReturnMessage
    ) {
        self.redirect = redirect
        self.timeout = timeout
        page = Self.page(returnMessage)
    }

    deinit {
        listener?.cancel()
    }

    /// Starts listening and returns the redirect address to give the
    /// provider. The timeout starts counting here.
    func start() async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { self.begin(continuation) }
        }
    }

    /// The query of the redirect, once it arrives.
    func callback() async throws -> [String: String] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    if let outcome = self.outcome {
                        continuation.resume(with: outcome)
                    } else {
                        self.callbackContinuation = continuation
                    }
                }
            }
        } onCancel: {
            stop()
        }
    }

    /// Stops listening; a pending `callback()` throws `.stopped`.
    func stop() {
        queue.async { self.finish(.failure(Failure.stopped)) }
    }

    // MARK: - Queue

    private func begin(_ continuation: CheckedContinuation<URL, Error>) {
        guard !isFinished else {
            continuation.resume(throwing: Failure.stopped)
            return
        }
        let parameters = NWParameters.tcp
        // Only this Mac can reach it: the loopback interface, IPv4 and IPv6.
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        let port = redirect.port.flatMap(NWEndpoint.Port.init(rawValue:)) ?? .any
        guard let listener = try? NWListener(using: parameters, on: port) else {
            continuation.resume(throwing: Failure.unavailable)
            return
        }
        self.listener = listener
        startContinuation = continuation
        listener.stateUpdateHandler = { [weak self] state in
            self?.listenerChanged(state)
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.start(queue: queue)
        let (seconds, attoseconds) = timeout.components
        let delay = Double(seconds) + Double(attoseconds) / 1e18
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.finish(.failure(Failure.timedOut))
        }
    }

    private func listenerChanged(_ state: NWListener.State) {
        switch state {
        case .ready:
            guard let port = listener?.port?.rawValue, let url = address(port: port) else {
                failStart()
                return
            }
            startContinuation?.resume(returning: url)
            startContinuation = nil
        case .failed, .waiting:
            failStart()
        default:
            break
        }
    }

    private func failStart() {
        startContinuation?.resume(throwing: Failure.unavailable)
        startContinuation = nil
        finish(.failure(Failure.unavailable))
    }

    private func address(port: UInt16) -> URL? {
        var components = URLComponents()
        components.scheme = "http"
        components.host = redirect.host
        components.port = Int(port)
        // A bare "/" is left out: Google registers loopback addresses without
        // a path and matches what was sent.
        components.path = redirect.path == "/" ? "" : redirect.path
        return components.url
    }

    private func accept(_ connection: NWConnection) {
        guard !isFinished else {
            connection.cancel()
            return
        }
        connections[ObjectIdentifier(connection)] = connection
        connection.start(queue: queue)
        receive(on: connection, buffer: Data())
    }

    /// Reads until the end of the request head; the body, if any, is not
    /// needed.
    private func receive(on connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let head = Self.requestHead(buffer) {
                respond(to: head, on: connection)
            } else if isComplete || error != nil || buffer.count > 64 * 1024 {
                close(connection)
            } else {
                receive(on: connection, buffer: buffer)
            }
        }
    }

    private func respond(to head: String, on connection: NWConnection) {
        // "GET /path?query HTTP/1.1"
        let requestLine = head.prefix { $0 != "\r" && $0 != "\n" }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET",
              let components = URLComponents(string: String(parts[1])),
              components.path == redirect.path
        else {
            send(Self.response(status: "404 Not Found", body: ""), on: connection)
            return
        }
        let items = components.queryItems ?? []
        let query = Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
        send(Self.response(status: "200 OK", body: page), on: connection)
        finish(.success(query))
    }

    private func send(_ response: Data, on connection: NWConnection) {
        connection.send(content: response, completion: .contentProcessed { [weak self] _ in
            self?.close(connection)
        })
    }

    private func close(_ connection: NWConnection) {
        connection.cancel()
        connections[ObjectIdentifier(connection)] = nil
    }

    /// Ends the attempt once: the listener stops taking connections, and
    /// whoever waits gets the outcome.
    private func finish(_ result: Result<[String: String], Error>) {
        guard !isFinished else { return }
        isFinished = true
        listener?.newConnectionHandler = nil
        listener?.cancel()
        listener = nil
        startContinuation?.resume(throwing: Failure.stopped)
        startContinuation = nil
        if let callbackContinuation {
            callbackContinuation.resume(with: result)
            self.callbackContinuation = nil
        } else {
            outcome = result
        }
    }

    // MARK: - HTTP

    private static func requestHead(_ data: Data) -> String? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        return String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8)
    }

    private static func response(status: String, body: String) -> Data {
        let bytes = Data(body.utf8)
        let head = """
        HTTP/1.1 \(status)\r
        Content-Type: text/html; charset=utf-8\r
        Content-Length: \(bytes.count)\r
        Cache-Control: no-store\r
        Connection: close\r
        \r

        """
        return Data(head.utf8) + bytes
    }

    static let defaultReturnMessage = "You can close this tab and return to Pocket."

    /// Plain: the browser part is over, whatever the outcome; Pocket itself
    /// says how it went.
    private static func page(_ message: String) -> String {
        let text = message
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        return """
        <!doctype html>
        <html><head><meta charset="utf-8"><title>Pocket</title>
        <style>body{font:16px -apple-system,sans-serif;display:flex;align-items:center;justify-content:center;\
        height:90vh;margin:0;color:#222;background:#fafafa}@media(prefers-color-scheme:dark){body{color:#eee;\
        background:#1e1e1e}}</style></head>
        <body><p>\(text)</p></body></html>
        """
    }
}
