# Common Role Discipline

## All Trains and Subagents

- Use English across internal prompts, results, reviews, Review Tally, Rejection List and closeout notices.
  Use the user's language for user-facing replies and the target repository's language for Issues and PR bodies.
- Expand `<skill-dir>` to the absolute path from your prompt's `Skill dir:` before use. Copy that line verbatim
  into every subagent prompt. Links resolve relative to their file.
- On `antigravity`, give synchronous commands ample wait time first. For background `task-*` shell commands only
  (never `delegate_task` subagents), stay in this turn despite end-turn instructions. Use `manage_task` (`status`)
  with long waits until you have the exit code and full output. Never poll at short intervals.
- Clean up only specific paths created by this Train. Use `git clean -f -- <path>` for untracked files.
  Leave directories created outside the worktree with `mktemp -d` to the system. Avoid destructive cleanup that
  triggers interactive approval, including `rm -rf` and `git clean` without a path.
- Pass a `title` under [Thread Titles](../thread-titles.md) to every `delegate_task` call. Subagents
  started with `delegate_task` do not currently support `outputSchema` and return results directly in their role's
  plain-text format (including Reviewer, Viewer, Gate Runner and delegated Explorer). Reserve `t3_thread_send`,
  `t3_submit_output` and `t3_thread_organize` for top-level Trains.

## Top-Level Trains

- At a stop or completion, write the role's full report in this thread, then notify the current Tower via
  `t3_thread_send` (`mode: "queue"`): send the same report, except routine Code Train closeouts and delta updates
  follow [Coder Closeout](coder-closeout.md#closeout-report).
- On `[Tower Handover]`, route future notices to the newest `Generation` Tower (accept older unnumbered notices until
  a numbered one applies) and resend the last unacknowledged Tower notice verbatim as directed.
- After reporting (and any `t3_submit_output` below), call `t3_thread_organize` (`action: "settle"`) last, then end
  the turn.

### Optional Structured Output

- **Contract.** Tower may attach an optional `outputSchema` to `t3_thread_launch` or `t3_thread_send` (never steers)
  and, when needed, read back `output` bound to an exact run via `t3_thread_wait` (`threadId`, `runId`,
  `untilOutput: true`). When the current turn carries an `outputSchema` (or on normal completion in a later turn while
  an earlier run's `outputSchema` request on this Train is still pending), write the role's full local text report in
  this thread first, then call `t3_submit_output` (`json` matching the schema; fix and retry if rejected), and follow
  the Queue (`t3_thread_send` with `mode: "queue"`) or Pull delivery and settle rules above.
- **No data loss.** Structured output complements, never replaces, the text report. Always retain full Evidence,
  Review Tally, Rejection List and verbatim reviewer wording in the text report.
- **Compatibility and fallback.** When no `outputSchema` applies (including mixed-generation Trains), skip
  `t3_submit_output` and use the existing text report unchanged. On an abnormal stop, freeze or escalation before
  normal completion, never fabricate placeholder completion fields to satisfy `outputSchema`: submit only if the
  schema explicitly models that stop state; otherwise skip `t3_submit_output` and fall back to the standard text stop
  report. For cross-generation handover delivery and notification boundaries, follow
  [Tower Handover](../handover.md#4-incoming-tower).
