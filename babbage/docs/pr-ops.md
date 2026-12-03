# PR Operations

## 1. PR Writing, Formal PRs and Public Comments

- Use target-repo language for PRs and outbound comments, user's language for Tower replies, and English for internal
  checks, decisions, Outbound Sanitization and Train closeouts.
- Write the user or system outcome in the title. Open with one or two sentences on the problem and fix.
  Include the head SHA, Evidence, review scores, Review Tally, Rejection List and model attribution.
  Open a regular, ready-for-review PR via `pull_request_create` (which pushes and links it so CI/bots can run) and edit
  title, body or state via `pull_request_update`. List or read PRs via `pull_request_list` and `pull_request_read`
  (supplement full changed-file lists via GitHub/Git).
- Prefix outbound comments/inline replies (incl. bot rebuttals) with the callout below (not PR bodies or commits),
  using [Model Names](outbound.md) and approved public identity (default `gh api user -q .login`). Localize the bold
  line; keep `[!NOTE]` literal.

  ```md
  > [!NOTE]
  > 🤖 **<model> responding on behalf of <user>**
  ```

  Lead with conclusions; cite only code, checks or Evidence. Use `pull_request_respond` for PR comments and inline
  replies (`reviewThreadId`). Resolve only resolvable inline threads: reply first and capture the comment permalink
  (via GitHub CLI/API if omitted) before calling `pull_request_respond` with `resolved: true`; if resolution fails,
  retain the URL and retry only resolution.
- Sanitize and check every commit message, PR title/body, Issue title/body, comment and push (`--diff`, incl. before
  `pull_request_create` and `pull_request_update`) under [Outbound Sanitization and Check](outbound.md) (incl.
  model-name shortening).

### Ticket Links

Put each member Ticket on its own line: `Closes #<n>` (default branch) or `Refs #<n>` (Integration Branch). Write one
line per single-Ticket PR, or one per member Ticket (`2` unique lines) for Co-dispatch. Never use other closing
keywords (`close`/`fix`/`resolve`); cite other Issues as plain `#<m>`. Tower verifies under
[Closeout Checks](pr-closeout.md#closeout-checks).

## 2. Base and Integration Branches

- **Base divergence, `BEHIND`, `DIRTY` or rebase.** Before release, or when a branch needs rebase and
  force-push, follow [Base Divergence and Rebase](pr-ops-branches-recovery.md#base-divergence-and-rebase).
- **Integration Branches.** When the user designates an Integration Branch for a batch, follow
  [Integration Branches](pr-ops-branches-recovery.md#integration-branches) for branch setup, child waves,
  default-branch syncs and batch closeout.

## 3. Remote CI and Recovery

Before release, inspect PR state and checks via `pull_request_read` (`include: ["checks"]`) and failing logs via
`ci_logs`. Use GitHub CLI/REST for branch-protection required checks, `/check-runs/<id>/annotations` on non-green runs,
commit statuses and required reviews. Also check external bot reviews and any declared blocking bot before release
under [Failures and Exceptions](pr-ops-branches-recovery.md#failures-and-exceptions).

### Remote CI decisions

- **No remote CI.** If the base has no required checks and no CI is configured or reported on the current head, use the
  passing local Final Gate at that head and skip `watch_pull_request`. A failed read or missing configured check never
  proves remote CI is absent.
- **Required checks pending.** Bind `watch_pull_request` and end the turn. Reclassify the current head on wake,
  including any remaining non-required CI.
- **Only non-required CI pending.** Because non-required passes do not wake `watch_pull_request`, schedule one-shot
  `schedule_task` 60 seconds ahead bound to this Tower (`bindToCurrentThread: true`, `freshSession: false`) with PR
  URL, expected head SHA and a unique recheck token, then attach `watch_pull_request` and end the turn. Treat unseen
  configured CI as pending according to whether it is required.

Keep at most one timer per PR; record its ID, token, head SHA and timed recheck count on the In-Flight Board. On wake,
ignore non-matching callbacks, then read current head and CI. If the head changed, clear the old wait and reclassify.
On a matching timed recheck, clear the fired timer, increment the count and, if only non-required CI remains pending,
schedule the next one-shot recheck (up to three per head). Watch wakes keep the timer and count while the same wait
applies; cancel the timer if required checks become pending. If non-required CI stays pending after three rechecks or
scheduling is unavailable, stop automatic release and hand Evidence to the user.

When leaving a CI wait, call `unwatch_pull_request` and cancel any outstanding timer with
`delete_scheduled_task` before proceeding. Clear the wait on success, failure, escalation, brake, stop,
handover or head changes. While a PR stays open after release and awaits a merge, follow the
[Release](pr-closeout.md#release) procedure.

### Failures and exceptions

For failed checks, post-PR repairs, local final gate exceptions, or GitHub rate limits/disconnects, follow
[Failures and Exceptions](pr-ops-branches-recovery.md#failures-and-exceptions) (incl.
[Rate Limits and Disconnects](pr-ops-branches-recovery.md#rate-limits-and-disconnects)).

## 4. Global Brake and Stop

On entering `PR-only Brake` or `Stopped`, immediately inspect all open batch PRs via `pull_request_list` /
`pull_request_read` (incl. queued/auto-merge), disable auto-merge and dequeue affected PRs via GitHub CLI/API, call
`unwatch_pull_request`, cancel CI recheck timers, and report any dequeue failure.

- **Stopped.** Halt dispatch and merges immediately. For every running `Runner Train`, send the `Stopped` notice via
  `t3_thread_send` (`mode: "auto"` to steer an active monitoring turn immediately, or queue if idle) and require each
  Runner to confirm job exit and `Resource Release` before releasing its lock. Resume only on user instruction.
- **PR-only Brake.** Block merges only (dispatch boundaries unchanged). Mark every open batch PR
  `Braked: Awaiting Merge` (ready) or `Braked: Awaiting CI` (unfinished); keep watches/timers off and update readiness
  on later reads.

Only user instructions lift the brake or stop. On resume, reclassify CI at the current head carrying forward its
recheck count. Earlier Train reports update observations only.
