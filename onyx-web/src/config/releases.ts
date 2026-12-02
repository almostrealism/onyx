/**
 * Every published release, newest first.
 *
 * The exhaustive notes live in docs/release-notes-<version>.md and on the
 * GitHub release. What's here is the readable version — enough for
 * someone deciding whether to update, with a link to the full thing.
 *
 * Adding a release means one entry here: the download URL and the site's
 * "latest" both derive from it, so they can't drift apart.
 */

import { REPO_URL } from './site';

export interface Release {
  version: string;
  /** ISO date, or null while it hasn't shipped yet. */
  date: string | null;
  /** One line on what this release is about. */
  summary: string;
  highlights: string[];
  /** Not yet tagged — shown as upcoming, with no download offered. */
  upcoming?: boolean;
}

export const RELEASES: Release[] = [
  {
    version: '0.23',
    date: null,
    upcoming: true,
    summary:
      'More PRs on screen at once: rows that keep to a line or three, and every detail a hover away.',
    highlights: [
      'Rest the pointer on any PR in the monitor or the compact window for its details: the whole title, merge state, unresolved threads, labels, and each workflow’s latest run.',
      'PR titles are one line, and workflows sit on the labels line, so most PRs take three lines.',
      'A host without tmux says so, and Onyx offers to install it there, with apt, dnf, pacman, Homebrew and others.',
      'The detailed overlay’s fleet charts are a three-by-two grid, with taller rows.',
      'In the ⌘J session list, a docker container is one line: click it for logs, ≡ for processes.',
    ],
  },
  {
    version: '0.22',
    date: '2026-11-22',
    summary:
      'PR labels in their colors: pick the ones that matter — the ones your agents leave — and see them at a glance.',
    highlights: [
      'Choose which GitHub and GitLab labels to see in Settings → Pull Requests; nothing is shown until you switch one on.',
      'The overlay shows each chosen label by name, in its color, under the PR’s title.',
      'Simple mode, the compact window and the desktop widget show each as a tiny colored dot after the branch.',
      'Your label choice follows you between Macs through shared state.',
    ],
  },
  {
    version: '0.21',
    date: '2026-11-07',
    summary:
      'Keeping sessions in view from elsewhere: a compact window that is just the side panel, and a desktop widget — plus Claudes that join the session they run in.',
    highlights: [
      'A compact window (⇧⌘D): the whole window becomes simple mode’s side panel, small enough to sit beside other work.',
      'Onyx Sessions, a desktop widget: your sessions, what each Claude is doing, and your open PRs’ CI where there’s room.',
      'A Claude running in one of your tmux sessions joins that session in the list, and leaves it when Claude quits.',
      'Links in the terminal open with a plain click.',
      'The menu bar lists pipelines by their PR’s title.',
      'GPU charts are half as tall, and the fleet layouts show six hosts.',
      'Onyx’s identifier is now ai.almostrealism.onyx; settings come across, but macOS asks for permissions once more.',
    ],
  },
  {
    version: '0.20',
    date: '2026-10-30',
    summary:
      'Today’s calendar in the monitor, editing files in place, hosts reached through other hosts, and settings that follow you between Macs.',
    highlights: [
      'The monitor’s agenda pane can show today’s calendar instead of Reminders, and Settings chooses which calendars it includes.',
      'Edit a file from the file browser and save it back to the host; the browser can also show folders as a tree, and ⌘V pastes files copied in Finder.',
      'Reach a host through another: pick a tunnel host, and the connection rides that host’s existing one.',
      'More settings follow you between Macs through the home host, and API tokens move into the Keychain.',
      'Up to three Timing projects at once, with agent hours from flowtree beside your own.',
      'Shift-Return makes a new line in Claude Code, and ⇧⇥ belongs to the terminal by default.',
      'Removing a host no longer clears every favorite.',
      'What’s New after an update, and one-line tips where new features live.',
    ],
  },
  {
    version: '0.19',
    date: '2026-10-15',
    summary:
      'Settings laid out like System Settings, reorderable Reminders lists, and an answer to why some machines’ Claude sessions never appeared.',
    highlights: [
      'Settings has a list of categories on the left and the chosen category on the right, instead of one long scrolling column.',
      'Reminders gets its own pane: the monitor’s lists in order, which you can drag to reorder.',
      'Claude sessions missing from some hosts: hooks are now installed reliably — without python3, and for every account that runs Claude — and each host says when they aren’t.',
      'New diagnostics: a list of every machine Onyx has heard hooks from, and OnyxMCP --status reports the last hook delivered and the last one that failed.',
      'Claude sessions say where they’re running, and sit in the monitor’s left column in both layouts, capped so a busy fleet can’t push everything else off the screen.',
      'The session chips along the bottom show a bell only while something is unread.',
      'With more than one window open, Claude sessions no longer split between them.',
    ],
  },
  {
    version: '0.18',
    date: '2026-09-30',
    summary:
      'Small repairs, mostly to things 0.17 introduced and people then used: this Mac can install the bridge from the UI, pasted text is readable, the embedded browser keeps its keystrokes, and Linux hosts have a bridge to download.',
    highlights: [
      'The Mac running Onyx gets its own Install row in the monitor’s CONNECTIONS panel. It was the one machine without a button.',
      'Each PR’s CI names the job it’s on: the running job that started most recently or, while it waits, the newest queued one.',
      'The simple monitor’s side panel: clickable sessions, and up to six open PRs on one line each, with the busy ones first.',
      'Pasted text is readable. It used to come out dark gray on nothing: zsh and bash highlight pastes with reverse video, which a transparent background couldn’t show.',
      'The embedded browser keeps keyboard focus in page text fields, its tabs stay in the session list, and a favorited tab keeps its favorite after you follow a link.',
      '⌘K commands are clickable, and Return runs the top match.',
      'Linux bridges for x86-64 and arm64 are attached to the GitHub release, byte-identical to the ones inside the app.',
    ],
  },
  {
    version: '0.17',
    date: '2026-09-22',
    summary:
      'The release where agents got a way to reach you: notify, HTML status pages, alerts on your phone and watch, and a menu bar that says which session is waiting.',
    highlights: [
      'Agents can interrupt you — notify, urgent by default, attached to the session it came from. Where an alert goes is your setting per Mac, not the agent’s.',
      'Alerts on your phone and watch via ntfy, Pushover, a webhook, or iMessage to yourself.',
      'A menu bar item: sessions with notes, their unread alerts, and every pipeline that matters — failures first.',
      'show_html — agents publish a real page you can click through.',
      'An outbox: an alert sent while Onyx is unreachable is kept and delivered later, carrying the time it was sent.',
      'Session notes, favorites, tracked pipelines and your PR-workflow choices shared across your Macs via a host you choose.',
      'Every open PR shows its own CI — the latest run of the workflows you picked, with the failed jobs named.',
      'One-click MCP install per host, and a bridge that explains itself when Onyx cannot be reached instead of saying “broken”.',
    ],
  },
  {
    version: '0.16',
    date: '2026-09-06',
    summary:
      'The first release shaped mostly by other people using it — several things here exist because someone asked a question whose real answer was "you can\'t, actually".',
    highlights: [
      'Drag a file onto the terminal to insert its path — uploaded to the remote machine first when the session is remote.',
      'New sessions get a ⌘-number automatically, so keyboard switching works before you have met the favorites system.',
      'Rename and end sessions from the session list.',
      'Two fleet layouts: every remote host as its own row sharing a time axis, or the whole fleet as one pair of charts showing the max across machines.',
      'Watch a whole GitHub owner or GitLab group instead of listing repositories one at a time, and filter drafts in or out.',
      'Page watches: tell me when a page gains or loses a specific line — for the things that are edited rather than announced.',
      'A guided tour on first launch, and under Help afterwards.',
      'Keyboard focus between the terminal and the side panel is fixed: the panel says where typing is going and which key sends it back, clicking the terminal reliably takes the keyboard, and it can no longer end up going nowhere at all.',
      'Fixes: the file browser no longer swallows spaces typed into the terminal, the session idle clock measures output rather than attention, and two hangs are gone — one on large search results, one on clicking inside selectable terminal text.',
    ],
  },
  {
    version: '0.15',
    date: '2026-08-22',
    summary:
      'Favorite folders became a treemap, AMD GPUs and Ryzen AI NPUs became visible, and the remote-execution layer stopped losing output on hostile shells.',
    highlights: [
      'Favorite folders are drawn as a treemap, so a folder inside a folder looks like one and same-named folders are told apart by what contains them.',
      'GPU stats for AMD hosts through amdgpu’s own counters, plus Ryzen AI NPU residency — no rocm-smi, no root, nothing to install.',
      'The git panel returned to the file browser: branch, staged files and working changes above the listing.',
      'R filters reminders to what is due today or tomorrow, keeping the by-list grouping.',
      'The monitor keeps working when one metric fails — only the failing column reports the error, in the host’s own words.',
      'A signed, notarised app bundle and DMG.',
    ],
  },
];

export const LATEST = RELEASES.find((r) => !r.upcoming)!;

/** The DMG attached to a given release on GitHub. */
export function downloadURL(version: string): string {
  return `${REPO_URL}/releases/download/${version}/Onyx-${version}.dmg`;
}

/** The full notes for a given release. */
export function notesURL(version: string): string {
  return `${REPO_URL}/releases/tag/${version}`;
}
