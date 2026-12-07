#!/usr/bin/env python3
# Usage: check-brief.py [--visual] [file]
# Validates a Dispatch Brief against babbage/docs/ticket-template.md.
# Exits 0 on pass (warning on Code/Sweeper/Runner > 3,500 chars), 1 on violations, 64 on usage errors.
from __future__ import annotations
import argparse, dataclasses, json, pathlib, re, sys

LENGTH_LIMIT = 3500
FENCE_RE = re.compile(r"^([ \t]*)(`{3,}|~{3,})(.*)$")
HEADING_RE = re.compile(r"^(#{1,6})[ \t]+(.+?)[ \t]*$")
KEY_LINE_RE = re.compile(r"^([A-Za-z][A-Za-z0-9 /-]*):(.*)$")
ROLE_RE = re.compile(r"^Read (.+)/docs/roles/(coder|explorer|sweeper-execute|runner)\.md first\.$")
CODE_SINGLE_HEADING_RE = re.compile(r"^# (?!(?:Read-only|Sweep|Run)\s*\|)[^#|]*[^\s#|][^#|]*#(\d+)\s*\|\s*\S")
CODE_JOINT_HEADING_RE = re.compile(r"^# (?!(?:Read-only|Sweep|Run)\s*\|)[^#|]*[^\s#|][^#|]*#(\d+)\+#(\d+)\s*\|\s*\S")
JOINT_DELIVERY_RE = re.compile(r"^#(\d+)(?:\s*,\s*|\s*\+\s*)#(\d+)\s*\(\s*authorized batch policy\s*\)$", re.I)
RUNNER_HEADING_RE = re.compile(r"^# Run \| [^|\s]+ \| .*\S")
VISUAL_HEADING_RE = re.compile(r"^# (?:\[visual\]|【视觉】)", re.I)
ISSUE_URL_RE = re.compile(r"^https?://([^/\s?#\\]+)/([^/\s?#\\]+/[^/\s?#\\]+)/issues/(\d+)/?$", re.I)
ROUTE_RE = re.compile(
    r"providerInstanceId=`([^`\s]+)`,\s*model=`([^`\s]+)`,\s*options=`(.*?)`"
    r"(?:,\s*runtimeMode=`([^`\s]+)`)?"
)
ABS_PATH_RE = re.compile(r"^(?:/|[A-Za-z]:[/\\])")
PLACEHOLDER_RE = re.compile(r"<(?!(?:https?://|mailto:|/))(\.{3}|[^\W\d_][^<>=\n\"'@]*[^\W_]|[^\W\d_])>")
HEX_SHA_RE = re.compile(r"^[0-9a-f]{40}(?:[0-9a-f]{24})?$", re.I)
DIGEST_REF_RE = re.compile(r"^(?:\S+@)?sha256:[0-9a-f]{64}$", re.I)
EMPTY_VALUE_TOKENS = frozenset({"none", "n/a", "na", "null", "nil", "empty", "—"})
ROUTE_PLACEHOLDERS = EMPTY_VALUE_TOKENS | {"tbd", "todo", "placeholder"}
VIEWER_LABELS = ("Viewer: Baseline Screenshot", "Viewer: Visual Review")
ROLE_TO_VARIANT = {"coder": "code", "explorer": "read-only", "sweeper-execute": "sweeper", "runner": "runner"}
BASE_AUTH_REQ = ("Worktree Base", "PR Base", "Direct Test Evidence")

@dataclasses.dataclass(frozen=True)
class SectionSpec:
    kind: str; required: tuple[str, ...] = (); optional: tuple[str, ...] = (); xor_group: tuple[str, ...] = ()
    @property
    def allowed(self) -> set[str]: return {*self.required, *self.optional, *self.xor_group}

@dataclasses.dataclass(frozen=True)
class VariantSpec:
    role_file: str; header_req: tuple[str, ...]; base_auth: SectionSpec | None; sections: dict[str, SectionSpec]; length_warn: bool
    header_xor: tuple[str, ...] = ()

VARIANTS: dict[str, VariantSpec] = {
    "code": VariantSpec(
        "coder.md", ("Role instruction", "Skill dir", "Tower Thread", "Base and Authorization"),
        SectionSpec("labeled", BASE_AUTH_REQ, ("PR-only brake", "Test-infra Ticket", "Joint Delivery")),
        {
            "Scope": SectionSpec("labeled", ("Required Reads",), ("Exclusions", "Capture Evidence", "Visual Baseline"), ("Allowed Files", "Investigation Scope")),
            "Gates": SectionSpec("labeled", ("Iteration Check", "Final Gate")),
            "Isolated Resources": SectionSpec("list"),
            "Subagent Models": SectionSpec("labeled", ("Review Mode", "Review A", "Gate Runner"), ("Review B", "Review Fallback", *VIEWER_LABELS)),
        }, True, ("Ticket", "Tickets"),
    ),
    "read-only": VariantSpec(
        "explorer.md", ("Role instruction", "Skill dir", "Tower Thread", "Objective"), None,
        {"Scope": SectionSpec("labeled", ("Search Scope",)), "Questions": SectionSpec("list")}, False,
    ),
    "sweeper": VariantSpec(
        "sweeper-execute.md", ("Role instruction", "Skill dir", "Tower Thread", "Scan Base SHA", "Base and Authorization"),
        SectionSpec("labeled", BASE_AUTH_REQ),
        {"Scope": SectionSpec("labeled", ("Allowed Files", "Exclusions")), "Gates": SectionSpec("labeled", ("Final Gate",)), "Isolated Resources": SectionSpec("list")}, True,
    ),
    "runner": VariantSpec(
        "runner.md", ("Role instruction", "Skill dir", "Tower Thread", "Code Ref"), None,
        {"Execution": SectionSpec("labeled", ("Run Authorization", "Artifact Storage", "Resource Lock", "Run Budget", "Abort Conditions", "Run Commands", "Pass Criteria"))}, True,
    ),
}
ALL_HEADER_KEYS = {k for s in VARIANTS.values() for k in (*s.header_req, *s.header_xor)}
ALL_BASE_AUTH = {k for s in VARIANTS.values() if s.base_auth for k in s.base_auth.allowed}
ALL_SECTIONS = {n for s in VARIANTS.values() for n in s.sections}
ALL_SECTION_ITEMS = {(n, k) for s in VARIANTS.values() for n, sp in s.sections.items() for k in sp.allowed}
ALL_RESERVED_LABELS = ALL_HEADER_KEYS | ALL_BASE_AUTH | {k for _, k in ALL_SECTION_ITEMS}

@dataclasses.dataclass
class Item:
    line_no: int; body: str; has_cont: bool = False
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
        if body.startswith(label + ":"):
            return label, body[len(label) + 1 :].strip()
    m = KEY_LINE_RE.match(body)
    return (m.group(1).strip(), m.group(2).strip()) if m else (None, body.strip())

def heading_variant(raw: str) -> str | None:
    if re.match(r"^# Read-only \| .*\S", raw): return "read-only"
    if re.match(r"^# Sweep \| .*\S", raw): return "sweeper"
    if RUNNER_HEADING_RE.match(raw): return "runner"
    return "code" if (CODE_SINGLE_HEADING_RE.match(raw) or CODE_JOINT_HEADING_RE.match(raw)) else None

def is_pinned_code_ref(val: str) -> bool:
    return bool(HEX_SHA_RE.fullmatch(val) or DIGEST_REF_RE.fullmatch(val))

def parse_brief(text: str):
    heading: tuple[int, str] | None = None
    header_keys, base_auth_items, ticket_items, sections, errors, placeholders = [], [], [], [], [], []
    fence_char, fence_len, fence_line, hdr_list_key, cur_sec, cur_item = "", 0, 0, None, None, None

    for line_no, raw in enumerate(text.split("\n"), 1):
        line = raw.rstrip("\r")
        fm = FENCE_RE.match(line)
        if fence_char:
            if fm and fm.group(2)[0] == fence_char and len(fm.group(2)) >= fence_len and not fm.group(3).strip():
                fence_char = ""
            continue
        if fm and (fm.group(2)[0] == "~" or "`" not in fm.group(3)):
            fence_char, fence_len, fence_line = fm.group(2)[0], len(fm.group(2)), line_no
            if cur_item is not None:
                cur_item.has_cont = True
            elif cur_sec is not None:
                cur_sec.errors.append(f"line {line_no}: fenced code block outside any bullet item in '## {cur_sec.name}'")
            else:
                errors.append(f"line {line_no}: unexpected fenced code block in header")
            continue

        placeholders.extend((line_no, pm.group(0)) for pm in PLACEHOLDER_RE.finditer(line))
        if not line.strip():
            continue

        if not line[0].isspace() and (hm := HEADING_RE.match(line)):
            hashes, title = hm.group(1), hm.group(2)
            if hashes == "#":
                if heading is None and cur_sec is None and not header_keys:
                    heading = (line_no, line)
                else:
                    errors.append(f"line {line_no}: unexpected top-level heading '{line}'")
            elif hashes == "##":
                cur_sec = Section(line_no, title)
                sections.append(cur_sec)
                cur_item, hdr_list_key = None, None
            else:
                where = f"in '## {cur_sec.name}'" if cur_sec else "in header"
                errors.append(f"line {line_no}: unexpected subheading '{line}' {where}")
            continue

        if cur_sec is None:
            if heading is None:
                errors.append(f"line {line_no}: unexpected content before '# ' heading")
            elif line[0].isspace():
                if hdr_list_key == "Base and Authorization" and cur_item is not None:
                    cur_item.has_cont = True
                    cur_item.cont_lines.append(line.strip())
                else:
                    errors.append(f"line {line_no}: unexpected indented prose in header")
            elif line.startswith("- ") or line == "-":
                if hdr_list_key == "Base and Authorization":
                    cur_item = Item(line_no, line[2:].strip() if line.startswith("- ") else "")
                    base_auth_items.append(cur_item)
                elif hdr_list_key == "Tickets":
                    ticket_items.append(Item(line_no, line[2:].strip() if line.startswith("- ") else ""))
                    cur_item = None
                else:
                    errors.append(f"line {line_no}: unexpected bullet in header outside 'Base and Authorization:'")
            elif km := KEY_LINE_RE.match(line):
                key, val = km.group(1).strip(), km.group(2).strip()
                header_keys.append((line_no, key, val))
                hdr_list_key = key if key in {"Base and Authorization", "Tickets"} else None
                cur_item = None
            else:
                errors.append(f"line {line_no}: unexpected prose in header")
        elif line[0].isspace():
            if cur_item is not None:
                cur_item.has_cont = True
                cur_item.cont_lines.append(line.strip())
            else:
                cur_sec.errors.append(f"line {line_no}: unowned indented text in '## {cur_sec.name}'")
        elif line.startswith("- ") or line == "-":
            cur_item = Item(line_no, line[2:].strip() if line.startswith("- ") else "")
            cur_sec.items.append(cur_item)
        else:
            cur_sec.errors.append(f"line {line_no}: unowned prose in '## {cur_sec.name}'")

    if fence_char:
        errors.append(f"line {fence_line}: unclosed fenced code block")
    return heading, header_keys, base_auth_items, ticket_items, sections, errors, placeholders

def validate_labeled_items(
    items: list[Item], spec: SectionSpec, scope_label: str, variant: str,
    known_cross: set[str], violations: list[str], check_missing: bool = True,
) -> dict[str, tuple[int, str, bool]]:
    vals: dict[str, tuple[int, str, bool]] = {}
    for item in items:
        label, val = parse_bullet_label(item.body)
        if label is None:
            violations.append(f"line {item.line_no}: unlabeled item in {scope_label}")
        elif label not in spec.allowed:
            kind = "cross-variant item" if label in known_cross else "unexpected item"
            violations.append(f"line {item.line_no}: {kind} '- {label}:' in {scope_label} for {variant} brief")
        elif label in vals:
            violations.append(f"line {item.line_no}: duplicate item '- {label}:' in {scope_label}")
        else:
            eff_val = " ".join(p for p in (val, *item.cont_lines) if p).strip()
            vals[label] = (item.line_no, eff_val, item.has_cont)
            if not val and not item.has_cont:
                violations.append(f"line {item.line_no}: empty value for '- {label}:' in {scope_label}")
    if check_missing:
        violations.extend(f"missing: required item '- {r}:' in {scope_label}" for r in spec.required if r not in vals)
    if spec.xor_group:
        present = [n for n in spec.xor_group if n in vals]
        if not present and check_missing:
            opts = " or ".join(f"'- {n}:'" for n in spec.xor_group)
            violations.append(f"missing: required item ({opts}) in {scope_label}")
        elif len(present) > 1:
            both = " and ".join(f"'- {n}:'" for n in present)
            violations.append(f"line {vals[present[1]][0]}: mutually exclusive items {both} cannot both appear in {scope_label}")
    return vals

def detect_variant(heading, header_keys, sections):
    role_var, role_dir = None, None
    for _, key, val in header_keys:
        if key == "Role instruction" and (rm := ROLE_RE.match(val)):
            role_dir, role_var = rm.group(1), ROLE_TO_VARIANT[rm.group(2)]
            break
    h_var = heading_variant(heading[1]) if heading else None
    if role_var or h_var:
        return role_var or h_var, role_var, h_var, role_dir
    keys, secs = {k for _, k, _ in header_keys}, {s.name for s in sections}
    if "Ticket" in keys or "Tickets" in keys or "Subagent Models" in secs:
        return "code", None, None, None
    if "Objective" in keys or "Questions" in secs:
        return "read-only", None, None, None
    if "Code Ref" in keys or "Execution" in secs:
        return "runner", None, None, None
    return ("sweeper" if "Scan Base SHA" in keys else None), None, None, None

def parse_co_dispatch_tickets(ln: int, val: str, items: list[Item], ph_lines: set[int], violations: list[str]) -> list[int] | None:
    if val and items:
        violations.append(f"line {ln}: header key 'Tickets:' cannot mix inline URLs with bullet items")
        return None
    raw_entries: list[tuple[int, str]] = []
    if val:
        raw_entries = [(ln, tok.strip()) for tok in re.split(r"[,\s]+", val) if tok.strip()]
    else:
        for it in items:
            if not it.body:
                violations.append(f"line {it.line_no}: empty bullet item under 'Tickets:'")
            else:
                raw_entries.append((it.line_no, it.body.strip()))
    if any(el in ph_lines for el, _ in raw_entries) or ln in ph_lines:
        return None
    if len(raw_entries) != 2:
        violations.append(f"line {ln}: 'Tickets:' must list exactly 2 unique Issue URLs (got {len(raw_entries)})")
    parsed: list[tuple[str, str, int]] = []
    seen: set[tuple[str, str, int]] = set()
    for el, entry in raw_entries:
        m = ISSUE_URL_RE.match(entry)
        if not m:
            violations.append(f"line {el}: invalid Issue URL '{entry}' in 'Tickets:' (expected full Issue URL)")
            continue
        key = (m.group(1).lower(), m.group(2).lower(), int(m.group(3)))
        if key in seen:
            violations.append(f"line {el}: duplicate Ticket URL in 'Tickets:'")
        else:
            seen.add(key)
            parsed.append(key)
    if len(parsed) >= 2 and len({(h, r) for h, r, _ in parsed}) > 1:
        violations.append(f"line {ln}: 'Tickets:' must reference the same repository")
    return [num for _, _, num in parsed] if len(parsed) == 2 and len(raw_entries) == 2 else None

def reject_json_constant(value: str) -> None:
    raise ValueError(f"invalid JSON constant: {value}")

def parse_route(label: str, line_no: int, value: str, violations: list[str]) -> tuple[str, str] | None:
    match = ROUTE_RE.fullmatch(value)
    if not match:
        violations.append(f"line {line_no}: invalid route for '- {label}:' (expected providerInstanceId, model and options)")
        return None
    instance, model, raw_options, runtime_mode = match.groups()
    if any(field.casefold() in ROUTE_PLACEHOLDERS for field in (instance, model, runtime_mode) if field):
        violations.append(f"line {line_no}: placeholder in route for '- {label}:'")
        return None
    try:
        options = json.loads(raw_options, parse_constant=reject_json_constant)
    except (ValueError, RecursionError):
        options = None
    if not isinstance(options, dict):
        violations.append(f"line {line_no}: invalid JSON object in options for '- {label}:'")
        return None
    return instance, model

def validate_brief(text: str, *, visual: bool = False) -> tuple[str | None, list[str], list[str]]:
    heading, header_keys, base_auth_items, ticket_items, sections, violations, placeholders = parse_brief(text)
    ph_lines = {ln for ln, _ in placeholders}
    violations.extend(f"line {ln}: placeholder: unexpanded placeholder '{tok}'" for ln, tok in placeholders)
    variant, role_var, h_var, role_dir = detect_variant(heading, header_keys, sections)
    if heading is None:
        violations.append("missing: '# ' heading")
    if variant is None:
        violations.append("missing: unrecognized Dispatch Brief variant (expected Code Train, Read-only Train, Sweeper, or Runner Train)")
        for sec in sections:
            violations.extend(sec.errors)
        return None, violations, []
    if visual and variant != "code":
        violations.append("--visual requires a Code Train Brief")

    spec = VARIANTS[variant]
    if heading is not None and h_var != variant:
        msg = f"invalid heading format for {variant} brief" if h_var is None else f"cross-variant heading ({h_var}) conflicts with {variant} brief"
        violations.append(f"line {heading[0]}: {msg}")

    allowed_hdr = {*spec.header_req, *spec.header_xor}
    seen_hdr: dict[str, list[tuple[int, str]]] = {}
    for ln, key, val in header_keys:
        seen_hdr.setdefault(key, []).append((ln, val))
        if key not in allowed_hdr:
            kind = "cross-variant header key" if key in ALL_HEADER_KEYS else "unexpected header key"
            violations.append(f"line {ln}: {kind} '{key}:' in {variant} brief")
        elif len(seen_hdr[key]) > 1:
            violations.append(f"line {ln}: duplicate header key '{key}:'")
        elif key == "Base and Authorization" and val:
            violations.append(f"line {ln}: 'Base and Authorization:' must not have an inline value")
        elif key == "Tickets":
            if not val and not ticket_items:
                violations.append(f"line {ln}: empty value for header key 'Tickets:'")
        elif key != "Base and Authorization" and not val:
            violations.append(f"line {ln}: empty value for header key '{key}:'")
    violations.extend(f"missing: required header key '{r}:'" for r in spec.header_req if r not in seen_hdr)
    if spec.header_xor:
        present_hdr = [k for k in spec.header_xor if k in seen_hdr]
        if not present_hdr:
            opts = " or ".join(f"'{k}:'" for k in spec.header_xor)
            violations.append(f"missing: required header key ({opts})")
        elif len(present_hdr) > 1:
            both = " and ".join(f"'{k}:'" for k in present_hdr)
            violations.append(f"line {seen_hdr[present_hdr[1]][0][0]}: mutually exclusive header keys {both} cannot both appear")
    if variant != "code":
        violations.extend(f"line {it.line_no}: cross-variant item under 'Tickets:' forbidden in {variant} brief" for it in ticket_items)

    if "Role instruction" in seen_hdr:
        r_ln, r_val = seen_hdr["Role instruction"][0]
        if r_val and not PLACEHOLDER_RE.search(r_val):
            if role_var is None:
                violations.append(f"line {r_ln}: invalid 'Role instruction:' (expected 'Read <skill-dir>/docs/roles/{spec.role_file} first.')")
            elif role_var != variant:
                violations.append(f"line {r_ln}: cross-variant 'Role instruction:' points to {VARIANTS[role_var].role_file}, expected {spec.role_file}")
            elif role_dir and not ABS_PATH_RE.match(role_dir):
                violations.append(f"line {r_ln}: 'Role instruction:' must use an absolute skill directory path")
    if "Skill dir" in seen_hdr:
        s_ln, s_val = seen_hdr["Skill dir"][0]
        if s_val and not PLACEHOLDER_RE.search(s_val):
            if not ABS_PATH_RE.match(s_val):
                violations.append(f"line {s_ln}: 'Skill dir:' must be an absolute path")
            elif role_dir and not PLACEHOLDER_RE.search(role_dir) and role_dir.rstrip("/\\") != s_val.rstrip("/\\"):
                violations.append(f"line {s_ln}: 'Skill dir:' does not match skill directory in 'Role instruction:'")

    ba_vals: dict[str, tuple[int, str, bool]] = {}
    if spec.base_auth is not None:
        ba_vals = validate_labeled_items(base_auth_items, spec.base_auth, "'Base and Authorization:'", variant, ALL_BASE_AUTH, violations, "Base and Authorization" in seen_hdr)
    else:
        violations.extend(f"line {it.line_no}: cross-variant item under 'Base and Authorization:' forbidden in {variant} brief" for it in base_auth_items)

    seen_secs: dict[str, Section] = {}
    sec_vals: dict[str, dict[str, tuple[int, str, bool]]] = {}
    for sec in sections:
        violations.extend(sec.errors)
        if sec.name not in spec.sections:
            kind = "cross-variant section" if sec.name in ALL_SECTIONS else "unexpected section"
            violations.append(f"line {sec.line_no}: {kind} '## {sec.name}' in {variant} brief")
            continue
        is_dup = sec.name in seen_secs
        if is_dup:
            violations.append(f"line {sec.line_no}: duplicate section '## {sec.name}'")
        else:
            seen_secs[sec.name] = sec
        sec_spec = spec.sections[sec.name]
        if sec_spec.kind == "list":
            if not is_dup and not sec.items:
                violations.append(f"line {sec.line_no}: section '## {sec.name}' requires at least one '- ' item")
            for it in sec.items:
                if not it.body and not it.has_cont:
                    violations.append(f"line {it.line_no}: empty bullet item in '## {sec.name}'")
                elif (lbl := parse_bullet_label(it.body)[0]) in ALL_RESERVED_LABELS:
                    violations.append(f"line {it.line_no}: cross-variant item '- {lbl}:' forbidden in '## {sec.name}'")
        else:
            known_cross = ALL_BASE_AUTH | {k for _, k in ALL_SECTION_ITEMS}
            vals = validate_labeled_items(sec.items, sec_spec, f"'## {sec.name}'", variant, known_cross, violations, check_missing=not is_dup)
            if not is_dup:
                sec_vals[sec.name] = vals
    violations.extend(f"missing: required section '## {r}'" for r in spec.sections if r not in seen_secs)

    if variant == "code":
        models, scope = sec_vals.get("Subagent Models", {}), sec_vals.get("Scope", {})
        has_tickets, has_joint = "Tickets" in seen_hdr, "Joint Delivery" in ba_vals
        ticket_nums: list[int] | None = None
        single_issue = None
        if "Ticket" in seen_hdr:
            t_ln, t_val = seen_hdr["Ticket"][0]
            if t_val and t_ln not in ph_lines:
                single_issue = ISSUE_URL_RE.fullmatch(t_val)
                if not single_issue:
                    violations.append(f"line {t_ln}: invalid Issue URL '{t_val}' in 'Ticket:' (expected full Issue URL)")
        if has_tickets:
            t_ln, t_val = seen_hdr["Tickets"][0]
            if t_val or ticket_items:
                ticket_nums = parse_co_dispatch_tickets(t_ln, t_val, ticket_items, ph_lines, violations)
        if heading is not None and h_var == "code":
            if jm := CODE_JOINT_HEADING_RE.match(heading[1]):
                h1, h2 = int(jm.group(1)), int(jm.group(2))
                if h1 == h2:
                    violations.append(f"line {heading[0]}: duplicate Ticket number '#{h1}' in co-dispatch heading")
                if "Ticket" in seen_hdr and not has_tickets:
                    violations.append(f"line {heading[0]}: co-dispatch heading requires 'Tickets:' instead of 'Ticket:'")
                elif ticket_nums and {h1, h2} != set(ticket_nums):
                    violations.append(f"line {heading[0]}: co-dispatch heading Tickets (#{h1}, #{h2}) must match 'Tickets:'")
            elif has_tickets:
                violations.append(f"line {heading[0]}: co-dispatch brief heading must list both Tickets (e.g. '#a+#b')")
            elif single_issue and (single_heading := CODE_SINGLE_HEADING_RE.match(heading[1])):
                heading_num, issue_num = single_heading.group(1), single_issue.group(3)
                if heading_num.lstrip("0") != issue_num.lstrip("0"):
                    violations.append(f"line {heading[0]}: heading Ticket #{heading_num} must match 'Ticket:' Issue #{issue_num}")
        if has_tickets and "Base and Authorization" in seen_hdr and not has_joint:
            violations.append("missing: required item '- Joint Delivery:' in 'Base and Authorization:' for co-dispatch brief")
        elif has_joint and not has_tickets:
            violations.append(f"line {ba_vals['Joint Delivery'][0]}: '- Joint Delivery:' requires 'Tickets:' (co-dispatch brief)")
        if has_joint:
            jd_ln, jd_val, jd_cont = ba_vals["Joint Delivery"]
            if (not jd_val and jd_cont) or (jd_val and not PLACEHOLDER_RE.search(jd_val)):
                jdm = JOINT_DELIVERY_RE.fullmatch(jd_val.strip())
                jd_nums = [int(jdm.group(1)), int(jdm.group(2))] if jdm else []
                if not jdm or jd_nums[0] == jd_nums[1]:
                    violations.append(f"line {jd_ln}: invalid '- Joint Delivery:' value (expected '#a, #b (authorized batch policy)')")
                elif ticket_nums and set(jd_nums) != set(ticket_nums):
                    violations.append(f"line {jd_ln}: '- Joint Delivery:' Ticket numbers must match 'Tickets:'")
        if has_tickets or has_joint:
            if "Investigation Scope" in scope:
                violations.append(f"line {scope['Investigation Scope'][0]}: '- Investigation Scope:' is incompatible with co-dispatch")
            if "Test-infra Ticket" in ba_vals:
                violations.append(f"line {ba_vals['Test-infra Ticket'][0]}: '- Test-infra Ticket:' is incompatible with co-dispatch")
            if "Visual Baseline" in scope:
                violations.append(f"line {scope['Visual Baseline'][0]}: '- Visual Baseline:' is incompatible with co-dispatch")
        review_mode = models.get("Review Mode")
        if review_mode:
            rm_ln, rm_val, rm_cont = review_mode
            if rm_val == "standard-dual" and "Review B" not in models:
                violations.append("missing: required item '- Review B:' in '## Subagent Models' for 'Review Mode: standard-dual'")
            elif rm_val == "degraded-single" and "Review B" in models:
                violations.append(f"line {models['Review B'][0]}: '- Review B:' is forbidden in '## Subagent Models' under 'Review Mode: degraded-single'")
            elif rm_val not in {"standard-dual", "degraded-single"} and (rm_val or rm_cont) and not any(ln == rm_ln for ln, _ in placeholders):
                violations.append(f"line {rm_ln}: invalid 'Review Mode:' value '{rm_val}' (expected 'standard-dual' or 'degraded-single')")
        routes: dict[str, tuple[str, str] | None] = {}
        for label, (line_no, value, _) in models.items():
            if label != "Review Mode":
                routes[label] = parse_route(label, line_no, value, violations)
        if review_mode and review_mode[1] == "standard-dual":
            review_a = routes.get("Review A")
            if review_a is not None and review_a == routes.get("Review B"):
                violations.append(f"line {models['Review B'][0]}: '- Review A:' and '- Review B:' use the same providerInstanceId and model")
        is_visual = (
            visual or (heading is not None and bool(VISUAL_HEADING_RE.match(heading[1])))
            or "Capture Evidence" in scope or "Visual Baseline" in scope or any(v in models for v in VIEWER_LABELS)
        )
        if is_visual and "Subagent Models" in seen_secs:
            violations.extend(f"missing: required visual item '- {v}:' in '## Subagent Models'" for v in VIEWER_LABELS if v not in models)
    elif variant == "runner":
        if "Code Ref" in seen_hdr:
            cr_ln, cr_val = seen_hdr["Code Ref"][0]
            if cr_val and not PLACEHOLDER_RE.search(cr_val) and not is_pinned_code_ref(cr_val):
                violations.append(f"line {cr_ln}: mutable or invalid 'Code Ref:' value '{cr_val}' (expected full 40/64-hex commit SHA or [image@]sha256:<64-hex>)")
        exec_vals = sec_vals.get("Execution", {})
        if "Resource Lock" in exec_vals:
            rl_ln, rl_val, rl_cont = exec_vals["Resource Lock"]
            rl_norm = rl_val.lstrip("-• ").strip().lower()
            if (not rl_val and rl_cont) or (rl_val and not PLACEHOLDER_RE.search(rl_val) and rl_norm in {"", *EMPTY_VALUE_TOKENS}):
                violations.append(f"line {rl_ln}: '- Resource Lock:' must name a concrete exclusive lock (not '{rl_val or '<fenced-only>'}')")

    warnings = [f"WARN: {variant} brief length is {len(text)} chars (exceeds {LENGTH_LIMIT}-char guideline)"] if spec.length_warn and len(text) > LENGTH_LIMIT else []
    return variant, violations, warnings

def main() -> None:
    ap = BriefArgParser(prog="check-brief.py", usage="check-brief.py [--visual] [file]", allow_abbrev=False)
    ap.add_argument("--visual", action="store_true", help="require both Viewer routes in a Code Train Brief")
    ap.add_argument("file", nargs="?")
    ns = ap.parse_args()
    try:
        raw = sys.stdin.buffer.read() if (ns.file is None or ns.file == "-") else pathlib.Path(ns.file).read_bytes()
    except OSError as exc:
        sys.exit(f"check-brief.py: cannot read input: {exc.strerror}")
    text = raw.decode("utf-8", errors="replace")
    variant, violations, warnings = validate_brief(text, visual=ns.visual)
    if violations:
        print("\n".join([*warnings, *violations, f"FAIL: {len(violations)} violation(s); do not dispatch"]))
        sys.exit(1)
    print("\n".join([*warnings, f"PASS ({variant}, {len(text)} chars)"]))
    sys.exit(0)

if __name__ == "__main__":
    main()
