# Closeout Exceptions

On-demand reference for [Train Closeout](pr-closeout.md) covering Ticket changes, review disputes, R2 freezes,
debug-first reports and large-diff evidence. See [PR Budget](pr-budget.md) for PR size and test limits.

## Supersede

Never edit a published Ticket body; clarify via `comment_on_issue` (after [Outbound Check](outbound.md)).
After its PR merges, open a follow-up instead. **Every `Supersede` requires explicit user approval** — even when
splitting a bundled Ticket preserves its acceptance text verbatim, splitting still introduces a newly mergeable
intermediate state and rewires downstream blockers. Ordinary Ticket creation and retrospective proposals likewise
require explicit user approval. Before approval, make no GitHub writes: freeze only the affected Train(s) (let
independent Trains keep running), hold dispatch and release of related Tickets, report any active PR auto-merge or
merge-queue state, and present one complete proposal covering the successor drafts, original acceptance-criterion
mapping, and affected blockers, dependents and PRs. Only after explicit user approval:

1. Disable auto-merge on and dequeue any affected PRs via GitHub CLI/API, then publish successors following
   [Tickets Reference](tickets-reference.md) (after [Outbound Check](outbound.md)), each with its outcome's blockers,
   dependents, parent and Integration Branch base, linked both ways with the original via `comment_on_issue`.
2. Read back native relationships and links, then close the original last as not planned via `set_issue_state` (using
   the `states` entry from `read_issue` whose `closeReason` is `not-planned`). On partial failure, keep the original
   open, read back and resume; carry any unfinished Supersede steps across [Tower Handover](handover.md) in
   `Pending Work`.
3. Recheck Track, base, allowed files and collisions. Send each continuing Train its successor's Brief, record it on
   the In-Flight Board and `link_issue` it to that thread. The Train narrows its work to that outcome, relinks the PR
   via `pull_request_update` and restarts at R1 against its acceptance criteria. Dispatch other successors separately.

## De-bundle

Single source for silently **De-bundling** an authorized
[Controlled Co-dispatch](dispatch-reference.md#controlled-co-dispatch) Train (`#A` + `#B`) without interrupting the
user for pure-engineering recovery:

- **Triggers.** Trigger De-bundle whenever: (1) either member Ticket hits an acceptance conflict, needs
  [Supersede](#supersede) or freezes at R2; (2) the joint diff exceeds `1000` lines (`OVER_1000_MUST_SPLIT` or
  `OVER_1000_NECESSITY_CHECK`) or hits `501–1000` (`WARN_500_SPLIT_CHECK`) without passing `standard-dual`
  discretionary release under [PR Budget](pr-budget.md); or (3) during visual review, the user approves releasing
  `#A` first while withdrawing `#B`.
- **Silent execution.** Pure-engineering De-bundle (triggers 1–2, restoring two already-approved Tickets back to
  single-Ticket execution without altering either Ticket) runs silently without pausing for user approval. If the
  withdrawn Ticket `#B` itself needs a [Supersede](#supersede) or user ruling, escalate `#B` for explicit user
  approval while `#A` continues.
- **Procedure.**
  1. Freeze the joint Train; if a joint PR already exists, disable auto-merge on it and dequeue it from any merge queue
     via GitHub CLI/API, and clear its CI watch and recheck timer (`unwatch_pull_request`, `delete_scheduled_task`).
  2. Retain the healthy Ticket `#A` on the current Train. Withdraw `#B`: return valid `#B` to the candidate pool
     serialized behind `#A`, or route `#B` through [Supersede](#supersede) / user escalation as required.
  3. Send the current Train a validated single-Ticket replacement Brief for `#A` (switching `Tickets:` +
     `Joint Delivery:` back to `Ticket:` for `#A` and narrowing `Allowed Files:` to `#A`), and update `link_issue` /
     `unlink_issue` so the thread links only `#A`. Require the Train to **completely strip every code, test and doc
     change belonging to `#B`** — never merely remove `Closes #B` or `Refs #B` while sneaking `#B`'s changes into
     `#A`'s PR.
  4. **Restart Review at R1** against `#A` and its single-Ticket PR budget. If a joint PR already exists, relink its
     title, body and Ticket link to single-Ticket `#A` via `pull_request_update` (or close it via `pull_request_update`
     and open a replacement via `pull_request_create`) after [Outbound Check](outbound.md) and verify exact
     single-Ticket link readback before release; if no PR exists yet (for example, an R2 freeze or pre-PR `> 1000`-line
     block), strip `#B` locally and open the single-Ticket PR only after the fresh pass.
  5. Update the In-Flight Board (and `Pending Work` across [Tower Handover](handover.md) while mid-flight) with the
     De-bundle progress, `#A`'s narrowed scope and `#B`'s disposition (`requeued behind #A`, `superseded` or
     `escalated`) so `#B` is neither dropped nor dispatched concurrently with `#A`.

## Split-Ticket Overrule

After mandatory Ticket and `git diff` inspection under [Adjudication](pr-closeout.md#adjudication), Tower may overrule
a Reviewer's split-Ticket `[Blocking]` finding **only with verifiable code counter-evidence** showing that the finding
fails the [Reviewer criteria](roles/reviewer.md#review-scope-and-severity) — specifically, naming which Reviewer claim
lacks evidence or is refuted by the source code (for example, concrete code coupling that prevents merging the two
parts independently). When both the Reviewer's and Coder's factual claims hold and only an engineering tradeoff over
whether to split remains, Tower must not overrule; escalate to the user.

- Preserve the Reviewer's original report verbatim. Record the reviewed SHA, concrete `head:path:line` evidence
  refuting the Reviewer's claim, the overruled finding ID and its deducted points in the adjudication record /
  In-Flight Board.
- Recompute only the deduction(s) and blocker cap (`≤ 6` / `≤ 4`) caused by that overruled finding; all other findings,
  PR budget `SCORE_CAP` and the per-route `≥ 7/10` release threshold remain in force.
- Notify the Train via `t3_thread_send` (`mode: "queue"`) with the ruling so it resumes and carries the preserved
  original report and recomputed score into closeout.

## Scope Audit

Only approved **edit** expansions update this Train's In-Flight Board `Allowed Files` — extra read-only investigation
never enters `Allowed Files` (approve and notify directly). Before approving an edit expansion during adjudication,
verify the new path serves the original criteria, collides with no active Train or open PR, and never overrides active
`Exclusions` (resolve any occupancy and explicitly update exclusions first). Update this Train's In-Flight Board
`Allowed Files` before notifying the Coder and Reviewer.

At closeout (and whenever a PR head changes), Tower independently verifies the actual diff from `merge-base` to `head`
using its own In-Flight Board's effective `Allowed Files` (including any Tower-approved edit expansions) and the active
Brief's `Exclusions`, passing each literal path as its own `--allow` or `--exclude` argument:

```sh
"<skill-dir>/scripts/check-scope.py" --repo <repo> --allow <path> [--allow <path> ...] [--exclude <path> ...] <base> <head>
```

The script checks every modified, added, deleted, renamed (both old and new paths) and binary path by exact file or
directory boundary (`src/ui` does not match `src/ui-kit`) and prints a single `SCOPE_AUDIT` verdict line. Release
requires exit `0` (`SCOPE_AUDIT VERDICT=PASS`); any `EXCLUDED` or `OUT_OF_SCOPE` hit blocks release until resolved or
properly adjudicated. Never write a separate expansion state file; the In-Flight Board's `Allowed Files` is the single
source of effective authorization.

## R2 Closeout Fix

After an R2 freeze, `Tower Closeout Approval` covers one undisputed, deterministic, in-scope mechanical fix of
at most 50 lines (51+ ineligible). Size and test budget violations are ineligible.

Count added plus deleted lines in handwritten code and procedure documents in the fix diff from the frozen R2
`HEAD` to the fix head. Exclude lockfiles and mechanically generated output. Check the proposed fix before approval
and the actual diff before commit. The PR budget still applies to the full PR diff.

Send the approval via `t3_thread_send` (`mode: "queue"`). Require one `R2-closeout` recheck on the original blocking
route and update its final score.

## Investigation Closeout

- **Scenario ran without the symptom.** With a clean worktree and no commits, pass [Outbound Check](outbound.md),
  comment via `comment_on_issue` with the observation and request user confirmation to close. Archive the Train and
  report.
- **Scenario blocked before execution.** Keep the Ticket open. Record the missing prerequisite, failed command or
  input, observed error and retry condition with the blocked Train. Retry the reported scenario when the prerequisite
  is available.

## Large-Diff Evidence

When a diff to verify under [Adjudication](pr-closeout.md#adjudication) exceeds roughly 300 lines, Tower may
delegate read-only fact extraction instead of reading the full diff inline.

- **Dispatch.** Use local `delegate_task` with the `Deep Exploration` or `Sharded Exploration` slot under
  [Routing Rules](routing.md), pass a `title` under [Thread Titles](thread-titles.md), and start the
  prompt with `Role instruction: Read <skill-dir>/docs/roles/explorer.md first.` and the `Skill dir:` line.
  Supply the repository or worktree path, commit range, target questions and required citation format.
- **Read-only fact extraction only.** The subagent must inspect the actual `git diff` and needed context directly
  rather than repeating Train summaries or unverified citations, and return factual `file:line` evidence matching
  [Adjudication](pr-closeout.md#adjudication). It never approves, releases, authorizes fixes or overrules review
  findings.
- **Tower retains authority and boundaries.** Tower reviews the extracted evidence, inspects source lines directly
  when anything is disputed or unclear, records the cited locations and makes the final ruling. Delegating evidence
  extraction leaves the [R2 Closeout Fix](#r2-closeout-fix) and
  [Adjudication](pr-closeout.md#adjudication) limits in force.
