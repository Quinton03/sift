import Foundation
import Network
import SiftCore

/// A tiny HTTP listener on 127.0.0.1 for the ChatGPT sign-in callback (route 2 allows only a loopback redirect).
/// Loopback is exempt from local network privacy, so iOS shows no prompt. The handler gets each request line and
/// returns the full response. It runs on the listener queue. Never logs requests (they carry the code).
final class LoopbackServer: @unchecked Sendable {
    typealias Handler = @Sendable (LoopbackHTTP.Request) -> Data

    private let queue = DispatchQueue(label: "com.quinton.sift.loopback")
    private let handler: Handler
    /// Called once if the listener dies and cannot come back on the same port.
    private let onFailure: @Sendable () -> Void
    // Queue-confined.
    private var listener: NWListener?
    private var boundPort: UInt16 = 0
    private var stopped = false

    init(handler: @escaping Handler, onFailure: @escaping @Sendable () -> Void) {
        self.handler = handler
        self.onFailure = onFailure
    }

    /// Bind the preferred port, else any free port. Returns the bound port.
    func start(preferred: UInt16 = ChatGPTAuth.preferredPort) async throws -> UInt16 {
        if let port = try? await bind(preferred) { return port }
        return try await bind(0)
    }

    /// After the app comes back to the foreground: if iOS closed the socket, listen again on the same port
    /// (the redirect URI holds the port).
    func rebindIfNeeded() {
        queue.async { [self] in
            guard !stopped, boundPort != 0 else { return }
            if let l = listener {
                switch l.state {
                case .failed, .cancelled: break
                default: return
                }
            }
            let port = boundPort
            Task { [self] in
                if (try? await self.bind(port)) == nil { self.onFailure() }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            stopped = true
            listener?.cancel()
            listener = nil
        }
    }

    // MARK: - Listener

    private func bind(_ port: UInt16) async throws -> UInt16 {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            queue.async { [self] in
                guard !stopped else { cont.resume(throwing: CancellationError()); return }
                let params = NWParameters.tcp
                params.allowLocalEndpointReuse = true
                params.includePeerToPeer = false
                params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1",
                                                         port: NWEndpoint.Port(rawValue: port) ?? .any)
                let l: NWListener
                do { l = try NWListener(using: params) } catch { cont.resume(throwing: error); return }
                listener?.cancel()
                listener = l
                let once = Once(cont)
                l.stateUpdateHandler = { [weak self, weak l] state in
                    guard let self, let l else { return }
                    switch state {
                    case .ready:
                        let p = l.port?.rawValue ?? 0
                        guard p != 0 else { l.cancel(); once.finish(.failure(URLError(.cannotConnectToHost))); return }
                        self.boundPort = p
                        once.finish(.success(p))
                    case .failed(let error):
                        l.cancel()
                        if once.done {
                            // Died after it was up: listen again on the same port.
                            if self.listener === l, !self.stopped { self.rebindIfNeeded() }
                        } else {
                            once.finish(.failure(error))
                        }
                    case .waiting(let error):
                        if !once.done { l.cancel(); once.finish(.failure(error)) }
                    case .cancelled:
                        once.finish(.failure(CancellationError()))
                    default:
                        break
                    }
                }
                l.newConnectionHandler = { [weak self] conn in self?.serve(conn) }
                l.start(queue: queue)
                queue.asyncAfter(deadline: .now() + 5) {
                    if !once.done { l.cancel(); once.finish(.failure(URLError(.timedOut))) }
                }
            }
        }
    }

    // MARK: - Connections

    private func serve(_ conn: NWConnection) {
        conn.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 15) { conn.cancel() }
        read(conn, Data())
    }

    private func read(_ conn: NWConnection, _ buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, done, error in
            guard let self else { conn.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            switch LoopbackHTTP.parse(buffer) {
            case .request(let request):
                self.respond(conn, self.handler(request))
            case .invalid:
                self.respond(conn, LoopbackHTTP.notFound())
            case .incomplete:
                if error != nil || done || buffer.count > LoopbackHTTP.maxRequestBytes {
                    conn.cancel()
                } else {
                    self.read(conn, buffer)
                }
            }
        }
    }

    private func respond(_ conn: NWConnection, _ data: Data) {
        conn.send(content: data, completion: .contentProcessed { _ in conn.cancel() })
    }

    /// Resumes a bind continuation once. Used only on the listener queue.
    private final class Once: @unchecked Sendable {
        private let cont: CheckedContinuation<UInt16, Error>
        private(set) var done = false
        init(_ cont: CheckedContinuation<UInt16, Error>) { self.cont = cont }
        func finish(_ result: Result<UInt16, Error>) {
            guard !done else { return }
            done = true
            cont.resume(with: result)
        }
    }
}
