# Onyx — Project Guide for Claude

Onyx is a macOS terminal-first overlay app: jet-black translucent window, always-connected SSH + tmux sessions, built-in notes, command palette, file browser with git integration, monitoring overlay, Claude Code hook integration, browser tabs, and more.

## Build & test

```
swift build     # or ./run.sh
swift test
```

Dependencies: SwiftTerm 1.2+ via SPM. Main target `Onyx` is an executableTarget that links `OnyxLib` (Managers, App, Views — the Mac app), which builds on `OnyxCore` (Models, Stores, Services — no AppKit, builds for iOS too) and `OnyxSSH` (the in-process SSH client, SwiftNIO SSH — what the iOS apps connect with). `OnyxMCP` is a separate cross-platform (macOS + Linux) executable.

```
xcodebuild -scheme OnyxCore -destination 'generic/platform=iOS Simulator' build   # the core's iOS build; CI runs it
xcodebuild -scheme OnyxSSH -destination 'generic/platform=iOS Simulator' build    # likewise the SSH client
xcodebuild -project Apps/OnyxToday/OnyxToday.xcodeproj -scheme TodayApp \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build   # the iOS app, iPhone and iPad (docs/ios-today.md)
```

## Layered architecture

The code is organized into strict layers. A file may only depend on files in layers **below** it. Never introduce upward or sideways dependencies. Models, Stores and Services live in `Sources/OnyxCore/`; Managers, App and Views in `Sources/OnyxLib/` — except the Today managers, which are in `Sources/OnyxCore/Managers/` (below).

```
Views        ← SwiftUI views, NSViewRepresentables (presentation only)
  │
  ├── App    ← AppState, AppDelegate, KeyboardShortcuts (top-level orchestration)
  │
Managers     ← Per-window / per-session stateful coordinators (ObservableObjects)
  │
Stores       ← Shared singletons, disk-persisted cross-window state
Services     ← Stateless utilities (SSH builders, MCP, Dashboard, syntax highlight, etc.)
  │
Models       ← Pure data types; no dependencies on anything else
```

### What belongs in each layer

**Models** — Plain data. Structs, enums, simple value types. No `ObservableObject`, no disk I/O, no timers. A file that wouldn't need to change if the UI were swapped out belongs here.
- `SessionModels.swift` — `SessionSource`, `TmuxSession`
- `HostConfig.swift` — `HostConfig`, `SSHConfig`, `AppearanceConfig`
- `ConnectionModels.swift`, `ArtifactModels.swift`, `FileBrowserModels.swift`, `GitModels.swift`, `MonitorSample.swift`

**Services** — Stateless helpers that operate on models. Free functions, static methods, or classes without meaningful identity. Depend only on Models.
- `SyntaxHighlighter.swift` — code → `AttributedString`
- `DependencyAnalyzer.swift` — embedded Python script for Java dep graphs
- `MCPServer.swift` — MCP JSON-RPC server (Unix socket + TCP)
- `DashboardServer.swift` — HTTP server for browser dashboard

Services sit in `OnyxCore`, except six that stay in `Sources/OnyxLib/Services/` because iOS can't have them: `SSHProcess` and `RemoteExec` launch `ssh` (the Mac transport, until phase 1 of `docs/ios-plan.md` puts a `RemoteTransport` seam in front of it), `TerminalKeyTranslation` reads `NSEvent` key codes, and `MCPServer`, `DashboardServer` and `DependencyAnalyzer` reach up into Managers and `AppState`, which makes them Managers in all but folder. Nothing in `OnyxCore` may import AppKit, UIKit, SwiftTerm or WebKit, or launch a `Process`: `CorePortabilityTests` checks that in `swift test`, and the iOS build in CI checks everything else. A type a Mac-side file builds from the core needs a `public init` — Swift keeps the synthesized memberwise one `internal`.

**Stores** — Shared singletons (one instance across the whole app). Disk-persisted. Thread-safe. Depend on Models and Services.
- `FavoritesStore`, `AppearanceStore`, `NetworkTopologyStore`, `TimingDataStore`
- A new Store should be justified by: cross-window sharing, persistence, or both.

**Managers** — Per-window or per-session stateful `ObservableObject`s that coordinate work for one UI context. One Manager owns a specific responsibility end-to-end.
- `ConnectionPair` / `ConnectionPairRegistry` — THE SSH transport. Exactly two mux masters per host (active + standby), instant standby promotion, single `HostHealth` authority, NWPathMonitor + sleep/wake handling, orphan reaper, airtight shutdown. Everything that talks to a host rides these two connections as mux channels (`ControlMaster=no`); nothing else may open a TCP connection to a host.
- `TerminalSessionManager` (`OnyxTerminalView`) — terminal pool, session spawn as pair channels, pair-aware instant reattach, enumeration, health checks, single writer of `sessionConnectionStates`
- `MonitorManager` — per-host CPU/GPU/docker/timing polling
- `DockerStatsManager` — docker stats sub-polling
- `GitManager` — git status/diff/log over SSH
- `BrowserManager` — WKWebView pool + KVO-based state
- `FileBrowserManager` — file listing, search, recent files
- `ArtifactManager` — diagram/model/text artifacts
- `SharedStateSync` (in `OnyxCore/Managers`, shared with the iOS apps through `SharedStateEnvironment`, which `AppState` implements) — session notes, favorites, tracked pipeline URLs, the PR-workflow choice, the shared settings (`SharedSetting`, a deliberate list) and every device's hosts (for the iPad) on a chosen "home host" (`~/.onyx/shared-state.json`), three-way merged against a local shadow. Moving home hosts UNIONS instead of adopting, and the local files stay the working copy — a missing shadow must never delete anything. Fields and settings this build doesn't know are carried through untouched (`unknownFields`, `localSettings`); a device answers only for its own hosts (`localHosts`); a first sync adopts the host's settings rather than pushing its defaults.
- `MenuBarController` — the menu bar item: sessions with notes and their unread agent alerts, plus tracked pipelines (failures first, retry attempt shown)
- `AlertForwarder` — pushes urgent/external alerts off the Mac (ntfy, Pushover, webhook, iMessage). An Apple Watch mirrors a PHONE, not a Mac, so this is the only path to a wrist. Agent-authored text is never interpolated into AppleScript — `AlertForwardRequest.imessageCommand` passes it via `on run argv`.
- `NotesManager`, `ClaudeSessionManager`
- **`TodayState`** and the managers it holds (`TimingManager`, `RemindersManager`, `PullRequestManager`, `GitLabMergeRequestManager`, `PRPipelineMonitor`, `WorkflowMonitor`, `GitLabPipelineMonitor`) live in `OnyxCore/Managers`, because the iPhone app is exactly these (docs/ios-plan.md). `AppState.today` is the window's; the Today sections — `SimpleTodayReminders`, `SimpleTodayCalendar`, `TodayCalendarSection`, `AgendaPaneTabs`, `SimplePullRequests`, `SimplePipelinesStrip`, `WeeklyTimingTile` — live in **`Sources/OnyxUI`**, the SwiftUI shared with the iOS apps, which can't see `AppState` at all; they take a `TodayState`. A view that goes there must be `public` with a `public init`, open links with `@Environment(\.openURL)` rather than `NSWorkspace`, and use `.monitorFont` (also in OnyxUI). `TodayStateTests` fails if a section leaves OnyxUI; add a new Today section to its list.
- **MCP is OnyxCore's**: the JSON-RPC types (`MCPProtocol`), every tool's definition (`MCPTools` — one set of words for every Onyx), `MCPMessageHandler` (the protocol rules above, `onyx_guide`/`onyx_status`, Claude's hooks) and `MCPSocketServer`. What only one platform offers is its `MCPToolHost`: the Mac's `MacMCPTools` (artifacts, the dependency graph, `AlertDelivery`), the iPad's `PadMCPTools`. `ClaudeSessionManager` is OnyxCore's too; its platform `attention` (the Mac's dock bounce, the iPad's notification) is installed by the app. `claudeHooksGatePermissions` is a shared setting, read live.
- **`MonitorManager`, `GitManager`, `FileBrowserManager` and `FileEditorManager` live in `OnyxCore/Managers`** and take a `RemoteEnvironment` (OnyxCore/Services) — the transport, the active host, the gates (`hostUsable`, `acquireUtilityChannel`, `reportSSHFailure`) and `hostHealthChanged` — instead of the AppState. `AppState` conforms (its gates are the ConnectionPair's); an iPad window conforms for its own connection. The file browser's Mac-only half (Finder's pasteboard, the save panel, the dependency-graph artifact) is `FileBrowserManager+Mac.swift` in OnyxLib. The stats scripts are `HostStats` (OnyxCore); `AppState.statsScript` forwards. A new per-window remote manager should follow the same shape rather than take an `AppState`.
- **Onyx on iPad is `Sources/OnyxPad`, in the same iOS app** (the root picks by idiom; each iPad window is a scene with its own `PadWorkspace` of tabs, sharing one `PadModel`). It lists every Mac's shared hosts (`SharedStateSync.sharedHosts`) and reaches one only through a ROUTE (`SharedState.routes`: address, port, user and host key a Mac proved with the Onyx key — Settings → Shared state → "Set up every host for iPad", `DeviceSyncManager.setUpEveryHost`). Never connect to a shared host's `ssh.host`: it's often a `~/.ssh/config` alias only the Mac can resolve; a host without a route is listed and says how to set it up. Terminals are SwiftTerm's UIKit view (`PadTerminalView`, the only iOS-only file — it's a placeholder on the Mac so the target builds and tests there) over `RemoteTerminalProvider`, attaching with `TmuxSessions.attachCommand` (`tmux -u`: an exec session often has no locale, and tmux draws `—` as `_`). The view is kept on its `PadTerminal` across tab switches and output with no view is buffered. Give a `UIViewRepresentable` an explicit `sizeThatFits`: SwiftTerm's view has an ideal size, and SwiftUI centered it, cutting off the start of every line. ⌘. is Esc. The side panel is `PadTools`, a per-window `RemoteEnvironment` running the Mac's own `MonitorManager`, `FileBrowserManager`, `GitManager` and `FileEditorManager` against the front terminal's host (gates: a route means usable, one poll per label in flight, a failure drops the connection). Web tabs keep their `WKWebView` on the tab and read title/URL by KVO. `PadNotifier` posts local notifications only when the app isn't in front (a bell, a lost connection) and asks permission at the first terminal, not at launch. Agents: `PadAgents` runs OnyxCore's `MCPSocketServer`/`MCPMessageHandler` with the iPad's `MCPToolHost` (`notify`, `show_html`, `show_text`) and forwards the bridge's port back from every host that lists (one Onyx holds a host's port; a failure on a live connection means someone else — usually a Mac — has it, shown as `.elsewhere`). `@Published` delivers on willSet, so a window claims an agent's page by passing the page itself (`take(_:)`), never by reading the property. Permission prompts are a sheet in the ACTIVE scene only. Debug builds take `ONYX_PAD_OPEN=<host>/<session>`, `ONYX_PAD_PANEL`, `ONYX_PAD_PATH`, `ONYX_PAD_WEB`, `ONYX_PAD_QUIET` and `ONYX_PAD_MCP_PORT` for simulator screenshots — and a demo sshd on the machine you work on must never be given the default MCP port, or it captures that machine's own agents. `TmuxSessions` (OnyxCore) is the one `tmux ls` script and parser, the Mac's included.
- **Onyx Today (the iPhone app) is `Sources/OnyxToday` plus the thin Xcode project in `Apps/OnyxToday`** (docs/ios-today.md). `TodayModel` is the whole app: a `TodayState`, the home host from `HomeHostPointer` (iCloud Keychain, or a `PairingCode`), a `NIOTransport`, and the `SharedStateEnvironment` that publishes no hosts. It builds for macOS too, so iOS-only modifiers go through `PlatformModifiers.swift`. The Mac's "Sync to iPhone and iPad" is `DeviceSyncManager`: install the Onyx key, PROVE it over the built-in client before publishing anything, then write the pointer. Settings are read from `AppearanceStore` through `today.settings`, not copied; Mac-only behavior around a Today action (simple mode opening its panel) hangs off a callback like `onAgendaPaneSet`.

Managers depend on Stores, Services, and Models — not on Views or other Managers (prefer communication through AppState or Stores).

**App** — Top-level orchestration. `AppState` wires Managers and Stores together and exposes state to Views. `AppDelegate` handles window styling. `KeyboardShortcuts` routes global shortcuts per window.

**Views** — SwiftUI `View`s and `NSViewRepresentable`s. Presentation and user-interaction handling only. Views may read from Managers/Stores/AppState and call their methods, but should not contain business logic. When a View is starting to grow logic, extract to a Manager.

### Dependency rules (enforced by convention)

1. **Never** import a higher layer from a lower one. Models can't reference Managers; Services can't reference Views.
2. **Managers talk through Stores or AppState**, not to each other directly. If two Managers need shared state, it belongs in a Store or AppState.
3. **Views are dumb.** If a view computes something non-trivial, that logic probably belongs in a Manager.
4. **Async boundaries preserve identity.** Any manager that acts on "the active session" must re-verify `appState.activeSession?.id` at every `DispatchQueue.main.async` / `asyncAfter` boundary. See `TerminalSessionManager` for the pattern (reconnect safety).

## Key architectural lessons

- Running SPM executables on macOS requires `NSApplication.shared.setActivationPolicy(.regular)` for proper GUI behavior.
- `NSVisualEffectView` must NOT be injected into SwiftUI's contentView via AppDelegate — use `NSViewRepresentable` instead.
- Background ZStack layers need `.allowsHitTesting(false)` to pass events through.
- **Identifiers are `ai.almostrealism.onyx`** (the app; `.screensaver`, `.today`, `.shared` for the rest; the log subsystem too). The Mac app was `com.onyx.terminal` until 0.21; `LegacyBundleMigration`, run first thing in `OnyxApp.init`, COPIES that id's preferences, saved window state and WebKit/HTTPStorages data across once, never overwriting and never moving, so an older build still works. Privacy grants (Reminders, Calendars, Notifications, Automation) can't be carried over — macOS asks again. `KeychainSecretBackend.service` is an item name, not a bundle id; don't rename it.
- **The session widget is an app extension SwiftPM can't build** (docs/compact-window-and-widget-plan.md). Its code is the package's dependency-free `OnyxWidgetKit`; `Apps/OnyxWidget` is only its `@main`, built by xcodebuild in `package.sh --sign` and CI, never by `swift build`. The app feeds it a JSON snapshot in the App Group `<TEAMID>.ai.almostrealism.onyx`, the team read from each process's own signature — so unsigned builds have no widget, by design. Reloads are rationed by `SessionWidgetPacing`; don't call `WidgetCenter.reloadTimelines` anywhere else. Rows come from `orderedSessionNotes` (App layer now, `AppState+SessionList.swift`), the same list as the side panel; its PRs are simple mode's (`pullRequestsWithPipelines`, `PRPipelineRun.lineStatus`), and what fits each size is `SessionsWidgetPlan`, counted in lines measured inside macOS's 16pt widget margins — render with the margins (`SessionWidgetTests`) before changing a budget.
- **Onyx updates itself with Sparkle (docs/auto-update.md).** The feed is the LATEST GitHub release's `appcast.xml`, which `release.sh` signs (`sign_update`, the Ed25519 key in the releaser's keychain, account `ai.almostrealism.onyx`) and attaches; the public key is `SUPublicEDKey` in `Sources/OnyxApp/Info.plist`, written once by `scripts/sparkle-keys.sh` and never replaced — a different key strands every installed copy. `Sparkle.framework` is embedded by package.sh AND install.sh (the binary links it; the rpath `@executable_path/../Frameworks` is in Package.swift), and package.sh signs its nested code inside-out. install.sh deletes `SUFeedURL`: a local build never updates itself. `UpdaterAvailability` decides whether a copy can, and Settings says why not.
- **A window has two shapes, full and compact (⇧⌘D, docs/compact-window-and-widget-plan.md), and each keeps its own frame** (`WindowModeFrames`, per window, saved on every move and resize and on each switch). The window's minimum size is ContentView's, by shape, not `OnyxApp`'s; set a new frame a run-loop turn after the switch, without animation. While compact the terminal is covered (`terminalIsCovered`) and keys meant for it are swallowed — a shell nobody can see must not receive typing.
- **A SwiftUI `.popover` whose content CHANGES SIZE crashes the app.** `NSPopover` animates the window resize, the animation spins a nested runloop, and a stale runloop observer in it is called as a null pointer — `EXC_BAD_ACCESS` at 0x0 with no Onyx frames in the stack. It killed the pipeline picker (small while loading, +288pt when results arrived). Present modals as a card in the app's own ZStack like `SessionNoteEditor`/`PipelineAdderPanel`; if a popover is unavoidable, fix its size at open time (`SessionAlertIndicator`).
- **A PR's details live in its hover card, so its rows can stay one line** (`PRDetailsCard`, OnyxUI). A row showing a PR says so with `.prDetailsOnHover(pr, runs:)`; a container that wants cards says `.prDetailsHost(accentColor:)` (the monitor overlay, both layouts, and the compact window) and draws them in its own layer, placed by `PRDetails.placement` — never a `.popover` (see above), and never hit-testable, or the card steals its own row's hover. Without a host the modifier does nothing, so the iPhone and widget rows are untouched. New places that show a PR should use it rather than a `.help` tooltip or a second line.
- **The terminal's default background is `OnyxTerminalBackgroundColor`, never a plain clear color.** SwiftTerm draws reverse video by inverting the default colors and keeps the alpha, so a plain alpha-0 background turned every reversed cell into dark gray text on nothing — and zsh and bash highlight PASTED text with reverse video. The ObjC class (`Sources/OnyxAppKitShims`, since Swift can't subclass NSColor) paints transparent but computes as opaque. `ReverseVideoTests` renders the pixels.
- WKWebView state must NOT be read from `@Published` properties during SwiftUI `updateNSView` — it causes re-entry loops. Use KVO observations instead (`BrowserManager` pattern).
- SSH ControlMaster paths must live in a directory without spaces — `~/.onyx/` not `~/Library/Application Support/`.
- Broken pipe recovery: report via `appState.reportSSHFailure(host:)` — the host's `ConnectionPair` marks its active connection suspect and promotes the warm standby immediately. Never delete mux sockets by hand.
- SSH-driven pollers must gate on `appState.hostUsable(host)` and claim a slot with `appState.acquireUtilityChannel(label:host:)` (in-flight dedup + per-host cap) — this is what prevents poll pileup on slow networks.
- `HostConfig.paused` is the user's "leave this host alone" switch (Settings → HOSTS). A paused host reports `HostConnectionState.paused` (never usable), its pair tears both masters down and then costs zero ssh calls per tick, enumeration skips it, and terminals show `SessionConnectionState.hostPaused` instead of retrying. Any new remote feature must respect it — `hostUsable` and `acquireUtilityChannel` both refuse paused hosts, so gate on those.
- **A host can be reached THROUGH another** (`HostConfig.tunnelHostID`, Settings → Hosts → Reach through; `HostTunnel` follows the chain and refuses loops). Its masters connect with `-o ProxyCommand=` an `ssh -W %h:%p` that rides the tunnel host's ACTIVE master as a mux channel (`AppState.tunnelProxyCommand`) — so the two-connections-per-host cap holds for the tunnel host too — and that inner ssh carries `ProxyCommand=/usr/bin/false`, because a mux client whose socket is gone otherwise connects by itself and holds a third connection for as long as the tunnel lasts. A tunneled pair doesn't attempt a connection until its tunnel host is usable (`tunnelReady`), and a host whose tunnel host was removed is never tried directly. Every builder carries the tunnel AFTER the host's own ControlPath (the orphan reaper reads the first one). The address of a tunneled host is as the TUNNEL host sees it, so `probeHost` skips its nc check; the built-in client (and so the iPad) refuses tunneled hosts for now, as it does ProxyJump.
- **A host without tmux can't have a session, and says so** (`TmuxInstall`, `TerminalSessionManager+Tmux.swift`). The signal is an attach that exits 127 right after it starts; only then does one probe run (tmux on the attach's own PATH, the OS, its package managers, root/sudo), so healthy hosts pay nothing. The session goes to `.tmuxMissing(plan)` — never retried — and the overlay shows the exact install command and runs it in a terminal of its own (sudo or su asks for the password there), connecting when it exits 0. Homebrew is never sudo'd; docker sessions are left out. The install script travels inside `$SHELL -lc '…'`, so it may contain no `'` — `TmuxInstallTests` checks every manager and privilege. A local session that keeps dying is capped like a remote one (it used to respawn every 0.3s).
- Topology-based session enumeration never wipes the session list on a single failed `docker ps` — it uses a grace period via `NetworkTopologyStore`.
- **scp paths are NOT shell paths.** scp has spoken SFTP since OpenSSH 9.0, so the remote path goes to the SFTP server with no shell anywhere: `$HOME/x` arrives as four literal characters and fails with "No such file or directory". Use a path RELATIVE to the remote home (the SFTP session starts there) or a real absolute path; keep `$HOME` for scripts, which do run in a shell. This silently broke shared-state sync in both directions — and the failed pull looked exactly like "this host has no copy yet".
- Anything bigger than ~1KB travels to a host as a FILE (`scpCommand` / `scpFetchCommand`), never inside a remote script — and lands via upload-then-`mv`, because scp writes in the clear and a truncated `shared-state.json` is every note gone. See `SharedStateSync`.
- **An agent says only whether an alert is `urgent` (default true); WHERE it goes is the user's setting, per machine.** `AppearanceConfig.externalDelivery` (Notification Center: every / urgent only / never) and the forwarder's own threshold (phone: urgent only / every) decide. The agent-facing `external` flag was removed — an agent can't know which machine the user is at — and is accepted and ignored if an old guide still sends it. The tool description and `onyx_guide` say, hard, that non-urgent alerts don't reach anyone and are only for "the user asked for quiet".
- Alert routing trusts host + tmux session over the user: an agent started with `su` reports a `whoami` that Onyx never connected as. A user alone never resolves.

## MCP protocol rules

- **Never answer a notification.** A JSON-RPC message with no id (or a null one) gets NO reply — `MCPMessageHandler.handleMessage` returns nil. Answering one produces `{"result":null}`, which is not a valid response object; Claude Code validates what it receives and drops the connection, and the visible symptom is "Failed to reconnect to onyx" against whatever ran next. `notifications/cancelled` (sent on every user interrupt) is the one that bites.
- The bridge must not wait for a reply to a notification either, or it stalls for the full receive timeout three times over. `OnyxMCP.sendNotification` writes and drains briefly — the drain is what keeps an older desktop's stray reply from being read as the NEXT request's response.
- **One version number: `Sources/OnyxVersion/OnyxVersion.swift`.** Its own dependency-free target because the app and OnyxMCP can't import each other (the bridge builds on Linux). The bundle version, the bridge's `--version` and the release tag all derive from it — `install.sh`, `package.sh` and `release.sh` read the file, and release.sh refuses to tag a version that disagrees. Bumping a release means editing that one line.
- **`OnyxVersion.bridgeProtocol` is what decides whether an installed bridge is current**, never the release number. The bridge once carried its own version and shipped calling itself 0.17 while the app was 0.16, so matching numbers prove nothing about matching binaries. `--version` prints `OnyxMCP <v> (proto <n>)`; a bridge printing no proto predates the idea and is stale by definition. Bump `bridgeProtocol` whenever the app↔bridge agreement changes.

- **Claude Code hooks are a separate path from the MCP connection, and they're what list Claude sessions.** `notify` rides the long-lived bridge Claude starts once per session; every hook is a fresh `OnyxMCP --hook` process that Claude runs on EVERY tool call and waits for — up to the entry's `timeout`, or 60 seconds without one — configured per ACCOUNT in that account's Claude settings. A host can deliver alerts and never list a session. **A hook must never be felt**: one that blocked cost an agent 31 seconds per hook, a minute per tool call. So connects are bounded (2s), `HookWatchdog` ends any run at 3s and records the step it was stuck in, a slow failure makes the next 30s of hooks skip trying, and installed entries carry `"timeout": 5`. So: the bridge writes and checks hooks itself (`--install-hooks`, `--hooks-status`, no python3), the script for a machine's other accounts installs hooks too, a hook tries the ledger's last working route first, every hook run is recorded in the ledger (`OnyxMCP --status` shows the last delivered and last failed), and events carry `onyx_origin` (machine, user, tmux session). CONNECTIONS shows each host's hook problem and every account hooks have been heard from.
- **A Claude session leaves the list when it ends.** Every launch (and `/clear`) has a new session id, so without this each quit Claude lingered for five minutes beside its replacement. Two signals: the `SessionEnd` hook removes it, and a `SessionStart` from the same tmux pane (`onyx_origin.pane`, machine and user equal) replaces any older session there — which also covers a killed Claude and hosts whose hooks predate SessionEnd. Never collapse on the tmux SESSION: one tmux session can run several Claudes in different panes.
- **A Claude placed in a tracked tmux session joins that session (a "matched session", docs/claude-matched-sessions-plan.md).** `ClaudeSessionMatching` places it only when exactly ONE session fits — same tmux session name, a machine name the host answers to (its `ssh.host`, or the `hostname` learned once per launch into `HostMachineNames`, since an alias or IP shares nothing with what the hook reports), and the account, relaxed for `su`. Matched sessions are rows in the sessions list with or without a note and leave CLAUDE SESSIONS (`unmatchedClaudes`); their idle clock is `lastActivity(for:in:)`, terminal output or hook, whichever is later. A Claude whose origin has a pane lives until it ends (`liveSessions`), not five minutes — so `SessionEnd` missed while the Mac slept must not leave it forever: every two minutes, hosts with a quiet matched Claude get one `ClaudePaneCheck` (`tmux list-panes`), and only a definite answer ends one — pane gone with its session still there, or back at a shell.
- **A Claude under `su -` can't name its own tmux session.** `su -` clears `TMUX`, and the tmux server's socket belongs to the account you signed in as, so the hook can't ask it. Such a hook sends its ancestor pids (`onyx_origin.pids`) instead; the app, which connects AS the tmux owner, runs `tmux list-panes -a` on that host and takes the nearest ancestor that is a pane's shell (`TmuxPaneLookup`, `AppState+PaneLookup`). Keyed by Claude session id, because each hook starts through a fresh shell. `OnyxMCP --origin` prints what a hook would send.
- **One MCP server per app, not per window.** Each window used to start its own: each re-bound the Unix socket (local agents reached the last window) while hosts' `-R` forwards pointed at the first window's port. `MCPSocketServer.shared(...)` and `ClaudeSessionManager.shared`.

## Remote command execution

**Before writing any new SSH-driven feature, read this section.** Hostile remote shells are real, and the lesson is hard-won.

### The trap

The naive pattern `ssh user@host "<command>"` invokes `$SHELL -c "<command>"` on the remote. If the remote login shell has `set -n` (noexec) turned on — via system bashrc, `BASH_ENV`, or an exotic `$SHELL` — **the command never runs**. The script source is echoed back via `set -v` (verbose) and our parser silently sees no real output. Every variant fails the same way: `sh -c`, `bash --norc -ic`, even `ssh -tt … bash -ic`. The outer shell is in noexec before our argument can run anything inside it.

### The fix

For any data-reading SSH command, **don't pass a command argument to ssh**. `ssh -tt user@host` (no command) starts the remote `$SHELL` *interactively* — bash's "interactive disqualified by `-c`" rule doesn't apply, the shell ignores `set -n`, and `BASH_ENV` is only sourced for non-interactive shells. Drive the shell by piping the script via stdin.

**Everything remote goes through `appState.transport` (`RemoteTransport`, in OnyxCore).** It runs commands and scripts, streams a long-running one (`start`), and moves files (`upload`/`download`). The Mac's `ProcessTransport` builds the same `ssh`/`scp` invocations as before (`remoteScript`, `remoteScriptNoTTY`, `remoteCommand`, `scpCommand` — the shapes `AppStateTests` locks) and runs them through `RemoteExec`; the iOS apps get an in-process implementation of the same protocol (docs/ios-plan.md). **Never spawn `ssh`/`scp` yourself, and never build a command triple to run by hand** — a manager that does can't run on an iPad, and bypasses the timeout and the reaper. Capture `appState.transport` and the host on the main thread, run off it. The completion marker and the pipe-then-terminal fallback live in the protocol extension (`runScript`), once, for every transport.

```swift
// Good — noexec-safe, verified, transport-agnostic:
let host = appState.activeHost ?? .localhost
let transport = appState.transport
DispatchQueue.global(qos: .userInitiated).async {
    let run = transport.runScript("git status --porcelain", on: host, label: "git")
    guard let output = run.cleaned else {
        // didn't verifiably run — keep stale data, report run.failureDetail
        return
    }
    // `output` is already cleaned: \r stripped, execution marker removed
}

// Bad — vulnerable to noexec hosts:
transport.runCommand("git status --porcelain", on: host, label: "git")  // empty/garbage on broken hosts
```

Transfer paths are file-transfer paths (relative to the remote home, or absolute), never shell paths — see "scp paths are NOT shell paths" above. Transport failures follow ssh's conventions so callers can tell them apart: exit 255 is the connection, anything else with the server's message is the operation (`SharedStateSync.classify` depends on it). `LocalSSHD` (Tests/OnyxTestSupport) is a private, unprivileged sshd for testing a transport against the real thing. **Connect to it as `sshd.hostName` (`127.1`), never `127.0.0.1`**: `HostConfig.isLocal` treats `127.0.0.1` and `localhost` as this Mac and runs everything as a local process, so a test that spelled it that way never reached the server — and passed.

**`OnyxSSH` is the second transport, `NIOTransport`** — SwiftNIO SSH in process, the only kind iOS can have. One connection per host (`SSHConnection`), sessions as channels capped at 8 (OpenSSH's MaxSessions is 10), a dead connection replaced once. It puts exactly the bytes `ProcessTransport` does on the wire (`RemoteWire`: the exec line, the piped script, the paced terminal script), and fails the same way: exit 255 with ssh's wording for the connection, exit 1 with scp's wording for a file (`NIOTransportSSHTests` holds it to every `ProcessTransportSSHTests` case). Transfers are our own SFTP v3 (`SFTPClient`). Keys: Ed25519 and ECDSA only, never RSA, no agent — the Onyx key (`OnyxKey`, in `SecretStore`) first, then the user's unencrypted key files; RSA and passphrase files are skipped with a reason, which the "Permission denied" message names. Host keys: accept-new with our own `KnownHostsStore`, consulting the user's `~/.ssh/known_hosts` (plain and hashed) read-only on a Mac; a changed key is refused. On the Mac it's `BuiltInSSH.transport`, which asks `ssh -G` where and as whom (so `~/.ssh/config` aliases work, and a ProxyJump host is refused rather than connected to directly), and Settings → Hosts → SSH client chooses what rides it (`SSHEngine`): nothing, shared-state sync only (`AppState.syncTransport`), or every remote call but terminals (`EngineTransport` routes per call; local hosts always run as processes). A built-in failure must not fail over the ConnectionPair. It also has terminals (`RemoteTerminal`, a PTY session; it sends its EOF when the server sends one, or sshd never closes the session — but only once the exit status has arrived, or after 2 seconds without one, and only ever once: a second half-close, or one before the status, let sshd close the channel first and a clean exit read as 255. `testEveryRunReportsItsOwnStatus` catches it), reverse forwards (`forwardRemotePort`, NIO glue to a local TCP port), and a 30-second keepalive that closes a connection that stops answering. The Mac's own terminals stay `ssh` processes in SwiftTerm. Every NIO promise must be completed on every path — NIO traps on a dropped one in debug builds.

### When `runCommand` is still OK

`runCommand` (an exec request: `exec $SHELL -lc '…'`, built by `remoteCommand`) is acceptable for **fire-and-forget side effects** where graceful failure on broken hosts is fine — mkdir/chmod, MCP port cleanup, tmux control — and for reads whose callers already accept losing to a noexec host (session enumeration, the file browser). New uses should justify why noexec failure is harmless.

### Interactive sessions are inherently safe

`sshCommand`, `dockerTmuxCommand`, `dockerLogsCommand`, `dockerTopCommand` all open interactive remote sessions (tmux, docker exec -it, streaming `docker logs -f`). The remote shell IS interactive, so `set -n` is ignored. These don't need `remoteScript` and shouldn't be migrated — TTY allocation `-t` is enough.

### The interactive shell cuts both ways

Driving an *interactive* shell is what defeats noexec — but interactive shells also turn on features a script never sees. Two have already cost us working hosts, both silently:

- **`!` is history expansion.** zsh meets `case "$x" in *[!0-9]*)`, tries to expand `!0`, prints `event not found` and **discards the entire line**. The script is one line, so the whole poll vanishes: no output, no exit code worth reading, the session left waiting until we kill it. Never put `!` in a remote script — use `[ "$x" -ge 0 ] 2>/dev/null` instead of a negated glob class.
- **An unmatched glob is fatal in zsh** (`nomatch` is on by default), where sh/bash pass the pattern through. `for d in /sys/class/drm/card*/device` aborts the script on any host without that path. Iterate a directory listing instead: `for c in $(ls /sys/class/drm 2>/dev/null)`.

`AppStateTests` locks both: the stats script must contain no `!` and no path-position `*`. Add to those tests when you add a new remote script.

**`Tests/OnyxTests/Services/RemoteScriptBudgetTests.swift` measures the ~1KB ceiling for every TTY-bound script in one place.** Add a case there for any new one, with an adversarial input — every regression of this class was a script whose size scaled with something (a path, a filter list, a probe). Scripts that travel only by pipe (`remoteScriptNoTTY`) are exempt and say so; the installer's are the only ones, and a test asserts it never adopts the TTY fallback helper.

**Prefer a pipe; keep the terminal as the fallback.** `-tt` exists solely to defeat noexec shells, and it drags in every terminal constraint: a ~1KB input queue, a line discipline that has been observed handing the remote shell a MANGLED tail (which then reports "command not found" and exits 127 with no marker), and an echo that pollutes the output. `AppState.remoteScriptNoTTY` sends the same wrapped script over a plain pipe — no limit, no echo, nothing to corrupt — and `transport.runScript` (default delivery `.pipeThenTerminal`) retries with `-tt` only when the completion marker doesn't come back, which is the noexec signature. New data-reading callers should use it with the default delivery.

**A terminal cannot be written to at full speed.** `-tt` means the far end is a terminal, and a terminal's input buffer is ~1KB on macOS (4KB on Linux). The remote shell reads a line, runs it (`top` takes ~0.5s), and everything still arriving piles into that buffer and is **discarded** once it's full — the shell then waits forever for the rest of a line, and the caller sees only the login banner before its watchdog fires. `RemoteExec.writePaced` delivers stdin in 512-byte chunks 60ms apart — necessary, but not sufficient: measured against a real host, a 2.2KB script unpaced returned *nothing*, and paced returned only its first sections (a CPU reading, then truncation before MEM, and no `exit`, so the session hung). **Keep each payload under ~1KB in total** and split anything bigger into a second command (see `AppState.acceleratorCommand`, which is also gated to hosts that can answer it).

This ceiling has now bitten three separate features, and it always looks the same from the outside: the feature silently reports nothing, with no error anywhere. Watch for scripts whose size scales with something — the git status script named the repo path eight times (broken past ~30 characters of path), and the file-search script named every selected file extension (broken with the type filter fully enabled). Name a path once by `cd`-ing to it; if a list can't be bounded, send the unfiltered query and filter the results locally (`FileBrowserManager.searchCommand`). This is not theoretical: ~900 bytes of added GPU probing silently killed stats on every Mac while Linux hosts were unaffected.

**The TTY echo interleaves.** An interactive shell executes line by line, so its echo of our script is mixed in with the output rather than sitting in front of it — and the echo of the LAST script line lands after the real output. `RemoteScript.cleanedOutput` returns the output untouched when its boundary heuristic would leave nothing (that rule silently emptied every git/docker/fleet response on hosts that echo); parsers must therefore take the LAST occurrence of a marker, never the first. See `GitManager.extractSection`.

**Errors come back on stdout.** With `ssh -tt` the remote's complaints arrive over the PTY mixed into stdout, not stderr — so a failing poll's stderr is often empty while the real message ("zsh: event not found") sits in the output we captured. `MonitorManager.remoteComplaint(in:)` digs it out; surface it rather than reporting a timeout.

### Detecting noexec failure

`RemoteScript.executionVerified(in: output)` checks for `---ONYX-OK-2---`. The marker uses `$((1+1))` — only an actually-evaluating shell emits the literal `2`; a noexec shell echoes the unevaluated form. `RemoteScript.nonExecutionDiagnostic` is the canonical user-facing message.

### Tests

`Tests/OnyxTests/App/AppStateTests.swift` locks the shape of every SSH command builder. If you add a new one, add a regression test there: vulnerable patterns should fail at test time, not on a user's broken remote a year later.

## Feedback

- [Commit regularly](.claude/feedback_commit_regularly.md) — commit after each completed feature without being asked.
