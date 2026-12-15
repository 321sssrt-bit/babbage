#!/usr/bin/env python3
# Usage: check-brief.py [--visual] [--repo <dir>] [--base <ref>] [file]
# Validates a Dispatch Brief against babbage/docs/ticket-template.md.
# Exits 0 on pass (warning on Code/Sweeper/Runner > 3,500 chars), 1 on violations, 64 on usage errors, 65 on git errors.
from __future__ import annotations
import argparse, dataclasses, json, pathlib, re, subprocess, sys
sys.dont_write_bytecode = True  # Keep the installed runtime clean for the next batch.
from git_range import git_env
from scope_paths import git_path, relative_path

LENGTH_LIMIT = 3500
FENCE_RE, HEADING_RE, KEY_LINE_RE = re.compile(r"^([ \t]*)(`{3,}|~{3,})(.*)$"), re.compile(r"^(#{1,6})[ \t]+(.+?)[ \t]*$"), re.compile(r"^([A-Za-z][A-Za-z0-9 /-]*):(.*)$")
ROLE_RE = re.compile(r"^Read (.+)[\\/]docs[\\/]roles[\\/](coder|explorer|sweeper-execute|runner)\.md first\.$")
CODE_SINGLE_RE = re.compile(r"^# (?!(?:Read-only|Sweep|Run)\s*\|)[^#|]*[^\s#|][^#|]*#(\d+)\s*\|\s*\S")
CODE_JOINT_RE = re.compile(r"^# (?!(?:Read-only|Sweep|Run)\s*\|)[^#|]*[^\s#|][^#|]*#(\d+)\+#(\d+)\s*\|\s*\S")
JOINT_DELIVERY_RE = re.compile(r"^#(\d+)(?:\s*,\s*|\s*\+\s*)#(\d+)\s*\(\s*authorized batch policy\s*\)$", re.I)
VISUAL_HEADING_RE = re.compile(r"^# (?:\[visual\]|【视觉】)", re.I)
ISSUE_URL_RE = re.compile(r"^https?://([^/\s?#\\]+)/([^/\s?#\\]+/[^/\s?#\\]+)/issues/(\d+)/?$", re.I)
ROUTE_RE = re.compile(r"providerInstanceId=`([^`\s]+)`,\s*model=`([^`\s]+)`,\s*options=`(.*?)`(?:,\s*runtimeMode=`([^`\s]+)`)?")
NEW_PREFIX_RE = re.compile(r"^new:[ \t]*(.+)$", re.I)
PLACEHOLDER_RE = re.compile(r"<(?!(?:https?://|mailto:|/))(\.{3}|[^\W\d_][^<>=\n\"'@]*[^\W_]|[^\W\d_])>")
PINNED_REF_RE = re.compile(r"^(?:[0-9a-f]{40}(?:[0-9a-f]{24})?|(?:\S+@)?sha256:[0-9a-f]{64})$", re.I)
EMPTY_TOKENS = frozenset({"none", "n/a", "na", "null", "nil", "empty", "—"})
ROUTE_PLACEHOLDERS = EMPTY_TOKENS | {"tbd", "todo", "placeholder"}
VIEWER_LABELS = ("Viewer: Baseline Screenshot", "Viewer: Visual Review")
ROLE_TO_VARIANT = {"coder": "code", "explorer": "read-only", "sweeper-execute": "sweeper", "runner": "runner"}
BASE_AUTH_REQ = ("Worktree Base", "PR Base", "Direct Test Evidence")

@dataclasses.dataclass(frozen=True)
class SectionSpec:
    kind: str; required: tuple[str, ...] = (); optional: tuple[str, ...] = (); xor_group: tuple[str, ...] = ()
    optional_section: bool = False
    @property
    def allowed(self) -> set[str]: return {*self.required, *self.optional, *self.xor_group}

@dataclasses.dataclass(frozen=True)
class VariantSpec:
    role_file: str; header_req: tuple[str, ...]; base_auth: SectionSpec | None
    sections: dict[str, SectionSpec]; length_warn: bool; header_xor: tuple[str, ...] = ()

VARIANTS: dict[str, VariantSpec] = {
    "code": VariantSpec("coder.md", ("Role instruction", "Skill dir", "Tower Thread", "Base and Authorization"),
        SectionSpec("labeled", BASE_AUTH_REQ, ("PR-only brake", "Test-infra Ticket", "Migration Authorization", "Joint Delivery")),
        {"Scope": SectionSpec("labeled", ("Required Reads",), ("Exclusions", "Capture Evidence", "Visual Baseline"), ("Allowed Files", "Investigation Scope")),
         "Environment": SectionSpec("labeled", ("Worktree Dependencies",), optional_section=True),
         "Gates": SectionSpec("labeled", ("Iteration Check", "Final Gate"), ("Direct Final Gate",)), "Isolated Resources": SectionSpec("list"),
         "Subagent Models": SectionSpec("labeled", ("Review Mode", "Review A"), ("Review B", "Gate Runner", "Review Fallback", *VIEWER_LABELS))}, True, ("Ticket", "Tickets")),
    "read-only": VariantSpec("explorer.md", ("Role instruction", "Skill dir", "Tower Thread", "Objective"), None,
        {"Scope": SectionSpec("labeled", ("Search Scope",)), "Questions": SectionSpec("list")}, False),
    "sweeper": VariantSpec("sweeper-execute.md", ("Role instruction", "Skill dir", "Tower Thread", "Scan Base SHA", "Base and Authorization"),
        SectionSpec("labeled", BASE_AUTH_REQ),
        {"Scope": SectionSpec("labeled", ("Allowed Files", "Exclusions")), "Gates": SectionSpec("labeled", ("Final Gate",)), "Isolated Resources": SectionSpec("list")}, True),
    "runner": VariantSpec("runner.md", ("Role instruction", "Skill dir", "Tower Thread", "Code Ref"), None,
        {"Execution": SectionSpec("labeled", ("Run Authorization", "Artifact Storage", "Resource Lock", "Run Budget", "Abort Conditions", "Run Commands", "Pass Criteria"))}, True),
}
ALL_HEADER_KEYS = {k for s in VARIANTS.values() for k in (*s.header_req, *s.header_xor)}
ALL_BASE_AUTH = {k for s in VARIANTS.values() if s.base_auth for k in s.base_auth.allowed}
ALL_SECTIONS = {n for s in VARIANTS.values() for n in s.sections}
ALL_SECTION_ITEMS = {k for s in VARIANTS.values() for sp in s.sections.values() for k in sp.allowed}
ALL_RESERVED_LABELS = ALL_HEADER_KEYS | ALL_BASE_AUTH | ALL_SECTION_ITEMS

@dataclasses.dataclass
class Item:
    line_no: int; body: str; has_cont: bool = False; has_fence: bool = False
    cont_lines: list[str] = dataclasses.field(default_factory=list)

@dataclasses.dataclass
class Section:
    line_no: int; name: str
    items: list[Item] = dataclasses.field(default_factory=list)
    errors: list[str] = dataclasses.field(default_factory=list)

class BriefArgParser(argparse.ArgumentParser):
    def error(self, message: str) -> None:
        self.print_usage(sys.stderr); sys.stderr.write(f"error: {message}\n"); sys.exit(64)

def parse_bullet_label(body: str) -> tuple[str | None, str]:
    for label in VIEWER_LABELS:
        if body.startswith(label + ":"): return label, body[len(label) + 1:].strip()
    m = KEY_LINE_RE.match(body)
    return (m.group(1).strip(), m.group(2).strip()) if m else (None, body.strip())

def heading_variant(raw: str) -> str | None:
    for pat, var in ((r"^# Read-only \| .*\S", "read-only"), (r"^# Sweep \| .*\S", "sweeper"), (r"^# Run \| [^|\s]+ \| .*\S", "runner")):
        if re.match(pat, raw): return var
    return "code" if (CODE_SINGLE_RE.match(raw) or CODE_JOINT_RE.match(raw)) else None

def parse_brief(text: str):
    heading, header_keys, base_auth, ticket_items, sections, errors, placeholders = None, [], [], [], [], [], []
    fence_char, fence_len, fence_line, hdr_list_key, cur_sec, cur_item = "", 0, 0, None, None, None
    for line_no, raw in enumerate(text.split("\n"), 1):
        line = raw.rstrip("\r")
        fm = FENCE_RE.match(line)
        if fence_char:
            if fm and fm.group(2)[0] == fence_char and len(fm.group(2)) >= fence_len and not fm.group(3).strip(): fence_char = ""
            continue
        if fm and (fm.group(2)[0] == "~" or "`" not in fm.group(3)):
            fence_char, fence_len, fence_line = fm.group(2)[0], len(fm.group(2)), line_no
            if cur_item is not None: cur_item.has_cont = cur_item.has_fence = True
            elif cur_sec is not None: cur_sec.errors.append(f"line {line_no}: fenced code block outside any bullet item in '## {cur_sec.name}'")
            else: errors.append(f"line {line_no}: unexpected fenced code block in header")
            continue
        placeholders.extend((line_no, pm.group(0)) for pm in PLACEHOLDER_RE.finditer(line))
        if not line.strip(): continue
        if not line[0].isspace() and (hm := HEADING_RE.match(line)):
            hashes, title = hm.group(1), hm.group(2)
            if hashes == "#" and heading is None and cur_sec is None and not header_keys: heading = (line_no, line)
            elif hashes == "#": errors.append(f"line {line_no}: unexpected top-level heading '{line}'")
            elif hashes == "##": cur_sec, cur_item, hdr_list_key = Section(line_no, title), None, None; sections.append(cur_sec)
            else: errors.append(f"line {line_no}: unexpected subheading '{line}' " + (f"in '## {cur_sec.name}'" if cur_sec else "in header"))
            continue
        is_bullet, bullet_body = line.startswith("- ") or line == "-", (line[2:].strip() if line.startswith("- ") else "")
        if cur_sec is None:
            if heading is None: errors.append(f"line {line_no}: unexpected content before '# ' heading")
            elif line[0].isspace():
                if hdr_list_key == "Base and Authorization" and cur_item is not None: cur_item.has_cont = True; cur_item.cont_lines.append(line.strip())
                else: errors.append(f"line {line_no}: unexpected indented prose in header")
            elif is_bullet:
                if hdr_list_key == "Base and Authorization": cur_item = Item(line_no, bullet_body); base_auth.append(cur_item)
                elif hdr_list_key == "Tickets": ticket_items.append(Item(line_no, bullet_body)); cur_item = None
                else: errors.append(f"line {line_no}: unexpected bullet in header outside 'Base and Authorization:'")
            elif km := KEY_LINE_RE.match(line):
                key, val = km.group(1).strip(), km.group(2).strip()
                header_keys.append((line_no, key, val)); hdr_list_key = key if key in {"Base and Authorization", "Tickets"} else None; cur_item = None
            else: errors.append(f"line {line_no}: unexpected prose in header")
        elif line[0].isspace():
            if cur_item is not None: cur_item.has_cont = True; cur_item.cont_lines.append(line.strip())
            else: cur_sec.errors.append(f"line {line_no}: unowned indented text in '## {cur_sec.name}'")
        elif is_bullet: cur_item = Item(line_no, bullet_body); cur_sec.items.append(cur_item)
        else: cur_sec.errors.append(f"line {line_no}: unowned prose in '## {cur_sec.name}'")
    if fence_char: errors.append(f"line {fence_line}: unclosed fenced code block")
    return heading, header_keys, base_auth, ticket_items, sections, errors, placeholders

def validate_labeled_items(items, spec: SectionSpec, scope: str, variant: str, known_cross: set[str], violations: list[str], check_missing: bool = True):
    vals: dict[str, tuple[int, str, bool]] = {}
    for it in items:
        label, val = parse_bullet_label(it.body)
        if label is None: violations.append(f"line {it.line_no}: unlabeled item in {scope}")
        elif label not in spec.allowed: violations.append(f"line {it.line_no}: {'cross-variant' if label in known_cross else 'unexpected'} item '- {label}:' in {scope} for {variant} brief")
        elif label in vals: violations.append(f"line {it.line_no}: duplicate item '- {label}:' in {scope}")
        else:
            vals[label] = (it.line_no, " ".join(p for p in (val, *it.cont_lines) if p).strip(), it.has_cont)
            if not val and not it.has_cont: violations.append(f"line {it.line_no}: empty value for '- {label}:' in {scope}")
    if check_missing: violations.extend(f"missing: required item '- {r}:' in {scope}" for r in spec.required if r not in vals)
    if spec.xor_group:
        present = [n for n in spec.xor_group if n in vals]
        if not present and check_missing: violations.append("missing: required item (" + " or ".join(f"'- {n}:'" for n in spec.xor_group) + f") in {scope}")
        elif len(present) > 1: violations.append(f"line {vals[present[1]][0]}: mutually exclusive items " + " and ".join(f"'- {n}:'" for n in present) + f" cannot both appear in {scope}")
    return vals

def skill_path(raw: str):
    if ".." in re.split(r"[\\/]", raw):
        return None
    if raw.startswith("/") and not raw.startswith(("//", "/\\")):
        return pathlib.PurePosixPath(raw)
    path = pathlib.PureWindowsPath(raw)
    return path if path.is_absolute() else None

def detect_variant(heading, header_keys, sections):
    role_var = role_dir = None
    for _, key, val in header_keys:
        if key == "Role instruction" and (rm := ROLE_RE.match(val)): role_dir, role_var = rm.group(1), ROLE_TO_VARIANT[rm.group(2)]; break
    h_var = heading_variant(heading[1]) if heading else None
    if role_var or h_var: return role_var or h_var, role_var, h_var, role_dir
    keys, secs = {k for _, k, _ in header_keys}, {s.name for s in sections}
    for cond, var in ((keys & {"Ticket", "Tickets"} or "Subagent Models" in secs, "code"), ("Objective" in keys or "Questions" in secs, "read-only"), ("Code Ref" in keys or "Execution" in secs, "runner"), ("Scan Base SHA" in keys, "sweeper")):
        if cond: return var, None, None, None
    return None, None, None, None

def parse_co_dispatch_tickets(ln: int, val: str, items: list[Item], ph_lines: set[int], violations: list[str]) -> list[int] | None:
    if val and items: violations.append(f"line {ln}: header key 'Tickets:' cannot mix inline URLs with bullet items"); return None
    raw = [(ln, tok) for tok in re.split(r"[,\s]+", val) if tok] if val else []
    for it in ([] if val else items):
        if not it.body: violations.append(f"line {it.line_no}: empty bullet item under 'Tickets:'")
        else: raw.append((it.line_no, it.body.strip()))
    if ln in ph_lines or any(el in ph_lines for el, _ in raw): return None
    if len(raw) != 2: violations.append(f"line {ln}: 'Tickets:' must list exactly 2 unique Issue URLs (got {len(raw)})")
    parsed, seen = [], set()
    for el, entry in raw:
        if not (m := ISSUE_URL_RE.match(entry)): violations.append(f"line {el}: invalid Issue URL '{entry}' in 'Tickets:' (expected full Issue URL)"); continue
        key = (m.group(1).lower(), m.group(2).lower(), int(m.group(3)))
        if key in seen: violations.append(f"line {el}: duplicate Ticket URL in 'Tickets:'")
        else: seen.add(key); parsed.append(key)
    if len(parsed) >= 2 and len({(h, r) for h, r, _ in parsed}) > 1: violations.append(f"line {ln}: 'Tickets:' must reference the same repository")
    return [num for _, _, num in parsed] if len(parsed) == len(raw) == 2 else None

def parse_route(label: str, ln: int, value: str, violations: list[str]) -> tuple[str, str] | None:
    if not (m := ROUTE_RE.fullmatch(value)): violations.append(f"line {ln}: invalid route for '- {label}:' (expected providerInstanceId, model and options)"); return None
    inst, model, raw_opts, rmode = m.groups()
    if any(f.casefold() in ROUTE_PLACEHOLDERS for f in (inst, model, rmode) if f): violations.append(f"line {ln}: placeholder in route for '- {label}:'"); return None
    def _reject_const(c: str) -> None: raise ValueError(c)
    try: opts = json.loads(raw_opts, parse_constant=_reject_const)
    except (ValueError, RecursionError): opts = None
    if not isinstance(opts, dict): violations.append(f"line {ln}: invalid JSON object in options for '- {label}:'"); return None
    return inst, model

def _parse_scope_entries(item: Item, lbl: str, violations: list[str]) -> tuple[list[str], bool]:
    _, inline_val = parse_bullet_label(item.body)
    cont, ln, before, entries = [cl for cl in item.cont_lines if cl.strip()], item.line_no, len(violations), []
    def fail_entry(msg: str) -> tuple[list[str], bool]:
        violations.append(f"line {ln}: {msg}"); return [], True
    if inline_val and cont: return fail_entry(f"'- {lbl}:' cannot mix inline paths with indented continuation lines")
    if inline_val:
        if ";" in inline_val and "`" not in inline_val: return fail_entry(f"invalid delimiter ';' in '- {lbl}:' (use commas, backticks or indented '- ' bullets)")
        if "`" not in inline_val:
            for part in inline_val.split(","):
                tok = part.strip()
                if not tok: return fail_entry(f"empty path entry in '- {lbl}:'")
                body = m.group(1).strip() if (m := NEW_PREFIX_RE.match(tok)) else tok
                if re.search(r"\s", body):
                    return fail_entry(f"unexpected whitespace or inline note in '{tok}' for '- {lbl}:' (wrap literal paths containing spaces in backticks; omit prose notes)")
                entries.append(tok)
            return entries, len(violations) > before
        pos, n = 0, len(inline_val)
        while pos < n:
            while pos < n and inline_val[pos] in " \t": pos += 1
            if pos >= n: break
            pfx = ""
            if m := re.match(r"new:[ \t]*", inline_val[pos:], re.I): pfx, pos = "new: ", pos + m.end()
            if pos < n and inline_val[pos] == "`":
                if (end_bt := inline_val.find("`", pos + 1)) == -1: return fail_entry(f"unclosed backtick in '- {lbl}:'")
                if not (inner := inline_val[pos + 1 : end_bt]).strip(): return fail_entry(f"empty backticked path in '- {lbl}:'")
                entries.append(pfx + inner); pos = end_bt + 1
                while pos < n and inline_val[pos] in " \t": pos += 1
                if pos < n:
                    if inline_val[pos] != ",": return fail_entry(f"unexpected trailing text '{inline_val[pos:].strip()}' in '- {lbl}:' (do not attach inline notes to scope paths)")
                    pos += 1
                    if not inline_val[pos:].strip(): return fail_entry(f"trailing comma in '- {lbl}:'")
            else:
                comma = inline_val.find(",", pos)
                raw = (inline_val[pos:] if comma == -1 else inline_val[pos:comma]).strip()
                if not raw: return fail_entry(f"empty path entry in '- {lbl}:'")
                if "`" in raw or re.search(r"\s", raw): return fail_entry(f"invalid syntax or inline note '{raw}' in '- {lbl}:' (wrap literal paths containing spaces or commas in backticks; omit prose notes)")
                entries.append(pfx + raw); pos = n if comma == -1 else comma + 1
                if comma != -1 and not inline_val[pos:].strip(): return fail_entry(f"trailing comma in '- {lbl}:'")
        return entries, len(violations) > before
    for cl in cont:
        s = cl.strip(); s = s[2:].strip() if s.startswith(("- ", "* ", "• ")) else s
        if not s: continue
        pfx = ""
        if nm := NEW_PREFIX_RE.match(s): pfx, s = "new: ", nm.group(1).strip()
        if s.startswith("`"):
            if (end_bt := s.find("`", 1)) == -1: violations.append(f"line {ln}: unclosed backtick in '- {lbl}:'")
            elif s[end_bt + 1 :].strip(): violations.append(f"line {ln}: unexpected trailing text '{s[end_bt + 1 :].strip()}' in '- {lbl}:' (do not attach inline notes to scope paths)")
            elif not s[1:end_bt].strip(): violations.append(f"line {ln}: empty backticked path in '- {lbl}:'")
            else: entries.append(pfx + s[1:end_bt])
        elif "`" in s: violations.append(f"line {ln}: misplaced backtick in '{s}' for '- {lbl}:'")
        elif re.search(r"\s", s): violations.append(f"line {ln}: unexpected whitespace or inline note in '{s}' for '- {lbl}:' (wrap literal paths containing spaces in backticks; omit prose notes)")
        else: entries.append(pfx + s)
    return entries, len(violations) > before

def normalize_scope_path(raw: str) -> tuple[bool, str | None, str | None]:
    tok, is_new = raw.strip(), False
    if nm := NEW_PREFIX_RE.match(tok): is_new, tok = True, nm.group(1).strip()
    if not tok: return is_new, None, "empty path"
    path, error = relative_path(tok)
    return is_new, path, error

_git = lambda repo, env, *args: subprocess.run(["git", "-C", repo, *args], env=env, capture_output=True, encoding="utf-8", errors="replace")

def validate_code_scope_paths(scope_sec, scope_vals, ba_vals, ph_lines, repo, base_ref, violations) -> str | None:
    if scope_sec is None: return None
    item_by_label: dict[str, Item] = {}
    for it in scope_sec.items:
        lbl, _ = parse_bullet_label(it.body)
        if lbl in {"Allowed Files", "Investigation Scope", "Exclusions"} and lbl not in item_by_label: item_by_label[lbl] = it
    to_check: list[tuple[int, str, bool, str]] = []
    for lbl in ("Allowed Files", "Investigation Scope", "Exclusions"):
        if lbl not in item_by_label or lbl not in scope_vals: continue
        it, (ln, eff_val, _) = item_by_label[lbl], scope_vals[lbl]
        if ln in ph_lines or PLACEHOLDER_RE.search(eff_val): continue
        if it.has_fence: violations.append(f"line {ln}: fenced code blocks are forbidden in '- {lbl}:'"); continue
        entries, had_err = _parse_scope_entries(it, lbl, violations)
        if had_err: continue
        if not entries:
            violations.append(f"line {ln}: " + (f"'- Exclusions:' must name concrete paths or 'none' (not fenced-only or empty)" if lbl == "Exclusions" else f"'- {lbl}:' must name at least one concrete relative path")); continue
        if len(entries) == 1 and entries[0].strip().lower() in EMPTY_TOKENS:
            if lbl != "Exclusions": violations.append(f"line {ln}: '- {lbl}:' must name concrete relative paths (not '{entries[0]}')")
            continue
        for raw_entry in entries:
            if PLACEHOLDER_RE.search(raw_entry): continue
            is_new, norm, err = normalize_scope_path(raw_entry)
            if is_new and lbl != "Allowed Files": violations.append(f"line {ln}: 'new:' prefix is only allowed in '- Allowed Files:' (found in '- {lbl}:')")
            elif err is not None: violations.append(f"line {ln}: invalid path in '- {lbl}:': {err}")
            elif lbl != "Exclusions" and norm is not None: to_check.append((ln, lbl, is_new, norm))
    if not to_check: return None
    if not repo or not repo.strip():
        violations.append("missing: Code Train brief requires non-empty '--repo <target-repo>' to verify scope paths against the dispatch base"); return None
    eff_base = (base_ref or "").strip()
    if not eff_base:
        if (wb := ba_vals.get("Worktree Base")) is None: return None
        wb_ln, wb_val, _ = wb
        if wb_ln in ph_lines or PLACEHOLDER_RE.search(wb_val): return None
        if not wb_val.strip(): violations.append(f"line {wb_ln}: '- Worktree Base:' must name a concrete Git ref (not fenced-only or empty)"); return None
        eff_base = wb_val.strip()
    env = git_env()
    if (top := _git(repo, env, "rev-parse", "--show-toplevel")).returncode != 0 or not top.stdout.strip():
        return f"cannot resolve Git repository '{repo}': {top.stderr.strip() or f'not a Git repository: {repo}'}"
    repo_root = top.stdout.strip()
    if (rev := _git(repo_root, env, "rev-parse", "--verify", "--end-of-options", f"{eff_base}^{{commit}}")).returncode != 0:
        return f"cannot resolve base ref '{eff_base}' in '{repo_root}': {rev.stderr.strip() or f'invalid base ref {eff_base}'}"
    commit = rev.stdout.strip()
    exists_at = lambda p: _git(repo_root, env, "cat-file", "-e", f"{commit}:{p}").returncode == 0
    for ln, lbl, is_new, norm in to_check:
        norm = git_path(norm, exists_at)
        exists = exists_at(norm)
        if is_new:
            top_seg = norm.split("/", 1)[0]
            if exists: violations.append(f"line {ln}: path '{norm}' in '- {lbl}:' already exists at '{eff_base}'; drop the 'new:' prefix")
            elif exists_at(top_seg): violations.append(f"line {ln}: top-level path '{top_seg}' already exists at '{eff_base}'; cover '{norm}' via the existing module directory instead of 'new:'")
        elif not exists:
            hint = " (prefix with 'new:' only for a Ticket-mandated new top-level module or root file)" if lbl == "Allowed Files" else ""
            violations.append(f"line {ln}: path '{norm}' in '- {lbl}:' does not exist at '{eff_base}'{hint}")
    return None

def validate_brief(text: str, *, visual: bool = False, repo: str | None = None, base_ref: str | None = None):
    heading, header_keys, base_auth, ticket_items, sections, violations, placeholders = parse_brief(text)
    ph_lines, bad = {ln for ln, _ in placeholders}, lambda ln, msg: violations.append(f"line {ln}: {msg}")
    violations.extend(f"line {ln}: placeholder: unexpanded placeholder '{tok}'" for ln, tok in placeholders)
    variant, role_var, h_var, role_dir = detect_variant(heading, header_keys, sections)
    if heading is None: violations.append("missing: '# ' heading")
    if variant is None:
        violations.append("missing: unrecognized Dispatch Brief variant (expected Code Train, Read-only Train, Sweeper, or Runner Train)")
        for sec in sections: violations.extend(sec.errors)
        return None, violations, [], None
    if visual and variant != "code": violations.append("--visual requires a Code Train Brief")
    spec = VARIANTS[variant]
    if heading is not None and h_var != variant:
        bad(heading[0], f"invalid heading format for {variant} brief" if h_var is None else f"cross-variant heading ({h_var}) conflicts with {variant} brief")

    allowed_hdr, seen_hdr = {*spec.header_req, *spec.header_xor}, {}
    for ln, key, val in header_keys:
        seen_hdr.setdefault(key, []).append((ln, val))
        if key not in allowed_hdr: bad(ln, f"{'cross-variant' if key in ALL_HEADER_KEYS else 'unexpected'} header key '{key}:' in {variant} brief")
        elif len(seen_hdr[key]) > 1: bad(ln, f"duplicate header key '{key}:'")
        elif key == "Base and Authorization" and val: bad(ln, "'Base and Authorization:' must not have an inline value")
        elif (key == "Tickets" and not val and not ticket_items) or (key not in {"Base and Authorization", "Tickets"} and not val): bad(ln, f"empty value for header key '{key}:'")
    violations.extend(f"missing: required header key '{r}:'" for r in spec.header_req if r not in seen_hdr)
    if spec.header_xor:
        present = [k for k in spec.header_xor if k in seen_hdr]
        if not present: violations.append("missing: required header key (" + " or ".join(f"'{k}:'" for k in spec.header_xor) + ")")
        elif len(present) > 1: bad(seen_hdr[present[1]][0][0], "mutually exclusive header keys " + " and ".join(f"'{k}:'" for k in present) + " cannot both appear")
    if variant != "code": violations.extend(f"line {it.line_no}: cross-variant item under 'Tickets:' forbidden in {variant} brief" for it in ticket_items)

    if "Role instruction" in seen_hdr:
        r_ln, r_val = seen_hdr["Role instruction"][0]
        if r_val and not PLACEHOLDER_RE.search(r_val):
            if role_var is None: bad(r_ln, f"invalid 'Role instruction:' (expected 'Read <skill-dir>/docs/roles/{spec.role_file} first.')")
            elif role_var != variant: bad(r_ln, f"cross-variant 'Role instruction:' points to {VARIANTS[role_var].role_file}, expected {spec.role_file}")
            elif role_dir and not skill_path(role_dir): bad(r_ln, "'Role instruction:' must use an absolute skill directory path")
    if "Skill dir" in seen_hdr:
        s_ln, s_val = seen_hdr["Skill dir"][0]
        if s_val and not PLACEHOLDER_RE.search(s_val):
            if not skill_path(s_val): bad(s_ln, "'Skill dir:' must be an absolute path")
            elif role_dir and not PLACEHOLDER_RE.search(role_dir) and skill_path(role_dir) != skill_path(s_val): bad(s_ln, "'Skill dir:' does not match skill directory in 'Role instruction:'")

    ba_vals = validate_labeled_items(base_auth, spec.base_auth, "'Base and Authorization:'", variant, ALL_BASE_AUTH, violations, "Base and Authorization" in seen_hdr) if spec.base_auth else {}
    if not spec.base_auth: violations.extend(f"line {it.line_no}: cross-variant item under 'Base and Authorization:' forbidden in {variant} brief" for it in base_auth)

    seen_secs, sec_vals, known_cross = {}, {}, ALL_BASE_AUTH | ALL_SECTION_ITEMS
    for sec in sections:
        violations.extend(sec.errors)
        if sec.name not in spec.sections: bad(sec.line_no, f"{'cross-variant' if sec.name in ALL_SECTIONS else 'unexpected'} section '## {sec.name}' in {variant} brief"); continue
        is_dup = sec.name in seen_secs
        if is_dup: bad(sec.line_no, f"duplicate section '## {sec.name}'")
        else: seen_secs[sec.name] = sec
        sec_spec = spec.sections[sec.name]
        if sec_spec.kind == "list":
            if not is_dup and not sec.items: bad(sec.line_no, f"section '## {sec.name}' requires at least one '- ' item")
            for it in sec.items:
                if not it.body and not it.has_cont: bad(it.line_no, f"empty bullet item in '## {sec.name}'")
                elif (lbl := parse_bullet_label(it.body)[0]) in ALL_RESERVED_LABELS: bad(it.line_no, f"cross-variant item '- {lbl}:' forbidden in '## {sec.name}'")
        else:
            vals = validate_labeled_items(sec.items, sec_spec, f"'## {sec.name}'", variant, known_cross, violations, check_missing=not is_dup)
            if not is_dup: sec_vals[sec.name] = vals
    violations.extend(f"missing: required section '## {r}'" for r, rule in spec.sections.items() if not rule.optional_section and r not in seen_secs)

    git_error: str | None = None
    if variant == "code":
        models, scope = sec_vals.get("Subagent Models", {}), sec_vals.get("Scope", {})
        direct = sec_vals.get("Gates", {}).get("Direct Final Gate")
        if direct and (direct[2] or direct[1] not in {"local-cache", "loopback", "docker"}):
            bad(direct[0], "invalid '- Direct Final Gate:' (expected local-cache, loopback or docker on one line)")
        elif direct and "Gate Runner" in models:
            bad(models["Gate Runner"][0], "'- Gate Runner:' conflicts with '- Direct Final Gate:'")
        if not direct and "Gate Runner" not in models and "Subagent Models" in seen_secs:
            violations.append("missing: required item '- Gate Runner:' in '## Subagent Models'")
        if deps := sec_vals.get("Environment", {}).get("Worktree Dependencies"):
            if deps[1].lower() in ROUTE_PLACEHOLDERS or not deps[1]:
                bad(deps[0], "'- Worktree Dependencies:' requires an approved source and preparation method")
        git_error = validate_code_scope_paths(seen_secs.get("Scope"), scope, ba_vals, ph_lines, repo, base_ref, violations)
        has_tickets, has_joint, ticket_nums, single_issue = "Tickets" in seen_hdr, "Joint Delivery" in ba_vals, None, None
        if "Ticket" in seen_hdr:
            t_ln, t_val = seen_hdr["Ticket"][0]
            if t_val and t_ln not in ph_lines and not (single_issue := ISSUE_URL_RE.fullmatch(t_val)): bad(t_ln, f"invalid Issue URL '{t_val}' in 'Ticket:' (expected full Issue URL)")
        if has_tickets and (seen_hdr["Tickets"][0][1] or ticket_items): ticket_nums = parse_co_dispatch_tickets(*seen_hdr["Tickets"][0], ticket_items, ph_lines, violations)
        if heading is not None and h_var == "code":
            if jm := CODE_JOINT_RE.match(heading[1]):
                h1, h2 = int(jm.group(1)), int(jm.group(2))
                if h1 == h2: bad(heading[0], f"duplicate Ticket number '#{h1}' in co-dispatch heading")
                if "Ticket" in seen_hdr and not has_tickets: bad(heading[0], "co-dispatch heading requires 'Tickets:' instead of 'Ticket:'")
                elif ticket_nums and {h1, h2} != set(ticket_nums): bad(heading[0], f"co-dispatch heading Tickets (#{h1}, #{h2}) must match 'Tickets:'")
            elif has_tickets: bad(heading[0], "co-dispatch brief heading must list both Tickets (e.g. '#a+#b')")
            elif single_issue and (sh := CODE_SINGLE_RE.match(heading[1])) and sh.group(1).lstrip("0") != single_issue.group(3).lstrip("0"):
                bad(heading[0], f"heading Ticket #{sh.group(1)} must match 'Ticket:' Issue #{single_issue.group(3)}")
        if has_tickets and "Base and Authorization" in seen_hdr and not has_joint: violations.append("missing: required item '- Joint Delivery:' in 'Base and Authorization:' for co-dispatch brief")
        elif has_joint and not has_tickets: bad(ba_vals["Joint Delivery"][0], "'- Joint Delivery:' requires 'Tickets:' (co-dispatch brief)")
        if has_joint:
            jd_ln, jd_val, jd_cont = ba_vals["Joint Delivery"]
            if (not jd_val and jd_cont) or (jd_val and not PLACEHOLDER_RE.search(jd_val)):
                jdm = JOINT_DELIVERY_RE.fullmatch(jd_val.strip())
                jd_nums = [int(jdm.group(1)), int(jdm.group(2))] if jdm else []
                if not jdm or jd_nums[0] == jd_nums[1]: bad(jd_ln, "invalid '- Joint Delivery:' value (expected '#a, #b (authorized batch policy)')")
                elif ticket_nums and set(jd_nums) != set(ticket_nums): bad(jd_ln, "'- Joint Delivery:' Ticket numbers must match 'Tickets:'")
        if migration := ba_vals.get("Migration Authorization"):
            if migration[1] != "allowed":
                bad(migration[0], "invalid '- Migration Authorization:' value (expected 'allowed')")
        if has_tickets or has_joint:
            for lbl, src in (("Investigation Scope", scope), ("Test-infra Ticket", ba_vals), ("Migration Authorization", ba_vals), ("Visual Baseline", scope)):
                if lbl in src: bad(src[lbl][0], f"'- {lbl}:' is incompatible with co-dispatch")
        if rm := models.get("Review Mode"):
            rm_ln, rm_val, rm_cont = rm
            if rm_val == "standard-dual" and "Review B" not in models: violations.append("missing: required item '- Review B:' in '## Subagent Models' for 'Review Mode: standard-dual'")
            elif rm_val == "degraded-single" and "Review B" in models: bad(models["Review B"][0], "'- Review B:' is forbidden in '## Subagent Models' under 'Review Mode: degraded-single'")
            elif rm_val not in {"standard-dual", "degraded-single"} and (rm_val or rm_cont) and rm_ln not in ph_lines: bad(rm_ln, f"invalid 'Review Mode:' value '{rm_val}' (expected 'standard-dual' or 'degraded-single')")
        routes = {lbl: parse_route(lbl, ln, val, violations) for lbl, (ln, val, _) in models.items() if lbl != "Review Mode"}
        if models.get("Review Mode", (0, "", False))[1] == "standard-dual" and routes.get("Review A") is not None and routes["Review A"] == routes.get("Review B"):
            bad(models["Review B"][0], "'- Review A:' and '- Review B:' use the same providerInstanceId and model")
        if (visual or (heading is not None and bool(VISUAL_HEADING_RE.match(heading[1]))) or "Capture Evidence" in scope or "Visual Baseline" in scope or any(v in models for v in VIEWER_LABELS)) and "Subagent Models" in seen_secs:
            violations.extend(f"missing: required visual item '- {v}:' in '## Subagent Models'" for v in VIEWER_LABELS if v not in models)
    elif variant == "runner":
        if "Code Ref" in seen_hdr:
            cr_ln, cr_val = seen_hdr["Code Ref"][0]
            if cr_val and not PLACEHOLDER_RE.search(cr_val) and not PINNED_REF_RE.fullmatch(cr_val):
                bad(cr_ln, f"mutable or invalid 'Code Ref:' value '{cr_val}' (expected full 40/64-hex commit SHA or [image@]sha256:<64-hex>)")
        if rl := sec_vals.get("Execution", {}).get("Resource Lock"):
            rl_ln, rl_val, rl_cont = rl
            if (not rl_val and rl_cont) or (rl_val and not PLACEHOLDER_RE.search(rl_val) and rl_val.lstrip("-• ").strip().lower() in {"", *EMPTY_TOKENS}):
                bad(rl_ln, f"'- Resource Lock:' must name a concrete exclusive lock (not '{rl_val or '<fenced-only>'}')")
    warnings = [f"WARN: {variant} brief length is {len(text)} chars (exceeds {LENGTH_LIMIT}-char guideline)"] if spec.length_warn and len(text) > LENGTH_LIMIT else []
    return variant, violations, warnings, git_error

def main() -> None:
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace", newline="\n")
    ap = BriefArgParser(prog="check-brief.py", usage="check-brief.py [--visual] [--repo <dir>] [--base <ref>] [file]", allow_abbrev=False)
    ap.add_argument("--visual", action="store_true", help="require both Viewer routes in a Code Train Brief")
    ap.add_argument("--repo", default=None, help="verify Code Train scope paths against this Git repository")
    ap.add_argument("--base", default=None, help="Git base ref for --repo path checks (defaults to Worktree Base)")
    ap.add_argument("file", nargs="?")
    ns = ap.parse_args()
    if ns.repo is not None and not ns.repo.strip(): ap.error("--repo must be a non-empty directory path")
    if ns.base and not ns.repo: ap.error("--base requires --repo")
    try: raw = sys.stdin.buffer.read() if ns.file in (None, "-") else pathlib.Path(ns.file).read_bytes()
    except OSError as exc: sys.exit(f"check-brief.py: cannot read input: {exc.strerror}")
    text = raw.decode("utf-8", errors="replace")
    variant, violations, warnings, git_error = validate_brief(text, visual=ns.visual, repo=ns.repo, base_ref=ns.base)
    if git_error: sys.stderr.write(f"check-brief.py: {git_error}\n"); sys.exit(65)
    if violations: print("\n".join([*warnings, *violations, f"FAIL: {len(violations)} violation(s); do not dispatch"])); sys.exit(1)
    print("\n".join([*warnings, f"PASS ({variant}, {len(text)} chars)"]))

if __name__ == "__main__": main()
