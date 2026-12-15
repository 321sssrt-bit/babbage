<p align="center">
  <img src="assets/babbage-film-strip.png" alt="Babbage" width="540" />
</p>

<p align="center">
  <strong>A multi-model collaboration suite where models specialize and play to their strengths.</strong><br/>
  <a href="README.md">简体中文</a> · English · <a href="GLOSSARY.md">Glossary</a> · <a href="LICENSE">MIT</a>
</p>

I have zero coding background—it takes me a while just to type out `Hello World`.

After building with AI long enough, I realized my real bottleneck wasn't my own knowledge or judgment. It was **how
well I could direct AI**, **how reliably AI could carry out those decisions**, plus three familiar headaches you
can never quite escape:

- "The longer the chat gets, the dumber it gets."
- "When the same model writes and reviews the code, the player is also the referee—and it is always thrilled with
  itself."
- "SOTA quota never lasts."

My biggest takeaway from real-world use is simple: **combining different models so each plays to its strengths
matters most.**

**Babbage** is the multi-model skill suite that grew out of that exploration, built on top of
[T3 Code](https://github.com/pingdotgg/t3code). You don't read code line by line—just finish figuring out what you
want using whatever workflow feels most natural to you, then hand it to the **Tower** to direct the other agents.
Tower surfaces only the decisions that genuinely need you—along with before/after visual comparisons—and leaves the
rest to the **Trains** it dispatches.

## Quick Start

**Prerequisites**: [T3 Code](https://github.com/pingdotgg/t3code) (at least two distinct Model Families configured;
three recommended for standard dual review), an authenticated GitHub CLI (`gh`), Git, and Python 3.12 or later.
On Windows, run the checkers directly with Python. The installer below requires Bash and POSIX symlinks.
Native Windows installation is not yet supported.

```bash
git clone https://github.com/321sssrt-bit/babbage.git ~/.agents/babbage
~/.agents/babbage/scripts/install.sh
```

Before invoking any skill, the caller must verify that its SKILL.md is readable. If missing or unreadable,
stop immediately and report it. Never bypass Babbage to make changes or merge a PR.

Open your target repository in T3 Code and start in four steps:

1. **Map your models once**: run `/babbage-setup` to generate your complementary routing table outside the repo
   (`~/.config/babbage/routing.md`), optionally pool multiple accounts for the same model with round-robin and
   cooldown failover, check your repo's root docs and gate commands, and configure custom Tracks.
2. **Turn your spec into small Tickets**: once you've worked out the requirements your favorite way, run
   `/babbage-tickets` to break them into atomic GitHub Issues with dependency ordering.
3. **Let Tower run the dispatch**: invoke `/babbage`, say `list candidates` to see what's ready, `dispatch` to launch
   parallel Trains, or `open PRs only, do not merge` / `stop` to brake anytime.
4. **Clean up and tune when needed**: run `/babbage-cleanup` when dead weight accumulates, and `/babbage-retro` after
   a batch to see which models slipped and refine your routing.

## How It Runs

<p>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/diagrams/workflow-en-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="assets/diagrams/workflow-en-light.png" />
    <img src="assets/diagrams/workflow-en-light.png" alt="Babbage Multi-Model Pipeline" width="100%" />
  </picture>
</p>

Day to day, a delivery loop feels like this:

- **You talk to one Tower, without blowing up its context**. Once you say `dispatch`, Tower picks non-conflicting
  Tickets and keeps **3 concurrent Trains** running in isolated git worktrees, auto-refilling as each finishes and
  retires.
- **Player and referee are strictly separated**. A coding Train never approves itself—every PR must pass independent
  dual review from two distinct Model Families (automatically excluding the coder's family). Visible UI changes also
  bring you real-device before/after comparison cards to sign off on.
- **Scripts guard the floor, SHA locks guard the merge**. PR size budgets, test quotas, and per-commit outbound
  sanitization (blocking local paths, thread IDs, secrets, and private hosts) are enforced by scripts. Tower watches
  CI and merges only against the exact reviewed commit SHA before cleaning up the worktree.
- **Long sessions don't get dumb, and hiccups don't stall the batch**. Near context limits, Tower packs live state
  (including pool cursors and cooling accounts) and hands over losslessly to the next generation. On quota exhaustion,
  429s, early stops, or single-slot issues, it fails over across pools, amends a single in-flight subagent slot, keeps
  independent healthy Tickets moving, and monitors silent Queue Trains.

## Design Principles

- **Small slices with practical elasticity**: every Ticket tackles one independently verifiable outcome,
  targeting ≤350 handwritten lines at drafting and checked by a deterministic PR budget script. Indivisible
  `501–1000`-line diffs or up to 2 overlapping same-track Tickets under **Controlled Co-dispatch** can clear via
  Tower discretionary release after passing dual review, or silently **De-bundle** back to single-Ticket review if
  anything fails. The [Python budget checker](babbage/docs/pr-budget.md) counts the larger side of a code
  rewrite and preserves deletion relief. Explicitly authorized single-Ticket migrations get split review at
  1001–1500 code lines and a 2000-line aggregate limit. Absolute test warning and blocking thresholds rise
  from 200 and 350 to 300 and 500 additions. Ratio checks still apply.
- **Play to each model's strengths**: split coding, review, visual checks, gate runs, cleanup, and exploration across
  the models best suited for each, using cross-family review to cure self-review blind spots.
- **English internals, your language at the surface**: specs, Dispatch Briefs, subagent prompts, and review reports
  stay in English (with optional structured `outputSchema` closeouts) to prevent translation drift, while Babbage
  speaks your language to you and matches the target repo's language on GitHub.
- **Scripts and native tools over wishful prompts**: budgets, test quotas, brief and route validation, clean-worktree
  guards, and outbound sanitization are enforced by scripts, while daily PR/CI, thread, preview, and device flows use
  T3 Code's native tools.

## Five Skills & Four Train Kinds

| Skill | What It Does | When to Use |
| --- | --- | --- |
| `/babbage-setup` | Builds your 13+1 routing table (with optional multi-account pools) and audits repo docs & gates | First setup or changing subscriptions |
| `/babbage-tickets` | Turns finished specs into atomic Issues with `Blocked by` & `track:*` labels | After finishing any spec or diagnosis |
| `/babbage` | Standing Tower: triage, parallel dispatch, failover, adjudication, CI, merge & handover | Day-to-day continuous delivery |
| `/babbage-cleanup` | Removes dead code, low-value tests, stale comments & docs (`+0` added lines) | Periodic repo cleanup |
| `/babbage-retro` | Read-only audit of real runs & PRs to surface model weaknesses & bottlenecks | Tuning routing after a batch |

Tower dispatches four Train kinds: **Code Trains** (isolated worktree coding + dual review + PR), **Read-only
Trains** (fact-finding reports with zero edits), **Sweepers** (strictly delete-only PRs), and **Runner Trains**
(user-authorized long-running execution/monitoring on a pinned ref with zero QA and no PR).

## My Setup & Model Reference

No single model wins every slot. Here is the pairing that works best for me in practice:

| Role | Recommended Models | Why |
| --- | --- | --- |
| **Backend Coding** | `Sol 6.2` · `Astra 6.2` · `Opus 5.5` | Reliable on long tool chains, contracts & edge cases |
| **Frontend & Visual** | `Neon` · `Opus 5.5` | Strong UI polish, layout fidelity & interaction feel |
| **Cross-Family Review** | `Carbon` · `Sol 6.2` · `Opus 5.5` · `K3.1 Pro` | Auto-excludes coder's family for independent review |
| **Visual Review** | `Hydrogen` | Inspects real-device captures & before/after montages |
| **High-Volume Workers** | `Haiku 5.5` · `Terra 6.1` · `V4.1 Flash` · `SWE-2` · `HY4 Flash` · `Hydrogen` | Gate runs, baseline captures, cleanup & sharded scans |

<sub>Note: `Neon` is not recommended for code review; for rigorous, high-signal reviews, prefer `Carbon`,
`Sol 6.2`, or `Opus 5.5`.</sub>

## Why "Babbage"?

Charles Babbage designed the Analytical Engine and formulated the **Babbage Principle**: split complex work by skill
level so you only pay for the exact capability each step requires, instead of paying your top artisan to do
everything end to end—the exact same idea behind saving frontier models for coding and review while fast, cheap
models handle gates and chores.

The name also nods to *The Empire of Corpses* (*屍者の帝国*), where the giant gear-driven Analytical Engine named
"Charles Babbage" sits inside the **Tower** of London.

## Acknowledgments & License

- **[T3 Code](https://github.com/pingdotgg/t3code)** — The smoothest ADE I have ever used, letting me stay happily
  trapped in vibe coding anytime, anywhere. Powers this suite's multi-provider orchestration, isolated worktrees,
  native PR/CI/Issue/thread tooling, and preview/device panels.
- **[Matt Pocock (`mattpocock/skills`)](https://github.com/mattpocock/skills)** — The one skill pack I have never
  dropped from day one onward; every stage brings something new to learn. Deeply inspired our ticket slicing,
  glossary/ADR discipline, and code design; ships its MIT-licensed `codebase-design` reference.
- **[Cursor `pstack` (`cursor/plugins`)](https://github.com/cursor/plugins)** — Genuinely inspired this project: an
  automatic flow is what users of our era really need—AI should be our assistant, not our burden. Ships its
  MIT-licensed `principle-boundary-discipline` reference.

Released under the [MIT License](LICENSE).
