import XCTest
@testable import OnyxLib

/// Issue #1: a terminal view that outlives its window keeps its own
/// enumeration timer running.
final class TerminalViewLifetimeTests: XCTestCase {
    @MainActor
    func testATerminalViewIsFreedWhenReleased() {
        let state = AppState()
        weak var weakView: OnyxTerminalView?
        autoreleasepool {
            let view = OnyxTerminalView(appState: state)
            weakView = view
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNil(weakView, "OnyxTerminalView leaked")
    }
}
