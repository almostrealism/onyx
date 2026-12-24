import XCTest
import NIOCore
import NIOPosix
@testable import OnyxCore
@testable import OnyxSSH
import OnyxTestSupport

/// An integration's requests made FROM a host (docs/egress.md), end to
/// end: the router, over a real SSH connection to a private sshd, runs
/// curl there against a local HTTP server, and the answers come back.
final class EgressRelayTests: XCTestCase {

    private var sshd: LocalSSHD!
    private var host: HostConfig!
    private var transport: CountingTransport!
    private var router: EgressRouter!
    private var group: MultiThreadedEventLoopGroup!
    private var server: Channel!
    private var seen: SeenRequests!
    private let token = "glpat-relay-test-0123456789"

    override func setUpWithError() throws {
        do { sshd = try LocalSSHD.start() } catch let why as LocalSSHD.Unavailable { throw XCTSkip(why.description) }
        host = HostConfig(label: "relay-host", ssh: SSHConfig(host: sshd.hostName, user: sshd.user, port: sshd.port))
        let known = KnownHostsStore(url: nil)
        known.pin(host: sshd.hostName, port: sshd.port, key: sshd.hostPublicKey)
        let key = SSHIdentity(privateKey: try OpenSSHKeyFile.parse(String(contentsOf: sshd.clientKey, encoding: .utf8)),
                              source: "test key")
        transport = CountingTransport(NIOTransport(knownHosts: known, connectTimeout: 5,
                                                   identities: { _ in ([key], []) }))

        router = EgressRouter(defaults: UserDefaults(suiteName: "egress-it-\(UUID())")!)
        router.setRoute(.viaHost(host.id), for: .gitlab)
        let relay = EgressRouter.RelayHost(host: host, transport: transport, acquire: { {} })
        let hostID = host.id
        router.resolveHost = { id in id == hostID ? .success(relay) : .failure(.removed) }

        seen = SeenRequests()
        let seen = self.seen!
        group = MultiThreadedEventLoopGroup(numberOfThreads: 1)
        server = try ServerBootstrap(group: group)
            .childChannelInitializer { $0.pipeline.addHandler(TinyHTTP(seen: seen)) }
            .bind(host: "127.0.0.1", port: 0).wait()
    }

    override func tearDown() {
        server?.close(promise: nil)
        try? group?.syncShutdownGracefully()
        transport?.inner.disconnectAll()
        sshd?.stop()
        super.tearDown()
    }

    private func send(_ path: String, port: Int? = nil) -> XCTestExpectation {
        let done = expectation(description: path)
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port ?? server.localAddress!.port!)\(path)")!)
        req.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
        router.send(req, for: .gitlab, session: .shared) { [self] data, response, error in
            results.record(path, data: data, status: (response as? HTTPURLResponse)?.statusCode, error: error)
            done.fulfill()
        }
        return done
    }

    private let results = Results()

    func testRequestsGoFromTheHostInOneBatchWithTheTokenAsAHeader() {
        let a = send("/api/v4/user"), b = send("/api/v4/projects")
        wait(for: [a, b], timeout: 30)

        XCTAssertEqual(results.status("/api/v4/user"), 200, results.describe)
        XCTAssertEqual(results.body("/api/v4/user"), "you asked for /api/v4/user")
        XCTAssertEqual(results.body("/api/v4/projects"), "you asked for /api/v4/projects")
        XCTAssertEqual(seen.tokens, [token, token], "the token arrived as the header")
        XCTAssertEqual(transport.runs, 1, "both requests in one SSH round trip")
        XCTAssertEqual(transport.terminals, 0, "never through a terminal, which keeps history")
    }

    /// What `ps` on the host shows while the request is in flight: curl,
    /// and never the token. (The sshd is on this Mac, so its processes are
    /// ours to list.)
    func testTheTokenIsNotInAnyProcesssArguments() throws {
        let done = send("/slow")
        var sawCurl = false
        let deadline = Date().addingTimeInterval(1.8)
        while Date() < deadline {
            let ps = Process()
            ps.executableURL = URL(fileURLWithPath: "/bin/ps")
            ps.arguments = ["-axww", "-o", "args="]
            let pipe = Pipe()
            ps.standardOutput = pipe
            try ps.run()
            let listing = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            ps.waitUntilExit()
            XCTAssertFalse(listing.contains(token), "the token is in a process's arguments")
            if listing.contains("curl -sS -K -") { sawCurl = true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        }
        XCTAssertTrue(sawCurl, "the check only means something if curl was running")
        wait(for: [done], timeout: 30)
        XCTAssertEqual(results.status("/slow"), 200, results.describe)
    }

    func testAnHTTPErrorIsTheServersAnswer() {
        wait(for: [send("/status/404")], timeout: 30)
        XCTAssertEqual(results.status("/status/404"), 404, results.describe)
    }

    func testAnUnreachableServiceSaysWhatCurlSaid() {
        wait(for: [send("/x", port: 1)], timeout: 30)
        let error = results.error("/x")
        XCTAssertNotNil(error, results.describe)
        let text = error?.localizedDescription ?? ""
        XCTAssertTrue(text.hasPrefix("Through relay-host: curl: (7)"), text)
        XCTAssertFalse(text.contains(token))
    }

    func testAHostThatCantBeUsedFailsWithoutRunningAnything() {
        router.resolveHost = { _ in .failure(.paused("relay-host")) }
        wait(for: [send("/x")], timeout: 10)
        XCTAssertEqual(results.error("/x") as? EgressRouter.EgressError, .hostPaused("relay-host"))
        XCTAssertEqual(transport.runs, 0)
    }

    /// At launch the first poll comes before the connection: the request
    /// waits for the host rather than failing until the next poll.
    func testAHostStillConnectingIsWaitedFor() {
        let real = router.resolveHost!
        var asked = 0
        router.resolveHost = { id in
            asked += 1
            return asked < 3 ? .failure(.unreachable("relay-host")) : real(id)
        }
        wait(for: [send("/late")], timeout: 30)
        XCTAssertEqual(results.status("/late"), 200, results.describe)
        XCTAssertEqual(asked, 3)
    }

    // MARK: - Helpers

    final class Results {
        private let lock = NSLock()
        private var byPath: [String: (data: Data?, status: Int?, error: Error?)] = [:]
        func record(_ p: String, data: Data?, status: Int?, error: Error?) {
            lock.lock(); byPath[p] = (data, status, error); lock.unlock()
        }
        func status(_ p: String) -> Int? { lock.lock(); defer { lock.unlock() }; return byPath[p]?.status }
        func body(_ p: String) -> String? {
            lock.lock(); defer { lock.unlock() }
            return byPath[p]?.data.map { String(decoding: $0, as: UTF8.self) }
        }
        func error(_ p: String) -> Error? { lock.lock(); defer { lock.unlock() }; return byPath[p]?.error }
        var describe: String {
            lock.lock(); defer { lock.unlock() }
            return byPath.map { "\($0.key): \($0.value.status.map(String.init) ?? "-") \($0.value.error?.localizedDescription ?? "")" }
                .joined(separator: "; ")
        }
    }

    final class SeenRequests {
        private let lock = NSLock()
        private var _tokens: [String] = []
        func add(_ t: String) { lock.lock(); _tokens.append(t); lock.unlock() }
        var tokens: [String] { lock.lock(); defer { lock.unlock() }; return _tokens }
    }

    /// Enough HTTP/1.1 to answer curl: read to the blank line, record the
    /// token header, answer with the path (or the status it names).
    final class TinyHTTP: ChannelInboundHandler {
        typealias InboundIn = ByteBuffer
        typealias OutboundOut = ByteBuffer
        private var buffer = ""
        private let seen: SeenRequests
        init(seen: SeenRequests) { self.seen = seen }

        func channelRead(context: ChannelHandlerContext, data: NIOAny) {
            var bytes = unwrapInboundIn(data)
            buffer += bytes.readString(length: bytes.readableBytes) ?? ""
            guard buffer.contains("\r\n\r\n") else { return }
            let lines = buffer.components(separatedBy: "\r\n")
            let path = lines.first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            for line in lines where line.lowercased().hasPrefix("private-token:") {
                seen.add(line.dropFirst("private-token:".count).trimmingCharacters(in: .whitespaces))
            }
            let status = path.hasPrefix("/status/") ? Int(path.dropFirst("/status/".count)) ?? 500 : 200
            let body = "you asked for \(path)"
            let reply = "HTTP/1.1 \(status) X\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            var out = context.channel.allocator.buffer(capacity: reply.utf8.count)
            out.writeString(reply)
            let answer = NIOAny(out)
            // "/slow" holds the answer, so a test can look at the host
            // while curl is still running.
            let delay: TimeAmount = path == "/slow" ? .seconds(2) : .zero
            context.eventLoop.scheduleTask(in: delay) {
                context.writeAndFlush(answer).whenComplete { _ in context.close(promise: nil) }
            }
        }
    }

    /// The real transport, counting what it was asked to run.
    final class CountingTransport: RemoteTransport {
        let inner: NIOTransport
        private let lock = NSLock()
        private var _runs = 0, _terminals = 0
        init(_ inner: NIOTransport) { self.inner = inner }
        var runs: Int { lock.lock(); defer { lock.unlock() }; return _runs }
        var terminals: Int { lock.lock(); defer { lock.unlock() }; return _terminals }
        var name: String { "counting" }

        func execute(_ invocation: RemoteInvocation, on host: HostConfig, timeout: TimeInterval,
                     label: String) -> RemoteOutput {
            lock.lock()
            _runs += 1
            if case .script(_, true) = invocation { _terminals += 1 }
            lock.unlock()
            return inner.execute(invocation, on: host, timeout: timeout, label: label)
        }
        func start(_ invocation: RemoteInvocation, on host: HostConfig, timeout: TimeInterval, label: String,
                   onOutput: @escaping (String) -> Void, onExit: @escaping (Int32) -> Void) -> RemoteJob {
            inner.start(invocation, on: host, timeout: timeout, label: label, onOutput: onOutput, onExit: onExit)
        }
        func upload(_ l: String, to r: String, on h: HostConfig, recursive: Bool, timeout: TimeInterval,
                    label: String) -> RemoteOutput {
            inner.upload(l, to: r, on: h, recursive: recursive, timeout: timeout, label: label)
        }
        func download(_ r: String, to l: String, from h: HostConfig, recursive: Bool, timeout: TimeInterval,
                      label: String) -> RemoteOutput {
            inner.download(r, to: l, from: h, recursive: recursive, timeout: timeout, label: label)
        }
    }
}
