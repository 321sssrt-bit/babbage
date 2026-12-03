# Retrospective Reference

On-demand exploration prompt templates, collection checklists and user-facing report formats for `/babbage-retro`.
Read section 1 before dispatching explorations in step 2 and section 2 before attributing or presenting results in
steps 3–4.

## 1. Exploration Prompt Templates and Checklists

Prepend the expanded `Role instruction:` and `Skill dir:` lines from `/babbage-retro` step 2 to every exploration
prompt, and require the [Exploration](roles/explorer.md) report format ending with the exploration's own tool call
count. For one or two Trains without batch data, use one sample shard and one workflow investigation, plus the
`Trace Shard` when threads are in scope.

### Sample Shards (Sharded Exploration)

Use `Sharded Exploration` for 1–8 non-overlapping sample shards. Collect Train review metrics from each
[Coder Closeout Report](roles/coder-closeout.md#closeout-report).

```text
Shard Scope: <non-overlapping thread links, PRs, dataset paths, or recorded Git refs and SHAs, plus any
             previously approved retrospective proposals>
Questions:
1. Per-Ticket execution: For each Ticket, record the actual model ID and effort used, first-pass gate
   results, and rework rounds.
2. Closeout review metrics: From each Coder Closeout Report, record Review Scores (author, reviewer,
   round, review mode), Review Tally (unique accepted, overlapping accepted, rejected), and the
   Rejection List.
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

## 2. Three-Section Report Format and Table Specifications

Render the efficiency comparison and bottleneck overview as a `retro` card and show it with `html_preview` then
`html_render` by `path` per [HTML Card Rendering](dispatch-reference.md#html-card-rendering) when supported;
otherwise use Markdown tables. Order findings by severity and present all three sections in the user's language.

### Analysis Guardrails

Apply these guardrails in step 3 before mapping findings to proposals:

1. **Same-driver cost.** Compare cost only within one driver and label it; across drivers compare only
   driver-neutral metrics such as calls, rounds, stops and waits. Read `itemCount` only together with character
   volume or truncation events.
2. **Stratified samples.** Compare within the same Track and [PR Budget](pr-budget.md) `VERDICT`, preferring
   paired dual reviews on the same SHA. One trace can establish a wasted call, but a routing or effort change
   needs at least n = 5 comparable samples per compared model; below that, mark it uncertain.
3. **No deletion for absence.** Never delete a rule only because no trigger was observed. Exempt safety,
   outbound, irreversible-action and ADR rules from deletion. Delete only rules that are observably harmful or
   already enforced by a mechanical check; consolidate duplicates into one source and move low-frequency rules
   behind a read trigger instead.
4. **No metric targets.** Keep retrospective metrics out of Train role docs and Briefs so Trains cannot optimize
   for them.
5. **Internal trace IDs.** Keep raw thread IDs, item IDs and paths in internal reports; public Ticket drafts
   describe patterns only and pass [Outbound Check](outbound.md).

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
| `Review Tally` | Unique accepted, overlapping accepted and rejected counts |
| `Excessive Defense` | Share of findings, accepted removals and real-trigger rejections |
| `False Positives & Misses` | Evidenced false positives per step 3 from the Rejection List, plus missed-finding examples |

### Section 2: Layered Improvement Proposals

Map every finding, including `Trace Shard` signals, to one of three layers and one `Bottleneck Overview Table`
row without changing the `retro` card fields. Show at most five rows by severity to limit approval fatigue and
count the rest in card `notes`. In `Evidence & Confidence`, record the phase, observed requests, sample size and
uncertainty; in `Proposal & Verification`, record the cheaper action, the decision it keeps and the next-round
verification metric.

1. **Routing and effort.** Proposed role reassignments, effort adjustments or substitute slots backed by Section 1.
2. **Deterministic gates and code.** Gate, script, linter, CI or code changes for mechanically checkable failures.
3. **Procedural navigation and Project Ledger.** Point readers from existing entry points to the single
   authoritative rule, specifying when to read it and how to tell the work is complete; delete or consolidate
   rules only under guardrail 3.

**Bottleneck Overview Table**

| Column | Required Contents |
| --- | --- |
| `Severity` | Highest severity first |
| `Layer` | Routing/effort, deterministic gate/code or procedural navigation/Project Ledger |
| `Bottleneck` | Specific workflow or gate failure diagnosed in step 3 |
| `Evidence & Confidence` | Cited source, sample size and uncertainty flag per step 3 |
| `Proposal & Verification` | Single authoritative rule or check, trigger pointer (when to read) and completion criterion |

### Section 3: Ticket Drafts

Present Ticket drafts for code, gate and domain rule changes following the slicing and draft review rules linked in
`/babbage-retro` step 4, naming the target GitHub repository for each draft.
