import XCTest
@testable import OnyxCore

/// The script that makes an integration's requests on a host with curl,
/// and the reading of its answers (docs/egress.md). What matters most:
/// the token never reaches a command line.
final class HTTPRelayScriptTests: XCTestCase {

    private let token = "glpat-SECRET-0123456789"

    private func request(_ url: String = "https://gitlab.com/api/v4/user") -> HTTPRelayScript.Request {
        HTTPRelayScript.Request(url: url, headers: [(name: "PRIVATE-TOKEN", value: token)])
    }

    // MARK: - The script

    /// Every line holding the token is inside a curl config here-document,
    /// which no process's arguments include.
    func testTheTokenIsOnlyEverInsideACurlConfig() throws {
        let script = try HTTPRelayScript.script(for: [request(), request("https://gitlab.com/api/v4/x")])
        let lines = script.components(separatedBy: "\n")
        var inConfig = false
        for line in lines {
            if line.hasPrefix("curl ") {
                XCTAssertTrue(line.contains("-K -"), "curl reads its config from stdin: \(line)")
                XCTAssertFalse(line.contains(token))
                XCTAssertFalse(line.contains("gitlab.com"), "the URL is in the config too")
                inConfig = true
                continue
            }
            if line.hasPrefix("ONYX_HTTP_CONFIG_") { inConfig = false; continue }
            if line.contains(token) {
                XCTAssertTrue(inConfig, "token outside a config: \(line)")
                XCTAssertEqual(line, "header = \"PRIVATE-TOKEN: \(token)\"")
            }
        }
        XCTAssertEqual(lines.filter { $0.contains(token) }.count, 2)
    }

    /// The rules every remote script keeps (CLAUDE.md): zsh's history
    /// expansion, fish's `$?`, and the quote that can't ride in `-lc '…'`.
    func testTheScriptKeepsTheRemoteScriptRules() throws {
        let script = try HTTPRelayScript.script(for: [request(), request()])
        XCTAssertFalse(script.contains("!"))
        XCTAssertFalse(script.contains("$?"))
        XCTAssertFalse(script.contains("'"))
        XCTAssertTrue(script.contains("<<\"ONYX_HTTP_CONFIG_0\" &"), "quoted, so nothing in it expands")
        XCTAssertTrue(script.contains("\nwait\n"), "the requests run in parallel")
    }

    func testConfigValuesAreQuotedAndEscaped() throws {
        let config = try HTTPRelayScript.config(for: HTTPRelayScript.Request(
            url: "https://x/a?b=\"c\"", method: "POST",
            headers: [(name: "X", value: #"back\slash"#)]))
        XCTAssertEqual(config, [
            #"url = "https://x/a?b=\"c\"""#,
            "max-time = 20",
            "connect-timeout = 10",
            #"request = "POST""#,
            #"header = "X: back\\slash""#,
        ])
    }

    /// A line break would end the config line, and the next line would be
    /// read as an option of the attacker's choosing.
    func testALineBreakIsRefused() {
        let bad = HTTPRelayScript.Request(url: "https://x", headers: [(name: "A", value: "b\nurl = \"https://evil\"")])
        XCTAssertThrowsError(try HTTPRelayScript.script(for: [bad]))
    }

    func testAURLRequestBecomesARelayRequest() throws {
        var req = URLRequest(url: URL(string: "https://gitlab.com/api/v4/user")!)
        req.setValue(token, forHTTPHeaderField: "PRIVATE-TOKEN")
        let relay = try XCTUnwrap(HTTPRelayScript.Request(req))
        XCTAssertEqual(relay.url, "https://gitlab.com/api/v4/user")
        XCTAssertEqual(relay.method, "GET")
        XCTAssertEqual(relay.secrets, [token])
    }

    // MARK: - Reading the answers

    private func block(_ i: Int, said: String, body: String) -> String {
        """
        ---ONYX-HTTP \(i)---
        \(said)
        ---ONYX-HTTP-BODY \(i)---
        \(Data(body.utf8).base64EncodedString())
        ---ONYX-HTTP-END \(i)---
        """
    }

    func testResponsesAreReadInOrder() {
        let output = [block(0, said: "200", body: #"{"username":"me"}"#),
                      block(1, said: "curl: (6) Could not resolve host: gitlab.com\n000", body: ""),
                      block(2, said: "404", body: "nope")].joined(separator: "\n")
        XCTAssertEqual(HTTPRelayScript.parse(output, count: 4), .responses([
            .http(status: 200, body: Data(#"{"username":"me"}"#.utf8)),
            .curlFailed("curl: (6) Could not resolve host: gitlab.com"),
            .http(status: 404, body: Data("nope".utf8)),
            .missing,
        ]))
    }

    /// An echo of the script can put marker text ahead of the real output:
    /// the last of each is the one that counts.
    func testTheLastMarkerWins() {
        let echo = "echo \"---ONYX-HTTP $i---\"\n---ONYX-HTTP 0---\n---ONYX-HTTP-BODY 0---\n---ONYX-HTTP-END 0---"
        let output = echo + "\n" + block(0, said: "201", body: "made")
        XCTAssertEqual(HTTPRelayScript.parse(output, count: 1),
                       .responses([.http(status: 201, body: Data("made".utf8))]))
    }

    func testBase64WrappedOverLinesIsRead() {
        let body = String(repeating: "x", count: 300)
        let b64 = Data(body.utf8).base64EncodedString(options: .lineLength76Characters)
            .replacingOccurrences(of: "\r\n", with: "\n")
        let output = "---ONYX-HTTP 0---\n200\n---ONYX-HTTP-BODY 0---\n\(b64)\n---ONYX-HTTP-END 0---"
        XCTAssertEqual(HTTPRelayScript.parse(output, count: 1), .responses([.http(status: 200, body: Data(body.utf8))]))
    }

    func testAHostWithoutCurlSaysSo() {
        XCTAssertEqual(HTTPRelayScript.parse("---ONYX-HTTP-NOCURL---", count: 2), .noCurl)
    }

    func testSecretsAreRedacted() {
        XCTAssertEqual(HTTPRelayScript.redact("header = \"PRIVATE-TOKEN: \(token)\"", secrets: [token]),
                       "header = \"PRIVATE-TOKEN: •••\"")
    }

    // MARK: - Routes

    func testRoutesAreStoredPerIntegration() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "egress-test-\(UUID())"))
        let router = EgressRouter(defaults: defaults)
        XCTAssertEqual(router.route(for: .gitlab), .direct, "direct until chosen")
        let id = UUID()
        router.setRoute(.viaHost(id), for: .gitlab)
        XCTAssertEqual(EgressRouter(defaults: defaults).route(for: .gitlab), .viaHost(id))
        router.setRoute(.direct, for: .gitlab)
        XCTAssertEqual(router.route(for: .gitlab), .direct)
        XCTAssertEqual(EgressRoute(stored: "nonsense"), .direct)
    }
}
