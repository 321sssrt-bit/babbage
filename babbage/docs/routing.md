# Routing Rules

## 1. Lookup Priority and Cold Start

- Read the local table at `${XDG_CONFIG_HOME:-$HOME/.config}/babbage/routing.md`. If the target repository's
  optional `AGENTS.md` or `CONTRIBUTING.md` points to an override such as `docs/agents/babbage-routing.md`,
  apply it by slot. An override specifies only a Model Family or model short name and an effort policy. Tower
  matches a local instance. The local table supplies the review mode.
- Before the first Train in each wave or a direct subagent dispatch, reread the local table from disk. Run
  `git fetch origin <default-branch>` and read the override (and its root-doc pointer, following
  [Preflight Edge Cases](dispatch-reference.md#preflight-edge-cases) for Git symlink reads and `AGENTS.md`
  context reuse) from that remote ref. Check Model Family diversity after merging the tables. Reuse the result for
  the same role within a wave. Reread and recheck for a new role or a user routing change. For a read-only
  Retrospective, use an existing remote ref or `HEAD` without fetching, and record the ref and SHA.
- Trains, including Read-only, Sweeper and Runner Trains, take every subagent model, including any substitute, only from
  the Dispatch Brief's `## Subagent Models` and never read the local table. On a missing entry, a Train stops and
  reports to Tower.

### Code Slot Lookup

Match the Ticket title prefix to a slot in the effective routing table under [Tracks](../SKILL.md#1-tracks)
(English built-in prefixes are case-insensitive).

| Built-in Track prefix | Slot |
|---|---|
| `[Backend]` / `【后端】` | `Code: Backend` |
| `[Frontend]` / `【前端】` | `Code: Frontend` |
| `[Visual]` / `【视觉】` | `Code: Visual` |

For a custom Track declared by the target repository, remove the enclosing brackets from the title prefix and match
`Code: <TrackName>` using the exact remaining text. Keep its language, case and suffixes. For example,
`【数据车】` matches `Code: 数据车` and `【Rendering】` matches `Code: Rendering`.

If the effective table has no explicit custom slot, use `Code: Visual` for a visual Track (including existing custom
declarations specifying `Visual Car`), `Code: Frontend` for a client or frontend Track, and `Code: Backend` for any
other Code Train.

For a `Runner Train`, use the optional `Runner` slot when present in the six-column local table or three-column
repository override; when omitted, inherit the effective `Code: Backend` slot. If an explicit `Runner` configuration
is unavailable, malformed or conflicts, stop and report the routing error under section 2 instead of silently falling
back. No new built-in Track is added for `Runner Train`.

If neither source provides a usable table or a required slot is missing, stop at preflight and ask the user to run
`/babbage-setup` (`$babbage-setup` in Codex).

## 2. Local Execution and Availability

Tower, Trains and subagents run on the current session's machine. Omit `environmentId` from
`orchestrator_capabilities`, `t3_thread_launch` and `delegate_task`. Keep routing local to this machine.
Reserve `t3_environment_links`, other machines and `scratch` for work outside this local routing flow.

1. Only before this Tower generation's first actual Train or direct subagent dispatch, call
   `orchestrator_capabilities` once without `search` and cache it for this generation (skip it during read-only
   inventory such as `盘点` / `list candidates`, while keeping section 1's local-table and repo-override freshness
   checks unchanged). Verify that each selected instance is enabled, has `canRunChildTask: true`, has no blocking
   `constraints`, and offers the selected model. If the response is truncated to a file on disk, run a targeted filter
   command to extract only the routed instances and models instead of reading the full raw JSON back into context.
   Reuse that cached result across waves in the same generation; recheck only when the cache does not cover a new role
   or model, or after a dispatch error (within host limits). Search by short name only if `omittedModels > 0` hides the
   target.
2. If an instance or model is unavailable, an override matches multiple channels or effort bounds conflict,
   list the candidates or conflicts and stop for the user's decision.
3. Set `instanceId`, `model` and `options` explicitly in the top-level Train's `modelSelection`. Set
   `providerInstanceId`, `model` and `options` explicitly in the subagent's `target`. Use exact model IDs.

### Cross-driver Tool Approval Limits

- Runtime modes ascend as `approval-required < auto-accept-edits < auto < full-access`.
  A child thread or a `t3_thread_send` target can run at most at the caller's mode.
- Regardless of whether routing includes `antigravity`, always omit `runtimeMode` when launching any top-level Train
  (Code, Read-only, Sweeper or Runner) so it inherits Tower's permission level. Strictly forbid `Tower > Train`, which
  blocks Train-to-Tower `t3_thread_send` callbacks. Pass `runtimeMode: "auto"` explicitly only for leaf `codex`
  subagents, and only when the parent session's runtime mode is at least `auto` (otherwise omit it to inherit).
- When routing includes `antigravity`, run Tower at `full-access` so top-level Trains inherit `full-access`.
  The `auto` mode is unsupported by `antigravity` and downgrades on inheritance, causing repeated approval prompts.
  If `pendingApproval` is nonempty or Auto-Review denies an operation, use `task_cancel` and redispatch once with a
  permission-compatible substitute that meets the role's Model Family requirements.
- If Tower or the Train runs below `full-access`, skip `antigravity` slots. Select a permission-compatible substitute
  that meets the role's Model Family requirements. If none is eligible, stop at preflight for the user's decision.

## 3. Table Header and Dynamic Effort

Use one standalone `Review Mode: standard-dual` or `Review Mode: degraded-single` line. See the
[Routing Table Example](routing.example.md) for the six columns and 13 built-in slots. An optional `Runner` row (at
most one, matching the table format with a non-empty `Model Family`) is accepted in either the six-column local table
or a three-column repository override; omitting it inherits effective `Code: Backend`. An existing valid `Hygiene`
row (at most one, matching the table format) in the six-column local table or a three-column repository override is
accepted as historical and ignored during dispatch (no unknown-slot error, availability check or reconfiguration
trigger), while duplicates, malformed rows, missing required slots and other unknown slots remain structural errors
and private values in that row stay covered by [Outbound Check](outbound.md).

- The common effort ladder is `low < medium < high < xhigh < max < ultra`. The highest `claudeAgent` level maps to
  `ultrathink`. Use the Train's baseline effort. If a complexity adjustment is authorized, respect the row's
  `(ceiling <level>)`.
- Reviewers and Viewers may use fixed effort, `none` (send only Extra Options), or the frozen relative tokens
  `=car` / `=car-1`. Relative effort can include `(ceiling <level>)` or `(floor <level>)`. Gate Runner, Sweeper,
  Sweeper Verifier, Runner and both Exploration slots use fixed effort or `none`. For a Tower-dispatched Visual Review
  during PR takeover, treat relative effort as `none`. Apply the common effort ladder above directly for routine
  dispatch; read [Effort Notation](routing-guide.md#effort-notation) only on effort-notation ambiguity or when
  configuring or changing routing.
- Clamp the target effort to the row's floor and ceiling. Eligible levels are those the model supports within
  the ceiling, inclusive. Take the closest eligible level at or below the target. If all eligible levels are
  higher than the target, use the lowest eligible level. Stop for the user's decision if there are no eligible
  levels or the result falls below the floor.
  Map the resulting effort to the instance's option key, such as `reasoningEffort`, `effort`, `thought_level` or
  `thinking`. Merge it with the Extra Options JSON and include the final `options` in the Dispatch Brief.

## 4. Model Family Diversity and Review Fallback

For routine dispatch, use the `Model Family` column in the local routing table directly; skip `routing-guide.md`
unless resolving an unfamiliar Model Family from a repository override, handling ambiguity, or configuring or changing
routing ([Routing Guide](routing-guide.md#1-model-family-diversity-and-review-mode)).

- In `standard-dual`, start with `Review Primary 1` and `Review Primary 2`. Use `Review Fallback` in place of
  a primary that shares a Model Family with the Code Train or a selected reviewer, or is skipped under section 2.
  If the two reviewers still cannot differ from the Code Train and each other, stop for the user to adjust routing.
- In `degraded-single`, select one primary reviewer with a different Model Family from the Code Train and a
  compatible runtime mode. If no route qualifies, stop for the user to adjust routing.
