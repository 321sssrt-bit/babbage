#!/usr/bin/env python3
"""Path rules shared by dispatch and closeout. Git diff paths are always literal."""
import os
import re


def relative_path(raw):
    path = re.sub(r"^(?:\.[\\/])+", "", raw)
    if re.match(r"^(?:[~/\\]|[A-Za-z]:)", path):
        return None, f"absolute path '{raw}' is forbidden"
    if re.search(r"[*?\[\]]", path):
        return None, f"wildcard/glob path '{raw}' is forbidden"
    parts = re.split(r"[\\/]", path.rstrip("/\\"))
    if len(parts) == 1 and parts[0] in {"", "."}:
        return None, f"repository root '{raw}' is forbidden"
    if any(part in {"", ".", ".."} for part in parts):
        return None, f"invalid path traversal or segment in '{raw}'"
    return path.rstrip("/"), None


def git_path(path, exists_at_base):
    normalized = path.replace("\\", "/").rstrip("/")
    # On POSIX use separators only when the base identifies that target.
    # Existing literals and new literal names keep their exact spelling.
    if os.name == "posix" and "\\" in path and (exists_at_base(path) or not exists_at_base(normalized)):
        return path
    return normalized
