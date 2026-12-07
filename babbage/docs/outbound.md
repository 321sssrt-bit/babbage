# Outbound Sanitization and Check

Single source for Outbound Sanitization, outbound model names, pre-write text checks and pre-push source/history
scans across commits, PRs, Issues, comments and Evidence.

## Sanitization

Remove credentials, personal data (such as contact details), local absolute and temporary paths, hostnames,
private IPs, T3 thread IDs/links, and raw internal gate machine output from commit messages, tracked docs, PRs,
Issues, comments and Evidence. Use sanitized data in screenshots and Evidence; preserve repository code and
ordinary internal JSON fields. Strip channel path prefixes from model names per [Model Names](#model-names). For
public repositories or writes to external ones, also strip private gateway instance names, private business
repository names and internal proprietary terms.

## Model Names

In public and private repositories alike, write a model name in outbound content as only the part of its model ID
after the last `/`. Outbound content covers PR titles and bodies, including Sweep PR bodies, Issues, comments and
their attribution, and commit messages. Apply it to self-reported names as well as routed model IDs, since a
gateway-routed model often reports its channel path. A name without `/` stays as reported. Internal records that
stay in local threads, such as review reports, Dispatch Briefs and closeout reports to Tower, keep the model name
exactly as they record it.

For the synthetic model ID `acme-gw/pool-a/model-x-2`, every kind of outbound content writes `model-x-2`.

| Outbound content | Example |
|---|---|
| Regular PR body | `Author: model-x-2` and `- model-x-2 R1 <reviewed SHA> 9/10 (<rationale>)` |
| Sweep PR body | `Prior verification: model-x-2, <n> references found` |
| Comment attribution | `> 🤖 **model-x-2 responding on behalf of <user>**` |
| Commit message | `Co-authored-by: model-x-2 <noreply@example.com>` |

## Outbound Check

Every commit message, PR title/body, Issue title/body and comment (including [PR takeover](pr-takeover.md) and
Integration Branch closeout PRs) runs these steps before writing:

1. Assemble the full text in a file.
2. Add the attribution: the comment callout in [PR Operations](pr-ops.md) for comments, model names and trailers
   for PR bodies and commits.
3. Sanitize it as [Sanitization](#sanitization) and [Model Names](#model-names) describe.
4. Run `"<skill-dir>/scripts/check-outbound.py" <file>`. Pipe a PR or Issue title through standard input.
5. Send that exact text, such as with `git commit --cleanup=verbatim -F <file>`, or pass the exact checked text to
   `pull_request_create`, `pull_request_update`, `pull_request_respond`, `create_issue` or `comment_on_issue`.

On nonzero exit, write nothing; fix masked hits and repeat steps 3–4. Re-check after any edit, and send only the
exact text that passed:

```sh
"<skill-dir>/scripts/check-outbound.py" body.md    # PASS
printf 'Gate: pass\n' >> body.md                   # edited after the pass
"<skill-dir>/scripts/check-outbound.py" body.md    # rerun; call PR/Issue tool only after PASS
# Before git push, pull_request_create (which pushes) or pull_request_update, also pass --diff below.
```

Before every `git push`, `pull_request_create` or `pull_request_update`, require the full-range `--diff` pass below.
For an existing PR update that edits only metadata, see [History Scan Reuse](#history-scan-reuse).

## Source and History Outbound Scan

Run `"<skill-dir>/scripts/check-outbound.py" --repo <repo> --diff <base> [head]` (`head` defaults to `HEAD`,
`--repo` defaults to `.`, mutually exclusive with `[file]`). Usage errors exit `64`. The script resolves a unique
common ancestor `M` via `git merge-base --all <base> <head>`; invalid refs, missing ancestor or multiple merge-bases
exit `65` (pass an explicit base commit).

- **Per-commit scan.** Scans every commit in `M..head` individually so secrets added earlier and later deleted are
  still caught. Checks added `+` lines (ignoring `+++` headers, deletions and binary files while scanning added
  lines starting with `++`) and newly added file paths.
- **Source ruleset.** Blocks `token`, explicit `t3-thread` links, `mcp:launch:` / `delegated-task:` IDs, quoted
  ID-shaped `threadId` literals (allowing types/variable refs), `config-dir`, `/private/tmp/` and `/var/folders/`
  (incl. `/private/var/folders/`), local `routing-channel`, narrowed `home-path` (real `$HOME` and current username
  segments), narrowed `local-host` (current hostname `.local`) and non-CIDR `private-ip`. Allows synthetic home
  paths, portable `/tmp/...`, CIDR literals (e.g. `10.0.0.0/8`) and short routing instance names.
- **Limited inline exemption.** `outbound-ok: private-ip` and `outbound-ok: local-host` (or comma/pipe-separated
  `outbound-ok: private-ip|local-host`) exempt only `private-ip` and `local-host` on that line, never `token`,
  `home-path`, `t3-thread`, `config-dir`, `temp-path` or `routing-channel`. Output reports exempted count;
  diagnostics print only category, repo-relative path, new-file line number (`0` for added paths) and masked text.
- **Handling hits.** Before pushing, stop on any nonzero exit, remove leaked values from affected commits in
  `M..head` (or add `outbound-ok: private-ip|local-host` only for intentional non-secret fixtures), and rerun on
  final `HEAD` (plus Final Gate if code changed). At Tower closeout, run a fresh scan and require exit `0` before
  release. On a hit, return the PR to the Train to clean history and reverify. On exit `65`, resolve the base ref
  and rerun.

### History Scan Reuse

A `pull_request_update` that only edits existing PR metadata (such as title, body or labels) may reuse a recorded
exit-`0` history scan for the same repository and live `(base, head)` SHAs, with the same unique merge-base,
scanner version and effective source rules. Confirm the live refs before writing. Rule inputs include Git settings
that affect the scan, the local routing table and the scanner's home, username and hostname inputs.
Keep the scan evidence internal.
Run a fresh full-range scan if the prior pass is unavailable or any input changed or cannot be confirmed.
Always sanitize and scan the exact changed text under [Outbound Check](#outbound-check). Pushes, PR creation,
updates that rebase or publish code, and Tower release each require a fresh history scan.
