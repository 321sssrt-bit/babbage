# Coder Exceptions and Escalations

On-demand exception reference for [Coder Role](coder.md). Read only when hitting a scope expansion, visible-change
upgrade, review deadlock, repeated gate failure, post-gate behavior change, `[Tower Closeout Approval]`,
conflicting/bundled Ticket, or controlled Co-dispatch / De-bundle.

## Scope Expansion and Visible Changes

Triggered from [Coder Boundaries](coder.md#boundaries), item 1:

- **Unlisted files.** Report the path and reason to Tower. After approval, add the path to the allowed list and
  notify reviewers.
- **Unauthorized visible change.** Stop and report even when the edit is inside the allowed list whenever a visible
  change is not already authorized by the Track or Dispatch Brief. On approval, switch to the visual workflow,
  including `Viewer: Baseline Screenshot` at `base SHA` and
  `Viewer: Visual Review` in [Workflow step 3](coder.md#3-pr-budget-and-final-gate).
- **High-impact expansion.** If an approved expansion reaches backend code, databases or migrations, API
  contracts, shared schemas, public snapshots or generated artifacts, gateways, or deploy or build configuration,
  use the full repository PR gate as the Final Gate.
- **Isolated resources.** Use only the added isolated resources specified in Tower's approval.

## Review and Gate Escalations

Triggered from [Coder Boundaries](coder.md#boundaries), item 3 and
[Workflow step 3](coder.md#3-pr-budget-and-final-gate):

- **Freeze and report.** When a Boundary 3 freeze applies, freeze the diff and report outstanding findings, the
  final error lines and your rebuttal or ruled-out hypotheses to Tower per
  [Common Role Discipline](common-discipline.md#top-level-trains). Add any finding still open after R2 to the
  Rejection List.
- **Behavior change with one review round left.** If a post-Final-Gate or post-PR fix changes control flow, state
  or a contract after only one review round, use the remaining round for an incremental review by the original
  review routes.
- **`[Tower Closeout Approval]`.** Make only the approved in-scope mechanical fix of at most 50 lines (51+
  ineligible), pass the Iteration Check, and commit. Send one `R2-closeout` recheck to the original blocking route
  and update its final score. Freeze and hand back to the user if a blocker remains open or any route scores ≤ 6/10.

## Conflicting or Bundled Tickets

Triggered from [Coder Boundaries](coder.md#boundaries), item 4:

- **Acceptance conflict or discrepancy.** When acceptance criteria conflict with observed behavior or a blocker
  comment identifies a discrepancy, report the conflict and your recommendation to Tower.
- **R1 blocks two separately acceptable outcomes.** Drop any outcome outside the Ticket and continue. If the diff
  forms a single cohesive engineering closure (or is covered by explicit user single-delivery authorization), or if
  the Ticket itself bundles both outcomes or is wrong, freeze the diff and report to Tower without cutting criteria
  or starting R2.
- **Resuming.** Resume after Tower sends its engineering ruling (such as a
  [Split-Ticket Overrule](../pr-closeout-exceptions.md#split-ticket-overrule) or pure-engineering
  [Supersede](../pr-closeout-exceptions.md#supersede)) or relays the user's decision. Share that ruling with Review,
  and preserve the original review report verbatim when a split-Ticket block is overruled.

## Joint Co-dispatch Execution

Triggered when the Dispatch Brief uses `Tickets:` (2 unique Issue URLs) with `- Joint Delivery:` under
[Dispatch Brief Template](../ticket-template.md#code-train):

- **Joint execution.** Read both member Tickets via `read_issue`
  ([Issue Reads](../dispatch-reference.md#ticket-selection-branches)), implement both in the single worktree within
  `Allowed Files:`, and verify each Ticket's acceptance criteria separately.
- **Review and Viewer inputs.** Pass both Issue URLs and the `- Joint Delivery:` authorization line to every
  [Reviewer](reviewer.md) route so reviewers check each Ticket and their interaction without blocking the authorized
  2-Ticket pairing. On a visual Co-dispatch Train, pass both Tickets' visible changes to [Viewer](viewer.md) so the
  unified comparison montages and report list actual visible changes per Ticket.
- **PR budget (`501–1000` vs `> 1000`).** On `WARN_500_SPLIT_CHECK` (`501–1000` lines), keep the joint diff intact and
  record the budget output line and `Joint Delivery` pairing in [Closeout Report](coder-closeout.md#closeout-report).
  On `OVER_1000_MUST_SPLIT` or `OVER_1000_NECESSITY_CHECK`, freeze the diff and report to Tower for silent
  [De-bundle](../pr-closeout-exceptions.md#de-bundle) (Co-dispatch carries no `> 1000`-line exemption).
- **Ticket links and Evidence.** Write one `Closes #<n>` line per member Ticket for a default-branch PR, or one
  `Refs #<n>` line per member Ticket for an Integration Branch PR per [Ticket Links](../pr-ops.md#ticket-links). Group
  concrete acceptance Evidence per Ticket in the PR body and Closeout Report.
- **De-bundle narrow-down.** If Tower sends a single-Ticket replacement Brief dropping `#B` and retaining `#A`, strip
  every code, test and doc change belonging solely to `#B` (never merely delete `Closes #B` or `Refs #B` while leaving
  `#B`'s changes in the diff), pass the Iteration Check, commit and restart Review at **R1** against `#A` (after
  [Outbound Check](../outbound.md), relink an existing PR to `#A` only via `pull_request_update`, or open the
  single-Ticket PR via `pull_request_create` only after the fresh pass if no PR exists yet).
