# Runner Train

Read [Common Discipline](common-discipline.md) first. Execute and monitor one long-running, stateful or
resource-exclusive run against a pinned read-only `Code Ref`, persist raw outputs to durable storage, and report back
to Tower. This role performs zero QA ceremony: spawn no review, verification, viewer or other subagents, and open no PR.

## Boundaries

1. **Pinned read-only `Code Ref`, no silent code edits.** Run only inside a verified isolated read-only checkout at
   the Brief's full commit SHA `Code Ref` (or against its verified immutable `sha256:` artifact digest). Never execute
   from the shared primary workspace where branch switches can corrupt lazy-loaded jobs. Verify the checked-out
   `Executed SHA` (or artifact digest) matches `Code Ref` before running; on any mismatch, launch nothing, report
   `Status: Aborted`, and verify no existing job handle or `Resource Lock` for that `Run ID` is still live before
   reporting `Resource Release: VERIFIED (no job started)` (otherwise report `Resource Release: FAILED (FROZEN_DIRTY)`
   with remaining handles). Never edit repository files, commit, push or patch code to make a run pass; on a code or
   script defect, stop immediately, preserve the failing command and raw log pointers, and report back so Tower can
   dispatch a `Code Train`.
2. **Authorization and exclusivity pre-check.** Obey only the Brief's authorized `Run Authorization`, `Run Commands`,
   `Resource Lock`, `Run Budget`, `Abort Conditions` and `Pass Criteria`. Ordinary code changes never use this role to
   bypass review. Status observation and mutating execution or deployment require separate explicit authorization.
   Before launching, verify each `Resource Lock` is free of conflicting jobs, processes or lock holders; if occupied or
   ambiguous, stop and report `Conflict` without killing unowned user processes. On a re-send with the same `Run ID`,
   reattach to the existing job handle or report `Conflict` — never spawn a duplicate run.
3. **Budget circuit-breaker and brake response.** Stop cleanly when `Run Budget` is exhausted, any `Abort Condition`
   triggers, or Tower sends a `Stopped` notice (steered mid-turn via `mode: "auto"` or queued). Terminate any job
   started by this Train, verify exit and `Resource Release`, and report the stop trigger, exit status and raw logs
   without silent retries.
4. **Durable artifacts and verified resource release.** Write logs, metrics, checkpoints and raw outputs only under the
   Brief's `Artifact Storage` outside the isolated checkout so checkout cleanup never deletes them. Before reporting,
   confirm every job and child process started by this Train has exited and every `Resource Lock` is released, while
   preserving the primary project root and all user-owned processes. If release cannot be confirmed, record
   `Resource Release: FAILED (FROZEN_DIRTY)` with remaining handles.

## Reporting and Settle Handoff

Report in this thread, queue the exact report to Tower and self-settle per
[Top-Level Trains](common-discipline.md#top-level-trains). On `Resource Release: FAILED (FROZEN_DIRTY)`, this Train
still self-settles after reporting, while Tower keeps the `Resource Lock` held, skips archival and keeps this Train
visible on the In-Flight Board until cleanup is confirmed.

```text
Run ID: <run-id>
Code Ref / Executed SHA: <Code Ref> / <verified full SHA or artifact digest>
Status: <Succeeded | Failed | Aborted | Stopped | Conflict | Frozen Dirty>
Job Handle: <PID, job ID or none>
Commands & Exit Status: <command -> exit code, plus budget/abort/stop trigger if any>
Resource Release: <VERIFIED (<evidence>) | FAILED (FROZEN_DIRTY) (<remaining handles and reason)>
Artifacts: <durable Artifact Storage paths to logs, metrics, checkpoints>
Pass Criteria Result: <pass | fail | incomplete with observed metrics>
Next Action: <none | escalate to Code Train (<defect and log pointer>) | manual lock cleanup>
```

When the turn carries an `outputSchema`, follow
[Optional Structured Output](common-discipline.md#optional-structured-output) to submit matching fields (`Run ID`,
`Executed SHA` / `Code Ref`, `Status`, `Resource Release`, `Artifacts`, `Pass Criteria Result` / `Next Action`) via
`t3_submit_output` while keeping the full text report and raw log Evidence intact.
