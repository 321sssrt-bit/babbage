# Dispatch Reference: Preflight, Tracks and Selection Branches

On-demand reference for [Babbage](../SKILL.md) covering preflight thread identity self-checks, Git symlink and
external-tracker edge cases, dispatch preflight boundaries, pre-dispatch Brief validation, Visual Track skeleton,
montage and review-tracking guidance, Custom Track declaration validation, low-frequency Ticket selection branches,
default dispatch concurrency and slot refill, controlled Co-dispatch guardrails, and HTML card rendering. For the main
dispatch workflow, built-in Track definitions and closeout pointers, return to [Babbage](../SKILL.md).

## Local Skill Baseline

At every new batch, including in long-lived sessions, run this once with the absolute directory of the loaded
entry, even when dispatching in another repository:

```sh
python3 -B "<skill-dir>/scripts/check-baseline.py" "<skill-dir>"
```

The checker resolves installation links to the skill checkout, reads its configured upstream (`origin`) live via
`git ls-remote --symref` and compares the remote default branch tip with local `HEAD`. It checks staged, unstaged
and untracked changes across the checkout and obsolete extras (even ignored files) inside `babbage/`.
Only exit 0 with `PASS` verifies the baseline. On mismatch (1), unverifiable input (2, including a copied runtime
without Git metadata), broken link or any command failure, stop, report and resolve which version to load before
drafting Briefs. Never substitute the target project or a cached remote ref. After loading, stop immediately and
report any unreadable required reference, including a role or script. Do not continue by bypassing it.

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
  (or `Investigation Scope:`) as a concurrency collision lock and the gate impact area (client vs full PR gate).
  Do not read business source code to pre-design implementation constraints for the Train.
- **Information placement.** Route each kind of prerequisite to its single source instead of padding the Brief:
  - Missing product behavior or acceptance decisions: escalate to the user.
  - User rulings and single-Ticket prerequisites (such as a prior Ticket's leftover precondition): sanitize under
    [Outbound Check](outbound.md) and post via `comment_on_issue` on that Ticket.
  - Cross-Ticket engineering experience and durable conventions: record in repository root docs or the Project Ledger,
    and point to the exact file or section via `Required Reads:` only when needed to start.
  - Transient dispatch-time collisions and runtime facts: put them in the per-variant canonical fields of
    [Dispatch Brief Template](ticket-template.md) and follow its "Dispatch-time facts only" rule.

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
    would split (name each outcome), or a Ticket a Train or Reviewer reports as bundled, wrong or `[Ticket Flaw]`,
    skip or freeze only the affected Train(s) and propose a [Supersede](pr-closeout-exceptions.md#supersede) for
    explicit user approval before any GitHub write (independent Trains keep running).
  - Keep `≤ 350` handwritten lines as the drafting target. When a single indivisible engineering outcome is estimated
    at `351–1000` lines and cannot be split without loss, dispatch it directly without requesting a pre-dispatch user
    size ruling or posting a size-ruling comment; that dispatch decision never overrides
    [check-pr-budget.py](../scripts/check-pr-budget.py)'s independent ruling on the actual diff (code, tests, assets
    and deletions) under [PR Budget](pr-budget.md). Skip and escalate to the user only when a Ticket is clearly over
    `1000` lines or carries separable product tradeoffs. For explicitly authorized single-Ticket migrations, use
    the [migration limits](pr-budget.md#verdicts-and-flags) for size escalation and carry the authorization in
    the [Brief](ticket-template.md#code-train) and Board.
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

## Controlled Co-dispatch

Single source for controlled **Co-dispatch** eligibility guardrails and silent fallback (without creating a new Train
kind or editing either original GitHub Ticket):

- **Scope, cap (`N = 2`) and silent fallback.** Applies only to **newly launched** Code Trains during authorized
  `Continuous Advance` (never append a Ticket to an already in-flight Train). Pack at most **`N = 2`** same-Track
  Tickets into one Code Train to produce a single joint PR. If **any** guardrail below fails or is uncertain,
  **silently fall back to ordinary single-Ticket serialized dispatch** — never pause or ask the user whether to
  co-dispatch.
- **Track, base and gate parity.** Both Tickets must share the exact same Track, Worktree Base, PR Base and gate level
  (client vs full PR gate). Supports both default-branch direct PRs and same-base ordinary Integration Branch child
  Tickets.
- **Visual boundary.** Two ordinary same-Track Visual Tickets modifying core source files of the **same page or
  component** may co-dispatch (producing unified comparison montages and marking per-Ticket visible changes on the
  approval card). Never mix Visual and non-Visual Tracks in one Train. Exclude unfinalized full-page skeleton Tickets
  and any Partial Visual Ticket or designated convergence Ticket enrolled in the
  [Partial Visual Tickets](pr-ops-branches-recovery.md#partial-visual-tickets) convergence chain.
- **Excluded special Ticket kinds.** Exclude `Investigation Scope` Tickets, `Test-infra` Tickets
  (`Test-infra Ticket: tests allowed`), migration-authorized Tickets, batch integration test Tickets,
  Seam Review repair child Tickets, and any Ticket with prior failure/low-score history, paused for Supersede,
  or awaiting a user ruling.
- **Mutual independence.** Both Tickets must have all external blockers closed (or merged on the Integration Branch),
  and **neither Ticket may have a `Blocked by` dependency on the other in either direction** (verified via native
  `Blocked by` readback under [Ticket Selection Branches](#ticket-selection-branches)).
- **Mechanical file-level overlap (no source-code reads).** Respect [Dispatch Boundaries](#dispatch-boundaries) (never
  read business source code to decide Co-dispatch). Each Ticket's statically attributable concrete file-level
  implementation scope must intersect on **`≥ 1` non-blacklisted core source file**, excluding directories,
  wildcards/globs, lockfiles, shared config/manifests, generated artifacts, barrel/index re-export files (such as
  `index.*`, `mod.rs`, `__init__.py`) and files shared only as tests or `Required Reads:`. The union of both Tickets'
  `Allowed Files:` and isolated resources must have zero collisions with active Trains, open PRs and Runner
  `Resource Lock`s. Record the intersecting core source file path(s) on the In-Flight Board for auditability.
- **Pre-dispatch estimate ceiling.** Both Tickets must carry reliable estimates with **each Ticket `≤ 350` handwritten
  lines** and **combined total `≤ 400` handwritten lines**; missing estimates or exceeding either limit silently falls
  back to single-Ticket serialized dispatch.
- **Brief, budget and De-bundle pointers.** Emit `Tickets:` (2 unique Issue URLs) and `- Joint Delivery:` under
  [Dispatch Brief Template](ticket-template.md#code-train). Handle `501–1000` discretionary release and `> 1000`
  enforcement under [PR Budget](pr-budget.md), and silent recovery under
  [De-bundle](pr-closeout-exceptions.md#de-bundle).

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
  list or `{"text", "tone"}` with tone `success`, `warning`, `destructive`, `info` or `muted`. For Co-dispatch
  entries, pass `tickets` (a 2-item list) in place of `ticket`, optional `overlap` for intersecting core files, and
  `ticket_changes` on `visual` items to list per-Ticket visible changes. `kind` selects:
  - `candidates`: `rows` of `wave`, `track`, `ticket` (or `tickets`), `change`, optional `overlap`, `deps`, `status`.
  - `board`: `tower`, `batch`, `base`, `routing` and `rows` of `wave`, `track`, `ticket` (or `tickets`), `change`,
    optional `overlap`, `status`, `review`, `pending`.
  - `closeout`: `items` of `track`, `ticket` (or `tickets`), `pr`, `change`, optional `overlap`, `gate`, `reviews`,
    optional `takeover`, `pending`.
  - `visual`: `items` of `title`, optional `ticket`/`tickets`, `spec`, `image` (absolute local path), `changes`,
    optional `ticket_changes`, `issues`; the release confirmation prompt goes in `notes`.
  - `cleanup`: `rows` of `category`, `tier`, `id`, `path`, `range`, `deleted`, `evidence`, `recommendation`,
    `excerpt`, grouped by tier (`Certain` first) and category.
  - `retro`: `execution` rows of `model`, `effort`, `samples`, `first_pass`, `rework`, `stops`, `role_fit`; `review`
    rows of `pair`, `samples`, `scores`, `tally`, `defense`, `fp`; `bottlenecks` rows of `severity`, `layer`,
    `bottleneck`, `confidence`, `proposal`, sorted by severity.
