# Routing Guide

Use this guide during `/babbage-setup` to choose models by capability, cost and Model Family.
Runtime rules live in [Routing Rules](routing.md); the table template lives in [Routing Example](routing.example.md).

## 1. Model Family Diversity and Review Mode

- Assign roles by Model Profile. Pair known weaknesses with a downstream Backstop or Gate (ADR 0001).
- Group mirrors of the same underlying model and same-generation variants from one vendor into one Model Family.
  Reviewers must differ from the Code Train's Model Family. `Sweeper Verifier` must differ from `Sweeper`.
- With at least three Model Families, use `Review Mode: standard-dual`. Configure both primary reviewers and
  `Review Fallback` so every code slot has two eligible reviewers from distinct Model Families.
- With only two Model Families, explicitly select `Review Mode: degraded-single`. Assign the two primary reviewers
  to different Model Families and fill `Review Fallback` with `—` placeholders.
- With one Model Family, stop setup. Model Family diversity is required.

## 2. Public Benchmark Signals

Consult current benchmarks when needed. Compare role-specific scores, unit cost and the user's preferred benchmarks.

- [Arena](https://arena.ai/leaderboard)
  - Coding for backend, code review, Deep Exploration and Sweeper Verifier.
  - WebDev for frontend and visual implementation, including client logic and interaction fidelity.
  - Vision for inspecting screenshots, rendered PNGs and comparisons across viewports.
  - Cost and performance for frequent roles such as Viewer, Sweeper, Gate Runner and Sharded Exploration.
- [Artificial Analysis](https://artificialanalysis.ai) for Coding and Agent benchmarks, generation speed, latency
  and cost per million tokens.

## 3. Role Profiles and Effort

Prefer a high-reasoning, strong instruction-following model for the standing `Tower` session (low-cost models can
still run safely under the script hard gates, which stay minimal so they never handicap strong models).

| Slot | Required strengths and Backstop | Benchmark | Effort baseline |
|---|---|---|---|
| `Code: Backend` | Long tool chains, server, algorithm and build contracts, concurrency. Diverse review and Gates. | Arena Coding, AA Coding/Agent | `xhigh` or `high` |
| `Code: Frontend` | Client state, data wiring, interactions and frameworks. Diverse review and Gates. | Arena WebDev and Coding | `high` within the model's stable ceiling |
| `Code: Visual` | Layout, styling, graphics and rendering fidelity. Viewer and review Backstops. | Arena WebDev | `high` within the model's stable ceiling |
| `Code: <TrackName>` | Optional per-Track model. With no explicit row, use the built-in code slot for its ownership. | By Track | Use the matching built-in baseline |
| `Review Primary 1`, `Review Primary 2`, `Review Fallback` | Catch missed races and contract breaks. The Rejection List filters excessive defense. | Arena Coding, AA Coding | `=car` with a ceiling if needed |
| `Sweeper` | Broad read-only evidence gathering and deletion-only execution. Independent verification and Gates. | Cost-efficient coding model | `high` |
| `Sweeper Verifier` | Verify static and five classes of dynamic references without inventing evidence. | Arena Coding | `high` |
| `Gate Runner` | Run long Gates in order and report exit codes and failure output. Prefer drivers that support long commands. | Fast, cost-efficient model | `high` |
| `Viewer: Baseline Screenshot` | Capture baseline PNGs to the requested viewport or capture spec. Prefer drivers that support long commands. | Cost-efficient coding model | `high` or `=car-1` |
| `Viewer: Visual Review` | Capture and compare before and after images. Visual input is required. Prefer lower cost when capability is comparable. | Arena Vision and cost | `high` or `none` |
| `Deep Exploration` | Trace cross-module behavior and difficult root causes through read-only inspection. | Arena Coding | `high` |
| `Sharded Exploration` | Parallel read-only scans, sampling and lightweight verification. | Cost-efficient coding model | `high` |
| `Runner` (optional) | Pinned-ref long-running execution, monitoring and clean resource release; inherits effective `Code: Backend` when omitted. | Arena Coding, AA Agent | `high` or `none` |

### Effort Notation

- Use a fixed level such as `high`, optionally with a ceiling such as `high (ceiling high)` for an adjustable Code
  Train.
- Use the frozen `=car` token to match the Code Train's effort or `=car-1` for one level below it.
  Relative effort can include a ceiling or floor, as in `=car (ceiling high)` or `=car-1 (floor medium)`.
  Under [Dynamic Effort](routing.md#3-table-header-and-dynamic-effort), target `high` with bounds `high` to `xhigh`
  and model support for `medium` and `xhigh` resolves to `xhigh`.
- Use `none` to send only Extra Options and leave effort unset.
- Reviewers and Viewers can use relative effort. Gate Runner, Sweeper, Sweeper Verifier, Runner and both Exploration
  slots use fixed effort or `none`. For a Tower-dispatched Visual Review during PR takeover, treat relative effort as
  `none`.

## 4. Subscription and Metered Usage

- Prefer subscription models for code, review, Sweeper Verifier and Deep Exploration. Apply effort bounds to roles with
  tight hourly or weekly limits.
- Prefer economical metered models for Viewers, Gate Runner, Sweeper evidence and Sharded Exploration.

### Account Pool Setup

When local capabilities list the role's exact model on multiple instances of a driver, ask in the local preview
whether they represent the same provider and account type with separate quotas. If so, offer an optional pool and
confirm its members and order. Preview one row per member using [Account Pools](routing.md#account-pools) and
validate each row against capabilities. Keep single-instance rows when the user skips pooling.

### Light Probe

Only on explicit user request or at cold start with unknown pool availability, read
[Account Pools](routing.md#account-pools) status and existing evidence first. Skip known working, cooling,
ineligible and pinned-out members. Never probe on routine dispatch, inventory or pre-approval Retrospectives.

- For one unresolved pool, in selection order, send at most one minimal read-only request per unknown instance,
  two requests total per invocation. Stop at first success. No retries, background polling or paid calls without
  authorization. Use the exact route, ask for only `OK`, supply no project data and permit no tools or writes.
  If a bounded request is unavailable, leave availability unverified.
- Report the instance and observation time locally. Success proves only that this request worked then.
  It gives no remaining quota estimate. A generic 429, timeout, permission or transient error leaves quota
  unknown. Report confirmed exhaustion separately under Account Pools. Probing never advances cursors, clears
  cooldowns or automatically writes state. Obtain approval before persisting probe evidence.

## 5. Remote Sessions Outside Local Routing

Outside Babbage's local routing flow ([routing rules](routing.md#2-local-execution-and-availability)), if you
separately run a session involving `antigravity` on a remote machine linked via `t3_environment_link`, confirm
that the remote session itself has `full-access` (linking alone does not imply `full-access`), or avoid
`antigravity` on that remote machine as well.
