# Train Closeout, Release and Environment Cleanup

Tower processes Train reports, verifies release and reclaims worktrees here. Follow
[PR Operations](pr-ops.md#1-pr-writing-formal-prs-and-public-comments) for language, user's language for release
presentations, and [takeover preflight](pr-takeover.md) for takeovers.

## Adjudication

- **Mandatory diff inspection.** For adjudication, read the actual `git diff` (or target files at that commit)
  and relevant context before ruling. Cite concrete evidence (`head:path:line` for added/modified/inspected
  lines; `<sha>:path:line` for deletions; head check evidence for remote CI exceptions) — never rule from a Train
  summary or unverified citations. For diffs > ~300 lines, Tower may delegate read-only fact extraction per
  [Large-Diff Evidence](pr-closeout-exceptions.md#large-diff-evidence), retaining final authority and all limits below.
- Tower may approve extra read-only investigation or collision-free supporting files with unchanged criteria/visuals
  (updating Sweeper exclusions). Backend/build expansion needs the full PR gate and isolated resources. For an in-Ticket
  root cause outside initial scope, recheck collisions and proceed only if no product decision is needed.
- Resolve UI, reuse and review disputes against repo spec, design and root docs. Use `Lightweight Check` for
  qualifying tweaks and [Split-Ticket Overrule](pr-closeout-exceptions.md#split-ticket-overrule) for split errors.
  For approved visual upgrades, use a [Brief Amendment](roles/coder-exceptions.md#single-slot-brief-amendment).
- For an R2 freeze, follow [R2 Closeout Fix](pr-closeout-exceptions.md#r2-closeout-fix).
- Escalate design/product disputes, multi-Ticket scope, conflicting criteria, two failed gate repairs, low scores,
  budget blocks and unresolved post-review issues to the user.
- For a debug-first report with no fix, follow
  [Investigation Closeout](pr-closeout-exceptions.md#investigation-closeout).
- For bundled/wrong published Tickets before merge, follow [Supersede](pr-closeout-exceptions.md#supersede). For
  Co-dispatch conflicts, R2 freezes, `> 1000`-line blocks or visual single-Ticket withdrawals, follow
  [De-bundle](pr-closeout-exceptions.md#de-bundle).

## Closeout Checks

- **Code Train compliance.** Verify scope, gates, head SHA, Evidence and sanitization. Run the fresh
  [outbound history scan](outbound.md#source-and-history-outbound-scan) for `<base> <head>` and require exit 0.
  On a Lightweight Check with non-green remote checks, run the final gate once. On visible changes, verify
  montages and addition after-images.
- **Code Train PR budget.** Before checking reviews/scores, rerun
  `"<skill-dir>/scripts/check-pr-budget.sh" --repo <repo> --mode enforce <base> <head>` (`--allow-tests` only if
  Brief-authorized), record the audit line on the In-Flight Board, and proceed on exit 0 `VERDICT=PASS`; else follow
  [PR Budget](pr-budget.md).
- **Code Train review.** `standard-dual` requires two eligible distinct-family reviews. Explicit `degraded-single`
  allows one. Zero open in-scope blockers may remain after any recorded
  [Split-Ticket Overrule](pr-closeout-exceptions.md#split-ticket-overrule). Allow only verified Excessive Defense
  deletions, [clean sync-only rebases](pr-ops-branches-recovery.md#base-divergence-and-rebase) or qualifying
  Lightweight Check edits after review. `R2-closeout` covers the approved fix SHA. Require ≥7/10 per route at its
  final score, recomputed after any overrule.
- **Ticket link.** Check implementation PRs whose current Brief has `Ticket:` or `Tickets:` (Integration Branch
  closeout, Sweeper and ticketless takeover PRs exempt). Link each member Ticket individually with `link_issue`. Run
  this command (`pull_request_read` omits `closingIssuesReferences`) against the current Brief (never the Train's
  report):

  ```sh
  gh pr view <URL> --json baseRefName,body,closingIssuesReferences -q '[.body | splits("\r?\n")] as $l |
    [.baseRefName, ($l | map(select(test("^(Closes|Refs) #[0-9]+$"))) | sort_by(capture("#(?<n>[0-9]+)").n | tonumber)),
    ($l | map(select(test("(?i)\\b(close[sd]?|fix(e[sd])?|resolve[sd]?)\\b:?\\s+(\\S*#|https?://\\S+/issues/)[0-9]+\\b"))) | length),
    ([.closingIssuesReferences[].number] | sort)] | tojson'
  ```

  Take sorted unique Ticket numbers `N = [<n1>, ...]` from `Ticket:` (1) or `Tickets:` (2) and `<base>` from PR Base.
  Default branch needs exact set match `["<base>",["Closes #<n1>",...],|N|,N]`; Integration Branch needs output
  starting `["<base>",["Refs #<n1>",...],0,` (zero closing keywords). Block mismatches and return to the Train; rule
  unauthorized multi-Ticket PRs under [Adjudication](#adjudication).
- **Read-only Train.** Archive once it answers all listed questions.
- **Sweeper.** If no deletions, verify a clean worktree before archiving and cleanup. For a PR, verify actual base and
  head, require zero additions on every `git diff --numstat <actual-base>..<head-sha>` row, refresh exclusions,
  recompute the selected set under [Retention Cascade](roles/sweeper-scan.md#retention-cascade) and verify the diff
  stays within it. Verify the full gate, initial and actual-base reviews (`Sweeper Verifier` per
  [Routing Rules](routing.md)) and [Outbound Sanitization](outbound.md). Record in Project Ledger as authorized, check
  remote state and present for user release.
- **Runner Train.** Verify `Executed SHA` (or pinned digest) matches `Code Ref`, durable `Artifact Storage` paths exist
  outside the checkout, no code edits or PR occurred, and `Resource Release` is verified before releasing the
  `Resource Lock`, archiving and cleaning up. On `Resource Release: FAILED (FROZEN_DIRTY)`, keep the lock held and
  Train visible (do not archive) and escalate cleanup to the user.

## Release

- Require explicit user release for Visual Track and visible-change Code Trains — except qualifying
  [Partial Visual Tickets](pr-ops-branches-recovery.md#partial-visual-tickets) on an Integration Branch under
  `standard-dual` — plus Sweepers, taken-over PRs and Integration Branch closeouts (after
  [Seam Review](pr-ops-branches-recovery.md#integration-branches) and closeout checks pass). Present montages for
  human visual review. `PR-only Brake`, `Stopped` or halting alerts also need human release, e.g. `Release #<PR>@<sha>`.
  Sweeper selection authorizes PR creation only. User release pins head SHA; reverify and re-present if it moves.
- During `Continuous Advance`, Tower may directly merge other dispatched Code Train PRs — incl. qualifying Partial
  Visual Tickets — after Closeout Checks and sections 2–3 of [PR Operations](pr-ops.md) pass. Only Tower merges.
  Recheck base and head first; merge with the repo's agreed merge method via `pull_request_merge` (`repository`,
  `number`, `expectedHeadSha`, `method`) with `auto` and `stack` explicitly disabled (never `auto: true` or
  `stack: true`, preventing unreviewed later pushes or other layers); use
  `gh pr merge <URL> --match-head-commit <sha>` only when a merge queue requires it.
- Read PR state and head via `pull_request_read` and verify branch ownership via GitHub
  (`isCrossRepository: false` or REST `head.repo.full_name == base.repo.full_name`) before deleting the remote branch.
  After merge, read each Ticket with `read_issue` per [Issue Reads](dispatch-reference.md#ticket-selection-branches).
  Report any whose `state.category` differs from `closed` on default or `open` on an Integration Branch.
  Archive and clean up at the expected merged head. Watch open PRs and report failures or head changes
  ([Rate Limits and Disconnects](pr-ops-branches-recovery.md#rate-limits-and-disconnects)). On a visual Co-dispatch PR,
  if the user approves `#A` and withdraws `#B`, run [De-bundle](pr-closeout-exceptions.md#de-bundle).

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
