# Tower Handover

Single source for Tower handover checkpoints, thresholds, transfer rules and Train monitoring.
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
2. Call `unwatch_pull_request` for each watched PR and cancel outstanding CI and Train monitoring timers with
   `delete_scheduled_task`. In `Pending Work`, transfer each PR's
   [optional CI wait state](pr-ops-branches-recovery.md#optional-ci-backoff)
   (including braked or stopped PRs), per-Train progress markers, next check times and no-progress counts under
   [Train Monitoring](#5-bounded-train-monitoring), any takeover hard-threshold note from section 1, unfinished
   [Supersede](pr-closeout-exceptions.md#supersede) or [De-bundle](pr-closeout-exceptions.md#de-bundle) steps, any
   `501–1000` Co-dispatch discretionary-release audit notes, and any Integration Branch
   [Seam Review](pr-ops-branches-recovery.md#integration-branches) state (cycles spent `0–2`, prior blocking IDs,
   reviewed SHA and repair child Tickets, distinct from per-Train `PR Repair Batches Used`). Include unresolved
   [Train Launch](dispatch-reference.md#train-launch) reservations, exact requests and keys, plus
   [Brief Amendments](roles/coder-exceptions.md#single-slot-brief-amendment) and their acknowledgement state.
   Fill `Routing Cooldowns` with each active Instance ID and its verified reset timestamp (UTC), or the
   confirmation required if reset is unknown. Fill `Pool Cursors` with each pool's slot, exact Model ID and
   last assigned Instance ID. Keep both fields in the internal handover.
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
   [PR Operations](pr-ops.md#remote-ci-decisions) and [Train Monitoring](#5-bounded-train-monitoring), and report it.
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
Routing Cooldowns: <Instance ID + verified UTC reset or recovery confirmation required, per cooling account; or none>
Pool Cursors: <slot + exact Model ID + last assigned Instance ID, per used pool; or none>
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
  Clean Rebase Records: <old and new base/head pairs and gate results, or none>
Active Direct Subagents: <taskIds with purposes, or none>
Pending Work: <temporary instructions (incl. concurrency override), CI wait and Train monitoring state, takeover hard-threshold note, unfinished Supersede or De-bundle steps, Seam Review state (cycles 0–2, prior IDs, reviewed SHA, repair Tickets; distinct from PR Repair Batches Used), launch reservations and Brief amendments per step 2, blockers>
```

## 3. Retire the Outgoing Tower

After handover, stop dispatch and stop issuing instructions. Reply to later Train or user messages with the new
Tower thread. Never forward late Train reports; Trains resend them to the new Tower under the handover notice.
Forward each direct subagent result to the new Tower as it finishes, then reclaim the subagent's environment
under [Environment Cleanup](pr-closeout.md#environment-cleanup). Relay results that earlier outgoing Towers
forward here the same way. Ask the new Tower to recheck archival with each forwarded result.
Self-settle at the end of every turn as in section 2, step 5.

## 4. Incoming Tower

1. Read only `SKILL.md`, this file and any listed Project Ledger at cold start. Open a reference only when an active
   step requires it. Verify this thread's `link` and `runtimeMode`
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
   Restore `Routing Cooldowns` and `Pool Cursors` before dispatch. Accept absent fields on older handovers as empty.
   Follow [Account Pools](routing.md#account-pools) for cooldown expiry and confirmed recovery. On pool use, resume
   its cursor when the current slot and Model ID still match and the last assigned member is still present.
   Restore `PR Repair Batches Used` and `Clean Rebase Records` independently. Restore pending launch reservations and
   amendment state from `Pending Work` before dispatch or release. Reconcile
   the original request and Train acknowledgements before retrying either operation.
   Continue any brake or stop under [Global Brake and Stop](pr-ops.md#4-global-brake-and-stop).
   `Stopped` takes priority. Apply the current brake state to old reports. Require manual release for PRs
   with missing handover fields. Follow [PR Takeover](pr-takeover.md) for the authorization of taken-over PRs.
2. Pin this thread. After it succeeds, if the outgoing Tower's threadId is present and differs from this one,
   read it with `t3_thread_read`. If it is not running (`activeRunId` is null), unpin and settle it.
   Otherwise leave settling to its self-settle and unpinning to step 4.
3. Batch-link all transferred PR URLs in one `link_pull_requests` call (checking `invalidUrls`; use
   `link_pull_request` only for a single PR). For a pending-decision PR whose next action requires a user or Tower
   ruling (such as visual approval, adjudication or brake release for a ready PR), link only on takeover. Defer
   full checks, annotations and commit statuses until the decision makes the PR actionable. For other PRs, reread
   the live head and CI under [PR Operations](pr-ops.md#3-remote-ci-and-recovery). Before release, verify the current
   head and full checks under that same rule.
   Use `list_thread_pull_requests` only to inspect this thread's linked PR list and last known cached state (never
   as a live end-of-work or CI/merge check). Remove one superseded or replaced PR link with `unlink_pull_request`
   — never bulk-unlink by state with `unlink_pull_requests` — and never treat unlinking as a substitute for
   `unwatch_pull_request` (which stops watching while keeping the link). Keep `link_issue` scoped to binding
   member Tickets to their threads per [Closeout Checks](pr-closeout.md#closeout-checks). For `read_issue`, follow
   [Issue Reads](dispatch-reference.md#ticket-selection-branches) when converting a displayed Ticket reference
   into a tool argument. Restore CI waits under [PR Operations](pr-ops.md#remote-ci-decisions) only during
   `Continuous Advance`, carrying forward the optional CI wait state while the head is unchanged. Keep
   watches and timers off while braked, stopped or pending a decision. Follow
   [Closeout Checks](pr-closeout.md#closeout-checks) and [Release](pr-closeout.md#release) as applicable.
4. Recheck archival on takeover, after each Train report or Train closeout, and after an outgoing Tower forwards a
   direct subagent result. Drop each Train that is archived or has reported to this Tower from every
   `Outgoing Towers` entry. A `Pull Reports` Train counts as reported once this Tower pulls its thread with
   `t3_thread_read` and confirms the report. Recheck every listed Tower on takeover. On later triggers, read the
   affected entries first with `t3_thread_read`. Include every Tower that listed a newly reported or archived Train
   and the source Tower of a forwarded result. Then recheck other entries with no remaining Trains. Recheck all
   entries if the affected ones cannot be identified. If a Tower is running, wait for that run with `t3_thread_wait` and
   read it again. Once it is not running, unpin it if still pinned. Archive it only when it is not running, its
   `pendingBackgroundTasks` is empty and its entry lists no Trains, then remove its entry. Keep other entries for
   the next recheck.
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
5. Reconcile [Train Monitoring](#5-bounded-train-monitoring) after steps 1–4.

## 5. Bounded Train Monitoring

Monitor unarchived Trains awaiting work or a report:

- **`Pull Reports`.** In `Continuous Advance`, pull when no event wake source applies (such as a PR watch or CI timer).
- **`Queue`.** Keep callbacks as primary delivery. Arm a silence check in `Continuous Advance` or `PR-only Brake`
  while Tower expects a Train report, including for PR-less Trains. A PR watch covers PR events only. Measure silence
  from launch or the last confirmed progress on the assignment. Exclude Trains waiting solely for CI, Tower or a user.

Use one deduplicated one-shot `schedule_task` for both modes (`bindToCurrentThread: true`, `freshSession: false`).
Reconcile after launch, on Tower wakes, after handover and on batch-state changes. Set a newly monitored assignment's
first check `30m` after eligibility. Set the next check `30m` after a due read or later confirmed progress. Record each
Train's progress marker, next check time and consecutive no-progress wakeups on the In-Flight Board. Keep the next check
time for the same assignment through handover and pauses. Schedule the earliest future check after processing due reads.
Put a unique token and the due Train IDs in the prompt and record the timer ID and token. Cancel a superseded timer
before replacing it. Ignore stale tokens and clear a matching fired timer from the board.

On reconciliation, including after a pause or handover, use `t3_thread_read` immediately on each still-eligible
Train whose next check time is at or before now. Look for the expected run's report, PR, head or run activity.
Process any usable report once by run and report identity, including
a Queue report recovered before its callback arrives. Reset that Train's count on confirmed progress. If a Queue Train
has settled or failed without its expected report, reconcile the exact attempt under
[Runtime Provider Failure](routing.md#runtime-provider-failure). A missing callback alone leaves the assignment active.
For a still-eligible Train, increment its count on a due check without progress. At `4` such checks, stop monitoring
that Train and escalate its latest state. If scheduling is unavailable, report which Trains lack a silence check.

Cancel the timer via `delete_scheduled_task` on handover, on `Stopped`, or when no eligible Train remains under the cap.
Carry progress markers and counts through handover and pauses for the same assignment.
