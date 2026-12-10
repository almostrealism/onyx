import XCTest
import Combine
@testable import OnyxCore

/// Switching machines in the file browser: a host with no favorites used
/// to keep the last machine's folder — listing nothing, and failing on
/// every step from there. Nothing here touches a real host or real files.
final class FileBrowserHostSwitchTests: XCTestCase {

    /// Answers every call with "nothing" and remembers what was asked.
    private final class FakeTransport: RemoteTransport {
        let name = "fake"
        var scripts: [String] = []
        var reply = ""
        func execute(_ invocation: RemoteInvocation, on host: HostConfig, timeout: TimeInterval,
                     label: String) -> RemoteOutput {
            switch invocation {
            case .command(let c): scripts.append(c)
            case .script(let s, _): scripts.append(s)
            }
            return RemoteOutput(exit: 0, stdout: reply, stderr: "", timedOut: false)
        }
        func start(_ invocation: RemoteInvocation, on host: HostConfig, timeout: TimeInterval, label: String,
                   onOutput: @escaping (String) -> Void, onExit: @escaping (Int32) -> Void) -> RemoteJob {
            fatalError("unused")
        }
        func upload(_ localPath: String, to remotePath: String, on host: HostConfig, recursive: Bool,
                    timeout: TimeInterval, label: String) -> RemoteOutput { RemoteOutput(exit: 0, stdout: "", stderr: "", timedOut: false) }
        func download(_ remotePath: String, to localPath: String, from host: HostConfig, recursive: Bool,
                      timeout: TimeInterval, label: String) -> RemoteOutput { RemoteOutput(exit: 0, stdout: "", stderr: "", timedOut: false) }
    }

    private final class FakeEnvironment: RemoteEnvironment {
        let transport: RemoteTransport
        var activeHost: HostConfig?
        init(_ t: RemoteTransport, host: HostConfig) { transport = t; activeHost = host }
        func hostUsable(_ host: HostConfig?) -> Bool { false }   // never ask for suggestions
        func acquireUtilityChannel(_ label: String, host: HostConfig?) -> (() -> Void)? { {} }
        func reportSSHFailure(host: HostConfig?) {}
        var hostHealthChanged: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    }

    private let gpu = HostConfig(label: "gpu", ssh: SSHConfig(host: "gpu.example"))
    private let dev = HostConfig(label: "dev", ssh: SSHConfig(host: "dev.example"))
    private var foldersURL: URL!

    override func setUp() {
        foldersURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("onyx-folders-\(UUID().uuidString).json")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: foldersURL)
    }

    private func make(favoritesOn host: HostConfig? = nil, _ paths: [String] = []) throws
        -> (FileBrowserManager, FakeEnvironment) {
        if let host {
            let folders = paths.map { SavedFolder(path: $0, hostID: host.id) }
            try JSONEncoder().encode(folders).write(to: foldersURL)
        }
        let env = FakeEnvironment(FakeTransport(), host: gpu)
        return (FileBrowserManager(appState: env, savedFoldersURL: foldersURL), env)
    }

    func testAHostWithNoFavoritesOpensAtTheRoot() throws {
        let (browser, env) = try make(favoritesOn: gpu, ["/data/runs"])
        browser.followActiveHost()
        browser.navigateTo("/data/runs/42")
        env.activeHost = dev
        browser.followActiveHost()
        XCTAssertEqual(browser.currentPath, "/", "not gpu's /data/runs/42")
        XCTAssertEqual(browser.browsedHostID, dev.id)
        XCTAssertTrue(browser.pathHistory.isEmpty, "back must not lead to the other host's folders")
    }

    func testAHostWithFavoritesShowsThemToPickFrom() throws {
        let (browser, env) = try make(favoritesOn: dev, ["/srv/app"])
        browser.followActiveHost()
        browser.navigateTo("/data")
        env.activeHost = dev
        browser.followActiveHost()
        XCTAssertNil(browser.currentPath)
    }

    func testSwitchingBackReturnsToWhereYouWere() throws {
        let (browser, env) = try make()
        browser.followActiveHost()
        browser.navigateTo("/data/runs")
        env.activeHost = dev
        browser.followActiveHost()
        browser.navigateTo("/etc")
        env.activeHost = gpu
        browser.followActiveHost()
        XCTAssertEqual(browser.currentPath, "/data/runs")
        env.activeHost = dev
        browser.followActiveHost()
        XCTAssertEqual(browser.currentPath, "/etc")
    }

    /// The view calls it on every appearance; staying put must cost nothing.
    func testFollowingTheSameHostChangesNothing() throws {
        let (browser, _) = try make()
        browser.followActiveHost()
        browser.navigateTo("/data/runs")
        browser.followActiveHost()
        XCTAssertEqual(browser.currentPath, "/data/runs")
        XCTAssertEqual(browser.pathHistory, ["/"])
    }

    func testLandingPath() {
        XCTAssertEqual(FileBrowserManager.landingPath(remembered: "/x", favorites: ["/a"]), "/x")
        XCTAssertEqual(FileBrowserManager.landingPath(remembered: nil, favorites: []), "/")
        XCTAssertNil(FileBrowserManager.landingPath(remembered: nil, favorites: ["/a"]))
    }

    // MARK: - Suggested favorites

    func testSuggestionsComeSessionFirstThenHomeThenCodeFolders() {
        let output = """
        CWD /home/me/src/onyx
        HOME /home/me
        DIR /home/me/src
        DIR /home/me/projects
        """
        let found = FileBrowserManager.parseSuggestions(output)
        XCTAssertEqual(found.map(\.label), ["~/src/onyx", "~", "~/src", "~/projects"])
        XCTAssertEqual(found.map(\.why), ["this session", "home", "", ""])
    }

    /// A TTY may echo the script; an echoed line is never a suggestion. A
    /// session at the root, or in home, isn't offered twice.
    func testEchoesAndRepeatsAreDropped() {
        let output = """
        echo "HOME $HOME"
        CWD /home/me
        HOME /home/me
        CWD
        DIR $HOME/src
        """
        let found = FileBrowserManager.parseSuggestions(output)
        XCTAssertEqual(found.map(\.path), ["/home/me"])
        XCTAssertEqual(found.first?.why, "this session")
    }

    /// It runs in an interactive shell, maybe inside `$SHELL -lc '…'`.
    func testTheSuggestionScriptIsSafeForHostileShells() {
        let script = FileBrowserManager.suggestionScript(session: "main; rm -rf /")
        XCTAssertFalse(script.contains("'"))
        XCTAssertFalse(script.contains("!"))
        XCTAssertFalse(script.contains("*"))
        XCTAssertFalse(script.contains("rm -rf"), "the session name is sanitized")
        XCTAssertLessThan(script.utf8.count, 900, "under the ~1KB terminal ceiling")
        XCTAssertFalse(FileBrowserManager.suggestionScript(session: nil).contains("tmux"))
    }
}
