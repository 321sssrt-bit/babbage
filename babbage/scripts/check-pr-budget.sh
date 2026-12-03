#!/usr/bin/env bash
set -euo pipefail
exec python3 - "$@" <<'PY'
from __future__ import annotations
import argparse, pathlib, re, subprocess, sys

class BudgetArgParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        self.print_usage(sys.stderr)
        sys.stderr.write(f"error: {message}\n")
        sys.exit(64)

ap = BudgetArgParser(prog="check-pr-budget.sh", allow_abbrev=False)
ap.add_argument("--repo", default=".")
ap.add_argument("--mode", choices=("trial", "enforce"), default="trial")
for flag in ("--allow-tests", "--confirm-necessary", "--integration-closeout"):
    ap.add_argument(flag, action="store_true")
ap.add_argument("refs", nargs="+")
ns = ap.parse_args()
if len(ns.refs) > 2:
    ap.error("expected <base_ref> [head_ref]")
repo, mode = ns.repo, ns.mode
base_ref, head_ref = ns.refs[0], (ns.refs[1] if len(ns.refs) == 2 else "HEAD")

def fail_git(message: str) -> None:
    sys.stderr.write(f"error: {message}\n")
    sys.exit(65)

def resolve_commit(label: str, ref: str) -> str:
    p = subprocess.run(
        ["git", "-C", repo, "rev-parse", "--verify", "--end-of-options", f"{ref}^{{commit}}"],
        capture_output=True, text=True,
    )
    if p.returncode != 0:
        detail = p.stderr.strip() or f"invalid {label} ref"
        hint = "pass an explicit base commit" if label == "base" else "pass a valid commit ref"
        fail_git(f"cannot resolve {label} ref {ref!r} to a commit ({detail}); {hint}")
    return p.stdout.strip()

def resolve_merge_base(base_r: str, head_r: str) -> tuple[str, str, str]:
    base_sha = resolve_commit("base", base_r)
    head_sha = resolve_commit("head", head_r)
    mb = subprocess.run(
        ["git", "-C", repo, "merge-base", "--all", base_sha, head_sha],
        capture_output=True, text=True,
    )
    if mb.returncode == 1:
        fail_git(
            f"no common ancestor between {base_r!r} ({base_sha[:12]}) and {head_r!r} ({head_sha[:12]}); "
            "pass an explicit base commit"
        )
    if mb.returncode != 0:
        detail = mb.stderr.strip() or f"git merge-base exited {mb.returncode}"
        fail_git(f"cannot compute merge-base for {base_r!r} and {head_r!r} ({detail}); pass an explicit base commit")
    ancestors = [line.strip() for line in mb.stdout.splitlines() if line.strip()]
    if len(ancestors) > 1:
        shown = ", ".join(a[:12] for a in ancestors)
        fail_git(
            f"multiple best common ancestors ({shown}) between {base_r!r} and {head_r!r} (criss-cross merge); "
            "pass an explicit base commit"
        )
    mb_sha = ancestors[0]
    short_p = subprocess.run(["git", "-C", repo, "rev-parse", "--short", mb_sha], capture_output=True, text=True)
    return mb_sha, head_sha, short_p.stdout.strip()

LOCK_NAMES = {
    "pnpm-lock.yaml", "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "bun.lock", "bun.lockb",
    "cargo.lock", "poetry.lock", "uv.lock", "pipfile.lock", "go.sum", "gemfile.lock", "composer.lock",
}
TEST_DIR_RE = re.compile(r"(?:^|/)(?:tests?|__tests__|e2e|cypress|playwright|testdata|fixtures?)(?:/|$)", re.I)
TEST_FILE_RE = re.compile(r"(?:\.(?:test|spec|e2e)\.[A-Za-z0-9]+$|_test\.(?:go|py|rs)$|^test_[^/]+\.py$)", re.I)
SNAPSHOT_RE = re.compile(r"(?:^|/)(?:golden|__snapshots__)(?:/|$)|\.snap$", re.I)
LICENSE_STEM_RE = re.compile(r"^(?:license|copying|notice|ofl)(?:[-_.][a-z0-9._-]+)?$", re.I)
LICENSE_EXT_RE = re.compile(r"^(?:\.(?:txt|md|rst|html|lesser|bsd|mit|apache|gpl|lgpl|mpl|isc|cc0|unlicense|ofl)|\.\d+)?$", re.I)
GENERATED_RE = re.compile(r"(?:(?:^|[/.])generated\.[a-z0-9]+$|\.min\.(?:js|css)$|(?:^|/)outlines\.[a-z0-9]+$)", re.I)
ASSET_EXTS = {".svg", ".csv", ".tsv", ".woff", ".woff2", ".ttf", ".otf"}
CONFIG_JSONS = {"package.json", "tsconfig.json", "jsconfig.json", "biome.json", "deno.json"}
HUNK_RE = re.compile(r"^@@ -(\d+)(?:,\d+)? \+(\d+)(?:,\d+)? @@")
INNER_CFG_RE = re.compile(r"#\s*!\s*\[\s*cfg\s*\(\s*test\s*\)\s*\]")
OUTER_CFG_RE = re.compile(r"(?<!!)#\s*\[\s*cfg\s*\(\s*test\s*\)\s*\]")
SEMI_ITEM_RE = re.compile(r"\b(?:const|static|type|use)\b")
CONST_FN_RE = re.compile(r"^(?:pub(?:\s*\([^)]*\))?\s+)?(?:async\s+|unsafe\s+)*const\s+(?:unsafe\s+|extern(?:\s+)?)*fn\b")

def mask_rust(src: str) -> str:
    out, n, i = list(src), len(src), 0
    def blank(a: int, b: int) -> None:
        for p in range(a, b):
            if out[p] != "\n":
                out[p] = " "
    while i < n:
        ch, prev_ident = src[i], (i > 0 and (src[i - 1].isalnum() or src[i - 1] == "_"))
        if src[i : i + 2] == "//":
            j = src.find("\n", i + 2)
            stop = j if j != -1 else n
            blank(i, stop); i = stop; continue
        if src[i : i + 2] == "/*":
            depth, j = 1, i + 2
            while j < n and depth > 0:
                if src[j : j + 2] == "/*": depth, j = depth + 1, j + 2
                elif src[j : j + 2] == "*/": depth, j = depth - 1, j + 2
                else: j += 1
            blank(i, j); i = j; continue
        if ch in ("r", "b", "c") and not prev_ident:
            k = i + 1 if ch in ("b", "c") and src[i + 1 : i + 2] == "r" else i
            if src[k : k + 1] == "r":
                m = k + 1
                while m < n and src[m] == "#": m += 1
                if m < n and src[m] == '"':
                    end_idx = src.find('"' + ("#" * (m - k - 1)), m + 1)
                    stop = (end_idx + 1 + m - k - 1) if end_idx != -1 else n
                    blank(i, stop); i = stop; continue
        if ch == '"' or (ch in ("b", "c") and src[i + 1 : i + 2] == '"' and not prev_ident):
            j = i + (2 if ch in ("b", "c") else 1)
            while j < n:
                if src[j] == "\\": j += 2; continue
                if src[j] == '"': j += 1; break
                j += 1
            blank(i, min(j, n)); i = min(j, n); continue
        if ch == "'" or (ch == "b" and src[i + 1 : i + 2] == "'"):
            sq = i + (1 if ch == "b" else 0)
            if sq + 2 < n:
                if src[sq + 1] == "\\":
                    cq = src.find("'", sq + 2)
                    if cq != -1 and cq - sq <= 10 and "\n" not in src[sq:cq]:
                        blank(i, cq + 1); i = cq + 1; continue
                elif src[sq + 2] == "'" and src[sq + 1] != "\n":
                    blank(i, sq + 3); i = sq + 3; continue
        i += 1
    return "".join(out)

def rust_cfg_ranges(ref: str, rel_path: str | None) -> tuple[bool, list[tuple[int, int]], bool]:
    if not rel_path:
        return False, [], False
    p = subprocess.run(["git", "-C", repo, "show", f"{ref}:{rel_path}"], capture_output=True, text=True)
    if p.returncode != 0:
        return False, [], False
    masked = mask_rust(p.stdout)
    starts = [0] + [idx + 1 for idx, ch in enumerate(masked) if ch == "\n"]
    def line_of(off: int) -> int:
        lo, hi = 0, len(starts) - 1
        while lo <= hi:
            mid = (lo + hi) // 2
            lo, hi = (mid + 1, hi) if starts[mid] <= off else (lo, mid - 1)
        return hi + 1

    ranges, uncertain, n = [], False, len(masked)
    for m_in in INNER_CFG_RE.finditer(masked):
        ob, pd, bk = [], 0, 0
        for idx_c, ch_c in enumerate(masked[: m_in.start()]):
            if ch_c == "(": pd += 1
            elif ch_c == ")": pd = max(0, pd - 1)
            elif ch_c == "[": bk += 1
            elif ch_c == "]": bk = max(0, bk - 1)
            elif ch_c == "{": ob.append(idx_c)
            elif ch_c == "}":
                if ob: ob.pop()
                else: uncertain = True
        if not ob and pd == 0 and bk == 0:
            return True, [(1, len(starts))], uncertain
        if ob:
            enc = ob[-1]
            hs = enc - 1
            while hs >= 0 and masked[hs] not in ";{}": hs -= 1
            hs += 1
            while hs < enc and masked[hs].isspace(): hs += 1
            bd, cc, co, ok = 1, enc + 1, n - 1, False
            while cc < n:
                bd += (1 if masked[cc] == "{" else -1 if masked[cc] == "}" else 0)
                if bd == 0: co, ok = cc, True; break
                cc += 1
            uncertain = uncertain or (not ok)
            ranges.append((line_of(hs), line_of(co)))

    pos = 0
    while pos < n:
        m = OUTER_CFG_RE.search(masked, pos)
        if not m: break
        start_off, cur = m.start(), m.end()
        while cur < n:
            while cur < n and masked[cur].isspace(): cur += 1
            if cur < n and masked[cur] == "#":
                k = cur + 1
                while k < n and masked[k].isspace(): k += 1
                if k < n and masked[k] == "[":
                    bd, k = 1, k + 1
                    while k < n and bd > 0:
                        bd += (1 if masked[k] == "[" else -1 if masked[k] == "]" else 0); k += 1
                    uncertain = uncertain or (bd != 0)
                    cur = k; continue
            break
        head_s = masked[cur : min(n, cur + 80)].lstrip()
        is_semi = bool(SEMI_ITEM_RE.match(head_s)) and not CONST_FN_RE.match(head_s)
        bd = pd = bk = 0
        saw_brace = closed = False
        end_off = n - 1
        while cur < n:
            c = masked[cur]
            if c == "(": pd += 1
            elif c == ")": pd = max(0, pd - 1)
            elif c == "[": bk += 1
            elif c == "]": bk = max(0, bk - 1)
            elif c == "{":
                saw_brace = saw_brace or (bd == 0 and pd == 0 and bk == 0); bd += 1
            elif c == "}":
                bd -= 1
                if bd < 0: uncertain, end_off, cur = True, cur, cur + 1; break
                if bd == 0 and pd == 0 and bk == 0 and saw_brace and not is_semi:
                    if masked[cur + 1 : min(n, cur + 80)].lstrip().startswith(("where", "->", "{", ">")):
                        saw_brace, cur = False, cur + 1; continue
                    end_off, cur, closed = cur, cur + 1, True; break
            elif c == ";" and bd == 0 and pd == 0 and bk == 0 and (is_semi or not saw_brace):
                end_off, cur, closed = cur, cur + 1, True; break
            cur += 1
        uncertain = uncertain or (not closed)
        ranges.append((line_of(start_off), line_of(end_off)))
        pos = cur
    return True, ranges, uncertain

def union_lines(ranges: list[tuple[int, int]]) -> int:
    merged: list[list[int]] = []
    for lo, hi in sorted(ranges):
        if hi < lo: continue
        if not merged or lo > merged[-1][1] + 1: merged.append([lo, hi])
        else: merged[-1][1] = max(merged[-1][1], hi)
    return sum(hi - lo + 1 for lo, hi in merged)

def split_rust_diff(old_p: str | None, new_p: str, raw_a: int, raw_d: int) -> tuple[int, int, int, int, bool]:
    eff_old = old_p or new_p
    oe, orng, ounc = rust_cfg_ranges(merge_base, eff_old)
    ne, nrng, nunc = rust_cfg_ranges(head_sha, new_p)
    unc = ounc or nunc
    if not orng and not nrng: return raw_a, raw_d, 0, 0, unc
    if not oe and ne:
        ta = min(raw_a, union_lines(nrng)); return max(0, raw_a - ta), 0, ta, 0, unc
    if oe and not ne:
        td = min(raw_d, union_lines(orng)); return 0, max(0, raw_d - td), 0, td, unc
    dp = subprocess.run(
        ["git", "-c", "diff.interHunkContext=0", "-c", "diff.noprefix=false", "-C", repo, "diff", "--no-ext-diff", "-U0", f"{merge_base}:{eff_old}", f"{head_sha}:{new_p}"],
        capture_output=True, text=True,
    )
    if dp.returncode not in (0, 1): return raw_a, raw_d, 0, 0, True
    pa = pd = ta = td = old_ln = new_ln = 0
    for line in dp.stdout.splitlines():
        m = HUNK_RE.match(line)
        if m: old_ln, new_ln = int(m.group(1)), int(m.group(2)); continue
        if line.startswith(("---", "+++")): continue
        if line.startswith("-"):
            if any(lo <= old_ln <= hi for lo, hi in orng): td += 1
            else: pd += 1
            old_ln += 1
        elif line.startswith("+"):
            if any(lo <= new_ln <= hi for lo, hi in nrng): ta += 1
            else: pa += 1
            new_ln += 1
        elif line.startswith(" "): old_ln, new_ln = old_ln + 1, new_ln + 1
    return pa, pd, ta, td, unc

def is_asset(clean_path: str, name_lower: str) -> bool:
    p = pathlib.PurePosixPath(clean_path)
    ext, parts = p.suffix.lower(), [s.lower() for s in p.parts]
    return bool(
        (LICENSE_STEM_RE.match(name_lower) and LICENSE_EXT_RE.match(ext))
        or GENERATED_RE.search(clean_path) or ext in ASSET_EXTS
        or (ext == ".json" and name_lower not in CONFIG_JSONS)
        or (parts and parts[0] == "presets" and ext in {".json", ".yaml", ".yml", ".toml"})
        or (parts and parts[0] == "content" and ext in {".md", ".mdx"})
    )

merge_base, head_sha, merge_base_short = resolve_merge_base(base_ref, head_ref)
proc = subprocess.run(
    ["git", "-c", "diff.noprefix=false", "-C", repo, "diff", "--no-ext-diff", "--numstat", "-z", "--find-renames", f"{merge_base}..{head_sha}"],
    capture_output=True, text=True,
)
if proc.returncode != 0:
    fail_git(proc.stderr.strip() or f"git diff failed for {merge_base}..{head_sha}")

toks, records, idx = proc.stdout.split("\0"), [], 0
while idx < len(toks):
    if not toks[idx]: idx += 1; continue
    parts = toks[idx].split("\t", 2)
    if len(parts) != 3: idx += 1; continue
    if parts[2] == "" and idx + 2 < len(toks):
        records.append((parts[0], parts[1], toks[idx + 1], toks[idx + 2])); idx += 3
    else:
        records.append((parts[0], parts[1], None, parts[2])); idx += 1

code_add = code_del = test_add = test_del = inline_test_add = snap_add = snap_del = asset_add = asset_del = lock_lines = code_files = binary_files = 0
test_files, rust_uncertain = [], False
for add_s, del_s, old_p, path in records:
    name_l = pathlib.PurePosixPath(path).name.lower()
    if add_s == "-" or del_s == "-": binary_files += int(name_l not in LOCK_NAMES); continue
    a, d = int(add_s), int(del_s)
    if name_l in LOCK_NAMES: lock_lines += a + d
    elif SNAPSHOT_RE.search(path): snap_add, snap_del = snap_add + a, snap_del + d
    elif TEST_DIR_RE.search(path) or TEST_FILE_RE.search(name_l):
        test_add, test_del = test_add + a, test_del + d; test_files.append(path)
    elif is_asset(path, name_l): asset_add, asset_del = asset_add + a, asset_del + d
    elif name_l.endswith(".rs"):
        pa, pd, ta, td, unc = split_rust_diff(old_p, path, a, d)
        rust_uncertain = rust_uncertain or unc
        code_add, code_del, test_add, test_del, inline_test_add = code_add + pa, code_del + pd, test_add + ta, test_del + td, inline_test_add + ta
        code_files += int(pa + pd > 0)
    else: code_add, code_del, code_files = code_add + a, code_del + d, code_files + 1

code_chg, test_chg, asset_chg, snap_chg = code_add + code_del, test_add + test_del, asset_add + asset_del, snap_add + snap_del
non_lock = code_chg + test_chg + asset_chg + snap_chg
code_b = code_add if (code_del > 0 and code_add <= 250 and code_del >= max(code_add * 4, 1)) else code_chg
snap_b = snap_add if (snap_del > 0 and snap_add <= 50 and snap_del >= max(snap_add * 4, 1)) else snap_chg
asset_b = asset_add if (asset_del > 0 and asset_add <= 50 and asset_del >= max(asset_add * 4, 1)) else asset_chg
test_b = test_add if (test_del > 0 and test_add <= 120 and test_del >= max(test_add * 4, 1)) else test_chg
eff_non_lock, hw_b = code_b + test_b + asset_b + snap_b, code_b + test_b

prefix = "[TRIAL-PR-BUDGET]" if mode == "trial" else "[PR-BUDGET]"
stats = (
    f"non_lock={non_lock} code_add={code_add} code_del={code_del} test_add={test_add} test_del={test_del} "
    f"inline_test_add={inline_test_add} asset_data={asset_chg} snapshot={snap_chg} lock={lock_lines} "
    f"code_files={code_files} test_files={len(test_files)} binary_files={binary_files}"
)
if ns.integration_closeout:
    print(f"{prefix} VERDICT=PASS_INTEGRATION_CLOSEOUT SCORE_CAP=10/10 {stats} :: integration closeout PR exempt from aggregate size cap (audit only unreviewed manual increments) merge_base={merge_base_short}")
    sys.exit(0)

reasons, warnings, verdict, score_cap, exit_code = [], [], "PASS", 10, 0
if rust_uncertain:
    verdict, score_cap = "RUST_CFG_PARSE_CHECK", 7
    reasons.append("ambiguous #[cfg(test)] item boundary in .rs diff; verify manually")
    if mode == "enforce": exit_code = 1
if not ns.allow_tests and not rust_uncertain:
    if test_add > 240 or (test_add > 120 and test_add > code_add * 3):
        verdict, score_cap = "TEST_BLOAT_CHECK", min(score_cap, 5)
        reasons.append(f"test_add={test_add} (inline_add={inline_test_add}) vs code_add={code_add}: exceeds hard test quota (>240 or >120 and >3x code_add)")
        if mode == "enforce": exit_code = 2
    elif test_add > 120 or (test_add > 60 and test_add > code_add * 2):
        warnings.append("WARN_TEST_QUOTA")
        score_cap = min(score_cap, 8)
        reasons.append(f"test_add={test_add} (inline_add={inline_test_add}) vs code_add={code_add}: exceeds soft test quota (>60 and >2x code_add, or >120 up to 240 and <=3x code_add; cap <=8/10)")

if code_b > 1000 or hw_b > 1000 or (eff_non_lock > 1000 and hw_b > 350) or (eff_non_lock > 1000 and (asset_b + snap_b) == 0):
    verdict, score_cap = "OVER_1000_MUST_SPLIT", min(score_cap, 4)
    reasons.append(f"handwritten_budget={hw_b} (code_budget={code_b}, test_budget={test_b}, effective_non_lock={eff_non_lock}): unnecessary >1000-line PR; split and cap <=4/10")
    if mode == "enforce": exit_code = 2
elif eff_non_lock > 1000:
    if ns.confirm_necessary:
        if verdict == "PASS": verdict, score_cap = "PASS_NECESSARY_1000", min(score_cap, 8)
        reasons.append(f"effective_non_lock={eff_non_lock} > 1000 with code_budget={code_b} <= 350: confirmed irreducible batch (cap <=8/10)")
    else:
        if verdict == "PASS": verdict, score_cap = "OVER_1000_NECESSITY_CHECK", min(score_cap, 6)
        reasons.append(f"effective_non_lock={eff_non_lock} > 1000 (code_budget={code_b}, asset={asset_b}, snap={snap_b}): run necessity check; cap <=4/10 if splittable")
        if mode == "enforce" and exit_code == 0: exit_code = 1
elif code_b > 500:
    if verdict == "PASS": verdict, score_cap = "WARN_500_SPLIT_CHECK", min(score_cap, 8)
    reasons.append(f"code_budget={code_b}: exceeds 500-line budget; run split-loss check (cap <=8/10)")

warn_field = f"WARN={','.join(warnings)} " if warnings else ""
detail = " | ".join(reasons) if reasons else "within budget (<=500 code churn, pure deletions exempt, concise or zero test additions)"
print(f"{prefix} VERDICT={verdict} SCORE_CAP={score_cap}/10 {warn_field}{stats} :: {detail} merge_base={merge_base_short}")
sys.exit(0 if mode == "trial" else exit_code)
PY
