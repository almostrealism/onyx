//
// HTTPRelayScript.swift
//
// Responsibility: Turning HTTP requests into one shell script that makes
//                 them with `curl` on a remote host, and reading the
//                 responses back out of what it prints.
// Scope: Service. Pure functions: build, parse, redact.
//
// The rules a request carrying a secret has to keep (docs/egress.md):
//
//  - Nothing secret on a command line. Every curl reads its URL, method,
//    headers and body from a config on its stdin (`-K -`), fed by a
//    quoted here-document, so `ps` on the host shows only
//    `curl -sS -K - -o … -w …`.
//  - Never through a terminal. An interactive shell keeps history, and
//    zsh and bash write it to disk; the script would land in
//    ~/.zsh_history token and all. `EgressRouter` sends it with
//    `.pipe` delivery only, and a host whose shell refuses a pipe
//    (noexec) can't relay — that's reported, not worked around.
//  - Bodies come back as base64: the transport's text cleaning (\r
//    stripping, the TTY-echo heuristic) must never touch them.
//  - No `!` (zsh history expansion), no `$?` (fish), no glob in a path
//    position: the rules every remote script keeps (CLAUDE.md).
//
// Several requests go in one script and run in parallel on the host —
// one SSH round trip for a whole poll, and one utility channel, of the
// two a host allows.
//

import Foundation

public enum HTTPRelayScript {

    /// curl's own deadline for each request, seconds.
    public static let requestTimeout = 20

    /// A request reduced to what the relay sends.
    public struct Request: Equatable, Sendable {
        public let url: String
        public let method: String
        /// In order; values may be secret.
        public let headers: [(name: String, value: String)]
        public let body: Data?

        public init(url: String, method: String = "GET",
                    headers: [(name: String, value: String)] = [], body: Data? = nil) {
            self.url = url
            self.method = method
            self.headers = headers
            self.body = body
        }

        public init?(_ request: URLRequest) {
            guard let url = request.url?.absoluteString else { return nil }
            let headers = (request.allHTTPHeaderFields ?? [:])
                .sorted { $0.key < $1.key }
                .map { (name: $0.key, value: $0.value) }
            self.init(url: url, method: request.httpMethod ?? "GET",
                      headers: headers, body: request.httpBody)
        }

        public static func == (a: Request, b: Request) -> Bool {
            a.url == b.url && a.method == b.method && a.body == b.body
                && a.headers.map(\.name) == b.headers.map(\.name)
                && a.headers.map(\.value) == b.headers.map(\.value)
        }

        /// Values worth scrubbing from anything shown or logged.
        public var secrets: [String] {
            headers.map(\.value).filter { $0.count >= 6 }
        }
    }

    /// What came back for one request.
    public enum Response: Equatable, Sendable {
        /// The server answered: its status and body.
        case http(status: Int, body: Data)
        /// curl couldn't get an answer: its own words ("curl: (6) Could
        /// not resolve host: gitlab.com").
        case curlFailed(String)
        /// The script ended without saying anything about this one.
        case missing
    }

    /// The whole run's outcome.
    public enum Outcome: Equatable, Sendable {
        case responses([Response])
        /// The host has no curl.
        case noCurl
    }

    public enum BuildError: Error, Equatable {
        /// A newline or NUL in a URL, method or header: it would end the
        /// config line, and with it whatever came next.
        case unsafeCharacter(String)
    }

    // MARK: - Build

    static let marker = "ONYX-HTTP"

    /// One script for every request in `requests`, in order.
    public static func script(for requests: [Request]) throws -> String {
        var lines: [String] = []
        lines.append("if command -v curl >/dev/null 2>&1; then")
        lines.append("d=$(mktemp -d 2>/dev/null) || d=/tmp/onyx-http-$$")
        lines.append("mkdir -p \"$d\" && chmod 700 \"$d\"")
        for (i, request) in requests.enumerated() {
            if let body = request.body {
                // The body travels as base64 and is decoded on the host,
                // so any bytes at all survive the here-document.
                lines.append("base64 -d >\"$d/\(i)b\" 2>/dev/null <<\"ONYX_HTTP_BODY_\(i)\" || base64 -D >\"$d/\(i)b\" <<\"ONYX_HTTP_BODY_\(i)\"")
                let b64 = body.base64EncodedString(options: [.lineLength76Characters, .endLineWithLineFeed])
                lines.append(b64)
                lines.append("ONYX_HTTP_BODY_\(i)")
                lines.append(b64)
                lines.append("ONYX_HTTP_BODY_\(i)")
            }
            let bodyArg = request.body == nil ? "" : " --data-binary \"@$d/\(i)b\""
            lines.append("curl -sS -K -\(bodyArg) -o \"$d/\(i)\" -w \"%{http_code}\" >\"$d/\(i)c\" 2>&1 <<\"ONYX_HTTP_CONFIG_\(i)\" &")
            lines.append(contentsOf: try config(for: request))
            lines.append("ONYX_HTTP_CONFIG_\(i)")
        }
        lines.append("wait")
        let indexes = requests.indices.map(String.init).joined(separator: " ")
        lines.append("for i in \(indexes); do")
        lines.append("echo \"---\(marker) $i---\"; cat \"$d/${i}c\" 2>/dev/null; echo")
        lines.append("echo \"---\(marker)-BODY $i---\"; base64 <\"$d/$i\" 2>/dev/null")
        lines.append("echo \"---\(marker)-END $i---\"")
        lines.append("done")
        lines.append("rm -rf \"$d\"")
        lines.append("else echo \"---\(marker)-NOCURL---\"; fi")
        return lines.joined(separator: "\n")
    }

    /// The curl config for one request. Values are double-quoted, with
    /// `\` and `"` escaped — curl's own config syntax.
    static func config(for request: Request) throws -> [String] {
        func q(_ s: String) throws -> String {
            if s.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\0" }) {
                throw BuildError.unsafeCharacter(s.count > 40 ? String(s.prefix(40)) + "…" : s)
            }
            let escaped = s.replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            return "\"\(escaped)\""
        }
        var out = ["url = \(try q(request.url))",
                   "max-time = \(requestTimeout)",
                   "connect-timeout = 10"]
        if request.method != "GET" { out.append("request = \(try q(request.method))") }
        for header in request.headers {
            out.append("header = \(try q("\(header.name): \(header.value)"))")
        }
        return out
    }

    // MARK: - Parse

    /// The responses for `count` requests, from the script's cleaned
    /// output. Takes the LAST of each marker (CLAUDE.md: an echo can come
    /// first).
    public static func parse(_ output: String, count: Int) -> Outcome {
        if output.contains("---\(marker)-NOCURL---") { return .noCurl }
        let lines = output.components(separatedBy: "\n")
        var responses: [Response] = []
        for i in 0..<count {
            guard let start = lines.lastIndex(of: "---\(marker) \(i)---"),
                  let bodyAt = lines[start...].firstIndex(of: "---\(marker)-BODY \(i)---"),
                  let end = lines[bodyAt...].firstIndex(of: "---\(marker)-END \(i)---") else {
                responses.append(.missing)
                continue
            }
            // curl's -w output, after any error line it printed.
            let said = lines[(start + 1)..<bodyAt]
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let code = said.last.flatMap { Int($0) } ?? 0
            let b64 = lines[(bodyAt + 1)..<end].joined()
            let body = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) ?? Data()
            if code > 0 {
                responses.append(.http(status: code, body: body))
            } else {
                let why = said.dropLast(said.last == "000" ? 1 : 0).joined(separator: " ")
                responses.append(.curlFailed(why.isEmpty ? "no response" : why))
            }
        }
        return .responses(responses)
    }

    // MARK: - Redact

    /// `text` with every secret replaced — for anything about to be shown
    /// or logged that came from a run whose script held them.
    public static func redact(_ text: String, secrets: [String]) -> String {
        secrets.reduce(text) { $0.replacingOccurrences(of: $1, with: "•••") }
    }
}
