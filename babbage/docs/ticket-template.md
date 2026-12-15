# Dispatch Brief Template

Single source of truth for the Dispatch Brief field contract across `Code Train`, `Read-only Train`, `Sweeper` and
`Runner Train`. Follow [Dispatch](../SKILL.md#3-dispatch) and
[Dispatch Boundaries](dispatch-reference.md#dispatch-boundaries) when preparing a Brief.

- **Dispatch-time facts only.** Include only the heading, header keys, sections and item labels defined below for the
  Train's variant. Carry dispatch-time facts and path pointers; never restate the Ticket's goal, acceptance criteria
  or boundaries, and never repeat role instructions.
- **Language and paths.** Fill all placeholders in English (including the translated Ticket title) and leave no
  unexpanded `<...>` placeholders. Preserve literal Track prefixes, identifiers and paths. Expand `<skill-dir>` to
  the absolute path of the main skill directory defined in [Babbage](../SKILL.md) and write the same path on
  `Skill dir:` (the Train copies that line verbatim into every subagent prompt).
- **Structure.** Place only the variant's header key-value lines (and `Base and Authorization:` sub-items where
  defined) between the `#` heading and the first `##` section, with no extra prose. Inside each `##` section, put all
  content under its defined top-level `- ` bullet items; indented continuation lines and fenced code blocks under an
  item are allowed, while unowned prose paragraphs and extra sections or labels are forbidden.

## Code Train

```
# <Track prefix> #<Ticket number> | <English Ticket title>

Role instruction: Read <skill-dir>/docs/roles/coder.md first.
Skill dir: <absolute path of the main skill directory>
Tower Thread: <Tower thread link> (threadId: <threadId>)
Ticket: <full Issue URL>
Base and Authorization:
- Worktree Base: origin/<default branch or Integration Branch>
- PR Base: <default branch or Integration Branch>
- Direct Test Evidence: authorized on temporary non-production resources for this Ticket

## Scope
- Allowed Files: <files or directories>
- Required Reads: <specific pointers not covered by the Ticket, root docs or Allowed Files, or none>

## Gates
- Iteration Check: <static checks and affected unit/E2E commands, or the Final Gate if commands are combined>
- Final Gate: <client or full PR gate command selected under Dispatch>

## Isolated Resources
- <port, temporary database or other non-overlapping resource, or none>

## Subagent Models
- Review Mode: <standard-dual | degraded-single>
- Review A: providerInstanceId=`<id>`, model=`<model>`, options=`<json>`
- Review B: providerInstanceId=`<id>`, model=`<model>`, options=`<json>`
- Gate Runner: providerInstanceId=`<id>`, model=`<model>`, options=`<json>`
```

- **Header and `Base and Authorization:`.** Include the exact header keys above (never `Objective:` or
  `Scan Base SHA:`). Single-Ticket Briefs use `Ticket: <full Issue URL>` with the same Ticket number as the heading.
  For an authorized
  [Controlled Co-dispatch](dispatch-reference.md#controlled-co-dispatch) Code Train (`N = 2`), replace the heading
  with `# <Track prefix> #<n1>+#<n2> | <English joint summary>`, replace `Ticket:` with `Tickets:` carrying exactly
  2 unique same-repo Issue URLs (inline comma-separated or two `- <full Issue URL>` lines; mutually exclusive with
  `Ticket:`), and include `- Joint Delivery:` under `Base and Authorization:`. Add optional items under
  `Base and Authorization:` only when applicable, and omit them otherwise:
  - `- PR-only brake: keep auto-merge off` — under `PR-only Brake`.
  - `- Test-infra Ticket: tests allowed` — for a user-designated test-infrastructure Ticket or a user-approved
    Integration Branch [batch integration test Ticket](tickets-reference.md#batch-integration-test-tickets) (keep
    `Allowed Files:` scoped to tests; mutually exclusive with Co-dispatch).
  - `- Migration Authorization: allowed` — only for a single Ticket explicitly authorized for a large migration
    or refactor by its Ticket or Integration Branch decision. Omit otherwise. See [PR Budget](pr-budget.md).
  - `- Joint Delivery: #<n1>, #<n2> (authorized batch policy)` — required when and only when `Tickets:` is used for an
    authorized Co-dispatch Code Train; Ticket numbers must match `Tickets:`. Incompatible with `- Investigation Scope:`,
    `- Test-infra Ticket:`, `- Migration Authorization:` and `- Visual Baseline:`.
- **`## Scope`.** Use these items only (each at most once):
  - `- Allowed Files:` vs `- Investigation Scope: <directory list>` — mutually exclusive; include exactly one. Use
    module/directory-level paths (or specific files) in `- Allowed Files:` as a concurrency collision lock; new files
    inside an existing module are covered by its directory, and only a Ticket-mandated new top-level module or root
    file (whose top-level path does not yet exist at base) may use `new: <literal-path>`. Repository root `.`,
    absolute paths, `..`, wildcards and inline prose notes are forbidden; wrap any literal path containing spaces in
    backticks (and use backticks or indented `- ` lines for paths with commas). Use `- Investigation Scope:` only when
    the root cause is unknown, listing existing related source and test directories (include extra starting pointers
    under `- Required Reads:` only if not already named in the Ticket; otherwise write `none`); follow
    [Investigate Before Fixing](roles/coder-debug-first.md).
  - `- Exclusions: <adjacent paths occupied by active Trains or unmerged PRs>` — optional; include only when adjacent
    paths are occupied by active Trains or unmerged PRs, and omit otherwise. Use bare literal paths only (no inline
    prose notes or fenced-only blocks; wrap paths containing spaces in backticks).
  - `- Required Reads:` — required; list only specific pointers (exact file paths, sections/anchors or Ticket
    comments) needed to start that are not already covered by the Ticket, repository root docs or `Allowed Files:`.
    Where applicable, point to the recorded single-delivery authorization and its covered scope for Review.
    Write `none` when no extra pointer is needed.
  - `- Capture Evidence: <pages and capture specs, or confirmed new page/item>` — optional, for a Visual Track or
    visible-change Code Train only. Include only when the Ticket omits pages/viewports or render specs (resolve
    missing web specs under [Web Capture Specs](roles/viewer.md#web-capture-specs)), or when marking a confirmed new
    page or item (no baseline). Omit otherwise.
  - `- Visual Baseline: <baseline SHA>[; shots: <page/spec: path>...; remaining: <views>]` — optional, for a
    Visual Track or visible-change Code Train only. Include when overriding `base SHA` with a convergence baseline
    SHA or supplying verified baseline shots at that exact SHA per
    [Partial Visual Tickets](pr-ops-branches-recovery.md#partial-visual-tickets) and [Viewer Role](roles/viewer.md).
    Omit otherwise.
- **`## Environment` (optional).** Omit when no preparation is needed. Otherwise include one
  `- Worktree Dependencies: <approved offline source and preparation method>` item, including cleanup per
  [Worktree Environment and Direct Gates](dispatch-reference.md#worktree-environment-and-direct-gates).
- **`## Gates` and `## Isolated Resources`.** Include both `- Iteration Check:` and `- Final Gate:` under `## Gates`.
  By default require `- Gate Runner:` under `## Subagent Models`. Only when the target root docs or Ticket explicitly
  declare `- Direct Final Gate: local-cache`, `- Direct Final Gate: loopback` or `- Direct Final Gate: docker`, copy
  that single line under `## Gates` and omit `- Gate Runner:`. The Code Train then runs the same Final Gate directly.
  Under `## Isolated Resources`, list one or more `- ` items for non-overlapping resources, or `- none`.
- **`## Subagent Models`.** Fill every subagent model with a resolved `providerInstanceId`, `model` and JSON object
  for `options` under [Routing Rules](routing.md#3-table-header-and-dynamic-effort). The Train stops and reports on
  a missing entry. Append `` , runtimeMode=`<mode>` ``
  only when explicit `runtimeMode` is required by
  [Cross-driver Tool Approval Limits](routing.md#cross-driver-tool-approval-limits); omit `runtimeMode` to inherit.
  - Under `Review Mode: standard-dual`, include both `- Review A:` and `- Review B:` from two distinct Model Families,
    both different from the Train's. Under an explicit `Review Mode: degraded-single`, omit `- Review B:` and include
    only `- Review A:` outside the Train's Model Family.
  - `` - Review Fallback: providerInstanceId=`<id>`, model=`<model>`, options=`<json>` `` — optional; include only when
    supplying an in-Train fallback route.
  - `- Viewer: Baseline Screenshot: ...` and `- Viewer: Visual Review: ...` — required for a Visual Track or
    visible-change Code Train, including Custom Tracks with a visual workflow. Omit otherwise. Follow the
    [Pre-Dispatch Brief Check](dispatch-reference.md#pre-dispatch-brief-check).
- **Follow-up notices.** Use separate notices for `[Lightweight Check]` and `[Tower Closeout Approval]` per
  [Coder](roles/coder.md), or a [Single-Slot Brief Amendment](roles/coder-exceptions.md#single-slot-brief-amendment).

## Read-only Train

```
# Read-only | <one-line objective>

Role instruction: Read <skill-dir>/docs/roles/explorer.md first.
Skill dir: <absolute path of the main skill directory>
Tower Thread: <Tower thread link> (threadId: <threadId>)
Objective: <two or three sentences>

## Scope
- Search Scope: <paths, thread links or repository>

## Questions
- <question 1>
```

- Uses only the heading, four header keys and two sections above. Omit `Ticket:`, `Tickets:`, `Scan Base SHA:`,
  `Base and Authorization:`, `## Gates`, `## Isolated Resources` and `## Subagent Models`.
- `## Scope` contains only `- Search Scope:` (never `Allowed Files:`, `Investigation Scope:`, `Exclusions:`,
  `Required Reads:`, `Capture Evidence:` or `Visual Baseline:`).
- `## Questions` contains one or more `- ` bullet items; indented continuation lines and fenced code blocks under a
  question item are allowed.

## Sweeper

```
# Sweep | <scope>

Role instruction: Read <skill-dir>/docs/roles/sweeper-execute.md first.
Skill dir: <absolute path of the main skill directory>
Tower Thread: <Tower thread link> (threadId: <threadId>)
Scan Base SHA: <base SHA>
Base and Authorization:
- Worktree Base: origin/<default branch>
- PR Base: <default branch>
- Direct Test Evidence: authorized on temporary non-production resources for this Sweep

## Scope
- Allowed Files:
  - <category> | <path> | <whole file or line range, start/end markers and original text>
    verifier: <model ID>, refs: <count>
- Exclusions: <active Trains' allowed files, unmerged PR files and other exclusions, or none>

## Gates
- Final Gate: <full repository PR gate command>

## Isolated Resources
- <port, temporary database or other non-overlapping resource, or none>
```

- Uses [Sweeper Execution](roles/sweeper-execute.md) against the default branch only. Omit `Ticket:`, `Tickets:`,
  `Objective:`, `PR-only brake:`, `Test-infra Ticket:`, `Migration Authorization:`, `Joint Delivery:`,
  `Investigation Scope:`, `Search Scope:`, `Required Reads:`, `Capture Evidence:`, `Visual Baseline:`,
  `Iteration Check:` and `## Subagent Models`.
- Under `- Allowed Files:`, list the final approved deletions after user selection, verification and refreshed
  exclusions as indented continuation items (with fenced blocks for original text where needed). Include each
  category, path, block line range, start/end markers, original text, and the independent verifier's actual model ID
  and reference counts.
- Always include `- Exclusions:` (write `none` when empty), `- Final Gate:` (the full repository PR gate) and at
  least one `- ` item under `## Isolated Resources` (`- none` when empty).
- Verify the resulting report under [Closeout Checks](pr-closeout.md#closeout-checks).

## Runner Train

```
# Run | <run-id> | <objective>

Role instruction: Read <skill-dir>/docs/roles/runner.md first.
Skill dir: <absolute path of the main skill directory>
Tower Thread: <Tower thread link> (threadId: <threadId>)
Code Ref: <full 40/64-hex commit SHA or [image@]sha256:<64-hex> digest>

## Execution
- Run Authorization: <user-approved observation or execution scope; no code edits or PR>
- Artifact Storage: <durable directory path outside the isolated checkout>
- Resource Lock: <concrete exclusive resource lock key(s)>
- Run Budget: <max duration, cost or iteration ceiling>
- Abort Conditions: <stop triggers and failure thresholds>
- Run Commands: <exact authorized commands or job entry points>
- Pass Criteria: <measurable completion or health conditions>
```

- Uses [Runner Train](roles/runner.md) with zero QA ceremony and no PR. Omit `Ticket:`, `Tickets:`, `Objective:`,
  `Scan Base SHA:`, `Base and Authorization:`, `PR Base:`, `## Scope`, `## Gates`, `## Isolated Resources` and
  `## Subagent Models`.
- `Code Ref:` must be an immutable full commit SHA (40- or 64-char hex) or `[image@]sha256:<64-hex>` digest. Resolve
  any tag or branch ref to its full commit SHA at dispatch and carry that immutable value through execution, handover
  and closeout; mutable refs, tags and short SHAs fail validation.
- **Launch isolation.** For a commit SHA `Code Ref`, launch `t3_thread_launch` with an isolated worktree pinned via
  `baseRef: <Code Ref>` and `startFromOrigin: false` (never mutating the primary workspace). For a standalone
  `[image@]sha256:` artifact digest with no repository checkout, launch with `workspaceStrategy: {type: "root"}` and
  verify the digest before running.
- `- Resource Lock:` must name at least one concrete plain-text exclusive lock key (never blank, fenced-only, `none`,
  `n/a`, `-` or `—`).
- `- Run Authorization:` separates read-only status observation from mutating execution/deployment and confirms explicit
  user authorization. Verify the resulting report under [Closeout Checks](pr-closeout.md#closeout-checks).
