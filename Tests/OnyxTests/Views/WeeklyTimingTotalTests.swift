import XCTest
import SwiftUI
import AppKit
@testable import OnyxCore
@testable import OnyxUI
@testable import OnyxLib

/// The week's total under simple mode's Timing tiles: shown only when
/// there are two or more tiles to add up, and never counting agent hours.
/// Set ONYX_TIMING_RENDER_DIR to look.
@MainActor
final class WeeklyTimingTotalTests: XCTestCase {

    private func group(_ id: String, _ title: String, hours: Double, color: String = "66CCFF") -> TimingManager.TimingGroup {
        TimingManager.TimingGroup(
            id: id, title: title, color: color,
            dailyHours: [TimingManager.DailyTime(id: "d", dayLabel: "M", date: Date(), hours: hours, projects: [])],
            projectTotals: hours > 0 ? [TimingManager.ProjectTotal(title: title, color: color, hours: hours)] : [],
            totalWeekHours: hours, avgHoursPerWeekLast4: 0, avgHoursPerDayLast30: 0)
    }

    func testTheTotalIsTheCombinedWeekWhenThereAreTilesToAdd() {
        let a = group("a", "Onyx", hours: 12.5), b = group("b", "Rings", hours: 8)
        XCTAssertEqual(TimingManager.weekTotal(groups: [a, b], combined: group("c", "All", hours: 20.5)), 20.5)
    }

    func testOneTileHasNothingToAddUp() {
        let a = group("a", "Onyx", hours: 12.5)
        XCTAssertNil(TimingManager.weekTotal(groups: [a], combined: group("c", "All", hours: 12.5)))
        XCTAssertNil(TimingManager.weekTotal(groups: [a, group("b", "Rings", hours: 0)],
                                             combined: group("c", "All", hours: 12.5)),
                     "a project with no time this week draws no tile")
    }

    func testTheStripMakesRoomForTheTotal() {
        let titled = SimpleMonitorBody.bottomStripHeight(titledTimingTiles: true, fontScale: 1)
        let withTotal = SimpleMonitorBody.bottomStripHeight(titledTimingTiles: true, timingTotal: true, fontScale: 1)
        XCTAssertGreaterThan(withTotal, titled)
    }

    func testRender() throws {
        let groups = [group("a", "Onyx", hours: 14.3, color: "66CCFF"),
                      group("b", "Rings", hours: 9.5, color: "FF9F66"),
                      group("c", "Admin", hours: 2.25, color: "8CE99A")]
        let agents = group("ag", "Agents", hours: 41, color: TimingManager.agentColor)
        let view = HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .trailing, spacing: 3) {
                HStack(alignment: .center, spacing: 12) {
                    ForEach(groups) { WeeklyTimingTile(group: $0, showsTitle: true, accentColor: .onyxBlue) }
                }
                WeeklyTimingTotal(hours: 26.05).padding(.trailing, 2)
            }
            WeeklyTimingTile(group: agents, accentColor: .onyxBlue, isAgents: true)
        }
        .padding(12)
        .frame(height: SimpleMonitorBody.bottomStripHeight(titledTimingTiles: true, timingTotal: true, fontScale: 1))
        .background(Color.black)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.nsImage)
        if let dir = ProcessInfo.processInfo.environment["ONYX_TIMING_RENDER_DIR"],
           let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("timing-total.png"))
        }
    }
}
