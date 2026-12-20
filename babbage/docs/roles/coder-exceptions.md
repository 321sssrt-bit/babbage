# Coder Exceptions and Escalations

On-demand exception reference for [Coder Role](coder.md). Read only when hitting a scope expansion, visible-change
upgrade, batch-test production defect, delegate failure, Brief amendment, degraded-single review, finding rejection,
review deadlock, repeated gate failure, post-gate behavior change, `[Tower Closeout Approval]`, conflicting/bundled
Ticket or `- Direct Final Gate:`.

## Scope Expansion and Visible Changes

Triggered from [Coder Boundaries](coder.md#boundaries), item 1:

- **Unlisted files.** Report the path and reason to Tower. After approval (never overriding active `Exclusions`), add
  the path to the allowed list and notify reviewers. If the Ticket's premises hold and only a supporting path is
  missing, use scope expansion rather than freezing as a Ticket flaw.
- **Unauthorized visible change.** Stop and report even when the edit is inside the allowed list whenever a visible
  change is not already authorized by the Track or Dispatch Brief. On approval, switch to the visual workflow,
  using the approved capture inputs and the Viewer slots under
  [Single-Slot Brief Amendment](#single-slot-brief-amendment) if they are missing.
- **Gate impact expansion.** When an approved scope expansion reaches additional packages, modules or build/contract
  files, update the Final Gate under the scope-expansion rule in
  [Targeted Gate Selection](../dispatch-reference.md#targeted-gate-selection) rather than mechanically switching to the
  full repository PR gate.
- **Isolated resources.** Use only the added isolated resources specified in Tower's approval.
- **Batch integration test Tickets.** Verify seams in allowed test files only; freeze and report prerequisite
  production defects without editing their production code.

## Single-Slot Brief Amendment

On delegate error or early settlement, follow [Runtime Provider Failure](../routing.md#runtime-provider-failure).
When the effective Brief has no eligible route for a slot, including when the slot is missing or permission blocks
dispatch, report to Tower with the slot, stage, attempt IDs if any, input SHA, review round and readback evidence.
Hold dependent work and preserve sibling work and completed reports. Transport errors and premature exits without
a substantive review consume no review round. Resume the same slot, round, finding IDs, base and review SHA.

1. **Tower authorizes.** After readback, resolve one eligible replacement under the provider failure rules above.
   An amended reviewer must qualify against the Train and the other reviewer, including any completed sibling.
   Send a separate `[Brief Amendment]` notice via `t3_thread_send` (`mode: "queue"`) to the existing Train.
   Each amendment block gives its ID, exact slot label and expected current binding (or absent), stage and pinned SHA
   (plus base and round for Review), reason and any attempt evidence, and one replacement model line in
   [Subagent Models format](../ticket-template.md#code-train). Use a stable `clientRequestId` for the whole notice
   (the amendment ID for one block). Record it on the In-Flight Board and confirm acknowledgement. Reuse the same
   message and key if delivery is uncertain.
2. **Coder applies.** Verify that the notice came from the current Tower and matches the pending slot, stage, SHA
   and binding. Treat a recorded amendment ID as already processed. Recheck any old attempt before dispatching
   the replacement. If a usable result arrived, retain it and report the amendment as unnecessary. For a stale or
   conflicting notice, hold the affected slot and report it. Overlay only that line in the effective
   `## Subagent Models`, acknowledge the applied ID and route in the Train thread, then use it for a new
   `delegate_task` on the same inputs. Valid slots are `Review A`, `Review B` when required by the Brief's mode,
   `Viewer: Baseline Screenshot`, `Viewer: Visual Review`, and `Gate Runner`. Keep applicable review and gate
   budgets, and retain all completed sibling scores, findings and SHAs. Record failed attempts and applied
   amendments with the [Closeout Report](coder-closeout.md#closeout-report).
3. **Visual upgrade.** Approve visible scope and record missing capture inputs and isolated resources under
   [Scope Expansion and Visible Changes](#scope-expansion-and-visible-changes). Mark `Visual Workflow: yes` on
   the In-Flight Board. Queue one notice with the scope approval and both single-slot Viewer amendment blocks.
   The Train validates and applies both blocks before resuming the visual workflow. For a newly added Visual Review,
   name the final gate stage and pin its SHA at dispatch if it is still unknown. Capture missing views at the baseline
   SHA from the Brief or approval, defaulting to `base SHA`. Run Visual Review at final `head SHA` per
   [Viewer](viewer.md).
   Carry forward completed reviews at their actual reviewed SHA and apply the ordinary review rules to any later
   diff. Hold release for the required visual evidence and [visual approval](../pr-closeout.md#release).

## Final Gate

With `- Direct Final Gate:` under `## Gates`, the Code Train runs even long gates directly in its own worktree
without a delegate. A missing route alone never authorizes direct execution. Follow the full
[Gate Runner procedure and report](gate-runner.md). Verify the pinned final HEAD and clean worktree first.
Stop on any verification failure. Run only the Brief's ordered commands (plus any Tower-approved gate amendment) with
only assigned isolated resources — never silently upgrade a targeted gate to a full-repository heavy or slow suite —
report every exit code and the last 30 lines of each failure, and shut down all processes you started even on failure.

## Review and Gate Escalations

Triggered from [Coder Boundaries](coder.md#boundaries), item 3, [Review](coder.md#2-review) and
[Workflow step 3](coder.md#3-pr-budget-and-final-gate):

- **Round scope and degraded mode.** Regular review rounds count across rebases, Lightweight Checks and Handovers.
  Under explicit `Review Mode: degraded-single`, dispatch one reviewer from a different Model Family than the Train.
- **Workaround limits and Rejection List items.** Avoid adding locks, caches, helpers or config merely to pass review
  (strip one-off tests or out-of-scope additions; never line-golf readability or drop contract tests). Retain an
  in-scope `[Excessive Defense]` only when an external input or real trigger justifies it, and log retained defenses,
  skipped scope/fallback `[Suggestion]`s and `In scope: no` items in the Rejection List with reasons.
- **Freeze and report.** When a Boundary 3 freeze applies, freeze the diff and report outstanding findings, the
  final error lines and your rebuttal or ruled-out hypotheses to Tower per
  [Common Role Discipline](common-discipline.md#top-level-trains). Add any finding still open after R2 to the
  Rejection List.
- **Behavior change with one review round left.** If a post-Final-Gate or post-PR fix changes control flow, state
  or a contract after only one review round, use the remaining round for an incremental review by the original
  review routes.
- **`[Tower Closeout Approval]`.** Apply the approved [R2 closeout fix](../pr-closeout-exceptions.md#r2-closeout-fix).
  Verify the diff stays within the approved deterministic, in-scope mechanical fix, pass the Iteration Check and
  commit. Send the prescribed `R2-closeout` recheck and record the score. Freeze and report to Tower if a blocker
  remains open or any route scores ≤ 6/10.

## Conflicting or Bundled Tickets

Triggered from [Coder Boundaries](coder.md#boundaries), item 4:

- **Invalidated premise / Ticket flaw (pre-edit or mid-work freeze).** Before editing — or immediately upon discovery
  while working — if real source code invalidates a Ticket's premise or the slice is too fragmented to close cleanly,
  **never write workarounds to force acceptance**. Freeze immediately (preserving any diff already written) and report
  to Tower using the shared evidentiary bar: **name which Ticket premise is refuted by which source `file:line`, and
  which acceptance criterion or declared interface following the Ticket would break**. If the goal can be finished
  cleanly within the Ticket's boundary (or only needs a supporting path via scope expansion), keep going instead of
  freezing.
- **Acceptance conflict or discrepancy.** When acceptance criteria conflict with observed behavior or a blocker
  comment identifies a discrepancy, report the conflict and your recommendation to Tower.
- **Reviewer `[Ticket Flaw]` or R1 split-Ticket block.** On any Reviewer `[Ticket Flaw]`, freeze immediately and report
  verbatim to Tower without starting R2. On an R1 split-Ticket block claiming `≥ 2` independently acceptable features:
  drop any feature outside the Ticket and continue; if the diff is a single cohesive outcome/refactor (or covered by
  explicit user single-delivery authorization), or if the Ticket itself bundles them or is wrong, freeze the diff and
  report to Tower without cutting criteria or starting R2.
- **Resuming.** Resume after Tower sends its engineering ruling (such as
  [Split-Ticket Overrule](../pr-closeout-exceptions.md#split-ticket-overrule), pure-engineering
  [Supersede](../pr-closeout-exceptions.md#supersede) or
  [Baseline Failure Isolation](../pr-closeout-exceptions.md#baseline-failure-isolation)) or relays a user decision
  (including a user-approved [Supersede](../pr-closeout-exceptions.md#supersede)). Share that ruling with Review, and
  preserve the original review report verbatim when a split-Ticket block is overruled.
