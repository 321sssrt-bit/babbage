#!/usr/bin/env python3
"""Resolve the immutable endpoints shared by standalone gates and Tower closeout."""
import os
import re
import subprocess
import sys


SHA = re.compile(r"(?:[0-9a-f]{40}|[0-9a-f]{64})")


def git_env():
    overrides = {"GIT_DIR", "GIT_WORK_TREE", "GIT_COMMON_DIR", "GIT_INDEX_FILE", "GIT_OBJECT_DIRECTORY",
                 "GIT_ALTERNATE_OBJECT_DIRECTORIES", "GIT_PREFIX"}
    return {k: v for k, v in os.environ.items() if k not in overrides}


def repo_root(repo, env):
    p = subprocess.run(["git", "-C", repo, "rev-parse", "--show-toplevel"], env=env, capture_output=True)
    root = p.stdout.removesuffix(b"\n").decode("utf-8", "surrogateescape")
    if p.returncode or not root:
        git_error("cannot resolve Git repository root")
    return root


def resolve(repo, base, head, env, pinned=None):
    def git(*args):
        p = subprocess.run(["git", "-C", repo, *args], env=env, capture_output=True)
        if p.returncode == 1 and args[:2] == ("merge-base", "--all"):
            git_error("no common ancestor, pass an explicit base commit")
        if p.returncode:
            git_error(f"git {args[0]} failed (exit {p.returncode})")
        return p.stdout.decode("ascii").strip()

    if pinned is not None:
        if not all(SHA.fullmatch(oid) for oid in (base, head, pinned)):
            git_error("expected full commit IDs for pinned range")
        # Tower checked uniqueness. Never let a supplied start skip changes on either side.
        for tip in {base, head}:
            git("merge-base", "--is-ancestor", pinned, tip)
        return base, head, pinned

    base, head = (git("rev-parse", "--verify", "--end-of-options", f"{ref}^{{commit}}") for ref in (base, head))
    ancestors = git("merge-base", "--all", base, head).splitlines()
    if len(ancestors) != 1:
        git_error("expected one merge-base, pass an explicit base commit")
    return base, head, ancestors[0]


def git_error(message):
    print(f"error: {message}", file=sys.stderr)
    sys.exit(65)
