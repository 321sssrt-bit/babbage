# Train Closeout, Release and Environment Cleanup

Use [PR language](pr-ops.md#1-pr-writing-formal-prs-and-public-comments), user language for releases and
[takeover preflight](pr-takeover.md) for takeovers.

## Adjudication

- Before ruling — and on any user challenge or anomaly, following [First-hand verification](../SKILL.md#babbage)
  (unrestricted by pre-dispatch [Dispatch Boundaries](dispatch-reference.md#dispatch-boundaries)) — read `git diff` or
  files in context; cite `head:path:line` (`<sha>:path:line` for deletions, head check evidence for CI exceptions).
  For > ~300 lines, delegate read-only extraction per
  [Large-Diff Evidence](pr-closeout-exceptions.md#large-diff-evidence), retaining authority/limits.
- Allow extra reads (keep Board `Allowed Files`) and collision-free edit expansions per
  [Scope Audit](pr-closeout-exceptions.md#scope-audit) (unchanged criteria/visuals; update Board/Sweeper).
  Update expanded gates per [Targeted Gates](dispatch-reference.md#targeted-gate-selection) and check isolated
  resources; recheck collisions on out-of-scope root causes if no product ruling is needed.
- Resolve UI/reuse/review disputes against repo docs. Use `Lightweight Check` for qualifying tweaks,
  [Split-Ticket Overrule](pr-closeout-exceptions.md#split-ticket-overrule) for code-fact rulings,
  [R2 Closeout Fix](pr-closeout-exceptions.md#r2-closeout-fix) on deterministic in-scope R2 freezes,
  [Baseline Failure Isolation](pr-closeout-exceptions.md#baseline-failure-isolation) for confirmed unrelated
  pre-existing test failures, [Investigation Closeout](pr-closeout-exceptions.md#investigation-closeout),
  [Brief Amendment](roles/coder-exceptions.md#single-slot-brief-amendment) and
  [Supersede](pr-closeout-exceptions.md#supersede).
- Escalate **only** across [User-Decision Boundary](../SKILL.md#user-decision-boundary); decide other reversible
  engineering matters in authorized `Continuous Advance`, log non-trivial rulings in the Decision Ledger
  (`handover-state.py append`) and report afterward.

## Closeout Checks

- **Code Train readback.** Routine green releases may use compact/delta reports plus Tower's budget, outbound and CI
  checks. On `Pull Reports`, visible/visual changes, non-`PASS`/`WARN=` budgets, any route `< 8/10`,
  rejections/overrules or `partial` criteria, use [Readback Lookup](roles/coder-closeout.md#readback-lookup); queue
  `[Report Request]` and hold release if unmatched.
- **Every PR.** Using Tower's own [scope](pr-closeout-exceptions.md#scope-audit), fetched base and live head, run

  ```sh
  "<skill-dir>/scripts/check-closeout.py" --repo <repo> --pr <URL> --base-name <branch> --reviewed-sha <SHA> --allow <path> --exclude <path-or-none> [flags] <base> <head>
  ```

  Repeat paths individually; log scope, enforced [PR Budget](pr-budget.md) and [history scan](outbound.md) on Board.
  Require exit 0 and adjudicate warnings (`--budget-ruling VERDICT MERGE_BASE HEAD` only for recorded exceptions;
  offline `--skip-gh` never releases). Unique merge-base does not clear file overlap, shared contracts, branch
  protection or `DIRTY` ([base checks](pr-ops.md#2-base-and-integration-branches)). Rerun on endpoint changes.
- **Tickets.** From Brief `Ticket:`, pass `--ticket N` and `link_issue`. Use `--integration-child` for Refs,
  `--integration-closeout` with `--ticket N` per retained child (link each), or omit only for `--deletion-only` /
  `--ticketless`. Return [link](pr-ops.md#ticket-links) mismatches to the Train; use only authorized flags.
- **Review.** Require exact reviewed head. For verified exceptions only, append each
  `--post-review KIND FROM TO EVIDENCE` (full SHAs) in order from original reviewed SHA to head; check the full
  [delta chain](roles/coder-closeout.md#readback-lookup) and rulings: verified Excessive Defense deletion (`defense`),
  [Lightweight Check](roles/coder-lightweight-check.md) with cumulative anchor checks (`lightweight`), approved
  recheck (`r2-closeout`), or [clean rebase](pr-ops-branches-recovery.md#base-divergence-and-rebase) (`sync`,
  `OLD_BASE..NEW_BASE`).
- **Code Train.** Verify gates, Evidence, sanitization and montages/after-images; run Final Gate once on Lightweight
  Checks with non-green remote CI. Require two distinct-family routes (`standard-dual`) or one for explicit
  `degraded-single`, each ≥7/10 after overrules, and zero open in-scope blockers after any recorded
  [Split-Ticket Overrule](pr-closeout-exceptions.md#split-ticket-overrule).
- **Read-only Train.** Archive after answering all questions.
- **Sweeper.** If no deletions, verify clean and archive. Else require independent initial verification,
  [actual-base self-check](roles/sweeper-execute.md) and full gate; refresh exclusions, recompute
  [Retention Cascade](roles/sweeper-scan.md#retention-cascade) and verify the diff stays within it at `--reviewed-sha`.
  Pass `--deletion-only --sweep-base <actual-base-SHA>`, log in Project Ledger, check remote state and present for user
  release.
- **Runner Train.** Verify `Executed SHA` (or pinned digest) matches `Code Ref`, durable `Artifact Storage` exists
  outside checkout, no code edits/PR occurred and `Resource Release` passes before releasing `Resource Lock`, archiving
  and cleanup. On `Resource Release: FAILED (FROZEN_DIRTY)`, hold the lock, keep Train visible and escalate to the user.

## Release

- Require explicit user release for Visual Track and visible changes except qualifying
  [Partial Visual Tickets](pr-ops-branches-recovery.md#partial-visual-tickets) on an Integration Branch under
  `standard-dual`, also for Sweepers, taken-over PRs and Integration Branch closeouts after
  [Seam Review](pr-ops-branches-recovery.md#integration-branches) and checks. Present montages for human review.
  `PR-only Brake`, `Stopped` or halting alerts also require user release.
  Sweeper selection only authorizes PR creation. Reverify and re-present on head change (release pins SHA).
- Only Tower merges. In `Continuous Advance`, Tower may merge other dispatched Code Train PRs (incl. qualifying Partial
  Visual Tickets) after Closeout Checks and [PR Operations](pr-ops.md) §§2–3 pass.
  Recheck base and head first; merge with the repo's agreed merge method via `pull_request_merge` (`repository`,
  `number`, `expectedHeadSha`, `method`) with `auto` and `stack` explicitly disabled; use
  `gh pr merge <URL> --match-head-commit <sha>` only when a merge queue requires it.
- Read PR state and head via `pull_request_read` and verify branch ownership via GitHub
  (`isCrossRepository: false` or REST `head.repo.full_name == base.repo.full_name`) before deleting the remote branch.
  On GitHub-confirmed merge, before archive, run `handover-state.py record-merged` with
  [scope and generation](handover.md#2-outgoing-tower), `--pr-url`, `--head-sha`, `--train-thread-id`, `--merged-at`
  (GitHub UTC) and `--ticket` per Ticket (skip ticketless). Keep separate `#N` or cross-repo `owner/repo#N` in
  `Merged Batch Tickets` even on Integration Branches. On failure log inputs and retry only indexing, never merge.
  Read each Ticket with `read_issue` ([Issue Reads](dispatch-reference.md#ticket-selection-branches)) and report any
  whose `state.category` differs from `closed` (default) or `open` (Integration Branch). Archive and clean up at merged
  head; watch open PRs and report failures/head changes
  ([Rate Limits](pr-ops-branches-recovery.md#rate-limits-and-disconnects)).

## Environment Cleanup

Verify archived Train and isolated subagent `worktreePath` and `branch` via `t3_thread_read`.
`t3_worktree_status` / `t3_worktree_list` are discovery aids only (they omit detached worktrees and prove neither
primary-root order nor clean/dirty state); use `git worktree list --porcelain` and verified deletion as sole source of
truth. Skip primary root and cwd; preserve/report uncertain ownership or remaining work. Reclaim only temp subagents on
takeover. For `Runner Train`, reclaim only its isolated read-only run checkout after verified resource release — never
delete primary root or external `Artifact Storage`.

- Require empty, successful `git -C <worktreePath> status --porcelain -uall` before
  `git -C <primary-repo-root> worktree remove -- <worktreePath>` (retain and report on changes/errors).
- After verified removal, run `git branch -D <branch>` for a nonempty branch outside default and active Integration
  Branches, `git push origin --delete <branch>` only for a verified same-repo merged PR branch, and
  `git fetch --prune origin`.
