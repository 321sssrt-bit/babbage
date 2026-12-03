# External or Stale PR Takeover

Use English for the internal preflight, authorization checks, Outbound Sanitization and release workflow.
Use the user's language for Tower replies. Default to the target repository's language for PR titles, bodies
and outbound comments under
[PR Operations](pr-ops.md#1-pr-writing-formal-prs-and-public-comments).

## Three-State Preflight

1. Default authorization covers read-only comparison and isolated branch experiments.
2. Independently verify the issue and implementation against the current HEAD and compare with target base
   changes since the fork point. Inspect the original PR via `pull_request_read` (supplementing full changed-file
   lists via GitHub/Git when needed), check whether the issue is already resolved, whether contracts or architecture
   changed, and whether merging would leave two implementations. Use the original PR, prior threads and
   predecessor conclusions as leads.
3. Choose a state and follow its procedure.
   - **`MODERNIZE`**. The goal and implementation still hold. Try a rebase on an isolated branch. When needed,
     use local `delegate_task` with `isolation: "worktree"` for the [Gate Runner](roles/gate-runner.md).
     For visible changes, use the [Viewer role](roles/viewer.md) to capture the base SHA with
     `Viewer: Baseline Screenshot`, then inspect the updated revision with `Viewer: Visual Review`. Under
     [Viewer Procedure](roles/viewer.md#procedure), capture native web previews via `preview_*`
     (`preview_snapshot(save: true)` for PNG paths, closing self-opened tabs with `t3_preview_close`) and
     iOS Simulator / Android Emulator screens via `device_*` (pinned `agent-device` CLI plus `device_screenshot`),
     enforcing the `preview_resize` DPR/UA boundary and real-device emulation channel in
     [Web Capture Specs](roles/viewer.md#web-capture-specs).
     Start each subagent prompt with its role instruction and the `Skill dir:` line, and pass each a `title`
     under [Thread Titles](thread-titles.md).
     If only raw screenshots are available, make a comparison montage with `<skill-dir>/scripts/stitch-compare.sh`.
   - **`REWORK`**. The implementation is obsolete. Stop and give the user Evidence to decide how to rework it.
   - **`CLOSE`**. The goal is obsolete or superseded. Stop and give the user Evidence to decide whether to close it.

## Write Authorization

Rebasing and force-pushing the original branch, opening a replacement PR and closing the original PR each
require explicit user authorization. When rewriting the original branch is approved, verify the range-diff
and use `--force-with-lease` as specified in
[Base Divergence and Rebase](pr-ops-branches-recovery.md#base-divergence-and-rebase).
When a replacement PR is approved, carry over the original commits and preserve authorship and
`Co-authored-by` attribution, including when squashing; pass [Outbound Check](outbound.md) (title, body and full-range
`--diff`), then call `pull_request_create` only from a thread checked out on that verified branch and SHA (otherwise
push the branch, open with an explicit head via `gh pr create --head <branch> --base <base>` or REST
`POST repos/<owner>/<repo>/pulls`, and link it via `link_pull_request`). When editing an approved PR's title/body or
closing the original PR after approval, pass [Outbound Check](outbound.md) (including full-range `--diff` before edits)
and use `pull_request_update` (`state: "closed"` to close). Ask the user for [release](pr-closeout.md#release). Follow
[Environment Cleanup](pr-closeout.md#environment-cleanup) and reclaim only the temporary subagents created for this
takeover.
