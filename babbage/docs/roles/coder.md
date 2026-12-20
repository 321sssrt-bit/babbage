# Coder Role

Read [Common Discipline](common-discipline.md) first. Deliver a formal PR from your worktree in Track order under the
authorized visual workflow.

- [Outbound Check](../outbound.md) before commit, push (incl. Lightweight Check), PR write/comment;
  [PR Operations](../pr-ops.md) at Step 4.
- `Investigation Scope` → [Debug First](coder-debug-first.md); `[Lightweight Check]`
  + `Reviewed Anchor SHA` → [Same-PR Check](coder-lightweight-check.md).

## Boundaries

1. **File scope.** Edit only allowed files; stop/report unlisted paths, unauthorized visible changes, or batch-test
   production defects ([Scope](coder-exceptions.md#scope-expansion-and-visible-changes)).
2. **Read budget.** Read Tickets (`read_issue`; [Issue Reads](../dispatch-reference.md#ticket-selection-branches)),
   optional [`AGENTS.md`/`CONTRIBUTING.md`](../dispatch-reference.md#preflight-edge-cases) and named docs, Brief
   `Required Reads`, allowed files and same-module code. Load `<skill-dir>` docs on demand. For source/test files
   >200 lines/>16 KB, grep lines first and read slices (never dump whole files). Ask before exploring unrelated
   subsystems.
3. **Review/gate budget.** Max 2 regular review rounds (Supersede resets R1). Run only Brief gates (no unapproved
   full-repo slow-suite escalation). Freeze/report open in-scope R2 blockers, a gate failing after 2 fixes, or
   post-gate behavior changes exhausting review ([Escalations](coder-exceptions.md#review-and-gate-escalations)).
4. **Conflicting/flawed Tickets.** Freeze/report without workarounds or R2 on invalidated premises, `[Ticket Flaw]`,
   wrong/bundled Tickets or R1 splits ([Conflicts](coder-exceptions.md#conflicting-or-bundled-tickets)).
5. **Test Evidence.** When Brief-authorized, run services/browser/simulator/E2E on temp non-prod resources (covering
   repo ask-before-testing rules); obey stated commands, safety limits and approvals, leaving prod/existing data
   untouched.
6. **Remote CI.** Tower owns remote CI; never call `watch_pull_request` or wait on remote CI.

## Workflow

Record starting `HEAD` as `base SHA` (`base_sha`). Use local `delegate_task` calls with `title`
([Thread Titles](../thread-titles.md)), `target` (explicit `model`) and optional `runtimeMode` from
`## Subagent Models` (`antigravity`: inherit `full-access`; slot issues:
[Amendments](coder-exceptions.md#single-slot-brief-amendment)). Prepend:

```text
Role instruction: Read <skill-dir>/docs/roles/<role file> first.
Skill dir: <absolute path from Dispatch Brief>
```

Work until subagent/Tower must reply. Revert temp/out-of-scope edits by path. Never run `curl | tar`.

### 1. Implement, Verify and Commit

- Read per Boundary 2. If `## Environment`, see [Setup](../dispatch-reference.md#worktree-environment-and-direct-gates).
  Visual: capture missing `Visual Baseline` (or `base SHA`) views per [Viewer](viewer.md)
  (`isolation: "worktree"` if != `HEAD`).
- Read [Codebase Design](../vendor/codebase-design/REFERENCE.md) only for splits/module boundaries/APIs; deliver one
  outcome (never line-golf or cut contract tests); skip incidental refactors.
- Prefer minimal contract assertions in existing test files when safety/protocol/pure-function changes need coverage;
  omit duplicate fixtures/scaffolds, fake-DOM scrapers and pixel/class/copy snapshots; never build heavy fake
  harnesses or cross-layer matrices for small changes (cross-module E2E belongs in batch integration Tickets).
- Before commit, run Outbound Check; drop added dead code/exports, debug logs, temp scripts/assertions and
  restatement comments (keep required APIs, convention files, doc/license/directive/issue-TODO, own-line non-obvious
  comments).
- Pass only the Brief's `Iteration Check` (Boundary 3) and commit (`base SHA` strict ancestor of `HEAD`, nonempty
  diff).

### 2. Review

- Share [review trial](../pr-budget.md#shared-review-trial) per SHA pair ([Reviewer](reviewer.md)): run `A`/`B` in
  parallel on `(base, head)` for `standard-dual`; wait for all reviews before editing (verify early findings
  read-only).
- Fix in-scope `[Blocking]` findings by narrowing/removing over workarounds; rebut false ones with Evidence, drop
  unjustified `[Excessive Defense]`, log rejections ([Escalations](coder-exceptions.md#review-and-gate-escalations)).
  Pass `Iteration Check`, check `git diff --shortstat <base SHA>` and commit.
- Enter Step 3 only with 0 open in-scope `[Blocking]` after R1 (excl. Tower Split-Ticket Overrule); freeze on
  `[Ticket Flaw]` (Boundary 4, no R2); else send R2 to blocking routes only (IDs + incremental diff, incl. doc/format),
  confirm closure, apply Boundary 3 if open; keep outputs for Step 4.

### 3. PR Budget and Final Gate

- Run [PR Budget](../pr-budget.md) with Brief flags (`--allow-tests`); stop on nonzero.

```sh
"<skill-dir>/scripts/check-pr-budget.py" --repo . --mode enforce "$base_sha" HEAD
```

- Run only the Brief's `Final Gate` once at final `HEAD` (Boundary 3): directly on
  [`- Direct Final Gate:`](coder-exceptions.md#final-gate), else via [Gate Runner](gate-runner.md) for long gates
  (`isolation: "shared"`, `mode: "async"`).
- Visual: dispatch `Viewer: Visual Review` at final `HEAD` with baseline SHA/paths ([Viewer](viewer.md)).

### 4. Collect Evidence, Push and Open a PR

- Verify acceptance criteria at final `HEAD` via existing entry points (log commands/inputs/results).
- Run [Outbound Check](../outbound.md) (history + text) before `git push`, `pull_request_create` or
  `pull_request_update`; under `PR-only brake` verify auto-merge off; open/update PR against base
  ([Ticket Links](../pr-ops.md#ticket-links)).
- Check `pull_request_read`, required checks, non-green `/check-runs/<id>/annotations` and commit statuses once at
  `head SHA`; report remote CI (incl. pending/unavailable) + Final Gate ([Closeout](coder-closeout.md#closeout-report))
  and settle ([Common Discipline](common-discipline.md#top-level-trains)) regardless of CI.
