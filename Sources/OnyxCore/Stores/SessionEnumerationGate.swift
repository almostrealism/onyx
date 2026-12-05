//
// SessionEnumerationGate.swift
//
// Responsibility: How often a host's sessions may be listed, app-wide —
//                 the floor between full passes, the last pass's result
//                 for whoever asks too soon, and which containers have no
//                 tmux to ask.
// Scope: Store. A thread-safe singleton shared by every window; nothing
//        is persisted.
//
// Issue #1: a long-running Onyx was listing every container's tmux
// sessions every ~5 s instead of once a minute — 12 `docker exec`s a
// pass, each costing Docker Desktop's VM ~1.5 core-seconds. Each window's
// terminal enumerates on its own 60 s timer and on its own triggers, and
// nothing bounded the total: n windows (or one that outlived its frame)
// meant n passes a minute, all over the same connection. The floor is
// here, below every window, so no combination of windows and triggers
// can exceed it.
//

import Foundation

public final class SessionEnumerationGate: @unchecked Sendable {
    public static let shared = SessionEnumerationGate()

    /// Who asked for a pass. Logged with every decision, so a loop shows
    /// up in the poller category with its cause.
    public enum Trigger: String, Sendable {
        /// The periodic timer.
        case timer
        /// The window started, or reconnected at the user's request,
        /// or something the user did changed the list (settings, kill,
        /// rename, key setup, a tmux install).
        case user
    }

    /// Automatic passes: at most one per host per this long, whichever
    /// window asks. The timer aims for 60 s; this leaves it room.
    public static let automaticFloor: TimeInterval = 50
    /// Passes the user caused still coalesce: two windows starting
    /// together, or a burst of reconnects, list a host once.
    public static let userFloor: TimeInterval = 5
    /// A container found without tmux isn't asked again for this long.
    /// Installing tmux in one is rare; a `docker exec` per container per
    /// pass is what cost the host its CPU.
    public static let noTmuxMemory: TimeInterval = 600

    public enum Decision: Equatable {
        /// List the host; call `finish` with the result.
        case run
        /// Too soon: use the last pass's result instead.
        case reuse([TmuxSession], ProbeStatus)
    }

    private struct Pass {
        var started: Date
        var sessions: [TmuxSession]?
        var probe: ProbeStatus = .ok
    }

    private let lock = NSLock()
    private var passes: [UUID: Pass] = [:]
    private var noTmux: [String: Date] = [:]   // "<hostID>/<container>" → when found

    init() {}

    public func begin(hostID: UUID, trigger: Trigger, now: Date = Date()) -> Decision {
        lock.lock()
        defer { lock.unlock() }
        let floor = trigger == .timer ? Self.automaticFloor : Self.userFloor
        if let pass = passes[hostID], now.timeIntervalSince(pass.started) < floor {
            if let sessions = pass.sessions {
                return .reuse(sessions, pass.probe)
            }
            // The pass in flight has no result yet. A timer can wait for
            // the next tick; the user's request runs, since it may be
            // what they're waiting on.
            if trigger == .timer { return .reuse([], .unreachable) }
        }
        passes[hostID] = Pass(started: now, sessions: passes[hostID]?.sessions,
                              probe: passes[hostID]?.probe ?? .ok)
        // The previous result stays until this pass finishes, so anyone
        // asking meanwhile reuses it rather than starting another.
        return .run
    }

    public func finish(hostID: UUID, sessions: [TmuxSession], probe: ProbeStatus) {
        lock.lock()
        defer { lock.unlock() }
        guard var pass = passes[hostID] else { return }
        pass.sessions = sessions
        pass.probe = probe
        passes[hostID] = pass
    }

    /// Forget a host's passes — it was paused, un-paused, or removed, and
    /// the next request should look for itself.
    public func forget(hostID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        passes[hostID] = nil
        let prefix = hostID.uuidString + "/"
        noTmux = noTmux.filter { !$0.key.hasPrefix(prefix) }
    }

    /// The host's sessions just changed because of something we did —
    /// killed, renamed or created one, installed tmux, set up a key — so
    /// the last pass is out of date and the next request must list.
    public func invalidate(hostID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        passes[hostID] = nil
    }

    // MARK: - Containers without tmux

    public func containerLacksTmux(hostID: UUID, container: String, now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let key = "\(hostID.uuidString)/\(container)"
        guard let found = noTmux[key] else { return false }
        if now.timeIntervalSince(found) < Self.noTmuxMemory { return true }
        noTmux[key] = nil
        return false
    }

    public func recordNoTmux(hostID: UUID, container: String, now: Date = Date()) {
        lock.lock()
        defer { lock.unlock() }
        noTmux["\(hostID.uuidString)/\(container)"] = now
    }
}
