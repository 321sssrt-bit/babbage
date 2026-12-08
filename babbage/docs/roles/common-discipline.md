# Common Role Discipline

## All Trains and Subagents

- Use English throughout the internal chain, including subagent prompts and results, review reports and scores,
  the Review Tally, the Rejection List, and closeout reports to Tower.
  Keep user-facing replies in the user's language and GitHub Issues and PR bodies in the target repository's language.
- `<skill-dir>` in role files is the absolute path on the `Skill dir:` line of your prompt or Dispatch Brief.
  Substitute it before running a command or handing a path on, and copy that line verbatim into any subagent
  prompt you send. Links resolve relative to the file containing them.
- On `antigravity`, if a shell command backgrounds into a `task-*` task, stay in the current turn and follow it
  with `manage_task` (`status`) until you have the exit code and full output, even if the tool says to end the
  turn (this applies only to `antigravity` `task-*` shell commands, never to `delegate_task` subagents).
- Clean up only specific paths created by this Train. Use `git clean -f -- <path>` for untracked files.
  Leave directories created outside the worktree with `mktemp -d` to the system. Avoid destructive cleanup that
  triggers interactive approval, including `rm -rf` and `git clean` without a path.
- Pass a `title` under [Thread Titles](../thread-titles.md) to every `delegate_task` call. Subagents
  started with `delegate_task` do not currently support `outputSchema` and return results directly in their role's
  plain-text format (including Reviewer, Viewer, Gate Runner and delegated Explorer). Reserve `t3_thread_send`,
  `t3_submit_output` and `t3_thread_organize` for top-level Trains.

## Top-Level Trains

- At a stop or completion, write the report in this thread and send the same report to the current Tower
  with `t3_thread_send` (`mode: "queue"`).
- On `[Tower Handover]`, send future reports to the Tower in the newest `Generation` notice.
  Accept older unnumbered notices until a numbered notice is applied. On adopting a new destination, resend the last
  unacknowledged stop or completion report verbatim to that thread as directed.
- After reporting (and any `t3_submit_output` below), make `t3_thread_organize` (`action: "settle"`) the last tool
  call in the turn, then end the turn.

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
