#!/usr/bin/env bash
set -euo pipefail

SCRIPT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
ROOT="$(git -C "$SCRIPT_ROOT" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$SCRIPT_ROOT")"

export PYTHONDONTWRITEBYTECODE=1
python3 "$ROOT/scripts/test_runtime.py"

python3 - "$ROOT" <<'PY'
from __future__ import annotations
import html
import html.parser
import json
import os
import pathlib
import re
import socket
import subprocess
import sys
import tempfile
import unicodedata
import urllib.parse

root = pathlib.Path(sys.argv[1]).resolve()
console_root = root / "babbage"
errors = []
sys.path.insert(0, str(root / "scripts"))
from runtime_fixtures import handover_state, TmpGit, clean_git_env, _code_brief, _M_DUAL, _T_LINK

def run_cmd(cmd, *, stdin: str = "", env: dict[str, str] | None = None, cwd: pathlib.Path | None = None, encoding: str | None = None) -> subprocess.CompletedProcess[str]:
    return subprocess.run(cmd, input=stdin, env=env, cwd=cwd, capture_output=True, text=True, encoding=encoding)

def chk_proc(label: str, proc: subprocess.CompletedProcess[str], exp_rc: int, tokens: tuple[str, ...] = (), forbid: tuple[str, ...] = (), *, stream: str = "both") -> bool:
    txt = proc.stdout if stream == "out" else (proc.stderr if stream == "err" else proc.stdout + "\n" + proc.stderr)
    ok = proc.returncode == exp_rc and all(t in txt for t in tokens) and not any(t in txt for t in forbid)
    if not ok:
        errors.append(f"{label}: rc={proc.returncode} (want {exp_rc}) out={proc.stdout.strip()!r} err={proc.stderr.strip()!r}")
    return ok

_s = lambda h, end=r"^## |\Z": rf"(?ms)^{h}\n.*?(?={end})"

def is_within_root(p: pathlib.Path, base: pathlib.Path = root) -> bool:
    try: p.resolve().relative_to(base); return True
    except ValueError: return False

def parse_yaml_scalar(raw: str) -> str:
    s = raw.strip(" \t")
    if not s or s.startswith("#"): return ""
    if s[0] == '"': return m.group(1).strip() if (m := re.match(r'^"((?:\\.|[^"\\])*)"[ \t]*(?:#.*)?$', s)) else ""
    if s[0] == "'": return m.group(1).strip() if (m := re.match(r"^'((?:''|[^'])*)'[ \t]*(?:#.*)?$", s)) else ""
    val = re.sub(r"[ \t]+#.*$", "", s).strip()
    return "" if val in {"~", "null", "Null", "NULL"} else val

def check_skill(skill: str, require_disable: bool) -> None:
    rel = f"{skill}/SKILL.md"; p = root / rel
    if not p.is_file(): errors.append(f"missing skill file: {rel}")
    else:
        lines = p.read_text(encoding="utf-8").splitlines()
        if not lines or lines[0].strip() != "---": errors.append(f"{rel}: missing opening frontmatter ---")
        elif "---" not in lines[1:]: errors.append(f"{rel}: missing closing frontmatter ---")
        else:
            fm = "\n".join(lines[1 : lines.index("---", 1)])
            name_val = parse_yaml_scalar(m.group(1)) if (m := re.search(r"^name:[ \t]*(.*)$", fm, re.M)) else ""
            if not name_val: errors.append(f"{rel}: frontmatter missing name")
            elif name_val != skill: errors.append(f"{rel}: frontmatter name '{name_val}' must match directory '{skill}'")
            if not ((dm := re.search(r"^description:[ \t]*(.*)$", fm, re.M)) and parse_yaml_scalar(dm.group(1))):
                errors.append(f"{rel}: frontmatter missing description")
            if require_disable and not ((dmi := re.search(r"^disable-model-invocation:(.*)$", fm, re.M)) and re.match(r"^[ \t]*true(?:[ \t]+#.*)?[ \t]*$", dmi.group(1))):
                errors.append(f"{rel}: frontmatter must set unquoted boolean disable-model-invocation: true")
    yrel = f"{skill}/agents/openai.yaml"; yp = root / yrel
    if not yp.is_file(): errors.append(f"missing {'variant' if require_disable else 'skill'} metadata: {yrel}"); return
    yt = yp.read_text(encoding="utf-8")
    if not re.search(r"(?m)^[ \t]*display_name:[ \t]*\S+", yt): errors.append(f"{yrel}: missing display_name")
    sval = parse_yaml_scalar(m.group(1)) if (m := re.search(r"(?m)^[ \t]*short_description:[ \t]*(.*)$", yt)) else ""
    if not sval: errors.append(f"{yrel}: missing short_description")
    elif not (25 <= len(sval) <= 64): errors.append(f"{yrel}: short_description length {len(sval)} must be between 25 and 64")
    has_false = bool(re.search(r"(?m)^[ \t]*allow_implicit_invocation:[ \t]*false(?:[ \t]+#.*)?$", yt))
    if require_disable and not has_false: errors.append(f"{yrel}: must set allow_implicit_invocation: false")
    elif not require_disable and has_false: errors.append(f"{yrel}: babbage must stay model-invoked (do not set allow_implicit_invocation: false)")

TABLE_PIPE = re.compile(r"(?<!\\)(?:\\\\)*\|")
def table_cells(line: str) -> list[str]:
    cells = TABLE_PIPE.split(line.strip())
    if len(cells) > 1:
        if not cells[0]: cells = cells[1:]
        if cells and not cells[-1]: cells = cells[:-1]
    return cells

def prose_lines(lines: list[str], include_tables: bool = False):
    fence, in_table, sep_idx = "", False, -1
    for i, line in enumerate(lines):
        if i == sep_idx: continue
        marker = re.match(r"^[ \t]*(`{3,}|~{3,})(.*)$", line)
        if fence:
            if marker and marker[1].startswith(fence) and not marker[2].strip(): fence = ""
            continue
        if marker and (marker[1][0] == "~" or "`" not in marker[2]): fence, in_table = marker[1], False; continue
        if in_table and TABLE_PIPE.search(line): continue
        in_table = False
        if not include_tables and line.strip() and i + 1 < len(lines):
            nxt = lines[i + 1]; sep = table_cells(nxt)
            if sep and len(table_cells(line)) == len(sep) and all(re.fullmatch(r":?-+:?", c.strip()) for c in sep) and (TABLE_PIPE.search(line) or TABLE_PIPE.search(nxt)):
                in_table, sep_idx = True, i + 1; continue
        yield i + 1, len(line)

def exec_ok(path: pathlib.Path, rel: str) -> bool:
    if not path.is_file(): errors.append(f"missing {rel}"); return False
    if not os.access(path, os.X_OK): errors.append(f"{rel} must be executable"); return False
    return True

errors.extend(f"missing {r} at repository root" for r in ("AGENTS.md", "GLOSSARY.md", "LICENSE") if not (root / r).is_file())
if not any(a.is_file() for a in root.glob("docs/adr/*.md")): errors.append("no ADR files found under docs/adr")

PROSE_LINE_CAP, SKILL_DIR_PLACEHOLDER, VIEWER_REL = 120, "<skill-dir>/", "babbage/docs/roles/viewer.md"
SKILL_NAMES = ("babbage", "babbage-cleanup", "babbage-retro", "babbage-setup", "babbage-tickets")
INSTALL_PATH_RE = re.compile(r"(?:\$\{?HOME\}?|~)/\.agents/skills\b")
DEFAULT_CAPTURE_SPECS = ("desktop 1920×1080 @1x", "mobile 402×874 @3x")
for sk in SKILL_NAMES: check_skill(sk, require_disable=(sk != "babbage"))
if not any((console_root / "docs/roles").glob("*.md")): errors.append("no role files found under babbage/docs/roles")

REMOVED_ALIAS_RE = re.compile(r"(?i)\blegacy\b|轻量快检|定位范围|已审锚点|审查模式|仅出 PR 刹车|塔台收口批复|测试基建票|塔台换代")
for doc in [*sorted((console_root / "docs/roles").glob("*.md")), *console_root.glob("docs/ticket-template.md")]:
    for ln, line in enumerate(doc.read_text(encoding="utf-8").splitlines(), 1):
        errors.extend(f"{doc.relative_to(root)}:{ln}: removed alias `{m[0]}` (use the English field name)" for m in REMOVED_ALIAS_RE.finditer(line))
ROUTING_REF_RE = re.compile(r"(?i)\b(?:babbage|routing(?:\.local|\.example)?\.md|routing\s+(?:rules|table)|local\s+(?:routing\s+)?table)\b")
for doc in sorted((console_root / "docs/roles").glob("*.md")):
    txt = doc.read_text(encoding="utf-8")
    if doc.name == "coder-exceptions.md": txt = txt.replace("(../routing.md#runtime-provider-failure)", "()")
    errors.extend(f"{doc.relative_to(root)}:{txt.count(chr(10), 0, m.start()) + 1}: references routing table `{' '.join(m[0].split())}` (use the Dispatch Brief)" for m in ROUTING_REF_RE.finditer(txt))

install_script = root / "scripts/install.sh"
if exec_ok(install_script, "scripts/install.sh"):
    with tempfile.TemporaryDirectory() as td:
        fh = pathlib.Path(td).resolve()
        hub, codex, gcli, gcfg = fh / ".agents/skills", fh / ".codex/skills", fh / ".gemini/skills", fh / ".gemini/config/skills"
        agy = fh / ".t3/userdata/providers/antigravity"
        mac_cfg, lin_agy, custom = agy / "mac-inst/config", agy / "linux-inst/config/skills", fh / "custom-skills"
        for d in (hub, codex, gcli, gcfg, mac_cfg, lin_agy, custom, fh / ".claude"): d.mkdir(parents=True, exist_ok=True)
        os.symlink(hub, fh / ".claude/skills"); os.symlink(gcfg, mac_cfg / "skills")
        secondary_dirs = (codex, gcli, gcfg, lin_agy, custom)
        ienv = {**os.environ, "HOME": str(fh), "BABBAGE_EXTRA_SKILL_DIRS": str(custom)}
        for run_label in ("sandbox", "sandbox rerun"):
            if not chk_proc(f"scripts/install.sh {run_label}", run_cmd(["/bin/bash", str(install_script)], env=ienv), 0): break
            for sk in SKILL_NAMES:
                hl = hub / sk
                if not hl.is_symlink() or os.readlink(hl) != str(root / sk) or not (hl / "SKILL.md").is_file():
                    errors.append(f"scripts/install.sh bad hub link for {sk} in {run_label}")
                for sec in secondary_dirs:
                    sl = sec / sk
                    if not sl.is_symlink() or os.readlink(sl) != str(hl) or not (sl / "SKILL.md").is_file():
                        errors.append(f"scripts/install.sh bad secondary link {sl} in {run_label}")
                    elif sk == "babbage-setup":
                        try: (sl / "root-doc-check.md").read_text(encoding="utf-8")
                        except (OSError, UnicodeError) as exc: errors.append(f"scripts/install.sh cannot read {sl / 'root-doc-check.md'}: {exc}")
        clean_home = fh / "clean-home"; clean_home.mkdir()
        clean_env = {k: v for k, v in os.environ.items() if k != "BABBAGE_EXTRA_SKILL_DIRS"}; clean_env["HOME"] = str(clean_home)
        chk_proc("scripts/install.sh fresh home", run_cmd(["/bin/bash", str(install_script)], env=clean_env), 0)

for script in ("check-baseline.py", "check-closeout.py", "pool-cooldown.py", "stitch-compare.py", "git_range.py"):
    exec_ok(console_root / "scripts" / script, f"babbage/scripts/{script}")
exec_ok(console_root / "scripts/check-pr-budget.py", "babbage/scripts/check-pr-budget.py")
outbound_script = console_root / "scripts/check-outbound.py"
if exec_ok(outbound_script, "babbage/scripts/check-outbound.py"):
    with tempfile.TemporaryDirectory() as td:
        tmp = pathlib.Path(td)
        out_env = {**os.environ, "XDG_CONFIG_HOME": str(tmp / "xdg")}
        sample = tmp / "sample.md"

        # Runs the script by path, as <skill-dir>/scripts/ does, on a file and on stdin; both must agree.
        def _outbound(label: str, text: str, fail: bool, tokens: tuple[str, ...], raws: tuple[str, ...] = ()) -> None:
            sample.write_text(text, encoding="utf-8")
            by_file, by_stdin = (
                subprocess.run([str(outbound_script), *argv], input=stdin, env=out_env, capture_output=True, text=True)
                for argv, stdin in (((str(sample),), ""), ((), text))
            )
            output = by_file.stdout + by_file.stderr + by_stdin.stderr
            if (
                (by_file.returncode, by_file.stdout) != (by_stdin.returncode, by_stdin.stdout)
                or (by_file.returncode != 0) != fail
                or any(t not in by_file.stdout for t in tokens)
                or any(r in output for r in raws)
            ):
                errors.append(f"check-outbound.py {label} failed (rc={by_file.returncode}/{by_stdin.returncode}): {output.strip()}")

        ip = lambda *octets: ".".join(map(str, octets))
        # Each sample sits inside a fence and is joined at runtime, so no realistic raw value appears literally here.
        for category, value, raw in (
            ("home-path", os.path.join("/Users", "alice", "repo"), "alice"),
            ("home-path", os.path.join("/home", "_bob", "repo"), "_bob"),
            ("temp-path", os.path.join("/tmp", "run-123", "out.png"), "run-123"),
            ("temp-path", os.path.join("/tmp", "截图.png"), "截图"),
            ("temp-path", '"' + os.path.join("/tmp", "build output", "customer-report.png") + '"', "customer-report.png"),
            ("temp-path", os.path.join("/private", "tmp", "shot-1.png"), "shot-1.png"),
            ("temp-path", os.path.join("/var", "folders", "ab", "cd1234", "T", "shot.png"), "cd1234"),
            ("temp-path", "TMPDIR=" + os.path.join("/private", "var", "folders", "zz", "xy99", "T", "out.log"), "xy99"),
            ("gate-output", "[PR-" + "BUDGET] VERDICT=" + "PASS SCORE_" + "CAP=10/10 non_lock=12 merge_base=abc1234", "abc1234"),
            ("gate-output", "> [TRIAL-PR-" + "BUDGET] VERDICT=" + "TEST_BLOAT_CHECK WARN=WARN_TEST_QUOTA SCORE_" + "CAP=5/10", "TEST_BLOAT_CHECK"),
            ("gate-output", "[PR-" + "BUDGET] VERDICT=" + "AUDIT_ELASTIC_500_1500 SCORE_" + "CAP=10/10 code_budget=620 merge_base=abc1234", "AUDIT_ELASTIC_500_1500"),
            ("gate-output", "[PR-" + "BUDGET] VERDICT=" + "AUDIT_LARGE_TOWER_REVIEW non_lock=1800 BLOCKS=AUDIT_LARGE_TOWER_REVIEW merge_base=def5678", "def5678"),
            ("gate-output", "Budget: VERDICT=" + "AUDIT_ELASTIC_500_1500 SCORE_" + "CAP=10/10", "AUDIT_ELASTIC_500_1500"),
            ("gate-output", "Budget: VERDICT=" + "AUDIT_LARGE_TOWER_REVIEW non_lock=1800 BLOCKS=AUDIT_LARGE_TOWER_REVIEW", "AUDIT_LARGE_TOWER_REVIEW"),
            ("gate-output", "SCOPE_" + "AUDIT VERDICT=" + "PASS checked=3 out_of_scope=0 excluded=0 merge_base=abc1234 head=def5678", "abc1234"),
            ("gate-output", "SCOPE_" + "AUDIT VERDICT=" + "FAIL checked=2 out_of_scope=1 excluded=1 merge_base=1111111 head=2222222", "2222222"),
            ("config-dir", "cat ~/" + ".ssh/config", ".ssh"),
            ("config-dir", "ls $HOME/" + ".t3/state", ".t3"),
            ("t3-thread", "t3-" + "thread://v2/abc/def", "thread://"),
            ("t3-thread", "mcp:" + "launch:7fd75d31", "7fd75d31"),
            ("t3-thread", "thread:delegated-" + "task:9a8b7c", "9a8b7c"),
            ("t3-thread", "delegated-" + "task:5e6f7a", "5e6f7a"),
            ("t3-thread", '"threadId": "' + "c0ffee12" + '"', "c0ffee12"),
            ("t3-thread", "`threadId`: `" + "c0ffee34" + "`", "c0ffee34"),
            ("t3-thread", '"threadId":\n  "' + "c0ffee56" + '", "host": "' + ip(10, 0, 0, 7) + '"', "c0ffee56"),
            ("private-ip", ip(10, 1, 2, 3), ip(10, 1, 2, 3)),
            ("private-ip", ip(172, 20, 0, 5), ip(172, 20, 0, 5)),
            ("private-ip", ip(192, 168, 1, 10), ip(192, 168, 1, 10)),
            ("private-ip", ip(100, 64, 0, 7), ip(100, 64, 0, 7)),
            ("local-host", "ssh NAS" + ".LOCAL", "NAS"),
            ("token", "gh" + "p_" + "A1b2C3d4" * 4 + "Zz9Y", "A1b2C3d4"),
            ("token", "gh" + "o_" + "E5f6", "E5f6"),
            ("token", "gh" + "s_" + "J9k0L1m2" * 4 + "Vv7U", "J9k0L1m2"),
            ("token", "github" + "_pat_" + "11ABCDEFG" * 9, "11ABCDEFG"),
            ("token", "sk" + "-proj" + "x7Q" * 8, "x7Qx7Q"),
            ("token", "AK" + "IA" + "QRSTUVWXYZ234567", "QRSTUVWXYZ"),
            ("token", "xo" + "xb-" + "1234-5678-abcd", "5678-abcd"),
            ("token", "-----BEGIN " + "RSA PRIVATE KEY-----", "PRIVATE"),
        ):
            _outbound(f"{category} sample", f"```text\n{value}\n```\n", True, (f"{category}:2:",), (raw,))
        multi = f"{os.path.join('/Users', 'alice')}/repo\nkey {'sk' + '-' + 'z9' * 12} on {ip(10, 0, 0, 8)} or {ip(10, 0, 0, 9)}\n"
        _outbound("multi-hit", multi, True, ("home-path:1:", "token:2:", "private-ip:2:", "FAIL: 4 hit(s)"), ("alice", "z9z9", "0.8", "0.9"))

        table = tmp / "xdg/babbage/routing.md"
        table.parent.mkdir(parents=True)
        table.write_text(
            "| Slot | Instance ID | Model ID | Effort | Extra Options | Model Family |\n|---|---|---|---|---|---|\n"
            "| Pool: Code: Backend | `acme-relay` | `acme-gw/pool-a/model-x-2` | `xhigh` | `{}` | `model-x` |\n"
            "| Pool: Code: Backend | `acme-other` | `acme-gw/pool-a/model-x-2` | `xhigh` | `{}` | `model-x` |\n"
            "| Hygiene | `hyg-relay` | `hyg-gw/pool-h/model-h-1` | `high` | `{}` | `model-h` |\n"
            "| Review Primary 1 | `codex` | `gpt-5-codex` | `high` | `{}` | `gpt-5` |\n"
            "| Gate Runner | `qa` | `/model-y` | `high` | `{}` | `model-y` |\n| Review Fallback | — | — | — | — | — |\n",
            encoding="utf-8",
        )
        _outbound("routing instance", "Route via acme-relay.\nAlternate acme-other.\nAsk qa.\nLegacy hyg-relay.\n", True, ("routing-instance:1:", "routing-instance:2:", "routing-instance:3:", "routing-instance:4:"), ("acme-relay", "acme-other", "qa", "hyg-relay"),)
        _outbound("routing channel", "Model acme-gw/pool-a/model-x-2\nOld hyg-gw/pool-h/model-h-1\n", True, ("routing-channel:1:", "routing-channel:2:"), ("acme-gw", "pool-a", "hyg-gw", "pool-h"),)
        _outbound("compliant", (
            "See babbage/scripts/check-outbound.py and https://github.com/321sssrt-bit/babbage/issues/87.\n"
            "Read $HOME/.config/babbage/routing.md and run 123e4567-e89b-12d3-a456-426614174000.\n"
            "Serve on 127.0.0.1, ::1 or localhost and mail noreply@example.com. Model model-x-2 via codex — done.\n"
            "Bare dirs /tmp, /tmp/, /private/tmp, /private/tmp/, /var/folders, /var/folders/, /private/var/folders/, under /tmp/.\n"
            "Placeholders /tmp/<segment>, /private/tmp/<segment>, /var/folders/<segment>/ stay allowed.\n"
            "Relative docs/tmp/example, 文档/tmp/example, ./tmp/example, ../tmp/example, a/private/tmp/example, a/var/folders/ab/cd, https://example.com/tmp/x.\n"
            "Run babbage/scripts/check-pr-budget.py; discuss VERDICT=PASS, AUDIT_ELASTIC_500_1500 or SCORE_CAP=8/10 separately.\n"
            "[PR-BUDGET] and [TRIAL-PR-BUDGET] prose with VERDICT=... and SCORE_CAP=<n>/10, or [PR-BUDGET] VERDICT=PASS alone.\n"
            "Run babbage/scripts/check-scope.py; prose mentioning SCOPE_AUDIT or SCOPE_AUDIT VERDICT=PASS alone stays allowed.\n"
            "Closes #87\nRefs #87\n"
        ), False, ("PASS",))
        table.unlink()
        table.mkdir()
        _outbound("unreadable routing table", "Clean.\n", True, (), (str(tmp),))
        table.rmdir()
        table.write_text(
            "| Slot | Instance ID | Model ID | Effort | Extra Options | Model Family |\n|---|---|---|---|---|---|\n"
            "| Hygiene | `acme-relay` | `acme-gw/pool-a/model-x-2` | `high` | `{}` | `model-x` |\n"
            "| Gate Runner | `qa` | `/model-y` | `high` | `{}` | `model-y` |\n",
            encoding="utf-8",
        )

        # Standalone Git repo self-tests for check-outbound.py --diff.
        test_user, test_home = "localdev_99", os.path.join("/Users", "localdev_99")
        diff_env = clean_git_env(out_env, extra={"HOME": test_home, "USER": test_user, "LOGNAME": test_user})
        host_raw = socket.gethostname().strip().rstrip(".")
        real_local = f"{(host_raw[:-6] if host_raw.lower().endswith('.local') else host_raw.split('.', 1)[0]) or 'localhost'}.local"
        tok_gh, tok_sk = "gh" + "p_" + "A1b2C3d4" * 4 + "Zz9Y", "sk" + "-proj" + "y8R" * 8
        dg = TmpGit(tmp / "diff-repo", diff_env)
        drepo, _dgit, _dcommit = dg.path, dg.git, dg.commit
        def _expect_diff(label: str, argv: tuple[str, ...], exp_rc: int, tokens: tuple[str, ...] = (), raws: tuple[str, ...] = ()) -> None:
            r = run_cmd([str(outbound_script), *argv], env=diff_env)
            if r.returncode != exp_rc or any(t not in r.stdout for t in tokens) or any(w in (r.stdout + r.stderr) for w in raws):
                errors.append(f"check-outbound.py --diff {label} failed (rc={r.returncode}): {(r.stdout + r.stderr).strip()}")

        dbase = _dcommit("base", {"legacy.txt": f"old={tok_gh}\nip={ip(10, 9, 9, 9)}\nkeep=1\n", "cfg.json": '"threadId":\n  "old"\n'})
        _dgit("checkout", "-q", "-b", "clean-br", dbase)
        _dcommit("clean", {
            "src/ok.py": (f"h = ({os.path.join('/Users', 'alice', 'repo')!r}, {os.path.join('/home', 'bob', 'repo')!r})\n"
                          f"t = {os.path.join('/tmp', 'run-123', 'out.png')!r}\n"
                          "c = ('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '100.64.0.0/10', '192.168.1.0/24')\n"
                          "p = ('example-printer.local', 'qa acme-relay'); threadId = msg.threadId  # threadId: string\n"),
            "legacy.txt": "keep=1\n", "bin/a.bin": b"\x00\x01" + tok_gh.encode() + b"\x00",
            "schema.json": '{"sortByThreadId": "numeric2"}\n"sortByThreadId":\n  "numeric2"\n',
        })
        _expect_diff("clean-pass", ("--repo", str(drepo), "--diff", dbase), 0, ("PASS (0 exempted)",))

        _dgit("checkout", "-q", "-b", "hits-br", dbase)
        _dcommit("hits", {
            "src/hits.py": "\n".join((
                f"h1 = {os.path.join(test_home, 'proj')!r}", f"h2 = {os.path.join('/home', test_user, 'proj')!r}",
                f"t1 = {os.path.join('/private', 'tmp', 'shot-1.png')!r}", f"t2 = {os.path.join('/var', 'folders', 'ab', 'cd1234', 'T', 'shot.png')!r}",
                "cfg = '~/" + ".ssh/config'", "tid = '" + "mcp:" + "launch:7fd75d31'",
                f"net = '{ip(10, 1, 2, 3)}'", f"host = '{real_local}'", f"++{tok_gh}", "ch = 'acme-gw/pool-a/model-x-2'", '{"threadId": "' + "c0ffee12" + '"}',
            )) + "\n",
            "cfg.json": '"threadId":\n  "' + "c0ffee56" + '"\n',
            os.path.join("Users", test_user, "note.txt"): "ok\n", f"docs/{tok_gh}.txt": "ok\n",
        })
        _expect_diff("all-hits", ("--repo", str(drepo), "--diff", dbase, "HEAD"), 1, ("home-path:src/hits.py:1:", "home-path:src/hits.py:2:", "temp-path:src/hits.py:3:", "temp-path:src/hits.py:4:", "config-dir:src/hits.py:5:", "t3-thread:src/hits.py:6:", "private-ip:src/hits.py:7:", "local-host:src/hits.py:8:", "token:src/hits.py:9:", "routing-channel:src/hits.py:10:", "t3-thread:src/hits.py:11:", "t3-thread:cfg.json:2:", "home-path:[masked]/note.txt:0:", "token:docs/[masked].txt:0:", "FAIL: 14 hit(s), 0 exempted"), (test_user, "shot-1.png", "cd1234", ".ssh", "7fd75d31", "c0ffee12", "c0ffee56", ip(10, 1, 2, 3), real_local, "A1b2C3d4", "acme-gw"),)

        _dgit("checkout", "-q", "-b", "exempt-ok", dbase)
        _dcommit("ex-ok", {"src/ex.py": f"a = '{ip(10, 1, 2, 3)}' # outbound-ok: private-ip\nb = '{real_local}' // outbound-ok: local-host\n"})
        _expect_diff("exempt-pass", ("--repo", str(drepo), "--diff", dbase, "HEAD"), 0, ("PASS (2 exempted)",))
        _dgit("checkout", "-q", "-b", "exempt-bad", dbase)
        _dcommit("ex-bad", {"src/bad.py": "\n".join((
            f"k = '{tok_gh}' # outbound-ok: token", f"h = '{test_home}/repo' # outbound-ok: home-path",
            "t = '" + "mcp:" + "launch:9a8b7c' # outbound-ok: t3-thread", "c = '~/" + ".aws/credentials' # outbound-ok: config-dir",
            f"p = '{ip(10, 1, 2, 4)}' # outbound-ok: local-host",
        )) + "\n"})
        _expect_diff("exempt-ignored", ("--repo", str(drepo), "--diff", dbase, "HEAD"), 1, ("token:src/bad.py:1:", "home-path:src/bad.py:2:", "t3-thread:src/bad.py:3:", "config-dir:src/bad.py:4:", "private-ip:src/bad.py:5:", "FAIL: 5 hit(s), 0 exempted"), ("A1b2C3d4", test_user, "9a8b7c", ".aws", ip(10, 1, 2, 4)),)

        _dgit("checkout", "-q", "-b", "hist-br", dbase)
        _dcommit("add-secret", {"temp_secret.py": f"SECRET = '{tok_sk}'\n"}); _dcommit("del-secret", {}, rm=("temp_secret.py",))
        _expect_diff("history-caught", ("--repo", str(drepo), "--diff", dbase), 1, ("token:temp_secret.py:1:", "FAIL: 1 hit(s), 0 exempted"), ("y8Ry8R",))

        for label, argv in (("diff-no-ref", ("--diff",)), ("diff-3-refs", ("--diff", dbase, "HEAD", "x")),
                            ("diff-with-file", (str(sample), "--diff", dbase)), ("repo-only", ("--repo", str(drepo))), ("bad-flag", ("--nope",))):
            _expect_diff(label, argv, 64)
        _expect_diff("invalid-ref", ("--repo", str(drepo), "--diff", "no-such-ref", "HEAD"), 65, raws=("no-such-ref",))
        _expect_diff("missing-repo", ("--repo", str(tmp / "missing-repo"), "--diff", dbase, "HEAD"), 65, raws=(str(tmp),))
        _dgit("checkout", "-q", "--orphan", "orphan-br"); _dgit("rm", "-rf", "-q", "."); _dcommit("orphan", {"o.txt": "x\n"})
        _expect_diff("no-merge-base", ("--repo", str(drepo), "--diff", dbase, "orphan-br"), 65)
        _dgit("checkout", "-q", "-b", "cc-a", dbase); cca = _dcommit("cca", {"a.txt": "a\n"})
        _dgit("checkout", "-q", "-b", "cc-b", dbase); ccb = _dcommit("ccb", {"b.txt": "b\n"})
        _dgit("checkout", "-q", "cc-a"); _dgit("merge", "--no-ff", "-q", "-m", "mb", ccb)
        _dgit("checkout", "-q", "cc-b"); _dgit("merge", "--no-ff", "-q", "-m", "ma", cca)
        _expect_diff("multi-merge-base", ("--repo", str(drepo), "--diff", "cc-a", "cc-b"), 65)

brief_script = console_root / "scripts/check-brief.py"
if exec_ok(brief_script, "babbage/scripts/check-brief.py"):
    with tempfile.TemporaryDirectory() as td:
        b_sample, b_env = pathlib.Path(td) / "brief.md", clean_git_env()
        brg = TmpGit(pathlib.Path(td) / "brief-repo", b_env)
        brepo = brg.path
        brg.commit("seed", {p: "ok\n" for p in ("babbage/scripts/check-brief.py", "src/a.py", "src/b.py", "src/card.tsx", "src/core.py", "src/a.tsx", "a.py", "a.tsx", "src/ui/button.tsx", "src/a, b.ts", "tests/ui.test.ts")})
        brg.git("update-ref", "refs/remotes/origin/main", "HEAD")

        def _brief(label: str, text: str, exp_rc: int, tokens: tuple[str, ...] = (), forbid: tuple[str, ...] = (), flags: tuple[str, ...] = (), env: dict[str, str] | None = None) -> None:
            raw_in = text.encode("utf-8")
            b_sample.write_bytes(raw_in)
            run_env = b_env if env is None else env
            by_file, by_stdin = (subprocess.run([str(brief_script), *flags, *a], input=s, env=run_env, capture_output=True) for a, s in (((str(b_sample),), b""), ((), raw_in)))
            f_out, f_err = by_file.stdout.decode("utf-8"), by_file.stderr.decode("utf-8")
            s_out, s_err = by_stdin.stdout.decode("utf-8"), by_stdin.stderr.decode("utf-8")
            out = f_out + f_err + s_err
            if (by_file.returncode, f_out, f_err) != (by_stdin.returncode, s_out, s_err) or by_file.returncode != exp_rc or any(t not in f_out for t in tokens) or any(f in out for f in forbid):
                errors.append(f"check-brief.py {label} failed (rc={by_file.returncode}/{by_stdin.returncode}): {out.strip()}")
        _REPO_FL = ("--repo", str(brepo))

        _M_VIEW = (
            "\n- Viewer: Baseline Screenshot: providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{}`"
            "\n- Viewer: Visual Review: providerInstanceId=`claudeAgent`, model=`claude-opus-4`, options=`{}`"
        )
        _M_DEGRADED = _M_DUAL.replace("standard-dual", "degraded-single").replace(
            "- Review B: providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{}`\n", ""
        )
        def _ro_brief(questions: str = "- How does routing resolve?\n  ```ts\n  ## Fake\n  - Allowed Files: <T>\n  export type Box<T> = { v: T };\n  ```") -> str:
            return (
                f"# Read-only | Inspect routing\n\nRole instruction: Read /opt/babbage/docs/roles/explorer.md first.\nSkill dir: /opt/babbage\n{_T_LINK}"
                f"Objective: Inspect routing resolution across skill docs.\n\n## Scope\n- Search Scope: babbage/docs/routing.md\n\n## Questions\n{questions}\n"
            )
        def _sweep_brief(allowed_body: str) -> str:
            return (
                f"# Sweep | Remove unused helpers\n\nRole instruction: Read /opt/babbage/docs/roles/sweeper-execute.md first.\nSkill dir: /opt/babbage\n{_T_LINK}"
                "Scan Base SHA: 0123456789abcdef\nBase and Authorization:\n- Worktree Base: origin/main\n- PR Base: main\n"
                "- Direct Test Evidence: authorized on temporary non-production resources for this Sweep\n\n"
                f"## Scope\n- Allowed Files:\n{allowed_body}\n- Exclusions: none\n\n## Gates\n- Final Gate: ./scripts/check.sh\n\n## Isolated Resources\n- none\n"
            )
        def _runner_brief(heading: str = "# Run | eval-2026-12 | Run nightly benchmark", code_ref: str = "0123456789abcdef" * 2 + "01234567", lock: str = "gpu:0", extra_exec: str = "", header_extra: str = "", tail: str = "") -> str:
            return (
                f"{heading}\n\nRole instruction: Read /opt/babbage/docs/roles/runner.md first.\nSkill dir: /opt/babbage\n{_T_LINK}"
                f"Code Ref: {code_ref}\n{header_extra}\n## Execution\n- Run Authorization: user-approved benchmark; no code edits or PR\n"
                f"- Artifact Storage: /srv/artifacts/eval-2026-12\n- Resource Lock: {lock}\n- Run Budget: 45m wall-clock\n"
                f"- Abort Conditions: OOM or non-zero exit\n- Run Commands: python3 bench.py --seed 7\n- Pass Criteria: p95 <= 120ms and exit 0\n{extra_exec}{tail}"
            )

        # Compliant samples
        _brief("code-backend", _code_brief(), 0, ("PASS (code,",), ("WARN:",), flags=_REPO_FL)
        _brief("code-exclusions", _code_brief(scope="- Allowed Files: src/a.py\n- Exclusions: src/b.py\n- Required Reads: none"), 0, ("PASS (code,",), ("WARN:",), flags=_REPO_FL)
        _brief("code-visual-capture", _code_brief(heading="# [Visual] #170 | Update card", scope="- Allowed Files: src/card.tsx\n- Required Reads: none\n- Capture Evidence: /dashboard desktop 1920x1080 @1x", models=_M_DUAL + _M_VIEW), 0, ("PASS (code,",), ("WARN:",), flags=_REPO_FL)
        custom_visual = "# [Showcase] #170 | Update card"
        _brief("custom-visual", _code_brief(heading=custom_visual, models=_M_DUAL + _M_VIEW + ", runtimeMode=`full-access`"), 0, ("PASS (code,",), flags=("--visual", *_REPO_FL))
        _brief("custom-visual-missing-viewers", _code_brief(heading=custom_visual), 1,
               ("Viewer: Baseline Screenshot", "Viewer: Visual Review", "FAIL:"), flags=("--visual", *_REPO_FL))
        _brief("code-degraded-single", _code_brief(models=_M_DEGRADED), 0, ("PASS (code,",), ("WARN:",), flags=_REPO_FL)
        _brief("runner-sha", _runner_brief(), 0, ("PASS (runner,",), ("WARN:",))
        _brief("runner-sha256-git", _runner_brief(code_ref="0123456789abcdef" * 4), 0, ("PASS (runner,",), ("WARN:",))
        _brief("runner-digest", _runner_brief(code_ref="ghcr.io/org/eval@sha256:" + ("a1b2c3d4" * 8)), 0, ("PASS (runner,",), ("WARN:",))
        _brief("ro-free-list-no-collision", _ro_brief("- Budget: how does check-pr-budget.py count deletions?\n- Commands: which script runs CI?\n- Lock: how are ports reserved?\n- Storage: where are screenshots written?\n- Target: which branch is base?\n- Criteria: what blocks release?"), 0, ("PASS (read-only,",), ("WARN:",),)
        long_runner = _runner_brief(extra_exec="  " + ("detail " * 550) + "\n")
        _brief("runner-over-3500", long_runner, 0, (f"WARN: runner brief length is {len(long_runner)} chars", f"PASS (runner, {len(long_runner)} chars)"))
        long_ro = _ro_brief("- Check long snippet\n  ```txt\n  " + ("中文说明" * 1000) + "\n  ```")
        _brief("ro-fenced-over-3500", long_ro, 0, (f"PASS (read-only, {len(long_ro)} chars)",), ("WARN:",))
        long_sweep = _sweep_brief(
            "  - dead-code | src/old.ts | lines 1-12\n    ```ts\n    ## Fake Section\n    - Required Reads: <T>\n"
            f"    export const note = '{'中文注释' * 800}';\n    ```\n    verifier: gpt-5-codex, refs: 0\n"
            "  - stale-doc | docs/old.md | lines 3-6\n    - Indented sub-line: kept\n    verifier: gpt-5-codex, refs: 0"
        )
        _brief("sweeper-over-3500", long_sweep, 0, (f"WARN: sweeper brief length is {len(long_sweep)} chars", f"PASS (sweeper, {len(long_sweep)} chars)"))
        long_code = _code_brief(scope="- Allowed Files: src/a.py\n- Required Reads: " + ("模块/" * 1000) + "a.py")
        _brief("code-over-3500-unicode", long_code, 0, (f"WARN: code brief length is {len(long_code)} chars", f"PASS (code, {len(long_code)} chars)"), flags=_REPO_FL)
        cjk_under = _code_brief(scope="- Allowed Files: src/a.py\n- Required Reads: " + ("中文" * 700) + ".py")
        assert len(cjk_under) <= 3500 and len(cjk_under.encode("utf-8")) > 3500
        _brief("code-cjk-bytes-over-chars-under", cjk_under, 0, (f"PASS (code, {len(cjk_under)} chars)",), ("WARN:",), flags=_REPO_FL)
        crlf_base = _code_brief().replace("\n", "\r\n")
        crlf_over = crlf_base.replace("ticket-template.md", "a" * (3501 - len(crlf_base) + len("ticket-template.md")))
        assert len(crlf_over) == 3501 and len(crlf_over.replace("\r\n", "\n")) <= 3500
        _brief("code-crlf-3501", crlf_over, 0, ("WARN: code brief length is 3501 chars", "PASS (code, 3501 chars)"), flags=_REPO_FL)

        # Non-compliant samples
        for lbl, body, toks in (
            ("extra-section", _code_brief(tail="\n## Notes\n- Keep small\n"), ("unexpected section '## Notes'", "FAIL:")),
            ("extra-item", _code_brief(scope="- Allowed Files: a.py\n- Required Reads: none\n- Extra Hint: foo"), ("unexpected item '- Extra Hint:'", "FAIL:")),
            ("header-prose", _code_brief(header_extra="\nDo not touch unrelated code.\n"), ("unexpected prose in header", "FAIL:")),
            ("section-prose", _code_brief(scope="- Allowed Files: a.py\nUnowned prose line.\n- Required Reads: none"), ("unowned prose in '## Scope'", "FAIL:")),
            ("missing-section", _code_brief().replace("\n## Gates\n- Iteration Check: ./scripts/check.sh\n- Final Gate: ./scripts/check.sh\n", "\n"), ("missing: required section '## Gates'", "FAIL:")),
            ("missing-item", _code_brief(gates="- Iteration Check: ./scripts/check.sh"), ("missing: required item '- Final Gate:'", "FAIL:")),
            ("cross-variant-code", _code_brief(scope="- Allowed Files: a.py\n- Search Scope: src/\n- Required Reads: none"), ("cross-variant item '- Search Scope:'", "FAIL:")),
            ("cross-variant-ro", _ro_brief() + "\n## Gates\n- Final Gate: ./scripts/check.sh\n", ("cross-variant section '## Gates'", "FAIL:")),
            ("cross-variant-ro-list", _ro_brief("- Allowed Files: src/"), ("cross-variant item '- Allowed Files:' forbidden in '## Questions'", "FAIL:")),
            ("cross-variant-sweeper", _sweep_brief("  - dead-code | a.py | L1\n    verifier: gpt-5-codex, refs: 0").replace("- Final Gate:", "- Iteration Check: x\n- Final Gate:"), ("cross-variant item '- Iteration Check:'", "FAIL:")),
            ("degraded-with-review-b", _code_brief(models=_M_DUAL.replace("standard-dual", "degraded-single")), ("'- Review B:' is forbidden", "FAIL:")),
            ("route-placeholder", _code_brief(models=_M_DUAL.replace("providerInstanceId=`claudeAgent`, model=`claude-opus-4`, options=`{}`", "TBD")), ("invalid route for '- Review A:'", "FAIL:")),
            ("route-placeholder-field", _code_brief(models=_M_DUAL.replace("model=`claude-opus-4`", "model=`tbd`")), ("placeholder in route for '- Review A:'", "FAIL:")),
            ("identical-review-routes", _code_brief(models=_M_DUAL.replace(
                'providerInstanceId=`claudeAgent`, model=`claude-opus-4`, options=`{}`',
                'providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{"reasoningEffort":"high"}`',
            )), ("same providerInstanceId and model", "FAIL:")),
            ("invalid-route-options", _code_brief(models=_M_DUAL.removesuffix("`{}`") + "`{invalid}`"), ("invalid JSON object in options for '- Gate Runner:'", "FAIL:")),
            ("single-ticket-mismatch", _code_brief(heading="# [Backend] #171 | Wrong Ticket number"), ("heading Ticket #171 must match 'Ticket:' Issue #170", "FAIL:")),
            ("single-ticket-not-url", _code_brief().replace("Ticket: https://github.com/org/repo/issues/170", "Ticket: undecided"), ("invalid Issue URL 'undecided' in 'Ticket:'", "FAIL:")),
            ("hygiene-rejected", _code_brief(models=_M_DUAL + "\n- Hygiene: providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{}`"), ("unexpected item '- Hygiene:'", "FAIL:")),
            ("continued-review-mode", _code_brief(models=_M_DEGRADED.replace("degraded-single", "\n  standard-dual")), ("missing: required item '- Review B:'", "FAIL:")),
            ("split-placeholder-mode", _code_brief(models=_M_DUAL.replace("standard-dual", "<standard-dual\n  or degraded-single>")), ("invalid 'Review Mode:' value", "FAIL:")),
            ("visual-missing-viewer", _code_brief(scope="- Allowed Files: a.tsx\n- Required Reads: none\n- Capture Evidence: /home desktop"), ("Viewer: Baseline Screenshot", "Viewer: Visual Review", "FAIL:")),
            ("xor-both-scope", _code_brief(scope="- Allowed Files: a.py\n- Investigation Scope: src/\n- Required Reads: none"), ("mutually exclusive items", "FAIL:")),
            ("placeholder", _code_brief().replace("/opt/babbage/docs/roles/coder.md", "<skill-dir>/docs/roles/coder.md"), ("unexpanded placeholder '<skill-dir>'", "FAIL:")),
            ("embedded-placeholder", _code_brief(scope="- Allowed Files: src/worker<Ticket number>.py\n- Required Reads: none"), ("unexpanded placeholder '<Ticket number>'", "FAIL:")),
            ("duplicate-item", _code_brief(gates="- Iteration Check: ./scripts/check.sh\n- Final Gate: ./scripts/check.sh\n- Final Gate: ./scripts/check.sh"), ("duplicate item '- Final Gate:'", "FAIL:")),
            ("duplicate-section-extra", _code_brief(tail="\n## Gates\n- Extra Hint: x\n"), ("duplicate section '## Gates'", "unexpected item '- Extra Hint:'", "FAIL: 2 violation(s)")),
            ("duplicate-section-xor", _code_brief(tail="\n## Scope\n- Allowed Files: a.py\n- Investigation Scope: src/\n- Required Reads: none\n"), ("duplicate section '## Scope'", "mutually exclusive items", "FAIL: 2 violation(s)")),
            ("multi-violations", _code_brief(header_extra="\nExtra prose.\n", scope="- Allowed Files: <files>\n- Required Reads: none", tail="\n## Bonus\n- x\n"), ("unexpected prose in header", "unexpanded placeholder '<files>'", "unexpected section '## Bonus'", "FAIL: 3 violation(s)")),
            ("runner-heading-mismatch", _runner_brief(heading="# [Backend] #196 | Wrong heading"), ("cross-variant heading (code) conflicts with runner brief", "FAIL:")),
            ("runner-bad-heading", _runner_brief(heading="# Run | missing-objective"), ("invalid heading format for runner brief", "FAIL:")),
            ("runner-missing-code-ref", _runner_brief().replace("Code Ref: 0123456789abcdef0123456789abcdef01234567\n", ""), ("missing: required header key 'Code Ref:'", "FAIL:")),
            ("runner-missing-item", _runner_brief().replace("- Pass Criteria: p95 <= 120ms and exit 0\n", ""), ("missing: required item '- Pass Criteria:'", "FAIL:")),
            ("runner-mutable-ref-main", _runner_brief(code_ref="main"), ("mutable or invalid 'Code Ref:' value 'main'", "FAIL:")),
            ("runner-mutable-ref-origin", _runner_brief(code_ref="origin/main"), ("mutable or invalid 'Code Ref:' value 'origin/main'", "FAIL:")),
            ("runner-mutable-ref-head", _runner_brief(code_ref="HEAD~1"), ("mutable or invalid 'Code Ref:' value 'HEAD~1'", "FAIL:")),
            ("runner-mutable-ref-tag", _runner_brief(code_ref="refs/tags/v2.1.0"), ("mutable or invalid 'Code Ref:' value 'refs/tags/v2.1.0'", "FAIL:")),
            ("runner-short-sha", _runner_brief(code_ref="01234567"), ("mutable or invalid 'Code Ref:' value '01234567'", "FAIL:")),
            ("runner-empty-lock-blank", _runner_brief(lock=""), ("empty value for '- Resource Lock:'", "FAIL:")),
            ("runner-empty-lock-fence", _runner_brief(lock="\n  ```\n  ```"), ("'- Resource Lock:' must name a concrete exclusive lock", "FAIL:")),
            ("runner-empty-lock-none", _runner_brief(lock="none"), ("'- Resource Lock:' must name a concrete exclusive lock", "FAIL:")),
            ("runner-empty-lock-dash", _runner_brief(lock="—"), ("'- Resource Lock:' must name a concrete exclusive lock", "FAIL:")),
            ("runner-forbid-subagent-models", _runner_brief(tail=f"\n## Subagent Models\n{_M_DUAL}\n"), ("cross-variant section '## Subagent Models'", "FAIL:")),
            ("runner-forbid-pr-base-header", _runner_brief(header_extra="Base and Authorization:\n- PR Base: main\n"), ("cross-variant header key 'Base and Authorization:'", "cross-variant item under 'Base and Authorization:' forbidden in runner brief", "FAIL:")),
            ("runner-forbid-pr-base-item", _runner_brief(extra_exec="- PR Base: main\n"), ("cross-variant item '- PR Base:' in '## Execution' for runner brief", "FAIL:")),
            ("runner-forbid-gates", _runner_brief(tail="\n## Gates\n- Final Gate: ./scripts/check.sh\n"), ("cross-variant section '## Gates'", "FAIL:")),
            ("cross-variant-ro-runner-label", _ro_brief("- Resource Lock: gpu:0"), ("cross-variant item '- Resource Lock:' forbidden in '## Questions'", "FAIL:")),
            ("code-with-runner-section", _code_brief(tail="\n## Execution\n- Resource Lock: gpu:0\n"), ("cross-variant section '## Execution'", "FAIL:")),
            ("removed-tickets-key", _code_brief().replace("Ticket: https://github.com/org/repo/issues/170", "Tickets: https://github.com/org/repo/issues/170, https://github.com/org/repo/issues/171", 1), ("unexpected header key 'Tickets:'", "missing: required header key 'Ticket:'", "FAIL:")),
            ("removed-joint-delivery", _code_brief(header_extra="- Joint Delivery: #170, #171 (authorized batch policy)\n"), ("unexpected item '- Joint Delivery:'", "FAIL:")),
            ("removed-joint-heading", _code_brief(heading="# 【后端】#170+#171 | Joint update"), ("invalid heading format for code brief", "FAIL:")),
            ("scope-root-dot", _code_brief(scope="- Allowed Files: .\n- Required Reads: none"), ("repository root '.' is forbidden", "FAIL:")),
            ("scope-root-dotslash", _code_brief(scope="- Allowed Files: ./\n- Required Reads: none"), ("repository root './' is forbidden", "FAIL:")),
            ("scope-wildcard", _code_brief(scope="- Allowed Files: src/*.py\n- Required Reads: none"), ("wildcard/glob path 'src/*.py' is forbidden", "FAIL:")),
            ("scope-abs", _code_brief(scope="- Allowed Files: /etc/passwd\n- Required Reads: none"), ("absolute path '/etc/passwd' is forbidden", "FAIL:")),
            ("scope-traversal", _code_brief(scope="- Allowed Files: ../outside.py\n- Required Reads: none"), ("invalid path traversal or segment", "FAIL:")),
            ("scope-none", _code_brief(scope="- Allowed Files: none\n- Required Reads: none"), ("must name concrete relative paths", "FAIL:")),
            ("scope-new-in-inv", _code_brief(scope="- Investigation Scope: new: src/foo\n- Required Reads: none"), ("'new:' prefix is only allowed in '- Allowed Files:'", "FAIL:")),
            ("scope-excl-wildcard", _code_brief(scope="- Allowed Files: src/a.py\n- Exclusions: src/*\n- Required Reads: none"), ("wildcard/glob path 'src/*' is forbidden", "FAIL:")),
            ("scope-empty-delims", _code_brief(scope="- Allowed Files: ,;\n- Required Reads: none"), ("invalid delimiter ';'", "FAIL:")),
            ("scope-empty-commas", _code_brief(scope="- Allowed Files: ,\n- Required Reads: none"), ("empty path entry", "FAIL:")),
            ("scope-excl-inline-prose", _code_brief(scope="- Allowed Files: src/a.py\n- Exclusions: src/b.py (occupied by Train B)\n- Required Reads: none"), ("unexpected whitespace or inline note", "FAIL:")),
            ("scope-excl-bullet-prose", _code_brief(scope="- Allowed Files: src/a.py\n- Exclusions:\n  - src/b.py (occupied by Train B)\n- Required Reads: none"), ("unexpected whitespace or inline note", "FAIL:")),
            ("scope-excl-fenced-only", _code_brief(scope="- Allowed Files: src/a.py\n- Exclusions:\n  ```\n  src/b.py\n  ```\n- Required Reads: none"), ("fenced code blocks are forbidden in '- Exclusions:'", "FAIL:")),
            ("scope-excl-mixed-fence", _code_brief(scope="- Allowed Files: src/a.py\n- Exclusions:\n  - src/b.py\n  ```\n  src/core.py\n  ```\n- Required Reads: none"), ("fenced code blocks are forbidden in '- Exclusions:'", "FAIL:")),
            ("scope-allowed-mixed-fence", _code_brief(scope="- Allowed Files:\n  - src/a.py\n  ```\n  src/b.py\n  ```\n- Required Reads: none"), ("fenced code blocks are forbidden in '- Allowed Files:'", "FAIL:")),
            ("scope-backtick-trailing-prose", _code_brief(scope="- Allowed Files: `src/a.py` (primary)\n- Required Reads: none"), ("unexpected trailing text", "FAIL:")),
            ("scope-fenced-worktree-base", _code_brief(scope="- Allowed Files: src/missing.py\n- Required Reads: none").replace("- Worktree Base: origin/main", "- Worktree Base:\n  ```\n  origin/main\n  ```"), ("'- Worktree Base:' must name a concrete Git ref", "FAIL:")),
        ):
            _brief(lbl, body, 1, toks, flags=_REPO_FL)
        # Code Train brief without --repo or with empty --repo "" must fail (Read-only/Sweeper/Runner still pass without --repo above)
        _brief("code-missing-repo-flag", _code_brief(scope="- Allowed Files: src/missing.py\n- Required Reads: none"), 1, ("requires non-empty '--repo <target-repo>'", "FAIL:"))
        if subprocess.run([str(brief_script), "--repo", "", "--base", "HEAD"], input=_code_brief(), env=b_env, capture_output=True, text=True).returncode != 64:
            errors.append("check-brief.py empty --repo must exit 64")
        if subprocess.run([str(brief_script), "--unknown-flag"], capture_output=True, text=True).returncode != 64:
            errors.append("check-brief.py unknown flag must exit 64")
        if subprocess.run([str(brief_script), "--base", "HEAD"], input=_code_brief(), capture_output=True, text=True).returncode != 64:
            errors.append("check-brief.py --base without --repo must exit 64")

        # --repo / --base existence, top-level new:, special paths & GIT_DIR isolation checks
        _brief("repo-existing-dir-and-new", _code_brief(scope="- Allowed Files: src/ui/, new: billing/index.ts, new: NEWROOT.md\n- Exclusions: src/other/unmerged-new.ts\n- Required Reads: none"), 0, ("PASS (code,",), flags=_REPO_FL)
        _brief("repo-comma-space-backtick", _code_brief(scope="- Allowed Files: `src/a, b.ts`, `src/ui/`\n- Required Reads: none"), 0, ("PASS (code,",), flags=_REPO_FL)
        _brief("repo-comma-space-bullet", _code_brief(scope="- Allowed Files:\n  - `src/a, b.ts`\n  - new: billing/entry.ts\n- Required Reads: none"), 0, ("PASS (code,",), flags=_REPO_FL)
        _brief("repo-existing-inv", _code_brief(scope="- Investigation Scope: src/ui, tests\n- Required Reads: none"), 0, ("PASS (code,",), flags=(*_REPO_FL, "--base", "HEAD"))
        _brief("repo-missing-path", _code_brief(scope="- Allowed Files: src/missing/\n- Required Reads: none"), 1, ("does not exist at 'origin/main'", "FAIL:"), flags=_REPO_FL)
        _brief("repo-new-already-exists", _code_brief(scope="- Allowed Files: new: src/ui/button.tsx\n- Required Reads: none"), 1, ("already exists at 'origin/main'; drop the 'new:' prefix", "FAIL:"), flags=_REPO_FL)
        _brief("repo-new-under-existing-top", _code_brief(scope="- Allowed Files: new: babbage/scripts/unmerged-module.py\n- Required Reads: none"), 1, ("top-level path 'babbage' already exists at 'origin/main'", "FAIL:"), flags=_REPO_FL)
        _brief("repo-missing-inv", _code_brief(scope="- Investigation Scope: src/nope\n- Required Reads: none"), 1, ("does not exist at 'HEAD'", "FAIL:"), flags=(*_REPO_FL, "--base", "HEAD"))
        bad_base_r = subprocess.run([str(brief_script), *_REPO_FL, "--base", "no-such-ref"], input=_code_brief(scope="- Allowed Files: src/ui\n- Required Reads: none"), env=b_env, capture_output=True, text=True)
        if bad_base_r.returncode != 65 or "cannot resolve base ref" not in bad_base_r.stderr:
            errors.append(f"check-brief.py bad --base failed (rc={bad_base_r.returncode}): {bad_base_r.stderr}")
        # GIT_DIR hijack test: pointing GIT_DIR at this repo must not let --repo <non-git-dir> inspect this repo
        non_git_dir = pathlib.Path(td) / "not-a-repo"
        non_git_dir.mkdir()
        hijack_env = {**b_env, "GIT_DIR": str(root / ".git")}
        hijack_r = subprocess.run([str(brief_script), "--repo", str(non_git_dir), "--base", "HEAD"], input=_code_brief(scope="- Allowed Files: babbage/docs\n- Required Reads: none"), env=hijack_env, capture_output=True, text=True)
        if hijack_r.returncode != 65:
            errors.append(f"check-brief.py GIT_DIR hijack must exit 65, got rc={hijack_r.returncode}: {hijack_r.stdout} {hijack_r.stderr}")

exec_ok(console_root / "scripts/scope_paths.py", "babbage/scripts/scope_paths.py")
scope_script = console_root / "scripts/check-scope.py"
if exec_ok(scope_script, "babbage/scripts/check-scope.py"):
    with tempfile.TemporaryDirectory() as td:
        s_env = clean_git_env()
        sg = TmpGit(pathlib.Path(td) / "scope-repo", s_env)
        srepo, _sgit, _scommit = sg.path, sg.git, sg.commit
        def _expect_scope(label: str, args: tuple[str, ...], exp_rc: int, tokens: tuple[str, ...] = (), forbid: tuple[str, ...] = ()) -> None:
            r = run_cmd([str(scope_script), "--repo", str(srepo), *args], env=s_env)
            if r.returncode != exp_rc or any(t not in r.stdout for t in tokens) or any(f in (r.stdout + r.stderr) for f in forbid):
                errors.append(f"check-scope.py {label} failed (rc={r.returncode}): {(r.stdout + r.stderr).strip()}")
        s_base = _scommit("base", {"src/ui/a.ts": "export const a = 1;\n", "src/ui/old.ts": "export const old = 1;\n", "src/ui/locked.ts": "export const locked = 1;\n", "src/ui-kit/b.ts": "export const b = 1;\n", "src/other/c.ts": "export const c = 1;\n"})
        # 1. Exact dir + new: prefix + in-dir rename + delete + binary -> PASS
        _sgit("checkout", "-q", "-b", "br-ok", s_base)
        _sgit("mv", "src/ui/old.ts", "src/ui/renamed.ts")
        c_ok = _scommit("ok", {"src/ui/a.ts": "export const a = 2;\n", "src/ui/icon.bin": b"\x00\x01\x02", "billing/new.ts": "export const n = 1;\n"})
        _expect_scope("ok-pass", ("--allow", "src/ui/", "--allow", "new: billing/new.ts", "--exclude", "src/ui/locked.ts", s_base, c_ok), 0, ("SCOPE_AUDIT VERDICT=PASS checked=5 out_of_scope=0 excluded=0",))
        # 2. Prefix boundary: src/ui must NOT cover src/ui-kit/b.ts
        _sgit("checkout", "-q", "-b", "br-prefix", s_base)
        c_pref = _scommit("prefix", {"src/ui-kit/b.ts": "export const b = 2;\n"})
        _expect_scope("dir-boundary-fail", ("--allow", "src/ui", s_base, c_pref), 1, ("OUT_OF_SCOPE: src/ui-kit/b.ts", "SCOPE_AUDIT VERDICT=FAIL checked=1 out_of_scope=1 excluded=0"))
        # 3. Exclusion wins even inside allowed directory
        _sgit("checkout", "-q", "-b", "br-excl", s_base)
        c_excl = _scommit("excl", {"src/ui/locked.ts": "export const locked = 2;\n"})
        _expect_scope("excl-wins", ("--allow", "src/ui", "--exclude", "src/ui/locked.ts", s_base, c_excl), 1, ("EXCLUDED: src/ui/locked.ts (matched src/ui/locked.ts)", "SCOPE_AUDIT VERDICT=FAIL checked=1 out_of_scope=0 excluded=1"))
        # 4. Cross-boundary rename checks BOTH ends
        _sgit("checkout", "-q", "-b", "br-mv", s_base)
        _sgit("mv", "src/ui/a.ts", "src/other/moved.ts")
        c_mv = _scommit("mv", {})
        _expect_scope("rename-both-ends", ("--allow", "src/ui", s_base, c_mv), 1, ("OUT_OF_SCOPE: src/other/moved.ts", "out_of_scope=1"))
        # 5. Deletion & binary outside scope fail
        _sgit("checkout", "-q", "-b", "br-del-bin", s_base)
        c_del_bin = _scommit("del-bin", {"src/other/x.bin": b"\x00\xff"}, rm=("src/other/c.ts",))
        _expect_scope("del-and-bin-fail", ("--allow", "src/ui", s_base, c_del_bin), 1, ("OUT_OF_SCOPE: src/other/c.ts", "OUT_OF_SCOPE: src/other/x.bin", "out_of_scope=2"))
        # 6. Diverged base uses merge-base (base-only edits ignored)
        _sgit("checkout", "-q", "-b", "br-base-adv", s_base)
        _scommit("base-adv", {"src/other/base_only.ts": "export const bo = 1;\n"})
        _expect_scope("diverged-merge-base", ("--allow", "src/ui", "--allow", "billing/new.ts", "br-base-adv", "br-ok"), 0, ("SCOPE_AUDIT VERDICT=PASS checked=5",))
        # 7. Single --allow is one literal path (no comma splitting); diff.relative=true + subdir --repo still scans full repo; literal backslash filename does not match dir
        _expect_scope("no-comma-split", ("--allow", "src/ui,src/other", s_base, c_ok), 1, ("OUT_OF_SCOPE: src/ui/a.ts", "SCOPE_AUDIT VERDICT=FAIL"))
        _sgit("config", "diff.relative", "true")
        sub_r = subprocess.run([str(scope_script), "--repo", str(srepo / "src/ui"), "--allow", "src/ui", s_base, c_del_bin], env=s_env, capture_output=True, text=True)
        _sgit("config", "--unset", "diff.relative")
        if sub_r.returncode != 1 or "OUT_OF_SCOPE: src/other/c.ts" not in sub_r.stdout or "OUT_OF_SCOPE: src/other/x.bin" not in sub_r.stdout:
            errors.append(f"check-scope.py diff.relative subdir leak (rc={sub_r.returncode}): {sub_r.stdout} {sub_r.stderr}")
        _sgit("checkout", "-q", "-b", "br-bs", s_base)
        c_bs = _scommit("bs", {r"src\notes.md": "root file with backslash\n"})
        _expect_scope("backslash-not-dir", ("--allow", "src", s_base, c_bs), 1, (r"OUT_OF_SCOPE: src\notes.md", "out_of_scope=1"))
        # 8. Real check-scope.py stdout must be rejected by check-outbound.py as raw gate output
        real_scope_out = subprocess.run([str(scope_script), "--repo", str(srepo), "--allow", "src/ui", "--allow", "billing/new.ts", s_base, c_ok], env=s_env, capture_output=True, text=True)
        out_chk = subprocess.run([str(outbound_script)], input=real_scope_out.stdout, env={**s_env, "XDG_CONFIG_HOME": str(pathlib.Path(td) / "xdg")}, capture_output=True, text=True)
        if out_chk.returncode == 0 or "gate-output:" not in out_chk.stdout:
            errors.append(f"check-outbound.py must block real check-scope.py output (rc={out_chk.returncode}): {out_chk.stdout} {out_chk.stderr}")
        # 9. Usage & Git ref errors + GIT_DIR hijack isolation
        for bad_args, exp_rc in (
            (("--allow", ".", s_base, c_ok), 64),
            (("--allow", "src/*", s_base, c_ok), 64),
            (("--allow", "../x", s_base, c_ok), 64),
            ((s_base, c_ok), 64),
            (("--allow", "src/ui", "no-such-ref", c_ok), 65),
        ):
            r = subprocess.run([str(scope_script), "--repo", str(srepo), *bad_args], env=s_env, capture_output=True, text=True)
            if r.returncode != exp_rc:
                errors.append(f"check-scope.py bad args {bad_args} expected rc={exp_rc}, got {r.returncode}")
        if subprocess.run([str(scope_script), "--repo", "", "--allow", "src/ui", s_base, c_ok], env=s_env, capture_output=True, text=True).returncode != 64:
            errors.append("check-scope.py empty --repo must exit 64")
        scope_non_git = pathlib.Path(td) / "scope-not-a-repo"; scope_non_git.mkdir()
        chk_proc("check-scope.py GIT_DIR hijack", run_cmd([str(scope_script), "--repo", str(scope_non_git), "--allow", "babbage", "HEAD^", "HEAD"], env={**s_env, "GIT_DIR": str(root / ".git")}), 65)

# render-card.py renders every kind with escaped text and html_render-safe CSS, and rejects bad input.
CARD_KINDS = ("candidates", "board", "closeout", "visual", "cleanup", "retro")
card_script = console_root / "scripts/render-card.py"
if exec_ok(card_script, "babbage/scripts/render-card.py"):
    with tempfile.TemporaryDirectory() as td:
        tdp, evil = pathlib.Path(td).resolve(), "<script>x</script>&\"'"
        card_samples = {
            "candidates": {"summary": {evil: 1}, "rows": [{"wave": 1, "track": "后端", "change": evil, "deps": [{"text": "dep-badge", "tone": "warning"}], "status": {"text": "ok", "tone": "success"}}]},
            "board": {"tower": "Gen 1", "base": evil, "rows": [{"ticket": "#1", "pending": [evil]}]},
            "closeout": {"items": [{"ticket": "#1", "pr": "#2", "gate": evil, "reviews": ["A 9/10"], "takeover": "yes"}]},
            "visual": {"items": [{"title": evil, "spec": "desktop", "image": f"/tmp/{evil}.png", "changes": ["c"]}], "notes": evil},
            "cleanup": {"rows": [{"tier": "Judgment", "category": "dead-code", "id": "J-1", "path": evil, "excerpt": evil}, {"tier": "Certain", "category": "dead-code", "id": "C-1", "path": "a.py", "range": "whole file"}]},
            "retro": {"execution": [{"model": evil}], "review": [{"pair": "a / b"}], "bottlenecks": [{"severity": "low", "bottleneck": "B-low"}, {"severity": "high", "bottleneck": "B-high"}]},
        }
        card_orders = {"cleanup": ("C-1", "J-1"), "retro": ("B-high", "B-low")}
        class BadgeDomCheck(html.parser.HTMLParser):
            def __init__(self): super().__init__(); self.stack, self.buf, self.found = [], None, False
            def handle_starttag(self, tag, attrs):
                if tag in {"meta", "img", "br", "hr", "input", "link"}: return
                self.stack.append((tag, set((dict(attrs).get("class") or "").split())))
                if len(self.stack) >= 4:
                    (t0, c0), (t1, _), (t2, _), (t3, c3) = self.stack[-4:]
                    if (t0, t1, t2, t3) == ("td", "ul", "li", "span") and not (c0 & {"w", "nw"}) and "b" in c3: self.buf = []
            def handle_data(self, data):
                if self.buf is not None: self.buf.append(data)
            def handle_endtag(self, tag):
                if tag == "span" and self.buf is not None:
                    if "".join(self.buf).strip() == "dep-badge": self.found = True
                    self.buf = None
                for i in range(len(self.stack) - 1, -1, -1):
                    if self.stack[i][0] == tag: del self.stack[i:]; break
        for kind in CARD_KINDS:
            out = tdp / f"{kind}.html"
            p = run_cmd([str(card_script), "--out", str(out)], stdin=json.dumps({"kind": kind, "lang": "zh", **card_samples[kind]}))
            doc = out.read_text(encoding="utf-8") if p.returncode == 0 and out.is_file() else ""
            css = m[1] if (m := re.search(r"<style>(.*?)</style>", doc, re.S)) else ""
            media_m = next((m for m in re.finditer(r"@media\s*\(max-width\s*:\s*(\d+)px\)\s*\{((?:[^{}]|\{[^{}]*\})*)\}", css, re.S) if 640 <= int(m.group(1)) < 728), None)
            base_css, mobile_css = re.sub(r"@media\s*\([^)]*\)\s*\{(?:[^{}]|\{[^{}]*\})*\}", "", css, flags=re.S), (media_m.group(2) if media_m else "")
            first, second = card_orders.get(kind, ("", ""))
            badge_dom = BadgeDomCheck()
            if kind == "candidates": badge_dom.feed(doc)
            for bad, msg in (
                (p.stdout.strip() != str(out), f"rc={p.returncode} stdout={p.stdout.strip()!r} {p.stderr.strip()}"),
                (evil in doc or html.escape(evil) not in doc, "text fields must be HTML-escaped"),
                (re.search(r"\d\s*vh\b|height\s*:\s*100%|#[0-9a-fA-F]{3,8}\b|\b(?:rgba?|hsla?)\(", css), "vh, height: 100% or fixed colors"),
                (re.search(r"(?:^|[},\s])(?:html|body)\s*[{,]", css), "html/body must stay unstyled"),
                ("var(--" not in css or media_m is None, "missing theme variables or 640px narrow-pane @media"),
                (kind in card_orders and not 0 <= doc.find(first) < doc.find(second), f"{first} must render before {second}"),
                (not all(re.search(rf"(?:^|[,\n}}])\s*{sel}(?=[,\s{{])[^{{}}]*\{{[^}}]*box-sizing\s*:\s*border-box\s*(?:;|(?=\}}))", base_css) for sel in (r"\*", r"\*::before", r"\*::after")), "missing global *, *::before, *::after border-box reset"),
                (not re.search(r"(?:^|[,\n}])\s*td\.w(?=[,\s{])[^{]*\{[^}]*min-width\s*:\s*6em\s*(?:;|(?=\}))", base_css), "missing td.w min-width:6em floor"),
                (not re.search(r"(?:^|[,\n}])\s*\.b(?=[,\s{])[^{]*\{(?=[^}]*max-width\s*:\s*100%\s*(?:;|(?=\})))(?=[^}]*white-space\s*:\s*normal\s*(?:;|(?=\})))(?=[^}]*border-radius\s*:\s*var\(--radius\)\s*(?:;|(?=\})))", base_css), "missing .b default wrap, max-width:100% and var(--radius)"),
                (not re.search(r"(?:^|[,\n}])\s*td\.nw\s+\.b(?=[,\s{])[^{]*\{(?=[^}]*white-space\s*:\s*nowrap\s*(?:;|(?=\})))(?=[^}]*border-radius\s*:\s*999px\s*(?:;|(?=\})))", base_css), "missing desktop td.nw .b nowrap pill rule"),
                (not all(re.search(rf"(?:^|[,\n}}])\s*{tag}(?=[,\s{{])[^{{}}]*\{{[^}}]*display\s*:\s*block\s*(?:;|(?=\}}))", mobile_css) for tag in ("table", "tbody", "tr", "td")), "640px @media must fold table/tbody/tr/td to display:block"),
                (not re.search(r"(?:^|[,\n}])\s*td\.w(?=[,\s{])[^{]*\{[^}]*min-width\s*:\s*0\s*(?:;|(?=\}))", mobile_css), "640px @media must reset td.w min-width:0"),
                (not re.search(r"(?:^|[,\n}])\s*td\.nw\s+\.b(?=[,\s{])[^{]*\{(?=[^}]*white-space\s*:\s*normal\s*(?:;|(?=\})))(?=[^}]*border-radius\s*:\s*var\(--radius\)\s*(?:;|(?=\})))", mobile_css), "640px @media must wrap td.nw .b with var(--radius)"),
                (kind == "candidates" and not badge_dom.found, "non-.w list badge DOM must render td:not(.w,.nw) > ul > li > span.b"),
            ):
                if bad: errors.append(f"render-card.py {kind}: {msg}")
        for label, bad_input in (
            ("invalid JSON", "{bad"), ("unknown kind", '{"kind": "nope"}'), ("non-string kind", '{"kind": []}'),
        ):
            bad_out = tdp / "bad.html"; p = run_cmd([str(card_script), "--out", str(bad_out)], stdin=bad_input)
            if p.returncode != 65 or bad_out.exists(): errors.append(f"render-card.py must exit 65 without output on {label} (rc={p.returncode})")
        for lbl, payload_obj, forb in (
            ("board", {"kind": "board", "lang": "en", "rows": [{"wave": 1, "track": "Backend", "tickets": ["#101", "#102"], "change": "single", "overlap": "src/a.py", "status": "Running"}]}, ("Co-dispatch", "#101", "#102", "Overlap Files", "src/a.py")),
            ("visual", {"kind": "visual", "lang": "zh", "items": [{"title": "Card", "tickets": ["#101", "#102"], "spec": "desktop", "ticket_changes": {"#101": "per-ticket-marker"}}]}, ("合车", "#101", "#102", "逐票改动点", "per-ticket-marker")),
        ):
            no_co_out = tdp / f"no-co-{lbl}.html"
            p = run_cmd([str(card_script), "--out", str(no_co_out)], stdin=json.dumps(payload_obj))
            doc = no_co_out.read_text(encoding="utf-8") if p.returncode == 0 and no_co_out.is_file() else ""
            if p.returncode != 0 or any(t in doc for t in forb): errors.append(f"render-card.py must not render removed co-dispatch fields on {lbl} (rc={p.returncode})")
        src, own_tmp, repo_tmp = tdp / "card.json", tdp / "tmp", tdp / "repo/tmp"
        src.write_text('{"kind": "board"}', encoding="utf-8")
        for d in (own_tmp, repo_tmp, tdp / "repo/.git"): d.mkdir(parents=True)
        p = run_cmd([str(card_script), str(src)], env={**os.environ, "TMPDIR": str(own_tmp)})
        default_out = pathlib.Path(p.stdout.strip()) if p.returncode == 0 and p.stdout.strip() else None
        if default_out is None or default_out.suffix != ".html" or not default_out.is_file() or default_out.parent != own_tmp:
            errors.append(f"render-card.py default output must be a new .html file in the temp dir: {p.stdout.strip()} {p.stderr.strip()}")
        if run_cmd([str(card_script), str(src)], env={**os.environ, "TMPDIR": str(repo_tmp)}).returncode == 0 or any(repo_tmp.glob("*.html")):
            errors.append("render-card.py must refuse a default temp dir inside a Git worktree")

# handover-state.py: zero-daemon immutable snapshot, append-only ledger, fail-closed verify and pointer rendering.
hs_script = console_root / "scripts/handover-state.py"
hs_ok = exec_ok(hs_script, "babbage/scripts/handover-state.py")
if hs_ok and "os.replace(" in hs_script.read_text(encoding="utf-8"):
    errors.append("handover-state.py must use os.link (never os.replace)")
elif hs_ok:
    import hashlib, stat
    with tempfile.TemporaryDirectory() as td:
        tmp = pathlib.Path(td).resolve()
        hs_env = {**os.environ, "HOME": str(tmp), "XDG_STATE_HOME": str(tmp / "state")}
        pid, bid = "proj-中文", "batch-gen1"
        exp_hash = hashlib.sha256(json.dumps([pid, bid], ensure_ascii=False, separators=(",", ":")).encode("utf-8")).hexdigest()[:16]
        def _hs(*args: str, stdin: str = "", cwd: pathlib.Path = tmp) -> subprocess.CompletedProcess[str]:
            return subprocess.run([str(hs_script), *args], input=stdin, cwd=str(cwd), env=hs_env, capture_output=True, text=True)
        def _app(gen: int, ev: str, did: str, st: str, exp: str, txt: str) -> subprocess.CompletedProcess[str]:
            return _hs("append", "--project-id", pid, "--batch-id", bid, "--generation", str(gen), "--event-id", ev, "--decision-id", did, "--scope", "batch", "--status", st, "--expiry", exp, "--evidence-ref", "user:1", "--text", txt)
        if any(_app(1, f"eb{i}", "d0", "active", exp, txt).returncode == 0 for i, (exp, txt) in enumerate((("none", "a\tb"), ("none", "a\nb")))):
            errors.append("handover-state.py must reject tabs and newlines in ledger fields")
        for row_t in ((1, "e1", "d-keep", "active", "none", "v1"), (1, "e2", "d-keep", "active", "none", "v2"), (1, "e3", "d-exp", "active", "2026-12-08T11:00:00Z", "past"), (1, "e4", "d-soon", "active", "2026-12-08T13:00:00.5Z", "soon"), (1, "e5", "d-ev", "active", "event:after-merge", "wait"), (1, "e6", "d-sup", "superseded", "none", "in ledger")):
            if _app(*row_t).returncode != 0: errors.append(f"handover-state.py append {row_t[1]} failed")
        if _app(1, "e2", "d-keep", "active", "none", "v2").returncode != 0 or _app(1, "e2", "d-keep", "active", "none", "diff").returncode == 0:
            errors.append("handover-state.py event_id replay idempotency/conflict check failed")
        base_state = handover_state()
        board_item = base_state["In-Flight Board"][0]
        cwd_a, cwd_b = tmp / "cwd-a", tmp / "cwd-b"; cwd_a.mkdir(); cwd_b.mkdir()
        w1 = _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "1", "--launch-id", "req-1", "--as-of", "2026-12-08T12:00:00Z", "--input", "-", stdin=json.dumps(base_state), cwd=cwd_a)
        if w1.returncode != 0: errors.append(f"handover-state.py write failed: {w1.stderr.strip()}")
        else:
            meta = json.loads(w1.stdout); snap_p = pathlib.Path(meta["path"]); sdir = snap_p.parent; ledger_p = sdir / "decisions.tsv"
            sealed_d = {d["decision_id"]: d["text"] for d in json.loads(snap_p.read_text(encoding="utf-8"))["User Decisions"]}
            _w = lambda gen, lid, state, as_of="2026-12-08T15:00:00Z", b=bid, cwd=tmp: _hs("write", "--project-id", pid, "--batch-id", b, "--generation", str(gen), "--launch-id", lid, "--as-of", as_of, "--input", "-", stdin=json.dumps(state), cwd=cwd)
            _r = lambda sp, gen, lid, sha, as_of="2026-12-08T14:00:00Z": _hs("read", "--snapshot", str(sp), "--project-id", pid, "--batch-id", bid, "--generation", str(gen), "--launch-id", lid, "--sha256", sha, "--as-of", as_of)
            if meta["scope_hash"] != exp_hash or snap_p.name != "gen-1-req-1.json" or sealed_d != {"d-keep": "v2", "d-soon": "soon", "d-ev": "wait"} or stat.S_IMODE(sdir.stat().st_mode) != 0o700 or stat.S_IMODE(snap_p.stat().st_mode) != 0o600 or stat.S_IMODE(ledger_p.stat().st_mode) != 0o600:
                errors.append(f"handover-state.py scope-hash/perms/sealed-fold mismatch: {sealed_d}")
            w1_dup = _w(1, "req-1", base_state, "2026-12-08T12:00:00Z", cwd=cwd_b)
            w1_mut = _w(1, "req-1", {**base_state, "Target Base": "dev"}, "2026-12-08T12:00:00Z")
            w1_cmp = _w(1, "req-2", base_state, "2026-12-08T12:00:00Z")
            if w1_dup.returncode != 0 or json.loads(w1_dup.stdout)["status"] != "idempotent" or w1_mut.returncode == 0 or w1_cmp.returncode == 0:
                errors.append("handover-state.py write-once idempotency/mutation/competing-id check failed")
            if _app(1, "e-ret", "d-ret", "active", "none", "nope").returncode == 0 or _app(2, "e7", "d-ev", "closed", "none", "merged").returncode != 0 or _app(2, "e8", "d-late", "active", "none", "late rule").returncode != 0:
                errors.append("handover-state.py retired-gen block or gen 2 late append failed")
            rd = _r(snap_p, 1, "req-1", meta["sha256"])
            if rd.returncode != 0: errors.append(f"handover-state.py read failed: {rd.stderr.strip()}")
            else:
                ro = json.loads(rd.stdout); got_d = {d["decision_id"]: d["text"] for d in ro["User Decisions"]}
                if got_d != {"d-keep": "v2", "d-late": "late rule"} or ro["late_events_applied"] != 2 or ro["In-Flight Board"][0]["Clean Rebase Records"][0]["new_head"] != "d"*40 or ro["Pending Work"]["post_archive_obligations"][0]["visual"] != "pending":
                    errors.append(f"handover-state.py fold/overlay or field preservation mismatch: {got_d}")
            for label, bad_p in (
                ("wrong-sha", _r(snap_p, 1, "req-1", "0"*64)), ("wrong-gen", _r(snap_p, 2, "req-1", meta["sha256"])),
                ("missing", _r(sdir / "gen-9-x.json", 9, "x", "0"*64)), ("drain-set", _w(2, "req-d", {**base_state, "Drain Set": ["t1"]})),
                ("bad-rebase", _w(2, "req-r", {**base_state, "In-Flight Board": [{**board_item, "Clean Rebase Records": [{"old_base": "a"}]}]})),
                ("runner-nolock", _w(2, "req-l", {**base_state, "In-Flight Board": [{**board_item, "Ticket": "none", "Train Type": "Runner Train", "Status": "Frozen Dirty", "Resource Lock": True}]})),
                ("removed-co-overlap", _w(2, "req-c0", {**base_state, "In-Flight Board": [{**board_item, "Co-dispatch Overlap": "src/core.py"}]})),
                ("removed-co-ticket-list", _w(2, "req-c1", {**base_state, "In-Flight Board": [{**board_item, "Ticket": ["#10", "#11"]}]})),
            ):
                if bad_p.returncode == 0: errors.append(f"handover-state.py fail-closed missed {label}")
            race_in = tmp / "race-in.json"; race_in.write_text(json.dumps(base_state), encoding="utf-8")
            p_a = subprocess.Popen([str(hs_script), "write", "--project-id", pid, "--batch-id", bid, "--generation", "2", "--launch-id", "race-a", "--as-of", "2026-12-08T15:00:00Z", "--input", str(race_in)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=hs_env)
            p_b = subprocess.Popen([str(hs_script), "write", "--project-id", pid, "--batch-id", bid, "--generation", "2", "--launch-id", "race-b", "--as-of", "2026-12-08T15:00:00Z", "--input", str(race_in)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=hs_env)
            if sorted((p_a.wait() == 0, p_b.wait() == 0)) != [False, True]:
                errors.append(f"handover-state.py concurrent race failed: rc=({p_a.returncode}, {p_b.returncode})")
            w1_after = _w(1, "req-1", base_state, "2026-12-08T12:00:00Z")
            if w1_after.returncode != 0 or json.loads(w1_after.stdout)["status"] != "idempotent":
                errors.append(f"handover-state.py gen-1 exact replay after gen-2 failed: {w1_after.stderr}")
            pt = _hs("render-pointer", "--snapshot", str(snap_p))
            if pt.returncode != 0 or len(pt.stdout.splitlines()) > 30 or len(pt.stdout) > 2500 or any(tok not in pt.stdout for tok in ("Generation: Gen 2", str(snap_p), meta["sha256"], pid, bid, "req-1")) or "Project Ledger:" in pt.stdout or "Active Direct Subagents:" in pt.stdout:
                errors.append(f"handover-state.py render-pointer failed: {pt.stdout} {pt.stderr}")
            big_w = _w(1, "req-big", {**base_state, "Target Base": "x" * 2400}, "2026-12-08T12:00:00Z", b="batch-big")
            opt_w = _w(1, "req-opt", {**base_state, "Target Base": "main", "Project Ledger": "y" * 2400}, "2026-12-08T12:00:00Z", b="batch-opt")
            opt_pt = _hs("render-pointer", "--snapshot", json.loads(opt_w.stdout)["path"]) if opt_w.returncode == 0 else None
            if big_w.returncode == 0 or list((tmp / "state").rglob("gen-1-req-big.json")) or opt_pt is None or opt_pt.returncode != 0 or len(opt_pt.stdout) > 2500 or "Project Ledger:" in opt_pt.stdout:
                errors.append("handover-state.py pointer pre-check or optional omission failed")
            snap_p.write_text(snap_p.read_text(encoding="utf-8").replace("Continuous Advance", "Stopped", 1), encoding="utf-8")
            tam = _r(snap_p, 1, "req-1", meta["sha256"])
            if tam.returncode == 0 or "sha256 mismatch" not in tam.stderr: errors.append("handover-state.py must fail closed on tampered snapshot")
            ledger_p.unlink(); miss_a, miss_w = _app(3, "e9", "d-x", "active", "none", "x"), _w(3, "req-3", base_state, "2026-12-08T16:00:00Z")
            (sdir / "gen-3-corrupt.json").write_text('{"schema":', encoding="utf-8")
            if miss_a.returncode == 0 or "missing decisions.tsv" not in miss_a.stderr or miss_w.returncode == 0 or "missing decisions.tsv" not in miss_w.stderr or _hs("render-pointer", "--snapshot", str(sdir / "gen-3-corrupt.json")).returncode == 0: errors.append("handover-state.py missing-ledger or truncated-snapshot check failed")

if not (root / ".gitignore").is_file(): errors.append("missing .gitignore")
else:
    for sample in ("CLAUDE.local.md", "AGENTS.local.md", "MEMORY.md", "state.json", ".env", ".claude/settings.local.json", ".t3/state.json", "scratch/notes.md", ".worktrees/tmp/README.md", ".DS_Store"):
        if run_cmd(["git", "-C", str(root), "check-ignore", "-q", sample]).returncode != 0: errors.append(f".gitignore must ignore {sample}")
    forb_pfx = (".claude/", ".codex/", ".gemini/", ".t3/", ".agents/", ".babbage/", "scratch/", "tmp/", ".tmp/", "local/", ".local/", "private/", ".worktrees/", "worktrees/", ".screenshots/", "screenshots/")
    for tr in subprocess.check_output(["git", "-C", str(root), "ls-files"], text=True).splitlines():
        bn = pathlib.PurePosixPath(tr).name
        if tr in {"MEMORY.md", "state.json"} or bn == ".DS_Store" or bn.endswith(".local") or ".local." in bn or bn == ".env" or (bn.startswith(".env.") and bn != ".env.example") or tr.startswith(forb_pfx):
            errors.append(f"{tr} must never be tracked by git")

md_files = sorted(f for f in subprocess.check_output(["git", "-C", str(root), "ls-files", "--cached", "--others", "--exclude-standard", "*.md"], text=True).splitlines() if f and not f.startswith("babbage/docs/vendor/") and (root / f).is_file())

# Vendored docs must not look like skills to drivers that scan skill directories recursively.
for vf in sorted((console_root / "docs/vendor").rglob("*")):
    vrel = vf.relative_to(root).as_posix()
    if vf.name == "SKILL.md": errors.append(f"{vrel}: vendored docs must not be named SKILL.md (rename to REFERENCE.md)"); continue
    if vf.suffix != ".md" or not vf.is_file(): continue
    vtxt = vf.read_text(encoding="utf-8")
    if vf.name == "REFERENCE.md" and not vtxt.startswith("# "):
        errors.append(f"{vrel}: must start with a '# ' heading and carry no YAML frontmatter")
    for m in re.finditer(r"\]\(\s*<?([^)\s>#]*)|^[ \t]{0,3}\[[^\]\n]+\]:[ \t]*(?:\r?\n[ \t]*)?<?([^\s>#]*)", vtxt, re.M):
        if (t := m[1] or m[2] or "").rsplit("/", 1)[-1] == "SKILL.md":
            errors.append(f"{vrel}: link to {t} must point to REFERENCE.md")

TARGET_REPO_EXAMPLES = {"docs/agents/babbage.md", "docs/agents/babbage-routing.md", "docs/agents/issue-tracker.md"}
EXTERNAL_DOC_NAMES = {"AGENTS.md", "AGENTS.override.md", "CLAUDE.md", "CONTRIBUTING.md", "GEMINI.md", "CODING_STANDARDS.md", "MEMORY.md"}
SKILL_PREFIXES = (SKILL_DIR_PLACEHOLDER,)
ROOT_REPO_PATH_RE = re.compile(r"^(?:babbage(?:-(?:cleanup|tickets|setup|retro))?/[^\s`]+|scripts/[^\s`]+|docs/adr(?:/[^\s`]*)?|GLOSSARY\.md|LICENSE)$")
CONSOLE_REPO_PATH_RE, BARE_REL_FILE_RE = re.compile(r"^docs/(?!roles/<)[^\s`]+$"), re.compile(r"^[A-Za-z0-9_./-]+\.(?:md|sh|mjs|yaml|yml)$")
anchor_cache: dict[pathlib.Path, set[str]] = {}

def md_anchors(path: pathlib.Path) -> set[str]:
    key = path.resolve()
    if key not in anchor_cache:
        lines = key.read_text(encoding="utf-8").splitlines()
        anchors = {html.unescape(m[1]) for ln, _ in prose_lines(lines, include_tables=True) for m in re.finditer(r'<a\s+(?:name|id)="([^"]+)"', lines[ln - 1])}
        seen: dict[str, int] = {}
        for ln, _ in prose_lines(lines):
            if h := re.match(r"^#{1,6}[ \t]+(.+?)[ \t#]*$", lines[ln - 1]):
                slug = re.sub(r"[^\w\- ]", "", re.sub(r"\[([^\]]*)\]\([^)]*\)|<[^>]+>", r"\1", h[1]).strip().lower()).replace(" ", "-")
                anchors.add(f"{slug}-{seen[slug]}" if slug in seen else slug)
                seen[slug] = seen.get(slug, 0) + 1
        anchor_cache[key] = anchors
    return anchor_cache[key]

SKILL_REF_PATTERNS = tuple((p, re.compile(re.escape(p) + r"([^\s`\"'<>()（）,，。；;#]+)(#(?:[^\s`\"'<>()（）,，。；;\]、：]|<[^/\s>`\"'\n][^>`\"'\n]*>)*)?")) for p in SKILL_PREFIXES)
MD_LINK_RE = re.compile(r"(?<!!)\[[^\]\n]+\]\(([^)\n]+)\)")
has_broken_md_anchor = lambda path, frag: bool(frag and not any(c in frag for c in "<>*") and path.is_file() and path.suffix == ".md" and frag not in md_anchors(path))

def _mask_earlier_skill_ref(m: re.Match[str]) -> str:
    raw = m.group(0); body = raw.rstrip(".,;:)")
    return "x" + ("*" * (len(body) - len(body.rstrip("*")))) + raw[len(body):]

def _strip_prose_tail(text: str, start: int, token: str) -> str:
    token = token.rstrip(".,;:)")
    para = text.rfind("\n\n", 0, start)
    cleaned = re.sub(r"`[^`]*`|<!--.*?-->|\\.", "x", text[0 if para < 0 else para + 2 : start], flags=re.S)
    for _, pat in SKILL_REF_PATTERNS: cleaned = pat.sub(_mask_earlier_skill_ref, cleaned)
    is_p = lambda c: unicodedata.category(c)[0] in ("P", "S")
    stack, scan = [], cleaned + "a"
    for rm in re.finditer(r"\*+", scan):
        n = rm.end() - rm.start()
        prev, nxt = (scan[rm.start() - 1] if rm.start() > 0 else " "), (scan[rm.end()] if rm.end() < len(scan) else " ")
        can_close = not prev.isspace() and (not is_p(prev) or nxt.isspace() or is_p(nxt))
        can_open = not nxt.isspace() and (not is_p(nxt) or prev.isspace() or is_p(prev))
        if can_close and stack:
            while stack and n > 0 and (n >= stack[-1] or stack[-1] == 3):
                top = stack.pop()
                if top > n: stack.append(top - n); n = 0
                else: n -= top
        if can_open and 1 <= n <= 3: stack.append(n)
    while stack and token.endswith("*" * stack[-1]): token = token[: -stack.pop()]
    return token.rstrip(".,;:)")

def iter_skill_refs(text: str, link_target_starts: set[int]):
    for prefix, pat in SKILL_REF_PATTERNS:
        for m in pat.finditer(text):
            if m.start() in link_target_starts: continue
            close = text.find("`", m.start()) if m.start() > 0 and text[m.start() - 1] == "`" else -1
            if close != -1 and not re.search(r"\s", text[m.start() : close]):
                raw_path, _, raw_frag = text[m.start() + len(prefix) : close].partition("#")
            elif m.group(2) is None:
                raw_path, raw_frag = _strip_prose_tail(text, m.start(), m.group(1)), ""
            else:
                raw_path, raw_frag = m.group(1), _strip_prose_tail(text, m.start(), m.group(2)[1:])
            sub = re.sub(r":\d+(?:-\d+)?$", "", raw_path)
            if "<" not in sub and "*" not in sub: yield prefix, sub, raw_frag, urllib.parse.unquote(raw_frag)

def _parse_md_link(m: re.Match[str]):
    raw = m.group(1).strip()
    if not raw: return None
    target = raw.split()[0]
    tstart = m.start(1) + len(m.group(1)) - len(m.group(1).lstrip())
    if target.startswith("<") and target.endswith(">") and not any(target.startswith(p) for p in SKILL_PREFIXES):
        target, tstart = target[1:-1], tstart + 1
    no_frag, _, raw_frag = target.partition("#")
    return tstart, raw, target, re.sub(r":\d+(?:-\d+)?$", "", no_frag), urllib.parse.unquote(raw_frag)

def check_md_links_and_skill_refs(rel: str, file_path: pathlib.Path, text: str, repo_root: pathlib.Path = root, skill_root: pathlib.Path = console_root) -> int:
    refs_checked, starts = 0, set()
    for m in MD_LINK_RE.finditer(text):
        if not (parsed := _parse_md_link(m)): continue
        tstart, raw, target, clean, frag = parsed; starts.add(tstart)
        if re.match(r"^[a-zA-Z][a-zA-Z0-9+.-]*://", target) or target.startswith("mailto:"): continue
        if not clean:
            refs_checked += 1
            if frag not in md_anchors(file_path): errors.append(f"{rel}: broken markdown anchor {raw}")
            continue
        if "*" in clean: continue
        if mp := next((p for p in SKILL_PREFIXES if clean.startswith(p)), None):
            if "<" in (sub := clean[len(mp):]): continue
            refs_checked += 1; cand = skill_root / sub
            if not (cand.exists() and is_within_root(cand, skill_root)): errors.append(f"{rel}: broken markdown link {raw}")
            elif has_broken_md_anchor(cand, frag): errors.append(f"{rel}: broken markdown anchor {raw}")
            continue
        if "<" in clean or clean.startswith(("~/", "$HOME/")) or clean in TARGET_REPO_EXAMPLES: continue
        resolved = (repo_root / clean[1:]) if clean.startswith("/") else (file_path.parent / clean)
        refs_checked += 1
        if not (resolved.exists() and is_within_root(resolved, repo_root)): errors.append(f"{rel}: broken markdown link {raw}")
        elif frag and resolved.suffix == ".md" and frag not in md_anchors(resolved): errors.append(f"{rel}: broken markdown anchor {raw}")
    for prefix, sub, raw_frag, frag in iter_skill_refs(text, starts):
        refs_checked += 1; cand = skill_root / sub
        if not (cand.exists() and is_within_root(cand, skill_root)): errors.append(f"{rel}: broken reference {prefix}{sub}")
        elif has_broken_md_anchor(cand, frag): errors.append(f"{rel}: broken reference anchor {prefix}{sub}#{raw_frag}")
    return refs_checked

all_md = {rel: (root / rel).read_text(encoding="utf-8") for rel in md_files}
runtime_md_files = [rel for rel in md_files if rel.split("/", 1)[0] in SKILL_NAMES]
checked_refs, size_summary = 0, []
for rel in md_files:
    file_path, text, in_console = root / rel, all_md[rel], rel.startswith("babbage/")
    longest = 0
    for ln, length in prose_lines(text.splitlines()):
        longest = max(longest, length)
        if length > PROSE_LINE_CAP: errors.append(f"{rel}:{ln}: prose line length {length} exceeds cap {PROSE_LINE_CAP}")
    size_summary.append(f"{rel}: {len(text)} chars, prose max {longest}/{PROSE_LINE_CAP}")
    if rel.split("/", 1)[0] in SKILL_NAMES:
        for ln, line in enumerate(text.splitlines(), 1):
            if INSTALL_PATH_RE.search(line): errors.append(f"{rel}:{ln}: hardcoded skill install path (use a relative link or {SKILL_DIR_PLACEHOLDER})")
        for spec in DEFAULT_CAPTURE_SPECS:
            if (spec in text) != (rel == VIEWER_REL):
                errors.append(f"{rel}: {'missing' if rel == VIEWER_REL else 'duplicates'} default capture spec '{spec}' (define it only in {VIEWER_REL})")
    checked_refs += check_md_links_and_skill_refs(rel, file_path, text)
    for m in re.finditer(r"`([^`\n]+)`", text):
        tok = m.group(1).strip()
        if not tok or any(tok.startswith(p) for p in SKILL_PREFIXES) or any(c.isspace() for c in tok) or "<" in tok or "*" in tok or tok in TARGET_REPO_EXAMPLES or tok in EXTERNAL_DOC_NAMES: continue
        if ROOT_REPO_PATH_RE.match(tok):
            checked_refs += 1
            if not ((root / tok).exists() and is_within_root(root / tok)): errors.append(f"{rel}: broken repo path `{tok}`")
        elif CONSOLE_REPO_PATH_RE.match(tok):
            if not in_console: errors.append(f"{rel}: bare console-internal path `{tok}` outside babbage/ (prefix with babbage/ or <skill-dir>/)")
            else:
                checked_refs += 1
                if not ((console_root / tok).exists() and is_within_root(console_root / tok)): errors.append(f"{rel}: broken console doc path `{tok}`")
        elif BARE_REL_FILE_RE.match(tok):
            if rel.startswith("docs/adr/") and "/" not in tok: continue
            checked_refs += 1
            if tok.startswith(("./", "../")): exists = (c := file_path.parent / tok).exists() and is_within_root(c)
            elif in_console and rel.startswith("babbage/docs/roles/") and "/" not in tok: exists = (console_root / "docs/roles" / tok).exists()
            elif "/" not in tok:
                exists = any(c.exists() for c in (file_path.parent / tok, root / tok, *((console_root / tok, console_root / "docs/roles" / tok) if in_console else ())))
            else:
                exists = any(c.exists() and is_within_root(c) for c in (file_path.parent / tok, root / tok, *((console_root / tok,) if in_console else ())))
            if not exists: errors.append(f"{rel}: broken relative reference `{tok}`")

SKILL_DIR_DEF_RE = re.compile(r"`<skill-dir>` is (?:this file's directory|the sibling directory `([^`]+)`)")
def expanded_refs(doc: pathlib.Path, main_dir: str) -> list[tuple[str, str]]:
    content, refs, starts = doc.read_text(encoding="utf-8"), [], set()
    for m in MD_LINK_RE.finditer(content):
        if not (parsed := _parse_md_link(m)): continue
        tstart, _, target, clean, frag = parsed; starts.add(tstart)
        if re.match(r"^[a-zA-Z][a-zA-Z0-9+.-]*:", target): continue
        if not clean: refs.append((os.path.normpath(str(doc)), frag)); continue
        if "*" in clean: continue
        if mp := next((p for p in SKILL_PREFIXES if clean.startswith(p)), None):
            if "<" not in (sub := clean[len(mp):]): refs.append((os.path.normpath(os.path.join(main_dir, sub)), frag))
        elif "<" not in clean and not clean.startswith(("~/", "$HOME/")):
            refs.append((os.path.normpath(os.path.join(doc.parent, clean)), frag))
    refs.extend((os.path.normpath(os.path.join(main_dir, sub)), frag) for _, sub, _, frag in iter_skill_refs(content, starts))
    return refs

def check_expanded_refs(doc: pathlib.Path, main_dir: str, base_tmp: pathlib.Path, label: str) -> None:
    for ref, frag in expanded_refs(doc, main_dir):
        rel_ref = os.path.relpath(ref, base_tmp)
        if not os.path.exists(ref): errors.append(f"{label} expands to missing {rel_ref}")
        elif has_broken_md_anchor(pathlib.Path(ref), frag): errors.append(f"{label} expands to broken markdown anchor {rel_ref}#{frag}")

with tempfile.TemporaryDirectory() as td:
    tmp = pathlib.Path(td).resolve()
    skills_dir, target_repo = tmp / "skills", tmp / "target"
    skills_dir.mkdir(); target_repo.mkdir()
    for name in SKILL_NAMES: (skills_dir / name).symlink_to(root / name)
    main_dir = str(skills_dir / console_root.name)
    for name in SKILL_NAMES:
        def_m = SKILL_DIR_DEF_RE.search((skills_dir / name / "SKILL.md").read_text(encoding="utf-8").split("\n## ", 1)[0])
        if not def_m or os.path.normpath(os.path.join(skills_dir, name, def_m[1] or ".")) != main_dir:
            errors.append(f"{name}/SKILL.md: must define <skill-dir> as the main skill directory before section 1")
    for name, role in (("babbage-cleanup", "sweeper-scan.md"), ("babbage-retro", "explorer.md")):
        skill_md, instr = skills_dir / name / "SKILL.md", f"Role instruction: Read {SKILL_DIR_PLACEHOLDER}docs/roles/{role} first."
        if instr not in skill_md.read_text(encoding="utf-8"):
            errors.append(f"{name}/SKILL.md: prompt must start with `{instr}`"); continue
        lbl = f"{name}/SKILL.md: {role} prompt"
        check_expanded_refs(skill_md, main_dir, tmp, lbl); check_expanded_refs(pathlib.Path(main_dir, "docs/roles", role), main_dir, tmp, lbl)

    fake_repo, fake_skills_dir = tmp / "anchor-repo", tmp / "anchor-skills"
    fake_skill = fake_repo / console_root.name
    (fake_skill / "docs").mkdir(parents=True)
    (fake_skill / "docs/target.md").write_text('# Target\n\n## Valid Section\n\n<a id="explicit-id"></a>\n<a id="release."></a>\n', encoding="utf-8")
    fake_skills_dir.mkdir(); (fake_skills_dir / console_root.name).symlink_to(fake_skill)
    fake_main_dir = str(fake_skills_dir / console_root.name)
    def _run_anchor(rel_name: str, body: str):
        src = fake_repo / rel_name; src.parent.mkdir(parents=True, exist_ok=True); src.write_text(body, encoding="utf-8")
        b = len(errors); check_md_links_and_skill_refs(rel_name, src, body, repo_root=fake_repo, skill_root=fake_skill); reg = errors[b:]; del errors[b:]
        b = len(errors); check_expanded_refs(src, fake_main_dir, tmp, rel_name); sim = errors[b:]; del errors[b:]
        return reg, sim
    P = SKILL_DIR_PLACEHOLDER
    for label, rel_name, body, bad_frag in (
        ("link bad", "link_bad.md", f"See [Bad]({P}docs/target.md#missing-link-anchor).\n", "#missing-link-anchor"),
        ("inline bad", "inline_bad.md", f"See {P}docs/target.md#missing-inline-anchor.\n", "#missing-inline-anchor"),
        ("backtick punct bad", "backtick_bad.md", f"`{P}docs/target.md#valid-section.`\n", "#valid-section."),
        ("backtick colon bad", "backtick_colon_bad.md", f"`{P}docs/target.md#valid-section：missing`\n", "#valid-section：missing"),
        ("emphasis bad", "bold_bad.md", f"**{P}docs/target.md#missing-bold-anchor**\n", "#missing-bold-anchor"),
        ("paren emphasis bad", "paren_bold_bad.md", f"See (**{P}docs/target.md#missing**).\n", "#missing"),
        ("multiword emphasis bad", "multiword_bold_bad.md", f"**See {P}docs/target.md#missing**\n", "#missing"),
        ("cjk colon emphasis bad", "cjk_bold_bad.md", f"参见：**{P}docs/target.md#missing**。\n", "#missing"),
    ):
        for kind, got in zip(("regular", "install-sim"), _run_anchor(rel_name, body)):
            if len(got) != 1 or any(tok not in got[0] for tok in (rel_name, "docs/target.md", bad_frag)):
                errors.append(f"skill-dir anchor self-check ({kind} {label}) unexpected: {got}")
    ok_body = (
        f"[Valid]({P}docs/target.md#valid-section)\n[{P}docs/target.md#valid-section]({P}docs/target.md#valid-section)\n"
        f"`{P}docs/target.md#release.`\nSee {P}docs/target.md#explicit-id.\n见 {P}docs/target.md#valid-section、其余。\n"
        f"[Tmpl]({P}docs/target.md#<section>)\n**{P}docs/target.md#step-***\n"
        f"See {P}docs/target.md#prefix-<name>, ({P}docs/target.md#step-*) or {P}docs/target.md#stage-*.\n"
        f"See {P}docs/target.md#step-*-details or {P}docs/target.md#stage-*.\nUse \\*name for {P}docs/target.md#step-*.\n"
    )
    ok_reg, ok_sim = _run_anchor("valid_refs.md", ok_body)
    expanded_ok, target_exp = expanded_refs(fake_repo / "valid_refs.md", fake_main_dir), os.path.normpath(os.path.join(fake_main_dir, "docs/target.md"))
    if ok_reg or ok_sim or not {(target_exp, "valid-section"), (target_exp, "explicit-id"), (target_exp, "release.")}.issubset(expanded_ok):
        errors.append(f"skill-dir anchor self-check (valid) failed: reg={ok_reg} sim={ok_sim} refs={expanded_ok}")

    budget_cmd = re.search(r'(?m)^"<skill-dir>/scripts/check-pr-budget\.py" .*$', pathlib.Path(main_dir, "docs/roles/coder.md").read_text(encoding="utf-8"))
    if not budget_cmd: errors.append("babbage/docs/roles/coder.md: missing <skill-dir>/scripts/check-pr-budget.py command")
    else:
        tenv = clean_git_env()
        tg = TmpGit(target_repo, tenv)
        tenv["base_sha"] = tg.commit("base", {"app.ts": "export const x = 1;\n"})
        tg.commit("head", {"app.ts": "export const x = 2;\n"})
        tenv["SKILL_DIR"] = main_dir
        chk_proc("expanded coder.md budget command", run_cmd(["/bin/bash", "-c", budget_cmd[0].replace("<skill-dir>", "$SKILL_DIR")], cwd=target_repo, env=tenv), 0, ("VERDICT=PASS ",), stream="out")
    inst_brief = (
        f"# Read-only | Verify installed script\n\nRole instruction: Read {main_dir}/docs/roles/explorer.md first.\n"
        f"Skill dir: {main_dir}\nTower Thread: [Tower · demo · Gen 1](https://example.test/t/1) (threadId: demo-1)\n"
        "Objective: Verify installed check-brief.py runs from a target repo.\n\n## Scope\n- Search Scope: README.md\n\n## Questions\n- Does installed check-brief.py pass?\n"
    )
    chk_proc("installed check-brief.py", run_cmd([str(pathlib.Path(main_dir, "scripts/check-brief.py"))], stdin=inst_brief, cwd=target_repo), 0, ("PASS (read-only,",), stream="out")

# 4. Dynamic local-routing & local-home path leak guard across working tree and staged git index
ROUTING_HEADER = ("Slot", "Instance ID", "Model ID", "Effort", "Extra Options", "Model Family")
local_routing_path = lambda env: pathlib.Path(env.get("XDG_CONFIG_HOME") or os.path.join(env["HOME"], ".config"), "babbage", "routing.md")
routing_table_rows = lambda content: ((ln, tuple(c.strip() for c in table_cells(l))) for ln, l in enumerate(content.splitlines(), 1) if l.lstrip().startswith("|"))
is_table_separator = lambda cols: all(re.fullmatch(r":?-+:?", c) for c in cols)

def collect_json_tokens(obj):
    if isinstance(obj, dict):
        for k, v in obj.items():
            if isinstance(k, str): yield k
            yield from collect_json_tokens(v)
    elif isinstance(obj, list):
        for item in obj: yield from collect_json_tokens(item)
    elif isinstance(obj, str): yield obj

PUBLIC_ALLOWLIST_LOWER = {s.lower() for s in (
    "codex", "claudeAgent", "antigravity", "openrouter", "gpt-5", "gpt-5-codex", "gemini-2.5", "gemini-2.5-pro",
    "gemini-2.5-flash", "claude-4", "claude-opus-4", "claude-sonnet-4", "deepseek-v3", "deepseek-chat", "qwen3",
    "qwen3-coder", "—", "-", "{}", "low", "medium", "high", "xhigh", "max", "ultra", "ultrathink", "default",
    "priority", "standard", "serviceTier", "reasoningEffort", "effort", "thought_level", "thinking",
)}
LOCAL_HOME_PATH_RE = re.compile(r"/(?:Users|home)/[A-Za-z0-9][A-Za-z0-9._-]*")

def private_routing_tokens(content: str) -> dict[str, set[str]]:
    tokens: dict[str, set[str]] = {}
    for _, cols in routing_table_rows(content):
        if len(cols) != 6 or cols == ROUTING_HEADER or is_table_separator(cols): continue
        for idx, kind in ((1, "Instance ID"), (2, "Model ID"), (5, "Model Family")):
            if len(tok := cols[idx].strip("`").strip()) >= 3 and tok.lower() not in PUBLIC_ALLOWLIST_LOWER:
                tokens.setdefault(tok, set()).add(kind)
        if (raw_opts := cols[4].strip("`").strip().replace(r"\|", "|")) and raw_opts != "{}":
            try: parsed = json.loads(raw_opts)
            except json.JSONDecodeError: cands = [raw_opts]
            else: cands = [t.strip() for t in collect_json_tokens(parsed)]
            for tok in cands:
                if len(tok) >= 4 and tok.lower() not in PUBLIC_ALLOWLIST_LOWER:
                    tokens.setdefault(tok, set()).add("Extra Options")
    return tokens

def check_local_routing(repo: pathlib.Path, env: dict[str, str]) -> None:
    table = local_routing_path(env)
    table_text = table.read_text(encoding="utf-8") if table.is_file() else None
    if table_text is not None: check_full_routing_table(str(table), table_text)
    matchers = [(tok.lower(), None, kinds) if any(c in tok for c in "-./") else (None, re.compile(rf"(?<![A-Za-z0-9_]){re.escape(tok)}(?![A-Za-z0-9_])", re.I), kinds) for tok, kinds in private_routing_tokens(table_text or "").items()]
    def scan(source: str, rel_tf: str, content: str) -> None:
        for ln, lt in enumerate(content.splitlines(), 1):
            if LOCAL_HOME_PATH_RE.search(lt): errors.append(f"{rel_tf}:{ln} ({source}): leaks local user home path")
            ll = lt.lower()
            matched = {k for tl, pat, ks in matchers if (tl in ll if tl is not None else pat.search(lt)) for k in ks}
            if matched: errors.append(f"{rel_tf}:{ln} ({source}): leaks local routing {'/'.join(sorted(matched))} from {table}")
    def listed(*a: str) -> list[str]:
        out = subprocess.check_output(["git", "-C", str(repo), "ls-files", "-z", *a, "*.md", "*.sh", "*.py", "*.yaml", "*.yml"], env=env)
        return sorted(os.fsdecode(f) for f in out.split(b"\0") if f and not f.startswith(b"babbage/docs/vendor/"))
    for rf in listed("--cached", "--others", "--exclude-standard"):
        if (repo / rf).is_file(): scan("working-tree", rf, (repo / rf).read_text(encoding="utf-8"))
    for rf in listed("--cached"):
        if (sp := run_cmd(["git", "-C", str(repo), "show", f":{rf}"], env=env, encoding="utf-8")).returncode == 0: scan("staged", rf, sp.stdout)

EXPECTED_ROUTING_SLOTS = (
    "Code: Backend", "Code: Frontend", "Code: Visual", "Review Primary 1", "Review Primary 2", "Review Fallback",
    "Sweeper", "Sweeper Verifier", "Gate Runner", "Viewer: Baseline Screenshot", "Viewer: Visual Review",
    "Deep Exploration", "Sharded Exploration",
)
COMPAT_ROUTING_SLOTS, OPTIONAL_ROUTING_SLOTS, OPTIONAL_SLOT_PREFIX, POOL_SLOT_PREFIX = frozenset({"Hygiene"}), frozenset({"Runner"}), "Code: ", "Pool: "
GEN_BUCKET_PATTERNS = (
    (re.compile(r"(?:^|/)(gpt-\d+(?:\.\d+)?)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
    (re.compile(r"(?:^|/)(gemini-\d+(?:\.\d+)?)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
    (re.compile(r"(?:^|/)claude-(?:opus|sonnet|haiku|fable)-(\d+)", re.I), lambda m: f"claude-{m.group(1)}"),
    (re.compile(r"(?:^|/)(deepseek-v\d+(?:\.\d+)?)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
    (re.compile(r"(?:^|/)(glm-\d+(?:\.\d+)?)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
    (re.compile(r"(?:^|/)(grok-\d+(?:\.\d+)?)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
    (re.compile(r"(?:^|/)(swe-\d+)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
)
infer_generation_bucket = lambda mid: next((fn(m) for pat, fn in GEN_BUCKET_PATTERNS if (m := pat.search(mid))), None)

def check_full_routing_table(rel_path: str, content: str) -> None:
    content = re.sub(r"(?ms)^```.*?^```[^\n]*", lambda m: "\n" * m[0].count("\n"), content)
    rows, headers, malformed = {}, [], []
    for ln, cols in routing_table_rows(content):
        if len(cols) != 6: malformed.append(ln)
        elif cols == ROUTING_HEADER: headers.append(cols)
        elif not is_table_separator(cols):
            slot, inst, mid, fam = (cols[i].strip("`").strip() for i in (0, 1, 2, 5))
            rows.setdefault(slot.removeprefix(POOL_SLOT_PREFIX), []).append((slot.startswith(POOL_SLOT_PREFIX), inst, mid, fam))
    if malformed: errors.append(f"{rel_path}: expected six columns on routing table line(s) {malformed}"); return
    if headers != [ROUTING_HEADER]: errors.append(f"{rel_path}: expected one routing table header: {' | '.join(ROUTING_HEADER)}"); return
    missing = [s for s in EXPECTED_ROUTING_SLOTS if s not in rows]
    dups = sorted(s for s, ms in rows.items() if len(ms) > 1 and not all(r[0] for r in ms))
    extra = [s for s in rows if s not in EXPECTED_ROUTING_SLOTS and s not in COMPAT_ROUTING_SLOTS and s not in OPTIONAL_ROUTING_SLOTS and not (s.startswith(OPTIONAL_SLOT_PREFIX) and s[len(OPTIONAL_SLOT_PREFIX):].strip())]
    if missing or dups or extra:
        parts = [f"{k}={v}" for k, v in (("missing", missing), ("duplicates", dups), ("unexpected", extra)) if v]
        errors.append(f"{rel_path}: routing table mismatch ({', '.join(parts)})"); return
    mode_matches = re.findall(r"(?m)^Review Mode: (standard-dual|degraded-single)[ \t]*$", content)
    if len(mode_matches) != 1:
        errors.append(f"{rel_path}: expected one standalone 'Review Mode: standard-dual' or 'Review Mode: degraded-single'"); return
    is_degraded = mode_matches[0] == "degraded-single"
    buckets, tails, slot_fam, placeholders = {}, {}, {}, {"", "—", "-"}
    for slot, members in rows.items():
        pooled, _, mid, fam = members[0]
        if pooled:
            insts, mf = {r[1] for r in members}, {(r[2], r[3]) for r in members}
            if slot in COMPAT_ROUTING_SLOTS or (is_degraded and slot == "Review Fallback"):
                errors.append(f"{rel_path}: inactive slot '{slot}' cannot be pooled")
            elif len(members) < 2 or len(insts) != len(members) or insts & placeholders:
                errors.append(f"{rel_path}: pool '{slot}' needs at least two distinct non-empty Instance IDs")
            elif len(mf) != 1 or mid in placeholders or fam in placeholders:
                errors.append(f"{rel_path}: pool '{slot}' must share one exact Model ID and Model Family")
        if fam in placeholders:
            if not (is_degraded and slot == "Review Fallback"): errors.append(f"{rel_path}: slot '{slot}' must specify a non-empty Model Family")
            continue
        slot_fam[slot] = fam
        if (tail := mid.rsplit("/", 1)[-1].strip().lower()) and tail not in placeholders: tails.setdefault(tail, set()).add(fam)
        if b := infer_generation_bucket(mid): buckets.setdefault(b, set()).add(fam)
    for groups, label in ((tails, "the same model"), (buckets, "same-generation models")):
        if any(len(fs) > 1 for fs in groups.values()): errors.append(f"{rel_path}: slots using {label} must share one Model Family")
    rev_slots = ("Review Primary 1", "Review Primary 2", "Review Fallback")[: 2 if is_degraded else 3]
    rev_pool = {slot_fam[s] for s in rev_slots if s in slot_fam}
    if is_degraded and len(rev_pool) != 2: errors.append(f"{rel_path}: degraded-single requires primary reviewers from two Model Families")
    need = 1 if is_degraded else 2
    for ws in (s for s in rows if s.startswith(OPTIONAL_SLOT_PREFIX) and slot_fam.get(s)):
        if len(d := {rf for rf in rev_pool if rf != slot_fam[ws]}) < need:
            errors.append(f"{rel_path}: '{ws}' has {len(d)} distinct eligible review families (need {need})")
    if slot_fam.get("Sweeper") == slot_fam.get("Sweeper Verifier"):
        errors.append(f"{rel_path}: Sweeper Verifier must differ in Model Family from Sweeper")

def _make_valid_table(extra: str = "", override: dict[str, tuple[str, str]] | None = None, mode: str = "standard-dual") -> str:
    ov, dmap = override or {}, {
        "Code: Backend": ("gpt-5-codex", "gpt-5"), "Code: Frontend": ("gemini-2.5-pro", "gemini-2.5"), "Code: Visual": ("gemini-2.5-pro", "gemini-2.5"),
        "Review Primary 1": ("gpt-5-codex", "gpt-5"), "Review Primary 2": ("gemini-2.5-pro", "gemini-2.5"), "Review Fallback": ("claude-opus-4", "claude-4"),
        "Sweeper": ("qwen3-coder", "qwen3"), "Sweeper Verifier": ("claude-sonnet-4", "claude-4"),
    }
    return f"Review Mode: {mode}\n\n| {' | '.join(ROUTING_HEADER)} |\n|---|---|---|---|---|---|\n" + "".join(
        f"| {s} | inst | {m} | high | {{}} | {f} |\n" for s in EXPECTED_ROUTING_SLOTS for m, f in (ov.get(s, dmap.get(s, ("deepseek-chat", "deepseek-v3"))),)
    ) + extra

_custom_slot, _hygiene_slot, _runner_slot = "| Code: Rendering | inst | gpt-5-codex | high | {} | gpt-5 |\n", "| Hygiene | inst | deepseek-chat | high | {} | deepseek-v3 |\n", "| Runner | inst | gpt-5-codex | high | {} | gpt-5 |\n"
def _with_pool(table: str, slot: str) -> str:
    row = next(l for l in table.splitlines(True) if l.startswith(f"| {slot} |"))
    m = row.replace(f"| {slot} |", f"| Pool: {slot} |", 1)
    return table.replace(row, m + m.replace("| inst |", "| other-inst |", 1), 1)

_bp, _fp, _pm = _with_pool(_make_valid_table(), "Code: Backend"), _with_pool(_make_valid_table(), "Review Fallback"), "| Pool: Code: Backend | other-inst | gpt-5-codex | high | {} | gpt-5 |\n"
for _tbl, _ok in (
    (_make_valid_table(), True), (_bp, True), (_with_pool(_make_valid_table(_runner_slot), "Runner"), True),
    (_bp.replace(_pm, ""), False), (_bp.replace(_pm, _pm.replace("Pool: ", "")), False),
    (_bp.replace(_pm, _pm.replace("other-inst", "inst")), False), (_bp.replace(_pm, _pm.replace("other-inst", "—")), False),
    (_bp.replace(_pm, _pm.replace("gpt-5-codex", "gpt-5-pro")), False), (_bp.replace(_pm, _pm.replace("gpt-5 |", "other-family |")), False),
    (_with_pool(_make_valid_table(_hygiene_slot), "Hygiene"), False), (_fp, True),
    (_fp.replace("Review Mode: standard-dual", "Review Mode: degraded-single"), False),
    (_with_pool(_make_valid_table(override={"Review Fallback": ("gemini-2.5-pro", "gemini-2.5")}), "Review Fallback"), False),
    (_make_valid_table(mode="degraded-single", override={"Review Fallback": ("—", "—")}), True),
    (_make_valid_table(_custom_slot), True), (_make_valid_table(_hygiene_slot), True), (_make_valid_table(_runner_slot), True),
    (_make_valid_table(_runner_slot * 2), False), (_make_valid_table("| Runner | inst | gpt-5-codex | high | {} | — |\n"), False),
    (_make_valid_table("| Runner | inst | gpt-5-codex | high | {} | other-fam |\n"), False),
    (_make_valid_table(_hygiene_slot * 2), False), (_make_valid_table("| Hygiene | inst | deepseek-chat | high | {} | — |\n"), False),
    (_make_valid_table("| Hygiene | inst | deepseek-chat | high | {} | other-fam |\n"), False),
    ("".join(ln for ln in _make_valid_table(_hygiene_slot).splitlines(True) if not ln.startswith("| Gate Runner |")), False),
    (_make_valid_table(_custom_slot * 2), False), (_make_valid_table("| Code: | inst | gpt-5-codex | high | {} | gpt-5 |\n"), False),
    (_make_valid_table("| Unknown Slot | inst | gpt-5-codex | high | {} | gpt-5 |\n"), False),
    (_make_valid_table(override={"Viewer: Visual Review": ("gemini-2.5-flash", "gemini-2.5-flash")}), False),
    (_make_valid_table(extra="\nUse `Review Mode: degraded-single` for degraded mode.\n", override={"Review Fallback": ("gpt-5-codex", "gpt-5")}), False),
    (_make_valid_table(override={"Code: Backend": ("gpt-5-codex", "—")}), False),
    (_make_valid_table("|Code: Rendering|inst|qwen3-coder|high|{}||\n"), False),
    (_make_valid_table(override={"Code: Backend": ("qwen3-coder", "qwen-a"), "Sweeper": ("qwen3-coder", "qwen-b")}), False),
    (_make_valid_table(override={"Sweeper Verifier": ("qwen3-coder", "qwen3")}), False),
):
    _b = len(errors); check_full_routing_table("<self-check>", _tbl); _passed = len(errors) == _b; del errors[_b:]
    if _passed != _ok: errors.append(f"routing table self-check failed (expected {_ok}) for:\n{_tbl}")

example_routing_text = all_md["babbage/docs/routing.example.md"]
check_full_routing_table("babbage/docs/routing.example.md", example_routing_text)
if any(cols[0].strip("`").strip() == "Hygiene" for _, cols in routing_table_rows(example_routing_text) if len(cols) == 6):
    errors.append("babbage/docs/routing.example.md: bundled 13-slot template must not include retired 'Hygiene' row")

with tempfile.TemporaryDirectory() as td:
    tmp = pathlib.Path(td).resolve()
    home_env = clean_git_env(drop=("XDG_CONFIG_HOME",), extra={"HOME": str(tmp / "home")})
    xdg_env = {**home_env, "XDG_CONFIG_HOME": str(tmp / "xdg")}
    tables = (tmp / "xdg/babbage/routing.md", tmp / "home/.config/babbage/routing.md")
    valid_table = _make_valid_table().replace("| inst |", "| acme-relay |")
    for t in tables: t.parent.mkdir(parents=True); t.write_text(valid_table, encoding="utf-8")
    tg = TmpGit(tmp / "repo", home_env); notes = tg.path / "notes.md"
    tg.commit("base", {"notes.md": "Clean.\n"})
    def _expect(label: str, env: dict[str, str], expected: list[str]) -> None:
        b = len(errors); check_local_routing(tg.path, env); got = errors[b:]; del errors[b:]
        if got != expected: errors.append(f"local routing self-check '{label}' expected {expected}, got {got}")
    for env, table in zip((xdg_env, home_env), tables):
        leak = lambda src: f"notes.md:1 ({src}): leaks local routing Instance ID from {table}"
        notes.write_text("Route via acme-relay.\n", encoding="utf-8"); tg.git("add", "notes.md")
        _expect(f"tracked leak via {table}", env, [leak("working-tree"), leak("staged")])
        notes.write_text("Clean.\n", encoding="utf-8")
        _expect(f"staged-only leak via {table}", env, [leak("staged")])
        tg.git("add", "notes.md")
    tg.git("config", "core.quotePath", "true")
    for name in ("route.py", "路由.py"):
        probe = tg.path / name
        probe.write_text("route = 'acme-relay'\n", encoding="utf-8")
        _expect(name, xdg_env, [f"{name}:1 (working-tree): leaks local routing Instance ID from {tables[0]}"])
        tg.git("add", name)
        probe.write_text("clean = True\n", encoding="utf-8")
        _expect(name, xdg_env, [f"{name}:1 (staged): leaks local routing Instance ID from {tables[0]}"])
        tg.git("rm", "-f", name)
    tables[0].write_text(valid_table + "| Hygiene | `hyg-private` | `hyg-gw/pool-h/model-h-1` | `high` | `{}` | `model-h` |\n", encoding="utf-8")
    notes.write_text("Clean.\n", encoding="utf-8"); tg.git("add", "notes.md")
    _expect("historical Hygiene row clean", xdg_env, [])
    notes.write_text("Old hyg-private.\n", encoding="utf-8")
    _expect("historical Hygiene leak", xdg_env, [f"notes.md:1 (working-tree): leaks local routing Instance ID from {tables[0]}"])
    notes.write_text("Clean.\n", encoding="utf-8")
    tables[0].write_text("".join(l for l in valid_table.splitlines(True) if not l.startswith("| Gate Runner |")), encoding="utf-8")
    _expect("broken table", xdg_env, [f"{tables[0]}: routing table mismatch (missing=['Gate Runner'])"])
    legacy_header = " | ".join(("岗位", "实例 ID", "模型 ID", "档位", "附加参数", "基座族"))
    tables[0].write_text(valid_table.replace(" | ".join(ROUTING_HEADER), legacy_header), encoding="utf-8")
    _expect("legacy header", xdg_env, [f"{tables[0]}: expected one routing table header: {' | '.join(ROUTING_HEADER)}"])
    for t in tables: t.unlink()
    notes.write_text(f"Route via acme-relay from {os.path.join('/home', 'alice')}.\n", encoding="utf-8")
    for env in (xdg_env, home_env): _expect("no table", env, ["notes.md:1 (working-tree): leaks local user home path"])

check_local_routing(root, dict(os.environ))
guide_text = all_md["babbage/docs/routing-guide.md"]
errors.extend(f"babbage/docs/routing-guide.md: missing slot '{s}'" for s in EXPECTED_ROUTING_SLOTS if s not in guide_text)
errors.extend(f"babbage/docs/routing-guide.md: missing optional slot row for '{s}'" for s in sorted(OPTIONAL_ROUTING_SLOTS) if not re.search(rf"(?m)^\|[ \t]*`{re.escape(s)}`(?:\s*\(optional\))?[ \t]*\|", guide_text))
for req_doc in (
    "babbage/docs/routing.md", "babbage/docs/routing-guide.md", "babbage/docs/dispatch-reference.md", "babbage/docs/handover.md",
    "babbage/docs/ticket-template.md", "babbage/docs/thread-titles.md", "babbage/docs/outbound.md", "babbage/docs/pr-budget.md",
    "babbage/docs/pr-ops.md", "babbage/docs/pr-ops-branches-recovery.md", "babbage/docs/pr-closeout.md", "babbage/docs/pr-closeout-exceptions.md",
    "babbage/docs/retro-reference.md", "babbage/docs/tickets-reference.md", "babbage-setup/root-doc-check.md",
):
    if not (root / req_doc).is_file(): errors.append(f"missing {req_doc}")
for req_link, target in (
    ("babbage/docs/routing.md", "routing-guide.md"), ("babbage/SKILL.md", "docs/dispatch-reference.md"),
    ("babbage/SKILL.md", "docs/pr-closeout.md"), ("babbage/docs/pr-ops.md", "pr-ops-branches-recovery.md"),
    ("babbage/docs/pr-closeout.md", "pr-closeout-exceptions.md"), ("babbage-retro/SKILL.md", "../babbage/docs/retro-reference.md"),
    ("babbage-tickets/SKILL.md", "../babbage/docs/tickets-reference.md"), ("babbage-setup/SKILL.md", "root-doc-check.md"),
):
    if target not in all_md.get(req_link, ""): errors.append(f"{req_link}: missing reference to {target}")

TRACKS_LINK = "../babbage/SKILL.md#1-tracks"
BUILTIN_TRACK_LABEL_RE = re.compile(r"(?i)(?<![A-Za-z0-9_-])track:(?:backend|frontend|visual)(?![A-Za-z0-9_-])")
console_skill_text, routing_text = all_md["babbage/SKILL.md"], all_md["babbage/docs/routing.md"]
tracks_m = re.search(_s(r"## 1\. Tracks"), console_skill_text)
if not tracks_m or len({m[0].lower() for m in BUILTIN_TRACK_LABEL_RE.finditer(tracks_m[0])}) < 3:
    errors.append("babbage/SKILL.md: section `## 1. Tracks` must map all three built-in Track labels")
TRACK_LABEL_DOCS = {f"{n}/SKILL.md" for n in SKILL_NAMES} | {"babbage-setup/root-doc-check.md"}
for rel in md_files:
    if rel not in TRACK_LABEL_DOCS and not rel.startswith("babbage/docs/"): continue
    txt = all_md[rel]
    for m in BUILTIN_TRACK_LABEL_RE.finditer(txt):
        if rel != "babbage/SKILL.md" or not tracks_m or not tracks_m.start() <= m.start() < tracks_m.end():
            errors.append(f"{rel}:{txt.count(chr(10), 0, m.start()) + 1}: built-in Track label `{m[0]}` belongs only in babbage/SKILL.md section 1")
for rel in ("babbage-tickets/SKILL.md", "babbage-setup/root-doc-check.md"):
    if TRACKS_LINK not in all_md.get(rel, ""): errors.append(f"{rel}: missing link to the Track label mapping ({TRACKS_LINK})")

BUILTIN_TRACKS = (("Backend", "【后端】"), ("Frontend", "【前端】"), ("Visual", "【视觉】"))
TRACKS_SEC_RE, LOOKUP_SEC_RE = _s(r"## 1\. Tracks"), _s(r"### Code Slot Lookup", r"^#{1,3} |\Z")
def check_builtin_track_prefixes(skill_text: str, routing_text: str) -> list[str]:
    errs: list[str] = []
    if not (ts := re.search(TRACKS_SEC_RE, skill_text)): errs.append("babbage/SKILL.md: missing section `## 1. Tracks`")
    else:
        items = [" ".join(b.split()) for b in re.split(r"\n(?=- )", ts[0])]
        for name, zh in BUILTIN_TRACKS:
            lbl, slot = f"track:{name.lower()}", f"Code: {name}"
            errs.extend(f"babbage/SKILL.md: `## 1. Tracks` missing built-in mapping `{p}` -> `{lbl}` / `{slot}`" for p in (f"[{name}]", zh) if not any(f"`{p}`" in it and f"`{lbl}`" in it and f"`{slot}`" in it for it in items))
    if not (ls := re.search(LOOKUP_SEC_RE, routing_text)): errs.append("babbage/docs/routing.md: missing section `### Code Slot Lookup`")
    else:
        rows = [c for _, c in routing_table_rows(ls[0]) if len(c) == 2 and not is_table_separator(c)]
        for name, zh in BUILTIN_TRACKS:
            errs.extend(f"babbage/docs/routing.md: Code Slot Lookup missing `{p}` -> `Code: {name}`" for p in (f"[{name}]", zh) if not any(f"`{p}`" in c[0] and c[1] == f"`Code: {name}`" for c in rows))
    return errs
_strip_from_section = lambda doc, sec_re, tok: re.sub(sec_re, lambda m: m[0].replace(tok, ""), doc, count=1)
errors.extend(check_builtin_track_prefixes(console_skill_text, routing_text))
for name, zh in BUILTIN_TRACKS:
    for pfx in (f"[{name}]", zh):
        if not check_builtin_track_prefixes(_strip_from_section(console_skill_text, TRACKS_SEC_RE, f"`{pfx}`"), routing_text):
            errors.append(f"built-in prefix self-check missed removal of `{pfx}` from babbage/SKILL.md")
        if not check_builtin_track_prefixes(console_skill_text, _strip_from_section(routing_text, LOOKUP_SEC_RE, f"`{pfx}`")):
            errors.append(f"built-in prefix self-check missed removal of `{pfx}` from babbage/docs/routing.md")

for section in re.split(r"(?m)^(?=## )", console_skill_text):
    in_ho = re.match(r"(?i)## .*hand\s*over", section)
    for sent in re.split(r"(?<=[.!?])\s+", " ".join(section.split())):
        if (in_ho or re.search(r"(?i)hand\s*over", sent)) and re.search(r"(?i)supersed|overrid|replac|precedence|instead of", sent):
            errors.append(f"babbage/SKILL.md: overrides Tower Handover instead of linking to it: {sent[:100]}")

THREAD_TITLE_SITES = (
    ("babbage/SKILL.md", "for Tower's direct subagents"), ("babbage/docs/dispatch-reference.md", "Pass `modelSelection`"),
    ("babbage/docs/roles/coder.md", "Use local `delegate_task` calls"), ("babbage/docs/roles/common-discipline.md", "Subagents started with `delegate_task`"),
    ("babbage/docs/handover.md", "Use local `t3_thread_launch`"), ("babbage/docs/pr-takeover.md", "use local `delegate_task`"),
    ("babbage/docs/pr-ops-branches-recovery.md", "Reuse the existing `Deep Exploration` slot"), ("babbage/docs/pr-ops-branches-recovery.md", "Run the final closeout gate"),
    ("babbage/docs/pr-closeout-exceptions.md", "Use local `delegate_task` with the `Deep Exploration`"), ("babbage-cleanup/SKILL.md", "Dispatch locally with `delegate_task`"),
    ("babbage-cleanup/SKILL.md", "Use `Sweeper Verifier` to recheck"), ("babbage-cleanup/SKILL.md", "Train with `t3_thread_launch`"), ("babbage-retro/SKILL.md", "Dispatch locally with `delegate_task`"),
)
for rel, marker in THREAD_TITLE_SITES:
    sites = [s for s in (" ".join(b.split()) for b in re.split(r"\n[ \t]*\n|\n(?=[ \t]*(?:[-*]|\d+\.)[ \t])", all_md[rel])) if marker in s]
    if not sites: errors.append(f"{rel}: launch action `{marker}` not found")
    errors.extend(f"{rel}: launch action `{marker}` must require a `title` linked to thread-titles.md" for s in sites if "`title`" not in s or "thread-titles.md)" not in s)

SINGLE_SOURCE_HEADINGS = (
    ("babbage/SKILL.md", r"User-Decision Boundary"),
    ("babbage/docs/thread-titles.md", r"Thread Titles"), ("babbage/docs/outbound.md", r"Model Names"),
    ("babbage/docs/outbound.md", r"Outbound Check"), ("babbage/docs/outbound.md", r"Source and History Outbound Scan"),
    ("babbage/docs/pr-budget.md", r"PR Budget"), ("babbage/docs/roles/sweeper-scan.md", r"Retention Cascade"),
    ("babbage/docs/dispatch-reference.md", r"HTML Card Rendering"), ("babbage/docs/dispatch-reference.md", r"Dispatch Concurrency"),
    ("babbage/docs/retro-reference.md", r"Trace Shard"), ("babbage/docs/retro-reference.md", r"Analysis Guardrails"),
    ("babbage/docs/roles/common-discipline.md", r"Optional Structured Output"),
)
OUTBOUND_HIT_BOILERPLATE_RE = re.compile(r"(?i)on a hit,\s*(?:write nothing|post nothing|do not commit)|writing nothing on a hit")
RETENTION_CASCADE_DUP_RE = re.compile(r"(?i)include its references\s+again|referenced by retained content|whenever a unit is retained")
for owner, hpat in SINGLE_SOURCE_HEADINGS:
    pat = re.compile(rf"(?m)^#{{1,6}}[ \t]+{hpat}\b")
    if not pat.search(all_md.get(owner, "")): errors.append(f"{owner}: missing single-source heading matching {pat.pattern}")
    errors.extend(f"{rel}: duplicates single-source section owned by {owner}" for rel in runtime_md_files if rel != owner and pat.search(all_md[rel]))
for rel in runtime_md_files:
    if rel != "babbage/docs/outbound.md" and OUTBOUND_HIT_BOILERPLATE_RE.search(all_md[rel]):
        errors.append(f"{rel}: duplicates outbound hit boilerplate (link to babbage/docs/outbound.md instead)")
    if rel != "babbage/docs/roles/sweeper-scan.md" and RETENTION_CASCADE_DUP_RE.search(all_md[rel]):
        errors.append(f"{rel}: duplicates retention cascade rules (link to sweeper-scan.md#retention-cascade instead)")
for rel in ("babbage-tickets/SKILL.md", "babbage-retro/SKILL.md"):
    flat = " ".join(all_md[rel].split())
    if "../babbage/docs/outbound.md)" not in flat or not re.search(r"outbound\.md\)[^.]*\btitle\b[^.]*\bbody\b", flat, re.I):
        errors.append(f"{rel}: must check each Ticket title and body under ../babbage/docs/outbound.md")

if "babbage/docs/ticket-template.md" in all_md:
    variant_secs, cur_v, in_f = {}, None, False
    for line in all_md["babbage/docs/ticket-template.md"].splitlines():
        if re.match(r"^[ \t]*`{3,}", line): in_f = not in_f
        elif not in_f and line.startswith("## "):
            cur_v = line[3:].strip()
            if cur_v in variant_secs: errors.append(f"babbage/docs/ticket-template.md: duplicate variant section '## {cur_v}'")
            variant_secs.setdefault(cur_v, []); continue
        if cur_v is not None: variant_secs[cur_v].append(line)
    for var, reqs, forbs, doc_reqs in (
        ("Code Train", ("Role instruction: Read <skill-dir>/docs/roles/coder.md first.", "Ticket:", "Base and Authorization:", "- Worktree Base:", "- PR Base:", "- Direct Test Evidence:", "## Scope", "- Allowed Files:", "- Required Reads:", "## Gates", "- Iteration Check:", "- Final Gate:", "## Isolated Resources", "## Subagent Models", "- Review Mode:", "- Review A:", "- Review B:", "- Gate Runner:"), ("Objective:", "Scan Base SHA:", "Code Ref:", "- Search Scope:", "## Questions", "## Execution", "- Hygiene:"), ("- Exclusions:", "- Investigation Scope:", "- Capture Evidence:", "- Visual Baseline:", "- PR-only brake:", "- Test-infra Ticket:")),
        ("Read-only Train", ("# Read-only |", "Role instruction: Read <skill-dir>/docs/roles/explorer.md first.", "Objective:", "## Scope", "- Search Scope:", "## Questions"), ("Ticket:", "Scan Base SHA:", "Code Ref:", "Base and Authorization:", "- Visual Baseline:", "## Gates", "## Isolated Resources", "## Subagent Models", "## Execution"), ()),
        ("Sweeper", ("# Sweep |", "Role instruction: Read <skill-dir>/docs/roles/sweeper-execute.md first.", "Scan Base SHA:", "Base and Authorization:", "- Worktree Base:", "- PR Base:", "- Direct Test Evidence:", "## Scope", "- Allowed Files:", "- Exclusions:", "## Gates", "- Final Gate:", "## Isolated Resources"), ("Ticket:", "Objective:", "Code Ref:", "- Iteration Check:", "- Required Reads:", "- Visual Baseline:", "## Subagent Models", "## Execution"), ()),
        ("Runner Train", ("# Run |", "Role instruction: Read <skill-dir>/docs/roles/runner.md first.", "Code Ref:", "## Execution", "- Run Authorization:", "- Artifact Storage:", "- Resource Lock:", "- Run Budget:", "- Abort Conditions:", "- Run Commands:", "- Pass Criteria:"), ("Ticket:", "Objective:", "Scan Base SHA:", "Base and Authorization:", "- PR Base:", "## Scope", "## Gates", "## Isolated Resources", "## Subagent Models"), ()),
    ):
        if var not in variant_secs: errors.append(f"babbage/docs/ticket-template.md: missing variant section '## {var}'"); continue
        body = "\n".join(variant_secs[var])
        fences = re.findall(r"(?m)^```\n(.*?)\n```$", body, re.S)
        if len(fences) != 1: errors.append(f"babbage/docs/ticket-template.md: '## {var}' must have exactly one fenced template block"); continue
        blk = fences[0]
        errors.extend(f"babbage/docs/ticket-template.md: '{var}' template missing '{r}'" for r in reqs if r not in blk)
        errors.extend(f"babbage/docs/ticket-template.md: '{var}' template must not include '{f}'" for f in forbs if f in blk)
        errors.extend(f"babbage/docs/ticket-template.md: '## {var}' missing documented field '{d}'" for d in doc_reqs if d not in body)
for rel, reqs in (
    ("babbage/SKILL.md", ("<skill-dir>/scripts/check-brief.py", "pre-dispatch-brief-check", "stop on failure", "verbatim")),
    ("babbage-cleanup/SKILL.md", ("<skill-dir>/scripts/check-brief.py", "pre-dispatch-brief-check", "stop on failure", "verbatim")),
    ("babbage/docs/dispatch-reference.md", ("## Pre-Dispatch Brief Check", "<skill-dir>/scripts/check-brief.py", "do not dispatch", "exact passing text verbatim")),
):
    flat = " ".join(all_md[rel].split())
    errors.extend(f"{rel}: pre-dispatch brief check contract missing `{tok}`" for tok in reqs if tok not in flat)

# Case-sensitive legacy identifier guard across tracked repository files (parts joined so this script stays clean).
LEGACY_NAME_PATTERN = (
    "tower" + "-(skill|console|setup|tickets|cleanup|retro)" + "|" + r"(^|[^A-Za-z0-9_])" + "TOWER" + "_" + "|" + r"\." + "tower" + "/" + "|" + "Tower" + " (Skill|Console|Setup|Tickets|Cleanup|Retro)"
)

def check_legacy_names(repo: pathlib.Path, env: dict[str, str]) -> None:
    proc = run_cmd(["git", "-C", str(repo), "-c", "core.quotepath=false", "grep", "-nIE", "-e", LEGACY_NAME_PATTERN], env=env)
    if proc.returncode not in (0, 1):
        errors.append(f"legacy identifier scan failed (rc={proc.returncode}): {proc.stderr.strip()}"); return
    for hit in proc.stdout.splitlines():
        rel_p, _, rest = hit.partition(":")
        errors.append(f"{rel_p}:{rest.partition(':')[0]}: legacy identifier matched")

with tempfile.TemporaryDirectory() as td:
    tmp_env = clean_git_env()
    tg = TmpGit(pathlib.Path(td).resolve() / "repo", tmp_env)
    preserved = "Tower, Tower-approved, Tower-dispatched, [Tower Handover], [Tower Closeout Approval], Tower Thread, Tower · repo · Gen 2, 0023-tower-engineering-autonomy.md, AUDIT_LARGE_TOWER_REVIEW.\n"
    (tg.path / "draft.txt").write_text("tower" + "-retro\n", encoding="utf-8")
    tg.commit("base", {"sample.md": preserved, "说明.md": "clean\n"})
    def _scan_tmp():
        b = len(errors); check_legacy_names(tg.path, tmp_env); got = errors[b:]; del errors[b:]; return got
    if got := _scan_tmp():
        errors.append(f"legacy identifier self-check flagged preserved role literals or untracked draft: {got}")
    for bad in ("tower" + "-skill", "tower" + "-console", "tower" + "-tickets", "tower" + "-cleanup", "tower" + "-retro", "TOWER" + "_EXTRA_SKILL_DIRS", "." + "tower/", *(f"{'Tower'} {s}" for s in ("Skill", "Console", "Setup", "Tickets", "Cleanup", "Retro"))):
        (tg.path / "sample.md").write_text(f"bad: {bad}\n", encoding="utf-8")
        if not _scan_tmp(): errors.append(f"legacy identifier self-check missed forbidden sample `{bad}`")
    (tg.path / "sample.md").write_text(preserved, encoding="utf-8")
    (tg.path / "说明.md").write_text("tower" + "-setup\n", encoding="utf-8")
    if not _scan_tmp(): errors.append("legacy identifier self-check missed non-ASCII tracked filename")
check_legacy_names(root, dict(os.environ))

# Core entry docs obey a non-increasing char-count ratchet: min(static ceiling, git-base len(text)).
ENTRY_CHAR_CAPS: dict[str, int] = {
    "babbage/SKILL.md": 11498, "babbage-setup/SKILL.md": 4243, "babbage-tickets/SKILL.md": 4426,
    "babbage-cleanup/SKILL.md": 5899, "babbage-retro/SKILL.md": 4382, "babbage/docs/roles/coder.md": 6120,
    "babbage/docs/roles/common-discipline.md": 3771, "babbage/docs/handover.md": 12535,
    "babbage/docs/pr-ops.md": 9328, "babbage/docs/pr-closeout.md": 9846,
}
if "babbage/docs/roles/coder-closeout.md" in ENTRY_CHAR_CAPS:
    errors.append("babbage/docs/roles/coder-closeout.md is an on-demand doc and must not have a static ENTRY_CHAR_CAPS ceiling")

def _git_rev_commit(repo: pathlib.Path, env: dict[str, str], rev: str) -> str | None:
    p = run_cmd(["git", "-C", str(repo), "rev-parse", "--verify", "--quiet", f"{rev}^{{commit}}"], env=env)
    return p.stdout.strip() if p.returncode == 0 and p.stdout.strip() else None

def resolve_ratchet_base(repo: pathlib.Path, env: dict[str, str]) -> tuple[str | None, str | None, str | None]:
    override, gh_base = env.get("BABBAGE_RATCHET_BASE", "").strip(), env.get("GITHUB_BASE_REF", "").strip()
    top = run_cmd(["git", "-C", str(repo), "rev-parse", "--show-toplevel"], env=env)
    in_git = top.returncode == 0 and bool(top.stdout.strip()) and pathlib.Path(top.stdout.strip()).resolve() == repo.resolve()
    if not in_git:
        return (None, None, f"entry-doc ratchet: BABBAGE_RATCHET_BASE={override!r} requires a Git repository") if override else (None, None, None)
    if gh_base:
        if sha := _git_rev_commit(repo, env, f"refs/remotes/origin/{gh_base}"): return sha, f"origin/{gh_base}", None
        return None, None, f"entry-doc ratchet: GITHUB_BASE_REF={gh_base!r} is set but origin/{gh_base} is missing (fetch the PR base ref before running check.sh)"
    if override:
        if sha := _git_rev_commit(repo, env, override): return sha, override, None
        return None, None, f"entry-doc ratchet: BABBAGE_RATCHET_BASE={override!r} does not resolve to a commit"
    sym = run_cmd(["git", "-C", str(repo), "symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"], env=env)
    if sym.returncode == 0 and (sym_ref := sym.stdout.strip()) and (sha := _git_rev_commit(repo, env, sym_ref)):
        return sha, sym_ref.removeprefix("refs/remotes/"), None
    if sha := _git_rev_commit(repo, env, "refs/remotes/origin/main"): return sha, "origin/main", None
    return None, None, None

def check_entry_char_ratchet(repo: pathlib.Path, env: dict[str, str], caps: dict[str, int] = ENTRY_CHAR_CAPS) -> list[str]:
    errs: list[str] = []
    base_sha, base_label, base_err = resolve_ratchet_base(repo, env)
    if base_err: errs.append(base_err)
    for rel, static_cap in caps.items():
        fp = repo / rel
        if not fp.is_file(): errs.append(f"{rel}: missing controlled entry doc"); continue
        cur_len, base_len = len(fp.read_text(encoding="utf-8")), None
        if base_sha is not None:
            blob = run_cmd(["git", "-C", str(repo), "cat-file", "blob", f"{base_sha}:{rel}"], env=env, encoding="utf-8")
            if blob.returncode == 0: base_len = len(blob.stdout)
        effective_cap, cap_source = (min(static_cap, base_len), f"static={static_cap}, {base_label}={base_len}") if base_len is not None else (static_cap, f"static={static_cap}, {'absent in ' + base_label if base_label else 'no git base'}")
        if cur_len > effective_cap:
            errs.append(f"{rel}: char count {cur_len} exceeds effective cap {effective_cap} ({cap_source}); entry docs must not grow — move low-frequency details to on-demand reference docs")
    return errs

with tempfile.TemporaryDirectory() as td:
    tmp, ratchet_env = pathlib.Path(td).resolve(), clean_git_env(drop=("GITHUB_BASE_REF", "BABBAGE_RATCHET_BASE"))
    def _expect_ratchet(label: str, target: pathlib.Path, env: dict[str, str], caps: dict[str, int], ok: bool, tokens: tuple[str, ...] = ()) -> None:
        got = check_entry_char_ratchet(target, env, caps)
        if (not got) != ok or any(tok not in "\n".join(got) for tok in tokens):
            errors.append(f"entry-doc ratchet self-check '{label}' unexpected: {got}")
    export_td = tmp / "export"; export_td.mkdir()
    (export_td / "entry.md").write_text("x" * 20, encoding="utf-8")
    _expect_ratchet("export static equal", export_td, ratchet_env, {"entry.md": 20}, True)
    (export_td / "entry.md").write_text("x" * 21, encoding="utf-8")
    _expect_ratchet("export static over", export_td, ratchet_env, {"entry.md": 20}, False, ("entry.md", "21", "effective cap 20", "no git base", "reference docs"))
    rg = TmpGit(tmp / "repo", ratchet_env)
    c1 = rg.commit("initial", {"entry.md": "x" * 20}); entry_file = rg.path / "entry.md"
    _expect_ratchet("no-remote static equal", rg.path, ratchet_env, {"entry.md": 20}, True)
    entry_file.write_text("x" * 21, encoding="utf-8")
    _expect_ratchet("no-remote static over", rg.path, ratchet_env, {"entry.md": 20}, False, ("entry.md", "21", "effective cap 20", "no git base", "reference docs"))
    entry_file.write_text("x" * 20, encoding="utf-8")
    rg.git("update-ref", "refs/remotes/origin/main", c1); rg.git("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
    _expect_ratchet("equal to base", rg.path, ratchet_env, {"entry.md": 20}, True)
    c2 = rg.commit("shorten", {"entry.md": "x" * 15})
    _expect_ratchet("shorter than base", rg.path, ratchet_env, {"entry.md": 20}, True)
    rg.git("update-ref", "refs/remotes/origin/main", c2)
    _expect_ratchet("equal to shorter base", rg.path, ratchet_env, {"entry.md": 20}, True)
    entry_file.write_text("x" * 16, encoding="utf-8")
    _expect_ratchet("plus-one after shorter merge", rg.path, ratchet_env, {"entry.md": 20}, False, ("entry.md", "16", "effective cap 15", "origin/main=15", "reference docs"))
    _expect_ratchet("same PR raises static cap", rg.path, ratchet_env, {"entry.md": 999}, False, ("entry.md", "16", "effective cap 15", "static=999", "origin/main=15", "reference docs"))
    rg.git("update-ref", "refs/remotes/origin/main", c1); rg.git("update-ref", "refs/remotes/origin/release", c2)
    _expect_ratchet("GITHUB_BASE_REF overrides BABBAGE_RATCHET_BASE and origin/HEAD", rg.path, {**ratchet_env, "GITHUB_BASE_REF": "release", "BABBAGE_RATCHET_BASE": c1}, {"entry.md": 999}, False, ("effective cap 15", "origin/release=15"))
    _expect_ratchet("BABBAGE_RATCHET_BASE overrides origin/HEAD", rg.path, {**ratchet_env, "BABBAGE_RATCHET_BASE": c2}, {"entry.md": 999}, False, ("effective cap 15", f"{c2}=15"))
    _expect_ratchet("missing GITHUB_BASE_REF remote fails", rg.path, {**ratchet_env, "GITHUB_BASE_REF": "missing"}, {"entry.md": 999}, False, ("GITHUB_BASE_REF", "origin/missing"))
    _expect_ratchet("invalid BABBAGE_RATCHET_BASE fails", rg.path, {**ratchet_env, "BABBAGE_RATCHET_BASE": "no-such-commit"}, {"entry.md": 999}, False, ("BABBAGE_RATCHET_BASE", "no-such-commit"))

errors.extend(check_entry_char_ratchet(root, dict(os.environ)))

if errors:
    for err in errors:
        print(f"FAIL: {err}", file=sys.stderr)
    sys.exit(1)

print(f"Checked {len(md_files)} markdown files, {checked_refs} internal path refs")
print("\n".join(size_summary))
print("ALL CHECKS PASSED")
PY
