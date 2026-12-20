# Routing Rules

## 1. Lookup Priority and Cold Start

- Read the local table at `${XDG_CONFIG_HOME:-$HOME/.config}/babbage/routing.md`. If the target repository's
  optional `AGENTS.md` or `CONTRIBUTING.md` points to an override such as `docs/agents/babbage-routing.md`,
  apply it by slot. An override specifies only a Model Family or model short name and an effort policy. Tower
  resolves the request under section 2. The local table supplies the review mode.
- Before the first Train in each wave or a direct subagent dispatch, reread the local table from disk. Run
  `git fetch origin <default-branch>` and read the override (and its root-doc pointer, following
  [Preflight Edge Cases](dispatch-reference.md#preflight-edge-cases) for Git symlink reads and `AGENTS.md`
  context reuse) from that remote ref. Check Model Family diversity after merging the tables. Reuse the effective
  configuration for the same role within a wave. Reread and recheck for a new role or a user routing change.
  For a read-only Retrospective, use an existing remote ref or `HEAD` without fetching, and record the ref and SHA.
- Trains, including Read-only, Sweeper and Runner Trains, take every subagent model, including any substitute, only from
  the effective Dispatch Brief's `## Subagent Models` and never read the local table. On a missing entry, a Train
  stops the affected dispatch and reports to Tower for a
  [Brief Amendment](roles/coder-exceptions.md#single-slot-brief-amendment) when supported.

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
repository override. When omitted, inherit the effective `Code: Backend` slot. Apply preflight to an explicit
`Runner` row as configured, including when it is unavailable, malformed or conflicting.

### Required Slots and Table Health

- **Table health.** Summarize defects across the local table and applicable override, marking unchecked availability
  as unverified. Report missing built-in rows, malformed or conflicting rows, unavailable routes and
  [option validation](#model-option-validation) defects found in the cached capabilities. Stop routing for the affected
  scope if shared configuration cannot be resolved, such as a missing or unreadable local table, an invalid
  review-mode header needed by a Code Train or an override error that cannot be attributed to a slot. Ask the user to
  run `/babbage-setup` (`$babbage-setup` in Codex).
- **Required slots.** For each candidate, resolve its Train slot and the subagent slots required by its Brief and
  effective review mode, including visual roles when applicable. For a direct dispatch, resolve the assigned role.
  Code Trains require Gate Runner unless
  [direct execution](dispatch-reference.md#worktree-environment-and-direct-gates) is declared via
  `- Direct Final Gate:`. Skip only that assignment's Gate Runner lookup. Continue checking all
  13 built-in slots for table health and keep leaf `codex` permissions unchanged.
  Apply Code Slot Lookup, review fallback, effort, diversity and permissions under sections 2–4. If a required route
  is missing, ambiguous or unavailable after these rules, stop that assignment before launch and ask the user to
  resolve the slot through setup. For Tickets, apply [Routing Holds](dispatch-reference.md#ticket-selection-branches).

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
2. For a configured pool or multiple matches from a repository override or temporary model request, use
   [Account Pools](#account-pools). Report unavailable routes, effort conflicts and
   [option validation](#model-option-validation) defects under
   [Required Slots and Table Health](#required-slots-and-table-health).
3. Set `instanceId`, `model` and `options` explicitly in the top-level Train's `modelSelection`. Set
   `providerInstanceId`, `model` and `options` explicitly in the subagent's `target`. Use exact model IDs and only
   options validated under [Model Option Validation](#model-option-validation).

### Cross-driver Tool Approval Limits

- Runtime modes ascend as `approval-required < auto-accept-edits < auto < full-access`.
  A child thread or a `t3_thread_send` target can run at most at the caller's mode.
- Regardless of whether routing includes `antigravity`, always omit `runtimeMode` when launching any top-level Train
  (Code, Read-only, Sweeper or Runner) so it inherits Tower's permission level. Strictly forbid `Tower > Train`, which
  blocks Train-to-Tower `t3_thread_send` callbacks. Pass `runtimeMode: "auto"` explicitly only for leaf `codex`
  subagents, and only when the parent session's runtime mode is at least `auto` (otherwise omit it to inherit).
- When routing includes `antigravity`, run Tower at `full-access` so top-level Trains inherit `full-access`.
  The `auto` mode is unsupported by `antigravity` and downgrades on inheritance, causing repeated approval prompts.
  If `pendingApproval` is nonempty or Auto-Review denies an operation, verify the task under
  [Runtime Provider Failure](#runtime-provider-failure), then cancel the affected delegate and redispatch once
  with an authorized permission-compatible substitute that meets the role's Model Family requirements.
- If Tower or the Train runs below `full-access`, skip `antigravity` slots. Select a permission-compatible substitute
  that meets the role's Model Family requirements. If none is eligible, mark the affected slot unavailable.

### Account Pools

**Declaration.** In the six-column local table, mark each member's Slot as `Pool: <slot>`, using the exact slot
name after the prefix. Declare at least two rows with distinct Instance IDs and the same exact Model ID and
Model Family. Use one row per instance of the same provider/account type and driver, with separate account quotas.
Each row supplies its own effort and Extra Options. Keep the usual unprefixed row for a single instance.
A slot can have one pool or one unprefixed row. Only active slots can be pooled.
Pool membership comes from the local table. Repository overrides keep their three-column format.

**Matching.** Use the effective slot's pool for its configured model. Run ordinary model matching for a repository
override or a temporary model request. Multiple matches qualify for round-robin only when all
matched instance/model pairs belong to the same configured pool for that slot. Otherwise list the matches and ask the
user to choose. Check this before filtering cooling accounts. Respect an explicitly named instance as a pin.
An inherited slot uses the source slot's pool and cursor. Count a pool as one Model Family in all diversity checks.

**Dispatch.** Check that pool members use the same driver in local capabilities. Start at the first member in
table order, or just after the last assigned member for that pool, wrapping at the end. Validate candidates under
sections 2–4, including exact model, runtime mode, effort and options. Skip ineligible or cooling members.
Serialize assignment for the same pool and advance on an accepted launch, including concrete subagent selections
in an accepted Train's Brief. Read-only checks leave the cursor
untouched. Put only the selected concrete route in tool calls and each Brief entry. Trains report quota evidence
to Tower and keep using the Brief contract.

**Shared cooldowns.** Tower uses `<skill-dir>/scripts/pool-cooldown.py` for all pools and projects on this
machine under the same user. Keep `<state-dir>/babbage/cooldowns.json` local. On ledger errors hold affected
routing and report. Use the following commands:

- Before each selection run `status --instances <id> [<id> ...]` for the pool, including any pin. Skip
  `cooling` instances across pools regardless of model. A pinned cooling instance blocks the request.
  `healthy` means no active exclusion at read time (including at or after UTC reset). Check capabilities as
  usual. For explicit requests or unknown cold-start availability see [Light Probe](routing-guide.md#light-probe).
- Only when provider evidence identifies the instance and confirms quota exhaustion, run
  `record --instance-id <id> --model <model> --reason quota-exhausted --source <evidence-ref>` with
  `--reset-at <UTC>` (ISO-8601) or the provider's relative duration, e.g. `--reset-at "Resets in 1h2m3s"`
  at observation time. For unknown resets use `--until manual-user-lift`. Never guess a deadline or record
  a generic 429, timeout, permission error or transient outage. Keep secrets out of evidence references.
- For early or manual recovery, confirm with the user or provider against the observed `record_id`, then run
  `clear --instance-id <id> --if-record <record_id> --confirmed-by user` (or `provider`). On stale clear,
  reread and require fresh confirmation. Read-only Retrospectives use only `status` before approval.

At [Tower Handover](handover.md#2-outgoing-tower), retain each batch's independent `Pool Cursors`. Treat snapshot
`Routing Cooldowns` as historical evidence only. Always reread the shared ledger, even if empty or absent.
Never replay, merge or restore snapshot cooldowns over newer records or clears.

After a confirmed rejection use the next eligible unpinned member under
[Runtime Provider Failure](#runtime-provider-failure). Apply reports from accepted work to future selections.
If no member is eligible, report the affected slot and its blocking reasons. Changing models needs user approval.

**Tower in-place account change.** Only after confirmed exhaustion of Tower's own instance (never on low
remaining quota), record it as above. If the user pinned this session to the instance, stop and report.
Otherwise select a healthy member of the same unambiguous configured pool under the dispatch rules above,
requiring the same driver, identical model ID and support for the current effort and options. Preserve permissions.
If eligible, call `t3_thread_configure(modelSelection: {instanceId, model, options})` on this Tower thread,
then read back with `t3_thread_configure` without a selection. Verify the instance, model and options before
continuing or advancing the cursor. If no member qualifies, configuration fails or verification is uncertain,
stop and report. This affects subsequent turns only. Reconcile failed or in-flight work separately and always
honor mandatory context or threshold handovers.

## 3. Table Header and Dynamic Effort

Use one standalone `Review Mode: standard-dual` or `Review Mode: degraded-single` line. See the
[Routing Table Example](routing.example.md) for the six columns and 13 built-in slots. An optional `Runner` row (at
most one, matching the table format with a non-empty `Model Family`) is accepted in either the six-column local table
or a three-column repository override; omitting it inherits effective `Code: Backend`. An existing valid `Hygiene`
row (at most one, matching the table format) in the six-column local table or a three-column repository override is
accepted as historical and ignored during dispatch. Its private values stay covered by [Outbound Check](outbound.md).
Report duplicates, malformed rows, missing built-in slots and unknown slots under
[Required Slots and Table Health](#required-slots-and-table-health).

- The common effort ladder is `low < medium < high < xhigh < max < ultra`. The highest `claudeAgent` level maps to
  `ultrathink`. Use the Train's baseline effort. If a complexity adjustment is authorized, respect the row's
  `(ceiling <level>)`.
- Reviewers and Viewers may use fixed effort, `none` (send only Extra Options), or the frozen relative tokens
  `=car` / `=car-1`. Relative effort can include `(ceiling <level>)` or `(floor <level>)`. Gate Runner, Sweeper,
  Sweeper Verifier, Runner and both Exploration slots use fixed effort or `none`. For a Tower-dispatched Visual Review
  during PR takeover, treat relative effort as `none`. Apply the common effort ladder above directly for routine
  dispatch; read [Effort Notation](routing-guide.md#effort-notation) only on effort-notation ambiguity or when
  configuring or changing routing.
- First filter the model's supported effort levels to the row's inclusive `[floor, ceiling]` interval. An omitted
  bound leaves that end of the ladder unrestricted. Choose the eligible level closest to the target on the ladder,
  preferring the lower level on a tie. A route with no supported level in the interval is unavailable.
  Map the resulting effort to the model's declared effort option key, validate it and `Extra Options` under
  [Model Option Validation](#model-option-validation), then merge the validated options into the Dispatch Brief.

### Model Option Validation

Keep the effort-mapped option key (derived from `Effort`, such as `reasoningEffort`, `effort`, `thought_level` or
`thinking`) distinct from the row's handwritten `Extra Options` JSON object. Whenever `orchestrator_capabilities` is
checked, validate each active slot row's effort-mapped option and `Extra Options` separately against that exact
model's declared `options` list (an omitted or empty `options` list declares no supported options):

- **Effort-mapped option.** When `Effort` is not `none`, verify that the model declares a matching effort option key
  and accepts the resolved effort value.
- **Handwritten `Extra Options`.** Require a valid JSON object (`{}` when empty). Every key must appear in the model's
  declared `options` list, every value must match that option's declared allowed values or type, and no key may
  duplicate or conflict with the model's effort-mapped option key (manage effort exclusively in `Effort`, using `none`
  to leave effort unset).
- **Defect handling and no pass-through.** Record any undeclared option key, invalid value, malformed `Extra Options`
  JSON or effort-key conflict as a slot configuration defect in
  [Required Slots and Table Health](#required-slots-and-table-health) and treat that row as unavailable for dispatch.
  Never pass unsupported, invalid or conflicting options through to `modelSelection.options`, subagent `target.options`
  or the Dispatch Brief.

## 4. Model Family Diversity and Review Fallback

For routine dispatch, use the `Model Family` column in the local routing table directly; skip `routing-guide.md`
unless resolving an unfamiliar Model Family from a repository override, handling ambiguity, or configuring or changing
routing ([Routing Guide](routing-guide.md#1-model-family-diversity-and-review-mode)).

- In `standard-dual`, start with `Review Primary 1` and `Review Primary 2`. Use `Review Fallback` in place of
  a primary that shares a Model Family with the Code Train or a selected reviewer, or is skipped under
  [Cross-driver Tool Approval Limits](#cross-driver-tool-approval-limits).
  If the two reviewers still cannot differ from the Code Train and each other, that review assignment is unavailable.
- In `degraded-single`, select one primary reviewer with a different Model Family from the Code Train and a
  compatible runtime mode. If no route qualifies, that review assignment is unavailable.

## Runtime Provider Failure

Apply on 429, transient unavailability, interrupted responses and delegates that settle without a usable final
report. First read back the exact attempt. For a Train launch, reconcile under
[Train Launch](dispatch-reference.md#train-launch). For a delegate, use its returned task outcome and
`t3_thread_read` on the known child, or inspect the parent run activity to recover its identity when the call
reply was lost. Check the role, input SHA and report, including one delivered after an initial error. A missing
callback, short response or search miss alone leaves acceptance uncertain.

| Readback | Action |
| --- | --- |
| Usable role report at the assigned SHA | Keep it and follow the role's normal outcome, including low review scores, blockers, visual findings and failing gate commands. |
| Confirmed pre-start rejection, permission block, terminal provider/transport failure, or premature exit without a usable report | Recover the affected assignment. If its delegate is still pending, confirm cancellation by `taskId` before redispatch. |
| Other active or waiting attempt, or still ambiguous | Retain the original assignment and hold dependent work. Let active work finish, or report unresolved delivery to Tower. |

After a confirmed failure, retry the same route once for a transient error, or use one authorized substitute
for that assignment. Check exact model, effort, supported options, permissions and role suitability before
dispatch. Apply [Account Pools](#account-pools) to confirmed account quota exhaustion. For an accepted Train,
reconcile and recover that thread before considering any replacement. For a Code Train delegate, use the
effective Brief's route or its eligible `Review Fallback`; ask Tower for a
[Single-Slot Brief Amendment](roles/coder-exceptions.md#single-slot-brief-amendment) when no authorized route
qualifies. Respect the review mode and Model Family requirements against the Train and its sibling reviewer.
If recovery fails, retain the evidence and report the affected assignment to Tower. Tower escalates when no
authorized compatible route is available.
