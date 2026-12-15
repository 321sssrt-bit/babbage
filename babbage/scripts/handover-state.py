#!/usr/bin/env python3
# Immutable handover snapshots, decision ledger and auxiliary Merged Train Index (ADR 0020).
from __future__ import annotations
import argparse, contextlib, datetime, hashlib, json, os, pathlib, re, sys, tempfile
sys.dont_write_bytecode = True
from state_io import fail, parse_utc, require, scope_lock, state_path

SCHEMA, POINTER_SCHEMA = "babbage.handover.snapshot.v1", "babbage.handover.pointer.v1"
LAUNCH_ID_RE = re.compile(r"^[A-Za-z0-9._-]{1,128}$")
SNAP_NAME_RE = re.compile(r"^gen-([1-9][0-9]*)-([A-Za-z0-9._-]{1,128})\.json$")
SHA256_RE, POS_INT_RE = re.compile(r"^[0-9a-f]{64}$"), re.compile(r"^[1-9][0-9]*$")
DECISION_COLS = ("event_id", "decision_id", "generation", "scope", "status", "expiry", "evidence_ref", "text")
MERGED_COLS = ("ticket", "pr_url", "head_sha", "train_thread_id", "merged_at", "generation")
REPO_REF = r"[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?/(?!\.{1,2}[/#])[A-Za-z0-9_.-]+"
TICKET_RE = re.compile(rf"(?:{REPO_REF})?#[1-9][0-9]*")
PR_RE = re.compile(rf"https://[A-Za-z0-9.-]+/({REPO_REF})/pull/[1-9][0-9]*")
VALID_STATUS = frozenset({"active", "closed", "expired", "superseded"})
VALID_BATCH_STATE = frozenset({"Continuous Advance", "PR-only Brake", "Stopped"})
BOARD_ENUMS = {
    "Report Delivery": frozenset({"Queue", "Pull Reports"}), "Origin": frozenset({"Dispatched", "Taken Over"}),
    "Train Type": frozenset({"Code Train", "Read-only Train", "Sweeper", "Runner Train"}),
    "Status": frozenset({"Watching", "Running", "Frozen Dirty", "Braked: Awaiting CI", "Awaiting Visual Review", "Low Score", "Repair Limit", "Awaiting Adjudication", "Braked: Awaiting Merge"}),
}
ENVELOPE_KEYS = frozenset("schema projectId batchId generation launchRequestId as_of ledger_event_count ledger_bytes ledger_sha256 sha256".split())
HANDOVER_KEYS = frozenset({"Skill dir", "Tower Runtime Mode", "Routing Cooldowns", "Pool Cursors", "Project Ledger", "User Decisions", "Batch State", "Authorized Ticket Scope", "Target Base", "Merged Batch Tickets", "In-Flight Board", "Active Direct Subagents", "Pending Work"})
BOARD_REQ = frozenset({"Train", "Wave", "Runtime Mode", "Report Delivery", "Ticket", "Allowed Files", "PR", "Origin", "Train Type", "Visual Workflow", "Status", "PR Repair Batches Used"})
BOARD_KEYS = BOARD_REQ | frozenset({"Co-dispatch Overlap", "Member Ticket State", "Test Infrastructure Authorization", "Migration Authorization", "Isolated Resources", "Run ID", "Code Ref", "Job Handle", "Resource Lock", "Budget Remaining", "Last Progress / Artifacts", "Pending Review SHA", "Presented Visual SHA", "Clean Rebase Records"})
REBASE_KEYS = ("old_base", "old_head", "new_base", "new_head", "gate_result")
POINTER_COUNTS = (("In-Flight Trains", "In-Flight Board"), ("Active Decisions", "User Decisions"), ("Active Direct Subagents", "Active Direct Subagents"), ("Merged Batch Tickets", "Merged Batch Tickets"))
POINTER_MAX_LINES, POINTER_MAX_CHARS = 30, 2500

class ArgParser(argparse.ArgumentParser):
    def error(self, message: str) -> None: self.print_usage(sys.stderr); fail(message, 64)

def check_enum(value: object, label: str, allowed: frozenset[str]) -> str:
    if not isinstance(value, str) or value not in allowed:
        fail(f"{label} invalid: {value!r}; expected one of: {', '.join(sorted(allowed))}")
    return value
is_int = lambda v, lo=0, hi=None: isinstance(v, int) and not isinstance(v, bool) and v >= lo and (hi is None or v <= hi)
is_present = lambda v: (bool(v.strip()) and v.strip().lower() != "none") if isinstance(v, str) else (isinstance(v, dict) and any(is_present(k) and is_present(x) for k, x in v.items()))
def check_str(val: object, label: str, allow_empty: bool = False) -> str:
    require(isinstance(val, str) and not any(c in val for c in "\t\n\r\0"), f"{label} invalid string")
    require(allow_empty or bool(val.strip()), f"{label} must be non-empty")
    return val
def validate_expiry(raw: object, label: str = "expiry") -> str:
    val = check_str(raw, label)
    if val.startswith("event:"): require(bool(val[6:].strip()), f"{label} event:<text> requires text")
    elif val != "none": parse_utc(val, label)
    return val
def validate_identity(pid: object, bid: object, gen: object, lid: object | None = None):
    p, b = check_str(pid, "projectId"), check_str(bid, "batchId")
    require(is_int(gen, 1), "generation must be >= 1")
    require(lid is None or (isinstance(lid, str) and bool(LAUNCH_ID_RE.fullmatch(lid))), "invalid launchRequestId")
    return p, b, gen, lid
scope_hash = lambda pid, bid: hashlib.sha256(json.dumps([pid, bid], ensure_ascii=False, separators=(",", ":")).encode("utf-8")).hexdigest()[:16]
def scope_dir(pid: str, bid: str) -> pathlib.Path:
    return state_path(pathlib.Path("babbage", "handovers", scope_hash(pid, bid)))

def ensure_scope_dir(sdir: pathlib.Path) -> None:
    sdir.mkdir(parents=True, exist_ok=True)
    for d in (sdir.parent.parent, sdir.parent, sdir):
        require(not d.is_symlink() and d.is_dir(), f"unsafe state dir: {d}")
        if os.name == "posix": os.chmod(d, 0o700)

def scan_snapshots(sdir: pathlib.Path) -> list[tuple[int, str, pathlib.Path]]:
    found = []
    for e in sorted(sdir.iterdir()) if sdir.exists() else ():
        if e.name.startswith("gen-") and e.name.endswith(".json"):
            m = SNAP_NAME_RE.fullmatch(e.name)
            require(not e.is_symlink() and e.is_file() and m is not None, f"invalid snapshot entry: {e.name}")
            found.append((int(m.group(1)), m.group(2), e))
    return found

def validate_decision(row: object, label: str) -> dict:
    require(isinstance(row, dict) and set(row) == set(DECISION_COLS) and is_int(row["generation"], 1), f"{label} invalid")
    st = check_enum(row["status"], f"{label}.status", VALID_STATUS)
    return {**{k: check_str(row[k], f"{label}.{k}") for k in ("event_id", "decision_id", "scope", "evidence_ref")},
            "generation": row["generation"], "status": st, "expiry": validate_expiry(row["expiry"], f"{label}.expiry"),
            "text": check_str(row["text"], f"{label}.text", allow_empty=(st != "active"))}

def read_ledger(path: pathlib.Path) -> tuple[list[dict], bytes]:
    if not path.exists(): return [], b""
    require(not path.is_symlink() and path.is_file(), f"unsafe ledger path: {path}")
    raw = path.read_bytes()
    if not raw: return [], raw
    require(raw.endswith(b"\n"), "truncated decisions.tsv")
    try: text = raw.decode("utf-8")
    except UnicodeDecodeError as exc: fail(f"invalid UTF-8 in decisions.tsv: {exc}")
    rows, seen = [], set()
    for idx, line in enumerate(text[:-1].split("\n"), 1):
        cols = line.split("\t")
        require(len(cols) == 8 and bool(POS_INT_RE.fullmatch(cols[2])), f"decisions.tsv:{idx}: malformed row")
        row = validate_decision(dict(zip(DECISION_COLS, (cols[0], cols[1], int(cols[2]), *cols[3:]))), f"decisions.tsv:{idx}")
        require(row["event_id"] not in seen, f"decisions.tsv:{idx}: duplicate event_id {row['event_id']}")
        seen.add(row["event_id"]); rows.append(row)
    return rows, raw

def verify_ledger_watermark(snap: dict, ledger: pathlib.Path, rows: list[dict], raw: bytes) -> None:
    require(snap["ledger_event_count"] == 0 or ledger.exists(), "missing decisions.tsv for sealed snapshot")
    require(len(rows) >= snap["ledger_event_count"] and len(raw) >= snap["ledger_bytes"]
            and hashlib.sha256(raw[: snap["ledger_bytes"]]).hexdigest() == snap["ledger_sha256"], "decisions.tsv watermark mismatch")
    require(all(r["generation"] > snap["generation"] for r in rows[snap["ledger_event_count"] :]), "retired late event")

def verify_prior_ledger(snaps, gen: int, ledger: pathlib.Path, rows: list[dict], raw: bytes) -> None:
    if prior := [s for s in snaps if s[0] < gen]:
        verify_ledger_watermark(load_verified_snapshot(max(prior, key=lambda x: x[0])[2]), ledger, rows, raw)

def fold_decisions(rows: list[dict], as_of: datetime.datetime, base: list[dict] | None = None) -> list[dict]:
    latest = {d["decision_id"]: d for d in (base or ())}
    for r in rows: latest[r["decision_id"]] = r
    return sorted((r for r in latest.values() if r["status"] == "active" and (r["expiry"] == "none" or r["expiry"].startswith("event:") or parse_utc(r["expiry"], "expiry") > as_of)), key=lambda d: d["decision_id"])

canonical_sha256 = lambda obj: hashlib.sha256(json.dumps({k: v for k, v in obj.items() if k != "sha256"}, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")).hexdigest()

def validate_board_item(item: object, idx: int) -> None:
    require(isinstance(item, dict) and not (set(item) - BOARD_KEYS) and not (BOARD_REQ - set(item)), f"Board[{idx}] keys")
    check_str(item["Train"], f"Board[{idx}].Train"); check_str(item["Runtime Mode"], f"Board[{idx}].Runtime Mode")
    require(is_int(item["Wave"], 1) and is_int(item["PR Repair Batches Used"], 0, 2), f"Board[{idx}] int invalid")
    for k, allowed in BOARD_ENUMS.items(): check_enum(item[k], f"Board[{idx}].{k}", allowed)
    require(isinstance(item["Visual Workflow"], bool) or item["Visual Workflow"] in ("yes", "no"), f"Board[{idx}].Visual Workflow expected true, false, yes or no")
    if item["Train Type"] == "Runner Train" and item["Status"] in ("Running", "Frozen Dirty"):
        require(is_present(item.get("Resource Lock")), f"Board[{idx}] Runner Train requires Resource Lock")
    tkt = item["Ticket"]
    if isinstance(tkt, list):
        members = [x.strip() for x in tkt if isinstance(x, str) and x.strip()]
        require(len(tkt) == 2 and len(members) == 2, f"Board[{idx}].Ticket list invalid")
    else:
        require(isinstance(tkt, str) and bool(tkt.strip()), f"Board[{idx}].Ticket invalid")
        members = [p.strip() for p in re.sub(r"\s*\([^)]*\)\s*$", "", tkt).split("+") if p.strip()] if "+" in tkt else []
    migration = item.get("Migration Authorization")
    if migration not in (None, "none"):
        require(is_present(tkt) and not members and item["Train Type"] == "Code Train" and migration == "allowed",
                f"Board[{idx}] Migration Authorization requires a single Code Train Ticket and 'allowed'")
    if members:
        ov, mts = item.get("Co-dispatch Overlap"), item.get("Member Ticket State")
        require(len(members) == 2 and members[0] != members[1] and (is_present(ov) or (isinstance(ov, list) and any(is_present(x) for x in ov))), f"Board[{idx}] Co-dispatch")
        if isinstance(mts, dict): ok_mts = all(m in mts and is_present(mts[m]) for m in members)
        elif isinstance(mts, str):
            hits = [re.search(rf"(?<!\w){re.escape(m)}(?!\w)\s*(?:->|=>|[:=\-])\s*([^\s,;+]+)", mts) for m in members]
            ok_mts = all(h and is_present(h.group(1)) and h.group(1) not in members and bool(re.search(r"\w", h.group(1))) for h in hits)
        else: ok_mts = False
        require(ok_mts, f"Board[{idx}] Member Ticket State must cover both Co-dispatch tickets")
    af = item["Allowed Files"]
    require(((isinstance(af, str) and bool(af.strip())) or (isinstance(af, list) and bool(af) and all(isinstance(x, str) and x.strip() for x in af)))
            and (item["PR"] is None or isinstance(item["PR"], str)), f"Board[{idx}] Allowed Files/PR invalid")
    if (reb := item.get("Clean Rebase Records")) is not None:
        require(isinstance(reb, list) and all(isinstance(r, dict) and all(isinstance(r.get(k), str) and r[k].strip() for k in REBASE_KEYS) for r in reb), f"Board[{idx}].Clean Rebase Records requires {REBASE_KEYS}")

def validate_snapshot(data: object, require_envelope: bool) -> dict:
    allowed = HANDOVER_KEYS | (ENVELOPE_KEYS if require_envelope else set())
    require(isinstance(data, dict) and "Drain Set" not in data and not (set(data) - allowed) and not (HANDOVER_KEYS - set(data)), "snapshot keys")
    for k in ("Skill dir", "Tower Runtime Mode", "Authorized Ticket Scope", "Target Base"): check_str(data[k], k)
    check_enum(data["Batch State"], "Batch State", VALID_BATCH_STATE)
    if data["Project Ledger"] is not None: check_str(data["Project Ledger"], "Project Ledger", allow_empty=True)
    require(all(isinstance(data[k], (list, dict)) for k in ("Routing Cooldowns", "Pool Cursors", "Pending Work")), "structured field")
    require(not (isinstance(data["Pending Work"], dict) and "Drain Set" in data["Pending Work"]), "Drain Set forbidden")
    require(all(isinstance(data[k], list) for k in ("Merged Batch Tickets", "In-Flight Board", "Active Direct Subagents", "User Decisions")), "list required")
    for i, item in enumerate(data["In-Flight Board"]): validate_board_item(item, i)
    for i, dec in enumerate(data["User Decisions"]): validate_decision(dec, f"User Decisions[{i}]")
    if require_envelope:
        require(not (ENVELOPE_KEYS - set(data)) and data["schema"] == SCHEMA, "invalid snapshot envelope")
        require(is_int(data["ledger_event_count"], 0) and is_int(data["ledger_bytes"], 0), "invalid ledger watermark")
        validate_identity(data["projectId"], data["batchId"], data["generation"], data["launchRequestId"]); parse_utc(data["as_of"], "as_of")
        lsha, sha = data["ledger_sha256"], data["sha256"]
        require(isinstance(lsha, str) and bool(SHA256_RE.fullmatch(lsha)), "invalid ledger_sha256")
        require(isinstance(sha, str) and bool(SHA256_RE.fullmatch(sha)) and sha == canonical_sha256(data), "sha256 mismatch")
    return data

def load_verified_snapshot(path: pathlib.Path) -> dict:
    m = SNAP_NAME_RE.fullmatch(path.name)
    require(not path.is_symlink() and not path.parent.is_symlink() and path.is_file() and m is not None, f"invalid snapshot: {path}")
    try: data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc: fail(f"unreadable or corrupt snapshot: {exc}")
    snap = validate_snapshot(data, require_envelope=True)
    require(snap["generation"] == int(m.group(1)) and snap["launchRequestId"] == m.group(2) and path.parent.name == scope_hash(snap["projectId"], snap["batchId"]), "snapshot path/identity mismatch")
    return snap

def build_pointer(snap: dict, snap_path: pathlib.Path) -> str:
    req_pairs = (
        ("Pointer Schema", POINTER_SCHEMA), ("Skill dir", snap["Skill dir"]), ("Generation", f"Gen {snap['generation'] + 1}"),
        ("Project ID", snap["projectId"]), ("Batch ID", snap["batchId"]), ("Snapshot Generation", snap["generation"]),
        ("Launch Request ID", snap["launchRequestId"]), ("Snapshot Path", check_str(str(snap_path.resolve()), "snapshot path")),
        ("Snapshot SHA-256", snap["sha256"]), ("As Of", snap["as_of"]), ("Batch State", snap["Batch State"]), ("Target Base", snap["Target Base"]),
    )
    lines = [f"[Tower Handover v2] Read {snap['Skill dir'].rstrip('/')}/SKILL.md and {snap['Skill dir'].rstrip('/')}/docs/handover.md, then take over as Tower.", *(f"{k}: {v}" for k, v in req_pairs)]
    fits = lambda ls: len((t := "\n".join(ls) + "\n").splitlines()) <= POINTER_MAX_LINES and len(t) <= POINTER_MAX_CHARS
    require(fits(lines), "required pointer exceeds limit")
    optional = ([f"Project Ledger: {snap['Project Ledger']}"] if is_present(snap["Project Ledger"]) else []) + [f"{lbl}: {len(snap[key])}" for lbl, key in POINTER_COUNTS if snap[key]]
    for opt in optional:
        if fits([*lines, opt]): lines.append(opt)
    return "\n".join(lines) + "\n"

def serialize_snapshot(payload: dict, pid: str, bid: str, gen: int, lid: str, as_of: str, as_of_dt: datetime.datetime, rows: list[dict], ledger_raw: bytes):
    snap = {**payload, "schema": SCHEMA, "projectId": pid, "batchId": bid, "generation": gen, "launchRequestId": lid,
            "as_of": as_of, "ledger_event_count": len(rows), "ledger_bytes": len(ledger_raw),
            "ledger_sha256": hashlib.sha256(ledger_raw).hexdigest(), "User Decisions": fold_decisions(rows, as_of_dt)}
    snap["sha256"] = canonical_sha256(snap)
    return snap, (json.dumps(snap, ensure_ascii=False, sort_keys=True, indent=2) + "\n").encode("utf-8")

def write_once_file(sdir: pathlib.Path, final: pathlib.Path, data_bytes: bytes) -> str:
    fd, tmp = tempfile.mkstemp(dir=sdir, prefix=".tmp-")
    try:
        with os.fdopen(fd, "wb") as out:
            if os.name == "posix": os.fchmod(fd, 0o600)
            out.write(data_bytes)
            out.flush()
            os.fsync(fd)
        try:
            os.link(tmp, final)
        except FileExistsError:
            require(not final.is_symlink() and final.is_file() and final.read_bytes() == data_bytes, "immutable conflict")
            return "idempotent"
        except OSError as exc:
            fail(f"cannot publish snapshot: {exc}; use a writable filesystem supporting hard links (e.g. NTFS) and retry")
        if os.name == "posix":
            dfd = os.open(sdir, os.O_RDONLY)
            try: os.fsync(dfd)
            finally: os.close(dfd)
        return "written"
    finally:
        with contextlib.suppress(FileNotFoundError): os.unlink(tmp)

def append_tsv(path: pathlib.Path, cols: tuple[str, ...], rows: list[dict]) -> None:
    data = "".join("\t".join(str(row[c]) for c in cols) + "\n" for row in rows).encode("utf-8")
    with open(path, "ab", buffering=0, opener=lambda p, flags: os.open(p, flags, 0o600)) as out:
        if os.name == "posix": os.fchmod(out.fileno(), 0o600)
        require(out.write(data) == len(data), f"short write to {path.name}")
        os.fsync(out.fileno())

def check_ticket(ticket: object, label: str) -> str:
    require(isinstance(ticket, str) and TICKET_RE.fullmatch(ticket), f"{label}: expected #N or owner/repo#N")
    return ticket

def merged_row(ticket, pr_url, head_sha, train_thread_id, merged_at, generation, *, label: str) -> dict:
    pr = PR_RE.fullmatch(pr_url)
    require(pr, f"{label}: invalid pr_url")
    ref = check_ticket(ticket, label).lower()
    if ref.startswith(pr[1].lower() + "#"): ref = ref[len(pr[1]):]
    require(re.fullmatch("[0-9a-f]{40}", head_sha), f"{label}: invalid head_sha")
    check_str(train_thread_id, f"{label}.train_thread_id")
    parse_utc(merged_at, f"{label}.merged_at")
    require(POS_INT_RE.fullmatch(str(generation)), f"{label}: invalid generation")
    return dict(zip(MERGED_COLS, (ref, pr_url.lower(), head_sha, train_thread_id, merged_at, int(generation))))

def check_merged_pr(groups: dict, row: dict) -> None:
    first = groups.setdefault(row["pr_url"], row)
    require(all(row[k] == first[k] for k in MERGED_COLS[2:]),
            f"conflicting merge records for {row['pr_url']}")

def read_merged(path: pathlib.Path) -> tuple[dict, dict]:
    require(not path.is_symlink() and path.is_file(), "missing or unsafe merged-trains.tsv")
    rows, groups, last_gen = {}, {}, 0
    with path.open("rb") as src:
        for i, line in enumerate(src, 1):
            label = f"{path.name}:{i}"
            require(line.endswith(b"\n"), f"{label}: truncated row")
            try: cols = line[:-1].decode("utf-8").split("\t")
            except UnicodeDecodeError: fail(f"{label}: invalid UTF-8")
            require(len(cols) == len(MERGED_COLS), f"{label}: expected six columns")
            row = merged_row(*cols, label=label)
            key = row["pr_url"], row["ticket"]
            require(key not in rows, f"{label}: duplicate merged ticket")
            require(row["generation"] >= last_gen, f"{label}: generation decreased")
            check_merged_pr(groups, row)
            rows[key], last_gen = row, row["generation"]
    require(rows, "empty merged-trains.tsv")
    return rows, groups

def cmd_record_merged(args: argparse.Namespace) -> None:
    pid, bid, gen, _ = validate_identity(args.project_id, args.batch_id, args.generation)
    batch = [merged_row(t, args.pr_url, args.head_sha, args.train_thread_id, args.merged_at, gen,
                        label="record-merged") for t in args.ticket]
    require(len({r["ticket"] for r in batch}) == len(batch), "expected distinct tickets")
    sdir = scope_dir(pid, bid); ensure_scope_dir(sdir)
    path = sdir / "merged-trains.tsv"
    with scope_lock(sdir, exclusive=True):
        require(all(sg < gen for sg, _, _ in scan_snapshots(sdir)), f"generation {gen} is retired")
        # Distinguish first use (including pre-index scopes) from a lost index.
        started = sdir / ".merged-trains-started"
        rows, groups = read_merged(path) if started.exists() or path.exists() or path.is_symlink() else ({}, {})
        require(all(r["generation"] <= gen for r in rows.values()), f"generation {gen} is retired")
        pending = []
        for row in batch:
            prior = rows.get((row["pr_url"], row["ticket"]))
            require(prior is None or prior == row, f"conflicting replay for {row['ticket']}")
            if prior is None: pending.append(row)
        for row in pending: check_merged_pr(groups, row)
        if pending: append_tsv(path, MERGED_COLS, pending)
        if not started.exists(): started.touch(mode=0o600, exist_ok=False)
    print(json.dumps({"status": "appended" if pending else "duplicate", "path": str(path), "rows": batch}))

def cmd_list_merged(args: argparse.Namespace) -> None:
    pid, bid, _, _ = validate_identity(args.project_id, args.batch_id, 1 if args.generation is None else args.generation)
    sdir = scope_dir(pid, bid)
    require(sdir.is_dir(), "missing scope for merged-trains.tsv")
    with scope_lock(sdir, exclusive=False):
        rows, _ = read_merged(sdir / "merged-trains.tsv")
    print(json.dumps([r for r in rows.values() if args.generation is None or r["generation"] == args.generation]))

def cmd_append(args: argparse.Namespace) -> None:
    pid, bid, gen, _ = validate_identity(args.project_id, args.batch_id, args.generation)
    row = validate_decision({**{k: getattr(args, k) for k in DECISION_COLS if k != "generation"}, "generation": gen}, "append")
    sdir = scope_dir(pid, bid); ensure_scope_dir(sdir); ledger = sdir / "decisions.tsv"
    with scope_lock(sdir, exclusive=True):
        snaps = scan_snapshots(sdir); require(all(sg < gen for sg, _, _ in snaps), f"generation {gen} is retired")
        rows, ledger_raw = read_ledger(ledger); verify_prior_ledger(snaps, gen, ledger, rows, ledger_raw)
        if ex := next((r for r in rows if r["event_id"] == row["event_id"]), None):
            require(ex == row, f"conflicting replay for event_id {row['event_id']}")
            print(json.dumps({"status": "duplicate", "path": str(ledger), "event_id": row["event_id"]}, ensure_ascii=False)); return
        append_tsv(ledger, DECISION_COLS, [row])
    print(json.dumps({"status": "appended", "path": str(ledger), "event_id": row["event_id"]}, ensure_ascii=False))

def cmd_write(args: argparse.Namespace) -> None:
    pid, bid, gen, lid = validate_identity(args.project_id, args.batch_id, args.generation, args.launch_id)
    assert lid is not None; as_of_dt = parse_utc(args.as_of, "--as-of")
    try: payload = json.loads(sys.stdin.read() if args.input == "-" else pathlib.Path(args.input).read_text(encoding="utf-8"))
    except (OSError, UnicodeDecodeError, json.JSONDecodeError) as exc: fail(f"invalid input: {exc}")
    require(isinstance(payload, dict) and not payload.get("User Decisions"), "object without inline User Decisions required")
    payload = validate_snapshot({**payload, "User Decisions": []}, require_envelope=False)
    sdir = scope_dir(pid, bid); ensure_scope_dir(sdir); ledger, final = sdir / "decisions.tsv", sdir / f"gen-{gen}-{lid}.json"
    with scope_lock(sdir, exclusive=True):
        snaps = scan_snapshots(sdir); require(all(sg != gen or slid == lid for sg, slid, _ in snaps), f"competing launchRequestId for generation {gen}")
        rows, ledger_raw = read_ledger(ledger)
        replay = final.exists() or final.is_symlink()
        if replay:
            ex_snap = load_verified_snapshot(final); verify_ledger_watermark(ex_snap, ledger, rows, ledger_raw)
            snap, data_bytes = serialize_snapshot(payload, pid, bid, gen, lid, args.as_of, as_of_dt, rows[: ex_snap["ledger_event_count"]], ledger_raw[: ex_snap["ledger_bytes"]])
            require(final.read_bytes() == data_bytes, f"immutable snapshot byte mismatch: {final}")
        else:
            require(all(sg < gen for sg, _, _ in snaps), f"cannot write generation {gen} after newer snapshot")
            for i, ticket in enumerate(payload["Merged Batch Tickets"]):
                check_ticket(ticket, f"Merged Batch Tickets[{i}]")
            for i, item in enumerate(payload["In-Flight Board"]):
                if item.get("Migration Authorization") == "allowed":
                    check_ticket(item["Ticket"], f"Board[{i}].Ticket with Migration Authorization")
            verify_prior_ledger(snaps, gen, ledger, rows, ledger_raw)
            require(all(r["generation"] <= gen for r in rows), f"ledger already contains generation > {gen}")
            snap, data_bytes = serialize_snapshot(payload, pid, bid, gen, lid, args.as_of, as_of_dt, rows, ledger_raw)
        pointer = build_pointer(snap, final)
        status = "idempotent" if replay else write_once_file(sdir, final, data_bytes)
    if args.print_pointer:
        sys.stdout.write(pointer)
        return
    print(json.dumps({"status": status, "path": str(final), "sha256": snap["sha256"], "scope_hash": sdir.name, "generation": gen, "launchRequestId": lid}, ensure_ascii=False))

def cmd_read(args: argparse.Namespace) -> None:
    pid, bid, gen, lid = validate_identity(args.project_id, args.batch_id, args.generation, args.launch_id)
    require(bool(SHA256_RE.fullmatch(args.sha256)), "invalid --sha256")
    as_of_dt, path = parse_utc(args.as_of, "--as-of"), pathlib.Path(args.snapshot)
    with scope_lock(path.parent, exclusive=False):
        snap = load_verified_snapshot(path)
        require((snap["projectId"], snap["batchId"], snap["generation"], snap["launchRequestId"], snap["sha256"]) == (pid, bid, gen, lid, args.sha256)
                and as_of_dt >= parse_utc(snap["as_of"], "as_of"), "pointer/as_of mismatch")
        ledger = path.parent / "decisions.tsv"; rows, ledger_raw = read_ledger(ledger)
        verify_ledger_watermark(snap, ledger, rows, ledger_raw)
    late = rows[snap["ledger_event_count"] :]
    print(json.dumps({**snap, "User Decisions": fold_decisions(late, as_of_dt, snap["User Decisions"]), "effective_as_of": args.as_of, "late_events_applied": len(late)}, ensure_ascii=False, sort_keys=True, indent=2))

def cmd_render_pointer(args: argparse.Namespace) -> None:
    p = pathlib.Path(args.snapshot)
    with scope_lock(p.parent, exclusive=False):
        pointer = build_pointer(load_verified_snapshot(p), p)
    sys.stdout.write(pointer)

def main() -> None:
    sys.stdin.reconfigure(encoding="utf-8", errors="strict")
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace", newline="\n")
    p = ArgParser(prog="handover-state.py"); sub = p.add_subparsers(dest="cmd", required=True)
    app_f = ("--project-id", "--batch-id", "--event-id", "--decision-id", "--scope", "--status", "--expiry", "--evidence-ref", "--text")
    for name, fn, flags, has_gen in (
        ("record-merged", cmd_record_merged, ("--project-id", "--batch-id", "--pr-url", "--head-sha", "--train-thread-id", "--merged-at"), True),
        ("list-merged", cmd_list_merged, ("--project-id", "--batch-id"), False),
        ("append", cmd_append, app_f, True), ("write", cmd_write, ("--project-id", "--batch-id", "--launch-id", "--as-of", "--input"), True),
        ("read", cmd_read, ("--snapshot", "--project-id", "--batch-id", "--launch-id", "--sha256", "--as-of"), True), ("render-pointer", cmd_render_pointer, ("--snapshot",), False),
    ):
        sp = sub.add_parser(name)
        if name == "record-merged": sp.add_argument("--ticket", action="append", required=True, help="#N or owner/repo#N; repeat per merged Ticket")
        if name == "list-merged": sp.add_argument("--generation", type=int)
        if name == "write": sp.add_argument("--print-pointer", action="store_true", help="emit only the handover pointer instead of JSON metadata")
        for f in flags: sp.add_argument(f, required=True)
        if has_gen: sp.add_argument("--generation", type=int, required=True)
        sp.set_defaults(fn=fn)
    try: args = p.parse_args(); args.fn(args)
    except OSError as exc: fail(f"I/O error: {exc}")

if __name__ == "__main__": main()
