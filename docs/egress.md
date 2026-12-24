# Requests from a host (egress routes)

Access to a service is often decided by network policy. Examples are a
GitLab group that only answers its company's IP range, or an API behind a
VPN that the workstation has and the laptop doesn't. Onyx already
connects to the user's hosts, so an integration's requests can be made
**from** one of them.

GitLab is the first integration to use this. The machinery is general:
any HTTP integration can be routed with a few lines (see "Adding an
integration").

## Using it

Settings → Pull requests → GITLAB → **SEND REQUESTS FROM**:

- **This Mac** is the default and works as it always has.
- **Any remote host** in Settings → Hosts. Local hosts aren't listed,
  since a local host is this Mac.

**Test** asks GitLab who the token belongs to, along the chosen route,
and prints the answer or the exact failure. That's how you find out
whether a policy lets the route through.

The route is **per Mac**: it names this Mac's hosts, so it isn't a shared
setting. The iPhone always goes direct.

What the host needs:
- a working connection (it's an Onyx host);
- `curl`, `base64` and `mktemp`, which every Linux and macOS has;
- a login shell that runs a piped script (see below).

## How it works

`EgressRouter` (OnyxCore/Stores) holds a route per `Integration`. Callers
hand it a `URLRequest` and get back URLSession's `(Data?, URLResponse?,
Error?)`, so routing a call site is a one-line change:

```swift
EgressRouter.shared.send(req, for: .gitlab, session: session) { data, response, error in … }
```

**Direct** routes go to `session.dataTask`, unchanged.

**Through a host:**

1. **Resolve the host.** On the main thread, `resolveHost`, installed by
   the Mac app at launch (`AppState+Egress.swift`), returns the host, the
   transport, and the host's utility-channel gate.
   - A paused or removed host fails at once.
   - A host that is still connecting is waited for, up to 20 s. At launch
     the first poll comes before the connection does.
2. **Queue per host.** Requests that arrive within 150 ms go out as one
   batch of up to 12. A GitLab poll is a dozen requests in a burst, and a
   host has only **two** utility channels, shared with stats and git, so
   one round trip and one channel per batch matters. While the channel is
   busy the batch waits, up to 30 s, and then fails as "busy".
3. **One script per batch** (`HTTPRelayScript`). Each request is a `curl`
   started in the background, then `wait`. Each one's status, any curl
   error and the body (base64) are printed between markers.
4. **Parse.** Markers are read last-occurrence-first. Each request gets
   one of:
   - the server's status and body;
   - curl's own error ("curl: (7) Failed to connect…");
   - "no answer".

### Keeping the token secret

- **Never on a command line.** Each curl reads its URL, method and
  headers from a config on stdin (`curl -sS -K -`), fed by a quoted
  here-document. `ps` on the host shows only `curl -sS -K - -o … -w …`.
  `EgressRelayTests.testTheTokenIsNotInAnyProcesssArguments` lists the
  processes while a request is in flight and checks this.
- **Never through a terminal.** The script is always sent with `.pipe`
  delivery, which means a non-interactive shell and no history. The usual
  `.pipeThenTerminal` fallback would run it in an interactive shell, and
  zsh and bash write that history, script and token included, to disk. So
  a host whose shell refuses piped scripts (the noexec case, CLAUDE.md)
  **can't relay**. It fails with the usual "never ran the script" detail
  rather than falling back.
- **Config values are quoted and escaped**, and a line break anywhere is
  refused. Otherwise a crafted header could add curl options of its own.
- **Error text is redacted**: any header value is replaced with `•••`
  before it is shown or logged.
- **Temp files:** responses land in a `mktemp -d` folder (mode 700), which
  is removed once the batch is read. Older bash versions write a
  here-document to a private temp file while it is read. Only the
  user and root can read either.

### Rules every remote script keeps

The script has no `!`, no `$?` and no `'` (`HTTPRelayScriptTests`). It
travels by pipe only, so the ~1 KB terminal budget doesn't apply.

## Adding an integration

1. Add a case to `Integration` (`EgressModels.swift`), with its label.
2. Send each of its requests with `EgressRouter.shared.send(req, for:
   .yours, session: session) { … }` instead of `session.dataTask(…)
   .resume()`.
3. Put an `EgressRoutePicker(integration: .yours, hosts:, test:,
   onChange:)` in its settings. `test` should make one cheap
   authenticated call, as `GitLabMergeRequestManager.testConnection`
   does.

Nothing else changes: routing, batching, the channel gate, pause and
connection handling, secrecy and error wording are all the router's.

## Tests

- `HTTPRelayScriptTests` (unit):
  - the token appears only inside curl configs;
  - the script keeps the remote-script rules;
  - config values are escaped and line breaks refused;
  - parsing, including last-marker-wins and wrapped base64;
  - redaction, and route storage.
- `EgressRelayTests` (integration, real sshd via `LocalSSHD`, real curl,
  a local HTTP server):
  - two requests make one round trip, and the token arrives as a header;
  - no terminal is used;
  - an HTTP error comes back as the server's status;
  - an unreachable service comes back as curl's own words, with no token
    in them;
  - a paused host runs nothing;
  - a host that is still connecting is waited for;
  - `ps` never shows the token.
