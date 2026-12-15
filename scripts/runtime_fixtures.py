"""Temporary Git repositories and Code Train inputs shared by both gates."""
from __future__ import annotations
import os
import pathlib
import subprocess

GIT_LOCAL_VARS = frozenset(subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).split())
GIT_ID = ("-c", "user.email=test@example.com", "-c", "user.name=Test")

def clean_git_env(base: dict[str, str] | None = None, *, drop: tuple[str, ...] = (), extra: dict[str, str] | None = None) -> dict[str, str]:
    env = {k: v for k, v in (os.environ if base is None else base).items() if k not in GIT_LOCAL_VARS and k not in drop}
    if extra: env.update(extra)
    return env

class TmpGit:
    def __init__(self, path: pathlib.Path, env: dict[str, str]):
        self.path, self.env = path, env
        path.mkdir(parents=True, exist_ok=True)
        self.git("init", "-q")
    def git(self, *args: str) -> str:
        return subprocess.check_output(["git", "-C", str(self.path), *GIT_ID, *args], env=self.env, text=True).strip()
    def commit(self, msg: str, files: dict[str, str | bytes] | tuple = (), rm: tuple[str, ...] = ()) -> str:
        for r in rm: self.git("rm", "-rf", "-q", r)
        for rel_p, body in (files.items() if isinstance(files, dict) else files):
            fp = self.path / rel_p; fp.parent.mkdir(parents=True, exist_ok=True)
            fp.write_bytes(body) if isinstance(body, bytes) else fp.write_text(body, encoding="utf-8")
            self.git("add", "-f", rel_p)
        self.git("commit", "-q", "-m", msg)
        return self.git("rev-parse", "HEAD")

_M_DUAL = (
    "- Review Mode: standard-dual\n- Review A: providerInstanceId=`claudeAgent`, model=`claude-opus-4`, options=`{}`\n"
    "- Review B: providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{}`\n"
    "- Gate Runner: providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{}`"
)
_T_LINK = "Tower Thread: [Tower · demo · Gen 1](https://example.test/t/1) (threadId: demo-1)\n"
def _code_brief(
    heading: str = "# 【后端】 #170 | Add brief validator", header_extra: str = "",
    scope: str = "- Allowed Files: babbage/scripts/check-brief.py\n- Required Reads: babbage/docs/ticket-template.md",
    gates: str = "- Iteration Check: ./scripts/check.sh\n- Final Gate: ./scripts/check.sh",
    models: str = _M_DUAL, tail: str = "",
) -> str:
    return (
        f"{heading}\n\nRole instruction: Read /opt/babbage/docs/roles/coder.md first.\nSkill dir: /opt/babbage\n{_T_LINK}"
        "Ticket: https://github.com/org/repo/issues/170\nBase and Authorization:\n- Worktree Base: origin/main\n"
        f"- PR Base: main\n- Direct Test Evidence: authorized on temporary non-production resources for this Ticket\n{header_extra}\n"
        f"## Scope\n{scope}\n\n## Gates\n{gates}\n\n## Isolated Resources\n- none\n\n## Subagent Models\n{models}\n{tail}"
    )


def handover_state() -> dict:
    board_item = {
        "Train": "train-1", "Wave": 1, "Runtime Mode": "auto", "Report Delivery": "Queue", "Ticket": "#10+#11", "Co-dispatch Overlap": "src/core.py", "Member Ticket State": {"#10": "coding", "#11": "coding"},
        "Allowed Files": ["src/core.py"], "PR": "https://example.com/pr/1", "Origin": "Dispatched", "Train Type": "Code Train", "Visual Workflow": "yes", "Status": "Watching", "PR Repair Batches Used": 1,
        "Resource Lock": "gpu-0:train-1", "Clean Rebase Records": [{"old_base": "a"*40, "old_head": "b"*40, "new_base": "c"*40, "new_head": "d"*40, "gate_result": "pass"}],
    }
    return {
        "Skill dir": "/opt/babbage", "Tower Runtime Mode": "full-access", "Routing Cooldowns": [], "Pool Cursors": {}, "Project Ledger": "none", "Batch State": "Continuous Advance", "Authorized Ticket Scope": "#10-#12",
        "Target Base": "main", "Merged Batch Tickets": ["#9"], "In-Flight Board": [board_item], "Active Direct Subagents": [], "Pending Work": {"launch_reservations": [{"key": "k1"}], "post_archive_obligations": [{"ticket": "#9", "visual": "pending"}]},
    }
