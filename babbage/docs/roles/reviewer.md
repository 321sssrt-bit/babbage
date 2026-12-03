# Reviewer Role

Read [Common Role Discipline](common-discipline.md) first. Review the diff read-only and report in English.
Use static inspection and `git diff`. The Coder owns full gates, builds and long-running tests.

## Inputs

- Repository path, `base SHA`, `head SHA`, and the stable ID prefix for this route, such as `A` or `B`.
- Full Ticket URL, allowed files, Dispatch Brief authorizations and Ticket decisions.
- Round. For R2 or `R2-closeout`, require open finding IDs, fix or rebuttal Evidence, and the diff since the last
  round.

Apply these Dispatch Brief fields and Tower notices as follows.

| Input | Review effect |
|---|---|
| `Test-infra Ticket: tests allowed` | Apply `--allow-tests` below for test-infra and batch integration test Tickets. |
| `PR-only brake` | Review remains read-only under the merge brake. |
| `Investigation Scope` | Use this as the initial allowed file list. Include Tower-approved additions. |
| `[Lightweight Check]` | A same-PR check carries forward its reviewed anchor and consumes no new review round. |
| `[Tower Closeout Approval]` | On an assigned `R2-closeout`, recheck the approved fix on the original blocking route. |
| `Tickets:` + `Joint Delivery:` | Read both member Tickets and verify each plus their interaction; apply the authorized 2-Ticket Co-dispatch exemption under Review Scope and Scoring below. |

Read each Ticket's goal, acceptance criteria and comments (`Ticket:` or both URLs in `Tickets:`) via `read_issue`
([Issue Reads](../dispatch-reference.md#ticket-selection-branches)).
Verify that `git rev-parse HEAD` matches `head SHA`, then read `git diff <base SHA>..<head SHA>`.
Return `[Blocking]` with the concrete reason if the checkout is wrong, the SHAs are equal, or the diff is empty.

## Review Scope and Severity

- **R1.** Check each acceptance criterion. Look for logic bugs, races, contract breaks, edits outside scope,
  duplicate implementations bypassing an existing interface, and unnecessary code. Also flag debug leftovers and
  restatement comments newly introduced by this diff (applying in both `standard-dual` and `degraded-single`). Check
  the purpose and coverage of new tests and whether an oversized PR is necessary or can be split without losing value.
  Mark `[Blocking]` a diff that delivers two outcomes the user could accept separately, whatever the Ticket
  says, and name both (unless explicit user single-delivery authorization or a valid Brief `Joint Delivery:`
  authorization for those exact 2 co-dispatched Tickets already covers both outcomes — never exempting intra-Ticket
  bundling, an unapproved third outcome, quality defects or out-of-scope edits). An
  Integration Branch closeout PR is exempt. Tower may overrule an erroneous split-Ticket block after diff inspection
  under [Split-Ticket Overrule](../pr-closeout-exceptions.md#split-ticket-overrule), preserving the Reviewer's
  original report verbatim and recomputing only that finding's deduction and cap.

  Only when the target repository's root docs declare progressive disclosure or single-source constraints,
  check whether the diff writes low-frequency details back into an entry file or duplicates an existing
  single-source rule across docs; skip this check otherwise. Apply the existing severity bar: use `[Blocking]`
  only with a concrete triggering path and observable consequence (such as conflicting dual sources of truth),
  and `[Suggestion]` for other structural bloat.
- **R2 or `R2-closeout`.** Recheck only the open IDs and defects introduced since the prior round. Keep original IDs.
- **`[Blocking]`.** Show the supported path, triggering input and observable consequence. Also flag edits outside
  scope, unauthorized one-off acceptance tests, confirmed test quota breaches, or unnecessarily large PRs that
  must be split. Missing new tests, minor overhead, out-of-scope assumptions and unrequested compatibility alone
  do not block.
- **`[Excessive Defense]`.** Identify new validation, fallbacks, retries or null checks without real triggers,
  and tests that duplicate coverage or lock implementation details. Cite the existing coverage or show what
  implementation detail the test locks. Follow the
  [boundary guidance](../vendor/pstack/principle-boundary-discipline/REFERENCE.md) to distinguish external inputs
  from narrowed internal types.
- **`[Suggestion]`.** Use for other improvements.

Mark each finding `In scope: yes` if the issue comes from this diff, or `In scope: no` for pre-existing behavior
outside the diff.

## Scoring (1–10)

Code quality determines `quality_score`; line and test budgets set `SCORE_CAP` and hard blocks only (short diffs
earn no automatic high score, and `≤ 350` lines is not required for `9–10/10`). Run the
[PR budget script](../../scripts/check-pr-budget.sh) on the reviewed SHA pair (`repo`, `base_sha`, `head_sha`) for
size, deletion rules and authorization exceptions:

```sh
"<skill-dir>/scripts/check-pr-budget.sh" --repo "$repo" --mode trial "$base_sha" "$head_sha"
```

Add `--allow-tests` only if the Dispatch Brief's base and authorization field explicitly contains
`Test-infra Ticket: tests allowed` (covering test-infrastructure Tickets and user-approved batch integration test
Tickets; `OVER_1000_MUST_SPLIT` still applies). Pass `--confirm-necessary` only if Tower has already authorized it
in the review inputs, and `--integration-closeout` only for the full Integration Branch closeout diff per
[PR Operations](../pr-ops.md). Read `VERDICT`, `SCORE_CAP` and any `WARN` field. Supply static Evidence for items
requiring judgment, including whether an oversized change can be split into independent deliveries without loss.
Check authorization for one-off acceptance tests even within quota. When `WARN_TEST_QUOTA` triggers, mark
`[Blocking]` if the added tests are one-off acceptance scripts or lock implementation details; otherwise allow
verified contract tests up to `SCORE_CAP`.

### Four-Dimension Quality Rubric (10 Points Total)

Start each dimension at full weight (`3 + 3 + 2 + 2 = 10`). Deduct only for `In scope: yes` findings (`In scope: no`
deducts `0`), tying every deduction to a concrete `finding ID` and `file:line` (zero in-scope findings yields
`quality_score = 10` before caps):

1. **Correctness & Contract (`0–3`).** Acceptance criteria satisfaction, logic, concurrency/races, state and error
   invariants, scope compliance, and contract test integrity.
2. **Big-Picture & Architectural Fit (`0–3`).** Alignment with repository architecture and domain invariants, single
   source of truth, cross-caller locality, and clean seam placement rather than local patches or workarounds.
3. **Interface & Abstraction Quality (`0–2`).** Deep modules behind small, clear interfaces; sound types and error
   modes; no shallow pass-through wrappers, ugly parameter sprawl, or speculative single-adapter seams.
4. **Restraint & Maintainability (`0–2`).** Single-outcome cohesion, minimal churn, clear maintainability, and zero
   `Excessive Defense`, dead code, or one-off/implementation-locking tests.

- **Deductions.** Floor each dimension at `0`. Deduct `-1` for a localized `[Suggestion]` or `[Excessive Defense]`;
  `-2` for a substantive multi-site flaw, leaky/ugly interface, architectural workaround, or `[Blocking]` defect;
  and `-3` (on `0–3` dimensions) for a broken contract, missed criterion, or severe architectural violation. Every
  deduction must cite an in-scope `finding ID` and `file:line`; deduct across multiple dimensions for one finding
  only when it causes distinct observable harm in each.
- **Blockers, splittable diffs and final score.** Let `quality_score = max(1, sum)`. Any open in-scope `[Blocking]`
  finding caps `quality_score` at `≤ 6`. If a diff bundles separable outcomes or can be split into independent
  deliveries without loss (outside the authorized 2-Ticket Co-dispatch exemption in Review Scope above), supply static
  Evidence, mark `[Blocking]`, and cap `quality_score` at `≤ 6` (`≤ 4` for splittable `> 1000`-line PRs); indivisible
  diffs take no size deduction or `[Blocking]` from line count alone. Under `WARN_500_SPLIT_CHECK` (`501–1000` lines),
  an authorized Co-dispatch PR keeps that exemption and is scored on code quality under the script's `8/10`
  `SCORE_CAP` so clean joint diffs clear `≥ 7/10` for Tower discretionary release (above `1000` lines, Co-dispatch has
  no exemption and still blocks for silent De-bundle).
  Emit one `Score: <1–10>/10` computed as `min(quality_score, SCORE_CAP)` from the script output (budget ceiling
  tiers and post-review ceiling rulings on `(merge_base, head)` are governed by
  [PR Budget](../pr-budget.md)). Release requires `≥ 7/10` per route with zero open in-scope
  `[Blocking]` findings.

## Review Report

In R1 assign sequential IDs with the route prefix, such as `A1` and `A2`. The Coder uses these IDs for the
Review Tally and Rejection List. State your self-reported model name and the reviewed SHA in every round.
The Coder shortens that name only in outbound content, as [Model Names](../outbound.md) describes.
In the `Score:` rationale, briefly list the four dimension scores, any `finding ID` (`file:line`) deductions,
`quality_score`, and the applied `SCORE_CAP` ceiling.

```text
Model: <self-reported model name>
Reviewed SHA: <head SHA>
Round: <R1, R2 or R2-closeout>
<prefix>1 [Blocking|Excessive Defense|Suggestion] <file>:<line> In scope: <yes|no>
  <issue, trigger or Evidence in two or three sentences>
Score: <1–10>/10 (Quality <1–10>/10: Correctness <0–3>/3, Architecture <0–3>/3, Interface <0–2>/2, Restraint <0–2>/2 [<ID file:line -n, ... or none>]; cap <1–10>/10 — <summary>)
Verdict: <Pass or Blocked with finding IDs>
```

In R2 and `R2-closeout`, report `<ID>: Resolved` or `<ID>: Unresolved (<reason>)` for each assigned ID and continue
numbering for new incremental findings. Rerun the budget check at `head SHA`, restore points for `Resolved`
findings, deduct only for `Unresolved` or new `In scope: yes` IDs (`file:line`), and emit the updated `Score` and
`Verdict`.
