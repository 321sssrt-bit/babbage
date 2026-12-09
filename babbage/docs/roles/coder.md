# Coder Role

Read [Common Discipline](common-discipline.md) first (stage-gate other docs per Boundary 2). Deliver a formal PR from
your worktree (follow Track order/authorized visual workflow).

- **Stage docs (on entry):** [Outbound Check](../outbound.md) before commit, push (incl. Lightweight Check), PR
  write/comment; [PR Operations](../pr-ops.md) at Step 4 (PR writes/comments/rate limits/rebases).
- **Brief branches (if present):** `Investigation Scope` → [Debug First](coder-debug-first.md); `[Lightweight Check]`
  + `Reviewed Anchor SHA` → [Same-PR Check](coder-lightweight-check.md); `Tickets:` with `- Joint Delivery:` →
  [Co-dispatch](coder-exceptions.md#joint-co-dispatch-execution).

## Boundaries

1. **File scope.** Edit only allowed files; stop/report unlisted paths, unauthorized visible changes, or batch-test
   production defects ([Scope](coder-exceptions.md#scope-expansion-and-visible-changes)).
2. **Exploration & read budget.** Read each Ticket via `read_issue`
   ([Issue Reads](../dispatch-reference.md#ticket-selection-branches)), optional
   [`AGENTS.md`/`CONTRIBUTING.md`](../dispatch-reference.md#preflight-edge-cases) and named docs, Brief
   `Required Reads`, allowed files, and adjacent code in the same module. Read `<skill-dir>` docs only when entering
   the step linking them (no preload). For source/test files >200 lines or >16 KB, search line numbers first and read
   bounded slices; never dump or concatenate whole files. Get approval before exploring unrelated subsystems.
3. **Review/gate budget.** Max 2 regular review rounds (Supersede/De-bundle restarts at R1). Freeze/report open
   in-scope R2 blockers, a gate failing after 2 fixes, or post-gate behavior changes exhausting review
   ([Escalations](coder-exceptions.md#review-and-gate-escalations)).
4. **Conflicting/bundled Tickets.** Freeze/report without cutting criteria or starting R2 on acceptance conflicts,
   wrong/bundled Tickets, or disputed R1 split-Ticket blocks
   ([Conflicts](coder-exceptions.md#conflicting-or-bundled-tickets)).
5. **Test Evidence.** When Brief-authorized, run services/browser/simulator/E2E on this Ticket's temp non-production
   resources (covering repo ask-before-testing rules); obey stated commands, safety limits and approvals, leaving
   production/existing data untouched.
6. **Remote CI.** Tower owns remote CI. Never call `watch_pull_request` or wait for remote CI.

## Workflow

Record starting `HEAD` as `base SHA` (`base_sha`). Use local `delegate_task` calls with `title`
([Thread Titles](../thread-titles.md)), `target` (explicit `model`) and optional `runtimeMode` from
`## Subagent Models` (`antigravity`: inherited `full-access`; slot issues:
[Amendments](coder-exceptions.md#single-slot-brief-amendment)). Prepend:

```text
Role instruction: Read <skill-dir>/docs/roles/<role file> first.
Skill dir: <absolute path from Dispatch Brief>
```

Work until subagent/Tower must respond. Revert temp/out-of-scope edits by path. Never run `curl | tar`.

### 1. Implement, Verify and Commit

- Read per Boundary 2. Visual: capture missing `Visual Baseline` (else `base SHA`) views per [Viewer](viewer.md)
  (`isolation: "worktree"` if != `HEAD`).
- Read [Codebase Design](../vendor/codebase-design/REFERENCE.md) only for splits/module boundaries/public APIs;
  target ≤ 350 handwritten lines (or one indivisible outcome); skip incidental refactors.
- Prefer concise contract-test updates when safety/protocol/pure-function changes need coverage; omit duplicate
  fixtures, fake-DOM scrapers and pixel/class/copy snapshots.
- Before committing, run Outbound Check; drop confirmed unused code/exports, debug logs, temp scripts/assertions and
  restatement comments you added (keep required APIs, convention files, doc/license/directive/issue-TODO comments;
  own-line non-obvious comments).
- Pass Iteration Check and commit (`base SHA` strict ancestor of `HEAD`, nonempty diff).

### 2. Review

- Share [review trial](../pr-budget.md#shared-review-trial) per SHA pair ([Reviewer](reviewer.md)): dispatch `A` and
  `B` in parallel on `(base, head)` for `standard-dual`; wait for all concurrent reviews before editing (verify early
  findings read-only).
- Fix in-scope `[Blocking]` findings by narrowing/removing over workarounds; rebut false ones with code/Evidence, drop
  unjustified `[Excessive Defense]`, log rejections (details/`degraded-single`:
  [Escalations](coder-exceptions.md#review-and-gate-escalations)). Pass Iteration Check, check
  `git diff --shortstat <base SHA>`, and commit.
- Proceed to step 3 only when zero open in-scope `[Blocking]` findings remain after R1 (excluding any Tower
  Split-Ticket Overrule); else send R2 to blocking routes only (IDs + incremental diff, incl. doc/format fixes),
  confirm closure per route, apply Boundary 3 if open. Keep outputs for Step 4 Closeout.

### 3. PR Budget and Final Gate

- At final `HEAD`, run [PR Budget](../pr-budget.md) (stop on nonzero exit; `--allow-tests` only per Brief):

```sh
"<skill-dir>/scripts/check-pr-budget.sh" --repo . --mode enforce "$base_sha" HEAD
```

- Run Final Gate once at final `HEAD` (if long, commit + dispatch [Gate Runner](gate-runner.md),
  `isolation: "shared"`, `mode: "async"`); apply Boundary 3 on repeat failures/behavior fixes.
- Visual: dispatch `Viewer: Visual Review` at final `HEAD` with baseline SHA/paths ([Viewer](viewer.md)).

### 4. Collect Evidence, Push and Open a PR

- Verify acceptance criteria at final `HEAD` via existing entry points (record commands/inputs/results).
- Run [Outbound Check](../outbound.md) (history + text) before `git push`, `pull_request_create` or
  `pull_request_update`; under `PR-only brake` verify auto-merge off first; open/update PR against base
  ([Ticket Links](../pr-ops.md#ticket-links)).
- Check `pull_request_read`, required checks, non-green `/check-runs/<id>/annotations` and commit statuses once for
  `head SHA`; report remote CI (incl. pending/unavailable) + Final Gate ([Closeout](coder-closeout.md#closeout-report))
  and settle ([Common Discipline](common-discipline.md#top-level-trains)) regardless of CI.
