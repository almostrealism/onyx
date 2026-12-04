# Competitor: Knife Terminal (CW&T)

*Researched 2026-12-04 from the repo README
([cheewee2000/knife-terminal](https://github.com/cheewee2000/knife-terminal)),
the GitHub API, and the App Store listing. cwandt.com sits behind a bot
check and couldn't be read, so CW&T's own announcement, if there is one,
is unverified.*

## What it is

*"CW&T's own terminal."* CW&T is the design studio of Che-Wei Wang and
Taylor Levy, known for physical objects such as the Herring Blade
utility knife. Knife is a native Swift app, SwiftUI plus **SwiftTerm**,
the same terminal engine Onyx uses. Its iPhone companion mirrors the
Mac's live sessions over **CloudKit**. It started as an Electron app,
which is still in `legacy/electron/`.

- **License:** MIT. Free. ([API](https://api.github.com/repos/cheewee2000/knife-terminal))
- **Mac distribution:**
  - GitHub releases as zips: v1.3.12 on 2026-10-20 through v1.4.44 on
    2026-11-26, about weekly, and often several a day.
  - Sparkle updates from an `appcast.xml` in the repo.
  - Building from source needs CW&T's own signing team (`L6DVQR8JB9`).
- **iPhone:**
  - "Knife Terminal — your terminal, mirrored", **free on the App
    Store**, by CW&T Studio LLC. Version 1.0.0 shipped 2026-09-05.
    Requires iOS 17, listed under Developer Tools and Utilities, with
    **0 ratings**.
  - Its pitch: *"Private by design — everything syncs through your own
    private iCloud database. No accounts, no analytics, no servers of
    ours."*
    ([App Store](https://apps.apple.com/us/app/knife-terminal/id6806097093))
- **Traction:** effectively none in public. 3 stars and 4 forks; the
  forks (eddieinfinitemachine, freekatet, tyleryancey) are individuals'
  builds. No HN stories. It reads as a studio's in-house tool, opened up.

## Features

All from the README.

- **Mac sidebar:** tabs, then recent Claude Code projects read from
  `~/.claude.json`. Click one and it opens a tab in that folder
  running `claude`.
- **Chat view (⌘⌥C):**
  - The active tab's Claude Code or Codex session rendered as chat
    from its transcript.
  - Runs of tool calls fold to one line, and the line in progress
    shows the running tool.
  - **Permission prompts and Claude's multiple-choice questions are
    cards with buttons.**
  - The composer types into the tab, with a queued state.
  - **Usage bars** (5-hour, weekly, per model), and a model and effort
    switcher.
- **Git panel (⌘⌥B):**
  - The active tab's repo: branch, ahead and behind, changed files,
    and **open PRs with their checks** and open issues, through `gh`,
    refreshed every 60 seconds.
  - `agent` beside an issue opens a tab running Claude on it.
- **Claude alert hooks:**
  - The tab pulses while Claude works and glows with a chime when it's
    waiting.
  - **The phone push says why:** the permission or question text, or
    the last paragraph of Claude's reply.
  - It also handles the `StopFailure` hook when a usage limit is hit.
- **Session restore:** tabs and working directories come back, and
  each project tab relaunches `claude --resume <its session id>`.
- **Links:** URLs and file paths on screen open on a plain click.
  `file.swift:12` opens VS Code at that line.
- **iPhone mirror:**
  - Every tab's rendered text tail and its last 50 chat messages are
    published to your private CloudKit database.
  - It's fully interactive: quick keys and a compose bar create
    `Input` records the Mac types into the real PTY.
  - **The round trip is a few seconds**, "made for 'yes, continue',
    not vim": silent CloudKit pushes, falling back to 10-second
    polling.
  - Push notifications, with a badge counting waiting tabs. From the
    phone you can open a closed project on the Mac.
- **Collaborative mode:** invite someone to a tab through the system
  share sheet. A CloudKit share gives the guest read and write access
  to that one tab.
- **"Jobs": dictate a request, one Mac runs it.**
  - You type or dictate a request on the phone.
  - The executor Mac asks Haiku to choose which project it belongs to
    (by git remote, with auto-written descriptions), with a confidence
    threshold and a tap-to-pick fallback.
  - Then a Sonnet "overseer" whose only tool is the tab socket API
    (`open`, `type`, `key`, `read`, `status`, `wait`) drives a real
    `claude` tab, answers its questions, and has it commit and push.
  - You can watch or take over from the Mac or the phone.
  - Several Macs can share one iCloud zone, and one of them is the
    executor.
- **Taste:**
  - The CW&T design system: Space Mono, ink on paper, hairline rules.
  - **Per-user style profiles** (`cw`, `taylor`): one bans
    grey-on-black, strips bold, and reserves `#00FF00` for the active
    shell.
  - It's a terminal with opinions about type, which is its own kind of
    pull.

## Positioning

- To the public: *"your terminal, mirrored"*, privacy-first,
  phone-first supervision of Claude Code on your own Mac.
- In practice, it's a studio's personal **agent cockpit**: Claude
  projects as the primary object, chat as an alternative to the
  terminal, and the phone as the remote control.

## Weaknesses and openings

1. **Everything runs on the one Mac.**
   - There's no host model: SSH is just a command you run in a tab
     (it registers for `ssh://` links).
   - Agents on a server, a GPU box or a work VM are invisible to its
     hooks, mirror and jobs.
   - The "several Macs" mode is a workaround for exactly this.
2. **CloudKit is the transport.** Latency is seconds, it depends on
   Apple ID and iCloud, CloudKit allows one kind of share per zone, and
   the jobs design admits iCloud is "the wrong coordination layer" for
   more than one executor.
3. **No monitoring:** no machine stats, no cross-repo PR list (the git
   panel is the active tab's repo only), no GitLab, no pipelines you
   track yourself.
4. **Claude-centric**, with some Codex. Its git features depend on
   `gh` being logged in.
5. **It isn't trying to be a product.** There's no website we could
   read, no ratings, and no community. Its risk to Onyx isn't share;
   it's that **its ideas are good and will spread**, by fork or by
   cmux copying them.

## What it does better than Onyx today

- **The phone loop is shipped and free.** You get a push with context,
  read the session as chat, and answer the permission prompt with a
  tap. Onyx has alert forwarding (ntfy, Pushover) and an iPhone and
  iPad app that aren't on the App Store yet.
- **Chat view and permission cards:** a far kinder way to supervise
  Claude than reading a terminal, especially on a phone.
- **Usage bars**, so you can see you're about to hit a limit.
- **Jobs and the overseer:** "dictate a request, a Mac does it". This
  is the agent-native workflow everyone is reaching for.
- **Session sharing** with a collaborator.
- **Claude projects as first-class objects**, opened in one click from
  `~/.claude.json`.
