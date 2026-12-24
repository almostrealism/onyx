//
// EgressModels.swift
//
// Responsibility: Which integrations can be reached FROM one of the
//                 user's hosts instead of from this device, and the route
//                 each one takes (docs/egress.md).
// Scope: Model. Plain values; `EgressRouter` (Stores) applies them.
//
// Why: access to a service is often decided by network policy — a GitLab
// group that only answers its company's address range, an API behind a
// VPN the workstation has and the laptop doesn't. The user's hosts are
// already where the work happens, so a request can be made from one of
// them. An integration names itself here; the router does the rest.
//

import Foundation

/// A service Onyx talks to over HTTP whose requests can be routed.
/// Adding one: a case here, its calls through `EgressRouter.send`, and
/// an `EgressRoutePicker` in its settings.
public enum Integration: String, CaseIterable, Codable, Sendable {
    case gitlab

    /// The name the user knows it by.
    public var label: String {
        switch self {
        case .gitlab: return "GitLab"
        }
    }
}

/// Where an integration's requests leave from.
public enum EgressRoute: Equatable, Hashable, Sendable {
    /// From this device, as any app would.
    case direct
    /// From the host with this id: a `curl` there, over the transport
    /// every other remote call rides.
    case viaHost(UUID)

    /// How it's stored: "direct", or the host's UUID.
    public var stored: String {
        switch self {
        case .direct: return "direct"
        case .viaHost(let id): return id.uuidString
        }
    }

    public init(stored: String?) {
        if let stored, let id = UUID(uuidString: stored) {
            self = .viaHost(id)
        } else {
            self = .direct
        }
    }

    public var hostID: UUID? {
        if case .viaHost(let id) = self { return id }
        return nil
    }
}
