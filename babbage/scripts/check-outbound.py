#!/usr/bin/env python3
# Usage: check-outbound.py [file] | check-outbound.py [--repo <path>] --diff <base> [head]
# Exits nonzero on any hit and masks every value (64 on usage errors, 65 on git errors).
from __future__ import annotations
import argparse, getpass, ipaddress, os, pathlib, re, socket, subprocess, sys

class OutboundArgParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        self.print_usage(sys.stderr); sys.stderr.write(f"error: {message}\n"); sys.exit(64)

ap = OutboundArgParser(prog="check-outbound.py", usage="check-outbound.py [file] | check-outbound.py [--repo <path>] --diff <base> [head]", allow_abbrev=False)
ap.add_argument("--diff", nargs="+", metavar="REF"); ap.add_argument("--repo", default=None); ap.add_argument("file", nargs="?")
ns = ap.parse_args()
if ns.diff is not None:
    if ns.file is not None: ap.error("--diff cannot be combined with a file argument")
    if len(ns.diff) > 2: ap.error("--diff expects <base> [head]")
elif ns.repo is not None: ap.error("--repo requires --diff")

table = pathlib.Path(os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config"), "babbage", "routing.md")
try:
    data = None if ns.diff is not None else (pathlib.Path(ns.file).read_bytes() if ns.file else sys.stdin.buffer.read())
    try: routing = table.read_text(encoding="utf-8", errors="replace")
    except FileNotFoundError: routing = ""
except OSError as exc:
    sys.exit(f"check-outbound.py: cannot read input or routing table: {exc.strerror}")

PRIVATE_NETS = [ipaddress.ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10")]
CIDR_SUFFIX_RE = re.compile(r"/(\d{1,2})(?![\w./-])")
HUNK_RE = re.compile(r"^(@{2,}) (?:-\d+(?:,\d+)? )+\+(\d+)(?:,\d+)? \1(?: |$)")
EXEMPTIBLE, PUBLIC_DRIVERS = {"private-ip", "local-host"}, {"codex", "claudeagent", "antigravity", "openrouter"}
EXEMPT_RE = re.compile(r"(?<![\w-])outbound-ok:[ \t]*([A-Za-z0-9_-]+(?:[ \t]*[,|][ \t]*[A-Za-z0-9_-]+)*)")
T3_QID = r"""(?P<q>["'`])(?P<v>(?=[A-Za-z0-9:._-]*\d)[A-Za-z0-9:._-]{6,})(?P=q)"""
T3_KEY_EOL, LEAD_DIFF = re.compile(r"""(?<![\w-])(?i:threadId)["'`]?\s*[:=]\s*$"""), re.compile(r"\s*" + T3_QID)

def keep_private_ip(line: str, start: int, end: int, skip_cidr: bool = False) -> bool:
    val = line[start:end]
    try:
        if not any(ipaddress.ip_address(val) in net for net in PRIVATE_NETS): return False
    except ValueError: return False
    if skip_cidr and (cidr := CIDR_SUFFIX_RE.match(line, end)) and int(cidr.group(1)) < 32:
        try: ipaddress.ip_network(f"{val}/{cidr.group(1)}", strict=True); return False
        except ValueError: pass
    return True

def source_home_rule():
    raw_home = os.environ.get("HOME", "").strip() or os.path.expanduser("~")
    homes = list(dict.fromkeys(c for c in ((os.path.normpath(raw_home), os.path.realpath(raw_home)) if raw_home and raw_home != "~" else ()) if c and c != "/"))
    users = {v for k in ("USER", "LOGNAME") if (v := os.environ.get(k, "").strip())}
    if not users:
        try: users.add(getpass.getuser())
        except (OSError, KeyError): pass
    users.update(m.group(1) for h in homes if (m := re.match(r"^/(?:Users|home)/([^/]+)$", h, re.I)))
    parts = [rf"(?<![\w.-]){re.escape(h)}(?![\w.-])" for h in sorted(homes, key=len, reverse=True)]
    for u in sorted(users, key=len, reverse=True):
        parts += [rf"(?<![\w.-])/(?:Users|home)/{re.escape(u)}(?![\w.-])", rf"(?<![\w.-])[A-Za-z]:\\Users\\{re.escape(u)}(?![\w.-])"]
    return [("home-path", re.compile("|".join(parts), re.I), None)] if parts else []

def source_local_host_rule():
    raw = socket.gethostname().strip().rstrip(".")
    labels = list(dict.fromkeys(c for c in (raw[:-6] if raw.lower().endswith(".local") else "", raw.split(".", 1)[0]) if c))
    if not labels: return []
    return [("local-host", re.compile("|".join(rf"(?<![\w.-]){re.escape(lb)}\.local(?![\w-]|\.\w)" for lb in sorted(labels, key=len, reverse=True)), re.I), None)]

def build_rules(diff_mode: bool):
    th = r"/(?:private/tmp/[.-]*\w|(?:private/)?var/folders/[.-]*\w[\w.-]*/)" if diff_mode else r"/(?:private/)?(?:tmp/[.-]*\w|var/folders/[.-]*\w[\w.-]*/)"
    temp_re = re.compile(r'(?<=")' + th + r'[^"]*|(?<=\')' + th + r"[^']*|(?<=`)" + th + r"[^`]*|(?<=<)" + th + r"[^>]*|(?<![\w.-])" + th + r"(?:\\ |[^\s\"'`,;)}\]<>])*")
    rules = [
        *(source_home_rule() if diff_mode else [("home-path", re.compile(r"(?<![\w.-])/(?:Users|home)/\w[\w.-]*"), None)]),
        ("temp-path", temp_re, None),
        ("config-dir", re.compile(r"(?:\$\{?HOME\}?|~)/\.(?:ssh|aws|gnupg|kube|t3|codex|claude|gemini|cursor)(?![\w-])"), None),
        ("t3-thread", re.compile(r"t3-" r"thread://\S*|(?<![\w-])(?:mcp:launch|(?:thread:)?delegated-task):[\w.:-]+"), None),
        ("private-ip", re.compile(r"(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?!\w|\.\d)"), lambda l, s, e: keep_private_ip(l, s, e, skip_cidr=diff_mode)),
        *([("t3-thread", re.compile(r"""(?<![\w-])(?i:threadId)["'`]?\s*[:=]\s*""" + T3_QID), None), *source_local_host_rule()] if diff_mode else [
            ("t3-thread", re.compile(r"(?i:threadId)[\"'`]?\s*[:=]\s*[\"'`]?(?P<v>[^\s\"'`,;)}\]<>]+|$)"), None),
            ("local-host", re.compile(r"(?<![\w.-])[A-Za-z0-9][\w.-]*(?i:\.local)(?![\w-]|\.\w)"), None),
            ("gate-output", re.compile(
                r"^[ \t>]*\[(?:TRIAL-)?PR-BUDGET\](?=.*\bVERDICT=\w[\w-]*)(?=.*\bSCORE_CAP=\d+/10\b).*"
                r"|(?:\[(?:TRIAL-)?PR-BUDGET\][ \t]+)?\bVERDICT=\w[\w-]*[ \t]+SCORE_CAP=\d+/10\b"
                r"|\bSCOPE_AUDIT[ \t]+VERDICT=(?:PASS|FAIL)\b(?=.*\bchecked=\d+\b)(?=.*\bout_of_scope=\d+\b)(?=.*\bexcluded=\d+\b).*", re.ASCII), None),
        ]),
        ("token", re.compile(
            r"(?<![\w-])(?:gh[pos]_|github_pat_)\w+|(?<![\w-])sk-[\w-]{20,}"
            r"|(?<![A-Za-z0-9])AKIA[0-9A-Z]{16}(?![A-Za-z0-9])|(?<![\w-])xox[abp]-[\w-]+"
            r"|-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----"), None),
    ]
    for row in routing.splitlines():
        cells = [c.strip().strip("`").strip() for c in re.split(r"(?<!\\)\|", row.strip().strip("|"))]
        if not row.lstrip().startswith("|") or len(cells) != 6 or cells[0] == "Slot" or set(cells[0]) <= set(":-"): continue
        for cat, val in ([("routing-instance", cells[1])] if not diff_mode else []) + [("routing-channel", cells[2].rpartition("/")[0])]:
            if re.search(r"\w", val) and not (cat == "routing-instance" and val.lower() in PUBLIC_DRIVERS):
                rules.append((cat, re.compile(rf"(?<![\w.-]){re.escape(val)}(?![\w-])", re.I), None))
    return rules

def scan_line(line, rules, pending, allow_exempt, lead_re=re.compile(r"\s*[\"'`]?(?P<v>[^\s\"'`,;)}\]<>]+)")):
    found = [(*lead.span("v"), "t3-thread")] if pending and (lead := lead_re.match(line)) else []
    for cat, rule, keep in rules:
        for m in rule.finditer(line):
            s, e = m.span("v") if rule.groupindex else m.span()
            if keep is None or keep(line, s, e): found.append((s, e, cat))
    next_pending, unique = any(s == e for s, e, _ in found), sorted(set(found))
    exempt_cats = {t for m in EXEMPT_RE.finditer(line) for t in re.split(r"[ \t]*[,|][ \t]*", m.group(1)) if t in EXEMPTIBLE} if allow_exempt and unique else set()
    kept = [it for it in unique if it[2] not in exempt_cats]
    if not kept: return [], len(unique), line, next_pending
    masked, pos = "", 0
    for s, e, _ in unique:
        if s >= pos: masked += line[pos:s] + "[masked]"
        pos = max(pos, e)
    return kept, len(unique) - len(kept), masked + line[pos:], next_pending

def fail_git(msg: str) -> None: sys.stderr.write(f"check-outbound.py: {msg}\n"); sys.exit(65)
def git_bytes(repo: str, *args: str, op: str) -> bytes:
    p = subprocess.run(["git", "-C", repo, *args], capture_output=True)
    if p.returncode != 0: fail_git(f"{op} failed (exit {p.returncode})")
    return p.stdout

def unquote_git_path(raw: str) -> str | None:
    if raw == "/dev/null": return None
    raw = raw[:-1] if raw.endswith("\t") else raw
    if len(raw) >= 2 and raw[0] == '"' == raw[-1]:
        esc = {"a": b"\a", "b": b"\b", "t": b"\t", "n": b"\n", "v": b"\v", "f": b"\f", "r": b"\r", '"': b'"', "\\": b"\\"}
        raw = re.sub(rb'\\([abtnvfr"\\]|[0-7]{3})', lambda m: esc[m.group(1).decode()] if len(m.group(1)) == 1 else bytes([int(m.group(1), 8)]), raw[1:-1].encode("utf-8")).decode("utf-8", "replace")
    return raw[2:] if raw.startswith("b/") else raw

def scan_path(rel_path: str, rules):
    kept, _, masked, _ = scan_line("/" + rel_path.lstrip("/"), rules, False, allow_exempt=False)
    return (kept, masked[1:] if masked.startswith("/") else masked) if kept else ([], rel_path)

def scan_diff(repo: str, base_ref: str, head_ref: str, rules):
    base_sha = git_bytes(repo, "rev-parse", "--verify", "--end-of-options", f"{base_ref}^{{commit}}", op="git rev-parse base").decode("utf-8", "replace").strip()
    head_sha = git_bytes(repo, "rev-parse", "--verify", "--end-of-options", f"{head_ref}^{{commit}}", op="git rev-parse head").decode("utf-8", "replace").strip()
    mb = subprocess.run(["git", "-C", repo, "merge-base", "--all", base_sha, head_sha], capture_output=True)
    if mb.returncode == 1: fail_git("no common ancestor; pass an explicit base commit")
    if mb.returncode != 0: fail_git(f"git merge-base failed (exit {mb.returncode})")
    ancestors = [ln.strip() for ln in mb.stdout.decode("utf-8", "replace").splitlines() if ln.strip()]
    if len(ancestors) != 1: fail_git(f"expected one merge-base, found {len(ancestors)}; pass an explicit base commit")
    commits = git_bytes(repo, "rev-list", "--reverse", f"{ancestors[0]}..{head_sha}", op="git rev-list").decode("utf-8", "replace").split()
    hits, exempted, path_cache = [], 0, {}
    dt_base = ("-c", "core.quotepath=false", "diff-tree", "--no-commit-id", "--root", "-r", "--no-renames", "--cc")
    for commit in commits:
        for raw_p in git_bytes(repo, *dt_base, "--diff-filter=A", "--name-only", "-z", commit, op="git diff-tree").split(b"\x00"):
            if raw_p:
                rel_path = raw_p.decode("utf-8", "replace")
                kept, display = scan_path(rel_path, rules); path_cache[rel_path] = display
                hits.extend(f"{cat}:{display}:0: {display}" for _, _, cat in kept)
        patch = git_bytes(repo, *dt_base, "--no-ext-diff", "--no-textconv", "-U1", "-p", commit, op="git diff-tree")
        in_hunk, cur_path, cur_display, new_ln, plen, pend = False, None, None, 0, 1, False
        for raw_line in patch.decode("utf-8", "replace").split("\n"):
            line = raw_line.rstrip("\r")
            if line.startswith(("diff --git ", "diff --cc ", "diff --combined ")):
                in_hunk, cur_path, cur_display, pend = False, None, None, False
            elif hm := HUNK_RE.match(line):
                in_hunk, plen, new_ln, pend = True, len(hm.group(1)) - 1, int(hm.group(2)), False
            elif not in_hunk:
                if line.startswith("+++ "):
                    cur_path = unquote_git_path(line[4:])
                    cur_display = path_cache.setdefault(cur_path, scan_path(cur_path, rules)[1]) if cur_path else None
            elif line.startswith("\\") or len(line) < plen: continue
            elif line[:plen] == "+" * plen:
                text = line[plen:]
                if cur_path is not None:
                    kept, ex, masked, _ = scan_line(text, rules, pend, allow_exempt=True, lead_re=LEAD_DIFF)
                    exempted += ex; hits.extend(f"{cat}:{cur_display}:{new_ln}: {masked.strip()}" for _, _, cat in kept)
                pend, new_ln = bool(T3_KEY_EOL.search(text)), new_ln + 1
            elif "-" not in line[:plen]:
                pend, new_ln = bool(T3_KEY_EOL.search(line[plen:])), new_ln + 1
    return hits, exempted

rules = build_rules(diff_mode=ns.diff is not None)
if ns.diff is not None:
    hits, exempted = scan_diff(ns.repo or ".", ns.diff[0], ns.diff[1] if len(ns.diff) == 2 else "HEAD", rules)
    summary = f"FAIL: {len(hits)} hit(s), {exempted} exempted; send nothing" if hits else f"PASS ({exempted} exempted)"
else:
    hits, pending = [], False
    for line_no, raw_line in enumerate(data.decode("utf-8", "replace").split("\n"), 1):
        kept, _, masked, pending = scan_line(raw_line.rstrip("\r"), rules, pending, allow_exempt=False)
        hits.extend(f"{cat}:{line_no}: {masked.strip()}" for _, _, cat in kept)
    summary = f"FAIL: {len(hits)} hit(s); send nothing" if hits else "PASS"
print("\n".join(hits + [summary]))
sys.exit(1 if hits else 0)
