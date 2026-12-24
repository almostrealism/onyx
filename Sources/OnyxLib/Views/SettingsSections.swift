//
// SettingsSections.swift
//
// Responsibility: The per-feature blocks of the settings panel — the
//                 forges, the file-search filter, page watches, shared
//                 state, and alert forwarding.
// Scope: Views. Each is a self-contained section that SettingsView places
//        in order and otherwise knows nothing about.
//
// Split out of SettingsView.swift, which had grown past a thousand lines
// and, more to the point, past the point where SwiftUI's type checker
// would infer the body in reasonable time — adding one more section to
// that single `var body` is what pushed it over. A section per struct
// keeps each one cheap to compile and cheap to find.
//
// Nothing here changed in the move except visibility: `private` becomes
// internal so SettingsView can still place them.
//

import SwiftUI
import OnyxVersion
import AppKit
import OnyxCore
import OnyxUI
import OnyxSSH

struct FlowtreeSettingsSection: View {
    @ObservedObject private var config = FlowtreeConfigStore.shared

    private func field(_ placeholder: String, get: @escaping () -> String, set: @escaping (String) -> Void, secure: Bool = false) -> some View {
        let binding = Binding(get: get, set: set).sanitizingStylizedText()
        return Group {
            if secure {
                SecureField(placeholder, text: binding)
            } else {
                TextField(placeholder, text: binding)
            }
        }
        .textFieldStyle(.plain)
        .font(.system(size: 11, design: .monospaced))
        .foregroundColor(.white.opacity(0.8))
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(Color.white.opacity(0.06))
        .cornerRadius(3)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("FLOWTREE")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            HStack(spacing: 8) {
                field("Controller URL (e.g. https://flowtree.example.com)",
                      get: { config.controllerURL }, set: { config.controllerURL = $0 })
                if config.isConfigured {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Color.onyxGreen)
                }
            }

            Text("Cloudflare Access service token — optional; needed for the cloud instance, not for a local one")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.3))
                .padding(.top, 6)

            field("CF-Access-Client-Id",
                  get: { config.clientId }, set: { config.clientId = $0 })
            field("CF-Access-Client-Secret",
                  get: { config.clientSecret }, set: { config.clientSecret = $0 }, secure: true)
        }
    }
}

/// GitHub PR watch settings — token + repo URLs. Styled to match the
/// Timing.app block above.
struct GitHubSettingsSection: View {
    /// "Watching 2 repos + 1 owner" — an owner entry stands for however
    /// many repos it turns out to have, so counting them as repos would
    /// be wrong.
    static func watchSummary(_ specs: [GitHubRepoSpec]) -> String {
        let owners = specs.filter(\.isOwnerWide).count
        let repos = specs.count - owners
        var parts: [String] = []
        if repos > 0 { parts.append("\(repos) repo\(repos == 1 ? "" : "s")") }
        if owners > 0 { parts.append("\(owners) owner\(owners == 1 ? "" : "s")") }
        return "Watching " + (parts.isEmpty ? "nothing" : parts.joined(separator: " + "))
    }

    @ObservedObject private var config = GitHubConfigStore.shared
    @State private var reposText: String = ""
    @State private var hasInitializedText = false
    @State private var pipelinesText: String = ""
    @State private var hasInitializedPipelinesText = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("GITHUB")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            HStack(spacing: 8) {
                SecureField("Personal access token (classic — scope: repo)",
                            text: Binding(
                                get: { config.token },
                                set: { config.token = $0 }
                            ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(3)

                if !config.token.isEmpty {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Color.onyxGreen)
                }
            }

            Text("Get token at github.com/settings/tokens (classic)")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.3))

            Text("REPOS — one per line: owner/repo, or just owner for all of them")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(.gray.opacity(0.5))
                .tracking(1)
                .padding(.top, 6)

            TextEditor(text: $reposText.sanitizingStylizedText())
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color.white.opacity(0.06))
                .cornerRadius(3)
                .frame(minHeight: 70, maxHeight: 110)
                .onAppear {
                    if !hasInitializedText {
                        reposText = config.repoURLs.joined(separator: "\n")
                        hasInitializedText = true
                    }
                }
                .onChange(of: reposText) { _, newValue in
                    let lines = newValue
                        .split(whereSeparator: \.isNewline)
                        .map { String($0).trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    if lines != config.repoURLs {
                        config.repoURLs = lines
                        // Kick a fresh poll so the section repopulates
                        // immediately rather than waiting for the next tick.
                        PullRequestManager.shared.refresh()
                    }
                }

            if !config.parsedRepos.isEmpty {
                Text(Self.watchSummary(config.parsedRepos))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.4))
            }

            MineOnlyToggle(
                isOn: Binding(get: { config.mineOnly },
                              set: { config.mineOnly = $0; PullRequestManager.shared.refresh() }),
                username: config.username
            )

            Text("PIPELINES — one workflow or run URL per line")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(.gray.opacity(0.5))
                .tracking(1)
                .padding(.top, 10)

            TextEditor(text: $pipelinesText.sanitizingStylizedText())
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color.white.opacity(0.06))
                .cornerRadius(3)
                .frame(minHeight: 70, maxHeight: 110)
                .onAppear {
                    if !hasInitializedPipelinesText {
                        pipelinesText = config.pipelineURLs.joined(separator: "\n")
                        hasInitializedPipelinesText = true
                    }
                }
                .onChange(of: pipelinesText) { _, newValue in
                    let lines = newValue
                        .split(whereSeparator: \.isNewline)
                        .map { String($0).trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    if lines != config.pipelineURLs {
                        config.pipelineURLs = lines
                        WorkflowMonitor.shared.refresh()
                    }
                }

            if !config.parsedPipelines.isEmpty {
                Text("Watching \(config.parsedPipelines.count) pipeline\(config.parsedPipelines.count == 1 ? "" : "s")")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.4))
            }
        }
    }
}

/// Which workflows appear under each open PR. Offers the names the app
/// has seen on PRs rather than asking the user to type any; nothing is
/// on by default — see WorkflowFilterStore.
struct PRWorkflowSettingsSection: View {
    @ObservedObject private var filter = WorkflowFilterStore.shared
    @ObservedObject private var ci = PRPipelineMonitor.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("CI ON OPEN PRs")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            Text("Each open PR can list the latest run of its workflows. Switch on the ones that gate a merge; the rest stay out of the way.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)

            let names = filter.offered()
            if names.isEmpty {
                Text(ci.isLoading
                     ? "Looking at your open PRs…"
                     : "No workflows seen yet — they appear here once an open PR has run one.")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.4))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            } else {
                ForEach(names, id: \.self) { name in
                    Toggle(isOn: Binding(get: { filter.isIncluded(name) },
                                         set: { filter.setIncluded(name, $0) })) {
                        Text(name)
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(.white.opacity(0.75))
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(Color.onyxBlue)
                }
                Text(Self.summary(included: filter.included.count, offered: names.count))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.4))
                    .padding(.top, 2)
            }
        }
    }

    static func summary(included: Int, offered: Int) -> String {
        included == 0
            ? "Showing none of \(offered) — nothing appears under your PRs yet"
            : "Showing \(included) of \(offered)"
    }
}

/// Which labels open PRs show. Offers the labels the app has seen on open
/// PRs, each in its color; nothing is on by default — see LabelFilterStore.
struct PRLabelSettingsSection: View {
    @ObservedObject private var filter = LabelFilterStore.shared
    @ObservedObject private var ghManager = PullRequestManager.shared
    @ObservedObject private var glManager = GitLabMergeRequestManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("LABELS ON OPEN PRs")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            Text("Switch on the labels worth seeing — the ones you or your agents use to say something about a PR. The overlay shows them by name in their colors; simple mode shows the color alone, as a dot.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)

            let names = filter.offered()
            if names.isEmpty {
                Text(ghManager.isLoading || glManager.isLoading
                     ? "Looking at your open PRs…"
                     : "No labels seen yet — they appear here once an open PR carries one.")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.4))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            } else {
                let colors = filter.colors
                ForEach(names, id: \.self) { name in
                    Toggle(isOn: Binding(get: { filter.isIncluded(name) },
                                         set: {
                                             filter.setIncluded(name, $0)
                                             if $0 { FeatureTipStore.shared.used("prs.labels") }
                                         })) {
                        HStack(spacing: 6) {
                            PRLabelDot(label: PRLabel(name: name, colorHex: colors[name] ?? ""),
                                       size: 8)
                            Text(name)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.white.opacity(0.75))
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(Color.onyxBlue)
                }
                Text(Self.summary(included: filter.included.count, offered: names.count))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.4))
                    .padding(.top, 2)
            }
        }
    }

    static func summary(included: Int, offered: Int) -> String {
        included == 0
            ? "Showing none of \(offered) — no labels appear on your PRs yet"
            : "Showing \(included) of \(offered)"
    }
}

/// The order labels sort open PRs in (docs/pr-list.md). Where a list
/// follows CI activity the order only settles what's finished: running
/// PRs stay newest first, then failed by label, then passed by label.
struct PRLabelOrderSettingsSection: View {
    @ObservedObject private var store = AppearanceStore.shared
    @ObservedObject private var filter = LabelFilterStore.shared

    var body: some View {
        let order = store.config.prLabelOrder
        let colors = filter.colors
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding(get: { store.config.prSortByLabels },
                                 set: { on in edit { $0.prSortByLabels = on } })) {
                Text("Sort open PRs by label")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.white.opacity(0.75))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(Color.onyxBlue)

            Text("A PR sorts by the highest of its labels in this list; PRs with none of them come last. Running PRs still come first, newest job first — then failed PRs by label, then passed ones. With the overlay grouped, labels sort within each group.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(order.enumerated()), id: \.element) { index, name in
                HStack(spacing: 6) {
                    Text("\(index + 1)")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.4))
                        .frame(width: 14, alignment: .trailing)
                    PRLabelDot(label: PRLabel(name: name, colorHex: colors[name] ?? ""), size: 8)
                    Text(name)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.white.opacity(store.config.prSortByLabels ? 0.75 : 0.4))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer()
                    orderButton("chevron.up", help: "Move up", disabled: index == 0) {
                        edit { $0.prLabelOrder.swapAt(index, index - 1) }
                    }
                    orderButton("chevron.down", help: "Move down", disabled: index == order.count - 1) {
                        edit { $0.prLabelOrder.swapAt(index, index + 1) }
                    }
                    orderButton("xmark", help: "Take out of the order", disabled: false) {
                        edit { $0.prLabelOrder.remove(at: index) }
                    }
                }
            }

            let unplaced = filter.offered().filter { !order.contains($0) }
            if !unplaced.isEmpty {
                Text(order.isEmpty ? "Add labels, most important first:" : "Add:")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.5))
                    .padding(.top, 2)
                FlowLayout(spacing: 4, lineSpacing: 4) {
                    ForEach(unplaced, id: \.self) { name in
                        Button {
                            edit { $0.prLabelOrder.append(name) }
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "plus").font(.system(size: 7))
                                PRLabelDot(label: PRLabel(name: name, colorHex: colors[name] ?? ""))
                                Text(name).font(.system(size: 9, design: .monospaced))
                            }
                            .foregroundColor(.white.opacity(0.6))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.05))
                            .cornerRadius(3)
                            .fixedSize()
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private func edit(_ change: (inout AppearanceConfig) -> Void) {
        var config = store.config
        change(&config)
        store.config = config
        store.save()
    }

    private func orderButton(_ symbol: String, help: String, disabled: Bool,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 8, weight: .semibold))
                .foregroundColor(.white.opacity(disabled ? 0.15 : 0.5))
                .frame(width: 14, height: 14)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(help)
    }
}

/// Compact "only my PRs/MRs" switch with the auto-detected username shown
/// once it's resolved. Shared by the GitHub and GitLab settings sections.
struct MineOnlyToggle: View {
    @Binding var isOn: Bool
    let username: String

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(username.isEmpty ? "Only mine" : "Only mine (@\(username))")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.6))
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .tint(Color.onyxBlue)
        .padding(.top, 2)
    }
}

struct SearchFilterSettingsSection: View {
    @ObservedObject var appState: AppState

    private func toggle(_ id: String) {
        var ids = appState.appearance.searchFileTypeIDs
        if let i = ids.firstIndex(of: id) { ids.remove(at: i) } else { ids.append(id) }
        appState.appearance.searchFileTypeIDs = ids
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SEARCH FILTER")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)
                .padding(.top, 12)

            Text("Restrict file search to these types (none = all files)")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(SearchFileType.presets) { type in
                        let on = appState.appearance.searchFileTypeIDs.contains(type.id)
                        Button(action: { toggle(type.id) }) {
                            Text(type.label)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(on ? .white : .gray.opacity(0.5))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(on ? Color(hex: appState.appearance.accentHex).opacity(0.3)
                                              : Color.white.opacity(0.06))
                                .cornerRadius(4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

struct GitLabSettingsSection: View {
    /// Only single-segment paths are known to be groups up front; deeper
    /// ones are resolved by asking GitLab, so they're counted as projects
    /// here rather than guessed at.
    static func watchSummary(_ specs: [GitLabProjectSpec]) -> String {
        let groups = specs.filter(\.isDefinitelyGroup).count
        let projects = specs.count - groups
        var parts: [String] = []
        if projects > 0 { parts.append("\(projects) project\(projects == 1 ? "" : "s")") }
        if groups > 0 { parts.append("\(groups) group\(groups == 1 ? "" : "s")") }
        return "Watching " + (parts.isEmpty ? "nothing" : parts.joined(separator: " + "))
    }

    /// This Mac's hosts, any of which GitLab's requests can leave from.
    let hosts: [HostConfig]
    @ObservedObject private var config = GitLabConfigStore.shared
    @State private var projectsText: String = ""
    @State private var hasInitializedProjects = false
    @State private var pipelinesText: String = ""
    @State private var hasInitializedPipelines = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("GITLAB")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color(hex: "FC6D26").opacity(0.85))
                .tracking(2)
                .padding(.top, 12)

            HStack(spacing: 8) {
                SecureField("Personal access token (scope: read_api)",
                            text: Binding(
                                get: { config.token },
                                set: { config.token = $0 }
                            ))
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(3)

                if !config.token.isEmpty {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundColor(Color.onyxGreen)
                }
            }

            Text("Get token at gitlab.com/-/user_settings/personal_access_tokens")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.3))

            EgressRoutePicker(integration: .gitlab, hosts: hosts,
                              test: { GitLabMergeRequestManager.shared.testConnection(completion: $0) },
                              onChange: { TodayState.refreshServices() })
                .padding(.top, 6)

            Text("PROJECTS — one per line: group/project, or a group for everything under it")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(.gray.opacity(0.5))
                .tracking(1)
                .padding(.top, 6)

            TextEditor(text: $projectsText.sanitizingStylizedText())
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color.white.opacity(0.06))
                .cornerRadius(3)
                .frame(minHeight: 70, maxHeight: 110)
                .onAppear {
                    if !hasInitializedProjects {
                        projectsText = config.projectURLs.joined(separator: "\n")
                        hasInitializedProjects = true
                    }
                }
                .onChange(of: projectsText) { _, newValue in
                    let lines = newValue
                        .split(whereSeparator: \.isNewline)
                        .map { String($0).trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    if lines != config.projectURLs {
                        config.projectURLs = lines
                        GitLabMergeRequestManager.shared.refresh()
                    }
                }

            if !config.parsedProjects.isEmpty {
                Text(Self.watchSummary(config.parsedProjects))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.4))
            }

            MineOnlyToggle(
                isOn: Binding(get: { config.mineOnly },
                              set: { config.mineOnly = $0; GitLabMergeRequestManager.shared.refresh() }),
                username: config.username
            )

            Text("PIPELINES — one /-/pipelines/<id> URL per line")
                .font(.system(size: 9, weight: .medium, design: .monospaced))
                .foregroundColor(.gray.opacity(0.5))
                .tracking(1)
                .padding(.top, 10)

            TextEditor(text: $pipelinesText.sanitizingStylizedText())
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color.white.opacity(0.06))
                .cornerRadius(3)
                .frame(minHeight: 70, maxHeight: 110)
                .onAppear {
                    if !hasInitializedPipelines {
                        pipelinesText = config.pipelineURLs.joined(separator: "\n")
                        hasInitializedPipelines = true
                    }
                }
                .onChange(of: pipelinesText) { _, newValue in
                    let lines = newValue
                        .split(whereSeparator: \.isNewline)
                        .map { String($0).trimmingCharacters(in: .whitespaces) }
                        .filter { !$0.isEmpty }
                    if lines != config.pipelineURLs {
                        config.pipelineURLs = lines
                        GitLabPipelineMonitor.shared.refresh()
                    }
                }

            if !config.parsedPipelines.isEmpty {
                Text("Watching \(config.parsedPipelines.count) pipeline\(config.parsedPipelines.count == 1 ? "" : "s")")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.4))
            }
        }
    }
}

/// Where an integration's requests leave from: this Mac, or one of its
/// hosts — for services a network policy only lets in from certain
/// places (docs/egress.md). Reusable: an integration that can be routed
/// puts one of these in its settings.
struct EgressRoutePicker: View {
    let integration: Integration
    let hosts: [HostConfig]
    /// Try the route now; reports a line and whether it worked.
    let test: (@escaping (String, Bool) -> Void) -> Void
    let onChange: () -> Void
    @ObservedObject private var router = EgressRouter.shared
    @State private var result: (text: String, ok: Bool)?
    @State private var testing = false

    /// Remote hosts only: a local one is this Mac, which is "This Mac".
    private var candidates: [HostConfig] { hosts.filter { !$0.isLocal } }

    var body: some View {
        let route = router.route(for: integration)
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text("SEND REQUESTS FROM")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.5))
                    .tracking(1)
                Picker("", selection: Binding(
                    get: { route },
                    set: { router.setRoute($0, for: integration); result = nil; onChange() })) {
                    Text("This Mac").tag(EgressRoute.direct)
                    ForEach(candidates, id: \.id) { host in
                        Text(host.label + (host.paused ? " (paused)" : "")).tag(EgressRoute.viaHost(host.id))
                    }
                    if let id = route.hostID, !candidates.contains(where: { $0.id == id }) {
                        Text("A removed host").tag(route)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .fixedSize()
                Button(testing ? "Testing…" : "Test") {
                    testing = true
                    result = nil
                    test { text, ok in
                        testing = false
                        result = (text, ok)
                    }
                }
                .controlSize(.small)
                .disabled(testing)
            }
            Text(route == .direct
                 ? "\(integration.label) is reached from this Mac. If a network policy only lets it in from certain machines, choose one of your hosts: requests are made there with curl, over its SSH connection."
                 : "Requests are made on the host with curl, over its SSH connection; the token goes in curl's config on stdin, never on a command line. The host must be connected and have curl.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
            if let result {
                Text(result.text)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(result.ok ? Color.onyxGreen.opacity(0.8) : Color.onyxRed.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Page watches

/// Watch a URL for one specific change.
///
/// Last in the settings list on purpose: almost nobody wants this, and
/// the people who do want it badly. It's the mechanism behind "tell me
/// the moment Apple's configurator stops saying the 512GB option is
/// coming later" — a question no feed or alert service answers precisely,
/// because the signal is a string on a page rather than an article about
/// the page.
struct PageWatchSettingsSection: View {
    @ObservedObject private var store = PageWatchStore.shared
    @State private var label = ""
    @State private var url = ""
    @State private var text = ""
    @State private var trigger: WatchTrigger = .disappears
    @State private var interval = PageWatch.defaultInterval

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PAGE WATCHES")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            Text("Polls a page and tells you when one string appears or disappears. Checked while Onyx is running, no more often than every \(PageWatch.minimumInterval) minutes.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)

            ForEach(store.entries) { entry in
                WatchRow(entry: entry)
            }

            Divider().background(Color.white.opacity(0.06)).padding(.vertical, 2)

            watchField("Name", text: $label, placeholder: "What to call it")
            watchField("URL", text: $url, placeholder: "https://…")

            Picker("", selection: $trigger) {
                ForEach(WatchTrigger.allCases, id: \.self) { t in
                    Text(t.label).tag(t)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            if trigger.needsText {
                watchField("Text", text: $text, placeholder: "The exact string to look for")
            }

            HStack(spacing: 8) {
                Text("Every")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.5))
                Stepper("\(interval) min", value: $interval,
                        in: PageWatch.minimumInterval...720, step: 5)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.white.opacity(0.7))

                Spacer()

                Button(action: addWatch) {
                    Text("Add watch")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(canAdd ? Color.onyxBlue : .gray.opacity(0.3))
                }
                .buttonStyle(.plain)
                .disabled(!canAdd)
            }
        }
    }

    private var canAdd: Bool {
        PageWatch(label: label, url: url, trigger: trigger, text: text,
                  intervalMinutes: interval).isRunnable && !label.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func addWatch() {
        guard canAdd else { return }
        store.add(PageWatch(label: label, url: url, trigger: trigger,
                            text: text, intervalMinutes: interval))
        label = ""; url = ""; text = ""
    }

    private func watchField(_ title: String, text: Binding<String>, placeholder: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.gray.opacity(0.5))
                .frame(width: 34, alignment: .leading)
            TextField(placeholder, text: text.sanitizingStylizedText())
                .textFieldStyle(.plain)
                .font(.system(size: 11, design: .monospaced))
                .foregroundColor(.white.opacity(0.8))
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.06))
                .cornerRadius(3)
        }
    }
}

/// One configured watch: what it's for, what it last saw, and whether
/// it's actually working — a watch that has been 403ing for a week is
/// worse than no watch, so the last check and any error are always shown.
struct WatchRow: View {
    let entry: WatchEntry
    @ObservedObject private var store = PageWatchStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 6, height: 6)
                Text(entry.watch.label)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)

                Spacer()

                Button(action: { PageWatchManager.shared.checkNow(entry.id) }) {
                    Text("check")
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(Color.onyxBlue.opacity(0.7))
                }
                .buttonStyle(.plain)

                Button(action: { store.remove(entry.id) }) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8))
                        .foregroundColor(.gray.opacity(0.5))
                        .frame(width: 14, height: 14)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Text(status)
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(statusColor)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 3)
    }

    private var dotColor: Color {
        if entry.state.firedAt != nil { return Color.onyxGreen }
        if entry.state.lastError != nil { return Color.onyxRed }
        if entry.state.lastCheck == nil { return .gray.opacity(0.4) }
        return Color.onyxBlue.opacity(0.6)
    }

    private var statusColor: Color {
        if entry.state.firedAt != nil { return Color.onyxGreen.opacity(0.8) }
        if entry.state.lastError != nil { return Color.onyxRed.opacity(0.7) }
        return .gray.opacity(0.4)
    }

    private var status: String {
        if let fired = entry.state.firedAt {
            return "FIRED \(Self.stamp.string(from: fired)) — \(entry.watch.trigger.label)"
        }
        if let err = entry.state.lastError { return err }
        guard let last = entry.state.lastCheck else {
            return "Not checked yet — the first check only takes a baseline."
        }
        let seen = entry.state.present == true ? "text present" : "text absent"
        return "\(seen) at \(Self.stamp.string(from: last)) · waiting for \(entry.watch.trigger.label)"
    }

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d HH:mm"
        return f
    }()
}

// MARK: - Shared state (home host)

/// Where session notes and favorites live.
///
/// The picker is the whole answer to "how do I get my notes on my other
/// Mac": pick a host both machines can reach and they meet in a file in
/// its `~/.onyx/`. Moving between homes MERGES rather than adopting, so
/// this control can't lose anything — which is why it's safe to have as a
/// one-click picker rather than an import/export dance.
struct SharedStateSettingsSection: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var sync = SharedStateSync.shared

    /// Local hosts are excluded: "share via this Mac" is what the default
    /// already is, and syncing a file to yourself is a round trip that
    /// achieves nothing.
    private var candidates: [HostConfig] {
        appState.hosts.filter { !$0.isLocal }
    }

    private var homeLabel: String? {
        sync.homeHost(in: appState.hosts)?.label
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "SHARED STATE")

            Picker("", selection: Binding(
                get: { sync.homeHostID },
                set: { SharedStateSync.shared.setHomeHost($0) }
            )) {
                Text("This Mac only").tag(UUID?.none)
                ForEach(candidates) { host in
                    Text(host.label).tag(UUID?.some(host.id))
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()

            HStack(spacing: 10) {
                Text(SharedStateSync.statusLine(sync.status, hostLabel: homeLabel,
                                                lastWrittenBy: sync.lastWrittenBy))
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(statusColor)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)

                if sync.homeHostID != nil {
                    Button(action: { SharedStateSync.shared.syncNow() }) {
                        Text("Sync now")
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(appState.accentColor)
                    }
                    .buttonStyle(.plain)
                }
            }

            if sync.homeHostID != nil {
                Text("Connects with \(appState.appearance.sshEngine.syncsBuiltIn ? "the built-in SSH client" : "OpenSSH") — change it in Settings → Hosts → SSH client.")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(.gray.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }

            Text("Session notes, favorite sessions, tracked pipelines and which workflows show under open PRs are kept in ~/.onyx/shared-state.json on the chosen host, so every Mac running Onyx sees the same set. A change reaches your other machines within about a minute, or straight away when you switch to one. API tokens are never shared — they stay on this Mac. Your Mac keeps its own copy and works normally when the host is unreachable. Changing hosts merges the two sets — nothing is replaced or deleted.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var statusColor: Color {
        switch sync.status {
        case .failed:         return Color.onyxRed.opacity(0.8)
        case .waitingForHost: return Color.onyxAmber.opacity(0.7)
        case .synced:         return .gray.opacity(0.6)
        case .syncing:        return appState.accentColor.opacity(0.8)
        case .localOnly:      return .gray.opacity(0.45)
        }
    }
}

// MARK: - Alert forwarding (phone / watch)

/// Getting an alert off the Mac and onto a wrist.
///
/// The explanation carries weight here, because the thing users expect —
/// "forward my Mac notifications to my watch" — does not exist. The watch
/// mirrors a PHONE. So Onyx sends the alert to something the phone already
/// listens to, and the panel says which options those are and what each
/// one costs to set up.
struct AlertForwardingSettingsSection: View {
    @ObservedObject var appState: AppState
    @ObservedObject private var store = AlertForwardingStore.shared
    @ObservedObject private var forwarder = AlertForwarder.shared

    private var config: AlertForwardingConfig { store.config }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "ALERTS ON THIS MAC")

            // The person's choice, per machine. An agent says only whether
            // an alert is urgent; where it goes from there is set here.
            Picker("", selection: Binding(
                get: { appState.appearance.externalDelivery },
                set: {
                    appState.appearance.externalDelivery = $0
                    appState.saveAppearance()
                }
            )) {
                ForEach(ExternalDelivery.allCases) { choice in
                    Text(choice.label).tag(choice)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text("Which agent alerts reach Notification Center on this Mac. Every alert also shows in the app and the menu bar regardless. Agents send alerts as urgent unless you've told them to be quiet; \"Never\" is for a machine you aren't sitting at.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 8)

            SectionHeader(title: "ALERTS ON YOUR PHONE")

            Picker("", selection: Binding(
                get: { config.service },
                set: { service in store.update { $0.service = service } }
            )) {
                ForEach(PushService.allCases) { service in
                    Text(service.label).tag(service)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()

            if config.service != .off {
                VStack(alignment: .leading, spacing: 8) {
                    serviceFields

                    Picker("", selection: Binding(
                        get: { config.threshold },
                        set: { threshold in store.update { $0.threshold = threshold } }
                    )) {
                        ForEach(ForwardThreshold.allCases) { t in
                            Text(t.label).tag(t)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    HStack(spacing: 10) {
                        Button(action: { AlertForwarder.shared.sendTest() }) {
                            Text("Send a test")
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(appState.accentColor)
                        }
                        .buttonStyle(.plain)

                        if let result = forwarder.lastResult {
                            Text(result)
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(result.hasPrefix("sent")
                                                 ? .gray.opacity(0.6)
                                                 : Color.onyxRed.opacity(0.8))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 4)
            }

            Text(explanation)
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var serviceFields: some View {
        switch config.service {
        case .off:
            EmptyView()
        case .ntfy:
            OnyxTextField(label: "ntfy topic", text: Binding(
                get: { config.ntfyTopic },
                set: { v in store.update { $0.ntfyTopic = v } }
            ), placeholder: "onyx-2f9a7c41")
            OnyxTextField(label: "ntfy server", text: Binding(
                get: { config.ntfyServer },
                set: { v in store.update { $0.ntfyServer = v } }
            ), placeholder: "https://ntfy.sh")
        case .pushover:
            OnyxTextField(label: "Pushover user key", text: Binding(
                get: { config.pushoverUser },
                set: { v in store.update { $0.pushoverUser = v } }
            ), placeholder: "u…")
            OnyxTextField(label: "Pushover app token", text: Binding(
                get: { config.pushoverToken },
                set: { v in store.update { $0.pushoverToken = v } }
            ), placeholder: "a…")
        case .webhook:
            OnyxTextField(label: "POST URL", text: Binding(
                get: { config.webhookURL },
                set: { v in store.update { $0.webhookURL = v } }
            ), placeholder: "https://…")
        case .imessage:
            OnyxTextField(label: "Send to", text: Binding(
                get: { config.imessageRecipient },
                set: { v in store.update { $0.imessageRecipient = v } }
            ), placeholder: "+15551234567 or you@icloud.com")
        }
    }

    private var explanation: String {
        switch config.service {
        case .off:
            return "An Apple Watch mirrors your iPhone, not your Mac — macOS notifications never reach it. Pick a service your phone already listens to and Onyx will send urgent alerts there, which is what makes your wrist buzz."
        case .ntfy:
            return "Free. Install ntfy from the App Store, subscribe it to a topic, and put the same topic here. Anyone who knows the topic name can publish to it, so use something unguessable rather than \"onyx\". Urgent alerts go out at max priority, which is the one iOS delivers insistently."
        case .pushover:
            return "One-off purchase, and the most reliable of these. Create an application at pushover.net for the token; the user key is on your dashboard. Urgent alerts are sent high-priority, so they arrive through Do Not Disturb."
        case .webhook:
            return "Any endpoint that takes a JSON POST — a Discord or Slack webhook, Home Assistant, a shortcut runner. The body carries title, body, urgent, external and session, plus `text` and `content` copies so Slack and Discord webhooks work with no adapter."
        case .imessage:
            return "No signup: Onyx asks Messages on this Mac to text you. iMessage is data rather than SMS, so a carrier that filters gateway messages has nothing to filter. Send to your own number or Apple ID and it lands on every device you're signed in on. macOS will ask once for permission to control Messages — the first send fails if you decline."
        }
    }
}

/// Claude Code's permission prompts, answered in Onyx instead of the terminal.
struct ClaudeHooksSettingsSection: View {
    @ObservedObject var appState: AppState

    var body: some View {
        // Claude Code permission gating
        VStack(alignment: .leading, spacing: 4) {
            Text("CLAUDE CODE HOOKS")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            Toggle(isOn: Binding(
                get: { appState.appearance.claudeHooksGatePermissions },
                set: {
                    appState.appearance.claudeHooksGatePermissions = $0
                    appState.syncClaudeGatePermissions()
                }
            )) {
                Text("Approve tool calls in Onyx UI")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
            }
            .toggleStyle(.switch)

            Text("When on, Claude shows a banner in Onyx instead of the terminal prompt when it needs permission for a tool call. Only tools that your Claude settings require approval for are affected — auto-allowed tools pass through untouched. Requires the bridge installed via ⌘K → 'Install Onyx MCP'.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Sync to iPhone and iPad

/// The switch that lets Onyx Today on a phone reach the home host
/// (docs/ios-plan.md, "How a new device is set up"), and the pairing code
/// for a phone that can't get the key from iCloud Keychain.
///
/// The code is a credential to the home host, so it is shown only when
/// asked for, inline — no popover (CLAUDE.md: a popover that changes size
/// crashes the app) — and hidden again with one click.
struct DeviceSyncSettingsSection: View {
    /// Whether Settings offers it. The iOS app isn't released yet, and this
    /// puts a key on your hosts for it — so it shows only where it's
    /// already on, or with `defaults write ai.almostrealism.onyx ShowDeviceSync
    /// -bool true` for testing the app.
    static var shown: Bool {
        DeviceSyncManager.shared.isOn || UserDefaults.standard.bool(forKey: "ShowDeviceSync")
    }

    @ObservedObject var appState: AppState
    @ObservedObject private var sync = SharedStateSync.shared
    @ObservedObject private var device = DeviceSyncManager.shared
    @State private var showingCode = false

    private var home: HostConfig? { sync.homeHost(in: appState.hosts) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionHeader(title: "IPHONE AND IPAD")

            Toggle(isOn: Binding(
                get: { device.isOn },
                set: { on in
                    if on, let home { device.enable(home: home, appState: appState) }
                    if !on { showingCode = false; device.disable(home: home, appState: appState) }
                }
            )) {
                Text("Sync to iPhone and iPad")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.8))
            }
            .toggleStyle(.switch)
            .disabled(home == nil || isWorking)

            Text(statusText)
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(statusColor)
                .fixedSize(horizontal: false, vertical: true)

            if device.isOn {
                Button(action: { showingCode.toggle() }) {
                    Text(showingCode ? "Hide pairing code" : "Show pairing code")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(appState.accentColor)
                }
                .buttonStyle(.plain)

                if showingCode, let pairing = device.pairingCode() {
                    PairingCodeView(pairing: pairing.code, tokensIncluded: pairing.tokensIncluded,
                                    accent: appState.accentColor)
                }
            }

            if device.isOn {
                iPadHosts
            }

            Text("Makes an SSH key for Onyx, adds it to the home host's ~/.ssh/authorized_keys (the line ends \(OnyxKey.comment)), checks the phone's SSH client can sign in with it, and puts it in iCloud Keychain with the host's address and host key. Onyx Today on your iPhone then reads the same shared state as this Mac. Turning it off removes the key from the host and from iCloud Keychain.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var isWorking: Bool {
        if case .working = device.state { return true }
        return false
    }

    /// The iPad opens terminals on any host with a route: the same key,
    /// installed and proved there.
    @ViewBuilder private var iPadHosts: some View {
        let remote = appState.hosts.filter { !$0.isLocal }
        VStack(alignment: .leading, spacing: 4) {
            Button(action: { appState.setUpHostsForDevices() }) {
                Text(device.settingUp.map { "Setting up \($0)…" } ?? "Set up every host for iPad")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(appState.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(device.settingUp != nil || remote.isEmpty)

            ForEach(remote) { host in
                HStack(spacing: 6) {
                    Text(host.label)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.white.opacity(0.7))
                    Text(iPadStatus(host))
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(device.setupProblems[host.id] != nil
                                         ? Color.onyxRed.opacity(0.8) : .gray.opacity(0.5))
                        .lineLimit(2)
                }
            }

            Text("Adds the same key to each host's authorized_keys and checks the iPad's SSH client can sign in, so Onyx on an iPad can open your tmux sessions there. Paused hosts are skipped. The addresses and host keys travel in the shared state; the key itself stays in the keychain.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    private func iPadStatus(_ host: HostConfig) -> String {
        if let problem = device.setupProblems[host.id] { return problem }
        if device.routes[host.id] != nil { return "ready for iPad" }
        if host.paused { return "paused — skipped" }
        return "not set up"
    }

    private var statusText: String {
        guard home != nil else { return "Choose a home host above first: it's what the phone connects to." }
        switch device.state {
        case .off: return "Off."
        case .working(let what): return what
        case .failed(let why): return "Not set up: \(why)"
        case .on(let pointer, let synced):
            let target = "\(pointer.user)@\(pointer.address)" + (pointer.port == 22 ? "" : ":\(pointer.port)")
            return synced
                ? "On — your iPhone and iPad find \(target) through iCloud Keychain."
                : "On for \(target), but this build of Onyx can't use iCloud Keychain — pair your phone with the code."
        }
    }

    private var statusColor: Color {
        switch device.state {
        case .failed: return Color.onyxRed.opacity(0.8)
        case .working: return appState.accentColor.opacity(0.8)
        case .on(_, let synced): return synced ? .gray.opacity(0.6) : Color.onyxAmber.opacity(0.8)
        case .off: return .gray.opacity(0.45)
        }
    }
}

/// A pairing code as a QR code the phone's camera opens, and as text.
struct PairingCodeView: View {
    let pairing: PairingCode
    let tokensIncluded: Bool
    let accent: Color
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if let url = pairing.url, let image = QRCode.image(for: url.absoluteString, size: 180) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 180, height: 180)
                    .background(Color.white)
                    .cornerRadius(4)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Point your iPhone's camera at the code and open it in Onyx Today, or copy it and paste it there.")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundColor(.white.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                Text(tokensIncluded
                     ? "It holds the key to the home host and your API tokens — treat it like a password."
                     : "It holds the key to the home host — treat it like a password. Your API tokens didn't fit; they arrive through iCloud Keychain, or enter them on the phone.")
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(Color.onyxAmber.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: copy) {
                    Text(copied ? "Copied" : "Copy code")
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(accent)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.03))
        .cornerRadius(6)
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(pairing.text, forType: .string)
        copied = true
    }
}

// MARK: - SSH client

/// Which SSH client Onyx's remote calls ride (docs/ios-plan.md, phase 4):
/// OpenSSH, or the built-in one the iPhone and iPad have no alternative
/// to — for shared state only, or for everything but terminals.
struct SSHClientSettingsSection: View {
    @ObservedObject var appState: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionHeader(title: "SSH CLIENT")

            Picker("", selection: Binding(
                get: { appState.appearance.sshEngine },
                set: {
                    appState.appearance.sshEngine = $0
                    appState.saveAppearance()
                    SharedStateSync.shared.syncNow()
                }
            )) {
                ForEach(SSHEngine.allCases) { engine in
                    Text(engine.label).tag(engine)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(maxWidth: 320, alignment: .leading)

            Text("Built-in is Onyx's own SSH client, in the app rather than /usr/bin/ssh. It reads your ~/.ssh/config and known_hosts and signs in with your Ed25519 or ECDSA key (never RSA, and not through ssh-agent); a host reached through ProxyJump is refused rather than connected to directly. \"For everything\" moves git, files, stats, docker and shared state onto it; terminals stay on OpenSSH. OpenSSH is the default, and switching back takes effect at once.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Settings → General → UPDATES: Sparkle's switches, or why this copy
/// can't update itself (docs/auto-update.md).
struct UpdatesSettingsSection: View {
    @ObservedObject private var updater = SoftwareUpdater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("UPDATES")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundColor(Color.onyxBlue.opacity(0.7))
                .tracking(2)

            if let reason = updater.unavailableReason {
                Text(reason)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Toggle(isOn: Binding(
                    get: { updater.automaticallyChecks },
                    set: { updater.automaticallyChecks = $0 }
                )) {
                    Text("Check for updates automatically")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white.opacity(0.8))
                }
                .toggleStyle(.switch)

                Toggle(isOn: Binding(
                    get: { updater.automaticallyDownloads },
                    set: { updater.automaticallyDownloads = $0 }
                )) {
                    Text("Download and install them in the background")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.white.opacity(0.8))
                }
                .toggleStyle(.switch)
                .disabled(!updater.automaticallyChecks)

                HStack(spacing: 10) {
                    Button("Check Now") { updater.checkForUpdates() }
                        .disabled(!updater.canCheckForUpdates)
                    Text(lastCheckText)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundColor(.gray.opacity(0.5))
                }
                .padding(.top, 2)
            }

            Text("Onyx \(OnyxVersion.current). Checks once a day against the latest GitHub release; nothing about you or this Mac is sent. Updates are signed, and an update that doesn't match the key in this copy is refused.")
                .font(.system(size: 9, design: .monospaced))
                .foregroundColor(.gray.opacity(0.4))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var lastCheckText: String {
        guard let date = updater.lastCheck else { return "Not checked yet" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .full
        return "Last checked " + f.localizedString(for: date, relativeTo: Date())
    }
}
