# PR Budget

Single source for PR budget bands, non-pass verdicts, execution errors, test authorization and Integration Branch
closeout exceptions for the budget script run in [Coder step 3](roles/coder.md#3-pr-budget-and-final-gate)
and [Closeout Checks](pr-closeout.md#closeout-checks). Code quality alone drives `quality_score` under
[Reviewer Scoring](roles/reviewer.md#scoring-110); line count is decoupled from quality scoring (`SCORE_CAP=10/10`
across all three size bands unless an objective test or Rust check lowers it) and never escalates to the user on size
alone. Never line-golf readability or drop contract tests to fit a band.

## Shared Review Trial

Before dispatching reviews, the Coder runs one trial per distinct input and gives every route the same internal
record. On Windows, prefix all budget commands with `python` (3.12+). For trial, run
`"<skill-dir>/scripts/check-pr-budget.py" --repo <repo> --mode trial <base> <head>` with the flags below.
Record the repository, full base, head and unique merge-base SHAs, mode and flags, script version, effective rules,
exit status and complete output line (`VERDICT`, `SCORE_CAP`, any `WARN` and counts).

Reviewers may reuse a valid trial from that record only for the same repository, `(base, head)` and merge-base,
with identical mode, authorization flags, script version and effective rules (including applicable Git diff settings).
Run a fresh trial if the record is missing, invalid or cannot be matched, including after a SHA or rule change.
Apply the verdict and cap independently and inspect the diff for judgment calls. The Coder and Tower still run their
own `--mode enforce` checks under [Coder step 3](roles/coder.md#3-pr-budget-and-final-gate) and
[Closeout Checks](pr-closeout.md#closeout-checks).

## Verdicts and Flags

Use the same Brief flags for trial and enforcement. Trial reports the same verdict and caps but exits 0 on a
valid diff. Exit codes below apply to enforcement. Execution errors apply in both modes.

- **Counting.** `non_lock` sums raw additions and deletions outside lockfiles as a display reference only. Pure
  renames/moves (`add == 0` and `del == 0` under `git diff --find-renames --numstat`) are skipped with zero budget and
  zero `code_files`/`test_files`; modified renames are classified by new path (`.rs` still splits inline `#[cfg(test)]`
  via `split_rust_diff`). Both `code_budget` and `test_budget` take `max(add, del)`, while `asset_budget` and
  `snapshot_budget` sum `add + del`. In each category, deletion relief counts only additions when deletions are positive
  and at least four times additions, with caps of 250 code, 120 test, 50 asset and 50 snapshot additions respectively.
  `hw_b` combines `code_budget + test_budget`; `eff_non_lock` adds `asset_budget + snapshot_budget`.
- **Green band (`code_budget <= 500` and `eff_non_lock <= 1500`).** `VERDICT=PASS`, `SCORE_CAP=10/10`, exit `0`.
- **Yellow band (`code_budget` in `501–1500` and `eff_non_lock <= 1500`).** `VERDICT=AUDIT_ELASTIC_500_1500`,
  `SCORE_CAP=10/10`, exit `0`. No score cap penalty, no freeze and no user escalation. The Code Train records a
  one-sentence single-outcome boundary rationale in the [Closeout Report](roles/coder-closeout.md#closeout-report);
  Review checks only whether the diff bundles `≥ 2` independently acceptable features (never blocking a single atomic
  refactor on line count). No `--budget-ruling` is needed at closeout.
- **Orange band (`code_budget > 1500` or `eff_non_lock > 1500`).** `VERDICT=AUDIT_LARGE_TOWER_REVIEW`,
  `SCORE_CAP=10/10`, `BLOCKS=AUDIT_LARGE_TOWER_REVIEW`, exit `1`. No `4/10` penalty and no user escalation. The Code
  Train freezes and reports the script line; Tower inspects the actual diff (using
  [Large-Diff Evidence](pr-closeout-exceptions.md#large-diff-evidence) if needed). If the diff is a single atomic
  outcome/refactor or a pure declarative batch, Tower records `(merge_base, head)` and the basis on the In-Flight Board
  and Decision Ledger (`handover-state.py append`), authorizes the Train to continue and passes
  `--budget-ruling AUDIT_LARGE_TOWER_REVIEW <merge_base> <head>` at closeout. If it bundles `≥ 2` independent features,
  return it to the Train or run pure-engineering [Supersede](pr-closeout-exceptions.md#supersede).
- **Test quota (net growth only).** Evaluated only when `test_add > test_del` and `--allow-tests` is absent, avoiding
  false positives when large refactors rewrite or trim existing tests. Check the hard tier first:
  - **`TEST_BLOAT_CHECK` (exits 2, `SCORE_CAP=5/10`).** Blocks when `test_add > 350` or (`test_add > 150` and
    `test_add > 3 * code_add`). Return the work to the Train to remove one-off acceptance tests or redundant
    scaffolding, leaving pre-existing redundancy to `/babbage-cleanup`.
  - **`WARN_TEST_QUOTA` (exits 0, `SCORE_CAP <= 8/10`).** Emitted in `WARN=WARN_TEST_QUOTA` (preserving `VERDICT` and
    any stricter cap) when `test_add > 200` or (`test_add > 80` and `test_add > 2 * code_add`). Ratios still apply at
    zero code additions. The Code Train states test necessity in the
    [Closeout Report](roles/coder-closeout.md#closeout-report), Reviewer verifies under
    [Reviewer Scoring](roles/reviewer.md#scoring-110), and Tower logs the audit line on the In-Flight Board.
- **Test authorization (`--allow-tests`).** Reuse `Test-infra Ticket: tests allowed` in `Base and Authorization`
  (passing `--allow-tests`) for both user-designated test-infrastructure Tickets and user-approved Integration Branch
  batch integration test Tickets (execution stays within allowed test files under
  [Coder Boundaries](roles/coder.md#boundaries)). Skips `TEST_BLOAT_CHECK` and `WARN_TEST_QUOTA`; diffs with
  `eff_non_lock > 1500` still enter the Orange band for Tower diff verification.
- **`RUST_CFG_PARSE_CHECK` (exits 1, `SCORE_CAP=7/10`).** Has no override flag and skips the test quota check. On the
  same `(merge_base, head)` pair, Tower manually verifies production/test line counts, test authorization and net-growth
  test quota, applies any co-occurring band rule, and records `(merge_base, head)`, basis and ruling on the In-Flight
  Board (passing `--budget-ruling RUST_CFG_PARSE_CHECK <merge_base> <head>`, plus `AUDIT_LARGE_TOWER_REVIEW` if both
  appear in `BLOCKS`). Block if hard test bloat (`TEST_BLOAT_CHECK`) applies; otherwise authorize continuing.
- **Precedence.** Objective blocks (`RUST_CFG_PARSE_CHECK`, `TEST_BLOAT_CHECK`) and `WARN_TEST_QUOTA` retain priority
  and their stricter `SCORE_CAP` over size bands; when Orange co-occurs, `AUDIT_LARGE_TOWER_REVIEW` is still appended
  to `BLOCKS`.
- **Integration Branch closeout (`--integration-closeout`).** Exempts the full batch diff in the final Integration
  Branch PR (`VERDICT=PASS_INTEGRATION_CLOSEOUT`, `SCORE_CAP=10/10`, exit `0`). Run the regular budget check and
  supplemental review only on unreviewed conflict resolutions or direct-commit changes.

A run without a valid `VERDICT` line, such as exit 64 for usage or 65 for an invalid ref, missing or ambiguous
merge-base, or failed `git diff`, is an execution error and never a pass. Fix the cause (or pass an explicit base
commit) and rerun. On a nonzero exit with a `VERDICT` line, the Code Train freezes the diff, sends Tower the script
output line and resumes the Final Gate and PR only after Tower's ruling (`t3_thread_send` with `mode: "queue"`). At
closeout, a nonzero exit blocks release unless recorded `--budget-ruling` entries cover every code in `BLOCKS` for the
exact `(merge_base, head)` pair; advancing the base branch without changing `merge_base` does not invalidate a ruling.
