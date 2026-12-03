# Tower Handover

Single source for Tower handover checkpoints, thresholds, transfer rules and degraded fallback polling.
Write the handover and Train notices in English. Use the user's language when presenting the new Tower link.

## 1. Checkpoints and Thresholds

Call `t3_thread_read` (`limit: 1`) on this Tower thread (using `currentThreadId` verified under
[Thread Identity](dispatch-reference.md#thread-identity-self-check)) to check aggregate `itemCount` at three
mandatory checkpoints. `runCount` stays observable for retros only and never triggers a handover.

1. **Before each Train launch.** If a handover threshold applies, do not launch the Train; apply that threshold below.
2. **Before wrapping up a turn after Train closeout or merge.** If a handover threshold applies, apply it below.
3. **At the end of every turn while a `Drain Set` is recorded.** Recheck both thresholds and the exit rules below.

Apply these thresholds:

- **Soft threshold (`itemCount >= 450`).** This generation makes no further `t3_thread_launch` or `delegate_task`
  call, except the handover's own `t3_thread_launch`. Record a shrink-only `Drain Set` on the In-Flight Board: only
  `Queue` Trains that are `Watching` with an open PR when the threshold triggers, never Trains still coding, PR-less
  `Runner Train`s or `Pull Reports` Trains, and add nothing later. Remove a Train once it is archived or needs a user
  decision, a brake release, a new Train or a direct subagent to advance. Hand over immediately when the `Drain Set` is
  empty (including empty at trigger), when further waiting would block a known independently dispatchable authorized
  Ticket, or when the user gives a new dispatch instruction (record that request in `Pending Work`).
  **Takeover debounce:** do not trigger a soft handover on an incoming Tower's first turn after a formal handover;
  this never covers an existing discussion thread first taking the Tower role in place.
- **Hard threshold (`itemCount >= 600`, turn timeout, stream interruption, `context compaction` or nearing context
  limit).** Applies even while draining a `Drain Set`. Hand over immediately in the current turn right after
  completing the current atomic write+readback (such as a merge readback, an outbound write readback or a single
  Supersede step). While draining, recheck it on every effective wakeup before the next drain operation. Takeover
  debounce does not suppress hard thresholds; record a takeover hard-threshold note in `Pending Work` only when a
  hard threshold triggers during the takeover turn, and clear it once a generation completes takeover cleanly. If
  two consecutive generations hit a hard threshold during takeover, stop handing over and report to the user.

The `Drain Set` belongs to the current generation only and never enters the handover template.

## 2. Outgoing Tower

1. Record temporary user instructions (such as a [Dispatch Concurrency](dispatch-reference.md#dispatch-concurrency)
   override) in the Project Ledger and mark them temporary. If no ledger exists, include them in the handover.
2. Call `unwatch_pull_request` for each watched PR and cancel any outstanding CI recheck timers or `Pull Reports`
   fallback poll with `delete_scheduled_task`. In `Pending Work`, transfer each pending PR's head SHA and timed
   recheck count (including braked or stopped PRs whose waits were cleared), per-Train fallback poll no-progress
   wakeup counts, any takeover hard-threshold note from section 1, unfinished
   [Supersede](pr-closeout-exceptions.md#supersede) or [De-bundle](pr-closeout-exceptions.md#de-bundle) steps, any
   `501–1000` Co-dispatch discretionary-release audit notes, and any Integration Branch
   [Seam Review](pr-ops-branches-recovery.md#integration-branches) state (cycles spent `0–2`, prior blocking IDs,
   reviewed SHA and repair child Tickets, distinct from per-Train `PR Repair Batches Used`).
3. Use local `t3_thread_launch` with `workspaceStrategy: {type: "root"}` and a stable `clientRequestId` (keyed to
   outgoing Tower threadId and target generation) so retries after network jitter or uncertain delivery do not spawn
   duplicate Tower threads. Omit model and mode to inherit them. Always hand over into a fresh thread using the
   handover template below as the first `message`; never substitute `t3_thread_transfer` (`fork` or `merge_back`),
   which does not migrate resource locks, authorizations, PR watches, timers or uncollected reports. Pass a `title`
   under [Thread Titles](thread-titles.md) and write its generation on the template's `Generation:` line. Write this
   Tower's verified `runtimeMode` on `Tower Runtime Mode:`, and mark each unarchived Train's `Report Delivery:` as
   `Pull Reports` when its `runtimeMode` is incompatible with that mode under
   [Cross-driver Tool Approval Limits](routing.md#cross-driver-tool-approval-limits) (such as an `auto` Train sending
   to a `full-access` Tower) or `Queue` otherwise. If launch fails, remain on duty, reevaluate waits under
   [PR Operations](pr-ops.md#remote-ci-decisions) and any needed fallback poll in this Tower, and report it.
4. For each unarchived Train whose `runtimeMode` is compatible with the new Tower (`Queue`), send the following notice
   via `t3_thread_send` with `mode: "queue"` and a stable `clientRequestId` (keyed to outgoing Tower threadId, target
   generation and Train threadId) so retries after network jitter or uncertain delivery do not duplicate notices.

   > [Tower Handover] Send future reports to <new Tower link> (threadId: <new Tower threadId>).
   > Resend your last unacknowledged stop or completion report verbatim.

   For an incompatible mode, keep the Train marked `Pull Reports`; the new Tower retrieves its reports with
   `t3_thread_read`.
5. Present the new Tower thread to the user. End this turn and every later turn with a self-settle via
   `t3_thread_organize` (`action: "settle"`).

Before sending, expand `<skill-dir>` to the main skill directory's absolute path and write the same path on the
`Skill dir:` line. The incoming Tower copies that line verbatim into its Dispatch Briefs and subagent prompts.

```
[Tower Handover] Read <skill-dir>/SKILL.md and <skill-dir>/docs/handover.md, then take over as Tower.
Skill dir: <absolute path of the main skill directory>
Generation: Gen <n>
Outgoing Tower: <threadId and link>
Tower Runtime Mode: <runtimeMode>
Outgoing Towers (unarchived, from the In-Flight Board, then this Tower; repeat per Tower):
- Tower: <threadId and link>
  Transferred Trains: <Trains not yet archived or reported to a later Tower, or none; for this Tower, every Train below>
Project Ledger: <path or none>
Batch State: <Continuous Advance | PR-only Brake | Stopped>
Authorized Ticket Scope: <scope>
Target Base: <default branch or Integration Branch>
Merged Batch Tickets: <Tickets already merged into that Integration Branch, or none>
In-Flight Board (unarchived Trains, repeat per Train):
- Train: <threadId and link>
  Wave: <n>
  Runtime Mode: <runtimeMode>
  Report Delivery: <Queue | Pull Reports>
  Ticket: <#n, #a+#b (Co-dispatch), or none>
  Co-dispatch Overlap: <intersecting core source file(s), or none>
  Member Ticket State: <per-Ticket status, Supersede or De-bundle progress, or none>
  Test Infrastructure Authorization: <yes | no>
  Allowed Files: <paths>
  Isolated Resources: <ports, databases or none>
  PR: <URL or none>
  Origin: <Dispatched | Taken Over>
  Train Type: <Code Train | Read-only Train | Sweeper | Runner Train>
  Visual Workflow: <yes | no>
  Status: <Watching | Running | Frozen Dirty | Braked: Awaiting CI | Awaiting Visual Review | Low Score |
           Repair Limit | Awaiting Adjudication | Braked: Awaiting Merge>
  Run ID: <run-id or none>
  Code Ref: <full commit SHA, digest or none>
  Job Handle: <PID/job ID or none>
  Resource Lock: <exclusive resource(s) and lock owner, or none>
  Budget Remaining: <remaining budget or deadline, or none>
  Last Progress / Artifacts: <latest progress and durable artifact path(s), or none>
  Pending Review SHA: <sha or none>
  Presented Visual SHA: <sha or none>
  PR Repair Batches Used: <0–2>
Active Direct Subagents: <taskIds with purposes, or none>
Pending Work: <temporary instructions (incl. concurrency override), PR wait counts, per-Train poll counts, takeover hard-threshold note, unfinished Supersede or De-bundle steps, Seam Review state (cycles 0–2, prior IDs, reviewed SHA, repair Tickets; distinct from PR Repair Batches Used), blockers>
```

## 3. Retire the Outgoing Tower

After handover, stop dispatch and stop issuing instructions. Reply to later Train or user messages with the new
Tower thread. Never forward late Train reports; Trains resend them to the new Tower under the handover notice.
Forward each direct subagent result to the new Tower as it finishes, then reclaim the subagent's environment
under [Environment Cleanup](pr-closeout.md#environment-cleanup). Relay results that earlier outgoing Towers
forward here the same way. Ask the new Tower to recheck archival with each forwarded result.
Self-settle at the end of every turn as in section 2, step 5.

## 4. Incoming Tower

1. Read only `SKILL.md`, this file and any listed Project Ledger. Verify this thread's `link` and `runtimeMode`
   under [Thread Identity](dispatch-reference.md#thread-identity-self-check). Restore batch state, authorized scope,
   carried temporary user instructions (such as a concurrency override), target base, merged batch Tickets, each
   Train's state and `Outgoing Towers` on the In-Flight Board. Restore running and `FROZEN_DIRTY` `Runner Train`s
   with their `Resource Lock` ownership before dispatching any new Train, and keep `FROZEN_DIRTY` locks held and
   visible until release is verified. For any transferred Co-dispatch Train (`Ticket:` listing 2 member Tickets),
   restore both member Tickets, `Co-dispatch Overlap`, `Member Ticket State` and any unfinished `De-bundle` steps on
   the In-Flight Board before dispatching so neither member Ticket is dropped or erroneously re-dispatched in
   parallel. For
   cross-generation compatibility, accept both `Train` (`Transferred Trains`, `Train`, `Train Type`,
   `Visual Workflow`) and prior `Car` (`Transferred Cars`, `Car`, `Car Type`) handover fields and values
   (`Visual Car` → `Code Train` with `Visual Workflow: yes`, `Read-only Car` → `Read-only Train`, and for
   `Code Car` → `Code Train`, recover `Visual Workflow` from the transferred Ticket, PR or visual review state,
   retaining manual release when inconclusive), and emit the new `Train` fields on subsequent handovers. If this
   Tower's verified `runtimeMode` equals `Tower Runtime Mode` and the handover fields are complete and consistent,
   keep each transferred `Report Delivery` without opening `routing.md`. Otherwise compare it against each transferred
   Train's `Runtime Mode` under [Cross-driver Tool Approval Limits](routing.md#cross-driver-tool-approval-limits)
   and mark any Train with an incompatible mode as `Pull Reports`. Read other reference docs and the routing table
   only on demand: when modes differ, fields are missing or conflicting, or you enter a concrete dispatch,
   closeout or recovery branch. Pull reports for all `Pull Reports` Trains with `t3_thread_read`.
   Continue any brake or stop under [Global Brake and Stop](pr-ops.md#4-global-brake-and-stop).
   `Stopped` takes priority. Apply the current brake state to old reports. Require manual release for PRs
   with missing handover fields. Follow [PR Takeover](pr-takeover.md) for the authorization of taken-over PRs.
2. Pin this thread. After it succeeds, if the outgoing Tower's threadId is present and differs from this one,
   read it with `t3_thread_read`. If it is not running (`activeRunId` is null), unpin and settle it.
   Otherwise leave settling to its self-settle and unpinning to step 4.
3. Batch-link all transferred PR URLs in one `link_pull_requests` call (checking `invalidUrls`; use
   `link_pull_request` only for a single PR), then reread each PR's live head and CI via `pull_request_read` plus
   required checks, annotations and commit statuses under [PR Operations](pr-ops.md#3-remote-ci-and-recovery).
   Use `list_thread_pull_requests` only to inspect this thread's linked PR list and last known cached state (never
   as a live end-of-work or CI/merge check). Remove one superseded or replaced PR link with `unlink_pull_request`
   — never bulk-unlink by state with `unlink_pull_requests` — and never treat unlinking as a substitute for
   `unwatch_pull_request` (which stops watching while keeping the link). Keep `link_issue` scoped to binding
   member Tickets to their threads per [Closeout Checks](pr-closeout.md#closeout-checks), not replacing PR links
   or `Closes`/`Refs` checks. Restore CI waits under [PR Operations](pr-ops.md#remote-ci-decisions) only during
   `Continuous Advance`, carrying forward the transferred timed recheck count while the head is unchanged. Keep
   watches and timers off while braked or stopped. For pending-decision PRs, link only. Follow
   [Closeout Checks](pr-closeout.md#closeout-checks) and [Release](pr-closeout.md#release) as applicable.
4. Recheck archival on takeover, after each Train report or Train closeout, and after an outgoing Tower forwards a
   direct subagent result. Drop each Train that is archived or has reported to this Tower from every
   `Outgoing Towers` entry. A `Pull Reports` Train counts as reported once this Tower pulls its thread with
   `t3_thread_read` and confirms the report. Then read each listed Tower with `t3_thread_read`. If it is
   running, wait for that run with `t3_thread_wait` and read it again. Once it is not running, unpin it if it is
   still pinned. Archive it only when it is not running, its `pendingBackgroundTasks` is empty and its entry
   lists no Trains, then remove its entry. Keep every other entry for the next recheck.
   During takeover and archival rechecks, Tower may inspect undelivered queued messages (on this thread, outgoing
   Towers or transferred Trains) via `t3_queue` (`action: "list"` or `"read"`) for read-only diagnostics only — do
   not cancel a queued Train resend that matches the handover just to deduplicate it. Tower may also detect pending
   user questions via `t3_pending_request` (`action: "list"` or `"read"`): it lists pending user questions only
   (approvals are not listed), and `action: "respond"` cannot approve permission requests or release work, so
   escalate unresolved questions or approvals to the user.

   - **No transferred Trains.** The entry lists `none`. If a background task outlives the handover, the outgoing
     Tower forwards the last subagent result, and that recheck archives it once its run ends.
   - **`Pull Reports` Trains.** Pull them at each recheck. They cannot send to this Tower, so only a pulled and
     confirmed report drops them.
   - **Running at takeover.** Step 2 leaves settling to its self-settle. This step waits for that run, then
     unpins it before archiving.
   - **Consecutive handovers.** Copy the remaining entries into the next handover's `Outgoing Towers` and add
     this Tower last. A Train transferred twice stays in each entry until it reports or is archived. Results an
     earlier Tower forwards reach this Tower through the relay in section 3. The next incoming Tower rechecks
     every entry on takeover.
   - **Structured output across handover.** `t3_submit_output` never automatically notifies or wakes the incoming
     Tower; handover delivery still follows `Queue` resends (`t3_thread_send` with `mode: "queue"`) or
     `Pull Reports` reads (`t3_thread_read`). For optional structured readback and plain-text fallback when a
     transferred Train's run requested `outputSchema` (or lacked one or stopped abnormally), follow
     [Optional Structured Output](roles/common-discipline.md#optional-structured-output).
5. After steps 1–4, if the batch is in `Continuous Advance` and any unarchived `Pull Reports` Train remains eligible
   under [Bounded Fallback Poll](#5-bounded-fallback-poll-for-pull-reports-trains), recreate the bounded fallback poll.

## 5. Bounded Fallback Poll for Pull Reports Trains

Schedule this fallback poll **only** when the batch is in `Continuous Advance` and at least one unarchived
`Pull Reports` Train (including a running PR-less `Runner Train`) has no event wake source (for example, no open PR
with an active `watch_pull_request` or CI wait). Never poll `Pull Reports` Trains with shell `sleep` or tight loops.

- **Single deduplicated one-shot timer.** Hold at most one active `schedule_task` (`once` trigger, interval
  `>= 30` minutes, `bindToCurrentThread: true`, `freshSession: false`) for all eligible Trains combined. Include a
  unique poll token and the eligible Train thread IDs in the timer prompt, and record the task ID, token and each
  eligible Train's consecutive no-progress wakeup count on the In-Flight Board. Ignore any callback whose token does
  not match the active board entry or when polling no longer applies.
- **Wake handling and bounded escalation.** On a matching wake, clear the fired timer from the board and pull each
  eligible `Pull Reports` Train with `t3_thread_read`. For each pulled Train, if it progressed (new report, PR, head or
  run activity), process it normally and reset its no-progress wakeup count to `0`; otherwise increment its count.
  When a Train reaches `4` wakeups with no progress, stop polling that Train and escalate it to the user with its latest
  state. If the batch stays in `Continuous Advance` and at least one eligible Train under the `4`-wakeup cap remains,
  schedule the next one-shot poll (`>= 30` minutes ahead) with a new unique token.
- **Cancellation and recreation.** Cancel the active poll immediately with `delete_scheduled_task` on handover,
  `PR-only Brake`, `Stopped`, or when the last eligible `Pull Reports` Train under the `4`-wakeup cap resolves
  (completes, archives, escalates or gains an event wake source). On handover, carry forward each eligible Train's
  no-progress wakeup count in `Pending Work`; the incoming Tower recreates the poll on demand only if still eligible
  and under the `4`-wakeup cap. Also recreate the poll on demand when the user lifts `PR-only Brake` or `Stopped`
  back to `Continuous Advance` without a handover and an eligible Train under the `4`-wakeup cap still remains.
