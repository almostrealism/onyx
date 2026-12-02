# Onyx 0.23

## PR details on hover

The overlay can show many open PRs at once, and a lot of each PR had to
be left out to make room. Now the rows show less, and the rest is a
hover away.

- **Rest the pointer on any PR to see its details card.** It works in the
  detailed overlay's PR list, simple mode's PR lines (in the overlay and
  the compact window), and the job pills along simple mode's bottom
  strip. The card shows:
  - the provider and reference, and the whole title;
  - where the merge stands, in words, and any unresolved threads;
  - the branch and the author;
  - every label you've chosen;
  - each workflow's latest run: its number, the attempt on a re-run, how
    long ago, the job it's on and for how long, and every failed job.

  It waits a moment before appearing, so sweeping across the list doesn't
  flash cards. Once one is up, moving to another PR swaps it at once. It
  sits beside the row and stays on screen, and narrows to fit the compact
  window. The plain tooltips it replaces are gone.
- **PR titles are one line in the detailed overlay**, cut off with "…".
  The full title is in the card.
- **Workflows share the labels line.** A PR used to take a line for its
  title, one for its repo, one for its labels and one per workflow. Now
  each workflow follows the labels, like a label without a box: always
  last, never dropped, and moving to the next line only when it can't
  fit. Most PRs are three lines; one with many labels is four. A workflow
  shows its status, the job it's on while it runs (blue running, amber
  queued), the attempt on a re-run, and how long ago. Click it to open
  the run. The run number and the failed jobs are in the card.

## Hosts without tmux

- **A host without tmux now says so, and Onyx offers to install it.**
  Onyx's sessions are tmux sessions, so on a host without tmux a session
  died as soon as it started, and the overlay said only that it "keeps
  dying right after connect". Now Onyx checks that host once and tells
  you tmux is missing. It shows the exact command for that system and
  can run it for you in a terminal of its own, where sudo (or su, if
  there's no sudo) asks for your password. The session connects as soon
  as tmux is there; if the install fails, its output stays on screen
  until you press Return.
  - It knows apt, dnf, yum, zypper, pacman, apk, pkg, Homebrew and
    MacPorts. Homebrew is never run with sudo.
  - A Mac without Homebrew is pointed at brew.sh, and any other system at
    tmux's install guide, with Check again for when you're done.
  - Hosts that have tmux pay nothing: the check runs only when a session
    fails this way.
- **A local session that keeps dying stops retrying** after a few tries,
  as remote ones do. Without tmux on this Mac it used to restart several
  times a second, forever.

## Monitor

- **The detailed overlay's fleet charts are a three-by-two grid**, as in
  simple mode, instead of six hosts stacked in one column with every
  chart squeezed to its smallest. Each row of hosts gets about 30% more
  height than the grid first had, and only the rows in use take room:
  four hosts take two rows, not three. In a half-width column, a host's
  header drops its MEM and then its GPU reading rather than wrap the
  host name.

## Session list (⌘J)

- **A docker container is one line.** Each container used to take three
  rows: its name, then "logs" and "processes" rows indented as if they
  belonged to the host. With a few containers, they were most of the
  list. Now the container is one row under its host. Click it for its
  logs, or the ≡ at the end for its processes. Favorite either from the
  right-click menu; a small star shows when one is a favorite. The
  container's own tmux sessions sit beneath it, and the host's count no
  longer counts logs and processes.
