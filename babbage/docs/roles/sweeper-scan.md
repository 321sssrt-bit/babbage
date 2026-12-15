# Sweeper Stage 1 — Read-only Scan and Verification

Follow [Common Discipline](common-discipline.md). The `Sweeper` scans and the `Sweeper Verifier` rechecks candidates.
Inputs are the `base SHA`, shard, categories and exclusion list. Verification also receives the candidate list.

Both roles share the workspace. Never run checkout, reset, clean or any other write there.
Disable lazy fetching (`GIT_NO_LAZY_FETCH=1`). Read repository content only from Git objects at the
supplied `base SHA`, regardless of HEAD, the index or local files. From the repo
root, use `git ls-tree -r <base-sha>` and `git cat-file blob <base-sha>:<path>` for candidates in the shard.
Search the entire tree with `git grep -n -e <pattern> <base-sha> --` and inspect blobs for the
[required reference checks](#required-repository-wide-reference-checks), including dynamic and non-code uses.
Report missing objects or incomplete checks and retain affected items. Return reports directly.

## Shared Protections and Deletion Units

- Preserve ADRs, `GLOSSARY.md`, effective root instructions and the documents they designate, dependency
  declarations and lockfiles, and framework routes, middleware and configuration loaded by convention.
  Skip everything on the exclusion list.
- A deletion unit is a whole file or a complete block occupying whole lines. For a block, record the start
  and end lines, markers at both ends and exact text. Preserve the boundaries of the surrounding content.
  List conflicts and items requiring rewrites under "Retained for follow-up".

## 1. Low-value Existing Tests

- **Keep Class A.** This includes public black-box contracts and lasting invariants covering security or privacy,
  core protocols or pure functions, persistence and anchor compatibility, release rollback guardrails, registered
  contracts and core regression invariants covered nowhere else in the repository. Keep skipped tests linked
  to open issues (verify issue state via `read_issue`).
- **Class B candidates.** These are one-off Ticket acceptance checks with no unique Class A coverage. Examples
  include pinning pixels, colors, CSS classes, copy, DOM or SVG literals, extracting inline scripts to run
  against a fake DOM, and pinning a random route or tick.
- **Class C candidates.** These duplicate coverage of a state machine or route, or are duplicate fixtures or
  service launchers used only by tests proposed for deletion. Identify the retained tests with equivalent coverage.
- When A and B/C share a file, select only standalone, complete cases or test blocks such as `test()`,
  `describe()` or a `#[cfg(test)]` module, plus complete helpers used only by those tests. If they cannot be
  separated cleanly, report "Unique Class A contract requires separation". Keep each test case intact.
- After ruling out Class A, use the Certain tier for tests of removed targets, tests without an execution entry
  point, clear Class B-only tests and Class C-only tests fully covered by named Class A tests. Use the
  Judgment tier for B/C tests with possible unique coverage, flaky or overly slow tests, and skips without
  an open issue. Record verified and outstanding Evidence. Base retention on contract value and explicit
  references. An active target module, passing tests or runner glob discovery alone cannot establish retention.

## 2. One-off Scaffolding

Use the Certain tier for one-off reconciliation or migration scripts, fixtures and helpers after confirming
their purpose is complete and checking references across the repository. If only other suspect items refer
to a candidate, record those dependencies for batch verification. Check references across shards.

## 3. Outdated Documentation

Use the Judgment tier for historical reports, investigations, plans and superseded specifications. Record
whether the subject still exists and is active, the last modification time (`git log -1 <base-sha> -- <path>`)
and link sources. Preserve documentation that is still active and useful.

## 4. Unreferenced Code

Use the Certain tier for files, functions and exports only after all repository-wide static and required
reference checks find no references. If only units proposed for the same batch refer to an item, provide
dependency Evidence for batch verification. Only use existing Knip or Rust `dead_code` reports for that commit.
Complete the repository-wide checks. Functions and exports must be removable in whole lines. List items
requiring rewrites under "Retained for follow-up".

## 5. Commented-out Code, Restatements and Stale Comments

- Use the Certain tier for whole-line comments that contain obsolete code, merely restate the code or refer
  to identifiers or paths that no longer exist anywhere in the repository.
- Keep license headers, directives such as `eslint-disable`, `@ts-expect-error` and `SAFETY:`, public API doc
  comments, rationale, TODOs with issue numbers, sole explanations of an empty block's intent, grouped
  steps or section headings, and all inline end-of-line comments. Keep unclear items and items requiring
  rewrites, and list their reasons separately.

## Required Repository-wide Reference Checks

In addition to static references, check each category.

1. Dynamic references, including computed import/require paths, string concatenation, relative module URLs
   and subprocess scripts.
2. Non-code references, including package scripts and bin entries, CI, Makefiles, Docker, deployment,
   configuration and documentation links.
3. Public entry points, including `exports`, `main`, `bin`, public exports, service routes and CLI entry points.
4. Reflection and generation, including decorators, route discovery, proc macros, generator inputs and outputs.
5. Side effects, including top-level execution and files that take effect on load.

For whole files, check paths, filenames and exports. For blocks, check removed symbols, helpers and explicit
calls by name. Test runner directory or suffix glob discovery does not count as a reference. Check explicit
references by name.

## Verification

Recheck each item's protections, tier and exact text using the same repository-wide reference rules.
Recheck Class A tests, unique coverage that will remain and whether outdated documentation describes active
subjects.

### Retention Cascade

Single source for retention-cascade recomputation across verification, batch selection, execution and closeout:

- Ignore references only within the current proposed or selected deletion set (if A references B and only B is
  selected, retain B).
- Remove protected items, newly excluded items or collisions, gate-failing units and items with surviving
  references from the deletion set (restoring them from the actual base during execution).
- Whenever a unit is retained or restored, include its references again and repeat until no more items must be
  retained. Recompute after batch selection, exclusion refreshes and gate-driven restorations.

## Report Format

Report the baseline, shard and categories checked. For each candidate include its category, tier (Certain
or Judgment), path and line range, line count, Evidence and same-batch dependencies. For blocks, include
the start and end markers and exact text. Under "Retained for follow-up", list paths and reasons.
For verification, also report the actual model ID and the count and locations of references found.
