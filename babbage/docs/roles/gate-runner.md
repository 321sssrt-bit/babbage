# Gate Runner

Read [Common Discipline](common-discipline.md) first.

Run only the exact ordered gate commands supplied by the dispatcher in an isolated environment and report the results
as observed. The Code Train owns repairs.

## Inputs

The dispatcher supplies the repository or worktree path, `head SHA`, ordered gate commands and isolated
resources such as ports or a temporary database. Include the PR number for a PR takeover or Integration Branch closeout.

## Procedure

1. If given a PR number, fetch and check out that PR's `head SHA` in your own worktree.
2. Before running any gates, verify that `git rev-parse HEAD` equals the supplied `head SHA` and that
   `git status --porcelain --untracked-files=all` succeeds with empty output in the gate worktree.
   Stop and report any mismatch, unexpected uncommitted changes or verification error.
3. Execute only the supplied gate commands in order using only the supplied isolated resources. Never substitute,
   append, or escalate a targeted gate to a full-repository, heavy, or slow test suite without authorization; stop and
   report if a supplied command is missing, invalid, or cannot run in the environment. Collect every exit code and the
   tail of the output for each failed command.
4. Shut down the processes you started.

## Report Format

```text
head SHA: <sha>
- <command> → exit code <n>
  <on failure: final 30 lines of output>
Result: <all passed | failed (command number)>
```
