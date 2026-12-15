# Train Closeout, Release and Environment Cleanup

Use [PR language](pr-ops.md#1-pr-writing-formal-prs-and-public-comments), user language for releases and
[takeover preflight](pr-takeover.md) for takeovers.

## Adjudication

- Before ruling, read `git diff` or files in context. Cite `head:path:line` (`<sha>:path:line` for deletions,
  head check evidence for CI exceptions). For > ~300 lines, Tower may delegate read-only extraction per
  [Large-Diff Evidence](pr-closeout-exceptions.md#large-diff-evidence), retaining authority and limits.
- Allow extra reads (keep Board `Allowed Files`), collision-free edit expansions per
  [Scope Audit](pr-closeout-exceptions.md#scope-audit) (unchanged criteria/visuals; update
  Board/Sweeper). Backend/build expansion needs full gate and isolated resources; recheck collisions on out-of-scope
  root causes if no product ruling is needed.
- Resolve UI/reuse/review disputes against repo docs. Use `Lightweight Check` for qualifying tweaks,
  [Split-Ticket Overrule](pr-closeout-exceptions.md#split-ticket-overrule) only with code counter-evidence, and
  [Brief Amendment](roles/coder-exceptions.md#single-slot-brief-amendment) for visual upgrades.
- Follow [R2 Closeout Fix](pr-closeout-exceptions.md#r2-closeout-fix) on R2 freezes,
  [Investigation Closeout](pr-closeout-exceptions.md#investigation-closeout) on debug-first reports, user-approved
  [Supersede](pr-closeout-exceptions.md#supersede) on bundled/wrong/`[Ticket Flaw]` Tickets, and
  [De-bundle](pr-closeout-exceptions.md#de-bundle) on Co-dispatch failures or visual withdrawals.
- Escalate product disputes, `[Ticket Flaw]`, multi-Ticket scope, conflicting criteria, two failed gate repairs, low
  scores, budget blocks and unresolved post-review issues to the user.

## Closeout Checks

- **Code Train report readback.** Routine green releases may use the compact summary or delta update plus Tower's
  independent budget, outbound and CI checks. On Code Train `Pull Reports`, visible/visual changes, non-`PASS` or
  `WARN=` budgets, any route `< 8/10`, rejections/overrules, or `partial` criteria, read the Train thread via
  [Readback Lookup](roles/coder-closeout.md#readback-lookup); queue `[Report Request]` and hold release if no exact
  match exists.
- **Every PR.** Using Tower's own [scope](pr-closeout-exceptions.md#scope-audit), fetched base and live head, run

  ```sh
  "<skill-dir>/scripts/check-closeout.py" --repo <repo> --pr <URL> --base-name <branch> --reviewed-sha <SHA> --allow <path> --exclude <path-or-none> [flags] <base> <head>
  ```

  Repeat paths individually. Log scope, enforced [PR Budget](pr-budget.md) and [history scan](outbound.md) on Board.
  Require exit 0 and adjudicate warnings. Use `--budget-ruling VERDICT MERGE_BASE HEAD` only for recorded
  PR Budget exceptions. Offline `--skip-gh` never releases. A unique merge-base does not clear file overlap,
  shared contracts, branch protection or `DIRTY`
  ([base checks](pr-ops.md#2-base-and-integration-branches)). Rerun on endpoint changes.
- **Tickets.** From Brief `Ticket:` or `Tickets:`, pass `--ticket N` per member (two with `--co-dispatch`).
  Link each member Ticket individually with `link_issue`. Use `--integration-child` for Refs, `--integration-closeout`
  for all retained child Tickets, or omit Tickets only for `--deletion-only` or ticketless takeover (`--ticketless`).
  Return [link](pr-ops.md#ticket-links) mismatches to the Train. Use only authorized flags.
- **Review.** Require the exact reviewed head. For verified exceptions only, append every
  `--post-review KIND FROM TO EVIDENCE` in order from the original reviewed SHA to head. Check the entire
  [delta chain](roles/coder-closeout.md#readback-lookup) and each ruling. Cite verified Excessive Defense deletion
  (`defense`), [Lightweight Check](roles/coder-lightweight-check.md) with cumulative anchor checks (`lightweight`),
  or approved recheck (`r2-closeout`). For [clean rebase](pr-ops-branches-recovery.md#base-divergence-and-rebase)
  use `sync` with `OLD_BASE..NEW_BASE` as evidence. Use full SHAs.
- **Code Train.** Verify gates, Evidence, sanitization and any montages/after-images. On Lightweight Checks with
  non-green remote CI, run the final gate once. Require two eligible distinct-family routes for `standard-dual`,
  one for explicit `degraded-single`, each ≥7/10 after overrules.
  Zero open in-scope blockers may remain after any recorded
  [Split-Ticket Overrule](pr-closeout-exceptions.md#split-ticket-overrule).
- **Read-only Train.** Archive after all questions are answered.
- **Sweeper.** If no deletions, verify clean and archive. Else require independent initial verification,
  [actual-base self-check](roles/sweeper-execute.md) and full gate. Refresh exclusions,
  recompute [Retention Cascade](roles/sweeper-scan.md#retention-cascade) and verify the diff stays within it
  at `--reviewed-sha`. Pass `--deletion-only --sweep-base <actual-base-SHA>`. Record in Project
  Ledger, check remote state and present for user release.
- **Runner Train.** Verify `Executed SHA` (or pinned digest) matches `Code Ref`, durable `Artifact Storage` exists
  outside checkout, no code edits/PR occurred, and `Resource Release` passes before releasing `Resource Lock`,
  archiving and cleanup. On `Resource Release: FAILED (FROZEN_DIRTY)`, keep the lock held and Train visible (do not
  archive) and escalate cleanup to the user.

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
  Read each Ticket with `read_issue` per [Issue Reads](dispatch-reference.md#ticket-selection-branches).
  Report any whose `state.category` differs from `closed` on default or `open` on an Integration Branch.
  Archive and clean up at the merged head. Watch open PRs and report failures/head changes
  ([Rate Limits](pr-ops-branches-recovery.md#rate-limits-and-disconnects)). On a visual Co-dispatch PR, if the user
  approves `#A` and withdraws `#B`, run [De-bundle](pr-closeout-exceptions.md#de-bundle).

## Environment Cleanup

Verify archived Train and isolated subagent `worktreePath` and `branch` via `t3_thread_read`.
`t3_worktree_status` and `t3_worktree_list` are optional discovery aids only: they omit detached worktrees and prove
neither primary-root first-entry order nor clean/dirty state. Use `git worktree list --porcelain` and verified deletion
as the sole source of truth. Skip its primary root and cwd. Preserve and report worktrees
with uncertain ownership or remaining work. Reclaim only temp subagents on takeover.
For a `Runner Train`, reclaim only its isolated read-only run checkout after verified resource release; never delete
the primary project root or external `Artifact Storage` directories.

- Require empty, successful `git -C <worktreePath> status --porcelain -uall` before
  `git -C <primary-repo-root> worktree remove -- <worktreePath>`. On changes or errors, retain and report.
- After verified removal, use `git branch -D <branch>` for a nonempty branch outside default and active
  Integration Branches. Run `git push origin --delete <branch>` only for a verified same-repo merged PR branch.
  Finish with `git fetch --prune origin`.
