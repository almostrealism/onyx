# Strategy

Go-to-market thinking for Onyx, separate from the product docs. Onyx is
free and will be for a long time. This is about winning users from the
alternatives, not about pricing.

| Doc | What's in it |
| --- | --- |
| [playbook.md](playbook.md) | **Start here.** The position to take, the plan in three phases, how to get found, metrics, and open questions. |
| [comparison.md](comparison.md) | Onyx, cmux and Knife side by side, plus the rest of the field. |
| [onyx-position.md](onyx-position.md) | Our assets and liabilities, ranked. |
| [cmux.md](cmux.md) | The cmux dossier: product, pricing, traction, weaknesses. |
| [knife-terminal.md](knife-terminal.md) | The Knife Terminal (CW&T) dossier. |

## The short version (2026-12-04)

- **cmux** (Manaflow) is the category leader:
  - 29k GitHub stars in ten months, GPL, and free.
  - It makes its money on Cloud VMs ($15–200/mo) and puts its iOS app
    behind Pro.
  - It's superb at *local* multi-agent work: rings, unread queue, any
    agent, a socket API, a scriptable browser.
  - Its answer to "keep my agents running while I'm away" is renting
    its VMs.
- **Knife Terminal** (CW&T) is tiny in public (3 stars, a free iPhone
  app with no ratings) but rich in ideas:
  - a chat view with permission cards;
  - a free phone mirror over your own iCloud;
  - usage bars;
  - "jobs" that an agent routes and supervises.
  - Everything runs on one Mac.
- **Onyx** owns the ground neither claims: **agents on your own
  machines, persistent by default, with the PRs and CI they produce in
  one glance.** But it's invisible:
  - 2 stars, about 20 downloads per release;
  - no auto-update, Homebrew, license or Show HN;
  - Claude only;
  - the phone app isn't shipped.

**The plan:**
1. Plug the leaks: Sparkle, Homebrew, a license, a README.
2. Remove the step-downs: any agent through OSC and Codex hooks, ship
   the free phone app with Approve and Deny.
3. Lead where only we can: a fleet API for agents across hosts,
   dispatch, and the session-to-PR outcome loop.

Then launch on HN with the remote-machines pitch.

## Keeping these current

- The competitor numbers are snapshots. Re-check them before quoting:
  stars through the GitHub API, prices on cmux.com/pricing, and the
  App Store through `itunes.apple.com/lookup`.
- Add a dated note instead of silently rewriting, so we can see how
  the field moved.
- cwandt.com is behind a bot check. CW&T's own announcement of Knife
  is unverified.
