# Target Repository Root Document Audit

Read current files from the Git worktree root, including uncommitted changes. Audit effective entry points, gates and
linked extensions. Use the user's language. Keep the audit read-only until its concrete edits are approved.

## 1. Cross-driver entry points

- Read `AGENTS.md`, `CLAUDE.md`, `AGENTS.override.md` and `GEMINI.md`. Resolve active instructions, overrides and
  additions using the drivers in effective routing and their host loading rules. Claude loading also depends on the
  version and SDK `settingSources`. Effective routing combines the configured or proposed local table with validated
  repository overrides from section 4.
- If `CLAUDE.md` exists without `AGENTS.md` (including a `CLAUDE.md`-only repository), report a hard conflict
  regardless of the drivers in effective routing because Babbage runtime skills read only optional `AGENTS.md` and
  `CONTRIBUTING.md`, not `CLAUDE.md`. Propose migrating the rules into `AGENTS.md` (with a same-directory relative
  symlink or `@AGENTS.md` import shim in `CLAUDE.md` when `claudeAgent` needs it) or establishing an `AGENTS.md`
  entry point. If only `AGENTS.md` exists and routing includes `claudeAgent`, report a compatibility note and
  propose a relative symlink or import shim when appropriate.
- The standard single source is the body of `AGENTS.md`, with a same-directory relative symlink or `@AGENTS.md` import
  in `CLAUDE.md`. For symlinks, verify `core.symlinks` is unset or true and the link is readable. Imports point from
  `CLAUDE.md` to `AGENTS.md` only.
- With multiple entry points, resolve in-repository relative symlinks and imports before comparing effective rules.
  Report broken, cyclic, absolute or out-of-repository symlinks as separate structural errors. Read within the worktree.
  Report substantive conflicts and active gates or contracts missing from one entry point. Keep valid driver additions.

## 2. Test and comment budgets

- Report a hard conflict if the repository requires new unit or integration test files or cases for every Ticket or
  change, or line-by-line comments in internal functions. Accept a coverage floor that maintains existing coverage,
  and doc comments on public or exported interfaces. A dedicated test infrastructure Ticket can authorize focused tests.

## 3. Autonomous execution and PR flow

- Report a hard conflict for rules that require approval before edits, starting services or testing, ban automated
  commits, pushes or PRs, mandate Draft PRs, require direct pushes to the default branch, or allow agents to merge.
  Accept restrictions on ordinary solo sessions where explicitly scoped. When a batch needs a human decision before
  merging, use the existing PR-only brake.

## 4. Gates and extension pointers

- Compare gates in `AGENTS.md` and `CONTRIBUTING.md` (and check any `CLAUDE.md` for drift or conflicts). Report a
  hard conflict for materially conflicting commands, missing scripts, or missing gates in both `AGENTS.md` and
  `CONTRIBUTING.md` (gates listed only in `CLAUDE.md` do not satisfy runtime preflight). Gates in just
  `CONTRIBUTING.md` suffice. Combine separately listed gates for different stacks.
- Follow active root document pointers in `AGENTS.md` and `CONTRIBUTING.md` to the issue source, such as
  `docs/agents/issue-tracker.md`. Report a hard conflict if another source explicitly replaces GitHub Issues. Keep
  parallel references and supplemental boards.
- Check Track declarations and override pointers in `AGENTS.md` and `CONTRIBUTING.md`, such as
  `docs/agents/babbage.md` and `docs/agents/babbage-routing.md`. Report unlinked extension files, pointers present
  only in `CLAUDE.md`, broken or conflicting pointers, and invalid formats as hard conflicts. Check Track prefixes,
  `Visual Workflow: yes | no` flags (accepting existing
  `Visual Car` declarations per
  [Custom Track Declarations](../babbage/docs/dispatch-reference.md#custom-track-declarations)) and screenshot
  requirements for Visual Tracks. Report
  a hard conflict for a Custom Track whose slug is missing, invalid, or a case-insensitive duplicate of a built-in
  Track label or another Custom Track's slug under [Tracks](../babbage/SKILL.md#1-tracks).
- Validate explicitly linked three-column overrides against the routing rules and bundled example's three-column
  table, accepting any of the 13 built-in slots, any unique, non-empty `Code: <name>` custom Track slot row, an
  optional `Runner` row (at most one; omitting it inherits effective `Code: Backend`), and at most one existing valid
  `Hygiene` row (ignored without triggering reconfiguration). Report any missing or other header, malformed row,
  duplicate slot or other slot label as a structural error and use local routing until the override is valid.
- Resolve model matches under [Account Pools](../babbage/docs/routing.md#account-pools) and check effort and Model
  Family diversity in the merged routing. Reuse the current capability lookup.
  Search by short name only for omitted models in structurally valid overrides. Apply only validated override tables.
  Report override problems here and keep the fast path for a healthy local table in the bundled format.

## 5. Report and resolve

On an initial repository onboarding audit with no Custom Track declared and no Track declaration conflict, include a
non-blocking note in the report. Point to
[Custom Track Declarations](../babbage/docs/dispatch-reference.md#custom-track-declarations) for project-specific
Tracks and [Code Slot Lookup](../babbage/docs/routing.md#code-slot-lookup) for the optional `Runner` slot. The user
can skip both and continue with defaults. If they opt in, preview the declaration, root pointer and any override
changes together and obtain explicit repository approval before applying them, independently of any local preview.

For each finding, give the file and line number, original text and specific conflict or compatibility note. For missing
items, give the expected location and mark the omission. Preview fixes for actionable findings. In every override
edit preview, use the user's language for the three headings, role names and explanations. Append the exact English
slot in parentheses to each translated role. For English users, show the English headings and slots once. Keep
selectors and effort notation as proposed. Explain that the approved override will use the bundled English header and
slot labels.

Ask the user to explicitly choose for each proposed edit. Approval of the local routing preview applies only to the
local file.

1. **Apply the preview.** Preserve the original rules for ordinary solo sessions and scope them accordingly. Independent
   Tower worktrees follow the Dispatch Brief's authorization, formal PR flow and test budget. Use the single-source
   approach from section 1 when aligning entry points and retain valid driver additions. Fix confirmed broken pointers,
   missing gates or invalid formats. Write approved override edits in the bundled format. Update only the selected roles
   and their root document pointer. If the user keeps two synchronized regular root files, update the pointers in both
   and read back for parity.
2. **Defer.** Leave the item's files intact and explain that unresolved hard conflicts may require later Trains to stop
   for a decision.

Tell the user where to commit and push target repository changes for new independent worktrees to pick them up.
Overrides and their root document pointers go to `origin/<default-branch>`. Other edits take effect from the Dispatch
base, either `origin/<default-branch>` or the active `origin/<integration-branch>`.
