# Train Closeout, Release and Environment Cleanup

Tower processes Train reports, verifies release and reclaims worktrees here. Follow
[PR Operations](pr-ops.md#1-pr-writing-formal-prs-and-public-comments) for language, user's language for release
presentations, and [takeover preflight](pr-takeover.md) for takeovers.

## Adjudication

- **Mandatory diff inspection.** Before any adjudication ruling (granting `Tower Closeout Approval`, resolving
  review/bundled-Ticket disputes, or approving file expansion or release exceptions), read the actual `git diff` (or
  target files at that commit) and needed context. Cite concrete evidence (`head:path:line` for added/modified/inspected
  lines; `<sha>:path:line` for deletions; head check evidence for remote CI exceptions) — never rule from a Train
  summary or unverified citations. For diffs > ~300 lines, Tower may delegate read-only fact extraction per
  [Large-Diff Evidence](pr-closeout-exceptions.md#large-diff-evidence), retaining final authority and all limits below.
- Tower may approve extra read-only investigation or collision-free supporting files with unchanged criteria/visuals
  (updating Sweeper exclusions). Backend/build expansion needs the full PR gate and isolated resources. For an in-Ticket
  root cause outside initial scope, recheck collisions and proceed only if no product decision is needed.
- Resolve UI details, component reuse and review disputes against repo spec, design truth and root docs; mark
  qualifying tweaks `Lightweight Check`. Overrule erroneous split-Ticket blocks under
  [Split-Ticket Overrule](pr-closeout-exceptions.md#split-ticket-overrule).
- After R2, grant `Tower Closeout Approval` only for an undisputed, deterministic, in-scope fix of at most 50
  lines (51+ ineligible); size/test budget violations are ineligible. Authorize one fix and one `R2-closeout` on
  the original blocking route, update scores and send via `t3_thread_send` (`mode: "queue"`).
- Escalate design/product disputes, multi-Ticket scope, conflicting criteria, two failed gate repairs, low scores,
  budget blocks and unresolved post-review issues to the user.
- If irreproducible with a clean worktree and no commits, comment via `comment_on_issue` awaiting user confirmation to
  close after [Outbound Check](outbound.md), archive the Train and report.
- For bundled/wrong published Tickets before merge, follow [Supersede](pr-closeout-exceptions.md#supersede). For
  Co-dispatch conflicts, R2 freezes, `> 1000`-line blocks or visual single-Ticket withdrawals, follow
  [De-bundle](pr-closeout-exceptions.md#de-bundle).

## Closeout Checks

- **Code Train compliance.** Verify scope, passing gates, head SHA, Evidence, outbound sanitization and exit 0 from
  `"<skill-dir>/scripts/check-outbound.py" --repo <repo> --diff <base> <head>` ([Outbound Check](outbound.md)). On a
  Lightweight Check with non-green remote checks, run the final gate once. On visible changes, verify montages and
  addition after-images.
- **Code Train PR budget.** Before checking reviews/scores, rerun
  `"<skill-dir>/scripts/check-pr-budget.sh" --repo <repo> --mode enforce <base> <head>` (`--allow-tests` only if
  Brief-authorized), record the audit line on the In-Flight Board, and proceed on exit 0 `VERDICT=PASS`; else follow
  [PR Budget](pr-budget.md).
- **Code Train review.** `standard-dual` needs two complete reviews from distinct eligible Model Families; explicit
  `degraded-single` allows one. Zero open in-scope blockers may remain after any recorded
  [Split-Ticket Overrule](pr-closeout-exceptions.md#split-ticket-overrule). Between reviewed SHA and head, allow
  only verified Excessive Defense deletions, clean sync-only rebases or qualifying Lightweight Check edits;
  `R2-closeout` must cover the approved fix SHA. Use each valid route's final score (recomputed if overruled): every
  route needs ≥7/10 to release; any ≤6/10 blocks release.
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
- Read back PR state and head via `pull_request_read`, and confirm same-repo branch ownership via GitHub
  (`isCrossRepository: false` or REST `head.repo.full_name == base.repo.full_name`) before deleting the remote branch.
  After merge, read back each member Ticket via `read_issue` and report any whose `state.category` is not `closed`
  (default branch) or not `open` (Integration Branch). Archive/clean up once merged at expected head; keep watching if
  open. Report failures or head changes as observed
  ([Rate Limits and Disconnects](pr-ops-branches-recovery.md#rate-limits-and-disconnects)). On a visual Co-dispatch PR,
  if the user approves `#A` and withdraws `#B`, run [De-bundle](pr-closeout-exceptions.md#de-bundle).

## Environment Cleanup

Before reclaiming an archived Train or isolated subagent, verify `worktreePath` and `branch` via `t3_thread_read`.
`t3_worktree_status` and `t3_worktree_list` are optional discovery aids only: they omit detached worktrees and prove
neither primary-root first-entry order nor clean/dirty state. Treat `git worktree list --porcelain` (primary repo root
first) and verified deletion as the sole source of truth. Reclaim only verified-ownership worktrees (neither first
entry nor cwd); preserve/report if work remains or ownership is unclear. For takeovers, reclaim only temp subagents.
For a `Runner Train`, reclaim only its isolated read-only run checkout after verified resource release; never delete
the primary project root or external `Artifact Storage` directories.

- Remove the worktree with `git -C <primary-repo-root> worktree remove --force -- <worktreePath>`.
- Confirm `branch` is nonempty and neither the default nor an active Integration Branch. Delete the local branch with
  `git branch -D <branch>`, run `git push origin --delete <branch>` only for a verified same-repo merged PR branch, and
  finish with `git fetch --prune origin`.
