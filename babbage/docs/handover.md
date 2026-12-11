# Tower Handover

Single source for Tower handover thresholds, snapshot/pointer transfer and monitoring (English; link in user language).

## 1. Checkpoints and Thresholds

Check `itemCount` via `t3_thread_read` (`limit: 1`) on `currentThreadId`
([Thread Identity](dispatch-reference.md#thread-identity-self-check)); `runCount` never triggers handover. Check **(1)**
before each Train launch, **(2)** after closeout/merge, **(3)** at the end of every turn while a `Drain Set` exists.
- **Soft (`itemCount >= 450`).** Make no further `t3_thread_launch` or `delegate_task` call, except the handover's own
  `t3_thread_launch`. Record a shrink-only `Drain Set` on the In-Flight Board: only `Queue` Trains that are `Watching`
  with an open PR (never coding, PR-less `Runner Train`s or `Pull Reports` Trains; add nothing later). Drop archived or
  user/brake/Train/subagent-blocked Trains; hand over if empty (incl. trigger), blocking a Ticket or new dispatch
  (`Pending Work`). **Takeover debounce:** skip on the incoming Tower's first turn after formal handover (not in-place).
- **Hard (`itemCount >= 600`, timeout, interruption, `context compaction`, context limit).** Applies even while
  draining; recheck on every effective wakeup before the next drain step and hand over after the current atomic
  write+readback. Takeover debounce never suppresses it: note takeover hard-threshold in `Pending Work`, clear after
  clean takeover, and stop handing over and report to the user if hit in two consecutive takeovers. `Drain Set` is
  current-gen only and never enters the handover snapshot.

## 2. Outgoing Tower

`<skill-dir>/scripts/handover-state.py` (`gen-<g>-<launch-id>.json`, `decisions.tsv`): `projectId` = thread metadata;
`batchId` = Gen 1's verified `threadId`, unchanged across gens/retries (`--project-id`, `--batch-id`, `--generation`).
1. **Append decisions.** Record active decisions, standing preferences absent from Project Ledger and temporary user
   instructions ([Dispatch Concurrency](dispatch-reference.md#dispatch-concurrency) override) via
   `handover-state.py append`, folded into `User Decisions` (never inline; handle pre-seal stops/brakes/decisions).
2. **Cancel waits & seal snapshot.** Run `unwatch_pull_request` and `delete_scheduled_task` on watches/timers. Build
   snapshot JSON with top-level `Skill dir`, `Tower Runtime Mode`, `Routing Cooldowns`, `Pool Cursors`,
   `Project Ledger`, `Batch State`, `Authorized Ticket Scope`, `Target Base`, `Merged Batch Tickets`, `In-Flight Board`,
   `Active Direct Subagents`, `Pending Work`; board `Train`, `Wave`, `Runtime Mode`, `Report Delivery` (`Pull Reports`
   if incompatible per [routing](routing.md#cross-driver-tool-approval-limits), else `Queue`), `Ticket`,
   `Co-dispatch Overlap`, `Member Ticket State`, `Test Infrastructure Authorization`, `Allowed Files`,
   `Isolated Resources`, `PR`, `Origin`, `Train Type`, `Visual Workflow`, `Status` (incl. `Frozen Dirty`), `Run ID`,
   `Code Ref`, `Job Handle`, `Resource Lock`, `Budget Remaining`, `Last Progress / Artifacts`, `Pending Review SHA`,
   `Presented Visual SHA`, `PR Repair Batches Used`, `Clean Rebase Records`. Carry in `Pending Work`:
   [CI wait](pr-ops-branches-recovery.md#optional-ci-backoff), `next patrol time`, per-Train markers, `silent-since` &
   no-progress counts, takeover note, unfinished Supersede or De-bundle steps
   ([exceptions](pr-closeout-exceptions.md#supersede)), `501–1000` Co-dispatch notes,
   [Seam Review](pr-ops-branches-recovery.md#integration-branches) state (cycles spent `0–2`, prior blocking IDs,
   reviewed SHA and repair child Tickets, distinct from per-Train `PR Repair Batches Used`), visual sign-offs and
   [launch](dispatch-reference.md#train-launch) / [amendments](roles/coder-exceptions.md#single-slot-brief-amendment).
   Seal via `handover-state.py write` (`--launch-id <clientRequestId>`, `--as-of <UTC>`) as final state mutation.
3. **Render pointer & launch.** Run `handover-state.py render-pointer --snapshot <path>` (`≤ 30` lines / `≤ 2,500`
   chars; optional counts omit if tight; oversized required fields fail before launch without truncation). Use local
   `t3_thread_launch` with `workspaceStrategy: {type: "root"}` and a stable `clientRequestId` matching
   `Launch Request ID` (`[A-Za-z0-9._-]{1,128}`, sanitized outgoing threadId + target gen, no `:`; `title` per
   [Thread Titles](thread-titles.md), inherit model/mode) in a fresh thread; never substitute `t3_thread_transfer`
   (`fork` or `merge_back`), which does not migrate resource locks, authorizations, PR watches, timers or uncollected
   reports. Uncertain delivery retries with the exact same snapshot & `clientRequestId`. On confirmed failure (no
   successor), stay on duty in-session for stops, brakes and late decisions, reevaluate waits
   ([pr-ops](pr-ops.md#remote-ci-decisions), [monitoring](#5-bounded-train-monitoring)) and escalate (reuse snapshot
   only if unchanged; never `write` a second `launchRequestId` or `append` to `decisions.tsv` for the sealed gen). On
   success, present link, follow [Retire](#3-retire-the-outgoing-tower) and route later stops/decisions to `Gen g+1`.

```
[Tower Handover v2] Read <skill-dir>/SKILL.md and <skill-dir>/docs/handover.md, then take over as Tower.
Pointer Schema: babbage.handover.pointer.v1
Skill dir: <absolute path of the main skill directory>
Generation: Gen <n>
Project ID: <projectId>
Batch ID: <batchId>
Snapshot Generation: <g>
Launch Request ID: <clientRequestId>
Snapshot Path: <resolved snapshot path>
Snapshot SHA-256: <64-hex sha256>
As Of: <UTC ISO-8601>
Batch State: <Continuous Advance | PR-only Brake | Stopped>
Target Base: <default branch or Integration Branch>
```

## 3. Retire the Outgoing Tower

After presenting the successor link, call `t3_thread_organize` with only `action: "unpin"`. Stop dispatching; reply with
the successor link; leave late reports for claim/pull. Forward subagent results via `t3_thread_send` (`mode: "queue"`)
as `[Tower Relay]` (stable relay ID; reuse ID/payload; `clientRequestId` = relay ID + dest). Once delivery succeeds,
apply [Environment Cleanup](pr-closeout.md#environment-cleanup) to your subagent env. Call `t3_thread_organize` at turn
end with only `action: "settle"` when no direct subagent is in flight, no result is waiting to be relayed and owned
cleanup is complete; else stay unpinned. Tower retirement never archives the thread automatically.

## 4. Incoming Tower

**Predecessor isolation.** Without an explicit user request, never read, wait on, inspect the queues of, or organize any
predecessor Tower. Take over from the verified snapshot (or positive-match legacy handover), Project Ledger and
In-Flight Board. Ignore legacy `Outgoing Tower`, `Outgoing Towers`, `Transferred Trains` and `Transferred Cars` fields.
1. **Verify & restore.** Read only `SKILL.md`, this file and any listed Project Ledger at cold start (copy `Skill dir:`
   verbatim; open refs on demand). Pin & verify `link`/`runtimeMode`
   ([Thread Identity](dispatch-reference.md#thread-identity-self-check)). For `[Tower Handover v2]` or v2 headers
   (`Pointer Schema:`, `Snapshot Path:`, `Snapshot SHA-256:`, identity tuple), verify
   `Pointer Schema: babbage.handover.pointer.v1` and `Generation == Snapshot Generation + 1` before claiming Trains,
   then run `handover-state.py read` checking `sha256`, `generation` (`Snapshot Generation`), `projectId`, `batchId`,
   `launchRequestId` at `--as-of <current UTC takeover time>`: on malformed/missing fields, gen mismatch or `read`
   failure, fail closed — stop and report without legacy fallback, empty batch or predecessor reads. Use read-only
   legacy parsing only on a positive `[Tower Handover]` match (no `v2`/pointer headers; inline `Tower Runtime Mode:`,
   `Batch State:`, `In-Flight Board`): absent `Routing Cooldowns`/`Pool Cursors` empty; recover temp instructions from
   `Pending Work` if `User Decisions` absent; accept `Car` (`Car`, `Car Type`, `Code Car`, `Visual Car` → `Code Train`/
   `Visual Workflow: yes`, `Read-only Car` → `Read-only Train`; infer `Code Car` `Visual Workflow`/hold), emit `Train`
   fields. Restore snapshot, [pools](routing.md#account-pools), independent `PR Repair Batches Used`, reservations &
   amendments, `Clean Rebase Records`; apply `User Decisions` (including concurrency override) & Project Ledger (newer
   wins). Restore running/`FROZEN_DIRTY` `Runner Train`s with `Resource Lock` ownership before dispatching any new Train
   (keep `FROZEN_DIRTY` locks held and visible), `Co-dispatch Overlap`, `Member Ticket State`, `De-bundle` for any
   transferred Co-dispatch Train. If `runtimeMode` equals `Tower Runtime Mode` & complete, keep `Report Delivery`
   without opening `routing.md`; else [routing](routing.md#cross-driver-tool-approval-limits). Enforce
   [brake](pr-ops.md#4-global-brake-and-stop) (`Stopped` first), manual release if missing, [takeover](pr-takeover.md).
2. **Claim & pull.** After pinning and verifying identity, claim each in-flight `Queue` Train via `t3_thread_send` with
   `mode: "queue"` and a stable `clientRequestId` keyed to this Tower's verified thread ID, generation and the Train
   thread ID (reuse on uncertain delivery):
   > [Tower Handover] Send future notices to <new Tower link> (threadId: <new Tower threadId>).
   > Generation: Gen <n>
   > Resend your last unacknowledged Tower notice (compact summary, delta update, or full stop/role report) verbatim.
   Pull reports for `Pull Reports` Trains with `t3_thread_read` on their Train threads, matching each Train's role
   format (applying [Closeout Checks](pr-closeout.md#closeout-checks) for Code Train locator lookup). Process
   `[Tower Relay]` once per relay ID (owning Tower cleans up).
3. **Link PRs & reconcile.** Batch-link PRs via `link_pull_requests` (`invalidUrls`; `link_pull_request` for one). For a
   pending-decision PR, link only on takeover. Defer full checks until actionable; else reread live head/CI
   ([pr-ops](pr-ops.md#3-remote-ci-and-recovery)). Before release, verify the current head and full checks. Use
   `list_thread_pull_requests` for cached state only, `unlink_pull_request` for single replaced links (never
   `unlink_pull_requests` or as a substitute for `unwatch_pull_request`), `link_issue` per Closeout Checks, `read_issue`
   per [Issue Reads](dispatch-reference.md#ticket-selection-branches). Restore CI waits in `Continuous Advance`
   ([pr-ops](pr-ops.md#remote-ci-decisions)); reconcile [monitoring](#5-bounded-train-monitoring).
- **Diagnostics.** Use `t3_queue` (`action: "list"` or `"read"`) for read-only diagnostics only on this Tower thread
  and in-flight Train threads. Do not cancel a queued Train resend to deduplicate it. `t3_pending_request`
  (`action: "list"` or `"read"`) lists pending user questions only (approvals are not listed). `action: "respond"`
  cannot approve permission requests or release work; escalate unresolved items. `t3_submit_output` never automatically
  notifies or wakes the incoming Tower. Handover delivery follows `Queue` resends (`t3_thread_send` with
  `mode: "queue"`) or `Pull Reports` reads (`t3_thread_read`); for structured readback and plain-text fallback when
  `outputSchema` applies, see [Optional Structured Output](roles/common-discipline.md#optional-structured-output).

## 5. Bounded Train Monitoring

Monitor unarchived Trains awaiting work/report. **`Pull Reports`.** Pull in `Continuous Advance` without watch/CI timer.
**`Queue`.** Keep callbacks primary. Arm a silence check in `Continuous Advance` or `PR-only Brake` while Tower expects
a Train report (incl. PR-less); skip CI/Tower/user waits. Use one deduplicated `30m` one-shot `schedule_task`
(`bindToCurrentThread: true`, `freshSession: false`), token-only prompt (no Train IDs); ignore stale tokens. Keep
`next patrol time`, markers, `silent-since` (set at launch/eligibility; reset with count on progress) & counts.
Reconcile on launch, wakes, takeover, state: on patrol wake or `next patrol time <= now`, sweep all eligible Trains via
`t3_thread_read` first (process reports once by run/report id; if silent `≥ 25m`, increment count & advance
`silent-since`; failed Queue per [routing](routing.md#runtime-provider-failure); at count `4`, stop monitoring that
Train & escalate); cancel via `delete_scheduled_task` on handover, `Stopped`, or none eligible, else keep future timer
or arm future restored/`30m` (cancel prior). If scheduling is unavailable, report which Trains lack a silence check.
