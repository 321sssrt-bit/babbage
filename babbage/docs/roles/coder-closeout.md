# Coder Closeout

On-demand closeout reference for [Coder Workflow step 4](coder.md#4-collect-evidence-push-and-open-a-pr),
[Same-PR Lightweight Check](coder-lightweight-check.md), and clean sync-only rebases.

## Closeout Report

### Private Full Report (Train Thread Only)

Write the single canonical private closeout report in this Train thread, starting with
`[Closeout Report] <full Head SHA> #<seq>` (`#1`, `#2`, ... monotonically per closeout report in this thread). Keep
original routed model IDs, the complete `PR Budget` script output line, local absolute screenshot paths, all review
rounds' scores/rationales and verbatim reviewer wording, `Review Tally (R1):` and any non-empty `Rejection List` here
for Tower on-demand audit and retrospectives. Never leak private report content (routed channel prefixes, local paths,
raw internal gate output, thread IDs or locators) into the PR body or public comments; write outbound PR text per
[PR Operations](../pr-ops.md) and check it per [Outbound Check](../outbound.md). Omit empty default items
(`Visible Change: none`, empty `Screenshots`, empty `Rejection List`, empty `R2 New Findings`).

```text
[Closeout Report] <full Head SHA> #<seq>
PR: <full URL>
Head SHA: <full Head SHA>
PR Budget: <exact script output line, with one-sentence rationale when AUDIT_* or WARN_* triggers>
Gate: <actual command> → <pass or fail> (impact match: <affected modules/packages, single declared gate, or full-gate exception basis>)
Evidence:
- <criterion, command or input, actual observation>
Remote CI: <exact-head required checks, check-runs with annotations for non-green results, and commit statuses>
Review Scores: <standard-dual or degraded-single>, Author: <Train model>
- <reviewer model> R1 <reviewed SHA> <score>/10 (<rationale>)
  [R2 or R2-closeout <reviewed SHA> <score>/10 (<rationale>)]
Review Tally (R1):
- <reviewer model>: unique accepted <n> / overlapping accepted <n> / rejected <n>
[R2 New Findings: <IDs and outcomes; omit if none>]
[Rejection List:]
[- <stable ID> <finding> / <reason> (omit section if empty)]
[Visible Change: <what changed; omit if none>]
[Screenshots (Visual Track / visible change; omit if none):]
[- <viewport or sample, absolute paths to comparison and before/after images>]
[- <new items with after images and no baseline, the Viewer's observed changes and issues>]
```

### Compact Tower Summary (≤ 25 lines)

For routine Code Train closeouts (and `[Tower Handover]` queue resends), send Tower a compact `≤ 25`-line notice via
`t3_thread_send` (`mode: "queue"`) per [Common Role Discipline](common-discipline.md#top-level-trains). Omit empty
default items (`Visible Change: none`, empty screenshots, empty rejections/overrules). Tower reads back the full
private report on demand via `Report Locator` under [Closeout Checks](../pr-closeout.md#closeout-checks). Freeze,
budget-exemption, Split-Ticket Overrule and other exception or escalation reports are exempt from the 25-line cap.

```text
PR: <full URL>
Head SHA: <full Head SHA>
PR Budget: <abbreviated PASS line or full script output line (+ rationale when triggered)>
Gate: <actual command> → <pass or fail> (impact match: <affected modules/packages, single declared gate, or full-gate exception basis>)
Remote CI: <concise exact-head status>
Final Review Scores: <standard-dual or degraded-single>, Author: <Train model>; <route model> <round> <score>/10; ...
Open Blockers: <n>
Criteria:
- <AC label>: <pass | partial | fail> — <one-line concrete observation>
[Rejections/Overrules: <count or IDs; omit if none>]
[Visible Change: <what changed; omit if none>]
[Screenshots: <affected views / montage summary; omit if none>]
Next Action: <pending action for Tower>
Report Locator: <Train threadId> marker [Closeout Report] <full Head SHA> #<seq>
```

### Field Rules

- **PR Budget.** In the compact Tower summary, abbreviate `PR Budget:` to one line
  (`VERDICT=PASS SCORE_CAP=10/10 code_budget=<n> non_lock=<n>`) **only** when exit code is `0`, `VERDICT=PASS`, no
  `WARN=` field appears, and no exemption flag (`--allow-tests`, `--integration-closeout`) was used. Copy `code_budget`
  from the script. Under any other outcome (`AUDIT_ELASTIC_500_1500`, `AUDIT_LARGE_TOWER_REVIEW`, any `WARN=` such as
  `WARN=WARN_TEST_QUOTA`, any exemption flag, or nonzero exit), include the full script output line and rationale in the
  summary (one sentence stating the single-outcome boundary for `AUDIT_ELASTIC_500_1500`; test necessity for
  `WARN_TEST_QUOTA`). The private full report always keeps the complete script output line and rationale when `AUDIT_*`
  or `WARN_*` triggers.
- **Gate.** Record the exact `Final Gate` command actually executed (matching the Dispatch Brief and any Tower-approved
  gate amendment, with no unauthorized escalation to full-repository heavy or slow suites) together with its
  impact-area match basis: which affected package(s)/module(s) the targeted gate covers, that the repo declares a
  single PR gate, or which exception under [Targeted Gate Selection](../dispatch-reference.md#targeted-gate-selection)
  triggered a full PR gate.
- **Evidence.** Give concrete observations for each acceptance criterion. Mark any criterion not fully verified as
  `partial` in the summary so Tower audits the full report. Generic claims such as "tests passed" or "diff reviewed"
  leave the criterion unverified.
- **Review Scores and `Review Tally (R1)`.** Record each round's reviewed SHA, reviewer self-reported model name,
  review mode, score and one-sentence rationale. When Tower issues a
  [Split-Ticket Overrule](../pr-closeout-exceptions.md#split-ticket-overrule), preserve the Reviewer's original report
  and score verbatim, and record Tower's overruled finding ID, restored deduction(s) and recomputed score alongside
  it. Under `Review Tally (R1):`, tally each R1 finding ID once per route as `unique accepted` (accepted from that
  route alone), `overlapping accepted` (accepted and raised by both routes), or `rejected`. List any new findings from
  R2 or `R2-closeout` separately under `R2 New Findings:` and never mix them into `Review Tally (R1):`.
- **Delegate recovery.** When used, include failed attempt IDs and reasons, applied
  [Brief Amendment](coder-exceptions.md#single-slot-brief-amendment) IDs, and the effective route and input SHA in the
  private full report's `Evidence`. Attribute review scores to the model that delivered each usable review.
- **Rejection List.** In the private full report, list each rejected ID from [Review](coder.md#2-review) (plus any
  overruled split-Ticket finding ID with Tower's ruling, and any finding still open after R2), its finding and reason;
  omit the section when empty.
- **Optional structured output.** When the turn carries an `outputSchema`, follow
  [Optional Structured Output](common-discipline.md#optional-structured-output): write the full private
  `[Closeout Report]` in this Train thread first, submit matching structured fields (`PR`, `Head SHA`, `PR Budget`
  verdict/line, final review scores/verdicts, and `Visible Change` / screenshot pointers as requested) via
  `t3_submit_output` (`json`), then send the compact summary (or delta update) to Tower and settle. Keep complete
  `Evidence`, `Review Tally (R1)`, `Rejection List` and verbatim reviewer wording (plus any original report preserved
  under Split-Ticket Overrule) intact in the Train thread's private full report.

## Delta Update

Use a `≤ 12`-line delta update for **same-PR clean sync-only rebases** (keeping the four-endpoint
`git range-diff <old-base>..<old-head> <new-base>..<new-head>` and new-head Final Gate under
[Base Divergence and Rebase](../pr-ops-branches-recovery.md#base-divergence-and-rebase)) and **same-PR Lightweight
Checks** (keeping the Reviewed Anchor SHA ancestry and cumulative diff checks under
[Same-PR Lightweight Check](coder-lightweight-check.md)). Write this notice in the Train thread and send the same
notice to Tower via `t3_thread_send` (`mode: "queue"`). Never recopy historical review rounds, unchanged viewports or
raw PR budget strings.

```text
[Delta Update] <full Head SHA> #<seq>
PR: <full URL>
Type: <Sync Rebase | Lightweight Check (anchor <reviewed anchor SHA>)>
Head SHA: <full Head SHA>
Range/Scope Check: <range-diff <old-base>..<old-head> <new-base>..<new-head> → unchanged | anchor ancestor + cumulative diff (<changed paths>) → qualifying>
Gate: <Final Gate command → pass (impact match: <basis>) | Lightweight Check (anchor <SHA>): <command> → pass>
Remote CI: <exact-head status>
[Visual Delta: <affected viewport recaptured paths; omit if none>]
[Carried Forward Views: carried forward from <anchor>: <count> views (omit if non-visual)]
Baseline Locator: <Train threadId> marker [Closeout Report] <baseline full Head SHA> #<base-seq> [via [Delta Update] <prev Head SHA> #<prev-seq>]
Next Action: <pending action for Tower>
```

Across consecutive delta updates on the same PR, retain the baseline `[Closeout Report]` locator and chain the
previous `[Delta Update]` marker (`via [Delta Update] ...`) so Tower can resolve the latest recaptured path or
carried-forward baseline image for every required viewport without recopying unchanged views.

## Readback Lookup

Single lookup procedure for Code Train reports (used by Tower under [Closeout Checks](../pr-closeout.md#closeout-checks)
and retrospectives under [Sample Shards](../retro-reference.md#sample-shards-sharded-exploration)):

- Read the Train thread with `t3_thread_read` (`view: "messages"`, `limit: 5`), paging older with `beforePosition`
  until the target marker is found. If a matched message is truncated, fetch its full text via `itemId`/`textOffset`.
- **Regular closeout.** Resolve the latest `[Closeout Report] <full Head SHA> #<seq>` matching `Report Locator` (or
  the latest report for `Pull Reports`) and verify its `PR` URL and full `Head SHA` match the target head (live PR
  head for Tower release, or the shard's recorded head SHA for retrospectives).
- **Delta update chain.** Match the current `[Delta Update] <full Head SHA> #<seq>` by `PR` URL and target `Head SHA`
  (live PR head for release, or the shard's recorded head SHA for retrospectives), then follow any `via [Delta Update]`
  link and `Baseline Locator` (paging older with `beforePosition` as needed), verifying each prior `[Delta Update]`
  and the baseline `[Closeout Report]` against its own marker, `PR` URL and recorded SHA.
- **Missing match.** If any required current, prior delta, or baseline report cannot be matched exactly to its PR and
  SHA, Tower queues `[Report Request]` and holds release; retrospectives apply the unmarked-report fallback under
  [Sample Shards](../retro-reference.md#sample-shards-sharded-exploration) before marking that sample unavailable.
