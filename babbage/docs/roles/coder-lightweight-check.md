# Same-PR Lightweight Check

Use this branch for an existing PR after it has passed [Review](coder.md#2-review) and the Final Gate.
Require Tower's `[Lightweight Check]` and a `Reviewed Anchor SHA`.
Keep the same anchor for successive tweaks and carry forward the review rounds and post-PR repair batches used.

1. After committing locally and before pushing, verify that the worktree is clean, the Reviewed Anchor SHA is
   an ancestor of current `HEAD`, and there has been no rebase or merge of the base branch since the anchor.
   Check the cumulative `git diff <reviewed anchor SHA>..HEAD`. Limit changes to small copy, spacing, line-break
   or style-constant tweaks in allowed files. Stop and report to Tower if any condition fails or if the diff
   touches control flow, state wiring, types, snapshots, contracts or generated artifacts.
2. Run only the Iteration Check. For a Visual Track or visible change, follow the [Viewer Role](viewer.md) and
   dispatch `Viewer: Visual Review` only for affected pages or samples and their affected viewports or specs.
3. After the check and any required Visual Review pass, run pre-push `check-outbound.py --diff` and check the updated
   PR body under [Outbound Check](../outbound.md). Push the new commit and update the existing PR body's `head SHA` and
   affected Evidence via `pull_request_update` per [PR Operations](../pr-ops.md), recording the anchor you carried
   forward.
4. Follow the [Coder Closeout Report](coder-closeout.md#closeout-report) and Common Role Discipline. In the Gate
   field, write `Lightweight Check (anchor <SHA>): <command> → pass`. Mark the Review Scores, Review Tally and
   Rejection List as carried forward from the anchor. For a Visual Track or visible change, report screenshots for
   all viewports and samples, marking each as recaptured or carried forward from the anchor.
