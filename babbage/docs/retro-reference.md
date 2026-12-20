# Retrospective Reference

On-demand exploration prompt templates, collection checklists and two-stage decision gate formats for `/babbage-retro`.
Read section 1 before dispatching explorations in step 2 and section 2 before attributing or presenting results in
steps 3–4.

## 1. Exploration Prompt Templates and Checklists

Prepend the expanded `Role instruction:` and `Skill dir:` lines from `/babbage-retro` step 2 to every exploration
prompt. Require a source for every observation and the [Exploration](roles/explorer.md) report format ending with
the exploration's own tool call count. Schedule all shards and follow-ups together under
[Read-only Shard Concurrency](dispatch-reference.md#read-only-shard-concurrency). For one or two Trains without
batch data, use one sample shard and one workflow investigation, plus the `Trace Shard` when threads are in scope.

### Archived Train Discovery

Use this lookup only for Babbage batches in scope. Sample other batches, repositories, datasets and run records
directly, without requiring a Tower, Train or index.

1. Identify each target project and batch. Query its `merged-trains.tsv` read-only with
   `<skill-dir>/scripts/handover-state.py list-merged --project-id <project> --batch-id <batch>`.
   Match scoped Tickets and PRs to `train_thread_id`, grouping member Tickets for the same PR and head.
2. For missing indexes or gaps in coverage, use `t3_thread_list` (`includeSubagents: true`, target `projectId`,
   `limit: 50`). Page with `nextCursor` as `cursor` for at most three pages per project, stopping early when
   covered or exhausted. Use relevant subagents' `parentThreadId` values as candidate Train IDs.
3. For remaining gaps, read a retired Tower's `Report Locator` only if the user explicitly included that Tower
   in the read-only retrospective audit. This never relaxes [incoming Tower isolation](handover.md#4-incoming-tower).
4. Treat all hits as candidates only. Have the sample shard verify each in the Train thread against the actual
   PR URL and recorded full `Head SHA` as below. Mark unresolved samples unavailable.

### Sample Shards (Sharded Exploration)

Use `Sharded Exploration` for 1–8 non-overlapping sample shards. Read each Code Train's full private report in its
**Train thread** via [Readback Lookup](roles/coder-closeout.md#readback-lookup) against the shard's recorded head
SHA. Also accept legacy unmarked full reports in the Train thread (`PR:` + `Head SHA:` + `Review Tally:`) on an exact
PR and Head SHA match. If neither a matching marked report (or verified delta chain) nor a matching legacy unmarked
report exists in the Train thread, mark that sample as unavailable. Accept both legacy `Review Tally` and
`Review Tally (R1)` without double-counting the same report, keeping R2 new findings separate.

```text
Shard Scope: <non-overlapping thread links, PRs, dataset paths, or recorded Git refs and SHAs, plus any
             previously approved retrospective proposals>
Questions:
1. Per-Ticket execution: For each Ticket, record the actual model ID and effort used, first-pass gate
   results, and rework rounds.
2. Closeout review metrics: From each Train thread's private closeout report (marked `[Closeout Report]` /
   verified delta baseline, or legacy unmarked full report on exact PR + Head SHA match), record Review
   Scores (author, reviewer, round, review mode), Review Tally (R1) (accepting legacy Review Tally without
   double-counting the same report; list R2 new findings separately), and the Rejection List (or mark the
   sample unavailable if no exact PR + Head SHA match exists in the Train thread).
3. Excessive Defense audit: Count Excessive Defense findings, accepted removals, and rejections backed
   by real trigger paths.
4. Friction and defects: Record evidenced review false positives, scope-expanding suggestions, missed
   findings, unwarranted stops, high-effort repetition, and stalled runs.
5. Time and outcomes: Record observable work time apart from queue, CI, polling and approval waits, and
   later quality signals: rollbacks, patch Tickets, Supersedes, visual rejections and escaped defects.
6. Prior retrospective: For each previously approved retrospective proposal, record whether it landed
   (Ticket, PR or SHA) and how its verification metric changed.
7. Cite a source for every observation, or report "Not found" when absent in scope.
```

### Trace Shard (Sharded Exploration)

Dispatch one `Trace Shard` when threads are in scope, to sample the runtime request traces that Closeout Reports
omit. Include its budget and questions verbatim in the prompt.

```text
Shard Scope: <Tower thread links, including at least one segment with no Closeout (inventory only, a
             cancellation or a stall before dispatch) when available, plus at most two representative
             Train thread links>
Budget:
- Read each thread's metadata first with `t3_thread_read` (`limit: 1`) and size it against
  `<skill-dir>/docs/handover.md#1-checkpoints-and-thresholds`; cite that section instead of copying values.
- Profile-scan with `view: "activity"` and `maxCharsPerItem` of at most 300, then drill into anomalous
  items only by `itemId` (with `textOffset` for cut-off text).
- Stop at 30 paged reads per shard and report the rest as "Not found (wider search needed: <target>)".
- Keep raw trace payloads inside this shard: report aggregated signals citing each request window (thread
  and item range).
Questions (answer per phase: cold start, inventory, dispatch, execution, review, closeout):
1. Request waste: Which calls were redundant or skippable, which large or truncated payloads were reread
   in full, and which on-demand documents were read on the routine path?
2. Handoffs: How many Tower generations ran, and which gaps appeared from Brief to Train or Train to Tower?
3. Human intervention: Count user corrections, unblocks and redirections, with the cause of each.
4. Stops and disputes: For each stop or dispute, cite the conflicting clause and the action it blocked.
5. Errors and fallbacks: Which document or host tool schema errors occurred, and which fallbacks were
   forced?
6. Time: Split observable work time from queue, CI, polling and approval waits.
7. Cite a source for every observation, or report "Not found" when absent in scope.
```

### Workflow Investigation (Deep Exploration)

Use `Deep Exploration` for one workflow investigation spanning the full retrospective scope. Include all seven
questions verbatim in the prompt.

```text
Scope: <repository instructions, gate entry points, CI, workflow state transitions, prompt procedures,
       routing tables, and recorded Git refs and SHAs>
Questions (provide cited Evidence from actual repository instructions, gate entry points, CI, workflow
state transitions, prompt procedures and routing tables, or explicitly note an absence of samples):
1. Navigation: Where did locating files or dependencies take time, and which entry point needs a
   clearer pointer?
2. Automated checks: Could an existing check or tool catch an observed failure or replace a repeated
   action, and does the gate or CI run it? Propose a new zero-dependency script only for a frequent action
   with stable inputs, mechanically verifiable output and a net saving.
3. Coding standards: Which missed rules can be checked mechanically and which need a clearer judgment
   criterion?
4. Global instructions: Which standing rules belong in project procedures, coding standards or
   automated checks?
5. Tool cost: Which instructed calls repeat, emit excessive output or take too long, and what cheaper
   path keeps the same decision? Name the `Trace Shard` phase and signal that would confirm each.
6. Ineffective instructions: Which rules repeat, are outdated, are observably harmful or are replaced by a
   mechanical check? Give each rule's trigger eligibility and read point, and the `Trace Shard` stop or
   dispute signal it bears on.
7. Information access: Which decisions lacked read-only access to logs, documents or services?
```

Use answers to these seven questions in step 3 to explain mixed Tracks, spurious `Blocked by` edges, imbalances
between Iteration Check and Final Gate, failed batch routing or deduplication, missed state transitions and
stalled queues. Confirm answers 5 and 6 against `Trace Shard` request windows and stop or dispute Evidence, and
mark them uncertain without it.

## 2. Two-Stage Decision Gate

Present retrospective findings in two gated stages in the user's language, ordering findings by severity. Render
the Stage 1 efficiency comparison and bottleneck overview as a `retro` card and show it with `html_preview` then
`html_render` by `path` per [HTML Card Rendering](dispatch-reference.md#html-card-rendering) when supported;
otherwise use Markdown tables.

### Analysis Guardrails

Apply these guardrails in step 3 before mapping findings to proposals:

1. **Same-driver cost.** Compare cost only within one driver and label it; across drivers compare only
   driver-neutral metrics such as calls, rounds, stops and waits. Read `itemCount` only together with character
   volume or truncation events.
2. **Stratified samples.** Compare within the same Track and [PR Budget](pr-budget.md) `VERDICT` (keeping elastic size
   bands decoupled from quality scores), preferring paired dual reviews on the same SHA. One trace can establish a
   wasted call, but a routing or effort change needs at least n = 5 comparable samples per compared model; below that,
   mark it uncertain.
3. **No deletion for absence.** Never delete a rule only because no trigger was observed. Exempt safety,
   outbound, irreversible-action and ADR rules from deletion. Delete only rules that are observably harmful or
   already enforced by a mechanical check; consolidate duplicates into one source and move low-frequency rules
   behind a read trigger instead.
4. **No metric targets.** Keep retrospective metrics out of Train role docs and Briefs so Trains cannot optimize
   for them.
5. **Internal trace IDs.** Keep raw thread IDs, item IDs and paths in internal reports; public Ticket drafts
   describe patterns only and pass [Outbound Check](outbound.md).
6. **Structural root-cause and subtraction check.** For bloat, repetition or workflow friction, first evaluate
   whether deleting redundant rules (within guardrail 3), externalizing structured state or adding a deterministic
   script eliminates the root cause; propose new prompt clauses only when subtraction, externalized state or
   deterministic checks cannot solve it.

### Section 1: Exploration Summary and Model Comparison

Summarize shard sources (thread links, dataset paths or recorded Git refs and SHAs) and core counts, including this
retrospective's own call count (dispatcher calls plus each exploration's count), then compare execution and review
results grouped by actual model ID and effort.

**Execution Efficiency Table**

| Column | Required Contents |
| --- | --- |
| `Model ID` | Actual model ID used |
| `Effort` | Fixed effort applied |
| `Samples (n)` | Ticket or run count |
| `First-Pass Gate` | Pass count and rate |
| `Rework Rounds` | Count or distribution of rework rounds |
| `Stops & Repeats` | Unwarranted stops, high-effort repetition and stalled runs |
| `Role Fit` | Mismatched role, excessive effort or substitute signal |

**Review Efficiency Table**

| Column | Required Contents |
| --- | --- |
| `Author / Reviewer` | Author model, reviewer model, round and review mode |
| `Samples (n)` | Review count |
| `Review Scores` | Scores by author, reviewer, round and review mode |
| `Review Tally (R1)` | R1 unique accepted, overlapping accepted and rejected counts (compat with legacy `Review Tally`, no double-count; R2 new findings separate) |
| `Excessive Defense` | Share of findings, accepted removals and real-trigger rejections |
| `False Positives & Misses` | Evidenced false positives per step 3 from the Rejection List, plus missed-finding examples |

### Stage 1: Root Cause and Direction Decision

Present evidenced root causes, confidence, a comparison of symptom-level patches vs. structural or subtractive
alternatives (applying guardrail 6), trade-offs and a clear recommendation via the `retro` card (without changing
its fields) plus concise supporting notes; keep the detailed model comparison tables in Section 1 available for
inspection.

- **No premature Ticket drafts:** **Never emit full Ticket drafts in Stage 1.** Limit Stage 1 output to root
  causes, direction options, trade-offs, scope and verification criteria.
- **Direction approval boundary:** **Stop and wait for explicit user confirmation of scope and direction.**
  Direction approval authorizes in-chat Ticket drafting in Stage 2 only; it never authorizes external writes.

#### Layered Improvement Proposals

Map every finding, including `Trace Shard` signals, to one of three layers and one `Bottleneck Overview Table`
row without changing the `retro` card fields. Show at most five rows by severity to limit approval fatigue and
count the rest in card `notes`. In `Evidence & Confidence`, record the phase, observed requests, sample size and
uncertainty; in `Proposal & Verification`, record the symptom patch vs. structural/subtractive option (guardrail
6), the trade-off and recommendation, the decision it keeps and the next-round verification metric.

1. **Routing and effort.** Proposed role reassignments, effort adjustments or substitute slots backed by Section 1.
2. **Deterministic gates and code.** Gate, script, linter, CI, externalized state or code changes for
   mechanically checkable failures.
3. **Procedural navigation and Project Ledger.** Point readers from existing entry points to the single
   authoritative rule, specifying when to read it and how to tell the work is complete; delete or consolidate
   rules only under guardrails 3 and 6.

**Bottleneck Overview Table**

| Column | Required Contents |
| --- | --- |
| `Severity` | Highest severity first |
| `Layer` | Routing/effort, deterministic gate/code or procedural navigation/Project Ledger |
| `Bottleneck` | Specific workflow or gate failure diagnosed in step 3 |
| `Evidence & Confidence` | Cited source, sample size and uncertainty flag per step 3 |
| `Proposal & Verification` | Symptom patch vs. structural/subtractive option, recommendation, trigger pointer (when to read) and completion criterion |

### Stage 2: Ticket Drafting and Publish Approval

Enter Stage 2 only after explicit user confirmation of the Stage 1 scope and direction.

- **In-chat Ticket drafts:** Draft concrete Tickets for approved code, gate and domain rule changes under
  sections 2–3 of [Babbage Tickets](../../babbage-tickets/SKILL.md), naming each draft's target GitHub
  repository, labels and dependencies (`Blocked by` / Supersede), alongside any concrete routing or Project
  Ledger edits. Keep all drafts in the current conversation.
- **Publish approval gate:** **Stop and wait for explicit publish approval before any external write.** Leave
  files, Git refs, routing tables, Project Ledger and the Issue tracker unchanged until the user approves the
  specific drafts and actions.
- **Outbound check before step 5:** Before executing approved writes in `/babbage-retro` step 5, sanitize and
  pass [Outbound Check](outbound.md) for each new Ticket title and body and any clarification or Supersede
  comment.
