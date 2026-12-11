import Foundation

// MARK: - Host Config

/// SSHConfig.
public struct SSHConfig: Codable, Hashable {
    /// Host.
    public var host: String = ""
    /// User.
    public var user: String = ""
    /// Port.
    public var port: Int = 22
    /// Tmux session.
    public var tmuxSession: String = "onyx"
    /// Identity file.
    public var identityFile: String = ""

    /// Create a new instance.
    public init(host: String = "", user: String = "", port: Int = 22, tmuxSession: String = "onyx", identityFile: String = "") {
        self.host = host
        self.user = user
        self.port = port
        self.tmuxSession = tmuxSession
        self.identityFile = identityFile
    }
}

/// Per-host code-intelligence (LSP / jdtls) settings.
public struct CodeIntelConfig: Codable, Hashable {
    /// Whether code navigation is offered for this host.
    public var enabled: Bool = true
    /// Path to the jdtls launcher on the host (`~` expands remotely).
    public var jdtlsPath: String = "~/.onyx/jdtls/bin/jdtls"
    /// JVM max heap in MB for jdtls; 0 = let jdtls choose its default.
    public var heapMB: Int = 0

    public init(enabled: Bool = true,
                jdtlsPath: String = "~/.onyx/jdtls/bin/jdtls",
                heapMB: Int = 0) {
        self.enabled = enabled
        self.jdtlsPath = jdtlsPath
        self.heapMB = heapMB
    }
}

/// HostConfig.
public struct HostConfig: Codable, Identifiable, Hashable {
    /// Id.
    public var id: UUID
    /// Label.
    public var label: String
    /// Ssh.
    public var ssh: SSHConfig
    /// Code-intelligence settings.
    public var codeIntel: CodeIntelConfig
    /// User has paused this host: keep every bit of its configuration
    /// (favorites, notes, sessions) but stop connecting to it entirely —
    /// no masters, no pollers, no terminals. For a host that's down or on
    /// a bad link, repeated connection attempts make the network worse for
    /// everything else. Nothing about pausing is automatic: only the user
    /// sets and clears it, in Settings.
    public var paused: Bool
    /// The host this one is reached THROUGH, for a machine on a network
    /// only that host can see: Onyx connects to the tunnel host and asks
    /// it to carry the connection on (`ssh -W`, riding the tunnel host's
    /// own connection pair). Nil — the usual — connects directly. See
    /// `HostTunnel`.
    public var tunnelHostID: UUID?

    /// Create a new instance.
    public init(id: UUID = UUID(), label: String, ssh: SSHConfig = SSHConfig(),
                codeIntel: CodeIntelConfig = CodeIntelConfig(),
                paused: Bool = false, tunnelHostID: UUID? = nil) {
        self.id = id
        self.label = label
        self.ssh = ssh
        self.codeIntel = codeIntel
        self.paused = paused
        self.tunnelHostID = tunnelHostID
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, ssh, codeIntel, paused, tunnelHostID
    }

    /// Tolerant decode: `codeIntel` was added later, so existing hosts.json
    /// won't have it. Missing → default. (Hosts decode with `try?`, so a throw
    /// here would silently wipe the user's entire host list — never regress.)
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.label = try c.decode(String.self, forKey: .label)
        self.ssh = try c.decode(SSHConfig.self, forKey: .ssh)
        self.codeIntel = try c.decodeIfPresent(CodeIntelConfig.self, forKey: .codeIntel)
            ?? CodeIntelConfig()
        self.paused = try c.decodeIfPresent(Bool.self, forKey: .paused) ?? false
        self.tunnelHostID = try c.decodeIfPresent(UUID.self, forKey: .tunnelHostID)
    }

    /// Is local.
    public var isLocal: Bool {
        let h = ssh.host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return h == "localhost" || h == "127.0.0.1" || h == "::1" || h.isEmpty
    }

    /// Localhost id.
    public static let localhostID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    /// Localhost.
    public static var localhost: HostConfig {
        HostConfig(id: localhostID, label: "localhost", ssh: SSHConfig())
    }
}

/// AppearanceConfig.
/// Which SSH client carries what (docs/ios-plan.md, phases 2 and 4).
public enum SSHEngine: String, Codable, CaseIterable, Identifiable {
    /// The system's ssh and scp, riding the ConnectionPair. Everything.
    case openSSH
    /// The built-in client (SwiftNIO SSH, what the iPhone and iPad use)
    /// for shared-state sync; OpenSSH for the rest. The way to prove the
    /// built-in client against a real home host before an iPhone needs it.
    case builtInForSharedState
    /// The built-in client for every remote call — scripts, git, files,
    /// stats, shared state — with OpenSSH kept for terminals, which on the
    /// Mac are `ssh` processes inside SwiftTerm. Experimental (phase 4).
    case builtIn

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .openSSH:               return "OpenSSH"
        case .builtInForSharedState: return "Built-in for shared state"
        case .builtIn:               return "Built-in for everything but terminals"
        }
    }

    /// Whether shared-state sync rides the built-in client.
    public var syncsBuiltIn: Bool { self != .openSSH }
}

/// Where an alert goes on this Mac once it has landed in the app.
public enum ExternalDelivery: String, Codable, CaseIterable, Identifiable {
    /// Every alert reaches Notification Center.
    case everything
    /// Urgent ones do; "for the record" ones stay in the app. The default:
    /// an agent's urgent is meant to reach a person, and its non-urgent is
    /// meant not to.
    case urgentOnly
    /// Nothing leaves the app on this Mac — for the machine that isn't
    /// the one you're sitting at.
    case never

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .everything: return "Every alert"
        case .urgentOnly: return "Urgent only"
        case .never:      return "Never"
        }
    }

    public func allows(urgent: Bool) -> Bool {
        switch self {
        case .everything: return true
        case .urgentOnly: return urgent
        case .never:      return false
        }
    }
}

public struct AppearanceConfig: Codable {
    /// Font size.
    public var fontSize: Double = 13           // legacy, maps to terminalFontSize
    /// Terminal font size.
    public var terminalFontSize: Double?        // nil = use fontSize for backward compat
    /// Terminal font name.
    public var terminalFontName: String = "SF Mono"
    /// Ui font size.
    public var uiFontSize: Double = 12
    /// Window opacity.
    public var windowOpacity: Double = 0.82
    /// Accent hex.
    public var accentHex: String = "66CCFF"
    /// Per-window accent color overrides. Key = window index (0-3), value = hex color.
    /// Windows without an entry use the global accentHex.
    public var windowAccents: [Int: String] = [:]
    /// Window title.
    public var windowTitle: String = "Onyx"
    /// Reminders list.
    public var remindersList: String?       // deprecated: migrated to remindersLists
    /// Reminders lists.
    public var remindersLists: [String] = [] // empty = "Today" mode
    /// Last active session ID per window index, for session restore on startup
    public var lastSessionByWindow: [Int: String] = [:]
    /// Up to 3 additional timezone identifiers for monitor clocks (e.g., "America/New_York")
    public var extraTimezones: [String] = []
    /// Whether to use 12-hour (AM/PM) format for clocks (UTC always stays 24hr)
    public var use12HourClock: Bool = false
    /// When true, Claude Code PreToolUse hooks block waiting for the user to
    /// approve/deny a tool call from the Onyx UI. Off by default — when off,
    /// Claude's normal in-terminal permission prompt is used.
    public var claudeHooksGatePermissions: Bool = false
    /// Whether the first-launch walkthrough has been shown. Set when the
    /// tour is closed by ANY route, including skip — re-showing something
    /// a user dismissed teaches them to dismiss without reading.
    public var hasSeenWalkthrough: Bool = false
    /// Whether the merged pull-request list shows drafts, hides them, or
    /// shows only them.
    public var prDraftFilter: PRDraftFilter = .all
    /// Whether open PRs sort by `prLabelOrder` (docs/pr-list.md). Kept
    /// apart from the order so switching it off doesn't lose the order.
    public var prSortByLabels: Bool = false
    /// Label names, most important first. A PR sorts by the earliest of
    /// its labels named here; one with none of them goes after.
    public var prLabelOrder: [String] = []
    /// How the overlay's OPEN PRs section groups its list.
    public var prGrouping: PRGrouping = .none
    /// The overlay's label filter chips that are on. Any match keeps a PR.
    public var prFilterLabels: [String] = []
    /// The overlay's org filter chips that are on.
    public var prFilterOrgs: [String] = []
    /// When true, the monitor lists every docker container rather than
    /// only those that have used CPU recently. A standing preference —
    /// "I want to see all of them" rarely changes by the minute — so it
    /// belongs here rather than only on the `C` key.
    public var showAllContainers: Bool = false
    /// When true, simple mode shows a left column of session notes above
    /// today's reminders. Toggled with `D` while the overlay is up.
    ///
    /// Off by default: simple mode exists to be a wall of charts, and
    /// this trades chart width for text. Simple mode is also meant to be
    /// readable across a room, so the column is deliberately terse — a
    /// status dot per session and a capped list of what's due, not the
    /// full sectioned view the detailed overlay gives you.
    public var simpleShowSidePanel: Bool = false
    /// When true, the monitor's reminders section shows only what's due by
    /// the end of tomorrow (still grouped by list). Toggled with `R` while
    /// the overlay is up; persisted because it's a standing preference for
    /// how you want to read the list, not a transient peek.
    public var remindersDueSoonOnly: Bool = false
    /// Whether the monitor's agenda pane shows Reminders or today's
    /// calendar. `A` while the overlay is up, or click the pane's header.
    public var agendaPane: AgendaPane = .reminders
    /// Calendars the agenda pane leaves out, as `CalendarChoice.id`s.
    /// Empty — every calendar — by default, and a list of what's left OUT
    /// rather than what's in, so a calendar added later shows up without a
    /// trip to Settings. Per device: each one has its own accounts.
    public var hiddenCalendars: [String] = []
    /// Which SSH client shared-state sync uses.
    public var sshEngine: SSHEngine = .openSSH
    /// How far an agent's alert travels on this Mac, beyond the indicator
    /// in the app. The person's choice per device — an agent can't know
    /// which of the user's machines they are sitting at, so it has no say.
    public var externalDelivery: ExternalDelivery = .urgentOnly
    /// When true, ⇧⇥ cycles tmux sessions. When false it is passed
    /// through to the terminal untouched.
    ///
    /// The reason to turn it off: Claude Code uses ⇧⇥ to switch permission
    /// modes, and a shortcut the terminal never receives is indistinguishable
    /// from one the program inside it ignores — the feature simply appears
    /// broken, with nothing pointing at Onyx. Off by default since 0.20:
    /// ⌃⇥ cycles sessions unconditionally, so the terminal can have ⇧⇥.
    public var shiftTabCyclesSessions: Bool = false
    /// When true, Onyx puts an item in the menu bar listing the sessions
    /// that have notes and which of them an agent has alerted you about.
    ///
    /// On by default: it is the only place that answers "which session is
    /// bouncing" without switching to the app, and a menu bar item that
    /// exists but is off is one nobody discovers.
    public var showMenuBarItem: Bool = true
    /// When true, draws a 2px orange outline around whichever component
    /// currently holds keyboard focus (terminal / right panel / overlay).
    /// Useful when debugging focus-routing issues; off by default because
    /// it's visually noisy in normal use.
    public var showFocusOutline: Bool = false

    /// Selected file-type preset ids for the file-browser search filter
    /// (see SearchFileType). Empty = no filter (all files). Searches are
    /// restricted to these extensions and non-matching files are dimmed.
    public var searchFileTypeIDs: [String] = []

    /// The union of file extensions implied by `searchFileTypeIDs`.
    /// Empty when no preset is selected (meaning "all files").
    public var searchExtensions: [String] {
        SearchFileType.extensions(forSelectedIDs: searchFileTypeIDs)
    }

    /// Effective terminal font size.
    public var effectiveTerminalFontSize: Double {
        terminalFontSize ?? fontSize
    }

    /// Opacity of the monitor overlay's tint, derived from windowOpacity.
    ///
    /// The terminal needs an elevated, readable opacity (it has text), but
    /// the monitor overlay is meant to be ambient — "my desktop plus some
    /// widgets". So we map the window-opacity slider (floored at 0.3) down
    /// onto 0...1: at the bottom of the slider the overlay tint vanishes
    /// entirely (just the CPU colors floating over the desktop), and at the
    /// top it's fully opaque (a solid privacy shield). For every slider
    /// value this stays ≤ windowOpacity, so the overlay is always *at least
    /// as transparent* as the terminal behind it.
    public var monitorTintOpacity: Double {
        Self.monitorTintOpacity(for: windowOpacity)
    }

    /// The monitor-tint mapping for an arbitrary window opacity — used
    /// directly when a transient override (e.g. the `x` peek) is in play.
    public static func monitorTintOpacity(for windowOpacity: Double) -> Double {
        let sliderFloor = 0.3   // matches the SettingsView opacity slider's lower bound
        return max(0, min(1, (windowOpacity - sliderFloor) / (1.0 - sliderFloor)))
    }

    /// Accent options.
    public static let accentOptions = ["66CCFF", "FF6B6B", "6BFF8E", "FFD06B", "C06BFF", "FF6BCD"]

    /// Terminal font options.
    public static let terminalFontOptions = [
        "SF Mono", "Menlo", "Monaco", "Courier New", "Andale Mono",
        "JetBrains Mono", "Fira Code", "Source Code Pro", "IBM Plex Mono",
        "Hack", "Inconsolata"
    ]

    /// Create a new instance.
    public init(fontSize: Double = 13, windowOpacity: Double = 0.82, accentHex: String = "66CCFF", windowTitle: String = "Onyx", remindersLists: [String] = []) {
        self.fontSize = fontSize
        self.windowOpacity = windowOpacity
        self.accentHex = accentHex
        self.windowTitle = windowTitle
        self.remindersLists = remindersLists
    }

    /// Migrate legacy single-list setting to multi-list on decode
    public mutating func migrateReminders() {
        if let legacy = remindersList, !legacy.isEmpty {
            if !remindersLists.contains(legacy) {
                remindersLists = [legacy]
            }
            remindersList = nil
        }
    }

    // Forward-compatible decode: every field is decoded with a default
    // fallback so adding a new field never makes existing user configs
    // fail to decode (and silently get wiped by AppearanceStore.load).
    // **If you add a field above, add a matching decodeIfPresent line
    // here.** A test in Tests/OnyxTests/Models/ModelsTests.swift verifies
    // a stripped-down JSON still decodes to defaults for missing keys.
    private enum CodingKeys: String, CodingKey {
        case fontSize, terminalFontSize, terminalFontName, uiFontSize
        case windowOpacity, accentHex, windowAccents, windowTitle
        case remindersList, remindersLists, lastSessionByWindow
        case extraTimezones, use12HourClock
        case claudeHooksGatePermissions, showFocusOutline
        case searchFileTypeIDs, remindersDueSoonOnly, simpleShowSidePanel
        case showAllContainers, prDraftFilter, hasSeenWalkthrough
        case showMenuBarItem, externalDelivery
        case agendaPane, sshEngine, hiddenCalendars
        case prSortByLabels, prLabelOrder, prGrouping, prFilterLabels, prFilterOrgs
        // Stored under a new name since 0.20, when the default became
        // off. Every config saved before then wrote `true` whether or not
        // anyone chose it, so the old key can't tell a choice from the
        // old default — reading it would keep the key from Claude Code
        // for everyone it was meant to reach.
        case shiftTabCyclesSessions = "shiftTabCycles"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.fontSize                   = try c.decodeIfPresent(Double.self,         forKey: .fontSize)                   ?? 13
        self.terminalFontSize           = try c.decodeIfPresent(Double.self,         forKey: .terminalFontSize)
        self.terminalFontName           = try c.decodeIfPresent(String.self,         forKey: .terminalFontName)           ?? "SF Mono"
        self.uiFontSize                 = try c.decodeIfPresent(Double.self,         forKey: .uiFontSize)                 ?? 12
        self.windowOpacity              = try c.decodeIfPresent(Double.self,         forKey: .windowOpacity)              ?? 0.82
        self.accentHex                  = try c.decodeIfPresent(String.self,         forKey: .accentHex)                  ?? "66CCFF"
        self.windowAccents              = try c.decodeIfPresent([Int: String].self,  forKey: .windowAccents)              ?? [:]
        self.windowTitle                = try c.decodeIfPresent(String.self,         forKey: .windowTitle)                ?? "Onyx"
        self.remindersList              = try c.decodeIfPresent(String.self,         forKey: .remindersList)
        self.remindersLists             = try c.decodeIfPresent([String].self,       forKey: .remindersLists)             ?? []
        self.lastSessionByWindow        = try c.decodeIfPresent([Int: String].self,  forKey: .lastSessionByWindow)        ?? [:]
        self.extraTimezones             = try c.decodeIfPresent([String].self,       forKey: .extraTimezones)             ?? []
        self.use12HourClock             = try c.decodeIfPresent(Bool.self,           forKey: .use12HourClock)             ?? false
        self.claudeHooksGatePermissions = try c.decodeIfPresent(Bool.self,           forKey: .claudeHooksGatePermissions) ?? false
        self.showFocusOutline           = try c.decodeIfPresent(Bool.self,           forKey: .showFocusOutline)           ?? false
        self.searchFileTypeIDs          = try c.decodeIfPresent([String].self,       forKey: .searchFileTypeIDs)          ?? []
        self.remindersDueSoonOnly       = try c.decodeIfPresent(Bool.self,           forKey: .remindersDueSoonOnly)       ?? false
        self.simpleShowSidePanel        = try c.decodeIfPresent(Bool.self,           forKey: .simpleShowSidePanel)        ?? false
        self.showAllContainers          = try c.decodeIfPresent(Bool.self,           forKey: .showAllContainers)          ?? false
        self.prDraftFilter              = try c.decodeIfPresent(PRDraftFilter.self, forKey: .prDraftFilter)              ?? .all
        self.prSortByLabels             = try c.decodeIfPresent(Bool.self,           forKey: .prSortByLabels)             ?? false
        self.prLabelOrder               = try c.decodeIfPresent([String].self,       forKey: .prLabelOrder)               ?? []
        self.prGrouping                 = try c.decodeIfPresent(PRGrouping.self,     forKey: .prGrouping)                 ?? .none
        self.prFilterLabels             = try c.decodeIfPresent([String].self,       forKey: .prFilterLabels)             ?? []
        self.prFilterOrgs               = try c.decodeIfPresent([String].self,       forKey: .prFilterOrgs)               ?? []
        self.hasSeenWalkthrough         = try c.decodeIfPresent(Bool.self,           forKey: .hasSeenWalkthrough)         ?? false
        self.showMenuBarItem            = try c.decodeIfPresent(Bool.self,           forKey: .showMenuBarItem)            ?? true
        self.shiftTabCyclesSessions     = try c.decodeIfPresent(Bool.self,           forKey: .shiftTabCyclesSessions)     ?? false
        self.externalDelivery           = try c.decodeIfPresent(ExternalDelivery.self, forKey: .externalDelivery)         ?? .urgentOnly
        self.agendaPane                 = try c.decodeIfPresent(AgendaPane.self,     forKey: .agendaPane)                 ?? .reminders
        self.sshEngine                  = try c.decodeIfPresent(SSHEngine.self,      forKey: .sshEngine)                  ?? .openSSH
        self.hiddenCalendars            = try c.decodeIfPresent([String].self,       forKey: .hiddenCalendars)            ?? []
    }
}
