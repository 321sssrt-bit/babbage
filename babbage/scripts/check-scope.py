#!/usr/bin/env python3
# Usage: check-scope.py --repo <dir> --allow <path> [--allow <path> ...] [--exclude <path> ...] <base_ref> [head_ref]
# Stateless closeout hard gate verifying changed paths in merge-base..head stay within Allowed Files and miss Exclusions.
# Exits 0 on PASS, 1 on FAIL, 64 on usage errors, 65 on Git errors.
from __future__ import annotations
import argparse, os, re, subprocess, sys

ABS_PATH_RE, GLOB_CHAR_RE, NEW_PREFIX_RE = re.compile(r"^(?:/|[A-Za-z]:[/\\])"), re.compile(r"[*?\[\]]"), re.compile(r"^new:\s*(.+)$", re.I)
NONE_TOKENS = frozenset({"none", "n/a", "na", "null", "nil", "empty", "—"})
GIT_OVERRIDE_VARS = frozenset({
    "GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE",
    "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_PREFIX",
})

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
    if tok.startswith("~") or ABS_PATH_RE.match(tok): return None, f"absolute path '{tok}' is forbidden"
    if GLOB_CHAR_RE.search(tok): return None, f"wildcard/glob path '{tok}' is forbidden"
    norm = re.sub(r"^(?:\./)+", "", tok).rstrip("/")
    if not norm or norm == ".": return None, f"repository root '{tok}' is forbidden"
    if any(p in {"", ".", ".."} for p in norm.split("/")): return None, f"invalid path traversal or segment in '{tok}'"
    return norm, None

def expand_rules(raw_items: list[str], flag: str, *, allow_new: bool, allow_none: bool, ap: ScopeArgParser) -> list[str]:
    rules: list[str] = []
    for item in raw_items:
        norm, err = normalize_rule(item, allow_new=allow_new, allow_none=allow_none)
        if err is not None: ap.error(f"invalid {flag} value: {err}")
        if norm is not None and norm not in rules: rules.append(norm)
    return rules

def _git(repo: str, env: dict[str, str], *args: str, text: bool = True) -> subprocess.CompletedProcess:
    return subprocess.run(["git", "-C", repo, *args], env=env, capture_output=True, text=text)

def main() -> None:
    ap = ScopeArgParser(
        prog="check-scope.py", allow_abbrev=False,
        usage="check-scope.py --repo <dir> --allow <path> [--allow <path> ...] [--exclude <path> ...] <base_ref> [head_ref]",
    )
    ap.add_argument("--repo", default=".")
    ap.add_argument("--allow", action="append", default=[], help="one literal allowed file or directory (repeatable)")
    ap.add_argument("--exclude", action="append", default=[], help="one literal excluded file or directory (repeatable)")
    ap.add_argument("refs", nargs="+")
    ns = ap.parse_args()
    if not ns.repo.strip(): ap.error("--repo must be a non-empty directory path")
    if len(ns.refs) > 2: ap.error("expected <base_ref> [head_ref]")
    allow_rules = expand_rules(ns.allow, "--allow", allow_new=True, allow_none=False, ap=ap)
    if not allow_rules: ap.error("at least one concrete --allow path is required")
    exclude_rules = expand_rules(ns.exclude, "--exclude", allow_new=False, allow_none=True, ap=ap)
    base_ref, head_ref = ns.refs[0], (ns.refs[1] if len(ns.refs) == 2 else "HEAD")

    env = {k: v for k, v in os.environ.items() if k not in GIT_OVERRIDE_VARS}
    top = _git(ns.repo, env, "rev-parse", "--show-toplevel")
    if top.returncode != 0 or not top.stdout.strip():
        fail_git(f"cannot resolve Git repository {ns.repo!r}: {top.stderr.strip() or f'not a Git repository: {ns.repo!r}'}")
    root = top.stdout.strip()

    shas = []
    for label, ref in (("base", base_ref), ("head", head_ref)):
        p = _git(root, env, "rev-parse", "--verify", "--end-of-options", f"{ref}^{{commit}}")
        if p.returncode != 0:
            hint = "pass an explicit base commit" if label == "base" else "pass a valid commit ref"
            fail_git(f"cannot resolve {label} ref {ref!r} to a commit ({p.stderr.strip() or f'invalid {label} ref'}); {hint}")
        shas.append(p.stdout.strip())
    base_sha, head_sha = shas

    mb = _git(root, env, "merge-base", "--all", base_sha, head_sha)
    if mb.returncode == 1:
        fail_git(f"no common ancestor between {base_ref!r} ({base_sha[:12]}) and {head_ref!r} ({head_sha[:12]}); pass an explicit base commit")
    if mb.returncode != 0:
        fail_git(f"cannot compute merge-base for {base_ref!r} and {head_ref!r} ({mb.stderr.strip() or f'git merge-base exited {mb.returncode}'}); pass an explicit base commit")
    ancestors = [ln.strip() for ln in mb.stdout.splitlines() if ln.strip()]
    if len(ancestors) > 1:
        fail_git(f"multiple best common ancestors ({', '.join(a[:12] for a in ancestors)}) between {base_ref!r} and {head_ref!r} (criss-cross merge); pass an explicit base commit")
    mb_sha = ancestors[0]
    mb_short = subprocess.check_output(["git", "-C", root, "rev-parse", "--short", mb_sha], env=env, text=True).strip()
    head_short = subprocess.check_output(["git", "-C", root, "rev-parse", "--short", head_sha], env=env, text=True).strip()

    dp = _git(root, env, "-c", "diff.relative=false", "diff", "--no-relative", "--name-status", "-z", "-M", mb_sha, head_sha, text=False)
    if dp.returncode != 0:
        fail_git(f"cannot diff {mb_sha[:12]}..{head_sha[:12]}: {dp.stderr.decode('utf-8', 'replace').strip() or f'git diff exited {dp.returncode}'}")
    toks = [t.decode("utf-8", errors="surrogateescape") for t in dp.stdout.split(b"\x00") if t]
    paths: set[str] = set()
    i = 0
    while i < len(toks):
        st = toks[i]; step = 2 if st.startswith(("R", "C")) else 1
        if i + step >= len(toks): fail_git(f"malformed git diff output near status {st!r}")
        paths.update(toks[i + 1 : i + 1 + step]); i += 1 + step
    changed = sorted(paths)

    matches = lambda p, r: p == r or p.startswith(r + "/")
    excluded_hits, out_of_scope = [], []
    for rel in changed:
        if (ex := next((e for e in exclude_rules if matches(rel, e)), None)) is not None:
            excluded_hits.append((rel, ex))
        elif not any(matches(rel, al) for al in allow_rules):
            out_of_scope.append(rel)

    for rel, rule in excluded_hits: print(f"EXCLUDED: {rel} (matched {rule})")
    for rel in out_of_scope: print(f"OUT_OF_SCOPE: {rel}")
    verdict = "FAIL" if (excluded_hits or out_of_scope) else "PASS"
    print(f"SCOPE_AUDIT VERDICT={verdict} checked={len(changed)} out_of_scope={len(out_of_scope)} excluded={len(excluded_hits)} merge_base={mb_short} head={head_short}")
    sys.exit(1 if verdict == "FAIL" else 0)

if __name__ == "__main__":
    main()
