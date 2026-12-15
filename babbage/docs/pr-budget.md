# PR Budget

Single source for PR budget ceilings, non-pass verdicts, execution errors, test authorization and Integration Branch
closeout exceptions for the budget script run in [Coder step 3](roles/coder.md#3-pr-budget-and-final-gate)
and [Closeout Checks](pr-closeout.md#closeout-checks). Code quality drives `quality_score` under
[Reviewer Scoring](roles/reviewer.md#scoring-110), while the budget script sets `SCORE_CAP` (`10/10` on normal
`VERDICT=PASS` with `code_budget <= 500` in the test pass zone; Ticket drafting targets `≤ 350` handwritten lines)
and the exit code that decides whether work proceeds. Tower's pre-dispatch decision to launch a single-outcome
Ticket estimated at `351–1000` lines never overrides [check-pr-budget.py](../scripts/check-pr-budget.py)'s
independent evaluation of the actual diff (code, tests, assets and deletions).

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

- **Counting.** `non_lock` counts raw additions and deletions outside lockfiles. `code_budget` takes the larger
  of `code_add` and `code_del`. Tests, assets and snapshots each sum both sides. In each category, count only
  additions when deletions are positive and at least four times additions, with at most 250 code, 120 test,
  50 asset or 50 snapshot additions respectively. `hw_b` combines effective code and tests. `eff_non_lock` adds
  effective assets and snapshots. Both totals are limited to 1000 by default. Only declarative excess with
  `hw_b <= 350` can enter the necessity check below.
- **Delivery flags (mutually exclusive).** Pass `--co-dispatch` for every joint PR. It enforces the 1000-line
  De-bundle limit even on declarative batches. Pass `--allow-migration` only for a single Ticket with
  [`Migration Authorization: allowed`](ticket-template.md#code-train). Neither an Integration Branch base alone
  nor an estimate grants authorization. Reserve `--integration-closeout` for the final batch PR.
- **`WARN_MIGRATION_SIZE` (exit 0, cap 8/10).** Migration keeps the normal size tiers through 1000 and extends
  the split-loss review below to 1001–1500 effective code lines. Reviewers and Tower decide whether splitting
  is lossless. Authorization alone never settles that question. Both aggregate limits rise to 2000. Code above
  1500 or excess aggregate outside the necessity case triggers `OVER_1000_MUST_SPLIT`. A hard test or uncertain
  Rust verdict retains priority and its stricter cap, with `WARN=WARN_MIGRATION_SIZE` for the migration tier.
- **Test additions.** Without `--allow-tests`, check the hard tier first. Block above 350 additions or when
  `test_add > 150` and `test_add > 3 * code_add`. Warn above 200 additions or when `test_add > 80` and
  `test_add > 2 * code_add`. Migration raises only the absolute thresholds to 500 hard and 300 soft.
  Ratios still apply at zero code additions. `--allow-tests` skips these tiers but retains a 1000-line
  effective test ceiling and the aggregate limits.

- **`WARN_500_SPLIT_CHECK` (exits zero, `SCORE_CAP <= 8/10`).** Soft size-warning tier for `501–1000` handwritten
  code lines (`code_budget`). Check the cost of splitting the work; the Code Train records its split-cost rationale
  in the [Closeout Report](roles/coder-closeout.md#closeout-report). If a single-Ticket diff can be split without
  loss, block release (reviewers mark `[Blocking]` and cap `≤ 6/10`) and handle under
  [Supersede](pr-closeout-exceptions.md#supersede) or escalate to the user; if a Reviewer already raised a split-Ticket
  `[Blocking]` finding, adjudicate it strictly under
  [Split-Ticket Overrule](pr-closeout-exceptions.md#split-ticket-overrule) first (escalating to the user when both
  sides' factual claims hold). When no open split-Ticket blocker remains and splitting has a real cost, record the
  audit line and rationale on the In-Flight Board and apply final review scores capped at `≤ 8/10` (or any stricter
  `SCORE_CAP`), allowing indivisible high-quality PRs to clear `≥ 7/10`. For an authorized
  [Controlled Co-dispatch](dispatch-reference.md#controlled-co-dispatch) PR (`Tickets:` + `Joint Delivery`), reviewers
  apply the authorized 2-Ticket exemption in [Reviewer Role](roles/reviewer.md#scoring-110) under the `8/10`
  `SCORE_CAP`; when `standard-dual` passes with both routes `≥ 7/10` and zero other open in-scope `[Blocking]`
  findings, Tower exercises direct **discretionary release** without rework or user interruption and records the audit
  line and ruling on the In-Flight Board. If a `501–1000`-line Co-dispatch PR lacks passing `standard-dual` (such as
  `degraded-single` or any `≤ 6/10` route), silently trigger [De-bundle](pr-closeout-exceptions.md#de-bundle) instead
  of interrupting the user.
- **`WARN_TEST_QUOTA` (exits zero, `SCORE_CAP <= 8/10`).** Soft test-quota tier between pass and `TEST_BLOAT_CHECK`,
  emitted in the independent `WARN=WARN_TEST_QUOTA` field while preserving `VERDICT=PASS` (or any higher-priority
  `VERDICT`) and any stricter cap. Both size warnings retain the quota signal and both reasons when applicable.
  The Code Train records its rationale in the
  [Closeout Report](roles/coder-closeout.md#closeout-report), and the Reviewer verifies the added tests under
  [Reviewer Scoring](roles/reviewer.md#scoring-110). Tower records the audit line on the In-Flight Board and may
  release once the rationale, passing review scores and any higher-priority checks clear.
- **Test authorization (`--allow-tests`).** Reuse `Test-infra Ticket: tests allowed` in `Base and Authorization`
  (passing `--allow-tests`) for both user-designated test-infrastructure Tickets and user-approved Integration
  Branch batch integration test Tickets (whose draft approval grants test authorization; execution stays within
  allowed test files under [Coder Boundaries](roles/coder.md#boundaries)).
- **Integration Branch closeout.** Use `--integration-closeout` for the entire batch diff in the final Integration
  Branch PR. Run the regular budget check and supplemental review only on unreviewed conflict resolutions or
  direct-commit changes.

A run without a valid `VERDICT` line, such as exit 64 for usage or 65 for an invalid ref, missing or ambiguous
merge-base, or failed `git diff`, is an execution error and never a pass. Fix the cause (or pass an explicit base
commit) and rerun. On a nonzero exit with a `VERDICT` line, the Code Train freezes the diff, sends Tower the script
output line and resumes the Final Gate and PR only after Tower's ruling. Tower sends rulings via `t3_thread_send`
with `mode: "queue"`. At closeout, a nonzero exit blocks release unless a recorded ruling below covers the same
`(merge_base, head)` pair reported by the script; advancing the base branch without changing `merge_base` does not
invalidate it. When `(merge_base, head)` is covered by a confirmed `--confirm-necessary` ruling
(`PASS_NECESSARY_1000`) or an explicit user `> 1000`-line indivisibility exception ruling and a valid route's final
round ran under the script's `OVER_1000_*` cap (`4/10` or `6/10`) with zero open in-scope `[Blocking]` findings,
both the [Closeout Report](roles/coder-closeout.md#closeout-report) and Tower's closeout score check recompute
that route's final score from its recorded `Quality <q>/10` as `min(quality_score, effective_cap)` — where
`effective_cap` is `8/10` intersected with any stricter non-size cap on `(merge_base, head)` (`TEST_BLOAT_CHECK`
`5/10` or `RUST_CFG_PARSE_CHECK` `7/10`, never `9–10/10`) — without dispatching an extra review round.

- **`OVER_1000_MUST_SPLIT` or `TEST_BLOAT_CHECK` (exits 2).** Block (`SCORE_CAP=4/10` on `OVER_1000_MUST_SPLIT`;
  `SCORE_CAP=5/10` on `TEST_BLOAT_CHECK`). On `OVER_1000_MUST_SPLIT` (which still applies to test lines under
  `--allow-tests`), an authorized Co-dispatch PR receives no single-Ticket indivisibility exemption and immediately
  triggers silent [De-bundle](pr-closeout-exceptions.md#de-bundle); for a single-Ticket PR, escalate the split to the
  user. If the user explicitly confirms a `> 1000`-line single-Ticket PR is indivisible
  and rules to release it as an exception rather than splitting (whether recorded in the Ticket/comments or ruled at
  escalation), record that user ruling for `(merge_base, head)` on the In-Flight Board and apply `effective_cap`
  above (`≤ 8/10`, preserving stricter non-size caps and never `9–10/10`). On `TEST_BLOAT_CHECK`, return the work to
  the Train to remove one-off acceptance tests or redundant scaffolding and leave pre-existing redundancy to
  `/babbage-cleanup`.
- **`OVER_1000_NECESSITY_CHECK` (exits 1; `PASS_NECESSARY_1000` exits 0, `SCORE_CAP <= 8/10`).** A necessity
  exception applies only to script-eligible single-Ticket batches of purely declarative data, fonts or licenses that
  cannot be split without loss (an authorized Co-dispatch PR triggering `OVER_1000_NECESSITY_CHECK` receives no
  exemption and immediately triggers silent [De-bundle](pr-closeout-exceptions.md#de-bundle)). After confirming
  eligibility, authorize the Train to rerun with `--confirm-necessary`
  (`PASS_NECESSARY_1000`, `SCORE_CAP=8/10` and never `10/10`; pass `--confirm-necessary` in any subsequent review
  round, or reapply `effective_cap` above to recorded `Quality <q>/10` scores when no R2 is needed) and verify at
  closeout with the same flag. Block unnecessary large PRs and escalate them to the user; if the user explicitly
  rules an ineligible `> 1000`-line PR indivisible, record that user exception ruling on the In-Flight Board under
  the same `≤ 8/10` ceiling.
- **`RUST_CFG_PARSE_CHECK`.** The script has no override flag and skips the test quota check on this verdict. On the
  same `(merge_base, head)` pair, manually verify production and test line counts, the Dispatch Brief's test
  authorization and the test quota tiers (`WARN_TEST_QUOTA` vs `TEST_BLOAT_CHECK`). Apply the matching rule above to
  every other budget reason in the output. Record `(merge_base, head)`, the basis and the ruling on the In-Flight
  Board. Block if the hard test quota (`TEST_BLOAT_CHECK`) or any other hard limit is exceeded. Otherwise authorize
  the Train to continue (applying `WARN_TEST_QUOTA` above when the soft tier applies). The ruling stands in for a zero
  exit until `merge_base` or `head` changes.
