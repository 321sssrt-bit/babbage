---
name: babbage-cleanup
description: Review cleanup candidates, choose a batch, and deliver a deletion-only PR.
disable-model-invocation: true
---

# Babbage Cleanup

Dispatch from the current session. A standalone cleanup skips Tower pinning and settles at closeout.
Use English for internal prompts, Dispatch Briefs and reports. Use the user's language for candidate reports,
batch selection and release. Use the target repository's language for the PR.
`<skill-dir>` is the sibling directory `../babbage` (roles, scripts, vendor docs). Expand it to an absolute path
before running commands or passing paths.

## 1. Set Scope and Protections

- Use the user's directories and categories; if omitted, pick non-overlapping modules from recent hotspots/layout and
  all five scan categories. List the scope.
- Fetch `origin/<default-branch>` and record its commit as `base SHA`. At that commit, read optional `AGENTS.md`
  and `CONTRIBUTING.md` per [Preflight Edge Cases](../babbage/docs/dispatch-reference.md#preflight-edge-cases),
  plus the glossary (optional) and ADRs for protections and the full PR-level gate. Combine per-stack gates and
  ask for missing commands.
- Exclude files touched by open PRs (list via `pull_request_list`; fetch file lists via GitHub/Git), active Trains'
  allowed change sets (incl. investigation scopes), user-kept items and items rejected for lasting reasons.
- Check local routing, repository overrides, model availability and permissions using
  [Routing Rules](../babbage/docs/routing.md). Use `Sweeper` for scanning and execution and
  `Sweeper Verifier` from a different Model Family. Stop at preflight if a route is missing, unavailable or
  from the same Model Family.

## 2. Run Parallel Read-only Scans

Use one shard per module and check all selected categories within it. Dispatch locally with `delegate_task`,
`isolation: "worktree"`, `mode: "async"` and explicit `target.providerInstanceId`, `target.model` and `target.options`.
Pass a `title` under [Thread Titles](../babbage/docs/thread-titles.md).
Start each prompt with `Role instruction: Read <skill-dir>/docs/roles/sweeper-scan.md first.` and a
`Skill dir: <skill-dir>` line, both expanded. Include the same `base SHA`, the shard, categories and exclusions.
Require English reports.

Prioritize hotspots and keep at most three scans active; refill as results arrive. Deduplicate by
repository-relative path, deletion range or whole file, and exact text. Resolve overlaps to exact deletion units
supported by Evidence. List failed or missed shards and obtain their Evidence before verification.

## 3. Verify, Present, and Recompute the Selected Subset

When scanning or verification yields no candidates, go to step 4 with an empty subset.

1. Use `Sweeper Verifier` to recheck every candidate in both tiers under the scan role's Verification section.
   Reuse the local async isolated dispatch, English handoff and the same `base SHA`. Pass a `title` under
   [Thread Titles](../babbage/docs/thread-titles.md).
2. Group verified candidates by category and tier (Certain or Judgment). Present them via `html_preview` then
   `html_render` by `path` per [HTML Card Rendering](../babbage/docs/dispatch-reference.md#html-card-rendering),
   showing IDs, paths, full line ranges (incl. whole files), deleted counts, Evidence and recommendations. Render
   repo content (paths, excerpts) as plain text. Wait for explicit batch selection.
3. Re-run the Verifier's checks on the selected subset, refresh open PR and active Train exclusions, and apply the
   [Retention Cascade](../babbage/docs/roles/sweeper-scan.md#retention-cascade) to remove collisions and any newly
   referenced items. Report the resulting subset and reasons for removals.
4. Record only explicit long-term retention decisions and reasons in an authorized Project Ledger (or in the handoff
   with persistence details if unwritable). Reassess unselected candidates on a future baseline.

## 4. Dispatch One Sweeper and Obtain Human Release

- If the subset is empty, report "No deletions" in the user's language. Otherwise, fill the Sweeper section of
  [Dispatch Brief](../babbage/docs/ticket-template.md#sweeper) (`<skill-dir>/docs/roles/sweeper-execute.md`), run
  `<skill-dir>/scripts/check-brief.py` per
  [Pre-Dispatch Brief Check](../babbage/docs/dispatch-reference.md#pre-dispatch-brief-check) (stop on failure;
  send the passing text verbatim), and launch one local execution Train with `t3_thread_launch` in an isolated
  worktree from `origin/<default-branch>`. Pass explicit `modelSelection` and a
  [Thread Titles](../babbage/docs/thread-titles.md) `title`; reserve scope and isolated resources, report the
  launch and wait.
- Keep the approved scope reserved during execution. Update the In-Flight Board and exclusions on new
  collisions, queue them with `t3_thread_send` (`mode: "queue"`) and recheck at closeout.
- Follow Closeout Checks and Release in [Train Closeout](../babbage/docs/pr-closeout.md). If actual-base
  drift or gate-driven restorations leave an empty subset, close out as "No deletions". For a PR, present the
  final deletions, reasons for retained items, PR link and current head. Batch selection authorizes PR creation.
  Wait for explicit human release at that head SHA; reverify and re-present if it changes.
- Follow Environment Cleanup in the same reference for completed isolated subagents after reading results and
  archived execution Trains. Settle a standalone cleanup with `t3_thread_organize` (`action: "settle"`).
