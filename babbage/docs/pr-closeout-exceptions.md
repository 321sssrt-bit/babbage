# Closeout Exceptions

On-demand reference for [Train Closeout](pr-closeout.md) covering Ticket changes, review disputes, R2 freezes,
debug-first reports and large-diff evidence. See [PR Budget](pr-budget.md) for PR size and test limits.

## Supersede

Never edit a published Ticket body; clarify via `comment_on_issue` (after [Outbound Check](outbound.md)).
After its PR merges, open a follow-up instead. Authority follows
[User-Decision Boundary](../SKILL.md#user-decision-boundary):

- **Pure-engineering `Supersede` (Tower autonomous in authorized `Continuous Advance`).** When splitting a bundled
  Ticket preserves the original acceptance criteria and delivery intent with **zero changes** — no product tradeoffs,
  no architecture or public-interface changes, and no visual-scope changes — Tower executes `Supersede` directly
  without pausing for pre-approval. Record the ruling in the Decision Ledger (`handover-state.py append`) and report
  the successor list, acceptance-criterion mapping and dependency rewiring in full afterward.
- **User-gated `Supersede` (explicit user approval required).** Any `Supersede` that changes acceptance criteria,
  product behavior, architecture/public interfaces, visual scope or authorized batch scope — as well as any
  `Supersede` outside authorized `Continuous Advance`, ordinary Ticket creation and retrospective proposals — requires
  explicit user approval before any GitHub write. Before approval, freeze only affected Train(s) (let independent
  Trains keep running), hold dispatch and release of related Tickets, report any active PR auto-merge or merge-queue
  state, and present one complete proposal covering successor drafts, original acceptance-criterion mapping, and
  affected blockers, dependents and PRs.

Both autonomous pure-engineering and user-approved `Supersede` follow the same mandatory execution sequence:

1. Disable auto-merge on and dequeue any affected PRs via GitHub CLI/API, then pass [Outbound Check](outbound.md) and
   publish successors in dependency order following [Tickets Reference](tickets-reference.md), each with its outcome's
   blockers, dependents, parent and Integration Branch base, linked both ways with the original via `comment_on_issue`.
2. Read back native relationships and links, then close the original last as not planned via `set_issue_state` (using
   the `states` entry from `read_issue` whose `closeReason` is `not-planned`). On partial failure, keep the original
   open, read back and resume; carry any unfinished Supersede steps across [Tower Handover](handover.md) in
   `Pending Work`.
3. Recheck Track, base, allowed files and collisions. Send each continuing Train its successor's Brief, record it on
   the In-Flight Board and `link_issue` it to that thread. The Train narrows its work to that outcome, relinks the PR
   via `pull_request_update` and restarts at R1 against its acceptance criteria. Dispatch other successors separately,
   and report the completed Supersede afterward.

## Split-Ticket Overrule

After mandatory source and `git diff` inspection under [Adjudication](pr-closeout.md#adjudication), Tower makes the
final engineering ruling on any disputed split-Ticket `[Blocking]` finding based on verifiable code facts (such as
concrete coupling, shared contract boundaries or whether independent delivery is genuinely lossless). Escalate to the
user only if the dispute crosses [User-Decision Boundary](../SKILL.md#user-decision-boundary) (for example, separable
product tradeoffs or acceptance-criteria changes); pure engineering split tradeoffs are decided directly by Tower.

- Preserve the Reviewer's original report verbatim. Record the reviewed SHA, concrete `head:path:line` code-fact
  evidence, the overruled finding ID and its deducted points on the In-Flight Board and in the Decision Ledger
  (`handover-state.py append`), and report afterward.
- Recompute only the deduction(s) and blocker cap (`≤ 6`) caused by that overruled finding; all other findings,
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

After an R2 freeze, `Tower Closeout Approval` covers an undisputed, deterministic, in-scope mechanical closeout fix
with no fixed line-count wall. Size and test budget violations remain ineligible.

Before approving, inspect the actual diff and proposed fix to verify it is genuinely deterministic, in-scope and
mechanical (no product, interface, criteria or speculative redesign changes). Record the ruling in the Decision Ledger
(`handover-state.py append`) and report afterward. The full-PR [PR Budget](pr-budget.md) and
[Scope Audit](#scope-audit) still apply.

Send `[Tower Closeout Approval]` via `t3_thread_send` (`mode: "queue"`). Require one `R2-closeout` recheck on the
original blocking route, update its final score and verify the `--post-review r2-closeout` chain at closeout.

## Baseline Failure Isolation

When a Train or gate encounters a suspected pre-existing test baseline failure unrelated to the current Ticket's diff,
Tower inspects the failure logs, diff and base-commit behavior to confirm with code or command evidence that the
failure predates and is unrelated to the current change.

- Once confirmed unrelated in authorized `Continuous Advance`, Tower verifies all checks covering the current change
  pass, records the isolation ruling and evidence in the Decision Ledger (`handover-state.py append`) and In-Flight
  Board, files a follow-up defect Ticket (passing [Outbound Check](outbound.md) and
  [GitHub Publishing and Readback](tickets-reference.md#2-github-publishing-and-readback)), continues advancing the
  batch and reports the isolated failure and follow-up Ticket afterward.
- If the failure blocks a required remote branch-protection check, cannot be proven unrelated, or causes consecutive
  unrecoverable failures, escalate under category 4 of [User-Decision Boundary](../SKILL.md#user-decision-boundary).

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
