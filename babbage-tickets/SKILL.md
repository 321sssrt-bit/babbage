---
name: babbage-tickets
description: Turn engineering context into one or more GitHub Tickets ready for Tower dispatch.
disable-model-invocation: true
---

# Babbage Tickets

Draft and publish GitHub Issues for Tower dispatch. Use the user's language in chat and draft review, and the target
repo's language in Issue bodies. `<skill-dir>` is the sibling directory `../babbage`; expand it to an absolute path
before running commands or passing paths.

## 1. Establish scope

Use the named request, discussion, findings, prototype, spec or GitHub Issue (a diagnosed defect needs no spec).
Read referenced material and Issues via `read_issue`
([Issue Reads](../babbage/docs/dispatch-reference.md#ticket-selection-branches)). Never edit a published Ticket body;
Tower supersedes a wrong one. Read optional
[`AGENTS.md` and `CONTRIBUTING.md`](../babbage/docs/dispatch-reference.md#preflight-edge-cases) at dispatch base for
terminology, Track declarations and Issue rules, grounding assumptions in source code per
[Draft Structure](../babbage/docs/tickets-reference.md#1-draft-structure-and-label-binding). Identify the GitHub repo
first (ask on other trackers); ask only for missing delivery facts or decisions.

## 2. Size and slice

Give every Ticket one Track and one independent outcome delivered by one PR: a feature, a fix, or one uniform
mechanical migration. Follow declared Track prefixes; else pick a built-in Track, prefix and Track label under
[Tracks](../babbage/SKILL.md#1-tracks). Draft a Custom Track only once its declaration has a valid slug there.

- Enforce [Anti-Bundling and Atomic Splits](../babbage/docs/tickets-reference.md#anti-bundling-and-atomic-splits):
  split when the user could accept one outcome and defer another; keep each outcome's code, tests and docs together.
- Give a cross-Track outcome one Ticket per Track. Size by single outcome under
  [PR Budget](../babbage/docs/pr-budget.md) Elastic Audit Bands (never line-golf or drop contract tests). Escalate
  separable product tradeoffs to the user.
- For a new full-page UI with unconfirmed direction, draft a skeleton Ticket first; on an Integration Branch, follow
  [Partial Visual Tickets](../babbage/docs/tickets-reference.md#partial-visual-tickets) for split visible changes. Give
  a declarative data, font or asset batch > 1500 lines its own Ticket; keep smaller ones with their feature.
- Add a `Blocked by` edge only when a Ticket needs the predecessor's output; check for cycles, redundant edges and
  parallelism.
- On a user-approved [Integration Branch](../babbage/docs/pr-ops.md#2-base-and-integration-branches), set it as each
  Ticket's PR base, plan a closeout PR to default, and add one batch-end
  [integration test Ticket](../babbage/docs/tickets-reference.md#batch-integration-test-tickets) when cross-module
  runtime contracts exist (or note why omitted).
- When root docs declare progressive-disclosure or entry-file slimming constraints, place low-frequency details in an
  on-demand reference doc instead of an entry file.

## 3. Review drafts

Follow [Draft Structure and Label Binding](../babbage/docs/tickets-reference.md#1-draft-structure-and-label-binding)
for anti-bundling, body, prototype, parent and label rules.

Present drafts in chat and get explicit user approval for the repo, drafts, labels and relationships before any GitHub
write (except authorized `Continuous Advance` direct Tower writes: Seam Review repairs, pure-engineering
[Supersede](../babbage/docs/pr-closeout-exceptions.md#supersede) and baseline-failure follow-ups). Pass
[Outbound Check](../babbage/docs/outbound.md) for every Ticket title, body, and comment before publishing.

## 4. Publish and verify

After approval and Outbound Check, run
[GitHub Publishing and Readback](../babbage/docs/tickets-reference.md#2-github-publishing-and-readback) and return
verified Issue URLs and relationships.
