import XCTest
@testable import OnyxCore
@testable import OnyxLib

/// Issue #1: a long-running Onyx listed every container's tmux sessions
/// every ~5 s instead of once a minute, and pausing the host didn't stop it.
final class SessionEnumerationGateTests: XCTestCase {
    private let host = UUID()
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let listed = [TmuxSession(name: "main", source: .host(hostID: UUID()))]

    /// However many windows' timers fire, a host is listed once per floor.
    func testTimersFromManyWindowsListAHostOncePerFloor() {
        let gate = SessionEnumerationGate()
        XCTAssertEqual(gate.begin(hostID: host, trigger: .timer, now: t0), .run)
        gate.finish(hostID: host, sessions: listed, probe: .ok)
        var runs = 1
        // Twelve windows, each ticking every 5 s for two minutes: the
        // reporter's rate.
        for second in stride(from: 5, through: 120, by: 5) {
            for _ in 0..<12 {
                let now = t0.addingTimeInterval(TimeInterval(second))
                if gate.begin(hostID: host, trigger: .timer, now: now) == .run {
                    runs += 1
                    gate.finish(hostID: host, sessions: listed, probe: .ok)
                }
            }
        }
        XCTAssertEqual(runs, 3, "0 s, 50 s, 100 s")
    }

    func testTooSoonReusesTheLastResult() {
        let gate = SessionEnumerationGate()
        _ = gate.begin(hostID: host, trigger: .timer, now: t0)
        gate.finish(hostID: host, sessions: listed, probe: .ok)
        XCTAssertEqual(gate.begin(hostID: host, trigger: .timer, now: t0.addingTimeInterval(10)),
                       .reuse(listed, .ok))
    }

    /// The user's own requests coalesce over a few seconds, not a minute.
    func testUserRequestsHaveAShortFloor() {
        let gate = SessionEnumerationGate()
        _ = gate.begin(hostID: host, trigger: .timer, now: t0)
        gate.finish(hostID: host, sessions: listed, probe: .ok)
        XCTAssertNotEqual(gate.begin(hostID: host, trigger: .user, now: t0.addingTimeInterval(2)), .run)
        XCTAssertEqual(gate.begin(hostID: host, trigger: .user, now: t0.addingTimeInterval(6)), .run)
    }

    /// While a pass is still running, a timer waits and leaves the list
    /// alone (`.unreachable` keeps the topology as it is).
    func testATimerDuringTheFirstPassWaits() {
        let gate = SessionEnumerationGate()
        _ = gate.begin(hostID: host, trigger: .user, now: t0)
        XCTAssertEqual(gate.begin(hostID: host, trigger: .timer, now: t0.addingTimeInterval(1)),
                       .reuse([], .unreachable))
    }

    /// A kill or rename must not be answered with the list from before it.
    func testInvalidateMakesTheNextRequestList() {
        let gate = SessionEnumerationGate()
        _ = gate.begin(hostID: host, trigger: .user, now: t0)
        gate.finish(hostID: host, sessions: listed, probe: .ok)
        gate.invalidate(hostID: host)
        XCTAssertEqual(gate.begin(hostID: host, trigger: .user, now: t0.addingTimeInterval(1)), .run)
    }

    func testAContainerWithoutTmuxIsRememberedForAWhile() {
        let gate = SessionEnumerationGate()
        gate.recordNoTmux(hostID: host, container: "db", now: t0)
        XCTAssertTrue(gate.containerLacksTmux(hostID: host, container: "db", now: t0.addingTimeInterval(60)))
        XCTAssertFalse(gate.containerLacksTmux(hostID: host, container: "web", now: t0))
        XCTAssertFalse(gate.containerLacksTmux(hostID: UUID(), container: "db", now: t0))
        XCTAssertFalse(gate.containerLacksTmux(
            hostID: host, container: "db",
            now: t0.addingTimeInterval(SessionEnumerationGate.noTmuxMemory + 1)))
    }

    /// docker exec's exit status is what tells "no tmux" from "no sessions".
    func testTheContainerScriptKeepsItsExitStatus() {
        let script = TmuxSessions.listScript(container: "web")
        XCTAssertFalse(script.contains("|| true"), "the status is the signal")
        XCTAssertFalse(script.contains("$?"), "a fish login shell has no $?")
        XCTAssertFalse(script.contains("'"), "it travels inside $SHELL -lc '…'")
        XCTAssertTrue(TmuxSessions.listScript().hasSuffix("|| true"), "the host's own list is unchanged")
        XCTAssertTrue(TmuxSessions.containerLacksTmux(exitCode: 127))
        XCTAssertTrue(TmuxSessions.containerLacksTmux(exitCode: 126))
        XCTAssertFalse(TmuxSessions.containerLacksTmux(exitCode: 1), "no server: tmux is there")
        XCTAssertFalse(TmuxSessions.containerLacksTmux(exitCode: 255), "ssh's, the connection")
        XCTAssertFalse(TmuxSessions.containerLacksTmux(exitCode: 0))
    }

    /// Each window holds its own copy of the hosts. A pause set in one
    /// must reach the others, or they keep listing the host. (Posted by
    /// hand: setHostPaused saves the real hosts.json.)
    func testAPauseReachesEveryWindow() {
        let b = AppState()
        let h = HostConfig(label: "docker-box", ssh: SSHConfig(host: "box.example"))
        b.hosts = [h]
        NotificationCenter.default.post(name: .hostPauseChanged, object: nil,
                                        userInfo: ["hostID": h.id, "paused": true])
        XCTAssertTrue(b.hostIsPaused(h.id))
        NotificationCenter.default.post(name: .hostPauseChanged, object: nil,
                                        userInfo: ["hostID": h.id, "paused": false])
        XCTAssertFalse(b.hostIsPaused(h.id))
    }

    /// The sending half: setHostPaused announces it.
    func testSetHostPausedAnnouncesIt() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/OnyxLib/App/AppState+SSH.swift"),
            encoding: .utf8)
        let body = try XCTUnwrap(source.range(of: "func setHostPaused").map { String(source[$0.lowerBound...].prefix(700)) })
        XCTAssertTrue(body.contains(".hostPauseChanged"))
    }
}
