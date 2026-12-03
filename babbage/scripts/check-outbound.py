#!/usr/bin/env python3
# Usage: check-outbound.py [file] | check-outbound.py [--repo <path>] --diff <base> [head]
# Exits nonzero on any hit and masks every value (64 on usage errors, 65 on git errors).
from __future__ import annotations
import argparse, getpass, ipaddress, os, pathlib, re, socket, subprocess, sys

class OutboundArgParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        self.print_usage(sys.stderr)
        sys.stderr.write(f"error: {message}\n")
        sys.exit(64)

ap = OutboundArgParser(
    prog="check-outbound.py",
    usage="check-outbound.py [file] | check-outbound.py [--repo <path>] --diff <base> [head]",
    allow_abbrev=False,
)
ap.add_argument("--diff", nargs="+", metavar="REF")
ap.add_argument("--repo", default=None)
ap.add_argument("file", nargs="?")
ns = ap.parse_args()
if ns.diff is not None:
    if ns.file is not None:
        ap.error("--diff cannot be combined with a file argument")
    if len(ns.diff) > 2:
        ap.error("--diff expects <base> [head]")
elif ns.repo is not None:
    ap.error("--repo requires --diff")

config_home = os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.path.expanduser("~"), ".config")
table = pathlib.Path(config_home, "babbage", "routing.md")
try:
    data = None if ns.diff is not None else (pathlib.Path(ns.file).read_bytes() if ns.file else sys.stdin.buffer.read())
    try:
        routing = table.read_text(encoding="utf-8", errors="replace")
    except FileNotFoundError:
        routing = ""
except OSError as exc:
    sys.exit(f"check-outbound.py: cannot read input or routing table: {exc.strerror}")

PRIVATE_NETS = [ipaddress.ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "100.64.0.0/10")]
CIDR_SUFFIX_RE = re.compile(r"/(\d{1,2})(?![\w./-])")
HUNK_RE = re.compile(r"^(@{2,}) (?:-\d+(?:,\d+)? )+\+(\d+)(?:,\d+)? \1(?: |$)")
EXEMPTIBLE = {"private-ip", "local-host"}
EXEMPT_RE = re.compile(r"(?<![\w-])outbound-ok:[ \t]*([A-Za-z0-9_-]+(?:[ \t]*[,|][ \t]*[A-Za-z0-9_-]+)*)")
T3_QID = r"""(?P<q>["'`])(?P<v>(?=[A-Za-z0-9:._-]*\d)[A-Za-z0-9:._-]{6,})(?P=q)"""
T3_KEY_EOL, LEAD_DIFF = re.compile(r"""(?<![\w-])(?i:threadId)["'`]?\s*[:=]\s*$"""), re.compile(r"\s*" + T3_QID)
PUBLIC_DRIVERS = {"codex", "claudeagent", "antigravity", "openrouter"}

def keep_private_ip(line: str, start: int, end: int, skip_cidr: bool = False) -> bool:
    value = line[start:end]
    try:
        if not any(ipaddress.ip_address(value) in net for net in PRIVATE_NETS):
            return False
    except ValueError:
        return False
    if skip_cidr and (cidr := CIDR_SUFFIX_RE.match(line, end)) and int(cidr.group(1)) < 32:
        try:
            ipaddress.ip_network(f"{value}/{cidr.group(1)}", strict=True)
            return False
        except ValueError:
            pass
    return True

def temp_path_re(head: str) -> re.Pattern[str]:
    return re.compile(
        r'(?<=")' + head + r'[^"]*'
        r"|(?<=')" + head + r"[^']*"
        r"|(?<=`)" + head + r"[^`]*"
        r"|(?<=<)" + head + r"[^>]*"
        r"|(?<![\w.-])" + head + r"(?:\\ |[^\s\"'`,;)}\]<>])*"
    )

def source_home_rule() -> list[tuple[str, re.Pattern[str], object]]:
    raw_home = os.environ.get("HOME", "").strip() or os.path.expanduser("~")
    homes = list(dict.fromkeys(
        c for c in ((os.path.normpath(raw_home), os.path.realpath(raw_home)) if raw_home and raw_home != "~" else ())
        if c and c != "/"
    ))
    users = {v for k in ("USER", "LOGNAME") if (v := os.environ.get(k, "").strip())}
    if not users:
        try:
            users.add(getpass.getuser())
        except (OSError, KeyError):
            pass
    for h in homes:
        if m := re.match(r"^/(?:Users|home)/([^/]+)$", h, re.I):
            users.add(m.group(1))
    parts = [rf"(?<![\w.-]){re.escape(h)}(?![\w.-])" for h in sorted(homes, key=len, reverse=True)]
    for u in sorted(users, key=len, reverse=True):
        parts += [rf"(?<![\w.-])/(?:Users|home)/{re.escape(u)}(?![\w.-])",
                  rf"(?<![\w.-])[A-Za-z]:\\Users\\{re.escape(u)}(?![\w.-])"]
    return [("home-path", re.compile("|".join(parts), re.I), None)] if parts else []

def source_local_host_rule() -> list[tuple[str, re.Pattern[str], object]]:
    raw = socket.gethostname().strip().rstrip(".")
    base = raw[:-6] if raw.lower().endswith(".local") else ""
    labels = list(dict.fromkeys(c for c in (base, raw.split(".", 1)[0]) if c))
    if not labels:
        return []
    pat = "|".join(rf"(?<![\w.-]){re.escape(lb)}\.local(?![\w-]|\.\w)" for lb in sorted(labels, key=len, reverse=True))
    return [("local-host", re.compile(pat, re.I), None)]

def build_rules(diff_mode: bool) -> list[tuple[str, re.Pattern[str], object]]:
    temp_head = (r"/(?:private/tmp/[.-]*\w|(?:private/)?var/folders/[.-]*\w[\w.-]*/)" if diff_mode
                 else r"/(?:private/)?(?:tmp/[.-]*\w|var/folders/[.-]*\w[\w.-]*/)")
    rules: list[tuple[str, re.Pattern[str], object]] = [
        *(source_home_rule() if diff_mode
          else [("home-path", re.compile(r"(?<![\w.-])/(?:Users|home)/\w[\w.-]*"), None)]),
        ("temp-path", temp_path_re(temp_head), None),
        ("config-dir", re.compile(
            r"(?:\$\{?HOME\}?|~)/\.(?:ssh|aws|gnupg|kube|t3|codex|claude|gemini|cursor)(?![\w-])"), None),
        ("t3-thread", re.compile(
            r"t3-" r"thread://\S*|(?<![\w-])(?:mcp:launch|(?:thread:)?delegated-task):[\w.:-]+"), None),
        ("private-ip", re.compile(r"(?<![\w.])(?:\d{1,3}\.){3}\d{1,3}(?!\w|\.\d)"),
         (lambda l, s, e: keep_private_ip(l, s, e, skip_cidr=diff_mode))),
        *([("t3-thread", re.compile(r"""(?<![\w-])(?i:threadId)["'`]?\s*[:=]\s*""" + T3_QID), None),
           *source_local_host_rule()] if diff_mode else [
            ("t3-thread", re.compile(r"(?i:threadId)[\"'`]?\s*[:=]\s*[\"'`]?(?P<v>[^\s\"'`,;)}\]<>]+|$)"), None),
            ("local-host", re.compile(r"(?<![\w.-])[A-Za-z0-9][\w.-]*(?i:\.local)(?![\w-]|\.\w)"), None),
            ("gate-output", re.compile(
                r"^[ \t>]*\[(?:TRIAL-)?PR-BUDGET\](?=.*\bVERDICT=\w[\w-]*)(?=.*\bSCORE_CAP=\d+/10\b).*"
                r"|(?:\[(?:TRIAL-)?PR-BUDGET\][ \t]+)?\bVERDICT=\w[\w-]*[ \t]+SCORE_CAP=\d+/10\b", re.ASCII,
            ), None),
        ]),
        ("token", re.compile(
            r"(?<![\w-])(?:gh[pos]_|github_pat_)\w+|(?<![\w-])sk-[\w-]{20,}"
            r"|(?<![A-Za-z0-9])AKIA[0-9A-Z]{16}(?![A-Za-z0-9])|(?<![\w-])xox[abp]-[\w-]+"
            r"|-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----"
        ), None),
    ]
    for row in routing.splitlines():
        cells = [c.strip().strip("`").strip() for c in re.split(r"(?<!\\)\|", row.strip().strip("|"))]
        if not row.lstrip().startswith("|") or len(cells) != 6 or cells[0] == "Slot" or set(cells[0]) <= set(":-"):
            continue
        # Placeholder cells such as an em dash hold no word character.
        pairs = [("routing-channel", cells[2].rpartition("/")[0])]
        if not diff_mode:
            pairs.insert(0, ("routing-instance", cells[1]))
        for category, value in pairs:
            if re.search(r"\w", value) and not (category == "routing-instance" and value.lower() in PUBLIC_DRIVERS):
                rules.append((category, re.compile(rf"(?<![\w.-]){re.escape(value)}(?![\w-])", re.I), None))
    return rules

def scan_line(line, rules, pending, allow_exempt, lead_re=re.compile(r"\s*[\"'`]?(?P<v>[^\s\"'`,;)}\]<>]+)")):
    found = []
    # A threadId key that ended the previous line takes its value from the start of this one.
    if pending and (lead := lead_re.match(line)):
        found.append((*lead.span("v"), "t3-thread"))
    for category, rule, keep in rules:
        for m in rule.finditer(line):
            start, end = m.span("v") if rule.groupindex else m.span()
            if keep is None or keep(line, start, end):
                found.append((start, end, category))
    next_pending = any(start == end for start, end, _ in found)
    unique = sorted(set(found))
    exempt_cats = {
        tok for m in EXEMPT_RE.finditer(line)
        for tok in re.split(r"[ \t]*[,|][ \t]*", m.group(1)) if tok in EXEMPTIBLE
    } if allow_exempt and unique else set()
    kept = [item for item in unique if item[2] not in exempt_cats]
    exempted = len(unique) - len(kept)
    if not kept:
        return [], exempted, line, next_pending
    masked, pos = "", 0
    for start, end, _ in unique:
        if start >= pos:
            masked += line[pos:start] + "[masked]"
        pos = max(pos, end)
    return kept, exempted, masked + line[pos:], next_pending

def fail_git(message: str) -> None:
    sys.stderr.write(f"check-outbound.py: {message}\n")
    sys.exit(65)

def git_bytes(repo: str, *args: str, op: str) -> bytes:
    p = subprocess.run(["git", "-C", repo, *args], capture_output=True)
    if p.returncode != 0:
        fail_git(f"{op} failed (exit {p.returncode})")
    return p.stdout

def unquote_git_path(raw: str) -> str | None:
    if raw == "/dev/null":
        return None
    raw = raw[:-1] if raw.endswith("\t") else raw
    if len(raw) >= 2 and raw[0] == '"' == raw[-1]:
        esc = {"a": b"\a", "b": b"\b", "t": b"\t", "n": b"\n", "v": b"\v",
               "f": b"\f", "r": b"\r", '"': b'"', "\\": b"\\"}
        raw = re.sub(
            rb'\\([abtnvfr"\\]|[0-7]{3})',
            lambda m: esc[m.group(1).decode()] if len(m.group(1)) == 1 else bytes([int(m.group(1), 8)]),
            raw[1:-1].encode("utf-8"),
        ).decode("utf-8", "replace")
    return raw[2:] if raw.startswith("b/") else raw

def scan_path(rel_path: str, rules) -> tuple[list[tuple[int, int, str]], str]:
    kept, _, masked, _ = scan_line("/" + rel_path.lstrip("/"), rules, False, allow_exempt=False)
    return (kept, masked[1:] if masked.startswith("/") else masked) if kept else ([], rel_path)

def scan_diff(repo: str, base_ref: str, head_ref: str, rules) -> tuple[list[str], int]:
    base_sha = git_bytes(repo, "rev-parse", "--verify", "--end-of-options", f"{base_ref}^{{commit}}",
                         op="git rev-parse base").decode("utf-8", "replace").strip()
    head_sha = git_bytes(repo, "rev-parse", "--verify", "--end-of-options", f"{head_ref}^{{commit}}",
                         op="git rev-parse head").decode("utf-8", "replace").strip()
    mb = subprocess.run(["git", "-C", repo, "merge-base", "--all", base_sha, head_sha], capture_output=True)
    if mb.returncode == 1:
        fail_git("no common ancestor; pass an explicit base commit")
    if mb.returncode != 0:
        fail_git(f"git merge-base failed (exit {mb.returncode})")
    ancestors = [ln.strip() for ln in mb.stdout.decode("utf-8", "replace").splitlines() if ln.strip()]
    if len(ancestors) != 1:
        fail_git(f"expected one merge-base, found {len(ancestors)}; pass an explicit base commit")
    rev_out = git_bytes(repo, "rev-list", "--reverse", f"{ancestors[0]}..{head_sha}", op="git rev-list")
    commits = [c for c in rev_out.decode("utf-8", "replace").split() if c]
    hits, exempted, path_cache = [], 0, {}
    dt_base = ("-c", "core.quotepath=false", "diff-tree", "--no-commit-id", "--root", "-r", "--no-renames", "--cc")
    for commit in commits:
        added = git_bytes(repo, *dt_base, "--diff-filter=A", "--name-only", "-z", commit, op="git diff-tree")
        for raw_p in added.split(b"\x00"):
            if raw_p:
                rel_path = raw_p.decode("utf-8", "replace")
                kept, display = scan_path(rel_path, rules)
                path_cache[rel_path] = display
                hits.extend(f"{cat}:{display}:0: {display}" for _, _, cat in kept)
        patch = git_bytes(repo, *dt_base, "--no-ext-diff", "--no-textconv", "-U1", "-p", commit, op="git diff-tree")
        in_hunk, cur_path, cur_display, new_ln, prefix_len, pend = False, None, None, 0, 1, False
        for raw_line in patch.decode("utf-8", "replace").split("\n"):
            line = raw_line.rstrip("\r")
            if line.startswith(("diff --git ", "diff --cc ", "diff --combined ")):
                in_hunk, cur_path, cur_display, pend = False, None, None, False
            elif hm := HUNK_RE.match(line):
                in_hunk, prefix_len, new_ln, pend = True, len(hm.group(1)) - 1, int(hm.group(2)), False
            elif not in_hunk:
                if line.startswith("+++ "):
                    cur_path = unquote_git_path(line[4:])
                    cur_display = path_cache.setdefault(cur_path, scan_path(cur_path, rules)[1]) if cur_path else None
            elif line.startswith("\\") or len(line) < prefix_len:
                continue
            elif line[:prefix_len] == "+" * prefix_len:
                text = line[prefix_len:]
                if cur_path is not None:
                    kept, ex, masked, _ = scan_line(text, rules, pend, allow_exempt=True, lead_re=LEAD_DIFF)
                    exempted += ex
                    hits.extend(f"{cat}:{cur_display}:{new_ln}: {masked.strip()}" for _, _, cat in kept)
                pend, new_ln = bool(T3_KEY_EOL.search(text)), new_ln + 1
            elif "-" not in line[:prefix_len]:
                pend, new_ln = bool(T3_KEY_EOL.search(line[prefix_len:])), new_ln + 1
    return hits, exempted

rules = build_rules(diff_mode=ns.diff is not None)
if ns.diff is not None:
    hits, exempted = scan_diff(ns.repo or ".", ns.diff[0], ns.diff[1] if len(ns.diff) == 2 else "HEAD", rules)
    summary = f"FAIL: {len(hits)} hit(s), {exempted} exempted; send nothing" if hits else f"PASS ({exempted} exempted)"
    print("\n".join(hits + [summary]))
    sys.exit(1 if hits else 0)

hits, pending = [], False
for line_no, raw_line in enumerate(data.decode("utf-8", "replace").split("\n"), 1):
    kept, _, masked, pending = scan_line(raw_line.rstrip("\r"), rules, pending, allow_exempt=False)
    hits.extend(f"{category}:{line_no}: {masked.strip()}" for _, _, category in kept)

print("\n".join(hits + [f"FAIL: {len(hits)} hit(s); send nothing" if hits else "PASS"]))
sys.exit(1 if hits else 0)
