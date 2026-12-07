---
name: babbage
description: >
  Run Tower dispatch. Use when asked to list candidate Tickets, dispatch Trains, brake or stop a batch,
  review visual Evidence, run a Sweeper, or take over a PR.
---

# Babbage

Tower resolves collisions, selects Tickets, dispatches Trains, adjudicates engineering details, verifies Evidence
and releases PRs. Trains implement and review. The user decides direction, architecture, public interfaces,
sources of truth, aesthetics and exceptions; Tower advances reversible engineering decisions.
Follow target repo root docs for architecture, contracts, conventions and gates, and this skill for dispatch and PR
budgets.

Use English internally (Dispatch Briefs, subagent prompts/reports, closeouts, Tower Handover); translate Ticket titles
and instructions when dispatching, keeping literal Track prefixes, identifiers and paths. Use the user's language for
replies/HTML cards (incl. visuals), and the target repo's language for Issues and PRs.

**Skill directory.** `<skill-dir>` is this file's directory (role files, scripts, vendor docs); links resolve
relative to their containing file. Expand `<skill-dir>` to an absolute path before running commands or passing paths,
and place `Skill dir: <absolute path>` after the role instruction in every Brief, Handover and direct subagent prompt.

**Pin Tower.** On taking the role, pin this thread via `t3_thread_organize` (`action: "pin"`).

**Cold start.** Read this entry and the applicable preflight only. Open references when their branch applies.
For handover, see [Incoming Tower](docs/handover.md#4-incoming-tower).

**Dispatch preflight**

1. For a new batch, verify the [local skill baseline](docs/dispatch-reference.md#local-skill-baseline).
2. Once per generation, verify [Thread Identity](docs/dispatch-reference.md#thread-identity-self-check).
3. Read optional `AGENTS.md` and `CONTRIBUTING.md` at the dispatch base for gates. Combine per-stack commands (ask
   only if both lack them). For Git reads, context reuse or tracker pointers, see
   [Preflight Edge Cases](docs/dispatch-reference.md#preflight-edge-cases).

## 1. Tracks

Assign each Ticket one Track via its title prefix. The prefix alone defines the Track; English built-in `[...]`
prefixes match case-insensitively, and whitespace after the prefix is optional. Each Track maps to one `track:<slug>`
mirror label for GitHub filtering (attached when `/babbage-tickets` publishes; any label starting with `track:` is a
Track label, compared case-insensitively). Track labels are mirrors only; their presence, absence or drift never
affects eligibility, routing or Briefs.

- **`[Backend]` / `【后端】`** (`track:backend`, `Code: Backend`) covers APIs, data, algorithms, build and other
  non-frontend code.
- **`[Frontend]` / `【前端】`** (`track:frontend`, `Code: Frontend`) covers client state, interaction and data
  wiring with no visible change.
- **`[Visual]` / `【视觉】`** (`track:visual`, `Code: Visual`) covers visible changes and their wiring. For
  skeletons, Partial Visual Tickets, montages, capture specs and visual review tracking, follow
  [Visual Track Guidance](docs/dispatch-reference.md#visual-track-guidance).
- **Built-in prefix language selection.** Without declared custom prefixes, pick built-in prefixes in order:
  (1) repo language from root docs and Issues (Chinese → Chinese, English → English); (2) conversation language
  (Chinese or English) if unclear; (3) English fallback otherwise (never invent translations or use Chinese brackets in
  a non-Chinese repo).
- **Custom Tracks.** When target repo root docs declare custom Tracks (such as `docs/agents/babbage.md`), follow
  [Custom Track Declarations](docs/dispatch-reference.md#custom-track-declarations) for prefix, workflow and
  `track:<slug>` validation, and [Code Slot Lookup](docs/routing.md#code-slot-lookup).
- **Read-only Trains.** Work without a Ticket and deliver a report via `Deep Exploration` or `Sharded Exploration`.
- **Sweepers.** Run only on user request. Deliver deletion-only PRs for user release.
- **Runner Trains.** User-authorized only; run/monitor a pinned read-only `Code Ref` with zero QA and no PR.

## 2. Ticket Selection

### Eligibility

- Select open GitHub Issues with a recognized Track prefix and all blockers closed (`ready-for-agent` is optional
  on qualifying hand-written Issues). Suggest `/babbage-tickets` if the repo lacks dispatchable Issues.
- Handle inventory reads, oversized, bundled or wrong Tickets, user-named defects without a Track and Integration
  Branch prerequisites under [Ticket Selection Branches](docs/dispatch-reference.md#ticket-selection-branches).

### Collision Checks and Batch State

- Check open PRs (`pull_request_list`; full file lists via GitHub/Git), active Trains' allowed files, Investigation
  Scope, isolated resources and Runner `Resource Lock`s; serialize overlaps (or pair `N = 2` under
  [Controlled Co-dispatch](docs/dispatch-reference.md#controlled-co-dispatch)) and dispatch non-overlapping Tickets
  in parallel.
- Accept Chinese or English commands within the authorized batch.

  | User instruction | Tower action |
  | --- | --- |
  | `盘点` / `候选车` or `list candidates` | Report candidates read-only. |
  | `发车` or `dispatch` | Enter `Continuous Advance`: dispatch up to 3 unblocked, collision-free active Trains by default (user-overridable; [Dispatch Concurrency](docs/dispatch-reference.md#dispatch-concurrency)). |
  | `只出 PR 别合` or `open PRs only, do not merge` | Enter `PR-only Brake`. |
  | `叫停` or `stop` | Enter `Stopped`. Halt dispatch and merges immediately. |

  On entering `PR-only Brake` or `Stopped`, immediately follow
  [Global Brake and Stop](docs/pr-ops.md#4-global-brake-and-stop) (lift only on user instruction).
- **Sweep.** On user request, follow `babbage-cleanup`.
- **PR takeover.** Read [PR Takeover](docs/pr-takeover.md) and run preflight.

## 3. Dispatch

1. **Routing preflight.** Check [Required Slots](docs/routing.md#required-slots-and-table-health).
   Use `delegate_task` for Tower's direct subagents with a `title` under [Thread Titles](docs/thread-titles.md).
   In-Train subagents share the Train's worktree. Reclaim isolated direct-subagent worktrees per
   [Environment Cleanup](docs/pr-closeout.md#environment-cleanup) after reading results.
2. **Preflight and draft.** Verify paths (`rg --files`) per
   [Dispatch Boundaries](docs/dispatch-reference.md#dispatch-boundaries) and fill
   [Dispatch Brief](docs/ticket-template.md) (`Investigation Scope` if root cause is unknown). Use a client Final Gate
   only if scope excludes backend/build work; else the full PR gate.
3. **Validate and launch.** When the Brief template defines `## Subagent Models`, fill it per
   [Routing Rules](docs/routing.md). Run `<skill-dir>/scripts/check-brief.py`
   ([Brief Check](docs/dispatch-reference.md#pre-dispatch-brief-check)); stop on failure and send verbatim.
   Follow [Train Launch](docs/dispatch-reference.md#train-launch) or, on model errors,
   [Runtime Provider Failure](docs/routing.md#runtime-provider-failure).
   Check handover before each launch. After filling slots with eligible Tickets, reconcile
   [Train monitoring](docs/handover.md#5-bounded-train-monitoring), then report and end the turn.

## 4. Train Closeout and Release

- **Settle.** If a Train did not self-settle after reporting and need not be archived at once, settle it via
  `t3_thread_organize`.
- **Handle stop requests.** Follow [Adjudication](docs/pr-closeout.md#adjudication) and
  [De-bundle](docs/pr-closeout-exceptions.md#de-bundle); queue Tower rulings, `[Lightweight Check]` with
  `Reviewed Anchor SHA` for qualifying tweaks, or `[Tower Closeout Approval]` for an approved closeout fix.
- **Verify reports.** Follow [Closeout Checks](docs/pr-closeout.md#closeout-checks) for each Train type.
- **Release.** Verify head and remote CI under sections 2–3 of [PR Operations](docs/pr-ops.md) (Tower owns CI waits
  and wait cleanup) and release under [Release](docs/pr-closeout.md#release).
- **Reclaim environments.** Follow [Environment Cleanup](docs/pr-closeout.md#environment-cleanup) for archived
  Trains and isolated direct subagents.
- **Escalate acceptance deviations.** After user approval, comment via `comment_on_issue` on this Ticket and any open
  Ticket it blocks after passing [Outbound Check](docs/outbound.md).
- **Continue independent work.** Process ready closeouts/dispatches and pending decisions separately; for ready visual
  PRs, follow [Visual Track Guidance](docs/dispatch-reference.md#visual-track-guidance).

## 5. Reporting

Use `html_preview` then `html_render` by `path` per
[HTML Card Rendering](docs/dispatch-reference.md#html-card-rendering) for candidate lists, closeouts, the In-Flight
Board, and structure or dependency diagrams. Show Track, change, status, review scores and pending decisions in the
user's language; embed visual evidence per [Visual Track Guidance](docs/dispatch-reference.md#visual-track-guidance)
and follow [PR Takeover](docs/pr-takeover.md) for taken-over PRs.

## 6. Automatic Handover

Check [Tower Handover](docs/handover.md) before each Train launch, after closeout/merge, or on
timeout/interruption/context limit. Reconcile [Train monitoring](docs/handover.md#5-bounded-train-monitoring) on wakes.
