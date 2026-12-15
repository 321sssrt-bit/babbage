#!/usr/bin/env python3
"""Tower's stateless PR gate. Exit 1 blocks policy, 3 is offline, 64/65 are usage/execution errors."""
import argparse
import json
from pathlib import Path
import re
import subprocess
import sys

sys.dont_write_bytecode = True
from git_range import SHA, git_env, repo_root, resolve

FIELDS = "baseRefName,baseRefOid,headRefOid,body,closingIssuesReferences"
CLOSING = re.compile(r"\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?)\b:?\s+(?:\S*#|https?://\S+/issues/)[0-9]+\b", re.I)


def block(reason):
    print(f"CLOSEOUT FAIL: {reason}", file=sys.stderr)
    sys.exit(1)


class Parser(argparse.ArgumentParser):
    def error(self, message):
        self.exit(64, f"usage error: {message}\n")


def parse():
    p = Parser(description=__doc__, allow_abbrev=False)
    p.add_argument("--repo", required=True)
    p.add_argument("--base-name", required=True)
    p.add_argument("--pr", help="full PR URL")
    p.add_argument("--skip-gh", action="store_true")
    p.add_argument("--reviewed-sha", required=True)
    p.add_argument("--post-review", nargs=4, action="append", default=[], metavar=("KIND", "FROM", "TO", "EVIDENCE"),
                   help="verified defense, lightweight, r2-closeout or sync (evidence OLD_BASE..NEW_BASE)")
    for flag in ("--allow", "--exclude"):
        p.add_argument(flag, action="append", required=True, help="repeat per path, use --exclude none if empty")
    p.add_argument("--ticket", action="append", type=int, default=[])
    kind = p.add_mutually_exclusive_group()
    for flag in ("--integration-child", "--integration-closeout", "--deletion-only", "--ticketless"):
        kind.add_argument(flag, action="store_true")
    p.add_argument("--sweep-base", help="actual execution base SHA for --deletion-only (defaults to PR base)")
    budget = p.add_mutually_exclusive_group()
    for flag in ("--co-dispatch", "--allow-migration"):
        budget.add_argument(flag, action="store_true")
    p.add_argument("--allow-tests", action="store_true")
    p.add_argument("--confirm-necessary", action="store_true")
    p.add_argument("--budget-ruling", action="append", default=[], nargs=3, metavar=("VERDICT", "MERGE_BASE", "HEAD"),
                   help="repeat per recorded blocking reason for the exact full SHA pair")
    p.add_argument("base")
    p.add_argument("head")
    a = p.parse_args()
    if not a.repo.strip() or not a.base_name.strip() or not (a.skip_gh or a.pr):
        p.error("require repo, base name and PR URL (unless offline)")
    if a.co_dispatch and a.allow_tests:
        p.error("--co-dispatch is incompatible with --allow-tests")
    if a.sweep_base is not None and (not a.deletion_only or not SHA.fullmatch(a.sweep_base)):
        p.error("--sweep-base requires --deletion-only and a full commit ID")
    exempt = a.deletion_only or a.ticketless
    if (exempt or a.integration_closeout) and (a.co_dispatch or a.allow_migration or a.allow_tests or a.confirm_necessary):
        p.error("incompatible delivery flags")
    count = len(a.ticket)
    if count != len(set(a.ticket)) or any(n < 1 for n in a.ticket):
        p.error("expected unique positive Ticket numbers")
    expected = 0 if exempt else 2 if a.co_dispatch else 1
    if (a.integration_closeout and not count) or (not a.integration_closeout and count != expected):
        p.error("wrong Ticket count for delivery mode")
    eligible = {"RUST_CFG_PARSE_CHECK"}
    if count == 1 and not a.integration_closeout:
        eligible.update(("OVER_1000_MUST_SPLIT", "OVER_1000_NECESSITY_CHECK"))
    for verdict, _, _ in a.budget_ruling:
        if verdict not in eligible:
            p.error("ineligible budget ruling")
    return a


def check_pr(a, base, head):
    url = re.fullmatch(r"https://([^/]+)/([^/]+/[^/]+)/pull/[1-9][0-9]*/?", a.pr)
    if not url:
        raise ValueError("expected a full PR URL")
    data = json.loads(subprocess.check_output(["gh", "pr", "view", a.pr, "--json", FIELDS], cwd=a.repo))
    if not isinstance(data, dict) or not all(isinstance(data[k], str) for k in FIELDS.split(",")[:-1]):
        raise ValueError("invalid PR fields")
    refs = data["closingIssuesReferences"]
    if not isinstance(refs, list):
        raise ValueError("invalid closing references")
    actual = []
    for ref in refs:
        number, repo = ref["number"], ref["repository"]
        owner, name = repo["owner"]["login"], repo["name"]
        if type(number) is not int or number <= 0 or not all(isinstance(v, str) and v for v in (owner, name)):
            raise ValueError("invalid issue reference")
        actual.append((f"{owner}/{name}".lower(), number))
    if (data["baseRefName"], data["baseRefOid"], data["headRefOid"]) != (a.base_name, base, head):
        block("PR base or head differs from Tower endpoints")
    if not a.ticket:
        return
    keyword = "Refs" if a.integration_child else "Closes"
    expected = sorted(f"{keyword} #{n}" for n in a.ticket)
    lines = data["body"].replace("\r\n", "\n").split("\n")
    links = [line for line in lines if re.fullmatch(r"(?:Closes|Refs) #[0-9]+", line)]
    closing = [] if a.integration_child else sorted((url[2].lower(), n) for n in a.ticket)
    if sorted(links) != expected or len(CLOSING.findall(data["body"])) != len(closing) or sorted(actual) != closing:
        block("Ticket lines, closing keywords or same-repository references disagree")


def gate(script, repo, env, *args, ruling=None):
    path = Path(__file__).with_name(f"check-{script}.py")
    if not path.is_file():
        raise FileNotFoundError(f"missing {path.name}")
    result = subprocess.run([sys.executable, path, "--repo", repo, *args], env=env, capture_output=True)
    sys.stdout.buffer.write(result.stdout)
    sys.stderr.buffer.write(result.stderr)
    if ruling:
        approved = sorted(v.encode() for v, _, _ in ruling)
        match = re.match(rb"\[PR-BUDGET\] VERDICT=(\w+) .* BLOCKS=([A-Z0-9_,]+) ::", result.stdout)
        expected = 2 if b"OVER_1000_MUST_SPLIT" in approved else 1
        if (result.returncode == expected and match and match[1] in approved
                and sorted(match[2].split(b",")) == approved):
            print(f"Board ruling applied: {ruling}")
            return
        if not result.returncode:
            block("budget ruling does not match current verdict")
    if result.returncode:
        if result.returncode in (1, 2) and (b"VERDICT=" in result.stdout or b"FAIL:" in result.stdout):
            block(f"{script} rejected (exit {result.returncode})")
        raise ValueError(f"{script} execution failed (exit {result.returncode})")


def review(a, base, head, env, scope):
    def git(*args):
        cmd = ["git", "-C", a.repo, *args]
        proc = subprocess.run(cmd, env=env, stdout=subprocess.PIPE)
        if proc.returncode == 1 and args[0] == "merge-base":
            block("review chain ancestry mismatch")
        proc.check_returncode()
        return proc.stdout

    anchor = a.reviewed_sha
    for kind, start, end, evidence in a.post_review:
        if (start != anchor or start == end or not SHA.fullmatch(start) or not SHA.fullmatch(end)
                or not evidence.strip()):
            block("invalid review chain")
        if kind == "sync":
            old, sep, new = evidence.partition("..")
            if not sep or not SHA.fullmatch(old) or not SHA.fullmatch(new) or old == new:
                block("sync requires both base SHAs")
            for ancestor, tip in ((old, start), (new, end), (old, new), (new, base)):
                git("merge-base", "--is-ancestor", ancestor, tip)
            ranges = (f"{old}..{start}", f"{new}..{end}")
            if any(git("rev-list", "--merges", span) for span in ranges):
                block("merge in sync range")
            diff = git("range-diff", "--no-color", *ranges)
            if not diff or not all(re.match(rb"^\s*(\d+): +[0-9a-f]+ = +\1: +[0-9a-f]+ ", line) for line in diff.splitlines()):
                block("range-diff changed")
        elif kind in ("defense", "lightweight", "r2-closeout"):
            git("merge-base", "--is-ancestor", start, end)
            if git("rev-list", "--merges", f"{start}..{end}"):
                block("merge in review increment")
            if kind == "defense":
                gate("scope", a.repo, env, *scope, "--deletion-only", start, end)
        else:
            block("unknown post-review exception")
        anchor = end
    if anchor != head:
        block("review does not cover current head")


def main():
    a = parse()
    env = git_env()
    a.repo = repo_root(a.repo, env)
    base, head, common = resolve(a.repo, a.base, a.head, env)
    print(f"base={base} head={head} merge_base={common}", flush=True)
    scope = [f"--allow={v}" for v in a.allow] + [f"--exclude={v}" for v in a.exclude]
    review(a, base, head, env, scope)
    if a.skip_gh:
        print("OFFLINE --skip-gh, DO NOT RELEASE", flush=True)
    else:
        check_pr(a, base, head)
    budget = ["--" + k.replace("_", "-") for k in ("allow_tests", "confirm_necessary", "allow_migration",
              "co_dispatch", "integration_closeout") if getattr(a, k)]
    if a.deletion_only:
        if (a.sweep_base or base) != common:
            block("actual --sweep-base must match the PR merge-base")
        scope.append("--deletion-only")
    pinned = ("--pinned-merge-base", common)
    gate("scope", a.repo, env, *pinned, *scope, a.sweep_base or base, head)
    gate("outbound", a.repo, env, *pinned, "--diff", base, head)
    if any((mb, tip) != (common, head) for _, mb, tip in a.budget_ruling):
        block("budget ruling does not cover current range")
    gate("pr-budget", a.repo, env, *pinned, "--mode", "enforce", *budget, base, head, ruling=a.budget_ruling)
    if a.skip_gh:
        print("CLOSEOUT INCOMPLETE")
        return 3
    print("CLOSEOUT PASS")
    return 0


if __name__ == "__main__":
    for stream in (sys.stdout, sys.stderr):
        stream.reconfigure(encoding="utf-8", errors="backslashreplace", newline="\n")
    try:
        sys.exit(main())
    except (OSError, ValueError, KeyError, TypeError, subprocess.CalledProcessError) as exc:
        print(f"CLOSEOUT ERROR: {exc}", file=sys.stderr)
        sys.exit(65)
