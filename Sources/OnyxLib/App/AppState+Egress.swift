//
// AppState+Egress.swift
//
// Responsibility: Giving `EgressRouter` this Mac's hosts to send an
//                 integration's requests from (docs/egress.md).
// Scope: App. Installed once, by the window that starts the app-wide
//        services, before any of them polls.
//

import Foundation
import OnyxCore

extension AppState {

    /// Let the router reach hosts: the host by id, if it can carry a
    /// request now, with this window's transport and the host's own
    /// utility-channel gate — so a relayed poll counts against the same
    /// two channels as stats and git, and a paused host is never touched.
    func installEgressRelay() {
        EgressRouter.shared.resolveHost = { [weak self] hostID in
            guard let self, let host = self.host(for: hostID) else { return .failure(.removed) }
            if host.paused { return .failure(.paused(host.label)) }
            guard self.hostUsable(host) else { return .failure(.unreachable(host.label)) }
            return .success(EgressRouter.RelayHost(
                host: host, transport: self.transport,
                acquire: { [weak self] in self?.acquireUtilityChannel("egress", host: host) }))
        }
    }
}
