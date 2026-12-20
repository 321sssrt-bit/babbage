# Ticket Drafting and Publishing Reference

On-demand slicing, draft template, label binding, and GitHub publishing reference for `/babbage-tickets`.
Read anti-bundling and atomic split rules in step 2, section 1 before composing drafts in step 3, and section 2
before any GitHub write in step 4.

## 1. Draft Structure and Label Binding

Before drafting, verify every assumption each Ticket depends on against the target repository's real source code at
the dispatch base (reuse anchors already verified in this session at the same base; dispatch a read-only exploration
for large repos). Show each proposed title with its Track prefix, estimated handwritten lines, deliverable, blockers,
labels, and parent if applicable. In the chat draft review (not in the GitHub Issue body), also list each draft's
**Grounded Assumptions** — the verified architectural premises and real code anchors (`path` / symbols) the slice
depends on — so the user can catch architectural errors before publish. Use this body structure with headings in the
target repository's language:

- **What to build**. Open with a sentence naming the single behavior or contract that changes, not an umbrella verb
  such as "improve" or a parallel multi-outcome list. Then give constraints, scope, and the **stable module ownership
  and interface boundary** (who owns the interface, who calls through it, and which module internals must not be
  coupled directly). For an indivisible atomic refactor phase expected to enter the Yellow or Orange Elastic Audit Band
  under [PR Budget](pr-budget.md#verdicts-and-flags), state its single atomic boundary here as well as in the draft
  review. Keep it independent of likely-to-change file paths or implementation snippets. Inline a minimal prototype
  excerpt when it defines a contract that a prose summary would lose.
- **Acceptance criteria**. Use checkboxes with observable conditions. Specify the relevant existing gates and
  runtime Evidence. For visual work, name the page and viewports or the render entry, samples, and dimensions.
  Under [Web Capture Specs](roles/viewer.md#web-capture-specs), full-page web specs must use real-device parameters
  (the default matrix or a named real device / standard desktop resolution with `@<DPR>x`, never invented CSS
  breakpoint widths), and embedded components must declare explicit `host-container:` specs.
- **Blocked by**. Show the immediate prerequisites in the draft. Publish them as native GitHub relationships.

### Anti-Bundling and Atomic Splits

Run this per-Ticket gate during step 2 slicing and again during step 3 draft review before presenting or publishing
drafts:

- **Single-outcome anti-bundling self-check.** Verify every draft delivers exactly one independent outcome (one
  feature, one fix, or one uniform mechanical migration) before presenting it:
  - **No grouping to cut ticket count.** Never merge multiple independently verifiable features into one Ticket by
    architecture or code layer, module directory, end-to-end delivery chain, or unlock wave.
  - **No parallel multi-outcome lists.** Never put `"A + B + C"` or an enumerated list of distinct deliverables in a
    Ticket's title or `What to build`.
  - **Mandatory split rule.** Whenever the user could accept one deliverable and defer another, split them into
    separate Tickets while keeping each outcome's own code, tests, and docs together.
- **Atomic refactor split protocol.** Split large refactors into phases along **atomic compilation and
  single-source-of-truth contract boundaries** so every phase builds cleanly, passes gates, and preserves one
  authoritative owner per contract:
  - **No line-count half-measures.** Never slice a single atomic migration just to meet a line count in a way that
    leaves duplicate sources of truth (dual truth) or dead intermediate interfaces.
  - **Expand–contract only for real consumer migration.** Sequence expand–contract Tickets (expand, migrate consumers,
    remove old contract) only when migrating consumers genuinely requires staged PRs, never as an artificial line-cap
    shim.
  - **Elastic Audit Bands for indivisible phases.** A complete, indivisible atomic migration phase may enter the Yellow
    or Orange Elastic Audit Band under [PR Budget](pr-budget.md#verdicts-and-flags) without artificial splitting. Note
    its single atomic boundary explicitly in the draft review and `What to build` so reviewers and Tower can verify why
    it cannot be split further.

### Parent Attachment and Label Binding

- Attach Tickets as sub-issues only for an agreed existing parent or when the user requests a parent. Confirm the
  parent before publishing.
- Derive each draft's Track label from its prefix with the mapping in [Tracks](../SKILL.md#1-tracks) and show it
  in the draft; it reaches GitHub only on publish.
- The Track label is bound to the prefix: the user changes it only by changing the prefix and never removes it
  alone. Re-derive and show it after each prefix change. If the user rejects the pairing, pause publishing that
  Ticket.
- The default management label is the repository's declared equivalent or `ready-for-agent`. Let the user add or
  remove management and other ordinary labels, which do not affect dispatch eligibility.

### Partial Visual Tickets

When splitting a page's visible changes across multiple Tickets on a user-approved Integration Branch:

- For a new full-page UI, keep an upfront skeleton Ticket for human direction sign-off and never mark it as a
  Partial Visual Ticket.
- Mark each qualifying split visual slice explicitly as a `Partial Visual Ticket` in `What to build`, and name
  its convergence owner under [Partial Visual Tickets](pr-ops-branches-recovery.md#partial-visual-tickets):
  assign montage-only convergence (no additional repository diff) to the Integration Branch closeout PR, and draft
  a designated convergence Code Ticket (`Blocked by` every Partial Visual Ticket it converges) only when
  convergence delivers a real, non-empty repository diff, noting its baseline source so Tower binds
  `Visual Baseline:` at dispatch.
- Keep the Ticket's page and viewport or render capture specs in `Acceptance criteria` so in-Train `Viewer` capture
  still runs as low-cost AI Evidence.
- Follow [Partial Visual Tickets](pr-ops-branches-recovery.md#partial-visual-tickets) for waiver, baseline and
  sign-off rules.

### Batch Integration Test Tickets

For a user-approved Integration Branch batch with cross-module runtime contracts:

- Keep individual feature child Tickets focused on minimal contract regression, and explicitly plan one dedicated
  batch-end integration test Ticket (`Blocked by` the prerequisite feature child Tickets) to verify cross-module
  seams and end-to-end behavior.
- Batches without cross-module runtime contracts (such as pure documentation migrations) may omit this Ticket;
  record the non-applicable reason in the batch plan.
- Explicitly declare batch integration test authorization in the Ticket's `What to build` section, naming the
  cross-module seams and end-to-end scope covered. User approval of the draft grants test authorization — never
  edit a published Ticket body to add or change it.

## 2. GitHub Publishing and Readback

Ordinary Ticket publishing, retrospective proposals and user-gated [Supersede](pr-closeout-exceptions.md#supersede)
(any change to acceptance criteria, product, architecture/public interfaces, visual scope or batch scope) require
explicit user approval of drafts first. Direct Tower writes authorized under `Continuous Advance` —
[Seam Review](pr-ops-branches-recovery.md#integration-branches) repair Tickets, pure-engineering
[Supersede](pr-closeout-exceptions.md#supersede) and confirmed
[Baseline Failure Isolation](pr-closeout-exceptions.md#baseline-failure-isolation) follow-up Tickets — follow the
exact same [Outbound Check](outbound.md), dependency-order publishing, native relationship, readback and
partial-failure recovery steps below.

1. **Create labels and Issues in dependency order.** Use GitHub Issues. Check the approved label names, including
   Track labels, and create or edit missing ones via GitHub CLI/REST (`create_issue` cannot create or modify labels).
   Create the approved Tickets with those labels via `create_issue` in dependency
   order, with parents and blockers before dependents. Record each Issue URL and number and add the approved
   relationships as soon as their endpoints exist.
2. **Attach native relationships.** T3 Issue tools lack native `dependencies/blocked_by` and `sub_issues`, so use
   GitHub REST via `gh api`. Under `repos/{owner}/{repo}/issues`, POST to
   `/{dependent_number}/dependencies/blocked_by` with numeric `issue_id` set to the blocker ID. POST to
   `/{parent_number}/sub_issues` with numeric `sub_issue_id` set to the child ID. The request bodies take GitHub
   REST Issue IDs. The paths take repository Issue numbers.
3. **Read back.** Read back each Issue's actual title, labels, opening `What to build` sentence and state via
   `read_issue` ([Issue Reads](dispatch-reference.md#ticket-selection-branches)), plus native blockers
   and parent or sub-issue relationships from GitHub and compare them with the approved draft. The title prefix
   must match the draft, and the Issue must carry exactly one Track label, the one mapped from that prefix. For
   REST readback, GET the dependent's `/dependencies/blocked_by` and the parent's `/sub_issues`.
4. **Return verified output or recover from failures.** Return verified Issue URLs and relationships. If a write
   fails or has an uncertain outcome, read back before retrying: use `read_issue` / `list_issues` for Issues, GitHub
   CLI/REST for repository labels, and step 3's REST GET (`/dependencies/blocked_by` and `/sub_issues`) for native
   relationships — retry only when readback confirms the write is absent, then report what remains unfinished. Report
   any partially published batch with its URLs and outstanding writes.
