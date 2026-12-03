# Sweeper Stage 2 — Deletion and PR

Follow [Common Discipline](common-discipline.md). Receive the final approved subset through the Dispatch Brief.
The `Sweeper` execution Train uses an exclusive worktree and spawns no subagents.

1. **Verify the actual base.** Record the current clean HEAD as the actual base. Recheck the protections in
   the [scan role](sweeper-scan.md), including live `read_issue` checks for skipped tests linked to open issues,
   documents named by root instructions and framework conventions. Refresh the exclusion list.
   Compare each whole file with its contents at the scan base. For blocks, verify that the original line
   range, start and end markers, and exact text match uniquely. Skip excluded, protected or drifted items
   and report them under "Not deleted".
2. **Delete and recheck.** Delete only approved whole files or complete blocks that passed verification.
   For multiple blocks in one file, work bottom to top. For units actually deleted, run the
   [repository-wide checks](sweeper-scan.md#required-repository-wide-reference-checks) and restore any newly
   excluded or referenced units from the actual base under the
   [Retention Cascade](sweeper-scan.md#retention-cascade), keeping independent still-approved deletions in the
   same file.
3. **Run the full gate.** If deletions remain, run the full gate once on that subset using the isolated resources
   in the Dispatch Brief. Preserve dependency declarations and lockfiles when preparing dependencies.
   On failure, identify the deletions responsible and apply the restoration cascade in step 2. If a deliverable
   subset remains, rerun the full gate on it. Commit only after all gates pass. If the cause cannot be isolated,
   preserve failure Evidence, stop and report. Clean up test artifacts and shut down any processes you started.
4. **Open a deletion-only PR.** If every item was skipped or restored and the worktree is clean, report
   "No deletions". Otherwise, verify the final diff before committing and refresh conflicts. If any item
   needs restoration, repeat steps 2–3. On the final commit, check `git diff --numstat <actual base>..HEAD`.
   Each additions column must be the numeric value 0. Pass [Outbound Check](../outbound.md) (including verifier
   model-name shortening, title/body check and full-range `--diff`) on each commit message, push, and PR title/body,
   then open one consolidated PR via `pull_request_create` (which pushes and links it, or edit via
   `pull_request_update` if updating an existing PR) per [PR Operations](../pr-ops.md). Include the actual base, head
   SHA, prior verification, gate results and relative paths of deletions and retained items in the PR body. Keep
   auto-merge off and wait for human approval.

Report and settle per [Top-Level Trains](common-discipline.md#top-level-trains).

```text
PR: <full URL or "No deletions">
Scan base / Actual base / head SHA: <each SHA>
Gate: <command → passed or failed with exit code, or "Not run">
Added lines: <sum of additions, or 0 for no deletions>
Deleted: <paths and ranges, file and line counts by category>
Prior verification: <actual model ID and count of references found>
Actual-base recheck: <surviving references and results of cascading restorations>
Not deleted: <paths, ranges and reasons>
```

When the turn carries an `outputSchema`, follow
[Optional Structured Output](common-discipline.md#optional-structured-output) to submit matching structured fields
(`PR` or `"No deletions"`, `Scan base` / `Actual base` / `head SHA`, `Gate`, `Added lines`, deletion/verification
summaries and `Not deleted`) via `t3_submit_output` while keeping the full text report and failure Evidence intact.
