# Onyx: what we have, and what we lack

*As of 0.23 (2026-12-03). It's an honest inventory, written to be
argued with.*

## What Onyx is, in one line

**Mission control for work you've handed off: agents on every machine
you have, and the PRs and pipelines they produce, in one glance, over
terminals that are always connected.** (Site hero, 0.22 onward.)

## Assets: what neither competitor has

### 1. Remote-first, and persistent by default

- Sessions are tmux sessions on your hosts. Close the lid, change
  networks, walk away for a day, and they're live again when you're
  back.
- Every host keeps an active SSH connection plus a warm standby
  (`ConnectionPair`), with instant failover, sleep and wake handling,
  and a hard cap of two connections per host.
- You can reach a host through another host (`tunnelHostID`), and
  pause a host.
- It's hardened against hostile remote shells (noexec, zsh history
  expansion, the ~1 KB TTY ceiling). Nobody else has paid that tuition.
- A host without tmux now says so and Onyx installs tmux there (0.23).
- **Compare:**
  - cmux keeps work alive while you're away only on its paid Cloud VMs;
    its remote tmux is beta and off by default.
  - Knife has no notion of a host at all.

### 2. Claude awareness across machines

- A bridge (`OnyxMCP`) on each host. Claude Code's hooks report from
  remote machines, including under `su -`, with pane lookup.
- Claudes are **matched to the tmux session they run in**, leave the
  list when they quit, and are checked against their panes after
  sleep.
- Permission prompts can be gated and answered in Onyx.
- Alerts are urgent or not, and the user decides per machine where
  they go, including the phone through ntfy, Pushover, a webhook or
  iMessage.
- **Compare:** cmux's and Knife's hooks report from the local Mac
  (cmux also over `cmux ssh`). Neither sees a Claude started in a tmux
  session on a server you SSH'd into the old-fashioned way.

### 3. The work those agents produce, across every repo

- Every open PR and MR (GitHub and **GitLab**), with:
  - **chosen labels** in their colors (agents leave them);
  - the CI workflows you've chosen, with the job each one is on;
  - unresolved threads and merge state;
  - a details card on hover (0.23).
- Tracked pipelines, failures first, in the menu bar.
- **Compare:** cmux shows one PR number and status per workspace. Knife
  shows the active tab's repo through `gh`. Neither has a cross-repo PR
  wall, GitLab, labels, or job-level CI.

### 4. Ambient awareness, everywhere on the Mac

- The monitor overlay, in detailed and simple layouts.
- **Fleet charts** (CPU, GPU, memory) for up to six hosts.
- **A desktop widget** (Onyx Sessions), a **compact window**, and a
  **menu bar** item.
- Today's reminders or calendar, and time tracking.
- The dock bounces on a blocked agent.
- **Neither competitor has a widget, a fleet view, or anything about
  your day.**

### 5. Breadth for real work on a host

- Notes per session, carried between Macs through shared state on a
  home host.
- A file browser and editor that save back to the host.
- LSP code navigation.
- Browser tabs.
- MCP tools that let agents *show* things (HTML, diagrams, 3D models,
  text).

### 6. Taste

- A jet-black translucent overlay, with a clear voice in the copy.
  It competes with Knife for people who care about how their tools
  look, and is a clear contrast with cmux's "everything is a pane".

## Liabilities: where we lose today

Ordered by how much each costs us against cmux and Knife.

| # | Gap | Who beats us | Cost |
| --- | --- | --- | --- |
| 1 | **No auto-update, no Homebrew cask, no LICENSE file, no README pitch.** 2 GitHub stars and about 230 DMG downloads across 9 releases (about 15–25 per release). | cmux (Sparkle, brew, 29k★), Knife (Sparkle) | Every user we win has to come back to the site for every release. Silent attrition. |
| 2 | **Claude only.** No OSC 9/99/777 notifications, no Codex, Gemini, OpenCode or other hooks. | cmux (13 agents plus OSC) | Excludes every Codex user and every multi-agent user. Cheap to fix. |
| 3 | **No phone app in anyone's hands.** Onyx Today and Onyx for iPad are built but not on the App Store or TestFlight. Alert forwarding needs ntfy or Pushover set up. | Knife (free App Store app, approve from push), cmux (paid TestFlight) | The "agent is waiting, I'm away from my desk" moment is the most emotional one in this category. |
| 4 | **Agents can't drive Onyx.** The MCP tools display; there's no API to list sessions across hosts, read a screen, send keys, or open a session. | cmux (socket and CLI), Knife (`tab` socket, the overseer) | Orchestration on top is where the category is heading. |
| 5 | **No chat view or permission cards.** You supervise Claude by reading its terminal. | Knife | It matters most on small screens and with many agents. |
| 6 | **No discoverability.** No Show HN, no comparison pages, no per-agent pages. The name collides with other "Onyx" products: an open-source AI search platform, and a Polymarket trading terminal that had a Show HN in 2025-12. | cmux (dozens of SEO pages) | People searching for what we do can't find us. |
| 7 | **No splits or vertical-tab picture in the marketing.** We have the ⌘J list and favorites, but the screenshot people share is cmux's sidebar with rings. | cmux | Mostly perception: we need to show ours. |
| 8 | Apple Silicon only, macOS 14+, no Linux, Windows or TUI. | cmux (TUI everywhere) | Acceptable. It's the same market cmux started in. |
| 9 | Usage limits aren't shown. | Knife | Small, but loved. |
