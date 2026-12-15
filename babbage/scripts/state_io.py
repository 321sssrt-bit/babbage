"""Local state paths, UTC timestamps and stable locks shared by Babbage ledgers."""
import contextlib, datetime, os, pathlib, re, sys

UTC_TS_RE = re.compile(r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|\+00:00)$")

def fail(msg: str, code: int = 1) -> None: print(f"ERROR: {msg}", file=sys.stderr); sys.exit(code)
def require(cond: bool, msg: str) -> None:
    if not cond: fail(msg)

def parse_utc(raw: object, label: str) -> datetime.datetime:
    require(isinstance(raw, str) and bool(UTC_TS_RE.fullmatch(raw)), f"{label} must be ISO-8601 UTC")
    try: dt = datetime.datetime.fromisoformat(re.sub(r"\.(\d{1,6})(?=[Z+])", lambda m: "." + m.group(1).ljust(6, "0"), raw).replace("Z", "+00:00"))
    except ValueError as exc: fail(f"invalid {label}: {exc}")
    require(dt.utcoffset() == datetime.timedelta(0), f"{label} must be UTC")
    return dt

def state_path(suffix: pathlib.Path) -> pathlib.Path:
    raw = os.environ.get("XDG_STATE_HOME", "").strip()
    xdg = pathlib.Path(raw)
    if raw and not xdg.is_absolute() and (xdg / suffix).exists():
        fail(f"legacy state under relative XDG_STATE_HOME; set XDG_STATE_HOME to {xdg.absolute()} and retry")
    local = pathlib.Path(os.environ.get("LOCALAPPDATA", "")) if os.name == "nt" else None
    roots = [root for root in (xdg, local) if root and root.is_absolute()]
    roots.append(pathlib.Path.home() / ".local" / "state")
    # Never start a second history when a previous installation used this path.
    existing = [root / suffix for root in roots if (root / suffix).exists()]
    if existing:
        require(all(p.samefile(existing[0]) for p in existing[1:]), f"conflicting state directories for {suffix}")
        return existing[0]
    return roots[0] / suffix

def lock_byte(lock, exclusive: bool, *, release: bool = False) -> None:
    lock.seek(0)
    if os.name == "nt":
        import msvcrt
        # Windows serializes readers too. The lock may extend past EOF.
        msvcrt.locking(lock.fileno(), msvcrt.LK_UNLCK if release else msvcrt.LK_LOCK, 1)
    else:
        import fcntl
        mode = fcntl.LOCK_EX if exclusive else fcntl.LOCK_SH
        fcntl.lockf(lock, fcntl.LOCK_UN if release else mode, 1)

@contextlib.contextmanager
def scope_lock(sdir: pathlib.Path, exclusive: bool):
    lp = sdir / ".lock"
    require(not sdir.is_symlink() and not lp.is_symlink(), f"unsafe lock path: {lp}")
    mode = "r+b" if exclusive or os.name == "nt" else "rb"
    create = os.O_CREAT if exclusive else 0
    with open(lp, mode, opener=lambda path, flags: os.open(path, flags | create, 0o600)) as lock:
        if exclusive and os.name == "posix": os.fchmod(lock.fileno(), 0o600)
        lock_byte(lock, exclusive)
        try: yield
        finally: lock_byte(lock, exclusive, release=True)
