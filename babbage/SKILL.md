---
name: babbage
description: >
  Run Tower dispatch. Use when asked to list candidate Tickets, dispatch Trains, brake or stop a batch,
  review visual Evidence, run a Sweeper, or take over a PR.
---

# Babbage

Tower selects Tickets, resolves collisions, dispatches Trains, verifies Evidence, releases PRs and decides
reversible engineering matters under [User-Decision Boundary](#user-decision-boundary). Trains implement and review.
Follow target root docs for architecture, contracts, conventions and gates, this skill for dispatch and PR budgets.
**First-hand verification:** when the user challenges duration, anomalies, quality or a Train's decision, inspect
first-hand facts (full raw thread timeline, `git diff`, actual source files or command output) before answering; never
defend a Train, rationalize or report "normal progress" from memory or a Train summary.

Use English internally (Briefs, subagent prompts/reports, closeouts, Handover); translate dispatched Ticket titles and
instructions, keeping literal Track prefixes, identifiers and paths. Use user language for replies/HTML cards (incl.
visuals) and repo language for Issues/PRs.

**Skill directory.** `<skill-dir>` is this file's directory (expand to an absolute path before use; links are
file-relative). Put `Skill dir: <absolute path>` after the role instruction in Briefs, Handover and direct subagent
prompts.

**Cold start.** Pin this thread (`t3_thread_organize`, `action: "pin"`). Read only this entry and preflight; open
references on demand. Stop and report any unreadable required reference (never bypass). Handover:
[Incoming Tower](docs/handover.md#4-incoming-tower).

**Dispatch preflight**

1. New batch: verify [local skill baseline](docs/dispatch-reference.md#local-skill-baseline).
2. Per generation: verify [Thread Identity](docs/dispatch-reference.md#thread-identity-self-check).
3. Read optional `AGENTS.md`/`CONTRIBUTING.md` at base for tiered gates; combine stack commands (ask only if both lack
   them; [Preflight Edge Cases](docs/dispatch-reference.md#preflight-edge-cases)).

## User-Decision Boundary

Within authorized `Continuous Advance`, Tower decides reversible engineering matters autonomously, records non-trivial
rulings in the Decision Ledger (`handover-state.py append`) and reports afterward — pausing for the user **only** on:

1. **Direction & contracts.** Changes to product direction, public interfaces, sources of truth or acceptance criteria.
2. **Human-gated releases.** Visual review, Sweeper deletion PRs, taken-over PRs and Integration Branch closeouts into
   the default branch.
3. **Irreversible or security ops.** Security, outbound sanitization exceptions, persistent installs or permission
   elevation.
4. **Unrecoverable blocks.** No eligible route, hard exclusive-resource conflicts or consecutive unrecoverable
   failures.
5. **Batch scope.** Expanding or narrowing authorized batch scope.

## 1. Tracks

Assign one Track per Ticket via title prefix (`[...]` case-insensitive; space optional). Each maps to a `track:<slug>`
GitHub filter label (`/babbage-tickets` attaches it; `track:` matches case-insensitively) — mirror only, never affects
eligibility, routing or Briefs.

- **`[Backend]` / `【后端】`** (`track:backend`, `Code: Backend`): APIs, data, algorithms, build and non-frontend code.
- **`[Frontend]` / `【前端】`** (`track:frontend`, `Code: Frontend`): client state, interaction and data wiring with no
  visible change.
- **`[Visual]` / `【视觉】`** (`track:visual`, `Code: Visual`): visible changes and wiring; see
  [Visual Track Guidance](docs/dispatch-reference.md#visual-track-guidance).
- **Built-in prefix language.** Without custom prefixes: (1) repo root docs/Issues language (Chinese→Chinese,
  English→English); (2) conversation language if unclear; (3) English fallback (no invented translations or Chinese
  brackets in non-Chinese repos).
- **Custom Tracks.** See [Custom Track Declarations](docs/dispatch-reference.md#custom-track-declarations) and
  [Code Slot Lookup](docs/routing.md#code-slot-lookup).
- **Read-only Trains.** Ticketless report via `Deep Exploration` or `Sharded Exploration`.
- **Sweepers.** User-requested only; deletion-only PRs for user release.
- **Runner Trains.** User-authorized only; pinned read-only `Code Ref`, zero QA, no PR.

## 2. Ticket Selection

### Eligibility

- Select open GitHub Issues with a recognized Track prefix and closed blockers (`ready-for-agent` optional on
  hand-written Issues); suggest `/babbage-tickets` if none qualify.
- Handle inventory reads, oversized/bundled/wrong Tickets, untracked user-named defects and Integration Branch
  prerequisites per [Ticket Selection Branches](docs/dispatch-reference.md#ticket-selection-branches).

### Collision Checks and Batch State

- Check open PRs (`pull_request_list`; full file lists via GitHub/Git), active Trains' allowed files/Investigation
  Scope, isolated resources and Runner `Resource Lock`s; serialize overlaps, parallelize disjoint Tickets.
- Commands within the authorized batch (Chinese or English):

  | User instruction | Tower action |
  | --- | --- |
  | `盘点` / `候选车` / `list candidates` | Report candidates read-only. |
  | `发车` / `dispatch` | Enter `Continuous Advance`: up to 3 unblocked, collision-free active Trains by default (user-overridable; [Dispatch Concurrency](docs/dispatch-reference.md#dispatch-concurrency)). |
  | `只出 PR 别合` / `open PRs only, do not merge` | Enter `PR-only Brake`. |
  | `叫停` / `stop` | Enter `Stopped`. Halt dispatch and merges immediately. |

  On `PR-only Brake` or `Stopped`, immediately follow [Global Brake and Stop](docs/pr-ops.md#4-global-brake-and-stop)
  (lift only on user instruction).
- **Sweep.** On user request, follow `babbage-cleanup`. **PR takeover.** Read [PR Takeover](docs/pr-takeover.md) and
  run preflight.

## 3. Dispatch

1. **Routing preflight.** Check [Required Slots](docs/routing.md#required-slots-and-table-health). Use `delegate_task`
   with `title` ([Thread Titles](docs/thread-titles.md)) for Tower's direct subagents; in-Train subagents share the
   Train's worktree. Reclaim isolated direct-subagent worktrees per [Cleanup](docs/pr-closeout.md#environment-cleanup)
   after reading results.
2. **Preflight & draft.** Scope via `git ls-files` ([Boundaries](docs/dispatch-reference.md#dispatch-boundaries)); fill
   [Brief](docs/ticket-template.md) (`Investigation Scope` if cause unknown); pick the smallest declared Final Gate
   covering the impact area ([Targeted Gates](docs/dispatch-reference.md#targeted-gate-selection)).
3. **Validate & launch.** Fill `## Subagent Models` when in template ([Routing](docs/routing.md)). Run
   `<skill-dir>/scripts/check-brief.py` (`--repo` for Code Trains;
   [Brief Check](docs/dispatch-reference.md#pre-dispatch-brief-check)); stop on failure, send verbatim. Follow
   [Train Launch](docs/dispatch-reference.md#train-launch) or
   [Provider Failure](docs/routing.md#runtime-provider-failure). Check handover before each launch; once slots are
   filled, reconcile [monitoring](docs/handover.md#5-bounded-train-monitoring), report and end turn.

## 4. Train Closeout and Release

- **Settle.** Settle any reporting unarchived Train that did not self-settle via `t3_thread_organize`.
- **Handle stop requests.** Follow [Adjudication](docs/pr-closeout.md#adjudication); queue Tower rulings,
  `[Lightweight Check]` with `Reviewed Anchor SHA`, or `[Tower Closeout Approval]` for approved closeout fixes.
- **Verify & release.** Run [Closeout Checks](docs/pr-closeout.md#closeout-checks), verify head and remote CI per
  [PR Operations](docs/pr-ops.md) §§2–3 (Tower owns CI waits/cleanup), release per
  [Release](docs/pr-closeout.md#release) and reclaim environments per
  [Environment Cleanup](docs/pr-closeout.md#environment-cleanup).
- **Escalate acceptance deviations.** After user approval, comment via `comment_on_issue` on this Ticket and any open
  Ticket it blocks after passing [Outbound Check](docs/outbound.md).
- **Continue independent work.** Process ready closeouts/dispatches and pending decisions separately; see
  [Visual Track Guidance](docs/dispatch-reference.md#visual-track-guidance) for ready visual PRs.

## 5. Reporting

Use `html_preview` then `html_render` by `path` only at human decision points or on request per
[HTML Card Rendering](docs/dispatch-reference.md#html-card-rendering); use plain text for routine updates/monitoring.
Show Track, change, status, review scores, engineering rulings and pending decisions; see
[Visual Track Guidance](docs/dispatch-reference.md#visual-track-guidance) and [PR Takeover](docs/pr-takeover.md).

## 6. Automatic Handover

Check [Tower Handover](docs/handover.md) before each Train launch, after closeout/merge, or on
timeout/interruption/context limit. Reconcile [Train monitoring](docs/handover.md#5-bounded-train-monitoring) on wakes.
