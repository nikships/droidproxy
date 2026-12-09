import Foundation
import Network

final class DashboardEndpoint {
    private let manager: OhMyCPAManager
    private let root: URL?

    init(manager: OhMyCPAManager, root: URL? = Bundle.main.resourceURL?.appendingPathComponent("dashboard")) {
        self.manager = manager
        self.root = root
    }

    func handle(_ data: Data, client: NWConnection, proxyPort: UInt16) {
        func send(_ data: Data) { Self.send(data, to: client) }
        guard let request = DashboardAPI.parse(data) else {
            send(DashboardAPI.error(400, "Invalid dashboard request."))
            return
        }
        guard DashboardAPI.permits(request, loopback: ControlAPI.isLoopback(client.endpoint), port: proxyPort) else {
            send(DashboardAPI.error(403, "The dashboard is only available from its local origin."))
            return
        }

        switch DashboardAPI.route(method: request.method, target: request.target) {
        case .error(let status):
            send(DashboardAPI.error(status, ThinkingProxy.reasonPhrase(for: status)))
        case .redirect:
            send(DashboardAPI.response(302, headers: ["Location": DashboardAPI.prefix + "/"]))
        case .file(let parts):
            guard let root, let file = DashboardAPI.fileURL(root: root, segments: parts),
                  let body = try? Data(contentsOf: file) else {
                send(DashboardAPI.error(404, "Dashboard file not found."))
                return
            }
            send(DashboardAPI.response(200, headers: [
                "Content-Type": DashboardAPI.contentType(file),
                "X-Frame-Options": "DENY"
            ], body: body))
        case .context:
            Task { @MainActor in
                let usage = await UsageEndpoint.respond(to: .init())
                let recording = await manager.recordingStatus()
                let accounts = AuthManager().loadAccountsSnapshot()
                let body = DashboardAPI.context(
                    version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev",
                    installed: manager.isInstalled, running: manager.isRunning, engineVersion: manager.installedVersion,
                    recording: recording,
                    models: DroidProxyModelCatalog.definitions,
                    accounts: ServiceType.allCases.flatMap { accounts[$0] ?? [] }, usage: usage.body
                )
                send(DashboardAPI.response(200, headers: ["Content-Type": "application/json"], body: body))
            }
        case .console:
            Task { @MainActor in
                let host = request.headers["host"]?.lowercased() == "localhost:\(proxyPort)" ? "localhost" : "127.0.0.1"
                guard case .success(let session) = await session(), let response = DashboardAPI.consoleResponse(
                    port: session.port, cookie: session.cookie, localhost: host == "localhost"
                ) else {
                    send(DashboardAPI.error(503, "Oh My CPA isn't ready to open its console. Try again shortly."))
                    return
                }
                send(response)
            }
        case .api(let path):
            Task { @MainActor in
                switch await session() {
                case .unavailable(let reason):
                    send(DashboardAPI.unavailable(reason))
                case .success(let session):
                    DashboardRelay(client: client, request: request, path: path) { [manager] in
                        await manager.apiSession(rejected: session)
                    }.start(session)
                }
            }
        }
    }

    private enum SessionResult {
        case success(OhMyCPAManager.APISession)
        case unavailable(DashboardAPI.UnavailableReason)
    }

    @MainActor private func session() async -> SessionResult {
        guard manager.isInstalled else { return .unavailable(.notInstalled) }
        if manager.isRunning {
            if let session = await manager.apiSession() { return .success(session) }
            if manager.isRunning { return .unavailable(.failed) }
        }
        if !manager.isInstalled { return .unavailable(.notInstalled) }
        if case .failed = manager.phase { return .unavailable(.failed) }
        guard manager.backendRunning() else { return .unavailable(.failed) }
        manager.startIfInstalled()
        return .unavailable(.starting)
    }

    fileprivate static func send(_ data: Data, to client: NWConnection) {
        client.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            client.cancel()
        })
    }
}

/// Looks at just the upstream status line to retry authentication once. All
/// other responses retain their original HTTP framing and stream with backpressure.
private final class DashboardRelay: @unchecked Sendable {
    private let client: NWConnection
    private let request: DashboardAPI.Request
    private let path: String
    private let refresh: @Sendable () async -> OhMyCPAManager.APISession?
    // The upstream callbacks and all mutations of relay state run on this queue.
    private let queue = DispatchQueue(label: "io.automaze.droidproxy.dashboard-relay")
    private var upstream: NWConnection?
    private var sentResponse = false
    private var ended = false
    private var retried = false

    init(client: NWConnection, request: DashboardAPI.Request, path: String,
         refresh: @escaping @Sendable () async -> OhMyCPAManager.APISession?) {
        self.client = client
        self.request = request
        self.path = path
        self.refresh = refresh
    }

    func start(_ session: OhMyCPAManager.APISession) {
        client.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.queue.async { [weak self] in self?.end() }
            default: break
            }
        }
        queue.async { self.connect(session) }
    }

    private func connect(_ session: OhMyCPAManager.APISession) {
        guard !ended, let port = NWEndpoint.Port(rawValue: UInt16(session.port)) else { return }
        let target = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        upstream = target
        target.stateUpdateHandler = { [self, weak target] state in
            guard let target, upstream === target else { return }
            switch state {
            case .ready:
                let wire = request.upstreamRequest(path: path, port: session.port, cookie: session.cookie)
                target.send(content: wire, completion: .contentProcessed { error in
                    if error != nil { self.fail() } else { self.receive(from: target) }
                })
            case .waiting, .failed: fail()
            default: break
            }
        }
        target.start(queue: queue)
    }

    private func receive(from target: NWConnection, prefix: Data = Data()) {
        target.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [self] data, _, complete, error in
            guard upstream === target, !ended else { return }
            var bytes = prefix
            if let data { bytes.append(data) }
            if !sentResponse {
                if let status = Self.statusLine(bytes) {
                    if status == 401, !retried {
                        retried = true
                        disconnectUpstream()
                        Task {
                            let session = await refresh()
                            queue.async {
                                if let session { self.connect(session) }
                                else { self.fail(DashboardAPI.unavailable(.failed, message: "Oh My CPA could not refresh its session.")) }
                            }
                        }
                        return
                    }
                } else if !complete, error == nil, bytes.count < 8192 {
                    receive(from: target, prefix: bytes)
                    return
                } else {
                    fail()
                    return
                }
                sentResponse = true
            }
            guard !bytes.isEmpty else { end(); return }
            let final = complete || error != nil
            client.send(content: bytes, contentContext: final ? .finalMessage : .defaultMessage, isComplete: final,
                        completion: .contentProcessed { sendError in
                self.queue.async {
                    if final || sendError != nil { self.end() }
                    else if self.upstream === target { self.receive(from: target) }
                }
            })
        }
    }

    private static func statusLine(_ bytes: Data) -> Int? {
        guard let eol = bytes.prefix(8192).range(of: Data([13, 10])),
              let line = String(data: bytes[..<eol.lowerBound], encoding: .utf8) else { return nil }
        let fields = line.split(separator: " ", maxSplits: 2)
        guard fields.count >= 2, fields[0].hasPrefix("HTTP/1."), let code = Int(fields[1]),
              (200...599).contains(code) else { return nil }
        return code
    }

    private func fail(_ response: Data = DashboardAPI.error(502, "Couldn't reach Oh My CPA.")) {
        guard !ended else { return }
        if sentResponse { end(); return }
        ended = true
        disconnectUpstream()
        DashboardEndpoint.send(response, to: client)
    }

    private func end() {
        guard !ended else { return }
        ended = true
        disconnectUpstream()
        client.cancel()
    }

    private func disconnectUpstream() {
        upstream?.stateUpdateHandler = nil
        upstream?.cancel()
        upstream = nil
    }
}
