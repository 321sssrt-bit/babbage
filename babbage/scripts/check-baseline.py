#!/usr/bin/env python3
"""Verify the installed Babbage runtime against its upstream without fetching or updating it."""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import sys

MANIFEST_NAME = ".baseline.json"
MANIFEST_KEYS = frozenset(("upstream_url", "default_branch", "commit", "files"))
SHA_RE = re.compile(r"(?:[0-9a-f]{40}|[0-9a-f]{64})")
HEX64_RE = re.compile(r"[0-9a-f]{64}")


def _clean_git_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).split():
        env.pop(key, None)
    if "LC_ALL" in env and "LC_CTYPE" not in env:
        env["LC_CTYPE"] = env["LC_ALL"]
    env.pop("LC_ALL", None)
    env["LC_MESSAGES"] = "C"
    env["LANGUAGE"] = "C"
    env["GIT_TERMINAL_PROMPT"] = "0"
    return env


def _is_in_git_repo(path: Path, env: dict[str, str]) -> bool:
    proc = subprocess.run(
        ["git", "--no-optional-locks", "rev-parse", "--git-dir"],
        cwd=path,
        env=env,
        capture_output=True,
    )
    if proc.returncode == 0:
        return True
    if proc.returncode == 128 and b"not a git repository" in proc.stderr.lower():
        return False
    detail = os.fsdecode(proc.stderr).strip() or f"exit {proc.returncode}"
    raise RuntimeError(f"git rev-parse --git-dir failed: {detail}")


def _resolve_remote_head(raw: bytes) -> tuple[str, str]:
    # The pattern also matches refs such as refs/remotes/origin/HEAD.
    refs = [row.removesuffix(b"\tHEAD") for row in raw.splitlines() if row.endswith(b"\tHEAD")]
    if len(refs) != 2 or not refs[0].startswith(b"ref: refs/heads/"):
        raise ValueError("cannot resolve origin's default branch")
    branch = os.fsdecode(refs[0].removeprefix(b"ref: refs/heads/"))
    tip = refs[1].decode("ascii")
    if not branch or not SHA_RE.fullmatch(tip):
        raise ValueError("cannot resolve origin's default branch")
    return branch, tip


def _normalize_upstream_url(url: str, root: Path) -> str:
    if "://" in url:
        return url
    colon = url.find(":")
    if colon > 0 and not (os.name == "nt" and colon == 1 and url[0].isalpha()):
        prefix = url[:colon]
        if "/" not in prefix and "\\" not in prefix:
            return url
    path = Path(url)
    return url if path.is_absolute() else str((root / path).resolve())


def _sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(65536), b""):
            digest.update(chunk)
    return digest.hexdigest()


def _inspect_git_checkout(
    skill: Path, env: dict[str, str], *, compute_hashes: bool = False
) -> tuple[int, dict | None]:
    root = skill.parent

    def git(*args: str) -> bytes:
        return subprocess.check_output(["git", "--no-optional-locks", *args], cwd=root, env=env)

    if skill.name != "babbage" or Path(os.fsdecode(git("rev-parse", "--show-toplevel").rstrip())).resolve() != root:
        raise ValueError("expected the installed babbage directory in the skill checkout")
    git("ls-files", "--error-unmatch", "babbage/SKILL.md")
    raw_upstream_url = os.fsdecode(git("remote", "get-url", "origin").rstrip(b"\r\n"))
    if not raw_upstream_url:
        raise ValueError("empty origin remote URL")
    upstream_url = _normalize_upstream_url(raw_upstream_url, root)
    branch, remote_tip = _resolve_remote_head(git("ls-remote", "--symref", "--exit-code", "origin", "HEAD"))
    head = git("rev-parse", "--verify", "HEAD^{commit}").strip().decode("ascii")
    if remote_tip != head:
        print(f"MISMATCH: local HEAD {head} differs from {remote_tip}")
        return 1, None
    if git("status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=none"):
        print("MISMATCH: dirty or untracked files in skill checkout")
        return 1, None
    # Include ignored leftovers and reject index flags that can hide local edits.
    if git("ls-files", "--others", "--", "babbage"):
        print("MISMATCH: extra files in installed runtime")
        return 1, None
    files: dict[str, str] = {}
    for row in git("ls-files", "-vz", "--", "babbage").split(b"\0"):
        if not row:
            continue
        raw_rel = row[2:]
        path = root / os.fsdecode(raw_rel)
        if not row.startswith(b"H ") or path.resolve(strict=True) != path or not path.is_file():
            raise ValueError(f"cannot verify runtime entry {path}")
        if not raw_rel.startswith(b"babbage/"):
            raise ValueError(f"unexpected runtime path {path}")
        rel = os.fsdecode(raw_rel.removeprefix(b"babbage/"))
        if rel == MANIFEST_NAME:
            raise ValueError("baseline manifest is forbidden inside a Git skill checkout")
        if compute_hashes:
            files[rel] = _sha256_file(path)
    return 0, {"upstream_url": upstream_url, "default_branch": branch, "commit": head, "files": files}


def _validate_rel_path(rel: object) -> str:
    if not isinstance(rel, str) or not rel or rel == MANIFEST_NAME:
        raise ValueError(f"invalid manifest file path: {rel!r}")
    if "\\" in rel or "\x00" in rel or rel.startswith("/") or rel.endswith("/"):
        raise ValueError(f"invalid manifest file path: {rel!r}")
    parts = PurePosixPath(rel).parts
    if not parts or any(p in ("", ".", "..") for p in parts) or "/".join(parts) != rel:
        raise ValueError(f"invalid manifest file path: {rel!r}")
    return rel


def _load_manifest(skill: Path) -> dict:
    manifest_path = skill / MANIFEST_NAME
    if manifest_path.is_symlink():
        raise ValueError(f"baseline manifest must be a regular file: {manifest_path}")
    if not manifest_path.exists():
        raise ValueError(f"missing baseline manifest: {manifest_path}")
    if not manifest_path.is_file():
        raise ValueError(f"baseline manifest must be a regular file: {manifest_path}")
    try:
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as error:
        raise ValueError(f"invalid baseline manifest: {error}") from error
    if not isinstance(data, dict) or set(data.keys()) != MANIFEST_KEYS:
        raise ValueError("invalid baseline manifest schema")
    upstream_url = data["upstream_url"]
    if (
        not isinstance(upstream_url, str)
        or not upstream_url
        or upstream_url.strip() != upstream_url
        or upstream_url.startswith("-")
        or any(c in upstream_url for c in ("\x00", "\n", "\r"))
    ):
        raise ValueError("invalid upstream_url in baseline manifest")
    branch = data["default_branch"]
    if (
        not isinstance(branch, str)
        or not branch
        or branch.strip() != branch
        or branch.startswith(("refs/", "/"))
        or branch.endswith("/")
        or ".." in branch
        or any(c.isspace() or ord(c) < 32 for c in branch)
    ):
        raise ValueError("invalid default_branch in baseline manifest")
    commit = data["commit"]
    if not isinstance(commit, str) or not SHA_RE.fullmatch(commit):
        raise ValueError("invalid commit SHA in baseline manifest")
    files = data["files"]
    if not isinstance(files, dict) or "SKILL.md" not in files:
        raise ValueError("invalid files map in baseline manifest")
    validated_files: dict[str, str] = {}
    for rel, digest in files.items():
        clean_rel = _validate_rel_path(rel)
        if not isinstance(digest, str) or not HEX64_RE.fullmatch(digest):
            raise ValueError(f"invalid sha256 digest for {clean_rel}")
        validated_files[clean_rel] = digest
    return {
        "upstream_url": upstream_url,
        "default_branch": branch,
        "commit": commit,
        "files": validated_files,
    }


def _raise_os_error(error: OSError) -> None:
    raise error


def _check_copied_files(skill: Path, expected_files: dict[str, str]) -> int:
    actual_files: set[str] = set()
    for dirpath_str, dirnames, filenames in os.walk(skill, followlinks=False, onerror=_raise_os_error):
        dirpath = Path(dirpath_str)
        dirnames.sort()
        filenames.sort()
        for name in dirnames:
            entry = dirpath / name
            st = os.lstat(entry)
            if stat.S_ISLNK(st.st_mode) or not stat.S_ISDIR(st.st_mode):
                rel = entry.relative_to(skill).as_posix()
                print(f"MISMATCH: unexpected symlink or special entry in copied runtime: {rel}")
                return 1
        for name in filenames:
            entry = dirpath / name
            rel = entry.relative_to(skill).as_posix()
            if rel == MANIFEST_NAME:
                continue
            st = os.lstat(entry)
            if stat.S_ISLNK(st.st_mode) or not stat.S_ISREG(st.st_mode):
                print(f"MISMATCH: unexpected symlink or special entry in copied runtime: {rel}")
                return 1
            actual_files.add(rel)

    missing = sorted(set(expected_files) - actual_files)
    if missing:
        print(f"MISMATCH: missing files in copied runtime: {', '.join(missing[:5])}")
        return 1
    extra = sorted(actual_files - set(expected_files))
    if extra:
        print(f"MISMATCH: extra files in copied runtime: {', '.join(extra[:5])}")
        return 1
    for rel in sorted(expected_files):
        if _sha256_file(skill / rel) != expected_files[rel]:
            print(f"MISMATCH: modified file in copied runtime: {rel}")
            return 1
    return 0


def _verify_manifest(skill: Path, env: dict[str, str]) -> int:
    manifest = _load_manifest(skill)
    rc = _check_copied_files(skill, manifest["files"])
    if rc != 0:
        return rc
    raw = subprocess.check_output(
        ["git", "--no-optional-locks", "ls-remote", "--symref", "--exit-code", "--", manifest["upstream_url"], "HEAD"],
        cwd=skill,
        env=env,
    )
    remote_branch, remote_tip = _resolve_remote_head(raw)
    if remote_branch != manifest["default_branch"]:
        print(f"MISMATCH: manifest default_branch {manifest['default_branch']} differs from upstream {remote_branch}")
        return 1
    if remote_tip != manifest["commit"]:
        print(f"MISMATCH: manifest commit {manifest['commit']} differs from {remote_tip}")
        return 1
    print(f"PASS: {skill} matches upstream refs/heads/{remote_branch} {manifest['commit']}")
    return 0


def verify(install: Path) -> int:
    skill = install.resolve(strict=True)
    if not skill.is_dir():
        raise ValueError(f"expected a skill directory: {skill}")
    env = _clean_git_env()
    if _is_in_git_repo(skill, env):
        rc, info = _inspect_git_checkout(skill, env)
        if rc != 0 or info is None:
            return rc
        print(f"PASS: {skill} matches origin refs/heads/{info['default_branch']} {info['commit']}")
        return 0
    return _verify_manifest(skill, env)


def write_manifest(source_install: Path, dest_install: Path) -> int:
    dest = dest_install.resolve(strict=True)
    if not dest.is_dir():
        raise ValueError(f"expected a target directory: {dest}")
    env = _clean_git_env()
    if _is_in_git_repo(dest, env):
        raise ValueError(f"refusing to write baseline manifest inside a Git repository: {dest}")
    manifest_path = dest / MANIFEST_NAME
    if manifest_path.is_symlink() or (manifest_path.exists() and not manifest_path.is_file()):
        raise ValueError(f"refusing to overwrite non-regular baseline manifest: {manifest_path}")
    source = source_install.resolve(strict=True)
    if not source.is_dir() or not _is_in_git_repo(source, env):
        raise ValueError("expected the installed babbage directory in the skill checkout")
    rc, info = _inspect_git_checkout(source, env, compute_hashes=True)
    if rc != 0 or info is None:
        return rc
    rc = _check_copied_files(dest, info["files"])
    if rc != 0:
        return rc
    payload = (json.dumps(info, ensure_ascii=False, sort_keys=True, indent=2) + "\n").encode("utf-8")
    manifest_path.write_bytes(payload)
    print(f"PASS: wrote {manifest_path} for {len(info['files'])} file(s) ({info['default_branch']} {info['commit']})")
    return 0


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace", newline="\n")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("skill_dir", nargs="?", type=Path)
    parser.add_argument(
        "--write-manifest",
        type=Path,
        metavar="DEST_DIR",
        help="export a read-only .baseline.json manifest for a copied babbage directory outside Git",
    )
    args = parser.parse_args()
    if args.write_manifest is None and args.skill_dir is None:
        parser.error("the following arguments are required: skill_dir")
    try:
        if args.write_manifest is not None:
            source_dir = args.skill_dir if args.skill_dir is not None else Path(__file__).resolve().parents[1]
            sys.exit(write_manifest(source_dir, args.write_manifest))
        sys.exit(verify(args.skill_dir))
    except (OSError, RuntimeError, ValueError, subprocess.CalledProcessError) as error:
        print(f"ERROR: baseline unverified: {error}", file=sys.stderr)
        sys.exit(2)
