# Thread Titles

Single source for thread titles across all launch actions. Pass an explicit, readable `title` to every
`t3_thread_launch` and `delegate_task` call. A title must not contain file paths, thread IDs or model names.
Preserve the Ticket's literal Track prefix; keep a space before `#<n>` after `[...]` prefixes (no extra space is
needed after full-width `】`).

| Launch action | `title` |
| --- | --- |
| Tower dispatches a Code Train | `<Track prefix> #<n> <Ticket title>` (single) or `<Track prefix> #<n1>+#<n2> <Joint summary>` (Co-dispatch), such as `[Backend] #70 <Ticket title>` or `【后端】#70+#71 <Joint summary>` |
| In-Train subagent: Review, Viewer or Gate Runner | `<Role> · <Track prefix> #<n>` (or `#<n1>+#<n2>` for Co-dispatch), such as `Review A R2 · [Visual] #96` or `Gate Runner · 【后端】#70` |
| Read-only Train or Explorer | `Explorer · <topic>` |
| Sweeper scan subagent, Sweeper Verifier or ticketless Sweeper execution Train | `Sweep Scan · <shard>`, `Sweep Verify · <scope>` or `Sweep · <scope>` |
| Tower dispatches a Runner Train | `Run · <run-id>` |
| Direct subagent for a PR takeover or other PR handling, such as Integration Branch closeout | `<Role> · PR #<n>` |
| Tower Handover launching the new Tower | `Tower · <repo> · Gen <n>` |

For a handover, `<n>` is the outgoing Tower's generation plus one, read from the `Generation:` line of the
handover message that started it. A Tower started without that line is Gen 1, so the first handover launches Gen 2.
