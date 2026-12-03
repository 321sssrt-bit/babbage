---
name: babbage-retro
description: Review model efficiency and workflow bottlenecks, propose improvements, and draft Tickets.
disable-model-invocation: true
---

# Babbage Retro

Dispatch from the current session; a standalone Retrospective starts with scope and skips Tower pinning.
Stay read-only until explicit approval in step 4. Use English for internal prompts/reports, the user's language for
presentation/approval, and the target repo's language for published Tickets.
`<skill-dir>` is the sibling directory `../babbage` (roles, scripts, vendor docs); expand it to an absolute path
before running commands or passing paths.

## 1. Set Read-only Scope and Routing

- Default to recent Tower threads, completed or troubled Trains and their PRs in this project, or use user-named
  thread links, dataset directories or repos. Use `t3_thread_search` for initial lead discovery — it searches active
  threads only, skips subagent threads and is not exhaustive — while sizing shards from indexes, directory listings,
  counts and lightweight metadata, keeping step 2's bounded `activity` drill-down and sample verification. Ask for
  clarification only if the target cannot be identified.
- Follow §1–2 of [Routing Rules](../babbage/docs/routing.md) for read-only routing. Use existing Git refs, record
  each ref and SHA, keep refs unchanged and skip `git fetch`. Apply user-selected models to named shards and resolve
  the rest via `Sharded Exploration` and `Deep Exploration`. Check local availability and fixed effort before
  dispatch; if missing or unavailable, stop and direct the user to `/babbage-setup` (`$babbage-setup` in Codex).

## 2. Run N+1 Parallel Read-only Explorations

Dispatch locally with `delegate_task` (`isolation: "shared"`, `mode: "async"`), explicit `target.providerInstanceId`,
`target.model`, `target.options` and a `title` under [Thread Titles](../babbage/docs/thread-titles.md). Start each
prompt with expanded `Role instruction: Read <skill-dir>/docs/roles/explorer.md first.` and `Skill dir: <skill-dir>`.
Cite a source for every observation.

Read [Exploration Prompt Templates](../babbage/docs/retro-reference.md#1-exploration-prompt-templates-and-checklists)
first. Dispatch N `Sharded Exploration` shards (sample shards plus a `Trace Shard` when threads are in scope) and one
`Deep Exploration` covering all seven questions. Collect all reports before concluding; dispatch at most one extra
read-only investigation if a shard needs wider scope, keeping full session/log/dataset reads inside shards.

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

## 4. Present Three Sections for Approval

Before presenting, read
[Report Format](../babbage/docs/retro-reference.md#2-three-section-report-format-and-table-specifications).
Draft code, gate and domain rule changes under sections 2–3 of [Babbage Tickets](../babbage-tickets/SKILL.md).

**Stop for explicit approval.** Keep drafts in the current conversation and leave files, Git refs, routing
tables and the Issue tracker unchanged until the user approves specific actions. Sanitize and pass
[Outbound Check](../babbage/docs/outbound.md) for each new Ticket title and body and any clarification or
Supersede comment before publishing.

## 5. Execute Approved Actions

Apply only approved routing and Project Ledger updates. To publish approved Ticket drafts with their approved
target, labels and relationships, follow [Publish and verify](../babbage-tickets/SKILL.md#4-publish-and-verify).
Report the verified result to the user and settle a standalone Retrospective with `t3_thread_organize`
(`action: "settle"`).
