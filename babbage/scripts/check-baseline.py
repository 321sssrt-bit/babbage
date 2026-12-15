#!/usr/bin/env python3
"""Verify the installed Babbage runtime against its origin without fetching or updating it."""
import argparse
import os
from pathlib import Path
import subprocess
import sys


def verify(install: Path):
    skill = install.resolve(strict=True)
    root = skill.parent
    env = os.environ.copy()
    for key in subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).split():
        env.pop(key, None)

    def git(*args):
        return subprocess.check_output(["git", "--no-optional-locks", *args], cwd=root, env=env)

    if skill.name != "babbage" or Path(os.fsdecode(git("rev-parse", "--show-toplevel").rstrip())).resolve() != root:
        raise ValueError("expected the installed babbage directory in the skill checkout")
    git("ls-files", "--error-unmatch", "babbage/SKILL.md")
    git("remote", "get-url", "origin")
    refs = git("ls-remote", "--symref", "--exit-code", "origin", "HEAD").splitlines()
    # The pattern also matches refs such as refs/remotes/origin/HEAD.
    refs = [row.removesuffix(b"\tHEAD") for row in refs if row.endswith(b"\tHEAD")]
    if len(refs) != 2 or not refs[0].startswith(b"ref: refs/heads/"):
        raise ValueError("cannot resolve origin's default branch")
    head = git("rev-parse", "--verify", "HEAD^{commit}").strip()
    if refs[1] != head:
        print(f"MISMATCH: local HEAD {head.decode()} differs from {os.fsdecode(refs[1])}")
        return 1
    if git("status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=none"):
        print("MISMATCH: dirty or untracked files in skill checkout")
        return 1
    # Include ignored leftovers and reject index flags that can hide local edits.
    if git("ls-files", "--others", "--", "babbage"):
        print("MISMATCH: extra files in installed runtime")
        return 1
    for row in git("ls-files", "-vz", "--", "babbage").split(b"\0"):
        if not row:
            continue
        path = root / os.fsdecode(row[2:])
        if not row.startswith(b"H ") or path.resolve(strict=True) != path or not path.is_file():
            raise ValueError(f"cannot verify runtime entry {path}")
    print(f"PASS: {skill} matches origin {os.fsdecode(refs[0][5:])} {head.decode()}")
    return 0


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace", newline="\n")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("skill_dir", type=Path)
    try:
        sys.exit(verify(parser.parse_args().skill_dir))
    except (OSError, RuntimeError, ValueError, subprocess.CalledProcessError) as error:
        print(f"ERROR: baseline unverified: {error}", file=sys.stderr)
        sys.exit(2)
