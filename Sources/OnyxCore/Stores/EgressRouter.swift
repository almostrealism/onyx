//
// EgressRouter.swift
//
// Responsibility: Sending an integration's HTTP requests the way the user
//                 chose — from this device, or from one of their hosts —
//                 and remembering that choice (docs/egress.md).
// Scope: Store. One per app; routes persisted in UserDefaults, per
//        device (they name this device's hosts), never in shared state.
// Threading: `send` from any thread; completions on a background queue,
//            as URLSession's are.
//
// Through a host, requests queue per host and leave in batches: a poll's
// worth of requests becomes one script, one SSH round trip, one utility
// channel — a host has two, shared with stats and git, and a GitLab poll
// is a dozen requests.
//

import Foundation
import Combine

public final class EgressRouter: ObservableObject {

    public static let shared = EgressRouter()

    // MARK: - Routes

    private let defaults: UserDefaults
    private static func key(_ integration: Integration) -> String { "egress_route_\(integration.rawValue)" }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func route(for integration: Integration) -> EgressRoute {
        EgressRoute(stored: defaults.string(forKey: Self.key(integration)))
    }

    public func setRoute(_ route: EgressRoute, for integration: Integration) {
        guard route != self.route(for: integration) else { return }
        objectWillChange.send()
        defaults.set(route.stored, forKey: Self.key(integration))
        routeChanged.send(integration)
    }

    /// Fires after a route changes, so the integration can poll again.
    public let routeChanged = PassthroughSubject<Integration, Never>()

    // MARK: - Hosts

    /// A host a request can leave from, as the platform resolved it.
    public struct RelayHost {
        public let host: HostConfig
        public let transport: RemoteTransport
        /// Claim one of the host's utility channels; nil when none is
        /// free. Call the returned closure to give it back.
        public let acquire: () -> (() -> Void)?

        public init(host: HostConfig, transport: RemoteTransport,
                    acquire: @escaping () -> (() -> Void)?) {
            self.host = host
            self.transport = transport
            self.acquire = acquire
        }
    }

    /// Why a host can't take a request right now.
    public enum Unavailable: Error, Equatable {
        case removed
        case paused(String)
        case unreachable(String)
    }

    /// Installed by the app: the host with this id, ready to carry a
    /// request, or why not. Called on the main thread. Without one (the
    /// iPhone, tests) nothing can go through a host.
    public var resolveHost: ((UUID) -> Result<RelayHost, Unavailable>)?

    // MARK: - Sending

    /// Why a routed request failed. The descriptions say which host and
    /// what to do, since a failure here is about the route, not the
    /// service.
    public enum EgressError: LocalizedError, Equatable {
        case noRelay
        case hostRemoved
        case hostPaused(String)
        case hostUnreachable(String)
        case busy(String)
        case noCurl(String)
        case curl(host: String, message: String)
        case didNotRun(host: String, detail: String)
        case badRequest(String)

        public var errorDescription: String? {
            switch self {
            case .noRelay:
                return "This device can't send requests through a host"
            case .hostRemoved:
                return "The host these requests go through was removed — choose another in Settings"
            case .hostPaused(let h):
                return "Requests go through \(h), which is paused"
            case .hostUnreachable(let h):
                return "Requests go through \(h), which isn't connected"
            case .busy(let h):
                return "\(h) had no free connection for the request"
            case .noCurl(let h):
                return "\(h) has no curl to make the request with"
            case .curl(let h, let message):
                return "Through \(h): \(message)"
            case .didNotRun(let h, let detail):
                return "Through \(h): \(detail)"
            case .badRequest(let why):
                return "Request can't be relayed: \(why)"
            }
        }
    }

    public typealias Completion = (Data?, URLResponse?, Error?) -> Void

    /// Send `request` for `integration` along its route. Direct requests
    /// use `session`, exactly as before; the completion has URLSession's
    /// shape either way, so a caller changes one line.
    public func send(_ request: URLRequest, for integration: Integration,
                     session: URLSession, completion: @escaping Completion) {
        let route = self.route(for: integration)
        guard let hostID = route.hostID else {
            session.dataTask(with: request, completionHandler: completion).resume()
            return
        }
        guard let relayRequest = HTTPRelayScript.Request(request) else {
            Self.callback.async { completion(nil, nil, EgressError.badRequest("no URL")) }
            return
        }
        let pending = Pending(request: relayRequest, url: request.url, completion: completion)
        let start: () -> Void = { [weak self] in
            self?.resolve(hostID, for: pending, waited: 0)
        }
        if Thread.isMainThread { start() } else { DispatchQueue.main.async(execute: start) }
    }

    /// How long a request waits for its host to connect. At launch the
    /// first poll comes before the connection does; failing it would show
    /// an error until the next poll, minutes away.
    static let connectWait: TimeInterval = 20

    /// On main: find the host, and queue the request on it — waiting for
    /// a host that is still connecting, failing at once for one that is
    /// paused or gone.
    private func resolve(_ hostID: UUID, for pending: Pending, waited: TimeInterval) {
        guard let resolve = resolveHost else {
            Self.callback.async { pending.completion(nil, nil, EgressError.noRelay) }
            return
        }
        switch resolve(hostID) {
        case .success(let relay):
            queue(for: hostID).add(pending, relay: relay)
        case .failure(.unreachable) where waited < Self.connectWait:
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.resolve(hostID, for: pending, waited: waited + 1)
            }
        case .failure(let why):
            let error: EgressError
            switch why {
            case .removed: error = .hostRemoved
            case .paused(let h): error = .hostPaused(h)
            case .unreachable(let h): error = .hostUnreachable(h)
            }
            Self.callback.async { pending.completion(nil, nil, error) }
        }
    }

    // MARK: - Per-host queues

    struct Pending {
        let request: HTTPRelayScript.Request
        let url: URL?
        let completion: Completion
    }

    private static let callback = DispatchQueue(label: "onyx.egress.callback", attributes: .concurrent)
    private let lock = NSLock()
    private var queues: [UUID: HostQueue] = [:]

    private func queue(for hostID: UUID) -> HostQueue {
        lock.lock(); defer { lock.unlock() }
        if let q = queues[hostID] { return q }
        let q = HostQueue()
        queues[hostID] = q
        return q
    }

    /// One host's waiting requests, and the batch in flight.
    final class HostQueue {
        /// Requests arriving this close together go in one batch: a poll
        /// fires its requests in a burst.
        static let gather: TimeInterval = 0.15
        /// The most in one script. Each is a curl running in parallel.
        static let maxBatch = 12
        /// How long to wait for a free channel before giving up.
        static let channelWait: TimeInterval = 30

        private let work = DispatchQueue(label: "onyx.egress.host")
        private var pending: [Pending] = []
        private var relay: RelayHost?
        private var flushing = false

        func add(_ item: Pending, relay: RelayHost) {
            work.async {
                self.pending.append(item)
                self.relay = relay   // the latest: hosts get edited
                self.scheduleFlush()
            }
        }

        private func scheduleFlush() {
            guard !flushing, !pending.isEmpty else { return }
            flushing = true
            work.asyncAfter(deadline: .now() + Self.gather) { self.flush(waited: 0) }
        }

        private func flush(waited: TimeInterval) {
            guard let relay, !pending.isEmpty else { flushing = false; return }
            guard let release = relay.acquire() else {
                if waited >= Self.channelWait {
                    let failed = pending
                    pending = []
                    flushing = false
                    for p in failed { EgressRouter.callback.async {
                        p.completion(nil, nil, EgressError.busy(relay.host.label)) } }
                    return
                }
                work.asyncAfter(deadline: .now() + 0.5) { self.flush(waited: waited + 0.5) }
                return
            }
            let batch = Array(pending.prefix(Self.maxBatch))
            pending.removeFirst(batch.count)
            DispatchQueue.global(qos: .utility).async {
                let results = EgressRouter.run(batch.map(\.request), through: relay)
                release()
                for (p, result) in zip(batch, results) {
                    EgressRouter.callback.async { EgressRouter.deliver(result, for: p) }
                }
                self.work.async {
                    self.flushing = false
                    self.scheduleFlush()
                }
            }
        }
    }

    /// Run `requests` on the relay host as one script. Blocks.
    static func run(_ requests: [HTTPRelayScript.Request],
                    through relay: RelayHost) -> [Result<HTTPRelayScript.Response, EgressError>] {
        let label = relay.host.label
        let secrets = requests.flatMap(\.secrets)
        let script: String
        do {
            script = try HTTPRelayScript.script(for: requests)
        } catch {
            return requests.map { _ in .failure(.badRequest("a header or URL has a line break")) }
        }
        // `.pipe`, never a terminal: an interactive shell would write the
        // script — secrets and all — to its history file.
        let run = relay.transport.runScript(
            script, on: relay.host, delivery: .pipe,
            timeout: TimeInterval(HTTPRelayScript.requestTimeout + 15), label: "egress")
        guard let output = run.cleaned else {
            let detail = HTTPRelayScript.redact(run.failureDetail, secrets: secrets)
            DiagnosticLog.shared.record("egress", "\(label): \(detail)")
            return requests.map { _ in .failure(.didNotRun(host: label, detail: detail)) }
        }
        switch HTTPRelayScript.parse(output, count: requests.count) {
        case .noCurl:
            return requests.map { _ in .failure(.noCurl(label)) }
        case .responses(let responses):
            return responses.map { response in
                switch response {
                case .http: return .success(response)
                case .curlFailed(let why):
                    return .failure(.curl(host: label, message: HTTPRelayScript.redact(why, secrets: secrets)))
                case .missing:
                    return .failure(.didNotRun(host: label, detail: "no answer for this request"))
                }
            }
        }
    }

    private static func deliver(_ result: Result<HTTPRelayScript.Response, EgressError>, for p: Pending) {
        switch result {
        case .failure(let error):
            p.completion(nil, nil, error)
        case .success(.http(let status, let body)):
            let response = p.url.flatMap {
                HTTPURLResponse(url: $0, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
            }
            p.completion(body, response, nil)
        case .success:
            p.completion(nil, nil, EgressError.didNotRun(host: "", detail: "no answer"))
        }
    }
}
