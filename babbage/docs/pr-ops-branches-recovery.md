# PR Operations Reference: Base, Integration Branches and Recovery

On-demand reference for [PR Operations](pr-ops.md) covering base divergence checks, rebases, Integration Branch
batches, remote CI failures, external bots, automatic post-PR repairs and rate-limit fallbacks. For regular PR
writing, normal remote CI waits and Global Brake/Stop, return to [PR Operations](pr-ops.md); for sanitization and
outbound checks, see [Outbound Sanitization and Check](outbound.md).

## Base and Integration Branches

### Base Divergence and Rebase

**Check `BEHIND` precisely.** Watch reports only `DIRTY` among these merge states. Before release, run
`git fetch origin <target-base-branch>` and confirm the current PR head. Use
`git merge-base origin/<target-base-branch> <head>` to find the common ancestor. Compare each side's diff from
that ancestor.

- Return the PR to its original Train for a rebase if the base changes overlapping files or a shared contract
  (producers or consumers, public interfaces, schemas, generated artifacts or build config).
  Also return it if branch protection requires an up-to-date head or the merge state is `DIRTY`.
  Rerun the applicable final gate after rebase and require it to pass before merging.
- If the base changed only unrelated modules and the PR can merge directly, proceed through the release rules.
  Recheck the remote base and head before merging. Recompute the comparison if either has advanced.
  For Sweepers keep the fetched PR base as `<base>` at [closeout](pr-closeout.md#closeout-checks).
  Use the execution Train's actual base for `--sweep-base` (defaults to `<base>`).
  It must equal the unique merge-base so deletion checks cover the whole PR and exclude unrelated base changes.
- After rebase, run `git range-diff <old-base>..<old-head> <new-base>..<new-head>` to verify that the PR's intent
  and the base changes are preserved. After verifying the remote commit, push the rewritten branch with
  `git push --force-with-lease=<branch>:<expected-remote-sha>`.

**Clean sync-only rebase.** When concurrent merges moved the base, record structured `Clean Rebase Records`
(`old_base`, `old_head`, `new_base`, `new_head`, `gate_result`) separately on the In-Flight Board and handover snapshot
([Tower Handover](handover.md#2-outgoing-tower)) if the rebase completed without conflicts, range-diff verifies the PR
patch is unchanged, and the applicable Final Gate passes on the new head without fixes. This uses no PR repair
batch. Keep spent review rounds and run the normal checks on the new head. Conflicts, changed patches or check
failures introduced by the rebase put the attempt under the repair rules below. Apply those rules before any fixes.

### Integration Branches

**Integration Branches** require explicit user designation. Confirm that the remote branch exists before the
first wave. If missing, get user confirmation before creating it from the remote default branch and pushing it.

- Start each child Ticket's worktree from `origin/<integration-branch>` and target that branch in the PR.
  Keep PRs small and retain dual review, budget checks,
  [Targeted Gate Selection](dispatch-reference.md#targeted-gate-selection) (minimal targeted child gates by impact
  area; full PR gate for batch integration test Tickets) and the shared release rules (see
  [Partial Visual Tickets](#partial-visual-tickets) for qualifying visual child PRs). Use the Ticket selection
  rules in the [Babbage skill](../SKILL.md) for dependencies within the batch.
- Every one or two waves, or after substantial default-branch changes, merge the default branch into the
  Integration Branch from a temporary worktree. Never rebase or force-push a shared Integration Branch.
- Once the batch is complete and synced with the default branch, run a mandatory read-only
  [Seam Review](roles/seam-review.md) before opening the closeout PR to the default branch. This applies to every
  Integration Branch closeout (including batches without test Tickets or visible changes) and coexists with
  supplemental review of unreviewed conflict resolutions or direct commits, the full closeout gate, any batch-wide
  visual review and explicit human final release. Reuse the existing `Deep Exploration` slot under
  [Routing Rules](routing.md) via local `delegate_task`, starting the prompt with
  `Role instruction: Read <skill-dir>/docs/roles/seam-review.md first.` and the `Skill dir:` line, and passing a
  `title` under the Explorer entry of [Thread Titles](thread-titles.md). Fetch both branches and supply
  the repository path, target default branch, unique `merge-base` SHA
  (`git merge-base origin/<default-branch> origin/<integration-branch>`), Integration Branch `head SHA`, merged
  child Tickets and mode (`Initial`). If Seam Review returns `Preflight Failed`, hold closeout, fix the fetch,
  checkout or commit-range inputs and re-dispatch without opening a repair Ticket or spending the repair cycle. If
  Seam Review returns `[Blocking]` findings during `Continuous Advance`, Tower is authorized to publish one
  targeted repair child Ticket per independent blocking outcome targeting the Integration Branch (following
  [Draft Structure and Label Binding](tickets-reference.md#1-draft-structure-and-label-binding),
  [Outbound Check](outbound.md) for the title and body, and
  [GitHub Publishing and Readback](tickets-reference.md#2-github-publishing-and-readback)), dispatch
  each under normal child-Ticket dual review, budget checks and Integration Branch release rules (dispatching repair
  child Tickets serially whenever they share production or test files), and run one `Incremental` Seam Review
  covering the repair diff and prior blocking IDs once all repair PRs merge. Outside `Continuous Advance`, or when a
  repair requires a product or architecture decision, present drafts to the user for approval first under
  `/babbage-tickets`. At most two automatic repair cycles (each covering all repair child Tickets from one blocked
  Seam Review plus their single `Incremental` recheck) apply across all Seam Review runs in the closeout: Round 2
  handles only deterministic, in-scope, non-product `[Blocking]` findings that newly appear after Round 1's repairs;
  if any prior blocking ID remains unresolved or recurs, or any blocker arises after Round 2 is spent, stop automatic
  closeout and escalate to the user. Carry Seam Review state — cycles spent (`0–2`), prior blocking IDs, reviewed SHA
  and repair child Tickets, tracked separately from per-Train `PR Repair Batches Used` — in the handover snapshot's
  `Pending Work` ([Tower Handover](handover.md#2-outgoing-tower)). If the Integration Branch head moves after Seam
  Review passes (for example from a later default-branch sync or direct commit), run an `Incremental` Seam Review on
  the new commits before release. Do not rework non-blocking findings; report them separately in the closeout
  presentation so the user can decide whether to open follow-up Issues.
- Once Seam Review passes, open the closeout PR to the default branch after [Outbound Check](outbound.md): use
  `pull_request_create` only from a thread checked out on the verified Integration Branch at the reviewed SHA;
  otherwise push the branch, open with an explicit head via `gh pr create --head <integration-branch> --base <default>`
  (or REST `POST repos/<owner>/<repo>/pulls`), and link it with `link_pull_request`. Follow the
  [PR Budget](pr-budget.md) rules for the batch and unreviewed changes. Run the final closeout gate (the full
  repository PR gate exception under [Targeted Gate Selection](dispatch-reference.md#targeted-gate-selection)) and any
  batch-wide visual review via local `delegate_task` with `isolation: "worktree"`, starting each prompt with its role
  instruction and the `Skill dir:` line. Pass each a `title` under [Thread Titles](thread-titles.md). If history was
  rewritten, verify all four range-diff endpoints. In its body, write one `Closes #<n>` line for each child
  Ticket whose PR merged into the Integration Branch and remains on it. Get user release pinned to the final
  head before merging (following [Partial Visual Tickets](#partial-visual-tickets) for unified full-page visual
  sign-off and skipping redundant re-capture). After the
  merge, read each Ticket via [Issue Reads](dispatch-reference.md#ticket-selection-branches) and report any whose
  state category is not `closed`.

### Partial Visual Tickets

When a page's visible changes are split across multiple child Tickets on an Integration Branch, a qualifying
**Partial Visual Ticket** may waive per-Ticket human visual release and merge directly during
`Continuous Advance` once [Closeout Checks](pr-closeout.md#closeout-checks),
[PR Operations](pr-ops.md#2-base-and-integration-branches) and the three hard boundaries below pass — deferring
human visual sign-off to a unified full-page comparison montage at the designated convergence Code Ticket or
Integration Branch closeout PR (subject to all non-visual release gates in [Release](pr-closeout.md#release)):

1. **Retain in-Train `Viewer` capture.** Every Partial Visual Ticket must still run in-Train `Viewer` capture and
   comparison checks as low-cost AI Evidence; only human visual sign-off is deferred. Reuse verified baseline
   screenshots only under the exact-SHA reuse and capture rules in [Viewer Role](roles/viewer.md) (for a Partial
   Visual Ticket, its target baseline is `base SHA`). Tower still verifies the montage or addition after-image under
   [Closeout Checks](pr-closeout.md#closeout-checks) before merging.
2. **Strictly Integration Branch base only.** The waiver applies solely to PRs whose verified target base is an
   Integration Branch. It covers both Visual Track Trains and other Code Trains that introduce visible changes. Any PR
   with visible changes targeting the default branch always requires explicit human visual release.
3. **Strictly `standard-dual` only.** The waiver requires passing `standard-dual` dual review under
   [Closeout Checks](pr-closeout.md#closeout-checks). Under `degraded-single`, the waiver is automatically
   revoked and every visual child PR falls back to per-Ticket human release.

- **Skeleton Tickets, draft-time ownership and convergence path.** New full-page UIs keep an upfront skeleton
  Ticket for explicit human direction sign-off; skeleton Tickets are never Partial Visual Tickets. Every Partial
  Visual Ticket — whether on a Visual Track or another Code Train with visible changes — must explicitly declare
  Partial Visual Ticket status and name its convergence owner (a designated convergence Code Ticket or the
  Integration Branch closeout PR) at draft time (see
  [Partial Visual Tickets](tickets-reference.md#partial-visual-tickets)). Route montage-only convergence with no
  additional repository diff to the Integration Branch closeout PR; open a separate designated convergence Code
  Ticket only when convergence delivers a real, non-empty repository diff. Any visual change whose Ticket lacks
  that draft-time declaration (including an unexpected visible change on a non-Visual Code Train) falls back to
  per-Ticket human release; Tower never assigns a convergence owner retroactively to waive release.
- **Unified full-page montage baseline and durable sign-off.** A designated convergence Code Ticket is never
  waived; it requires explicit human visual release with a full-page comparison montage. Both convergence Code
  Tickets (via `Visual Baseline:` in [Dispatch Brief Template](ticket-template.md#code-train)) and Integration
  Branch closeout PRs (via the closeout Viewer's baseline input) take an explicit comparison **baseline SHA** — the
  pre-batch Integration Branch `merge-base` with the default branch, or the latest previously human-signed-off
  full-page baseline SHA on that page (such as a signed-off skeleton Ticket head) — never an intermediate
  Integration Branch `HEAD` containing already-merged Partial Visual Tickets. Baseline shot reuse and isolated
  capture (`isolation: "worktree"` when capturing missing baseline views at a SHA differing from `HEAD`) follow
  [Viewer Role](roles/viewer.md). Record each human-signed-off convergence Ticket/PR, covered page/specs and
  signed-off commit SHA durably in the Project Ledger (if present) and in the handover snapshot's `Pending Work`
  ([Tower Handover](handover.md#2-outgoing-tower)) so it survives Train archival and Tower Handover.
- **Integration Branch closeout and no redundant re-capture.** The final Integration Branch closeout PR still
  requires explicit human release pinned to its final `head SHA`. At closeout, build the checklist of required
  `(page, capture spec)` pairs for full-page visual verification from all `Merged Batch Tickets` / merged PRs on
  the Integration Branch that waived per-Ticket human release. For each required `(page, capture spec)` pair, run
  batch-wide `Viewer: Visual Review` at the final closeout head against that pair's explicit baseline SHA per
  [Viewer Role](roles/viewer.md) — skipping re-capture only for pairs covered by a verified durable earlier
  convergence sign-off whose subsequent `git diff` from that signed-off commit to the final closeout head confirms
  no visually-impacting changes affecting that pair. For each skipped pair, cite the signed-off convergence
  Ticket/PR and SHA in the closeout presentation while still requiring explicit human release pinned to the final
  closeout head SHA.

## Failures and Exceptions

1. **Code or test failure.** Inspect failing check logs via `ci_logs` (plus `/check-runs/<id>/annotations` via GitHub
   REST when non-green) and send the original Train a summary for repair and revalidation. For confirmed pre-existing
   test baseline failures unrelated to the current diff, follow
   [Baseline Failure Isolation](pr-closeout-exceptions.md#baseline-failure-isolation) (required remote branch-protection
   checks still block merge).
2. **Confirmed remote infrastructure flake.** Tower calls `ci_rerun` once. If it still fails, halt automatic
   processing and hand the Evidence to the user.
3. **Local final gate exception.** Allow it only if there is clearly no corresponding required check, or
   confirmed billing or quota limits prevented the gate from starting. The local final gate must pass on the
   current head. Escalate unknown causes or missing permissions to the user. A matching default-branch failure
   cannot justify release. Pending checks follow [Remote CI decisions](pr-ops.md#remote-ci-decisions).

**Complete the combined read.** Reuse the [release read](pr-ops.md#3-remote-ci-and-recovery) for bot reviews and
unresolved threads. Follow every `conversation.nextCursor` via `pull_request_read` with the same includes and
`cursor`. Recover missing or truncated conversations and thread `moreComments` via GitHub API. Reconcile
`checks.incomplete`, placeholders and missing checks against GitHub. Hold while evidence is incomplete and apply
[Remote CI decisions](pr-ops.md#remote-ci-decisions) to pending checks. If the head changes, discard old pages
and restart all release checks on the new head.

**External bots.** Send findings to the original Train to verify.
Fix real defects and address false positives under
[section 1 of PR Operations](pr-ops.md#1-pr-writing-formal-prs-and-public-comments). Wait only if the target
repository's `AGENTS.md` or `CONTRIBUTING.md` declares the bot blocking and specifies a completion signal and an
exit for timeout or unavailability. Escalate either exit to the user.

**Automatic repairs after opening the PR.** Allow at most two batches. Group CI errors and bot defects on the
same head in one batch. Count a rebase outside the [clean sync-only exemption](#base-divergence-and-rebase) as a
repair batch, grouping any fixes for that attempt in the same batch. If the second batch still fails, or a semantic
or architectural conflict arises, preserve the work in place and halt automatic repairs.
If behavior changed and both review rounds are spent, only the [Adjudication](pr-closeout.md#adjudication)
procedure can authorize closeout. Rebase, Lightweight Check and Tower handover all carry forward spent review
rounds and repair batches.

### Optional CI Backoff

Use when only optional CI is pending. Keep `watch_pull_request` attached for PR events. Schedule a single
one-shot `schedule_task` per PR (`bindToCurrentThread: true`, `freshSession: false`)
because optional passes may leave the watch silent. Pass the PR URL, expected head SHA and a unique token. Record
the active timer ID and token, head SHA, first optional-wait time, observed check progress and consecutive timed
rechecks without progress on the In-Flight Board.

- Ignore stale timer callbacks and clear a matching fired timer from the board. On a valid timer or watch wake,
  read the live head and checks. Clear the old wait on a head change. If required checks become pending, cancel
  the optional timer and keep the watch. Reclassify under [Remote CI decisions](pr-ops.md#remote-ci-decisions).
  Follow [Failures and Exceptions](#failures-and-exceptions) on failure.
- Start at `60s`. Progress means a configured check or status appears, an observed check starts running, or it
  concludes on this head. Reset the no-progress count and return to `60s` on progress, including progress seen on a
  watch wake. Compare observations by check or status identity. Repeated states and timestamp-only updates leave
  the count unchanged on watch wakes. A timed recheck with the same pending state increments the count and doubles
  the next delay up to `8m`. When rescheduling, retire the superseded timer's token and cancel it via
  `delete_scheduled_task` before arming the replacement.
- Stop automatic release and report Evidence if optional CI is still pending after `4` consecutive timed rechecks
  without progress, at `30m` from the first optional wait on that head, or if scheduling is unavailable. Limit
  timers to the time remaining before that deadline. Keep the same-head deadline, progress and count across pauses and
  in the handover snapshot's `Pending Work` ([Tower Handover](handover.md#2-outgoing-tower)). Recreate a timer with a
  fresh token after reclassification.
  Clean up under [Remote CI decisions](pr-ops.md#remote-ci-decisions).

### Rate Limits and Disconnects

Read the actual error and `gh api rate_limit` first. Never reattach a watch in a tight loop. When T3 PR/Issue tools or
GraphQL hit rate limits, use REST only for operations it can substitute. If PR creation or comment posting returns an
ambiguous result, read back remote state before retrying to avoid duplicates. Keep GitHub CLI/API for gaps T3 tools
lack (`disable-auto-merge`, merge-queue dequeue, branch-protection checks and `/check-runs/<id>/annotations`) and keep
local/history Git commands (`git fetch`, `git merge-base`, `git range-diff`, `git rebase`, `--force-with-lease`).

| Action | REST fallback | Verification |
|---|---|---|
| Read PR or verify merge | `gh api repos/<owner>/<repo>/pulls/<n>` | `state=closed`, `merged=true` and `head.sha=<sha>` |
| Read check-runs | `gh api repos/<owner>/<repo>/commits/<sha>/check-runs` | Use `/annotations` to triage non-green runs |
| Open PR or post a regular comment | `gh api repos/<owner>/<repo>/pulls` / `.../issues/<n>/comments` | Read back ambiguous results first |
| Merge in a repository without a merge queue | `gh api -X PUT repos/<owner>/<repo>/pulls/<n>/merge -f sha=<sha>` | Read the PR back to verify the merge |
