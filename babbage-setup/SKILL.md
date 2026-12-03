---
name: babbage-setup
description: Configure or check local Babbage routing and audit repository root documents.
disable-model-invocation: true
---

# Babbage Setup

Use the user's language for questions, previews and reports. Keep private routing values and absolute machine
paths out of outbound artifacts. `<skill-dir>` is the sibling directory `../babbage`. Resolve it to an absolute path.

Local table: `${XDG_CONFIG_HOME:-$HOME/.config}/babbage/routing.md`.

## 1. Inspect the current setup

1. Locate the Git worktree root (`t3_worktree_status` / `t3_worktree_list` may assist optional discovery under the
   `git worktree list --porcelain` truth boundary in
   [Environment Cleanup](../babbage/docs/pr-closeout.md#environment-cleanup)). Outside Git or in a Babbage source
   worktree, configure only the local table.
2. Read [Routing Rules](../babbage/docs/routing.md), the
   [Routing Table Example](../babbage/docs/routing.example.md) and the optional local table. Query local
   capabilities once without `search`. Search by short name only when `omittedModels > 0` hides a configured or
   user-requested model.
3. Validate the local table: six bundled columns, standalone review-mode line, 13 built-in slots, unique non-empty
   `Code: <name>` rows, optional `Runner` (omitted inherits effective `Code: Backend`) and optional valid `Hygiene`
   (ignored per Routing Rules §3). Report missing items, duplicates or unknown headers/slots/modes as structural
   errors. Check Model Family diversity and availability; in a target repo, run
   [root document audit](root-doc-check.md).
   - Healthy table with no requested changes (target repo fast path): check effective routing with valid overrides
     and report readiness/audit. Skip guide reads, local preview and the preview's optional prompts.
   - On initial setup, structural errors, stale selections or requested changes, prepare the local preview first; in
     a target repo, audit against proposed routing and present both together.

## 2. Prepare, validate and confirm the local table

1. In the local preview, proactively offer project-specific `Code: <TrackName>` slots and an optional `Runner` slot
   for long runs. For custom Tracks, use
   [Custom Track Declarations](../babbage/docs/dispatch-reference.md#custom-track-declarations)
   to explain the required declaration file and its link from the target repo's root docs. Either option can be
   skipped to continue with [routing defaults](../babbage/docs/routing.md#code-slot-lookup).
   Read the [Routing Guide](../babbage/docs/routing-guide.md) for role profiles, leaderboards, preferred benchmarks
   and subscription constraints. Use known information and flag unverified benchmarks or private aliases.
2. Draft the six-column table with 13 built-in roles, existing and requested custom Tracks, `Runner` (if present or
   requested), review mode and open decisions. Localize mode, headers and roles, appending exact English slots to
   translated roles. Keep the proposed values and explain that approval writes the bundled English format.
   Ask about uninferable choices (alias Model Families, channel priority, billing, quotas) with recommendations
   and tradeoffs. Pending aliases do not count as distinct families. Keep drafting, then regroup and recheck affected
   rows and review mode when answers arrive.
3. Validate structure per section 1 and check instance, model, effort, extra options, Model Family diversity and
   visual inputs against capabilities and the routing rules. Flag cross-driver permission requirements. After
   validation and user confirmation, create missing parent directories and write the proposed table in the bundled
   format. If the proposal changes, preview and reconfirm changed rows and review-mode changes before writing.

**Confirm local and repository changes independently.** A generic yes approves only the proposed local table. With
no local preview it authorizes no write. Every target repository edit requires explicit approval of its own concrete
preview, including Track declarations, overrides and their root document pointers.
