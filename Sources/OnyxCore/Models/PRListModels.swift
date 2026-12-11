//
// PRListModels.swift
//
// Responsibility: The user's choices about how an open-PR list is
//                 arranged — the label order PRs sort by, which labels
//                 and orgs the overlay shows, and how it groups them.
// Scope: Model. Plain values; `PRListArrangement` (Services) applies them.
//

import Foundation

/// How the overlay's OPEN PRs section splits its list.
public enum PRGrouping: String, CaseIterable, Codable {
    /// One list.
    case none
    /// Ready to merge, then everything else.
    case readiness
    /// By what the PR's CI is doing: running, failed, passed, none.
    case pipeline

    public var label: String {
        switch self {
        case .none:      return "No grouping"
        case .readiness: return "Ready to merge"
        case .pipeline:  return "Pipeline status"
        }
    }

    /// The menu button's short form.
    public var shortLabel: String {
        switch self {
        case .none:      return "group"
        case .readiness: return "by ready"
        case .pipeline:  return "by CI"
        }
    }
}

/// Which PRs the overlay shows, by label and by org. Empty means no
/// filter. Within a kind any match keeps a PR; across kinds both must.
public struct PRListFilter: Equatable {
    public var labels: Set<String>
    /// The top-level owner: a GitHub org or user, a GitLab top group.
    public var orgs: Set<String>

    public init(labels: Set<String> = [], orgs: Set<String> = []) {
        self.labels = labels
        self.orgs = orgs
    }

    public var isActive: Bool { !labels.isEmpty || !orgs.isEmpty }

    public func keeps(_ pr: PullRequest) -> Bool {
        if !orgs.isEmpty, !orgs.contains(pr.org) { return false }
        if !labels.isEmpty, !pr.labels.contains(where: { labels.contains($0.name) }) { return false }
        return true
    }
}

extension PullRequest {
    /// The first segment of the repo's path: "almostrealism" for
    /// almostrealism/common, the top group for a GitLab project however
    /// deep it sits.
    public var org: String {
        repoFullName.split(separator: "/").first.map(String.init) ?? repoFullName
    }
}

/// One group of the overlay's list, with what to call it.
public struct PRGroup: Equatable {
    public let title: String
    public let prs: [PullRequest]

    public init(title: String, prs: [PullRequest]) {
        self.title = title
        self.prs = prs
    }
}
