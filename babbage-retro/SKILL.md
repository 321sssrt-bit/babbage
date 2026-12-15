---
name: babbage-retro
description: Review model efficiency and workflow bottlenecks, propose improvements, and draft Tickets.
disable-model-invocation: true
---

# Babbage Retro

Dispatch from the current session; a standalone Retrospective starts with scope and skips Tower pinning.
Stay read-only until explicit publish approval in step 4. Use English for internal prompts/reports, the user's
language for presentation/approval, and the target repo's language for published Tickets.
`<skill-dir>` is the sibling directory `../babbage` (roles, scripts, vendor docs); expand it to an absolute path
before running commands or passing paths.

## 1. Set Read-only Scope and Routing

- Use any named repo, batch, dataset, run record or thread link. Default to this project's recent Tower threads,
  completed or troubled Trains and their PRs. Ask only if the target is unclear. Size shards from indexes,
  listings, counts and metadata.
  For threads, use `t3_thread_search` for initial lead discovery (it searches active threads only, skips subagent
  threads and is not exhaustive), retaining bounded `activity` drill-down and sample verification.
- Follow §1–2 of [Routing Rules](../babbage/docs/routing.md) for read-only routing. Use existing Git refs, record
  each ref and SHA, keep refs unchanged and skip `git fetch`. Apply user-selected models to named shards and resolve
  the rest via `Sharded Exploration` and `Deep Exploration`. Check local availability and fixed effort before
  dispatch; if missing or unavailable, stop and direct the user to `/babbage-setup` (`$babbage-setup` in Codex).

## 2. Run Read-only Explorations

Dispatch locally with `delegate_task` (`isolation: "shared"`, `mode: "async"`), explicit `target.providerInstanceId`,
`target.model`, `target.options` and a `title` under [Thread Titles](../babbage/docs/thread-titles.md). Start each
prompt with expanded `Role instruction: Read <skill-dir>/docs/roles/explorer.md first.` and `Skill dir: <skill-dir>`.

Read [Exploration Templates](../babbage/docs/retro-reference.md#1-exploration-prompt-templates-and-checklists) first.
Apply [Read-only Shard Concurrency](../babbage/docs/dispatch-reference.md#read-only-shard-concurrency) across
sample shards, a `Trace Shard` for threads, one `Deep Exploration` and at most one wider follow-up if needed.
Keep full session/log/dataset reads inside shards. Collect all reports before concluding.

## 3. Attribute Model and Workflow Results

- **Model efficiency.** Compare the metrics in
  [Model Comparison](../babbage/docs/retro-reference.md#section-1-exploration-summary-and-model-comparison)
  by actual model ID and effort with sample sizes to identify mismatched roles, excessive effort or slots
  needing a substitute. Count false positives only for evidenced factual errors or scope-expanding suggestions
  in the Rejection List.
- **Workflow and gates.** Use the seven questions in
  [Workflow Investigation](../babbage/docs/retro-reference.md#workflow-investigation-deep-exploration) to
  diagnose workflow and gate bottlenecks. Prefer existing scripts, linters or CI for mechanically checkable
  problems.
- Cite Evidence for every attribution and mark conclusions uncertain when samples are insufficient.

## 4. Two-Stage Decision Gate

See [Decision Gate](../babbage/docs/retro-reference.md#2-two-stage-decision-gate).

- **Stage 1 (Direction):** Present evidenced root causes, patch vs. structural/subtractive options via `retro`
  card; **never emit full Ticket drafts; stop for direction approval** (allows Stage 2 drafting only, no external
  writes).
- **Stage 2 (Publish):** After direction approval, draft per §2–3 of
  [Babbage Tickets](../babbage-tickets/SKILL.md) in chat; **stop for explicit publish approval** before external
  writes; pass [Outbound Check](../babbage/docs/outbound.md) on each title, body and comment.

## 5. Execute Approved Actions

Apply only approved routing and Project Ledger updates. To publish approved Ticket drafts with their approved
target, labels and relationships, follow [Publish and verify](../babbage-tickets/SKILL.md#4-publish-and-verify).
Report the verified result to the user and settle a standalone Retrospective with `t3_thread_organize`
(`action: "settle"`).
