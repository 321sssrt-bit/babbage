# Routing Table Example

This public template shows the 13 built-in slots. Run `/babbage-setup` to configure or check the local table at
`${XDG_CONFIG_HOME:-$HOME/.config}/babbage/routing.md`. An optional `Runner` slot may be added to either the six-column
local table or a three-column repository override; when omitted, `Runner Train` inherits the effective `Code: Backend`.
For single-review fallback with two Model Families, use `Review Mode: degraded-single` on its own line
and fill the `Review Fallback` row with `—` placeholders.

Review Mode: standard-dual

| Slot | Instance ID | Model ID | Effort | Extra Options | Model Family |
|---|---|---|---|---|---|
| Pool: Code: Backend | `example-account-a` | `gpt-5-codex` | `xhigh` | `{}` | `gpt-5` |
| Pool: Code: Backend | `example-account-b` | `gpt-5-codex` | `xhigh` | `{}` | `gpt-5` |
| Code: Frontend | `antigravity` | `gemini-2.5-pro` | `high (ceiling high)` | `{}` | `gemini-2.5` |
| Code: Visual | `antigravity` | `gemini-2.5-pro` | `high (ceiling high)` | `{}` | `gemini-2.5` |
| Review Primary 1 | `codex` | `gpt-5-codex` | `=car` | `{}` | `gpt-5` |
| Review Primary 2 | `antigravity` | `gemini-2.5-pro` | `=car` | `{}` | `gemini-2.5` |
| Review Fallback | `claudeAgent` | `claude-opus-4` | `=car` | `{}` | `claude-4` |
| Sweeper | `openrouter` | `qwen3-coder` | `high` | `{}` | `qwen3` |
| Sweeper Verifier | `claudeAgent` | `claude-sonnet-4` | `high` | `{}` | `claude-4` |
| Gate Runner | `openrouter` | `deepseek-chat` | `high` | `{}` | `deepseek-v3` |
| Viewer: Baseline Screenshot | `openrouter` | `deepseek-chat` | `high` | `{}` | `deepseek-v3` |
| Viewer: Visual Review | `antigravity` | `gemini-2.5-flash` | `none` | `{}` | `gemini-2.5` |
| Deep Exploration | `codex` | `gpt-5-codex` | `high` | `{}` | `gpt-5` |
| Sharded Exploration | `openrouter` | `deepseek-chat` | `high` | `{}` | `deepseek-v3` |

The Backend slot illustrates an [Account Pool](routing.md#account-pools) with synthetic account IDs.
See the [Routing Guide](routing-guide.md#effort-notation) for relative effort, bounds and no-effort syntax.

## Repository Override Example

List only the slots to override. Name a custom Track `Code: <TrackName>` using the Track name as declared.
See [routing rules](routing.md) for lookup order.

```markdown
| Slot | Model Family / Model Short Name | Effort |
|---|---|---|
| Code: Backend | `claude-opus-4` | `max` |
| Code: Rendering | `gpt-5-codex` | `xhigh` |
| Deep Exploration | `claude-sonnet-4` | `high` |
| Runner | `gpt-5-codex` | `high` |
```
