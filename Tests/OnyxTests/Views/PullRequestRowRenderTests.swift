import XCTest
import SwiftUI
import AppKit
@testable import OnyxCore
@testable import OnyxUI
@testable import OnyxLib

/// The detailed overlay's PR row: title, then repo, then labels with the
/// workflows after them — wrapping only when they don't fit. Set
/// ONYX_PRROW_RENDER_DIR to look.
@MainActor
final class PullRequestRowRenderTests: XCTestCase {

    private let now = Date()

    private func pr(_ n: Int, _ title: String, labels: [PRLabel]) -> PullRequest {
        PullRequest(repoFullName: "acme/api", number: n, title: title,
                    url: "https://github.com/acme/api/pull/\(n)", openCommentThreads: n % 3,
                    mergeStatus: .blocked, headBranch: "b\(n)", labels: labels)
    }

    private func run(_ name: String, _ overall: PipelineOverallStatus, job: String? = nil,
                     attempt: Int = 1) -> PRPipelineRun {
        PRPipelineRun(id: name, prID: "p", name: name, overall: overall, runNumber: 1, attempt: attempt,
                      url: nil, updatedAt: now.addingTimeInterval(-240),
                      activeJob: job.map { .init(name: $0, state: .running, since: now) })
    }

    private func height(_ view: some View, width: CGFloat) -> CGFloat {
        let r = ImageRenderer(content: view.frame(width: width))
        return r.nsImage?.size.height ?? 0
    }

    func testWorkflowsShareTheLabelsLineUntilTheyDontFit() throws {
        let agent = PRLabel(name: "agent: ready", colorHex: "c06bff")
        let many = ["needs-human", "perf", "backend", "security", "dependencies"]
            .map { PRLabel(name: $0, colorHex: "ffd06b") }
        let rows: [(PullRequest, [PRLabel], [PRPipelineRun])] = [
            (pr(1, "Retry policy for the ingest queue, with jittered backoff capped at thirty seconds", labels: [agent]),
             [agent], [run("CI", .running, job: "integration")]),
            (pr(2, "Billing settings page", labels: [agent] + many),
             [agent] + many, [run("CI", .failure, attempt: 2), run("E2E", .running, job: "chrome")]),
            (pr(3, "Pin the runner image", labels: []), [], [run("CI", .success)]),
        ]
        let width: CGFloat = 470
        let line = height(Text("x").monitorFont(size: 12), width: width)

        let view = VStack(alignment: .leading, spacing: 4) {
            ForEach(rows, id: \.0.id) { pr, labels, runs in
                PullRequestRow(pr: pr, runs: runs, labels: labels, accentColor: .onyxBlue)
            }
        }
        .padding(12)
        .frame(width: width, alignment: .leading)
        .background(Color.black)

        // A PR with one label and one workflow is three lines, not four.
        let first = height(PullRequestRow(pr: rows[0].0, runs: rows[0].2, labels: rows[0].1,
                                          accentColor: .onyxBlue), width: width)
        let manyRow = height(PullRequestRow(pr: rows[1].0, runs: rows[1].2, labels: rows[1].1,
                                            accentColor: .onyxBlue), width: width)
        XCTAssertLessThan(first, line * 4.2, "title, repo, labels+workflow")
        XCTAssertGreaterThan(manyRow, first, "many labels wrap to a fourth line")

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        if let dir = ProcessInfo.processInfo.environment["ONYX_PRROW_RENDER_DIR"],
           let tiff = image.tiffRepresentation,
           let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("pr-rows.png"))
        }
    }
}
