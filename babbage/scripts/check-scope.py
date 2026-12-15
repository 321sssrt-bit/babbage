#!/usr/bin/env python3
# Usage: check-scope.py --repo <dir> --allow <path> [--allow <path> ...] [--exclude <path> ...] [--deletion-only] <base_ref> [head_ref]
# Stateless closeout hard gate verifying changed paths in merge-base..head stay within Allowed Files and miss Exclusions.
# Exits 0 on PASS, 1 on FAIL, 64 on usage errors, 65 on Git errors.
from __future__ import annotations
import argparse, re, subprocess, sys
sys.dont_write_bytecode = True  # Keep the installed runtime clean for the next batch.
from git_range import git_env, repo_root, resolve
from scope_paths import git_path, relative_path

NEW_PREFIX_RE = re.compile(r"^new:\s*(.+)$", re.I)
NONE_TOKENS = frozenset({"none", "n/a", "na", "null", "nil", "empty", "—"})

class ScopeArgParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        self.print_usage(sys.stderr); sys.stderr.write(f"error: {message}\n"); sys.exit(64)

def fail_git(msg: str) -> None:
    sys.stderr.write(f"error: {msg}\n"); sys.exit(65)

def normalize_rule(raw: str, *, allow_new: bool, allow_none: bool) -> tuple[str | None, str | None]:
    tok = raw
    if not tok.strip(): return None, "empty path"
    if allow_none and tok.strip().lower() in NONE_TOKENS: return None, None
    if allow_new and (nm := NEW_PREFIX_RE.match(tok)): tok = nm.group(1)
    if not tok.strip(): return None, "empty path"
    return relative_path(tok)

def expand_rules(raw_items: list[str], flag: str, *, allow_new: bool, allow_none: bool, ap: ScopeArgParser) -> list[str]:
    rules: list[str] = []
    for item in raw_items:
        norm, err = normalize_rule(item, allow_new=allow_new, allow_none=allow_none)
        if err is not None: ap.error(f"invalid {flag} value: {err}")
        if norm is not None and norm not in rules: rules.append(norm)
    return rules

def _git(repo: str, env: dict[str, str], *args: str, text: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(["git", "-C", repo, *args], env=env, capture_output=True, encoding="utf-8" if text else None, errors="replace" if text else None)

def deletion_only(root, env, base, head):
    # Without rename detection each rename has an added side, even for empty files.
    args = ("--ignore-submodules=none", "--no-relative", "--no-renames", "--no-ext-diff", "--no-textconv", "-z", base, head, "--")
    def records(fmt):
        proc = _git(root, env, "diff", fmt, *args, text=False)
        if proc.returncode: fail_git(f"git diff {fmt} failed: {proc.stderr.decode('utf-8', 'replace')}")
        return proc.stdout.split(b"\0")[:-1]

    raw, stats = records("--raw"), records("--numstat")
    if len(raw) != 2 * len(stats): fail_git("inconsistent git diff records")
    for meta, name, stat in zip(raw[::2], raw[1::2], stats):
        old, new, _, _, status = meta[1:].split()
        added, removed, path = stat.split(b"\t", 2)
        if path != name: fail_git("inconsistent git diff paths")
        # A deleted empty file is a deletion. A mode change, type change or binary is not.
        if added != b"0" or not removed.isdigit(): return False
        if status != b"D" and not (status == b"M" and old == new and int(removed) > 0): return False
    return bool(stats)

def main() -> None:
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace", newline="\n")
    ap = ScopeArgParser(
        prog="check-scope.py", allow_abbrev=False,
        usage="check-scope.py --repo <dir> --allow <path> [--allow <path> ...] [--exclude <path> ...] [--deletion-only] <base_ref> [head_ref]",
    )
    ap.add_argument("--pinned-merge-base", help=argparse.SUPPRESS)
    ap.add_argument("--repo", default=".")
    ap.add_argument("--allow", action="append", default=[], help="one literal allowed file or directory (repeatable)")
    ap.add_argument("--exclude", action="append", default=[], help="one literal excluded file or directory (repeatable)")
    ap.add_argument("--deletion-only", action="store_true", help="require only text deletions between the specified commits")
    ap.add_argument("refs", nargs="+")
    ns = ap.parse_args()
    if not ns.repo.strip(): ap.error("--repo must be a non-empty directory path")
    if len(ns.refs) > 2: ap.error("expected <base_ref> [head_ref]")
    allow_rules = expand_rules(ns.allow, "--allow", allow_new=True, allow_none=False, ap=ap)
    if not allow_rules: ap.error("at least one concrete --allow path is required")
    exclude_rules = expand_rules(ns.exclude, "--exclude", allow_new=False, allow_none=True, ap=ap)
    base_ref, head_ref = ns.refs[0], (ns.refs[1] if len(ns.refs) == 2 else "HEAD")

    env = git_env()
    root = repo_root(ns.repo, env)

    base_sha, head_sha, mb_sha = resolve(root, base_ref, head_ref, env, ns.pinned_merge_base)
    mb_short = subprocess.check_output(["git", "-C", root, "rev-parse", "--short", mb_sha], env=env, text=True).strip()
    head_short = subprocess.check_output(["git", "-C", root, "rev-parse", "--short", head_sha], env=env, text=True).strip()

    start = base_sha if ns.deletion_only else mb_sha
    dp = _git(root, env, "-c", "diff.relative=false", "diff", "--no-relative", "--name-status", "-z", "-M", "--ignore-submodules=none", start, head_sha, "--", text=False)
    if dp.returncode != 0:
        fail_git(f"cannot diff {start[:12]}..{head_sha[:12]}: {dp.stderr.decode('utf-8', 'replace').strip() or f'git diff exited {dp.returncode}'}")
    toks = [t.decode("utf-8", errors="surrogateescape") for t in dp.stdout.split(b"\x00") if t]
    paths: set[str] = set()
    i = 0
    while i < len(toks):
        st = toks[i]; step = 2 if st.startswith(("R", "C")) else 1
        if i + step >= len(toks): fail_git(f"malformed git diff output near status {st!r}")
        paths.update(toks[i + 1 : i + 1 + step]); i += 1 + step
    changed = sorted(paths)

    def exists_at_base(path):
        return _git(root, env, "cat-file", "-e", f"{start}:{path}").returncode == 0
    allow_rules = [git_path(path, exists_at_base) for path in allow_rules]
    # A literal POSIX entry must not shadow a Windows exclusion of the same spelling.
    exclude_rules = list(dict.fromkeys(rule for path in exclude_rules
                                      for rule in (path, path.replace("\\", "/").rstrip("/"))))
    matches = lambda p, r: p == r or p.startswith(r + "/")
    excluded_hits, out_of_scope = [], []
    for rel in changed:
        if (ex := next((e for e in exclude_rules if matches(rel, e)), None)) is not None:
            excluded_hits.append((rel, ex))
        elif not any(matches(rel, al) for al in allow_rules):
            out_of_scope.append(rel)

    for rel, rule in excluded_hits: print(f"EXCLUDED: {rel} (matched {rule})")
    for rel in out_of_scope: print(f"OUT_OF_SCOPE: {rel}")
    invalid_deletion = ns.deletion_only and not deletion_only(root, env, base_sha, head_sha)
    if invalid_deletion: print("NOT_DELETION_ONLY: expected a nonempty diff containing only text deletions")
    verdict = "FAIL" if (excluded_hits or out_of_scope or invalid_deletion) else "PASS"
    print(f"SCOPE_AUDIT VERDICT={verdict} checked={len(changed)} out_of_scope={len(out_of_scope)} excluded={len(excluded_hits)} merge_base={mb_short} head={head_short}")
    sys.exit(1 if verdict == "FAIL" else 0)

if __name__ == "__main__":
    main()
