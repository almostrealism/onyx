# Competitor: cmux

*Researched 2026-12-04 from primary sources (cmux.com, the GitHub repo,
the GitHub API, Hacker News). The research was a snapshot; re-check the
numbers before quoting them.*

## What it is

A native macOS terminal for running many coding agents in parallel, by
**Manaflow** (founders on X: @lawrencecchen, @austinywang). Swift and
AppKit, rendering through **libghostty**, and it reads your Ghostty
config for themes, fonts and keybindings. Tagline: *"The terminal built
for multitasking, organization, and programmability."*
([cmux.com](https://cmux.com/), [README](https://github.com/manaflow-ai/cmux))

- **License:** GPL-3.0-or-later for the app. The server side (web,
  Cloudflare workers, relay) is BSL 1.1, and production use or
  self-hosting needs a commercial license. ([README § License](https://github.com/manaflow-ai/cmux#license))
- **Platforms:** the Mac app (macOS 14+). There is also a separate
  **cmux TUI** for macOS, Linux and Windows (`curl … | sh`), a
  tmux-like workspace tree with browser tabs and a "machine rail" for
  SSH and Cloud. ([cmux.com/tui](https://cmux.com/tui))
- **iOS:** in beta on TestFlight. It pairs with the Mac over their own
  "iroh" network (Tailscale optional), lets you attach to terminals, and
  forwards notifications. **Paid:** iOS comes with Pro or Founder's
  Edition. ([docs/ios](https://cmux.com/docs/ios), [pricing](https://cmux.com/pricing))

## Business model

The terminal and local agents are free forever. The money is in cloud
compute. ([cmux.com/pricing](https://cmux.com/pricing))

| Plan | Price | Adds |
| --- | --- | --- |
| Free | $0 | The whole Mac app, local agents with your own keys |
| Plus | $15/mo | 1 saved Cloud VM (2–8 vCPU) |
| Pro | $50/mo ($40 yearly) | Up to 5 Cloud VMs (20 vCPU / 40 GB pooled), **the iOS app**, email support |
| Max | $200/mo | 80 vCPU / 160 GB pool, VMs up to 64 GB / 32 vCPU |
| Team | $60/user/mo | Pro per seat, central billing |
| Enterprise | Custom | Self-hosted or air-gapped execution, SSO/SAML, audit logs (sessions, network, browser), MDM policies, SOC 2 |

Cloud VMs are "persistent Linux machines in the cloud: pets, not
cattle". There's also "CodeRouter" (agents and models) and "cmux AI" in
the docs nav. **The strategic point:** cmux's answer to "my agent should
keep running when I close the laptop" is *rent our VMs*. Their founder
said as much on launch day: a phone sync "doesn't solve the problem of
closing my laptop" ([HN](https://news.ycombinator.com/item?id=47079718)).

## Traction

- **GitHub:** 29,086 stars and 2,724 forks. The repo was created
  2026-01-28 and pushed to daily. The API's `open_issues_count` (issues
  plus PRs) is 13,918, which reads as both a very active community and
  a large backlog. ([API](https://api.github.com/repos/manaflow-ai/cmux))
- **Show HN, 2026-02-19:** 198 points and 77 comments. Mostly positive
  ("vertical tabs for a terminal emulator seems killer"), with early
  bug complaints ("a buggy mess. Can't switch top tabs…", which the
  founder answered with a fix release), and someone noting "18
  releases in two days". An earlier "Show HN: Cmux – Coding Agent
  Multiplexer" ran on 2025-10-15. ([HN](https://news.ycombinator.com/item?id=47079718),
  [HN 2025](https://news.ycombinator.com/item?id=45596024))
- **Endorsement:** Mitchell Hashimoto (Ghostty's author) is quoted
  praising it in search results; that quote wasn't independently verified.
- **Community:** Discord, WhatsApp, WeChat, a subreddit (r/cmux),
  YouTube, LinkedIn, and READMEs in 21 languages.
- **Cadence:** frequent releases. The changelog shows 0.65.2 on
  2026-10-14 and 0.65.2.2 on 2026-10-27, plus nightly builds through
  their own Sparkle feed. ([changelog](https://cmux.com/docs/changelog))

## Features

Taken from the [README](https://github.com/manaflow-ai/cmux) and
[docs](https://cmux.com/docs/getting-started).

- **Vertical tabs and workspaces:** the sidebar shows each workspace's
  git branch, **linked PR status and number**, working directory,
  listening ports and latest notification text. There are horizontal
  and vertical splits, and workspace groups.
- **Notifications:**
  - A blue "ring" on a pane and a lit-up sidebar tab when an agent
    needs you, plus a notification panel (⌘I), "jump to latest unread"
    (⌘⇧U) and a macOS notification.
  - It's triggered by **OSC 9/99/777**, so any agent that emits them
    works with no setup, or by `cmux notify` from agent hooks.
- **Agent integrations:**
  - `cmux hooks setup` installs hooks for 13 agents: Claude Code,
    Codex, Grok, OpenCode, Pi, Amp, Cursor CLI, Gemini, Rovo Dev,
    Copilot, CodeBuddy, Factory and Qoder.
  - `cmux claude-teams` turns Claude Code teammates into native splits.
  - It supports oh-my-opencode, oh-my-codex, oh-my-pi and
    oh-my-claudecode.
  - It has "skills" for agents ([cmux-skills](https://github.com/manaflow-ai/cmux-skills)).
- **In-app browser:** a scriptable API ported from Vercel's
  agent-browser. Agents snapshot the accessibility tree, click, fill
  forms, evaluate JS, and read console and network activity. It can
  import cookies from 20+ browsers.
- **Programmability:** a CLI and Unix socket that create workspaces,
  split panes, send keystrokes, read screen contents, take screenshots
  and drive the browser. Project commands live in `cmux.json`.
- **Session restore:**
  - It restores the layout, working directories, best-effort scrollback
    and browser history, then runs each agent's resume command from the
    IDs its hooks saved.
  - It does not keep live processes running unless you opt in to
    `cmux local-tmux`, and that can't survive a logout or reboot.
  - The homepage claims sessions survive "a full computer restart"; per
    the README that's reconstruction, not live processes.
- **SSH and remote work:**
  - `cmux ssh user@host` gives a remote workspace with browser panes
    routed through the remote network, drag-and-drop scp, notifications
    back to the Mac, and reconnects. Mosh is optional.
  - **Remote tmux mirroring** (`cmux ssh-tmux`, beta, off by default)
    attaches in tmux control mode (`-CC`, tmux 3.2+) and maps sessions,
    windows and panes to workspaces, tabs and splits.
    ([docs/ssh](https://cmux.com/docs/ssh), [docs/remote-tmux](https://cmux.com/docs/remote-tmux))
  - Deep links (`cmux://ssh?...`) let other sites put an "Open in cmux"
    button on a VM.
- **Admin:** MDM policies (disable the browser, disable iOS remote
  control) and a "Vault".

## Positioning and GTM

- **"A primitive, not a solution."** ([The Zen of cmux](https://github.com/manaflow-ai/cmux#the-zen-of-cmux))
  It's deliberately unopinionated: give developers composable parts.
  That flatters its power users, and it's also why cmux doesn't show
  you anything you didn't build yourself, such as PRs across repos or
  machine health.
- **SEO at scale:**
  - A landing page per agent: "A terminal for Claude Code / Codex /
    OpenCode / Gemini CLI / Aider / Amp / Cursor CLI / Pi / Hermes".
  - Comparison pages: cmux vs Alacritty, Conductor, Cursor, Devin,
    Ghostty, Herdr, iTerm2, Kitty, OpenCode, Superset; plus "Best
    terminal for Mac" and "Best terminals and agent workspaces for AI
    coding agents in 2026".
  - **None of these pages mentions Onyx or Knife.**
    ([guides](https://cmux.com/guides), [compare](https://cmux.com/compare/best-terminal-for-ai-coding-agents))
- **Install:** a DMG, a Homebrew cask, Sparkle auto-update, shell
  completions, and a nightly channel.
- **Launch playbook:** Show HN, a founder's "why I built it" story (Claude's
  notification "is always just 'Claude is waiting for your input' with
  no context"), a demo video, X, Discord, and many very fast
  releases answering every bug report in public.

## Weaknesses and openings

1. **Remote work is an add-on, and its persistence is paid.**
   - The model is local workspaces; SSH is a workspace type.
   - Remote tmux is beta and off by default.
   - Live persistence needs opting in locally, and keeping work alive
     while the Mac is away is sold as Cloud VMs ($15–200/mo).
   - A user on HN reports "the whole cmux freezes for 2–10 seconds when
     a ssh session is open", and the reply said to use cmux-tui instead
     ([HN](https://news.ycombinator.com/item?id=49285938)).
   - Someone shipped "ClaudeTTY: An Undying Replacement for Cmux"
     ([HN](https://news.ycombinator.com/item?id=50199096)), which hints
     that persistence is a felt gap.
2. **No overview above a single workspace.** PR status is one number
   per workspace. There's no list of every open PR across repos, no CI
   job detail, no labels, no GitLab, no machine health, no fleet view,
   no calendar or reminders.
3. **The phone app is behind $50/mo** and still on TestFlight.
4. **Quality across a huge surface area.** The issue volume, the launch
   bug reports and the SSH freezes all point the same way: shipping
   speed is high and polish is uneven.
5. **Unopinionated by design.** Users get primitives and assemble the
   workflow themselves, so a curated "this is what needs you" view is
   left on the table.

## What it does better than Onyx today

- **Distribution:** auto-update, Homebrew, translated READMEs, a big
  community, and SEO pages. Onyx has none of these (see
  [onyx-position.md](onyx-position.md)).
- **Works with any agent:** OSC notifications plus 13 agents' hooks.
  Onyx's agent awareness is Claude Code only.
- **Programmability:** a socket API and CLI that agents and scripts use
  to drive the terminal. Onyx's MCP tools let agents *show* things and
  *notify*, but not drive sessions.
- **A scriptable browser** for agents to check their own web work.
- **Splits and vertical tabs**, and Ghostty config compatibility, which
  makes switching from Ghostty free.
- **Agent resume after relaunch.** Onyx gets the same through tmux, but
  only for remote hosts and local tmux.
