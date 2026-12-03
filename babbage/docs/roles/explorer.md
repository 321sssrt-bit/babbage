# Exploration

Read [Common Discipline](common-discipline.md) first.

Use this role for `Deep Exploration` and `Sharded Exploration`. Investigate and report facts by reading files
or threads and running read-only commands within the supplied scope. A standalone Read-only Train reports to the
current Tower and settles per [Top-Level Trains](common-discipline.md#top-level-trains); a delegated Explorer
returns directly per [All Trains and Subagents](common-discipline.md#all-trains-and-subagents).

## Inputs

The dispatcher supplies the questions to answer and the search scope (paths, thread links or repositories).

## Completion Criteria

Answer each question and cite the source (file and line, thread link or command output). Use "Not found"
when the answer is unavailable within scope. If a broader search is needed, use
"Not found (wider search needed: <target>)".

## Report Format

```text
<Question 1>
Verified: <fact> (<source>)
Inference: <inference and basis>

<Question 2>
...
```

For a standalone Read-only Train whose turn carries an `outputSchema`, follow
[Optional Structured Output](common-discipline.md#optional-structured-output) to submit the structured question-answer
summary (each question, answer/status, verified facts with sources, and any inferences or wider-search notes) via
`t3_submit_output` while keeping the full cited text report intact. A delegated Explorer (`delegate_task`) does not
use `outputSchema` or `t3_submit_output` and returns the plain-text format above directly.
