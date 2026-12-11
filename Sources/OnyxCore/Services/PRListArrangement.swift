//
// PRListArrangement.swift
//
// Responsibility: Putting a list of open PRs in order — by the user's
//                 label order, by what their CI is doing, or both — and
//                 splitting it into groups.
// Scope: Service. Pure functions over Models, so every order is testable.
//
// The label order is a tie-breaker wherever the list is ordered by CI
// activity: a PR with a job running is placed by when that job started,
// and two of those only tie if they started at the same instant. Where it
// does its work is among PRs whose CI is finished: with it on, every
// failed PR counts as equal (and so does every passed one), so the
// labels decide their order — running by recency, then failed by label,
// then passed by label. Within one label rank the forge's order is kept,
// so the list doesn't reshuffle on every poll.
//
// With a grouping chosen, the labels sort WITHIN each group, never across
// them, or the groups would stop being groups.
//

import Foundation

public enum PRListArrangement {

    // MARK: - Labels

    /// Where a PR sits in the user's label order: the position of the
    /// earliest of its labels that the order names. A PR carrying none of
    /// them comes after every PR that carries one.
    public static func labelRank(_ pr: PullRequest, order: [String]) -> Int {
        var best = order.count
        for label in pr.labels {
            if let i = order.firstIndex(of: label.name), i < best { best = i }
        }
        return best
    }

    /// `prs` by label rank, keeping their order within a rank. An empty
    /// order changes nothing.
    public static func byLabels(_ prs: [PullRequest], order: [String]) -> [PullRequest] {
        guard !order.isEmpty else { return prs }
        return prs.enumerated().sorted { a, b in
            let (ra, rb) = (labelRank(a.element, order: order), labelRank(b.element, order: order))
            return ra != rb ? ra < rb : a.offset < b.offset
        }.map(\.element)
    }

    // MARK: - By CI activity

    /// How interesting a PR is at a glance, lowest first.
    ///
    /// The question is what is happening, so a PR with something in
    /// flight outranks one that is merely broken, and a broken one
    /// outranks one that is finished and green. A green PR needs nothing
    /// from you, which is why it goes last and is the first dropped when
    /// a list overflows.
    public enum Interest: Int, Comparable {
        case busy = 0        // something running or queued
        case failing = 1     // nothing in flight, but something is red
        case settled = 2     // finished, nothing failing

        public static func < (a: Interest, b: Interest) -> Bool { a.rawValue < b.rawValue }

        public static func of(_ runs: [PRPipelineRun]) -> Interest {
            if PRPipelineRun.mostRecentlyActive(runs) != nil { return .busy }
            if runs.contains(where: \.needsAttention) { return .failing }
            return .settled
        }
    }

    /// Busy PRs first, most recently busy at the top, then failing ones,
    /// then settled ones (`Interest`). Within the failing and
    /// settled tiers the label order decides, then the forge's order; in
    /// the busy tier labels only break an exact tie of start times.
    public static func byActivity(_ prs: [PullRequest],
                                  labelOrder: [String] = [],
                                  runs: (PullRequest) -> [PRPipelineRun]) -> [PullRequest] {
        let keyed = prs.enumerated().map { item -> (offset: Int, pr: PullRequest,
                                                   interest: Interest,
                                                   since: Date?, rank: Int) in
            let r = runs(item.element)
            let interest = Interest.of(r)
            let since = interest == .busy ? PRPipelineRun.mostRecentlyActive(r)?.activeJob?.since : nil
            return (item.offset, item.element, interest, since,
                    labelOrder.isEmpty ? 0 : labelRank(item.element, order: labelOrder))
        }
        return keyed.sorted { a, b in
            if a.interest != b.interest { return a.interest < b.interest }
            // Inside the busy tier, the newest thing to have started or
            // been queued is the one worth reading first.
            if a.interest == .busy, let sa = a.since, let sb = b.since, sa != sb {
                return sa > sb
            }
            if a.rank != b.rank { return a.rank < b.rank }
            return a.offset < b.offset
        }.map(\.pr)
    }

    // MARK: - Groups

    /// `prs`, already filtered and in the forge's order, split by
    /// `grouping` and ordered within each group. Empty groups are left
    /// out. `.none` is one untitled group.
    ///
    /// Within a group: by label order when there is one, else as given.
    /// The pipeline grouping's RUNNING group is the exception — it is
    /// ordered by when each PR's job started, the labels breaking ties,
    /// as everywhere the list follows CI activity.
    public static func groups(_ prs: [PullRequest], by grouping: PRGrouping,
                              labelOrder: [String] = [],
                              runs: (PullRequest) -> [PRPipelineRun]) -> [PRGroup] {
        switch grouping {
        case .none:
            return [PRGroup(title: "", prs: byLabels(prs, order: labelOrder))]

        case .readiness:
            let ready = prs.filter { $0.mergeStatus == .ready }
            let rest = prs.filter { $0.mergeStatus != .ready }
            return [PRGroup(title: "READY TO MERGE", prs: byLabels(ready, order: labelOrder)),
                    PRGroup(title: "NOT READY", prs: byLabels(rest, order: labelOrder))]
                .filter { !$0.prs.isEmpty }

        case .pipeline:
            var buckets: [PipelineGroup: [PullRequest]] = [:]
            for pr in prs { buckets[PipelineGroup.of(runs(pr)), default: []].append(pr) }
            return PipelineGroup.allCases.compactMap { group in
                guard let members = buckets[group], !members.isEmpty else { return nil }
                let ordered = group == .running
                    ? byActivity(members, labelOrder: labelOrder, runs: runs)
                    : byLabels(members, order: labelOrder)
                return PRGroup(title: group.title, prs: ordered)
            }
        }
    }

    /// The pipeline grouping's groups, in the order they're listed.
    public enum PipelineGroup: Int, CaseIterable, Comparable {
        case running, failed, passed, noCI

        public static func < (a: PipelineGroup, b: PipelineGroup) -> Bool { a.rawValue < b.rawValue }

        public var title: String {
            switch self {
            case .running: return "RUNNING"
            case .failed:  return "FAILED"
            case .passed:  return "PASSED"
            case .noCI:    return "NO CI"
            }
        }

        /// Running or queued counts as running; a PR whose runs are all
        /// skipped or unknown has nothing to say, like one with none.
        public static func of(_ runs: [PRPipelineRun]) -> PipelineGroup {
            if PRPipelineRun.mostRecentlyActive(runs) != nil { return .running }
            guard let settled = PRPipelineRun.settledSummary(runs) else { return .noCI }
            return settled.failing ? .failed : .passed
        }
    }

    // MARK: - Filter chips

    /// The orgs to offer as chips: those among `prs`, plus any already
    /// chosen, by name. Fewer than two (and none chosen) offers nothing —
    /// one org can't be narrowed.
    public static func offeredOrgs(_ prs: [PullRequest], chosen: Set<String>) -> [String] {
        let present = Set(prs.map(\.org))
        guard present.count > 1 || !chosen.isEmpty else { return [] }
        return Array(present.union(chosen))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// The labels to offer as chips, with their colors: of the labels on
    /// `prs`, the ones the user has said matter — switched on to show, or
    /// placed in the sort order — or every one when they've said nothing
    /// yet. Anything already chosen stays offered, so it can be unchosen.
    /// In the sort order's order, then by name.
    public static func offeredLabels(_ prs: [PullRequest], meaningful: Set<String>,
                                     order: [String], chosen: Set<String>,
                                     colors: [String: String] = [:]) -> [PRLabel] {
        var present: [String: String] = [:]
        for pr in prs { for label in pr.labels where !label.name.isEmpty {
            present[label.name] = present[label.name] ?? label.colorHex
        } }
        var names = Set(present.keys)
        if !meaningful.isEmpty { names = names.intersection(meaningful) }
        names.formUnion(chosen)
        return names.sorted { a, b in
            let (ia, ib) = (order.firstIndex(of: a) ?? order.count, order.firstIndex(of: b) ?? order.count)
            if ia != ib { return ia < ib }
            return a.localizedCaseInsensitiveCompare(b) == .orderedAscending
        }.map { PRLabel(name: $0, colorHex: present[$0] ?? colors[$0] ?? "") }
    }
}
