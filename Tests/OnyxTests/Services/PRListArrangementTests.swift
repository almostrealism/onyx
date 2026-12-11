import XCTest
@testable import OnyxCore

/// Sorting open PRs by the user's label order, filtering them by label and
/// org, and grouping them (docs/pr-list.md).
final class PRListArrangementTests: XCTestCase {

    private func pr(_ n: Int, repo: String = "acme/app", labels: [String] = [],
                    merge: PRMergeStatus = .blocked) -> PullRequest {
        PullRequest(repoFullName: repo, number: n, title: "PR \(n)", url: "https://x/\(n)",
                    openCommentThreads: 0, mergeStatus: merge, headBranch: "b\(n)",
                    labels: labels.map { PRLabel(name: $0, colorHex: "112233") })
    }

    private func run(_ overall: PipelineOverallStatus, runningSince: TimeInterval? = nil) -> PRPipelineRun {
        PRPipelineRun(id: UUID().uuidString, prID: "", name: "CI", overall: overall,
                      runNumber: 1, attempt: 1, url: nil, updatedAt: nil,
                      activeJob: runningSince.map {
                          .init(name: "test", state: .running, since: Date(timeIntervalSince1970: $0))
                      })
    }

    // MARK: - Label order

    func testAPRRanksByTheEarliestOfItsLabelsInTheOrder() {
        let order = ["urgent", "review", "ready"]
        XCTAssertEqual(PRListArrangement.labelRank(pr(1, labels: ["ready", "review"]), order: order), 1)
        XCTAssertEqual(PRListArrangement.labelRank(pr(1, labels: ["urgent"]), order: order), 0)
        XCTAssertEqual(PRListArrangement.labelRank(pr(1, labels: ["dependencies"]), order: order), 3,
                       "a PR with none of the ordered labels goes after all that have one")
        XCTAssertEqual(PRListArrangement.labelRank(pr(1), order: order), 3)
    }

    func testSortingByLabelsKeepsTheForgeOrderWithinARank() {
        let prs = [pr(1), pr(2, labels: ["ready"]), pr(3, labels: ["urgent"]),
                   pr(4, labels: ["ready"]), pr(5)]
        XCTAssertEqual(PRListArrangement.byLabels(prs, order: ["urgent", "ready"]).map(\.number),
                       [3, 2, 4, 1, 5])
        XCTAssertEqual(PRListArrangement.byLabels(prs, order: []).map(\.number), [1, 2, 3, 4, 5],
                       "no order, no change")
    }

    // MARK: - CI activity, with labels as the tie-breaker

    /// The hybrid the user asked for: running PRs by when their job
    /// started (labels can't move them), then every failed PR as equals
    /// ordered by label, then every passed one by label.
    func testRunningByRecencyThenFailedByLabelThenPassedByLabel() {
        let passedPlain = pr(1)
        let failedPlain = pr(2)
        let runningOld = pr(3, labels: ["urgent"])
        let passedUrgent = pr(4, labels: ["urgent"])
        let failedUrgent = pr(5, labels: ["urgent"])
        let runningNew = pr(6)
        let byPR: [String: [PRPipelineRun]] = [
            passedPlain.id: [run(.success)], failedPlain.id: [run(.failure)],
            runningOld.id: [run(.running, runningSince: 100)],
            passedUrgent.id: [run(.success)], failedUrgent.id: [run(.failure)],
            runningNew.id: [run(.running, runningSince: 900)],
        ]
        let prs = [passedPlain, failedPlain, runningOld, passedUrgent, failedUrgent, runningNew]
        let runs = { (p: PullRequest) in byPR[p.id] ?? [] }

        XCTAssertEqual(PRListArrangement.byActivity(prs, labelOrder: ["urgent"], runs: runs).map(\.number),
                       [6, 3, 5, 2, 4, 1])
        XCTAssertEqual(PRListArrangement.byActivity(prs, runs: runs).map(\.number),
                       [6, 3, 2, 5, 1, 4], "without an order, the forge's order within a tier, as before")
        XCTAssertEqual(TodayState.ordered(prs, labelOrder: ["urgent"], runs: runs).map(\.number),
                       [6, 3, 5, 2, 4, 1], "the Today page and simple mode use the same order")
    }

    func testLabelsBreakATieBetweenJobsThatStartedTogether() {
        let plain = pr(1)
        let urgent = pr(2, labels: ["urgent"])
        let byPR = [plain.id: [run(.running, runningSince: 500)],
                    urgent.id: [run(.running, runningSince: 500)]]
        XCTAssertEqual(PRListArrangement.byActivity([plain, urgent], labelOrder: ["urgent"]) {
            byPR[$0.id] ?? []
        }.map(\.number), [2, 1])
    }

    // MARK: - Groups

    func testReadinessGroupsSortByLabelWithinEachGroup() {
        let prs = [pr(1, merge: .ready), pr(2, labels: ["urgent"]), pr(3),
                   pr(4, labels: ["urgent"], merge: .ready)]
        let groups = PRListArrangement.groups(prs, by: .readiness, labelOrder: ["urgent"]) { _ in [] }
        XCTAssertEqual(groups.map(\.title), ["READY TO MERGE", "NOT READY"])
        XCTAssertEqual(groups.map { $0.prs.map(\.number) }, [[4, 1], [2, 3]],
                       "labels sort inside a group, never across groups")
    }

    func testPipelineGroupsInOrderAndEmptyOnesAreLeftOut() {
        let a = pr(1), b = pr(2, labels: ["urgent"]), c = pr(3), d = pr(4), e = pr(5, labels: ["urgent"])
        let byPR: [String: [PRPipelineRun]] = [
            a.id: [run(.success)], b.id: [run(.success)],
            c.id: [run(.running, runningSince: 10)], d.id: [run(.running, runningSince: 20)],
            e.id: [run(.skipped)],
        ]
        let groups = PRListArrangement.groups([a, b, c, d, e], by: .pipeline, labelOrder: ["urgent"]) {
            byPR[$0.id] ?? []
        }
        XCTAssertEqual(groups.map(\.title), ["RUNNING", "PASSED", "NO CI"])
        XCTAssertEqual(groups.map { $0.prs.map(\.number) }, [[4, 3], [2, 1], [5]],
                       "running by recency; the rest by label")
    }

    func testNoGroupingIsOneUntitledList() {
        let groups = PRListArrangement.groups([pr(1), pr(2, labels: ["x"])], by: .none,
                                              labelOrder: ["x"]) { _ in [] }
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(groups[0].title, "")
        XCTAssertEqual(groups[0].prs.map(\.number), [2, 1])
    }

    // MARK: - Filters

    func testOrgIsTheTopLevelOwner() {
        XCTAssertEqual(pr(1, repo: "almostrealism/common").org, "almostrealism")
        XCTAssertEqual(pr(1, repo: "fivn/product_engineering/api").org, "fivn", "a GitLab top group")
    }

    func testFiltersMatchAnyWithinAKindAndAllAcrossKinds() {
        let filter = PRListFilter(labels: ["urgent", "ready"], orgs: ["acme"])
        XCTAssertTrue(filter.keeps(pr(1, labels: ["ready"])))
        XCTAssertFalse(filter.keeps(pr(1, labels: ["other"])))
        XCTAssertFalse(filter.keeps(pr(1, repo: "other/app", labels: ["urgent"])))
        XCTAssertTrue(PRListFilter().keeps(pr(1, repo: "other/app")))
        XCTAssertFalse(PRListFilter().isActive)
    }

    func testOrgChipsNeedTwoOrgsUnlessOneIsChosen() {
        XCTAssertEqual(PRListArrangement.offeredOrgs([pr(1), pr(2)], chosen: []), [])
        XCTAssertEqual(PRListArrangement.offeredOrgs([pr(1), pr(2, repo: "Beta/x")], chosen: []),
                       ["acme", "Beta"])
        XCTAssertEqual(PRListArrangement.offeredOrgs([pr(1)], chosen: ["gone"]), ["acme", "gone"],
                       "a chosen org stays offered, so it can be switched off")
    }

    func testLabelChipsAreTheMeaningfulOnesInTheSortOrder() {
        let prs = [pr(1, labels: ["size/S", "ready"]), pr(2, labels: ["urgent", "dependencies"])]
        let offered = { (meaningful: Set<String>, order: [String], chosen: Set<String>) in
            PRListArrangement.offeredLabels(prs, meaningful: meaningful, order: order, chosen: chosen)
                .map(\.name)
        }
        XCTAssertEqual(offered([], [], []), ["dependencies", "ready", "size/S", "urgent"],
                       "nothing chosen as meaningful: every label present")
        XCTAssertEqual(offered(["ready", "urgent", "absent"], ["urgent"], []), ["urgent", "ready"],
                       "only meaningful labels that are present, the sort order first")
        XCTAssertEqual(offered(["ready"], [], ["gone"]), ["gone", "ready"])
    }
}
