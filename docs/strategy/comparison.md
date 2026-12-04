# Side by side: Onyx, cmux, Knife Terminal

*As of 2026-12-04. Sources are in [cmux.md](cmux.md),
[knife-terminal.md](knife-terminal.md) and
[onyx-position.md](onyx-position.md). ✓ means it ships, ◐ means partial,
beta or paid, and — means it doesn't exist.*

## Where the agents live

| | Onyx | cmux | Knife |
| --- | --- | --- | --- |
| Agents on this Mac | ◐ local tmux sessions | ✓ | ✓ |
| Agents on your own remote hosts | **✓ the core model** | ◐ `cmux ssh`; remote tmux in beta | — just ssh in a tab |
| Sessions survive closing the laptop | **✓ tmux on the host, reattached instantly** | ◐ only on paid Cloud VMs, or opt-in local tmux | — resumes Claude by session id |
| Survives network changes and sleep | ✓ active plus standby connection | ◐ Mosh transport | n/a |
| Hosts reached through other hosts | ✓ | ◐ through `~/.ssh/config` | — |
| Hosted compute | — (bring your own) | ✓ $15–200/mo | — |

## Knowing which agent needs you

| | Onyx | cmux | Knife |
| --- | --- | --- | --- |
| Claude Code hooks | ✓ across hosts, matched to tmux sessions | ✓ | ✓ |
| Other agents (Codex, Gemini, OpenCode…) | — | **✓ 13 agents** | ◐ Codex in chat view |
| Generic OSC 9/99/777 notifications | — | ✓ | ◐ the bell |
| Answer a permission prompt in the app | ✓ | — (in the terminal) | ✓ cards |
| Chat view of a session | — | — | ✓ |
| Usage and limit bars | — | — | ✓ |
| Unread queue and jump to next | ◐ session list, alerts | ✓ ⌘⇧U | ◐ pulsing tabs |

## Beyond the terminal

| | Onyx | cmux | Knife |
| --- | --- | --- | --- |
| Every open PR across repos | **✓ GitHub and GitLab** | ◐ one per workspace | ◐ active repo only |
| CI job detail, labels, hover card | **✓** | — | ◐ checks ✓✗ |
| Pipelines you track yourself | ✓ | — | — |
| Machine stats and fleet charts | **✓** | — | — |
| Calendar, reminders, time tracking | ✓ | — | — |
| Notes per session | ✓ synced between Macs | ◐ workspace description | — |
| File browser and editor on the host | ✓ | ◐ drag-and-drop scp | — |
| Scriptable in-app browser for agents | — (browser tabs only) | ✓ | — |
| Socket or CLI for agents to drive the terminal | — | ✓ | ✓ |
| An agent dispatches work from a request | — | — | ✓ Jobs and the overseer |
| Share a live session with someone | — | — | ✓ |

## Off the desk

| | Onyx | cmux | Knife |
| --- | --- | --- | --- |
| Desktop widget | **✓** | — | — |
| Menu bar | ✓ | — | — |
| Compact window | ✓ | — | ◐ mini popout terminal |
| iPhone | ◐ built, not shipped | ◐ TestFlight, Pro $50/mo | **✓ free on the App Store** |
| iPad terminals | ◐ built, not shipped | ◐ same app | ◐ iPhone app on iPad |
| Push alerts to the phone | ◐ ntfy, Pushover, webhook, iMessage | ◐ paid | ✓ with context |

## Getting it and keeping it

| | Onyx | cmux | Knife |
| --- | --- | --- | --- |
| Price | Free | Free, cloud paid | Free |
| License | **none in the repo** | GPL-3 (app), BSL (server) | MIT |
| Auto-update | — | ✓ Sparkle | ✓ Sparkle |
| Homebrew | — | ✓ | — |
| Renderer | SwiftTerm | libghostty (GPU) | SwiftTerm |
| Reads your Ghostty config | — | ✓ | — |
| Community | — | Discord, Reddit, 29k★ | — |

## Others in the field

cmux's own comparison pages name these; we haven't researched them in
depth.

- **Conductor** and **Superset**: GUI orchestrators built on worktrees.
  They're opinionated about workflow, and Superset is Electron.
- **Herdr**: agent multiplexing that runs inside a terminal.
- **Warp**: an agentic terminal, with Oz cloud orchestration.
- **zmx**: libghostty-based session persistence. It replaces tmux.
- **Paseo** (Show HN 2026-03): desktop, mobile and CLI.
- **Happy Coder**: a mobile client for Claude Code.
- **ClaudeTTY**, "an undying replacement for cmux", which says
  persistence is a felt gap.
- **colm**, a niri-like terminal billed as a cmux alternative.

There are many small entrants, which tells us the category is real.
None of them claims the multi-host, persistent, PR-and-CI-aware
position.
