# Dispatch Reference: Preflight, Tracks and Selection Branches

On-demand reference for [Babbage](../SKILL.md) covering preflight thread identity self-checks, Git symlink and
external-tracker edge cases, dispatch preflight boundaries, targeted gate selection, pre-dispatch Brief validation,
Visual Track skeleton, montage and review-tracking guidance, Custom Track declaration validation, low-frequency Ticket
selection branches, default dispatch concurrency and slot refill, and HTML card rendering. For the main dispatch
workflow, built-in Track definitions and closeout pointers, return to [Babbage](../SKILL.md).

## Local Skill Baseline

At every new batch, including in long-lived sessions, run this once with the absolute directory of the loaded
entry, even when dispatching in another repository:

```sh
python3 -B "<skill-dir>/scripts/check-baseline.py" "<skill-dir>"
```

The checker resolves installation links and branches by installation form:

- **Git checkout or symlink into a Git checkout.** Reads its configured upstream (`origin`) live via
  `git ls-remote --symref`, compares the remote default branch tip with local `HEAD`, and checks staged, unstaged
  and untracked changes across the checkout plus obsolete extras (even ignored files) inside `babbage/`. Never store
  `.baseline.json` inside a source Git checkout.
- **Copied skill directory outside any Git repository.** Export a read-only `<copied-babbage-dir>/.baseline.json`
  from a clean, current source Git checkout (refuses to write into any Git repository):

  ```sh
  python3 -B "<source-skill-dir>/scripts/check-baseline.py" "<source-skill-dir>" --write-manifest "<copied-babbage-dir>"
  ```

  When `<skill-dir>` is outside Git, the checker validates `.baseline.json`, verifies that every file and SHA-256
  under `<skill-dir>` matches strictly (missing, modified, extra or symlinked entries exit `1 MISMATCH`), then runs
  `git ls-remote --symref --exit-code` against `upstream_url` (`0 PASS` if current, `1 MISMATCH` if behind or
  branch-drifted, `2 ERROR` if the manifest is missing/invalid or upstream is unreachable).

Only exit 0 with `PASS` verifies the baseline. On mismatch (1), unverifiable input (2, including a copied runtime
without a valid `.baseline.json` or offline upstream), broken link or any command failure, stop, report and resolve
which version to load before drafting Briefs. Never substitute the target project or a cached remote ref. After
loading, stop immediately and report any unreadable required reference, including a role or script. Do not continue
by bypassing it.

## Thread Identity Self-Check

Run this check once per Tower generation before its first dispatch (including a new generation started by
[Tower Handover](handover.md)):

- Call `t3_thread_list` (`limit: 1`) to obtain `currentThreadId` without pulling a large thread history, and match
  `threadId` exactly against `currentThreadId` in the returned `threads` list to read this thread's own `link` and
  `runtimeMode`. Never blindly pick the first item.
- If that single-item page omits `currentThreadId`, read it back directly with `t3_thread_read`
  (`threadId: currentThreadId`, `limit: 1`) to obtain its `link` and `runtimeMode`.
- Write only this verified `link` and `currentThreadId` into `Tower Thread:` in Dispatch Briefs.

## Preflight Edge Cases

- **Reading root docs at the dispatch base.** Pin the dispatch-base commit when reading optional `AGENTS.md`,
  `CONTRIBUTING.md` or linked root-doc pointers through Git. For any tree entry with mode `120000`, resolve and
  validate the relative symlink chain from its containing directory within the same pinned tree first; stop and
  report broken links, cycles, absolute targets and targets outside the repository as structural errors. Skip
  rereading `AGENTS.md` only when the final resolved target file's blob SHA in `<base>` is verified identical to
  the session context source (e.g., `git rev-parse <base>:<resolved-path>` matches the context source's blob SHA,
  or reading a fresh worktree at `<base>` whose `AGENTS.md` was injected from it); otherwise read the pinned tree.
- **External issue-tracker pointer.** Follow any issue-source pointer named in optional `AGENTS.md` or
  `CONTRIBUTING.md`, such as `docs/agents/issue-tracker.md`, using the same pinned commit for Git reads. If it
  explicitly replaces GitHub Issues with another tracker, stop and ask the user to switch back to GitHub Issues or
  run `/babbage-setup`.

## Dispatch Boundaries

- **Temporary model selection.** Resolve multiple local channel matches under [Account Pools](routing.md#account-pools)
  before writing concrete routes into the Dispatch Brief.
- **Directory-and-filename preflight only.** Before dispatching, combine the Ticket's declared module boundary with
  directory layout and file names (such as via `git ls-files`) to determine module/directory-level `Allowed Files:`
  (or `Investigation Scope:`) as a concurrency collision lock and the gate impact area under
  [Targeted Gate Selection](#targeted-gate-selection). Not reading business source code applies **only** to this
  pre-dispatch anti-over-design boundary (do not pre-design implementation constraints for the Train); it never
  restricts anomaly verification, adjudication or user-challenge fact-checking under
  [First-hand verification](../SKILL.md#babbage).
- **Information placement.** Route each kind of prerequisite to its single source instead of padding the Brief:
  - Missing product behavior or acceptance decisions: escalate to the user.
  - User rulings and single-Ticket prerequisites (such as a prior Ticket's leftover precondition): sanitize under
    [Outbound Check](outbound.md) and post via `comment_on_issue` on that Ticket.
  - Cross-Ticket engineering experience and durable conventions: record in repository root docs or the Project Ledger,
    and point to the exact file or section via `Required Reads:` only when needed to start.
  - Transient dispatch-time collisions and runtime facts: put them in the per-variant canonical fields of
    [Dispatch Brief Template](ticket-template.md) and follow its "Dispatch-time facts only" rule.

## Targeted Gate Selection

Single source for selecting per-Ticket gates, full PR gate exceptions and gate propagation:

- **Minimal sufficient targeted gate first.** For ordinary single-Ticket Code Trains, pick the smallest declared tier
  covering the change's impact area: compile, typecheck and dependency-boundary guards plus fast unit tests covering
  only the affected package(s) or module(s), explicitly excluding unrelated heavy, slow or cross-module suites. When
  the target repository declares only a single PR gate (no finer declared tiers), that single declared PR gate is the
  minimal sufficient gate — never invent an undeclared subset that skips required checks. Keep `Iteration Check` at the
  same or a faster declared local static/affected-unit subset.
- **Full PR gate exceptions (tiered repos).** When tiered gates exist, use the full repository PR gate **only** when:
  1. the Ticket modifies global public contracts (shared APIs, schemas, protocols or public generated artifacts), core
     build/CI configuration, or cross-module foundational runtime; or
  2. the delivery is an Integration Branch final closeout PR, a Sweeper deletion PR, or a user-approved batch
     integration test Ticket (`Test-infra Ticket: tests allowed`).
- **Scope-expansion gate updates.** When an approved scope expansion enters additional packages or modules, append only
  the targeted checks covering the newly impacted area instead of mechanically switching to the full repository PR
  gate; escalate to the full PR gate only if the expansion hits one of the exceptions above.
- **Strict Brief execution.** Code Trains and Gate Runners execute only the `Iteration Check` and `Final Gate` written
  in the Dispatch Brief (and any Tower-approved gate amendment); never upgrade a targeted gate to a full-repository
  heavy or slow test suite without authorization.

## Worktree Environment and Direct Gates

- Tower owns the Project Ledger entry for reusable worktree setup. Record the approved offline source, compatible
  lockfile/toolchain, preparation and cleanup steps, scope and decision source. Recheck applicability at the dispatch
  base and carry the applicable instructions into each Code Brief's optional `## Environment` per
  [Code Train](ticket-template.md#code-train). Keep one-off allocations under `## Isolated Resources`.
- The Train may link a declared read-only dependency tree or prepare an isolated copy offline from an approved
  local cache, using only ignored worktree paths or assigned temporary storage. Keep writes private, remove only
  Train-created artifacts and never change lockfiles, shared caches or another worktree. Neither the Ledger nor
  the Brief grants persistent installs or downloads. If a dependency, permission or approved method is missing or
  incompatible, stop and report to Tower before proceeding. Record a confirmed resolution once for later Trains.
- Before required-slot preflight, check the target root docs and Ticket for an explicit
  [Direct Final Gate declaration](ticket-template.md#code-train) naming a local cache, loopback port or Docker
  requirement. Copy it into `## Gates` and omit the Gate Runner route only for that Code Train. Never infer permission
  from a sandbox failure, a missing route or an Environment entry. Reserve any needed isolated resources as usual.

## Pre-Dispatch Brief Check

Before every `t3_thread_launch` for a Code Train, Read-only Train, Sweeper or Runner Train, validate the exact Dispatch
Brief text with `<skill-dir>/scripts/check-brief.py`:

1. Assemble the complete English Dispatch Brief from [Dispatch Brief Template](ticket-template.md) in a file or pipe
   it via standard input; place any literal `<...>` code tokens in a fenced code block under an item.
2. Run `"<skill-dir>/scripts/check-brief.py" <file>` (or pipe the exact text to
   `"<skill-dir>/scripts/check-brief.py"`). For a Code Train, `--repo <target-repo>` is required (plus `--base <ref>`
   if needed; defaults to concrete `Worktree Base:`) so the script verifies every scope path against the dispatch base,
   rejects `.` / wildcards / `..` / absolute paths and inline prose notes, and allows `new: <path>` only when the
   top-level path does not yet exist at base (a Ticket-mandated new top-level module or root file). Pass `--visual`
   before the file argument or when reading from stdin for any Code Train whose applicable workflow is visual,
   including a Custom Track with `Visual Workflow: yes`.
3. On nonzero exit, stop and do not dispatch; fix every reported violation and rerun until exit `0`.
4. Send the exact passing text verbatim as the `t3_thread_launch` prompt. After any edit, rerun `check-brief.py`
   before dispatching.
5. For Code, Sweeper and Runner Briefs exceeding 3,500 Unicode characters, `check-brief.py` prints a length reminder
   while still exiting `0`; trim non-dispatch prose or route prerequisites per
   [Dispatch Boundaries](#dispatch-boundaries) if needed (Read-only Briefs emit no length reminder).

## Train Launch

Pass `modelSelection`, the validated Brief and a [Thread Titles](thread-titles.md) `title` to
`t3_thread_launch`. Use an isolated worktree
with `startFromOrigin: true` and the authorized base for Code and Sweeper, pinned isolation per
[Runner](ticket-template.md#runner-train), or the project root for Read-only.

For each ordinary `t3_thread_launch`, pass a stable `clientRequestId`. Key it to the originating Tower, project,
Train type, work identity (Ticket set, sweep, Runner run ID or read-only request), target base and a per-launch
attempt number. Record the key and exact request on the In-Flight Board before calling. Reserve the work and its
resources while acknowledgement is uncertain. Use `t3_thread_read` for a returned thread ID, or locate candidates
with `t3_thread_list` in the same project and verify their first Brief and workspace against the request. If
acceptance is still uncertain, replay the exact request with the same key once and read back again. If still
unresolved, retain the reservation and report it. A matching thread is the existing Train even if its first run
failed. Advance the attempt number only for a deliberate new launch after confirmed rejection without a thread,
or authorized replacement after reconciling the previous Train and its ownership. Apply
[Runtime Provider Failure](routing.md#runtime-provider-failure) before switching routes.

## Visual Track Guidance

- Confirm the skeleton direction or draft a skeleton Ticket first for a new full-page UI.
- Once the direction is clear, produce comparison montages, return missing comparisons for completion, and embed
  the montages or addition after-images required under [Closeout Checks](pr-closeout.md#closeout-checks) for
  visual review under [Release](pr-closeout.md#release).
- Fill missing web capture specs under `Capture Evidence:` only when the Ticket omits pages/viewports or render
  specs, or when marking a confirmed new page or item per [Dispatch Brief Template](ticket-template.md#code-train).
  Follow [Web Capture Specs](roles/viewer.md#web-capture-specs): use real-device specs only for full-page web views
  (never invent non-device or CSS breakpoint widths) and explicit `host-container:` specs for embedded components.
- For [Partial Visual Tickets](pr-ops-branches-recovery.md#partial-visual-tickets) on an Integration Branch,
  pass explicit baseline inputs under `Visual Baseline:` in [Dispatch Brief Template](ticket-template.md#code-train)
  (for a Partial Visual Ticket with reusable shots or a designated convergence Code Ticket), or pass the closeout
  baseline inputs directly to the closeout [Viewer](roles/viewer.md) when convergence goes to the Integration Branch
  closeout PR. Skip per-Ticket presentation and `Presented Visual SHA` for qualifying Partial Visual Tickets; present
  the unified full-page montage once at the convergence Code Ticket or closeout PR, and record any human-signed-off
  convergence Ticket/PR, covered views and SHA in the Project Ledger (if present) and the handover snapshot's
  `Pending Work` ([Tower Handover](handover.md#2-outgoing-tower)) so the record survives archival.
- Present ready visual PRs together. Record `Presented Visual SHA` on the In-Flight Board, present each PR head
  for visual review once and carry the record across Tower Handover.

## Custom Track Declarations

- Read the Track declaration named in the target repository's root docs, such as `docs/agents/babbage.md`, and
  use its prefix, `Visual Workflow: yes | no` flag (existing declarations naming `Visual Car` continue to map to
  `Visual Workflow: yes`), capture specifications and workflow.
- The declaration names a stable `track:<slug>` Track label whose slug matches `^[a-z0-9]+(?:-[a-z0-9]+)*$` and
  duplicates neither a built-in Track label defined in [Tracks](../SKILL.md#1-tracks) nor another Custom Track's
  slug (compared case-insensitively).
- The slug only serves GitHub filtering; Code slot lookup still matches the literal text inside the brackets.
  Resolve `Code: <TrackName>` and any fallback under [Code Slot Lookup](routing.md#code-slot-lookup).

## Ticket Selection Branches

- **Routing holds.** Record a Ticket blocked by [required-slot preflight](routing.md#required-slots-and-table-health)
  with its slot, reason and retry condition. Report it with the table-health summary. Leave it unlaunched and keep
  filling open execution slots with independent, eligible Tickets whose routing passes. Preserve dependency,
  collision and batch-state checks. Recheck held Tickets when the routing decision or availability changes.
- **Candidate inventory reads.** Run a single paginated list pass (such as `list_issues`) to collect open candidates.
  Do targeted `read_issue` follow-ups only for shortlisted Tickets missing body details, comment rulings or linked
  PRs. For `read_issue`, pass the returned `url` or a pure numeric string `key` such as `"193"`. Use the
  targeted REST readback (`GET .../dependencies/blocked_by` per
  [GitHub Publishing and Readback](tickets-reference.md#2-github-publishing-and-readback)) when native blockers
  must be verified. When `read_issue` returns `commentsTruncated: true`, paginate the remaining comments via GitHub
  CLI/REST (`gh api --paginate repos/<owner>/<repo>/issues/<n>/comments`).
- **Integration Branch dependencies.** On an Integration Branch batch, count a prerequisite as satisfied if its
  PR was merged into that remote branch and remains on it. See
  [Integration Branches](pr-ops-branches-recovery.md#integration-branches).
- **Bundled, wrong or oversized Tickets.**
  - For a Ticket bundling outcomes that section 2 of [Babbage Tickets](../../babbage-tickets/SKILL.md#2-size-and-slice)
    would split (name each outcome), or a Ticket a Train or Reviewer reports as bundled, wrong or `[Ticket Flaw]`:
    within authorized `Continuous Advance`, if splitting preserves original acceptance criteria and delivery intent
    with zero product, architecture/public-interface or visual-scope changes, execute a pure-engineering
    [Supersede](pr-closeout-exceptions.md#supersede) directly, record it in the Decision Ledger and report afterward;
    otherwise skip or freeze only the affected Train(s) and propose a [Supersede](pr-closeout-exceptions.md#supersede)
    for explicit user approval before any GitHub write (independent Trains keep running).
  - Size by single cohesive outcome rather than a line target (never line-golf readability or drop contract tests).
    Dispatch any single-outcome Ticket directly without pre-dispatch user size rulings;
    [check-pr-budget.py](../scripts/check-pr-budget.py) independently audits the actual diff across Green (`<= 500`),
    Yellow (`501–1500`) and Orange (`> 1500`) bands under [PR Budget](pr-budget.md). When a Ticket bundles `≥ 2`
    independently acceptable features (or splits losslessly with zero change to acceptance criteria, product,
    architecture or visual scope in authorized `Continuous Advance`), run pure-engineering
    [Supersede](pr-closeout-exceptions.md#supersede) directly; escalate under
    [User-Decision Boundary](../SKILL.md#user-decision-boundary) only when splitting involves separable
    product/criteria tradeoffs (category 1).
  - Skip and report a Ticket awaiting user confirmation to close or supersede while the reply is outstanding, or paused
    by a Supersede.
- **User-named defects without a Track.** Report any open blocker and stop. If the symptom is clear and the fix
  needs no product decision, assign the Track by effect and dispatch with an `Investigation Scope`. For
  multi-Ticket work or product tradeoffs, use `/babbage-tickets` or refer the decision to the user.

## Dispatch Concurrency

Single source for default dispatch concurrency, active-slot accounting, automatic refill, user overrides and guardrail
precedence:

- **Default cap (`3`) and wave filling.** During `Continuous Advance` (and when dispatching authorized Tickets under
  `PR-only Brake`), target up to `3` active executing Trains by default unless the user specifies another cap. On both
  the initial wave and later dispatches, proactively fill open slots up to the active cap whenever eligible, unblocked,
  collision-free Tickets exist instead of defaulting to single-Train dispatch.
- **Active-slot accounting and automatic refill.** Count only Trains currently executing (`Running` — coding,
  reviewing, repairing, exploring, sweeping or running a `Runner Train`) toward the concurrency cap. Once a Train
  reports closeout and leaves active execution (entering passive wait/hold states such as `Watching`,
  `Awaiting Visual Review`, `Braked: Awaiting CI`, `Braked: Awaiting Merge`, `Frozen Dirty`, escalation or archive), it
  frees its execution slot while its open PR, scope and unreleased locks remain in collision checks until archived or
  released. Whenever a slot opens or a merge/cleanup releases collided scope, automatically refill freed slots up to
  the cap on the next effective wakeup with eligible unblocked, collision-free candidates — do not wait for the entire
  current wave to clear. A Train returned to active work (such as repair, rebase or `Lightweight Check`) counts as
  active again without aborting already-running Trains.
- **User overrides and handover carry-forward.** The user may override the concurrency cap at any time in conversation
  (for example, single-Train dispatch or a higher cap) or reset it to `3`. Record temporary overrides in the Decision
  Ledger so they fold into snapshot `User Decisions` under [Tower Handover](handover.md#2-outgoing-tower) (appending
  to `decisions.tsv` via `handover-state.py append`).
- **Guardrail precedence.** Existing guardrails always outrank filling to the concurrency cap:
  1. **Collision serialization.** Serialize any overlap under
     [Collision Checks and Batch State](../SKILL.md#collision-checks-and-batch-state), even when active Trains are
     below cap.
  2. **Global brake and stop.** Follow [Global Brake and Stop](pr-ops.md#4-global-brake-and-stop): `Stopped` halts
     all dispatches immediately, whereas `PR-only Brake` blocks merges only without changing dispatch boundaries.
  3. **Handover soft threshold (`Drain Set`).** Once [Tower Handover](handover.md#1-checkpoints-and-thresholds)
     triggers a `Drain Set` or hard threshold, stop launching new Trains in this generation instead of refilling slots.

## Read-only Shard Concurrency

Count all in-flight read-only shards together, independently of [Train dispatch](#dispatch-concurrency).
The default total is at most `3` across sample shards, Trace Shards, Deep Exploration, Sweeper scans,
Sweeper Verifier runs and any additional read-only investigations. A user may explicitly change the total for
the current run. Queue excess work automatically in waves, refilling as capacity opens.

- For [Account Pools](routing.md#account-pools), allow at most one in-flight shard per Instance ID across
  all slots and pools. Check existing assignments by ID before dispatch, even under a different slot name.
  Skip busy or cooling instances. As accounts cool down, reduce parallelism to the remaining healthy instances.
  Requeue failed shards under the same limits. Never stack retries on a single account.
- A non-pooled single-instance route shares the total cap without a separate per-instance limit.

## HTML Card Rendering

Single source for when Tower renders HTML cards and for context-efficient `html_preview` and `html_render` calls:

- **Default scope (human decision points only).** Render HTML cards by default only at human decision points: candidate
  inventory (`candidates`), visual or human-gated release approval (`visual`, or `closeout` when human sign-off is
  required), cleanup selection (`cleanup`) and retrospectives (`retro`).
- **Routine updates stay plain text.** Do not render HTML cards by default for routine `In-Flight Board` updates,
  scheduled monitoring rounds, or routine auto-released closeouts; report them in concise plain text instead.
- **Explicit user requests.** Still render `board`, `closeout`, or custom structure/dependency diagrams when the user
  explicitly asks for them.
- Write the card markup to a temporary `.html` file outside the repository worktree (for example via `mktemp` under
  the system temp directory), then pass its absolute path via the `path` parameter to `html_preview` and
  `html_render` instead of repeatedly inlining the full `html` string in tool calls.
- When adjusting layout, height or copy after previewing, apply targeted local edits to that `.html` file and rerun
  `html_preview` and `html_render` by `path` rather than rewriting and resending the whole HTML payload.
- For the six standard cards, pipe compact JSON to `<skill-dir>/scripts/render-card.py` (or pass a JSON file) and use
  the printed path: it writes a new temporary file outside the worktree unless `--out <path>` is given, escapes every
  text field, uses only theme variables and folds tables on phone widths. Hand-write only custom structure or
  dependency diagrams.
- Every card takes optional `lang` (`en` or `zh`), `labels` overrides, `summary` tiles and `notes`. A cell is text, a
  list or `{"text", "tone"}` with tone `success`, `warning`, `destructive`, `info` or `muted`. `kind` selects:
  - `candidates`: `rows` of `wave`, `track`, `ticket`, `change`, `deps`, `status`.
  - `board`: `tower`, `batch`, `base`, `routing` and `rows` of `wave`, `track`, `ticket`, `change`, `status`,
    `review`, `pending`.
  - `closeout`: `items` of `track`, `ticket`, `pr`, `change`, `gate`, `reviews`, optional `takeover`, `pending`.
  - `visual`: `items` of `title`, optional `ticket`, `spec`, `image` (absolute local path), `changes`, `issues`; the
    release confirmation prompt goes in `notes`.
  - `cleanup`: `rows` of `category`, `tier`, `id`, `path`, `range`, `deleted`, `evidence`, `recommendation`,
    `excerpt`, grouped by tier (`Certain` first) and category.
  - `retro`: `execution` rows of `model`, `effort`, `samples`, `first_pass`, `rework`, `stops`, `role_fit`; `review`
    rows of `pair`, `samples`, `scores`, `tally`, `defense`, `fp`; `bottlenecks` rows of `severity`, `layer`,
    `bottleneck`, `confidence`, `proposal`, sorted by severity.
