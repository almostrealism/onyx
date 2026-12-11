# Arranging the open-PR list

A long PR list was handled by making rows shorter. That only goes so far,
so the list can now be sorted by label, filtered, and grouped.

## Sort by labels (Settings → Pull requests)

Under LABELS ON OPEN PRs: switch on **Sort open PRs by label**, then add
labels most important first. You can reorder them with ↑/↓ and take them
out with ✕.

- A PR sorts by the **highest** of its labels in the order. A PR with none
  of them comes after every PR that has one.
- Within one rank, the forge's order (most recently updated) is kept, so
  the list doesn't reshuffle on every poll.
- The switch and the order are shared settings (`prSortByLabels`,
  `prLabelOrder`), so the iPhone's Today page sorts the same way.
  Switching sorting off keeps the order.

### Where the list follows CI activity

Simple mode's column, the Today page, the widget and the bottom strip
order PRs by what their CI is doing (`PRListArrangement.byActivity`).
There, labels only settle what is finished:

1. **Running or queued**, the newest job first. Labels only break an
   exact tie of start times.
2. **Failed**: all equal, ordered by label.
3. **Passed** (or nothing to show): all equal, ordered by label.

Without a label order the failed and passed tiers keep the forge's order,
as they always did. They were never ordered by when their last job ran.

### The overlay

The detailed overlay's OPEN PRs never followed CI activity. It lists PRs
in the forge's order, and with label sorting on, by label first.

## Filter chips (the overlay)

A row of chips under OPEN PRs:

- **Orgs** (folder icon): the first segment of the repo path. That's the
  GitHub org or user, or the GitLab top-level group. Shown only when the
  PRs span more than one.
- **Labels**: the labels on open PRs that you've said matter, meaning
  those switched on to show or placed in the sort order. If you've done
  neither, every label present is offered.

Click a chip to narrow the list. Several chips of one kind keep a PR that
has **any** of them; an org chip and a label chip together keep only PRs
with both. The count shows "5 of 12" while a filter is on, and **clear**
switches everything off. A chosen chip stays offered even when no PR
carries it any more, so it can always be switched off.

The chips are this Mac's (`prFilterLabels`, `prFilterOrgs`), remembered
across launches, and don't sync.

## Grouping (the overlay)

The small menu beside the count (`group`, `by ready`, `by CI`):

- **Ready to merge**: READY TO MERGE (the forge says it can merge now),
  then NOT READY.
- **Pipeline status**: RUNNING (running or queued), FAILED, PASSED, NO CI
  (no runs shown, or only skipped ones).

Empty groups aren't drawn. With a grouping on, labels sort **within**
each group, never across groups. The RUNNING group is ordered by its jobs'
start times, with labels breaking ties, as everywhere else that follows
CI activity.

Grouping is per Mac (`prGrouping`).

## Code

- `PRListModels.swift` (Models): `PRGrouping`, `PRListFilter`,
  `PullRequest.org`, `PRGroup`.
- `PRListArrangement.swift` (Services): label rank, `byActivity` (the
  busy/failing/settled tiers, `Interest`), `groups`, and which chips to
  offer. `TodayState.ordered` and `TodayState.PRInterest` forward to it.
- `PullRequestsSection` / `PRFilterChips` (`MonitorPipelinesView.swift`)
  and `PRLabelOrderSettingsSection` (`SettingsSections.swift`).
- Tests: `PRListArrangementTests`.
