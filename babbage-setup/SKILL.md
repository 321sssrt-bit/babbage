---
name: babbage-setup
description: Configure or check local Babbage routing and audit repository root documents.
disable-model-invocation: true
---

# Babbage Setup

Use the user's language. Exclude private routes and machine paths from outbound content.
`<skill-dir>` is the sibling directory `../babbage`. Resolve it to an absolute path.

Local table: `${XDG_CONFIG_HOME:-$HOME/.config}/babbage/routing.md`.

## 1. Inspect the current setup

1. Locate the Git worktree root (`t3_worktree_status` / `t3_worktree_list` may assist optional discovery under the
   `git worktree list --porcelain` truth boundary in
   [Environment Cleanup](../babbage/docs/pr-closeout.md#environment-cleanup)). Outside Git or in a Babbage source
   worktree, configure only the local table.
2. Read [Routing Rules](../babbage/docs/routing.md), [example](../babbage/docs/routing.example.md) and the local
   table if present. Query local capabilities once without `search`; search by short name only when
   `omittedModels > 0` hides a needed model.
3. Validate the local table: six bundled columns, standalone review mode, 13 built-in slots, unique non-empty
   `Code: <name>` rows, optional `Runner` and valid historical `Hygiene` (per Routing Rules §3). Report missing or
   duplicate items or unknown headers/slots/modes as structural errors. Check
   [Account Pools](../babbage/docs/routing.md#account-pools),
   [option validation](../babbage/docs/routing.md#model-option-validation), Model Family diversity and availability.
   In a target repo, run [root doc audit](root-doc-check.md).
   - Healthy table with no requested changes (target repo fast path): check and report effective routing.
     Skip guide reads, local preview and the preview's optional prompts.
   - On option defects, initial setup, structural errors, stale selections or requested changes, prepare the local
     preview first. Report [Table Health](../babbage/docs/routing.md#required-slots-and-table-health) with the
     proposed audit.

## 2. Prepare, validate and confirm the local table

1. In the local preview, proactively offer project-specific `Code: <TrackName>` slots and an optional `Runner` slot
   for long runs. For custom Tracks, use
   [Custom Track Declarations](../babbage/docs/dispatch-reference.md#custom-track-declarations)
   to explain the required declaration file and its link from the target repo's root docs. Either option can be
   skipped to continue with [routing defaults](../babbage/docs/routing.md#code-slot-lookup).
   See [Routing Guide](../babbage/docs/routing-guide.md) (roles,
   [pools](../babbage/docs/routing-guide.md#account-pool-setup),
   [Light Probe](../babbage/docs/routing-guide.md#light-probe)); flag unverified benchmarks or private aliases.
2. Draft the six-column table (built-in roles, existing/requested custom slots, optional `Runner`, review mode, open
   decisions). Localize the preview with exact English slot labels alongside translations (approval writes bundled
   English). Ask uninferable choices (alias Model Families, channel priority, billing, quotas) with
   recommendations/tradeoffs (pending aliases are not distinct families); regroup and recheck affected rows and review
   mode on reply.
3. Validate per §1, checking instance, model, effort,
   [option validation](../babbage/docs/routing.md#model-option-validation), Model Family diversity and visual inputs
   against capabilities; flag cross-driver permissions. In the preview, explicitly flag and drop unsupported, invalid
   or conflicting `Extra Options` keys before writing the local table. After confirmation, create parent directories as
   needed and write the bundled format; preview and reconfirm changed rows or review mode before writing.

**Confirm local and repository changes independently.** A generic yes approves only a previewed local table (no
preview, no write). Every target repo edit (Track declarations, overrides, root-doc pointers) requires explicit
approval of its own concrete preview.
