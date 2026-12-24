import SwiftUI
import AppKit
import EventKit
import OnyxCore
import OnyxUI

struct SettingsView: View {
    @ObservedObject var appState: AppState
    @FocusState private var focusedField: Field?
    @StateObject private var remindersManager = RemindersManager()
    @State private var editingHostID: UUID?

    // Numeric font-size inputs are staged in local @State so the
    // TextField text is never rewritten *while* the user is typing.
    // The model is updated (and clamped) only on Save — so deleting a
    // digit en route to a new value doesn't snap to the minimum
    // mid-edit. Initialized on appear and reset on save.
    @State private var terminalFontSizeText: String = ""
    @State private var uiFontSizeText: String = ""

    enum Field: Hashable {
        case host, user, port, tmux, identity, label, fontSize, opacity, windowTitle
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.85)
                .ignoresSafeArea()
                .onTapGesture {
                    appState.showSettings = false
                }

            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    SettingsSidebar(selection: $appState.settingsPane, accent: appState.accentColor)

                    Rectangle()
                        .fill(Color.white.opacity(0.06))
                        .frame(width: 1)

                    VStack(alignment: .leading, spacing: 0) {
                        // No pane title: every pane opens with its own
                        // section header, and the sidebar shows which
                        // pane this is. A title would say HOSTS twice.
                        ScrollView {
                            VStack(alignment: .leading, spacing: 20) {
                                pane(appState.settingsPane)
                            }
                            .padding(.horizontal, 28)
                            .padding(.vertical, 24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        // A fresh scroll position per pane; otherwise a
                        // long pane's offset carries into a short one.
                        .id(appState.settingsPane)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }

                Rectangle()
                    .fill(Color.white.opacity(0.06))
                    .frame(height: 1)

                HStack(spacing: 12) {
                    Spacer()
                    Button(action: { appState.showSettings = false }) {
                        Text("Cancel")
                            .font(.system(.body, design: .monospaced))
                            .foregroundColor(.gray)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 8)
                            .background(Color.white.opacity(0.06))
                            .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.escape, modifiers: [])

                    Button(action: save) {
                        Text("Save")
                            .font(.system(.body, design: .monospaced))
                            .foregroundColor(.black)
                            .padding(.horizontal, 24)
                            .padding(.vertical, 8)
                            .background(Color(hex: appState.appearance.accentHex))
                            .cornerRadius(4)
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.return, modifiers: [])
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .frame(maxWidth: 860, maxHeight: 620)
            .background(Color(nsColor: NSColor(white: 0.06, alpha: 0.98)))
            .cornerRadius(10)
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.white.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.5), radius: 30)
            .padding(32)
        }
        .onAppear { loadFontSizeText() }
    }

    // MARK: - Panes

    @ViewBuilder
    private func pane(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general: generalPane
        case .appearance: appearancePane
        case .hosts:
            hostsPane
            SSHClientSettingsSection(appState: appState)
                .padding(.top, 12)
        case .monitor: monitorPane
        case .reminders:
            RemindersSettingsPane(appState: appState, reminders: remindersManager)
            CalendarSettingsSection(appState: appState)
                .padding(.top, 12)
        case .pullRequests: pullRequestsPane
        case .pageWatches: PageWatchSettingsSection()
        case .alerts: AlertForwardingSettingsSection(appState: appState)
        case .claudeCode: ClaudeHooksSettingsSection(appState: appState)
        case .sharedState:
            SharedStateSettingsSection(appState: appState)
            if DeviceSyncSettingsSection.shown {
                DeviceSyncSettingsSection(appState: appState)
                    .padding(.top, 12)
            }
        case .files: SearchFilterSettingsSection(appState: appState)
        case .flowtree: FlowtreeSettingsSection()
        }
    }

    @ViewBuilder
    private var generalPane: some View {
        OnyxTextField(label: "Window title", text: $appState.appearance.windowTitle, placeholder: "Onyx")
            .focused($focusedField, equals: .windowTitle)

        // Keyboard: keys Onyx takes from the terminal
        VStack(alignment: .leading, spacing: 4) {
            Text("KEYBOARD")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            Toggle(isOn: Binding(
                get: { appState.appearance.shiftTabCyclesSessions },
                set: {
                    appState.appearance.shiftTabCyclesSessions = $0
                    appState.saveAppearance()
                }
            )) {
                Text("⇧⇥ cycles tmux sessions")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
            }
            .toggleStyle(.switch)

            Text("Off, Shift-Tab goes to the terminal untouched — which is what you want if you use Claude Code, where it switches permission modes. ⌃⇥, ⌘1–9 and ⌘J switch sessions either way.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }

        // Menu bar item
        VStack(alignment: .leading, spacing: 4) {
            Text("MENU BAR")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            Toggle(isOn: Binding(
                get: { appState.appearance.showMenuBarItem },
                set: {
                    appState.appearance.showMenuBarItem = $0
                    appState.saveAppearance()
                    MenuBarController.shared.setEnabled($0)
                }
            )) {
                Text("Show sessions in the menu bar")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
            }
            .toggleStyle(.switch)

            Text("Lists the sessions that have notes and shows which of them an agent has alerted you about, with the alert text right in the menu. This is how you find out which session is bouncing the dock without switching to Onyx.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }

        UpdatesSettingsSection()

        // Debug: focus outline visualization
        VStack(alignment: .leading, spacing: 4) {
            Text("DEBUG")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            Toggle(isOn: Binding(
                get: { appState.appearance.showFocusOutline },
                set: { appState.appearance.showFocusOutline = $0 }
            )) {
                Text("Show keyboard focus outline")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
            }
            .toggleStyle(.switch)

            Text("Draws an orange outline around whichever component currently holds keyboard focus (terminal, right panel, overlay). Useful when investigating focus-routing issues; leave off otherwise.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var appearancePane: some View {
        // Terminal font
        VStack(alignment: .leading, spacing: 4) {
            Text("TERMINAL FONT")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(availableMonoFonts, id: \.self) { fontName in
                        let selected = appState.appearance.terminalFontName == fontName
                        Button(action: { appState.appearance.terminalFontName = fontName }) {
                            Text(fontName)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(selected ? .white : .gray.opacity(0.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(selected ? Color(hex: appState.appearance.accentHex).opacity(0.3) : Color.white.opacity(0.06))
                                .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }

        HStack(spacing: 12) {
            OnyxTextField(label: "Terminal font size", text: $terminalFontSizeText, placeholder: "13")
                .focused($focusedField, equals: .fontSize)
                .frame(width: 130)

            OnyxTextField(label: "UI font size", text: $uiFontSizeText, placeholder: "12")
                .frame(width: 130)
        }

        VStack(alignment: .leading, spacing: 4) {
            Text("WINDOW OPACITY")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            HStack(spacing: 12) {
                Slider(value: $appState.appearance.windowOpacity, in: 0.3...1.0, step: 0.05)
                    .tint(Color.onyxBlue)

                Text("\(Int(appState.appearance.windowOpacity * 100))%")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(.gray)
                    .frame(width: 40)
            }
        }

        // Accent color picker
        VStack(alignment: .leading, spacing: 4) {
            Text("DEFAULT ACCENT")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            HStack(spacing: 8) {
                ForEach(AppearanceConfig.accentOptions, id: \.self) { hex in
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 24, height: 24)
                        .overlay(
                            Circle()
                                .stroke(Color.white, lineWidth: appState.appearance.accentHex == hex ? 2 : 0)
                        )
                        .onTapGesture {
                            appState.appearance.accentHex = hex
                        }
                }
            }
        }

        // Per-window accent color
        VStack(alignment: .leading, spacing: 4) {
            Text("WINDOW \(appState.windowIndex + 1) ACCENT")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            HStack(spacing: 8) {
                // "Default" option — removes per-window override
                Circle()
                    .fill(Color(hex: appState.appearance.accentHex))
                    .frame(width: 24, height: 24)
                    .overlay(
                        Circle()
                            .stroke(Color.white, lineWidth: appState.appearance.windowAccents[appState.windowIndex] == nil ? 2 : 0)
                    )
                    .overlay(
                        Text("D")
                            .font(.system(size: 8, weight: .bold, design: .monospaced))
                            .foregroundColor(.white.opacity(0.7))
                    )
                    .onTapGesture {
                        appState.appearance.windowAccents.removeValue(forKey: appState.windowIndex)
                    }

                ForEach(AppearanceConfig.accentOptions, id: \.self) { hex in
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 24, height: 24)
                        .overlay(
                            Circle()
                                .stroke(Color.white, lineWidth: appState.appearance.windowAccents[appState.windowIndex] == hex ? 2 : 0)
                        )
                        .onTapGesture {
                            appState.appearance.windowAccents[appState.windowIndex] = hex
                        }
                }
            }
        }
    }

    @ViewBuilder
    private var hostsPane: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                SectionHeader(title: "HOSTS")
                Spacer()
                Button(action: addHost) {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 9))
                        Text("Add Host")
                            .font(.system(size: 10, design: .monospaced))
                    }
                    .foregroundColor(appState.accentColor)
                }
                .buttonStyle(.plain)
            }

            ForEach(appState.hosts) { host in
                HostRow(
                    host: host,
                    appState: appState,
                    isEditing: editingHostID == host.id,
                    onToggleEdit: {
                        editingHostID = editingHostID == host.id ? nil : host.id
                    },
                    onDelete: {
                        appState.removeHost(host.id)
                        if editingHostID == host.id { editingHostID = nil }
                    }
                )
            }
        }
    }

    @ViewBuilder
    private var monitorPane: some View {
        // Monitor: container visibility
        VStack(alignment: .leading, spacing: 4) {
            Text("MONITOR")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            Toggle(isOn: Binding(
                get: { appState.appearance.showAllContainers },
                set: {
                    appState.appearance.showAllContainers = $0
                    appState.saveAppearance()
                }
            )) {
                Text("Show every docker container")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
            }
            .toggleStyle(.switch)

            Text("Off, the monitor lists only containers that have used CPU in the last five minutes, so a host running thirty idle containers stays readable. Also on C in the monitor overlay.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }

        // Extra timezone clocks
        VStack(alignment: .leading, spacing: 4) {
            Text("EXTRA CLOCKS")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            ForEach(0..<3, id: \.self) { i in
                TimezoneField(
                    index: i,
                    appState: appState,
                    accentColor: Color(hex: appState.appearance.accentHex)
                )
            }

            Toggle(isOn: Binding(
                get: { appState.appearance.use12HourClock },
                set: {
                    appState.appearance.use12HourClock = $0
                    appState.saveAppearance()
                }
            )) {
                Text("12-hour clock (AM/PM)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
            }
            .toggleStyle(.switch)

            Text("UTC always stays 24-hour. Also on P in the monitor overlay.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
        }

        // Timing.app API token
        VStack(alignment: .leading, spacing: 4) {
            Text("TIMING.APP")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            HStack(spacing: 8) {
                SecureField("API token from web.timingapp.com", text: Binding(
                    get: { appState.timing.apiToken },
                    set: { appState.timing.apiToken = $0 }
                ))
                .textFieldStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.06))
                .cornerRadius(3)

                if appState.timing.isConfigured {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Color.onyxGreen)
                }
            }

            Text("Get token at web.timingapp.com/integrations/tokens")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.3))

            // Project filter
            if appState.timing.isConfigured && !appState.timing.availableProjects.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
            Text("FILTER PROJECTS")
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.5))
                        .tracking(1)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            let selected = appState.timing.filterProjectIDs
                            let isAll = selected.isEmpty
                            Button(action: { appState.timing.filterProjectIDs = [] }) {
                                Text("All")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundColor(isAll ? .white : .gray.opacity(0.5))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(isAll ? Color(hex: appState.appearance.accentHex).opacity(0.3) : Color.white.opacity(0.06))
                                    .cornerRadius(3)
                            }
                            .buttonStyle(.plain)

                            // Top-level projects only. Up to three, each with its own bars
                            // and numbers, in the order chosen — the number on a chip is its
                            // place.
                            let full = selected.count >= TimingManager.maxFilterProjects
                            ForEach(appState.timing.availableProjects.filter { $0.depth == 0 }) { proj in
                                let position = selected.firstIndex(of: proj.id)
                                let isOn = position != nil
                                Button(action: { appState.timing.toggleFilterProject(proj.id) }) {
                                    HStack(spacing: 3) {
                                        Circle()
                                            .fill(Color(hex: proj.color))
                                            .frame(width: 6, height: 6)
                                        Text(proj.title)
                                            .font(.system(size: 10, design: .monospaced))
                                        if let position, selected.count > 1 {
                                            Text("\(position + 1)")
                                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                                .foregroundColor(.black)
                                                .padding(.horizontal, 3)
                                                .background(Color(hex: appState.appearance.accentHex))
                                                .cornerRadius(2)
                                        }
                                    }
                                    .foregroundColor(isOn ? .white : .gray.opacity(full ? 0.25 : 0.5))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(isOn ? Color(hex: appState.appearance.accentHex).opacity(0.3) : Color.white.opacity(0.06))
                                    .cornerRadius(3)
                                }
                                .buttonStyle(.plain)
                                .disabled(full && !isOn)
                                .help(full && !isOn ? "Three projects is the most — deselect one first" : "")
                            }
                        }
                    }

                    Text("Up to three. Each gets its own bars and numbers, in the order chosen.")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.4))
                }
        .padding(.top, 4)
            }
        }
    }

    @ViewBuilder
    private var pullRequestsPane: some View {
        // Applies to the merged GitHub + GitLab list, so
        // it sits above both rather than inside either.
        VStack(alignment: .leading, spacing: 4) {
            Text("PULL REQUESTS")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            Picker("", selection: Binding(
                get: { appState.appearance.prDraftFilter },
                set: {
                    appState.appearance.prDraftFilter = $0
                    appState.saveAppearance()
                }
            )) {
                ForEach(PRDraftFilter.allCases, id: \.self) { f in
                    Text(f.label).tag(f)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text("A PR counts as a draft if the forge says so, or if its title starts with \"Draft:\", \"WIP:\" or \"[draft]\" — some teams mark drafts by convention on a PR the API considers ready.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }

        // Also across both forges: which workflows a PR shows under itself.
        PRWorkflowSettingsSection()
        // And which of their labels it shows.
        PRLabelSettingsSection()
        // And the order those labels sort PRs in.
        PRLabelOrderSettingsSection()

        GitHubSettingsSection()
        GitLabSettingsSection(hosts: appState.hosts)
    }

    /// Seed local font-size text from the model. Called on view appear so
    /// re-opening Settings shows the current saved values.
    fileprivate func loadFontSizeText() {
        terminalFontSizeText = String(Int(appState.appearance.effectiveTerminalFontSize))
        uiFontSizeText = String(Int(appState.appearance.uiFontSize))
    }

    /// Parse a font-size text field, clamping to a sensible range. Returns
    /// nil if the input doesn't parse — caller keeps the existing value.
    /// Range is [8, 64]: 8 matches the prior minimum; 64 is a high cap so a
    /// fat-finger on `144` doesn't blow up the UI.
    static func parsedFontSize(_ text: String) -> Double? {
        guard let n = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return Double(min(64, max(8, n)))
    }

    /// Monospaced fonts that are actually installed on this system
    private var availableMonoFonts: [String] {
        AppearanceConfig.terminalFontOptions.filter { name in
            NSFont(name: name, size: 13) != nil
        }
    }

    private func addHost() {
        let newHost = HostConfig(label: "New Host", ssh: SSHConfig(host: "", user: "", port: 22, tmuxSession: "onyx"))
        appState.addHost(newHost)
        editingHostID = newHost.id
    }

    private func save() {
        // Commit staged font-size text now (clamped). Empty/garbage input
        // silently keeps the existing value rather than fighting the user
        // mid-edit.
        if let size = Self.parsedFontSize(terminalFontSizeText) {
            appState.appearance.terminalFontSize = size
        }
        if let size = Self.parsedFontSize(uiFontSizeText) {
            appState.appearance.uiFontSize = size
        }
        appState.saveHosts()
        appState.saveAppearance()
        appState.showSettings = false
        // Re-enumerate sessions so new/changed hosts are probed for key setup
        appState.refreshSessionList = true
    }
}

// MARK: - Host Row

private struct HostRow: View {
    let host: HostConfig
    @ObservedObject var appState: AppState
    let isEditing: Bool
    let onToggleEdit: () -> Void
    let onDelete: () -> Void

    @State private var label: String = ""
    @State private var sshHost: String = ""
    @State private var user: String = ""
    @State private var port: String = ""
    @State private var tmuxSession: String = ""
    @State private var identityFile: String = ""
    @State private var codeIntelEnabled: Bool = true
    @State private var jdtlsPath: String = ""
    @State private var heapMB: String = ""

    var body: some View {
        VStack(spacing: 0) {
            // Summary row
            HStack(spacing: 8) {
                Image(systemName: host.isLocal ? "desktopcomputer" : "network")
                    .font(.system(size: 11))
                    .foregroundColor(appState.accentColor.opacity(0.6))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(host.label)
                            .font(.system(size: 12, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(host.paused ? 0.5 : 0.9))

                        if host.paused {
                            Text("PAUSED")
                                .font(.system(size: 8, weight: .bold, design: .monospaced))
                                .foregroundColor(Color.onyxAmber)
                                .tracking(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.onyxAmber.opacity(0.15))
                                .cornerRadius(3)
                        }
                    }

                    if host.id != HostConfig.localhostID {
                        let display = host.ssh.user.isEmpty ? host.ssh.host : "\(host.ssh.user)@\(host.ssh.host)"
                        Text((display.isEmpty ? "not configured" : display) + tunnelSummary)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.gray.opacity(0.4))
                    }
                }

                Spacer()

                // Pause / resume. Deliberately on the summary row, not
                // buried in the edit form — it's the control you reach for
                // when a host is misbehaving right now.
                if host.id != HostConfig.localhostID {
                    Button(action: { appState.setHostPaused(host.id, paused: !host.paused) }) {
                        Image(systemName: host.paused ? "play.circle" : "pause.circle")
                            .font(.system(size: 14))
                            .foregroundColor(host.paused ? Color.onyxAmber : .gray.opacity(0.5))
                            .frame(width: 24, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(host.paused
                          ? "Resume \(host.label) — Onyx will reconnect"
                          : "Pause \(host.label) — stop all connection attempts, keep everything else")
                }

                if host.id != HostConfig.localhostID {
                    Button(action: onToggleEdit) {
                        Image(systemName: isEditing ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10))
                            .foregroundColor(.gray.opacity(0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .onTapGesture {
                if host.id != HostConfig.localhostID { onToggleEdit() }
            }

            // Expanded edit form
            if isEditing && host.id != HostConfig.localhostID {
                VStack(spacing: 8) {
                    OnyxTextField(label: "Label", text: $label, placeholder: "My Server")
                    OnyxTextField(label: "Host", text: $sshHost, placeholder: "192.168.1.100")
                    OnyxTextField(label: "User", text: $user, placeholder: "root")

                    tunnelField

                    HStack(spacing: 12) {
                        OnyxTextField(label: "Port", text: $port, placeholder: "22")
                            .frame(width: 80)
                        OnyxTextField(label: "tmux session", text: $tmuxSession, placeholder: "onyx")
                    }

                    OnyxTextField(label: "Identity file", text: $identityFile, placeholder: "~/.ssh/id_ed25519")

                    codeIntelFields

                    HStack {
                        Spacer()
                        Button(action: onDelete) {
                            Text("Remove")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(Color.onyxRed)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                .onAppear {
                    label = host.label
                    sshHost = host.ssh.host
                    user = host.ssh.user
                    port = String(host.ssh.port)
                    tmuxSession = host.ssh.tmuxSession
                    identityFile = host.ssh.identityFile
                    codeIntelEnabled = host.codeIntel.enabled
                    jdtlsPath = host.codeIntel.jdtlsPath
                    heapMB = String(host.codeIntel.heapMB)
                }
                .onChange(of: label) { _, v in updateHost { $0.label = v } }
                .onChange(of: sshHost) { _, v in updateHost { $0.ssh.host = v } }
                .onChange(of: user) { _, v in updateHost { $0.ssh.user = v } }
                .onChange(of: port) { _, v in updateHost { $0.ssh.port = Int(v) ?? 22 } }
                .onChange(of: tmuxSession) { _, v in updateHost { $0.ssh.tmuxSession = v } }
                .onChange(of: identityFile) { _, v in updateHost { $0.ssh.identityFile = v } }
                .onChange(of: codeIntelEnabled) { _, v in updateHost { $0.codeIntel.enabled = v } }
                .onChange(of: jdtlsPath) { _, v in updateHost { $0.codeIntel.jdtlsPath = v } }
                .onChange(of: heapMB) { _, v in updateHost { $0.codeIntel.heapMB = Int(v) ?? 0 } }
            }
        }
        .background(Color.white.opacity(0.04))
        .cornerRadius(6)
    }

    /// " via jump" for a host reached through another, or why it can't be.
    private var tunnelSummary: String {
        guard host.tunnelHostID != nil else { return "" }
        switch HostTunnel.chain(to: host, in: appState.hosts) {
        case .success(let path): return " via " + path.reversed().map(\.label).joined(separator: " via ")
        case .failure(.missing): return " — its tunnel host was removed"
        case .failure(.loop): return " — tunnel hosts loop"
        }
    }

    /// Which host this one is reached through: directly, or any other
    /// host that isn't itself reached through this one.
    @ViewBuilder
    private var tunnelField: some View {
        let candidates = HostTunnel.candidates(for: host, in: appState.hosts)
        VStack(alignment: .leading, spacing: 3) {
            Text("REACH THROUGH")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.5))
                .tracking(1)
            Picker("", selection: Binding(
                get: { host.tunnelHostID },
                set: { id in updateHost { $0.tunnelHostID = id } }
            )) {
                Text("Directly").tag(UUID?.none)
                ForEach(candidates) { other in
                    Text(other.label).tag(UUID?.some(other.id))
                }
                // Keep a choice that's no longer offered on the menu, so
                // the picker doesn't silently show "Directly".
                if let id = host.tunnelHostID, !candidates.contains(where: { $0.id == id }) {
                    Text("(unavailable)").tag(UUID?.some(id))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            if host.tunnelHostID != nil {
                Text("Onyx connects to the host chosen here and has it carry the connection on, so Host is the address as THAT host sees it — a name or IP on its network.")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Per-host code-intelligence (jdtls) controls — extracted to keep the
    /// edit-form body cheap for the type checker.
    @ViewBuilder
    private var codeIntelFields: some View {
        Divider().background(Color.white.opacity(0.08)).padding(.vertical, 2)
        Toggle(isOn: $codeIntelEnabled) {
            Text("Code intelligence (Java)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
        }
        .toggleStyle(.switch)
        .tint(appState.accentColor)
        if codeIntelEnabled {
            OnyxTextField(label: "jdtls path", text: $jdtlsPath,
                          placeholder: "~/.onyx/jdtls/bin/jdtls")
            OnyxTextField(label: "Max heap (MB, 0 = default)", text: $heapMB, placeholder: "0")
                .frame(width: 200)
        }
    }

    private func updateHost(_ transform: (inout HostConfig) -> Void) {
        var updated = host
        transform(&updated)
        appState.updateHost(updated)
    }
}

struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 10, weight: .bold, design: .monospaced))
            .foregroundColor(.gray.opacity(0.5))
            .tracking(3)
            .padding(.bottom, 4)
    }
}

// MARK: - Timezone Autocomplete Field

private struct TimezoneField: View {
    let index: Int
    @ObservedObject var appState: AppState
    let accentColor: Color

    @State private var query: String = ""
    @State private var showSuggestions = false
    @State private var initialized = false

    /// All known timezone IDs with friendly labels for searching
    private static let allTimezones: [(id: String, label: String)] = {
        TimeZone.knownTimeZoneIdentifiers.sorted().map { id in
            let city = id.split(separator: "/").last.map(String.init) ?? id
            let display = city.replacingOccurrences(of: "_", with: " ")
            let abbrev = TimeZone(identifier: id)?.abbreviation() ?? ""
            return (id: id, label: "\(display) (\(abbrev)) — \(id)")
        }
    }()

    private var suggestions: [(id: String, label: String)] {
        let q = query.lowercased()
        guard !q.isEmpty else { return [] }
        return Self.allTimezones.filter { $0.label.lowercased().contains(q) }.prefix(8).map { $0 }
    }

    private var currentValue: String {
        index < appState.appearance.extraTimezones.count ? appState.appearance.extraTimezones[index] : ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("\(index + 1).")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.4))
                    .frame(width: 16)

                TextField("Type city or region...", text: $query, onEditingChanged: { editing in
                    showSuggestions = editing
                })
                .textFieldStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.06))
                .cornerRadius(3)
                .onAppear {
                    if !initialized {
                        query = currentValue
                        initialized = true
                    }
                }
                .onChange(of: query) { _, newValue in
                    // If the user typed something that exactly matches an ID, commit it
                    if TimeZone(identifier: newValue) != nil {
                        commitTimezone(newValue)
                    }
                }

                // Clear button
                if !query.isEmpty {
                    Button(action: {
                        query = ""
                        commitTimezone("")
                        showSuggestions = false
                    }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.gray.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }
            }

            // Suggestions dropdown
            if showSuggestions && !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(suggestions, id: \.id) { tz in
                        Button(action: {
                            query = tz.id
                            commitTimezone(tz.id)
                            showSuggestions = false
                        }) {
                            Text(tz.label)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.white.opacity(0.7))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.white.opacity(0.04))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(Color(nsColor: NSColor(white: 0.1, alpha: 1.0)))
                .cornerRadius(4)
                .padding(.leading, 24) // align with text field
            }
        }
    }

    private func commitTimezone(_ value: String) {
        while appState.appearance.extraTimezones.count <= index {
            appState.appearance.extraTimezones.append("")
        }
        appState.appearance.extraTimezones[index] = value
        // Remove trailing empty entries
        while appState.appearance.extraTimezones.last?.isEmpty == true {
            appState.appearance.extraTimezones.removeLast()
        }
    }
}

/// Flowtree controller settings — endpoint URL + optional Cloudflare Access
/// service-token (client id/secret). Once a URL is set, reminders can be
/// submitted to a workstream from the monitor overlay.
