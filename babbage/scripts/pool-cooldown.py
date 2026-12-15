#!/usr/bin/env python3
"""Machine-local account quota exclusions, shared across projects and pools."""
import argparse, datetime, json, os, re, sys, tempfile, uuid
from pathlib import Path

sys.dont_write_bytecode = True
from state_io import fail, parse_utc, require, scope_lock, state_path

MANUAL = "manual-user-lift"
EXHAUSTED = "quota-exhausted"
RELATIVE = re.compile(r"Resets in\s+(?:([0-9]+)h\s*)?(?:([0-9]+)m\s*)?(?:([0-9]+)s)?", re.I)


def now():
    return datetime.datetime.now(datetime.timezone.utc)


def expiry(raw):
    if raw is None:
        return {"until": MANUAL}
    match = RELATIVE.fullmatch(raw.strip())
    if match:
        hours, minutes, seconds = map(int, match.groups("0"))
        delta = datetime.timedelta(hours=hours, minutes=minutes, seconds=seconds)
        require(delta > datetime.timedelta(), "expected a positive reset duration")
        reset = now() + delta
    else:
        reset = parse_utc(raw, "reset_at")
    return {"reset_at": reset.isoformat().replace("+00:00", "Z")}


def unique_object(pairs):
    result = dict(pairs)
    require(len(result) == len(pairs), "duplicate key in cooldown ledger")
    return result


def validate(rows):
    require(isinstance(rows, dict), "expected cooldown ledger by instance")
    for instance, row in rows.items():
        require(instance.strip() and isinstance(row, dict), "invalid cooldown entry")
        fields = {"record_id", "model", "reason", "source"}
        require(all(isinstance(row.get(k), str) and row[k].strip() for k in fields)
                and re.fullmatch("[0-9a-f]{32}", row["record_id"]) and row["reason"] == EXHAUSTED,
                "invalid cooldown evidence")
        if set(row) == fields | {"reset_at"}:
            parse_utc(row["reset_at"], "reset_at")
        else:
            require(set(row) == fields | {"until"} and row["until"] == MANUAL, "invalid cooldown expiry")


def save(path, rows):
    tmp = tempfile.NamedTemporaryFile(dir=path.parent, delete=False)
    try:
        with tmp:
            tmp.write((json.dumps(rows, indent=2) + "\n").encode())
            tmp.flush()
            os.fsync(tmp.fileno())
        os.replace(tmp.name, path)
    finally:
        Path(tmp.name).unlink(missing_ok=True)


def load(path):
    rows = json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_object)
    validate(rows)
    return rows


def status(path, instances):
    require(all(i.strip() for i in instances), "empty instance")
    try:
        path.stat()
    except FileNotFoundError:
        rows = {}
    else:
        with scope_lock(path.parent, exclusive=False):
            rows = load(path)
    instant = now()
    result = {}
    for i in instances:
        row = rows.get(i)
        if row and ("until" in row or parse_utc(row["reset_at"], "reset_at") > instant):
            result[i] = {"status": "cooling", **row}
        else:
            result[i] = {"status": "healthy"}
    return result


def run(args):
    path = state_path(Path("babbage", "cooldowns.json"))
    require(not path.is_symlink() and not path.parent.is_symlink(), "unsafe cooldown path")
    if args.cmd == "status":
        return status(path, args.instances)
    if args.cmd == "record":
        entry = dict(record_id=uuid.uuid4().hex, model=args.model, reason=args.reason,
                     source=args.source, **expiry(args.reset_at))
        validate({args.instance_id: entry})
        path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)

    with scope_lock(path.parent, exclusive=True):
        try:
            rows = load(path)
        except FileNotFoundError:
            rows = {}
        if args.cmd == "clear":
            require(rows.get(args.instance_id, {}).get("record_id") == args.if_record, "stale clear")
            del rows[args.instance_id]
            entry = {"status": "cleared"}
        else:
            rows[args.instance_id] = entry
        save(path, rows)
        return entry


def main():
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace", newline="\n")
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status").add_argument("--instances", nargs="+", required=True)
    record = sub.add_parser("record")
    clear = sub.add_parser("clear")
    for command in (record, clear):
        command.add_argument("--instance-id", required=True)
    record.add_argument("--model", required=True)
    record.add_argument("--reason", choices=[EXHAUSTED], required=True)
    record.add_argument("--source", required=True, help="reference to confirmed provider evidence")
    timing = record.add_mutually_exclusive_group(required=True)
    timing.add_argument("--reset-at", help="ISO-8601 UTC or 'Resets in 1h2m3s'")
    timing.add_argument("--until", choices=[MANUAL])
    clear.add_argument("--if-record", required=True, help="record_id observed before confirming recovery")
    clear.add_argument("--confirmed-by", required=True, choices=["user", "provider"])
    try:
        print(json.dumps(run(parser.parse_args())))
    except (OSError, ValueError, OverflowError) as exc:
        fail(str(exc))


if __name__ == "__main__":
    main()
