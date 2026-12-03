---
name: babbage-tickets
description: Turn engineering context into one or more GitHub Tickets ready for Tower dispatch.
disable-model-invocation: true
---

# Babbage Tickets

Draft and publish GitHub Issues for Tower dispatch. Use the user's language in conversation and draft review.
Write Issue bodies in the target repository's language.
`<skill-dir>` is the sibling directory `../babbage`. Expand it to an absolute path before running commands or passing
paths.

## 1. Establish scope

Use the request, discussion, findings, prototype, spec, or GitHub Issue named. A diagnosed defect needs no spec.
Read referenced material and Issues via `read_issue`
([Issue Reads](../babbage/docs/dispatch-reference.md#ticket-selection-branches)). Never edit a published Ticket body;
Tower supersedes a wrong one.
Read optional [`AGENTS.md` and `CONTRIBUTING.md`](../babbage/docs/dispatch-reference.md#preflight-edge-cases) at
the dispatch base for terminology, Track declarations, and Issue rules. Identify the GitHub repo first (ask if it uses
another tracker). Ask only for missing facts or decisions affecting delivery.

## 2. Size and slice

Give every Ticket one Track and one outcome delivered by one PR: a feature, a fix, or one uniform mechanical
migration. Follow declared Track prefixes; else pick a built-in Track, prefix and Track label under
[Tracks](../babbage/SKILL.md#1-tracks). Draft a Custom Track only once its declaration has a valid slug there.

- Split when the user could accept one outcome and defer another; keep an outcome's code, tests and docs together.
- Give a cross-Track outcome one Ticket per Track. Target ≤ 350 handwritten lines and split larger work into verifiable
  stages when possible; for an indivisible 351–1000-line outcome, note why (Tower dispatches directly under actual-diff
  [PR Budget](../babbage/docs/pr-budget.md)). Escalate > 1000 lines or separable product tradeoffs to the user.
- For a new full-page UI with unconfirmed direction, draft a skeleton Ticket first, then slice; on an Integration
  Branch, follow [Partial Visual Tickets](../babbage/docs/tickets-reference.md#partial-visual-tickets) for split
  visible changes. Give a declarative data, font, or asset batch over 1000 lines its own Ticket; keep smaller ones
  with their feature.
- Add a `Blocked by` edge only when a Ticket needs the predecessor's deliverable; check for cycles, redundant edges
  and parallelism.
- For a large refactor, sequence expand–contract Tickets when consumers must migrate (compatible expansion,
  consumer migration, old-contract removal). On a user-approved
  [Integration Branch](../babbage/docs/pr-ops.md#2-base-and-integration-branches), name it as each Ticket's PR
  base, plan a closeout PR to the default branch, and add one batch-end
  [integration test Ticket](../babbage/docs/tickets-reference.md#batch-integration-test-tickets) when cross-module
  runtime contracts exist (or record why omitted).
- When root docs declare progressive-disclosure or entry-file slimming constraints, place new low-frequency
  details in an on-demand reference doc instead of an entry file; leave other repos unaffected.

## 3. Review drafts

Follow [Draft Structure and Label Binding](../babbage/docs/tickets-reference.md#1-draft-structure-and-label-binding)
for body, prototype, parent and label rules.

Present drafts in chat and get explicit user approval for the repo, drafts, labels, and relationships before any
GitHub write (except authorized direct pure-engineering
[Supersede](../babbage/docs/pr-closeout-exceptions.md#supersede) or `Continuous Advance` Seam Review repair Tickets).
Sanitize and pass [Outbound Check](../babbage/docs/outbound.md) for every Ticket title, body, and comment before
publishing.

## 4. Publish and verify

After approval (or direct Supersede) and Outbound Check, follow
[GitHub Publishing and Readback](../babbage/docs/tickets-reference.md#2-github-publishing-and-readback) and return
verified Issue URLs and relationships.
