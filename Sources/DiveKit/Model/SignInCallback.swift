import Foundation
import Network

/// One browser handoff. Bind before opening the browser and keep the port for this attempt only.
@MainActor final class SignInCallback {
    private let listener: NWListener
    private var pending: [ObjectIdentifier: NWConnection] = [:]
    private var continuation: CheckedContinuation<String, Error>?
    private var timer: Task<Void, Never>?
    private(set) var redirect: URL?

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        do { listener = try NWListener(using: parameters) } catch { throw HSignIn.Failure.listener }
    }

    func wait(timeout: Duration = .seconds(180), open: @escaping (URL) -> Bool) async throws -> String {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                listener.stateUpdateHandler = { [weak self] state in
                    MainActor.assumeIsolated {
                        guard let self, self.continuation != nil else { return }
                        switch state {
                        case .ready:
                            guard self.redirect == nil, let port = self.listener.port else { return }
                            // The portal returns the one-time code to this exact URI. A fresh path binds it to this login.
                            let url = URL(string: "http://127.0.0.1:\(port.rawValue)/callback/\(UUID().uuidString)")!
                            self.redirect = url
                            if !open(url) { self.finish(.failure(HSignIn.Failure.browser)) }
                        case .failed, .waiting: self.finish(.failure(HSignIn.Failure.listener))
                        default: break
                        }
                    }
                }
                listener.newConnectionHandler = { [weak self] connection in
                    MainActor.assumeIsolated {
                        guard let self, self.continuation != nil, self.pending.count < 8 else { connection.cancel(); return }
                        self.pending[ObjectIdentifier(connection)] = connection
                        connection.start(queue: .main)
                        self.receive(connection, Data())
                        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak connection] in
                            guard let connection, self?.pending.removeValue(forKey: ObjectIdentifier(connection)) != nil else { return }
                            connection.cancel()
                        }
                    }
                }
                listener.start(queue: .main)
                timer = Task { [weak self] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    self?.finish(.failure(HSignIn.Failure.timeout))
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    private func finish(_ result: Result<String, Error>) {
        guard let continuation else { return }
        self.continuation = nil
        timer?.cancel()
        listener.cancel()
        for connection in pending.values { connection.cancel() }
        pending.removeAll()
        continuation.resume(with: result)
    }

    private func receive(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384 - buffer.count) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                let id = ObjectIdentifier(connection)
                guard let self, self.pending[id] != nil, let redirect = self.redirect else { connection.cancel(); return }
                let bytes = buffer + (data ?? Data())
                if bytes.range(of: Data("\r\n\r\n".utf8)) == nil && bytes.count < 16_384 && error == nil && !done {
                    self.receive(connection, bytes)
                    return
                }
                self.pending.removeValue(forKey: id)
                let result = Self.parse(bytes, redirect: redirect)
                let status = result == nil ? "404 Not Found" : "200 OK"
                let message = result.map(Self.page) ?? "Not found."
                let reply =
                    "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nCache-Control: no-store\r\n"
                    + "Content-Security-Policy: default-src 'none'; style-src 'unsafe-inline'; frame-ancestors 'none'\r\n"
                    + "Referrer-Policy: no-referrer\r\nContent-Length: \(message.utf8.count)\r\nConnection: close\r\n\r\n\(message)"
                connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
                if let result { self.finish(result) }
            }
        }
    }

    // Nothing from the URL or the portal is reflected in this page. The app still has to exchange the code.
    private static func page(_ result: Result<String, Error>) -> String {
        let title: String
        switch result {
        case .success: title = "Return to Hover to finish signing in."
        case .failure: title = "Sign-in cancelled. Return to Hover to try again."
        }
        return """
            <!doctype html><html lang="en"><meta charset="utf-8"><title>Hover</title>
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <style>
            :root {color-scheme:light dark; font:16px/1.5 system-ui,sans-serif}
            body {margin:0; display:grid; min-height:100vh; place-items:center; text-align:center}
            main {padding:2rem; max-width:26rem} h1 {font-size:1.75rem; line-height:1.2; text-wrap:balance} p {opacity:.72}
            </style><main><strong>Hover</strong><h1>\(title)</h1><p>You can close this tab.</p></main></html>
            """
    }

    /// Ignore unrelated requests (including favicon fetches) without consuming the attempt.
    static func parse(_ data: Data, redirect: URL) -> Result<String, Error>? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let hosts = lines.dropFirst().map { $0.lowercased() }.filter { $0.hasPrefix("host:") }
        guard let first = lines.first, let port = redirect.port, hosts == ["host: 127.0.0.1:\(port)"] else { return nil }
        let parts = first.split(separator: " ")
        guard parts.count == 3, parts[0] == "GET", parts[2].hasPrefix("HTTP/1."),
            let url = URLComponents(string: String(parts[1])), url.scheme == nil, url.host == nil,
            url.percentEncodedPath == redirect.path, url.fragment == nil, let items = url.queryItems
        else { return nil }
        let values = items.filter { $0.name == "code" || $0.name == "error" }
        guard values.count == 1, let item = values.first, let value = item.value, !value.isEmpty else { return nil }
        return item.name == "code" ? .success(value) : .failure(HSignIn.Failure.denied)
    }
}
