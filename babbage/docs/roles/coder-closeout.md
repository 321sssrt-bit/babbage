# Coder Closeout

On-demand closeout reference for [Coder Workflow step 4](coder.md#4-collect-evidence-push-and-open-a-pr) and
[Same-PR Lightweight Check](coder-lightweight-check.md).

## Closeout Report

Send the English report below to Tower per [Common Role Discipline](common-discipline.md#top-level-trains). Keep
local screenshot paths and recorded model names in this internal report. Write the external PR body per
[PR Operations](../pr-ops.md) and sanitize it per [Outbound Check](../outbound.md).

```text
PR: <full URL>
Head SHA: <sha>
PR Budget: <script output line, with rationale when any WARN_* triggers or non_lock > 1000>
Gate: <command> → <pass or fail>
Evidence:
- <criterion, command or input, actual observation>
Remote CI: <exact-head required checks, check-runs with annotations for non-green results, and commit statuses>
Review Scores: <standard-dual or degraded-single>, Author: <Train model>
- <reviewer model> R1 <reviewed SHA> <score>/10 (<rationale>)
  [R2 or R2-closeout <reviewed SHA> <score>/10 (<rationale>)]
Review Tally:
- <reviewer model>: unique accepted <n> / overlapping accepted <n> / rejected <n>
Rejection List:
- <stable ID> <finding> / <reason>
Visible Change: <none or what changed>
Screenshots (Visual Track / visible change):
- <viewport or sample, absolute paths to comparison and before/after images>
- <new items with after images and no baseline, the Viewer's observed changes and issues>
```

- **PR Budget.** Include the exact budget script output line. When any `WARN_*` triggers (in `VERDICT` or `WARN`,
  such as `WARN_500_SPLIT_CHECK` or `WARN_TEST_QUOTA`) or `non_lock > 1000`, add a concise rationale explaining
  why the split cost is real, why the added contract tests are necessary, or citing the Brief's `Joint Delivery`
  Co-dispatch authorization on `WARN_500_SPLIT_CHECK`.
- **Evidence.** Give concrete observations for each acceptance criterion (grouped per Ticket `#a` / `#b` on a
  Co-dispatch Train). Generic claims such as "tests passed" or "diff reviewed" leave the criterion unverified. For a
  visual Co-dispatch Train, list per-Ticket visible changes alongside the unified comparison montages under
  `Screenshots`.
- **Review Scores and Review Tally.** Record each round's reviewed SHA, each reviewer's self-reported model name,
  review mode, score and one-sentence rationale. When Tower issues a
  [Split-Ticket Overrule](../pr-closeout-exceptions.md#split-ticket-overrule), preserve the Reviewer's original report
  and score verbatim, and record Tower's overruled finding ID, restored deduction(s) and recomputed score alongside
  it. For each route's R1 findings, tally each ID once as `unique accepted` (accepted from that route alone),
  `overlapping accepted` (accepted and raised by both routes), or `rejected`.
- **Delegate recovery.** When used, include failed attempt IDs and reasons, applied
  [Brief Amendment](coder-exceptions.md#single-slot-brief-amendment) IDs, and the effective route and input SHA
  in the internal Evidence. Attribute review scores to the model that delivered each usable review.
- **Rejection List.** List each rejected ID from [Review](coder.md#2-review) (plus any overruled split-Ticket finding
  ID with Tower's ruling, and any finding still open after R2), its finding and the reason.
- **Optional structured output.** When the turn carries an `outputSchema`, follow
  [Optional Structured Output](common-discipline.md#optional-structured-output) to submit matching structured fields
  (`PR`, `Head SHA`, `PR Budget` verdict/line, final review scores/verdicts, and `Visible Change` / screenshot
  pointers as requested) via `t3_submit_output` (`json`). Keep the full text report above — including complete
  `Evidence`, `Review Tally`, `Rejection List` and verbatim reviewer wording (plus any original report preserved under
  Split-Ticket Overrule) — intact.
