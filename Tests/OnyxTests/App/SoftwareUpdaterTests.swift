import XCTest
@testable import OnyxLib

/// Auto-update (docs/auto-update.md): when a copy of Onyx may update
/// itself, and that the bundle and the scripts agree on how.
final class SoftwareUpdaterTests: XCTestCase {

    private var root: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // App
            .deletingLastPathComponent()   // OnyxTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // package root
    }

    private func text(_ path: String) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    private let app = URL(fileURLWithPath: "/Applications/Onyx.app")
    private let feed = "https://github.com/almostrealism/onyx/releases/latest/download/appcast.xml"
    private let key = "pfIShU4dEXqPd5ObYNfDBiQWcXozk7estwzTnF9BamQ="

    func testAReleaseBundleWithAFeedAndAKeyUpdates() {
        let result = UpdaterAvailability.evaluate(
            bundleURL: app, info: ["SUFeedURL": feed, "SUPublicEDKey": key])
        XCTAssertEqual(result, .available(feed: URL(string: feed)!))
    }

    /// `swift run`: Bundle.main is the build directory.
    func testTheBuildDirectoryDoesNotUpdate() {
        let result = UpdaterAvailability.evaluate(
            bundleURL: URL(fileURLWithPath: "/x/.build/debug"),
            info: ["SUFeedURL": feed, "SUPublicEDKey": key])
        XCTAssertFalse(result.isAvailable)
    }

    /// install.sh removes the feed: a local build must not replace itself.
    func testABuildWithoutAFeedDoesNotUpdate() {
        XCTAssertFalse(UpdaterAvailability.evaluate(
            bundleURL: app, info: ["SUPublicEDKey": key]).isAvailable)
        XCTAssertFalse(UpdaterAvailability.evaluate(
            bundleURL: app, info: ["SUFeedURL": "http://example.com/appcast.xml",
                                   "SUPublicEDKey": key]).isAvailable,
                       "a feed must be https")
    }

    /// The checked-in plist has an empty key until scripts/sparkle-keys.sh
    /// runs; Sparkle would refuse to start, so we say why instead.
    func testABuildWithoutAKeyDoesNotUpdate() {
        let result = UpdaterAvailability.evaluate(
            bundleURL: app, info: ["SUFeedURL": feed, "SUPublicEDKey": " "])
        XCTAssertNotNil(result.reason)
    }

    /// The feed is the newest release's appcast — the asset release.sh
    /// attaches — on the repo the site links to.
    func testThePlistNamesTheLatestReleasesAppcast() throws {
        let data = try Data(contentsOf: root.appendingPathComponent("Sources/OnyxApp/Info.plist"))
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["SUFeedURL"] as? String, feed)
        XCTAssertNotNil(plist["SUPublicEDKey"] as? String, "the key entry scripts/sparkle-keys.sh fills")
        let site = try text("onyx-web/src/config/site.ts")
        XCTAssertTrue(site.contains("'https://github.com/almostrealism/onyx'"),
                      "the feed's repository is the one the site downloads from")
        let release = try text("release.sh")
        XCTAssertTrue(release.contains("\"appcast.xml\""), "release.sh must attach appcast.xml")
    }

    /// Both scripts that assemble a bundle embed the framework the binary
    /// links — without it the app doesn't start — and only install.sh
    /// drops the feed.
    func testTheScriptsEmbedSparkle() throws {
        for name in ["package.sh", "install.sh"] {
            XCTAssertTrue(try text(name).contains("Contents/Frameworks/Sparkle.framework"),
                          "\(name) must embed Sparkle.framework")
        }
        XCTAssertTrue(try text("install.sh").contains("Delete :SUFeedURL"))
        XCTAssertFalse(try text("package.sh").contains("Delete :SUFeedURL"))
    }

    /// Notarization rejects nested code signed by anyone else, so package.sh
    /// re-signs every executable part of the framework.
    func testPackageSignsSparklesNestedCode() throws {
        let package = try text("package.sh")
        for part in ["Installer.xpc", "Downloader.xpc", "Autoupdate", "Updater.app"] {
            XCTAssertTrue(package.contains(part), "package.sh must sign \(part)")
        }
    }
}
