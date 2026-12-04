# How Onyx outcompetes cmux and Knife

*Draft, 2026-12-04. It builds on [cmux.md](cmux.md),
[knife-terminal.md](knife-terminal.md), [onyx-position.md](onyx-position.md)
and [comparison.md](comparison.md).*

## The thesis

**cmux wins the agents on your Mac. Knife wins the agents in your
pocket. Nobody has claimed the agents on your machines.**

cmux is a local terminal with workspaces. When you ask "what about when
I close my laptop?", its answer is to rent its Cloud VMs. Knife's
answer is to keep the one Mac awake and mirror it over iCloud. Both are
reasonable, and both leave out the same people:

- engineers whose agents already run on **their own** remote machines:
  a work dev box, a GPU server, a homelab, a cluster login node, a
  cloud VM they already pay for;
- people who **can't** put source on a third party's VM (cmux sells
  that as Enterprise "self-hosted");
- people running **many agents across several repos**, whose real
  question isn't "which pane is ringing" but "what's waiting on me,
  and what's done?"

Onyx already is that product. In the code, but not in anyone's mind:
2 stars, about 20 downloads per release.

**So the strategy is a position, not a feature race. Own "your agents,
on your machines, in one glance". Close the few gaps that make
switching to Onyx feel like a step down. Then get found.**

## Positioning

| | cmux | Knife | **Onyx** |
| --- | --- | --- | --- |
| The object | the workspace (panes) | the Claude project (chat) | **the fleet: hosts, sessions, PRs** |
| Where agents run | your Mac, or our cloud | your Mac | **your machines, wherever they are** |
| What you see | which pane rang | what this Claude said | **everything waiting on you, and everything shipped** |
| Philosophy | "a primitive, not a solution" | a studio's own cockpit | **opinionated mission control** |

The lines to test, as headline candidates:

- "Your agents run on your machines. Onyx keeps them in view."
- "Close the lid. Your agents keep going. Onyx picks up where they are."
- "No cloud VMs. No subscription. Your servers, your tmux, one window."

Against cmux specifically, the honest pitch is complementary, not
hostile:

> "cmux is the best way to run agents on your Mac. Onyx is for when
> they run somewhere else, and for seeing what they've all produced."

Many cmux users SSH into servers, and they're the people its HN thread
complains about lag for.

**We will not compete on:**
- GPU rendering speed;
- the number of pane layouts;
- being a primitive. We're deliberately opinionated.
- hosted compute. Bringing your own machines is the point and the
  price.

## The plan

### Phase 1: stop losing the users we already win (weeks, cheap)

These are table stakes. Both competitors have them, and every user we
lose to their absence is silent.

1. **Auto-update with Sparkle**, from a signed appcast on the site or
   GitHub. At about 20 downloads per release, the user base probably
   leaks with every version. This is the highest-value change in this
   document.
2. **A Homebrew cask** (`brew install --cask onyx-terminal`, through a
   tap first).
3. **A LICENSE.** It's a decision, not a chore. See the open questions.
4. **A real README:** the pitch, a GIF of the overlay, install, and the
   docs. The repo description still reads "A terminal for managing
   remote sessions with included notes and file browser", which
   describes Onyx as of last spring.

### Phase 2: close the gaps that make Onyx a step down (1–2 months)

Ranked by switching cost removed per unit of effort.

1. **Agent-agnostic attention.**
   - Parse **OSC 9/99/777** in the terminal and treat it like a hook
     alert. That's cheap, and every agent works the day it ships.
   - Then add **Codex** to the bridge's hook installer, since it has
     hooks, and Gemini CLI and OpenCode after that.
   - This removes cmux's broadest advantage. Wording to drop
     throughout: "Claude" where we mean "agent".
2. **Ship the phone.**
   - Put **Onyx Today and the iPad app on TestFlight, then the App
     Store, free.** It's built.
   - The minimum that beats both:
     - a push notification that says *why*, with the permission text
       or the last paragraph (Knife does this);
     - **Approve and Deny from the notification**, since Onyx already
       gates permissions;
     - the list of waiting agents across every host;
     - the PR wall.
   - cmux charges $50/mo for its phone app; "free, and it works with
     your servers" is a headline in itself.
3. **Show what we have.** A vertical session list with a ring or glow
   on the waiting session already half-exists in ⌘J and the side
   panel. Make it the default screenshot. The rings are cmux's whole
   brand, and ours should read the same at a glance.
4. **Usage bars.** Claude's 5-hour and weekly limits, in the side panel
   and the widget. It's small and it delights.

### Phase 3: lead (quarter)

Bets that move the category toward our position, not theirs.

1. **The fleet API: agents that drive your machines.**
   - Extend the bridge's MCP tools so an agent on any host can list
     sessions on every host, read a session's screen, send keys, and
     open a session in a repo.
   - With permission gating: Onyx asks, as it does for tools.
   - This is cmux's socket API and Knife's overseer, but across hosts.
     "One Claude supervising five on three machines" is a demo nobody
     else can give.
2. **Dispatch.**
   - From the phone or the overlay: "fix the flaky test in api", routed
     to the host and repo that has the checkout, started in a new tmux
     session.
   - Knife proved the shape (routing by Haiku over git remotes). We have
     what it lacks: hosts that stay up, and the PR and CI loop to watch
     the result.
3. **The outcome loop.**
   - Tie a session to the PR it produced. Hover a PR and see the
     session that made it; open the session from the PR.
   - When CI fails on an agent's PR, alert on that session.
   - This is the one place none of the competitors is even pointed.
4. **A chat view, later.** It's valuable on the phone and iPad first,
   where reading a terminal is worst. On the Mac, the terminal is the
   product.

### Get found (from Phase 1 onward, in parallel)

1. **One Show HN, when Phase 1 and the OSC work are in.** Hook: "A Mac
   app that keeps the coding agents on all your servers in view: tmux
   underneath, reconnects after you close the lid, PRs and CI in the
   same glance." Lead with the founder story, the user's own usage
   pattern (dozens of agents and PRs, several hosts). cmux's launch
   got 198 points on a narrower pitch.
2. **Pages that answer the searches cmux doesn't own:**
   - "run Claude Code on a remote server from a Mac";
   - "Claude Code over SSH keeps disconnecting";
   - "tmux for Claude Code";
   - "monitor GPU servers on Mac";
   - "GitLab merge requests and CI on the Mac desktop";
   - "Claude Code desktop widget".
3. **Honest comparison pages:** *Onyx vs cmux* and *Onyx vs Knife*,
   built from [comparison.md](comparison.md), and generous where they
   win. cmux's own pages don't mention us, so we get to define the
   comparison.
4. **The name.**
   - Always "Onyx Terminal" in public copy, titles and the brew cask.
     "Onyx" alone collides with an open-source AI search company and a
     trading terminal.
   - Consider a domain that carries it.
5. **A place for users:** GitHub Discussions first, since it's free
   and in the repo. A Discord only when there's someone to answer in it.

## Metrics

We can measure these today, or after Phase 1.

- **Downloads per release** (GitHub API): about 20 now. Phase 1 goal
  is ×3.
- **Active installs** once Sparkle is in: appcast fetches per day.
  It's the first real retention number we'll have.
- **Stars**, as a vanity metric that drives discovery on GitHub.
- **Hosts per user** and **agents per user**, as an opt-in, anonymous
  count, only if we ever add telemetry. The thesis predicts that our
  best users have several of each. Until then, ask in Discussions.

## Open questions for you

1. **License.** Pick one before the Show HN; a repo without one is
   "source-visible", and HN will ask.
   - MIT or Apache: maximum adoption.
   - GPL: cmux's choice; it protects against a closed fork.
   - Source-available: keeps monetization options open.
2. **Telemetry.** Do we want any at all? A Sparkle appcast count is
   anonymous and enough for now.
3. **Who it's for, first.** "Agents on remote machines" covers ML
   engineers (fleet GPU charts are a real hook there), backend
   engineers on dev boxes, and homelab people. The Show HN should
   speak to one of them. The data we have (the fleet view, GitLab,
   pipelines) leans toward ML and infra engineers.
4. **Monetization, someday.** We're far from it, but the position
   suggests the shape: never charge for the terminal or for using your
   own machines. Charge, if ever, for team features (shared PR walls,
   a session handed to a teammate) or for an iPhone/iPad Pro tier. Not
   for compute.
