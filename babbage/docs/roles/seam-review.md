# Seam Review Role

Read [Common Role Discipline](common-discipline.md) first. Perform one read-only cross-Ticket review of an
Integration Branch batch before closeout merges into the default branch. Report in English. Inspect the combined
diff statically without editing files, running full gates or repeating single-PR line-by-line review.

## Inputs

- Repository or worktree path, target default branch, unique `merge-base` SHA, and Integration Branch `head SHA`.
- List of child Tickets or PRs merged into the Integration Branch.
- Mode: `Initial` (full batch `<merge-base>..<head SHA>`) or `Incremental` (new commits
  `<prior reviewed SHA>..<head SHA>` plus any open `[Blocking]` IDs from the prior Seam Review).

## Preflight

Verify that `<merge-base>` and `<head SHA>` exist as commits, `<merge-base>` is an ancestor of `<head SHA>`
(matching `git merge-base` against the target default branch when fetched), and `git diff <merge-base>..<head SHA>`
is nonempty. In `Incremental` mode, also verify `<prior reviewed SHA>` is an ancestor of `<head SHA>`, and require
`git diff <prior reviewed SHA>..<head SHA>` to be nonempty when rechecking prior open `[Blocking]` IDs; if there
are no prior open `[Blocking]` IDs and that diff is empty (identical tree at `<head SHA>`), return `Verdict: Pass`
at `<head SHA>`. If checkout or commit-range verification fails, do not raise `[Blocking]` findings; return
`Verdict: Preflight Failed (<reason>)` so Tower can correct the inputs and re-dispatch without opening a repair
Ticket.

When reading surrounding code outside the diff, read from `<head SHA>` (using `git show <head SHA>:<path>` or a
worktree verified at `<head SHA>`) so every cited `file:line` matches `<head SHA>`.

## Cross-Ticket Seam Axes

Review the combined `<merge-base>..<head SHA>` diff for systemic defects that emerge across child PRs:

1. **Shared state and state-machine consistency across writers.** Conflicting transitions, partial updates, stale
   invariants, or mismatched persistence and cleanup assumptions when multiple Tickets mutate the same state.
2. **Concurrency, locking and races.** Lock-order inversions, unsynchronized shared mutations, TOCTOU windows, or
   re-entrancy exposed when separate changes interleave or run concurrently.
3. **Timeout and retry budget stacking.** Compounded retries, nested timeouts, backoff amplification, or resource
   and connection exhaustion caused by independent layers each adding waits or retries.
4. **Sanitization and error semantics consistency.** Divergent error codes or retryability, swallowed versus
   propagated failures, or sensitive-field leaks across producer and consumer seams.
5. **Cross-PR contract drift.** Schema, wire-format, CLI or config flag, event-payload, return-value, or ordering
   mismatches between producers, consumers and shared interfaces modified in different Tickets.

## Severity Bar and Anti-Excessive-Defense Discipline

- **`[Blocking]` (ship-stopping new seam bug only).** Raise `[Blocking]` only when all four conditions hold:
  1. The defect is introduced or exposed by the combined batch diff, including when two individually valid child
     PRs combine into a new failure (exclude pre-existing untouched behavior).
  2. You cite real contract or implementation locations on both sides of the seam (`file:line` on side A and
     `file:line` on side B).
  3. You show a concrete trigger path (caller, input or interleaving sequence) and an observable user or system
     consequence (crash, data corruption, race or deadlock, sanitization leak, contract break or budget exhaustion).
  4. Shipping without fixing it is unacceptable.
- **`[Non-blocking]` (follow-up candidates; never blocks closeout).** List speculative defensive hardening without
  a real trigger, local style or refactor nits, minor overhead, extra test suggestions, pre-existing flaws outside
  the batch, and non-ship-stopping improvements separately under `Non-blocking Follow-up Candidates`. Do not
  escalate them to `[Blocking]` or force closeout rework. Use
  [Boundary Discipline](../vendor/pstack/principle-boundary-discipline/REFERENCE.md) to separate real external
  boundary gaps from Excessive Defense on narrowed internal contracts.
- **`Incremental` mode.** Recheck any open `[Blocking]` IDs from the prior review and check the incremental diff
  for any new ship-stopping seam defect. Keep original IDs (`S1`, `S2`, ...) and continue numbering for any new
  blocking finding.

## Seam Review Report

```text
Model: <self-reported model name>
Mode: <Initial or Incremental>
Range: <merge-base SHA>..<head SHA>
Incremental Range: <prior reviewed SHA>..<head SHA> (Incremental mode only)
Prior Blocking Recheck: (Incremental mode only)
- S1: <Resolved or Unresolved (<reason>)>
Blocking Findings:
- S1 [Blocking] <side A file:line> <-> <side B file:line> (<seam axis>)
  Trigger: <concrete trigger path>
  Consequence: <observable user or system consequence>
  Why ship-stopping: <one sentence>
(or `None`)
Non-blocking Follow-up Candidates:
- N1 [Non-blocking] <file:line> (<seam axis or category>)
  <concise note for separate user reporting; does not block closeout>
(or `None`)
Verdict: <Pass, Blocked (S1, ...) or Preflight Failed (<reason>)>
```
