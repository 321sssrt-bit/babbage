#!/usr/bin/env bash
set -euo pipefail

SCRIPT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
ROOT="$(git -C "$SCRIPT_ROOT" rev-parse --show-toplevel 2>/dev/null || printf '%s' "$SCRIPT_ROOT")"

python3 - "$ROOT" <<'PY'
from __future__ import annotations
import html
import html.parser
import json
import os
import pathlib
import re
import socket
import struct
import subprocess
import sys
import tempfile
import unicodedata
import urllib.parse
import zlib

root = pathlib.Path(sys.argv[1]).resolve()
console_root = root / "babbage"
errors = []

def is_within_root(p: pathlib.Path, base: pathlib.Path = root) -> bool:
    try:
        p.resolve().relative_to(base)
        return True
    except ValueError:
        return False

def parse_yaml_scalar(raw: str) -> str:
    s = raw.strip(" \t")
    if not s or s.startswith("#"):
        return ""
    if s[0] == '"':
        m = re.match(r'^"((?:\\.|[^"\\])*)"[ \t]*(?:#.*)?$', s)
        return m.group(1).strip() if m else ""
    if s[0] == "'":
        m = re.match(r"^'((?:''|[^'])*)'[ \t]*(?:#.*)?$", s)
        return m.group(1).strip() if m else ""
    val = re.sub(r"[ \t]+#.*$", "", s).strip()
    if val in {"~", "null", "Null", "NULL"}:
        return ""
    return val

def check_frontmatter(rel: str, require_disable_model: bool) -> None:
    p = root / rel
    if not p.is_file():
        errors.append(f"missing skill file: {rel}")
        return
    lines = p.read_text(encoding="utf-8").splitlines()
    if not lines or lines[0].strip() != "---":
        errors.append(f"{rel}: missing opening frontmatter ---")
        return
    try:
        end_idx = lines.index("---", 1)
    except ValueError:
        errors.append(f"{rel}: missing closing frontmatter ---")
        return
    fm = "\n".join(lines[1:end_idx])
    name_m = re.search(r"^name:[ \t]*(.*)$", fm, re.M)
    name_val = parse_yaml_scalar(name_m.group(1)) if name_m else ""
    expected_name = pathlib.PurePosixPath(rel).parent.name
    if not name_val:
        errors.append(f"{rel}: frontmatter missing name")
    elif name_val != expected_name:
        errors.append(f"{rel}: frontmatter name '{name_val}' must match directory '{expected_name}'")
    desc_m = re.search(r"^description:[ \t]*(.*)$", fm, re.M)
    if not desc_m or not parse_yaml_scalar(desc_m.group(1)):
        errors.append(f"{rel}: frontmatter missing description")
    if require_disable_model:
        dmi_m = re.search(r"^disable-model-invocation:(.*)$", fm, re.M)
        if not dmi_m or not re.match(r"^[ \t]*true(?:[ \t]+#.*)?[ \t]*$", dmi_m.group(1)):
            errors.append(f"{rel}: frontmatter must set unquoted boolean disable-model-invocation: true")

TABLE_PIPE = re.compile(r"(?<!\\)(?:\\\\)*\|")

def table_cells(line: str) -> list[str]:
    cells = TABLE_PIPE.split(line.strip())
    if len(cells) > 1:
        if not cells[0]:
            cells = cells[1:]
        if cells and not cells[-1]:
            cells = cells[:-1]
    return cells

def prose_lines(lines: list[str], include_tables: bool = False):
    fence = ""
    in_table = False
    separator_index = -1
    for index, line in enumerate(lines):
        if index == separator_index:
            continue
        marker = re.match(r"^[ \t]*(`{3,}|~{3,})(.*)$", line)
        if fence:
            if marker and marker[1].startswith(fence) and not marker[2].strip():
                fence = ""
            continue
        if marker and (marker[1][0] == "~" or "`" not in marker[2]):
            fence = marker[1]
            in_table = False
            continue
        if in_table and TABLE_PIPE.search(line):
            continue
        in_table = False
        if not include_tables and line.strip() and index + 1 < len(lines):
            next_line = lines[index + 1]
            separator = table_cells(next_line)
            if (
                separator
                and len(table_cells(line)) == len(separator)
                and all(re.fullmatch(r":?-+:?", cell.strip()) for cell in separator)
                and (TABLE_PIPE.search(line) or TABLE_PIPE.search(next_line))
            ):
                in_table = True
                separator_index = index + 1
                continue
        yield index + 1, len(line)

for req_root in ("AGENTS.md", "GLOSSARY.md", "LICENSE"):
    if not (root / req_root).is_file():
        errors.append(f"missing {req_root} at repository root")
if not any(adr.is_file() for adr in root.glob("docs/adr/*.md")):
    errors.append("no ADR files found under docs/adr")

check_frontmatter("babbage/SKILL.md", require_disable_model=False)
console_yaml_rel = "babbage/agents/openai.yaml"
console_yaml_path = root / console_yaml_rel
if not console_yaml_path.is_file():
    errors.append(f"missing skill metadata: {console_yaml_rel}")
else:
    console_yaml_text = console_yaml_path.read_text(encoding="utf-8")
    if not re.search(r"(?m)^[ \t]*display_name:[ \t]*\S+", console_yaml_text):
        errors.append(f"{console_yaml_rel}: missing display_name")
    short_m = re.search(r"(?m)^[ \t]*short_description:[ \t]*(.*)$", console_yaml_text)
    short_val = parse_yaml_scalar(short_m.group(1)) if short_m else ""
    if not short_val:
        errors.append(f"{console_yaml_rel}: missing short_description")
    elif not (25 <= len(short_val) <= 64):
        errors.append(f"{console_yaml_rel}: short_description length {len(short_val)} must be between 25 and 64")
    if re.search(r"(?m)^[ \t]*allow_implicit_invocation:[ \t]*false(?:[ \t]+#.*)?$", console_yaml_text):
        errors.append(f"{console_yaml_rel}: babbage must stay model-invoked (do not set allow_implicit_invocation: false)")

for variant in ("babbage-cleanup", "babbage-tickets", "babbage-setup", "babbage-retro"):
    check_frontmatter(f"{variant}/SKILL.md", require_disable_model=True)
    yaml_rel = f"{variant}/agents/openai.yaml"
    yaml_path = root / yaml_rel
    if not yaml_path.is_file():
        errors.append(f"missing variant metadata: {yaml_rel}")
    else:
        yaml_text = yaml_path.read_text(encoding="utf-8")
        if not re.search(r"(?m)^[ \t]*display_name:[ \t]*\S+", yaml_text):
            errors.append(f"{yaml_rel}: missing display_name")
        v_short_m = re.search(r"(?m)^[ \t]*short_description:[ \t]*(.*)$", yaml_text)
        v_short_val = parse_yaml_scalar(v_short_m.group(1)) if v_short_m else ""
        if not v_short_val:
            errors.append(f"{yaml_rel}: missing short_description")
        elif not (25 <= len(v_short_val) <= 64):
            errors.append(f"{yaml_rel}: short_description length {len(v_short_val)} must be between 25 and 64")
        if not re.search(r"(?m)^[ \t]*allow_implicit_invocation:[ \t]*false(?:[ \t]+#.*)?$", yaml_text):
            errors.append(f"{yaml_rel}: must set allow_implicit_invocation: false")

PROSE_LINE_CAP = 120
SKILL_DIR_PLACEHOLDER = "<skill-dir>/"
SKILL_NAMES = ("babbage", "babbage-cleanup", "babbage-retro", "babbage-setup", "babbage-tickets")
INSTALL_PATH_RE = re.compile(r"(?:\$\{?HOME\}?|~)/\.agents/skills\b")
VIEWER_REL = "babbage/docs/roles/viewer.md"
DEFAULT_CAPTURE_SPECS = ("desktop 1920×1080 @1x", "mobile 402×874 @3x")
if not any((console_root / "docs/roles").glob("*.md")):
    errors.append("no role files found under babbage/docs/roles")
# Trains accept only the English field names, so a restored Chinese alias would reintroduce a second spelling.
REMOVED_ALIAS_RE = re.compile(r"(?i)\blegacy\b|轻量快检|定位范围|已审锚点|审查模式|仅出 PR 刹车|塔台收口批复|测试基建票|塔台换代")
for alias_doc in [*sorted((console_root / "docs/roles").glob("*.md")), *console_root.glob("docs/ticket-template.md")]:
    for line_no, line in enumerate(alias_doc.read_text(encoding="utf-8").splitlines(), 1):
        for m in REMOVED_ALIAS_RE.finditer(line):
            errors.append(f"{alias_doc.relative_to(root)}:{line_no}: removed alias `{m[0]}` (use the English field name)")
# Trains take routes from the Brief. Coder may read the provider incident procedure only.
ROUTING_REF_RE = re.compile(r"(?i)\b(?:babbage|routing(?:\.local|\.example)?\.md|routing\s+(?:rules|table)|local\s+(?:routing\s+)?table)\b")
for role_doc in sorted((console_root / "docs/roles").glob("*.md")):
    role_text = role_doc.read_text(encoding="utf-8")
    if role_doc.name == "coder-exceptions.md":
        role_text = role_text.replace("(../routing.md#runtime-provider-failure)", "()")
    for m in ROUTING_REF_RE.finditer(role_text):
        line_no = role_text.count("\n", 0, m.start()) + 1
        errors.append(f"{role_doc.relative_to(root)}:{line_no}: references routing table `{' '.join(m[0].split())}` (use the Dispatch Brief)")

install_script = root / "scripts/install.sh"
if not install_script.is_file():
    errors.append("missing scripts/install.sh")
elif not os.access(install_script, os.X_OK):
    errors.append("scripts/install.sh must be executable")
else:
    expected_skills = ("babbage", "babbage-setup", "babbage-tickets", "babbage-cleanup", "babbage-retro")
    with tempfile.TemporaryDirectory() as td:
        fake_home = pathlib.Path(td).resolve()
        hub_dir = fake_home / ".agents/skills"
        codex_dir = fake_home / ".codex/skills"
        gemini_cli_dir = fake_home / ".gemini/skills"
        gemini_cfg_dir = fake_home / ".gemini/config/skills"
        agy_root = fake_home / ".t3/userdata/providers/antigravity"
        mac_cfg = agy_root / "mac-inst/config"
        linux_agy_dir = agy_root / "linux-inst/config/skills"
        custom_dir = fake_home / "custom-skills"
        for d in (hub_dir, codex_dir, gemini_cli_dir, gemini_cfg_dir, mac_cfg, linux_agy_dir, custom_dir):
            d.mkdir(parents=True, exist_ok=True)
        (fake_home / ".claude").mkdir(parents=True, exist_ok=True)
        os.symlink(hub_dir, fake_home / ".claude/skills")
        os.symlink(gemini_cfg_dir, mac_cfg / "skills")
        secondary_dirs = (codex_dir, gemini_cli_dir, gemini_cfg_dir, linux_agy_dir, custom_dir)
        install_env = {**os.environ, "HOME": str(fake_home), "BABBAGE_EXTRA_SKILL_DIRS": str(custom_dir)}
        for run_label in ("sandbox", "sandbox rerun"):
            p_install = subprocess.run(["/bin/bash", str(install_script)], env=install_env, capture_output=True, text=True)
            if p_install.returncode != 0:
                errors.append(f"scripts/install.sh failed in {run_label}: {p_install.stderr or p_install.stdout}")
                break
            for sk in expected_skills:
                hub_link = hub_dir / sk
                if not hub_link.is_symlink() or os.readlink(hub_link) != str(root / sk) or not (hub_link / "SKILL.md").is_file():
                    errors.append(f"scripts/install.sh bad hub link for {sk} in {run_label}")
                for secondary in secondary_dirs:
                    sec_link = secondary / sk
                    if not sec_link.is_symlink() or os.readlink(sec_link) != str(hub_link) or not (sec_link / "SKILL.md").is_file():
                        errors.append(f"scripts/install.sh bad secondary link {sec_link} in {run_label}")
                    elif sk == "babbage-setup":
                        reference = sec_link / "root-doc-check.md"
                        try:
                            reference.read_text(encoding="utf-8")
                        except (OSError, UnicodeError) as exc:
                            errors.append(f"scripts/install.sh cannot read {reference}: {exc}")

stitch_script = console_root / "scripts/stitch-compare.sh"
if not os.access(stitch_script, os.X_OK):
    errors.append("babbage/scripts/stitch-compare.sh must be executable")
else:
    def _png(path: pathlib.Path, w: int, h: int, rgba: bytes) -> None:
        ck = lambda t, p: struct.pack(">I", len(p)) + t + p + struct.pack(">I", zlib.crc32(t + p) & 0xFFFFFFFF)
        raw = b"".join(b"\x00" + (rgba * w) for _ in range(h))
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"\x89PNG\r\n\x1a\n" + ck(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)) + ck(b"IDAT", zlib.compress(raw)) + ck(b"IEND", b""))

    with tempfile.TemporaryDirectory() as td:
        tmp = pathlib.Path(td)
        b_dir, a_dir, o_dir = tmp / "before", tmp / "after", tmp / "out"
        _png(b_dir / "sample.png", 40, 30, b"\x11\x22\x33\xff")
        _png(a_dir / "sample.png", 40, 36, b"\x44\x55\x66\xff")
        (a_dir / "new.png").write_bytes((a_dir / "sample.png").read_bytes())
        single_out = tmp / "single.png"
        p_single = subprocess.run([str(stitch_script), str(b_dir / "sample.png"), str(a_dir / "sample.png"), str(single_out)], capture_output=True, text=True)
        if p_single.returncode != 0 or not single_out.is_file():
            errors.append(f"stitch-compare.sh single failed: {p_single.stderr.strip()}")
        else:
            raw_bytes = single_out.read_bytes()
            sw, sh = struct.unpack(">II", raw_bytes[16:24])
            pos, idat = 8, bytearray()
            while pos < len(raw_bytes):
                ln, ct = struct.unpack(">I4s", raw_bytes[pos : pos + 8])
                if ct == b"IDAT":
                    idat.extend(raw_bytes[pos + 8 : pos + 8 + ln])
                pos += 12 + ln
            scan = zlib.decompress(bytes(idat))
            stride = 1 + sw * 4
            row_y = (sh - 36 + 10) * stride
            if sw <= 80 or sh <= 36 or scan[row_y + 1 : row_y + 5] != b"\x11\x22\x33\xff" or scan[row_y + stride - 4 : row_y + stride] != b"\x44\x55\x66\xff":
                errors.append("stitch-compare.sh single pixel layout mismatch")
        if subprocess.run([str(stitch_script), str(b_dir / "sample.png"), str(a_dir / "sample.png"), str(a_dir / "sample.png")], capture_output=True).returncode == 0:
            errors.append("stitch-compare.sh must reject output colliding with input")
        if subprocess.run([str(stitch_script), "--dir", str(tmp / "missing"), str(a_dir), str(o_dir)], capture_output=True).returncode == 0:
            errors.append("stitch-compare.sh --dir must fail when before_dir is missing")
        p_dir = subprocess.run([str(stitch_script), "--dir", str(b_dir), str(a_dir), str(o_dir)], capture_output=True, text=True)
        if p_dir.returncode != 0 or "STITCHED sample.png" not in p_dir.stdout or "ONLY_AFTER new.png" not in p_dir.stdout or not (o_dir / "sample.png").is_file():
            errors.append(f"stitch-compare.sh --dir failed: {p_dir.stdout.strip()} {p_dir.stderr.strip()}")
        # Raw default-spec captures (desktop @1x, mobile 402x874 @3x); montage sizes follow the script's gap and header rules.
        spec_dirs = [tmp / f"spec-{stage}" for stage in ("before", "after", "out")]
        spec_sizes = {"desktop": ((1920, 1080), (3864, 1140)), "mobile": ((1206, 2622), (2427, 2690))}
        for name, ((w, h), _) in spec_sizes.items():
            for d in spec_dirs[:2]:
                _png(d / f"{name}.png", w, h, b"\x11\x22\x33\xff")
        p_spec = subprocess.run([str(stitch_script), "--dir", *map(str, spec_dirs)], capture_output=True, text=True)
        for name, (_, size) in spec_sizes.items():
            spec_out = spec_dirs[2] / f"{name}.png"
            got = struct.unpack(">II", spec_out.read_bytes()[16:24]) if spec_out.is_file() and spec_out.stat().st_size else None
            if p_spec.returncode != 0 or got != size:
                errors.append(f"stitch-compare.sh {name} default spec montage: expected {size}, got {got} {p_spec.stderr.strip()}")

budget_script = console_root / "scripts/check-pr-budget.sh"
if not budget_script.is_file():
    errors.append("missing babbage/scripts/check-pr-budget.sh")
elif not os.access(budget_script, os.X_OK):
    errors.append("babbage/scripts/check-pr-budget.sh must be executable")
else:
    with tempfile.TemporaryDirectory() as td:
        repo_td = pathlib.Path(td) / "repo"
        repo_td.mkdir()
        # A pre-commit hook exports Git variables for the caller's worktree.
        sandbox_env = os.environ.copy()
        local_git_vars = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True)
        for key in local_git_vars.splitlines():
            sandbox_env.pop(key, None)

        def _git(*args: str) -> str:
            return subprocess.check_output(["git", "-C", str(repo_td), *args], env=sandbox_env, text=True).strip()
        def _write_commit(msg: str, files: dict[str, str], rm: tuple[str, ...] = ()) -> str:
            for r in rm:
                _git("rm", "-rf", "-q", r)
            for rel_p, body in files.items():
                fp = repo_td / rel_p
                fp.parent.mkdir(parents=True, exist_ok=True)
                fp.write_text(body, encoding="utf-8")
            _git("add", "-A")
            _git("commit", "-q", "-m", msg)
            return _git("rev-parse", "HEAD")
        def _expect_budget(label: str, base_r: str, head_r: str, exp_rc: int, tokens: tuple[str, ...], flags: tuple[str, ...] = ("--mode", "enforce"), forbid: tuple[str, ...] = (), endswith: str = "") -> None:
            r = subprocess.run([str(budget_script), "--repo", str(repo_td), *flags, base_r, head_r], env=sandbox_env, capture_output=True, text=True)
            if (
                r.returncode != exp_rc
                or any(t not in r.stdout for t in tokens)
                or any(f in (r.stdout + r.stderr) for f in forbid)
                or (endswith and not r.stdout.rstrip().endswith(endswith))
                or (exp_rc == 65 and not r.stderr.strip())
            ):
                errors.append(f"check-pr-budget.sh {label} failed (rc={r.returncode}): {r.stdout} {r.stderr}")

        _git("init", "-q")
        _git("config", "user.email", "test@example.com")
        _git("config", "user.name", "Test")
        base_sha = _write_commit("base", {"src/app.ts": "export const x = 1;\n"})

        # 1. Concise contract + giant lockfile -> PASS
        _write_commit("c1", {"src/app.ts": "export const x = 2;\nexport const y = 3;\n", "tests/contract.test.ts": "assert(x === 2);\n" * 10, "pnpm-lock.yaml": "lock: true\n" * 1500})
        _expect_budget("c1-pass", base_sha, "HEAD", 0, ("VERDICT=PASS ",))

        # 2. Rust lexical #[cfg(test)] (comment/string/const) + UTF-8 path + rename + nested #![cfg(test)] union + interHunkContext=6
        c2_sha = _write_commit("c2", {
            "tests/中文用例.test.ts": "assert(1 === 1);\n" * 15,
            "src/lib.rs": "// #[cfg(test)] comment\npub fn prod_fn() -> &'static str { \"}\" }\n#[cfg(test)]\nconst SEED: i32 = 7;\npub fn prod2() -> i32 { 42 }\n#[cfg(test)]\nfn helper() {\n    let _s = \"}\";\n" + ("    assert_eq!(2, 2);\n" * 138) + "}\n",
        })
        _expect_budget("c2-trial", base_sha, "HEAD", 0, ("VERDICT=TEST_BLOAT_CHECK ", " inline_test_add=144 ", " test_add=169 "), ("--mode", "trial"))
        _expect_budget("c2-enforce", base_sha, "HEAD", 2, ("VERDICT=TEST_BLOAT_CHECK ",))
        _git("mv", "src/lib.rs", "src/renamed_lib.rs")
        _write_commit("c2b-rename", {"src/renamed_lib.rs": (repo_td / "src/renamed_lib.rs").read_text(encoding="utf-8") + "pub fn extra() -> i32 { 1 }\n"})
        _expect_budget("c2b-rename", c2_sha, "HEAD", 0, ("VERDICT=PASS ", " code_add=1 ", " inline_test_add=0 "))
        c2c_sha = _write_commit("c2c-inner", {
            "src/inline_inner.rs": ("pub fn p() -> i32 { 1 }\n" * 121) + "mod tests {\n    #![cfg(test)]\n    #[cfg(test)]\n    mod fixture {\n" + ("        pub const K: i32 = 1;\n" * 60) + "    }\n    #[test]\n    fn ok() { assert_eq!(fixture::K, 1); }\n}\n",
        }, rm=("tests", "src/renamed_lib.rs"))
        _expect_budget("c2c-union", c2_sha, "HEAD", 0, ("VERDICT=PASS ", " code_add=121 ", " inline_test_add=68 "))
        _git("config", "diff.interHunkContext", "6")
        _write_commit("c2d-ih", {"src/inline_inner.rs": ("pub fn p() -> i32 { 1 }\n" * 120) + "pub fn p2() -> i32 { 2 }\nmod tests {\n    #![cfg(test)]\n" + ("    #[test] fn t() { assert_eq!(1, 1); }\n" * 60) + "}\n"})
        _expect_budget("c2d-interhunk", c2c_sha, "HEAD", 0, ("VERDICT=PASS ", " code_add=1 ", " test_add=60 "))
        _git("config", "--unset", "diff.interHunkContext")

        # 3. Declarative presets + LICENSE-GPL-3.0.txt necessity check vs 4. src/license.ts + >1000 test ceiling + -1001/+1 test deletion
        _write_commit("c3", {"presets/items.json": '{"k":1}\n' * 500, "LICENSE-GPL-3.0.txt": "GNU GPL v3\n" * 650}, rm=("src/inline_inner.rs",))
        _expect_budget("c3-nec-warn", base_sha, "HEAD", 1, ("VERDICT=OVER_1000_NECESSITY_CHECK ",))
        _expect_budget("c3-nec-ok", base_sha, "HEAD", 0, ("VERDICT=PASS_NECESSARY_1000 SCORE_CAP=8/10 ", " asset_data=1150 "), ("--mode", "enforce", "--confirm-necessary"))
        c4_sha = _write_commit("c4", {"src/license.ts": "export const c = true;\n" * 650, "data.csv": "a,b\n" * 400}, rm=("presets", "LICENSE-GPL-3.0.txt"))
        _expect_budget("c4-license-ts", base_sha, "HEAD", 2, ("VERDICT=OVER_1000_MUST_SPLIT ", " code_add=652 ", " asset_data=400 "), ("--mode", "enforce", "--confirm-necessary"))
        c4b_sha = _write_commit("c4b-giant-test", {"tests/giant_suite.py": "def test_x(): assert True\n" * 1001})
        _expect_budget("c4b-giant-test", c4_sha, "HEAD", 2, ("VERDICT=OVER_1000_MUST_SPLIT ",), ("--mode", "enforce", "--allow-tests", "--confirm-necessary"))
        _write_commit("c4c-trim-test", {"tests/giant_suite.py": "def test_keep(): assert True\n"})
        _expect_budget("c4c-trim-test", c4b_sha, "HEAD", 0, ("VERDICT=PASS ",))

        # 5. Pure code/snap deletion -> PASS; isolated +500/-501 mixed rewrite -> MUST_SPLIT; --integration-closeout -> PASS
        seed_sha = _write_commit("c5-seed", {"src/legacy.ts": "export const dead = 0;\n" * 1300, "src/rewrite.ts": "let a = 1;\n" * 600, "__snapshots__/old.snap": "snap\n" * 1050})
        del_sha = _write_commit("c5-del", {}, rm=("src/legacy.ts", "__snapshots__/old.snap"))
        _expect_budget("c5-pure-del", seed_sha, del_sha, 0, ("VERDICT=PASS ",))
        _write_commit("c5-rw", {"src/rewrite.ts": ("let b = 2;\n" * 500) + ("let a = 1;\n" * 99)})
        _expect_budget("c5-mixed-rw", del_sha, "HEAD", 2, ("VERDICT=OVER_1000_MUST_SPLIT ", " code_add=500 code_del=501 "))
        _expect_budget("c5-closeout", del_sha, "HEAD", 0, ("VERDICT=PASS_INTEGRATION_CLOSEOUT ",), ("--mode", "enforce", "--integration-closeout"))
        _expect_budget("cli-no-abbrev", del_sha, "HEAD", 64, (), ("--integration",))

        # 6. 16 code files / 260 lines -> PASS with code_files kept as audit; 500 -> PASS (10/10); 501..1000 -> WARN_500_SPLIT_CHECK (8/10)
        wide_base = _git("rev-parse", "HEAD")
        _write_commit("c6-wide", {f"src/wide/m{i:02}.ts": "export const w = 1;\n" * (20 if i == 0 else 16) for i in range(16)})
        _expect_budget("c6-wide-pass", wide_base, "HEAD", 0, ("VERDICT=PASS ", "SCORE_CAP=10/10 ", " code_add=260 ", " code_files=16 "))
        _write_commit("c6-500", {"src/wide/big.ts": "export const b = 1;\n" * 240})
        _expect_budget("c6-at-500", wide_base, "HEAD", 0, ("VERDICT=PASS ", "SCORE_CAP=10/10 ", " code_add=500 "), forbid=("WARN=",))
        _write_commit("c6-big", {"src/wide/big.ts": "export const b = 1;\n" * 241})
        _expect_budget(
            "c6-over-500", wide_base, "HEAD", 0,
            ("VERDICT=WARN_500_SPLIT_CHECK SCORE_CAP=8/10 ", " code_add=501 ", "exceeds 500-line budget; run split-loss check (cap <=8/10)"),
            forbid=("WARN=", "6/10"),
        )

        # 7. Diverged base advance (>1000 lines on base, 1 line on Train -> PASS counting 1 line) + invalid/no/multi merge-base exit 65
        mb_sha = _write_commit("c7-mb", {"src/div.ts": "export const a = 1;\n", "src/div.rs": "pub fn f() -> i32 { 1 }\n#[cfg(test)]\nmod t { #[test] fn ok() {} }\n"})
        mb_short = _git("rev-parse", "--short", mb_sha)
        _git("checkout", "-q", "-b", "div-base", mb_sha)
        _write_commit("c7-base-adv", {
            "src/base_only.ts": "export const b = 1;\n" * 1050,
            "src/div.rs": "pub fn f() -> i32 { 1 }\n#[cfg(test)]\nmod t {\n" + ("    #[test] fn extra() {}\n" * 150) + "}\n",
        })
        _git("checkout", "-q", "-b", "div-train", mb_sha)
        _write_commit("c7-train-ts", {"src/div.ts": "export const a = 1;\nexport const c = 2;\n"})
        _expect_budget("c7-diverged-pass", "div-base", "div-train", 0, ("VERDICT=PASS ", " non_lock=1 ", " code_add=1 ", " code_del=0 "), endswith=f" merge_base={mb_short}")
        _expect_budget("c7-diverged-closeout", "div-base", "div-train", 0, ("VERDICT=PASS_INTEGRATION_CLOSEOUT ", " non_lock=1 "), ("--mode", "enforce", "--integration-closeout"), endswith=f" merge_base={mb_short}")
        _write_commit("c7-train-rs", {"src/div.rs": "pub fn f() -> i32 { 1 }\npub fn g() -> i32 { 2 }\n#[cfg(test)]\nmod t { #[test] fn ok() {} }\n"})
        _expect_budget("c7-diverged-rs", "div-base", "div-train", 0, ("VERDICT=PASS ", " code_add=2 ", " test_add=0 "), endswith=f" merge_base={mb_short}")

        _expect_budget("c7-invalid-ref", "no-such-ref", "div-train", 65, (), forbid=("VERDICT",))
        _git("checkout", "-q", "--orphan", "orphan-br")
        _git("rm", "-rf", "-q", ".")
        _write_commit("c7-orphan", {"orphan.txt": "alone\n"})
        _expect_budget("c7-no-mb", "div-base", "orphan-br", 65, (), forbid=("VERDICT",))

        _git("checkout", "-q", "-b", "cc-a", mb_sha)
        cc_a1 = _write_commit("c7-cc-a1", {"cc_a.txt": "a\n"})
        _git("checkout", "-q", "-b", "cc-b", mb_sha)
        cc_b1 = _write_commit("c7-cc-b1", {"cc_b.txt": "b\n"})
        _git("checkout", "-q", "cc-a")
        _git("merge", "--no-ff", "-q", "-m", "merge b1", cc_b1)
        _git("checkout", "-q", "cc-b")
        _git("merge", "--no-ff", "-q", "-m", "merge a1", cc_a1)
        _expect_budget("c7-multi-mb", "cc-a", "cc-b", 65, (), forbid=("VERDICT",))
        cc_a1_short = _git("rev-parse", "--short", cc_a1)
        _expect_budget("c7-explicit-base", cc_a1, "cc-b", 0, ("VERDICT=PASS ",), endswith=f" merge_base={cc_a1_short}")

        # 8. Three-tier test quota boundaries (60/61, 120/121, 240/241, zero prod code) + non-masking with higher verdicts
        _git("checkout", "-q", "-b", "quota-base", mb_sha)
        q_base = _git("rev-parse", "HEAD")
        def _quota_commit(label: str, code_n: int, test_n: int, extra: dict[str, str] | None = None) -> str:
            _git("checkout", "-q", "--detach", q_base)
            files = dict(extra or {})
            if code_n:
                files["src/q.ts"] = "".join(f"export const c{i} = {i};\n" for i in range(code_n))
            if test_n:
                files["tests/q.test.ts"] = "".join(f"assert({i} === {i});\n" for i in range(test_n))
            return _write_commit(f"q-{label}", files)

        # Zero prod code: 60 pass, 61 & 120 soft warn, 121 hard block
        _expect_budget("c8-zero-60", q_base, _quota_commit("zero-60", 0, 60), 0, ("VERDICT=PASS ", "SCORE_CAP=10/10 ", " code_add=0 ", " test_add=60 "), forbid=("WARN=",))
        _expect_budget("c8-zero-61", q_base, _quota_commit("zero-61", 0, 61), 0, ("VERDICT=PASS ", "SCORE_CAP=8/10 ", " WARN=WARN_TEST_QUOTA ", " code_add=0 ", " test_add=61 "))
        _expect_budget("c8-zero-120", q_base, _quota_commit("zero-120", 0, 120), 0, ("VERDICT=PASS ", "SCORE_CAP=8/10 ", " WARN=WARN_TEST_QUOTA ", " code_add=0 ", " test_add=120 "))
        _expect_budget("c8-zero-121", q_base, _quota_commit("zero-121", 0, 121), 2, ("VERDICT=TEST_BLOAT_CHECK ", "SCORE_CAP=5/10 ", " code_add=0 ", " test_add=121 "), forbid=("WARN=",))
        # Ratio & 60/61, 120/121, 240/241 boundaries + --allow-tests exemption
        _expect_budget("c8-31c-61t-pass", q_base, _quota_commit("31c-61t", 31, 61), 0, ("VERDICT=PASS ", "SCORE_CAP=10/10 ", " code_add=31 ", " test_add=61 "), forbid=("WARN=",))
        _expect_budget("c8-30c-61t-warn", q_base, _quota_commit("30c-61t", 30, 61), 0, ("VERDICT=PASS ", "SCORE_CAP=8/10 ", " WARN=WARN_TEST_QUOTA ", " code_add=30 ", " test_add=61 "))
        _expect_budget("c8-60c-120t-pass", q_base, _quota_commit("60c-120t", 60, 120), 0, ("VERDICT=PASS ", "SCORE_CAP=10/10 ", " code_add=60 ", " test_add=120 "), forbid=("WARN=",))
        _expect_budget("c8-60c-121t-warn", q_base, _quota_commit("60c-121t", 60, 121), 0, ("VERDICT=PASS ", "SCORE_CAP=8/10 ", " WARN=WARN_TEST_QUOTA ", " code_add=60 ", " test_add=121 "))
        _expect_budget("c8-40c-121t-bloat", q_base, _quota_commit("40c-121t", 40, 121), 2, ("VERDICT=TEST_BLOAT_CHECK ", "SCORE_CAP=5/10 ", " code_add=40 ", " test_add=121 "), forbid=("WARN=",))
        _expect_budget("c8-80c-240t-warn", q_base, _quota_commit("80c-240t", 80, 240), 0, ("VERDICT=PASS ", "SCORE_CAP=8/10 ", " WARN=WARN_TEST_QUOTA ", " code_add=80 ", " test_add=240 "))
        _expect_budget("c8-79c-240t-bloat", q_base, _quota_commit("79c-240t", 79, 240), 2, ("VERDICT=TEST_BLOAT_CHECK ", "SCORE_CAP=5/10 ", " code_add=79 ", " test_add=240 "), forbid=("WARN=",))
        q_241 = _quota_commit("100c-241t", 100, 241)
        _expect_budget("c8-100c-241t-bloat", q_base, q_241, 2, ("VERDICT=TEST_BLOAT_CHECK ", "SCORE_CAP=5/10 ", " code_add=100 ", " test_add=241 "), forbid=("WARN=",))
        _expect_budget("c8-100c-241t-allow", q_base, q_241, 0, ("VERDICT=PASS ", "SCORE_CAP=10/10 ", " code_add=100 ", " test_add=241 "), flags=("--mode", "enforce", "--allow-tests"), forbid=("WARN=",))
        # Co-occurrence: WARN_TEST_QUOTA never masks OVER_1000_*, WARN_500_SPLIT_CHECK, RUST_CFG_PARSE_CHECK, or stricter SCORE_CAP
        _expect_budget("c8-warn-must-split", q_base, _quota_commit("warn-split", 850, 200), 2, ("VERDICT=OVER_1000_MUST_SPLIT ", "SCORE_CAP=4/10 ", " WARN=WARN_TEST_QUOTA "))
        q_nec = _quota_commit("warn-nec", 0, 80, {"presets/q.json": '{"k":1}\n' * 1050})
        _expect_budget("c8-warn-nec", q_base, q_nec, 1, ("VERDICT=OVER_1000_NECESSITY_CHECK ", "SCORE_CAP=6/10 ", " WARN=WARN_TEST_QUOTA "))
        _expect_budget("c8-warn-nec-ok", q_base, q_nec, 0, ("VERDICT=PASS_NECESSARY_1000 ", "SCORE_CAP=8/10 ", " WARN=WARN_TEST_QUOTA ", "confirmed irreducible batch (cap <=8/10)"), flags=("--mode", "enforce", "--confirm-necessary"))
        _expect_budget(
            "c8-warn-500", q_base, _quota_commit("warn-500", 501, 200), 0,
            ("VERDICT=WARN_500_SPLIT_CHECK ", "SCORE_CAP=8/10 ", " WARN=WARN_TEST_QUOTA ", "exceeds soft test quota", "exceeds 500-line budget; run split-loss check (cap <=8/10)"),
            forbid=("6/10",),
        )
        _expect_budget(
            "c8-bloat-500", q_base, _quota_commit("bloat-500", 501, 245), 2,
            ("VERDICT=TEST_BLOAT_CHECK ", "SCORE_CAP=5/10 ", "exceeds hard test quota", "exceeds 500-line budget; run split-loss check (cap <=8/10)"),
            forbid=("WARN=",),
        )
        _expect_budget("c8-rust-uncertain", q_base, _quota_commit("rust-unc", 0, 80, {"src/q_bad.rs": "#[cfg(test)]\nmod unclosed {\n"}), 1, ("VERDICT=RUST_CFG_PARSE_CHECK ", "SCORE_CAP=7/10 "), forbid=("WARN_TEST_QUOTA",))
        _expect_budget(
            "c8-rust-500", q_base, _quota_commit("rust-500", 501, 80, {"src/q_bad.rs": "#[cfg(test)]\nmod unclosed {\n"}), 1,
            ("VERDICT=RUST_CFG_PARSE_CHECK ", "SCORE_CAP=7/10 ", "exceeds 500-line budget; run split-loss check (cap <=8/10)"),
            forbid=("WARN_TEST_QUOTA",),
        )

outbound_script = console_root / "scripts/check-outbound.py"
if not os.access(outbound_script, os.X_OK):
    errors.append("babbage/scripts/check-outbound.py must be executable")
else:
    with tempfile.TemporaryDirectory() as td:
        tmp = pathlib.Path(td)
        out_env = {**os.environ, "XDG_CONFIG_HOME": str(tmp / "xdg")}
        sample = tmp / "sample.md"

        # Runs the script by path, as <skill-dir>/scripts/ does, on a file and on stdin; both must agree.
        def _outbound(label: str, text: str, fail: bool, tokens: tuple[str, ...], raws: tuple[str, ...] = ()) -> None:
            sample.write_text(text, encoding="utf-8")
            by_file, by_stdin = (
                subprocess.run([str(outbound_script), *argv], input=stdin, env=out_env, capture_output=True, text=True)
                for argv, stdin in (((str(sample),), ""), ((), text))
            )
            output = by_file.stdout + by_file.stderr + by_stdin.stderr
            if (
                (by_file.returncode, by_file.stdout) != (by_stdin.returncode, by_stdin.stdout)
                or (by_file.returncode != 0) != fail
                or any(t not in by_file.stdout for t in tokens)
                or any(r in output for r in raws)
            ):
                errors.append(f"check-outbound.py {label} failed (rc={by_file.returncode}/{by_stdin.returncode}): {output.strip()}")

        ip = lambda *octets: ".".join(map(str, octets))
        # Each sample sits inside a fence and is joined at runtime, so no realistic raw value appears literally here.
        for category, value, raw in (
            ("home-path", os.path.join("/Users", "alice", "repo"), "alice"),
            ("home-path", os.path.join("/home", "_bob", "repo"), "_bob"),
            ("temp-path", os.path.join("/tmp", "run-123", "out.png"), "run-123"),
            ("temp-path", os.path.join("/tmp", "截图.png"), "截图"),
            ("temp-path", '"' + os.path.join("/tmp", "build output", "customer-report.png") + '"', "customer-report.png"),
            ("temp-path", os.path.join("/private", "tmp", "shot-1.png"), "shot-1.png"),
            ("temp-path", os.path.join("/var", "folders", "ab", "cd1234", "T", "shot.png"), "cd1234"),
            ("temp-path", "TMPDIR=" + os.path.join("/private", "var", "folders", "zz", "xy99", "T", "out.log"), "xy99"),
            ("gate-output", "[PR-" + "BUDGET] VERDICT=" + "PASS SCORE_" + "CAP=10/10 non_lock=12 merge_base=abc1234", "abc1234"),
            ("gate-output", "> [TRIAL-PR-" + "BUDGET] VERDICT=" + "TEST_BLOAT_CHECK WARN=WARN_TEST_QUOTA SCORE_" + "CAP=5/10", "TEST_BLOAT_CHECK"),
            ("gate-output", "Budget: VERDICT=" + "WARN_500_SPLIT_CHECK SCORE_" + "CAP=8/10", "WARN_500_SPLIT_CHECK"),
            ("config-dir", "cat ~/" + ".ssh/config", ".ssh"),
            ("config-dir", "ls $HOME/" + ".t3/state", ".t3"),
            ("t3-thread", "t3-" + "thread://v2/abc/def", "thread://"),
            ("t3-thread", "mcp:" + "launch:7fd75d31", "7fd75d31"),
            ("t3-thread", "thread:delegated-" + "task:9a8b7c", "9a8b7c"),
            ("t3-thread", "delegated-" + "task:5e6f7a", "5e6f7a"),
            ("t3-thread", '"threadId": "' + "c0ffee12" + '"', "c0ffee12"),
            ("t3-thread", "`threadId`: `" + "c0ffee34" + "`", "c0ffee34"),
            ("t3-thread", '"threadId":\n  "' + "c0ffee56" + '", "host": "' + ip(10, 0, 0, 7) + '"', "c0ffee56"),
            ("private-ip", ip(10, 1, 2, 3), ip(10, 1, 2, 3)),
            ("private-ip", ip(172, 20, 0, 5), ip(172, 20, 0, 5)),
            ("private-ip", ip(192, 168, 1, 10), ip(192, 168, 1, 10)),
            ("private-ip", ip(100, 64, 0, 7), ip(100, 64, 0, 7)),
            ("local-host", "ssh NAS" + ".LOCAL", "NAS"),
            ("token", "gh" + "p_" + "A1b2C3d4" * 4 + "Zz9Y", "A1b2C3d4"),
            ("token", "gh" + "o_" + "E5f6", "E5f6"),
            ("token", "gh" + "s_" + "J9k0L1m2" * 4 + "Vv7U", "J9k0L1m2"),
            ("token", "github" + "_pat_" + "11ABCDEFG" * 9, "11ABCDEFG"),
            ("token", "sk" + "-proj" + "x7Q" * 8, "x7Qx7Q"),
            ("token", "AK" + "IA" + "QRSTUVWXYZ234567", "QRSTUVWXYZ"),
            ("token", "xo" + "xb-" + "1234-5678-abcd", "5678-abcd"),
            ("token", "-----BEGIN " + "RSA PRIVATE KEY-----", "PRIVATE"),
        ):
            _outbound(f"{category} sample", f"```text\n{value}\n```\n", True, (f"{category}:2:",), (raw,))
        multi = f"{os.path.join('/Users', 'alice')}/repo\nkey {'sk' + '-' + 'z9' * 12} on {ip(10, 0, 0, 8)} or {ip(10, 0, 0, 9)}\n"
        _outbound("multi-hit", multi, True, ("home-path:1:", "token:2:", "private-ip:2:", "FAIL: 4 hit(s)"), ("alice", "z9z9", "0.8", "0.9"))

        table = tmp / "xdg/babbage/routing.md"
        table.parent.mkdir(parents=True)
        table.write_text(
            "| Slot | Instance ID | Model ID | Effort | Extra Options | Model Family |\n|---|---|---|---|---|---|\n"
            "| Pool: Code: Backend | `acme-relay` | `acme-gw/pool-a/model-x-2` | `xhigh` | `{}` | `model-x` |\n"
            "| Pool: Code: Backend | `acme-other` | `acme-gw/pool-a/model-x-2` | `xhigh` | `{}` | `model-x` |\n"
            "| Hygiene | `hyg-relay` | `hyg-gw/pool-h/model-h-1` | `high` | `{}` | `model-h` |\n"
            "| Review Primary 1 | `codex` | `gpt-5-codex` | `high` | `{}` | `gpt-5` |\n"
            "| Gate Runner | `qa` | `/model-y` | `high` | `{}` | `model-y` |\n| Review Fallback | — | — | — | — | — |\n",
            encoding="utf-8",
        )
        _outbound(
            "routing instance", "Route via acme-relay.\nAlternate acme-other.\nAsk qa.\nLegacy hyg-relay.\n", True,
            ("routing-instance:1:", "routing-instance:2:", "routing-instance:3:", "routing-instance:4:"),
            ("acme-relay", "acme-other", "qa", "hyg-relay"),
        )
        _outbound(
            "routing channel", "Model acme-gw/pool-a/model-x-2\nOld hyg-gw/pool-h/model-h-1\n", True,
            ("routing-channel:1:", "routing-channel:2:"), ("acme-gw", "pool-a", "hyg-gw", "pool-h"),
        )
        _outbound("compliant", (
            "See babbage/scripts/check-outbound.py and https://github.com/321sssrt-bit/babbage/issues/87.\n"
            "Read $HOME/.config/babbage/routing.md and run 123e4567-e89b-12d3-a456-426614174000.\n"
            "Serve on 127.0.0.1, ::1 or localhost and mail noreply@example.com. Model model-x-2 via codex — done.\n"
            "Bare dirs /tmp, /tmp/, /private/tmp, /private/tmp/, /var/folders, /var/folders/, /private/var/folders/, under /tmp/.\n"
            "Placeholders /tmp/<segment>, /private/tmp/<segment>, /var/folders/<segment>/ stay allowed.\n"
            "Relative docs/tmp/example, 文档/tmp/example, ./tmp/example, ../tmp/example, a/private/tmp/example, a/var/folders/ab/cd, https://example.com/tmp/x.\n"
            "Run babbage/scripts/check-pr-budget.sh; discuss VERDICT=PASS or SCORE_CAP=8/10 separately.\n"
            "[PR-BUDGET] and [TRIAL-PR-BUDGET] prose with VERDICT=... and SCORE_CAP=<n>/10, or [PR-BUDGET] VERDICT=PASS alone.\n"
            "Closes #87\nRefs #87\n"
        ), False, ("PASS",))
        table.unlink()
        table.mkdir()
        _outbound("unreadable routing table", "Clean.\n", True, (), (str(tmp),))
        table.rmdir()
        table.write_text(
            "| Slot | Instance ID | Model ID | Effort | Extra Options | Model Family |\n|---|---|---|---|---|---|\n"
            "| Hygiene | `acme-relay` | `acme-gw/pool-a/model-x-2` | `high` | `{}` | `model-x` |\n"
            "| Gate Runner | `qa` | `/model-y` | `high` | `{}` | `model-y` |\n",
            encoding="utf-8",
        )

        # Standalone Git repo self-tests for check-outbound.py --diff.
        drepo = tmp / "diff-repo"; drepo.mkdir()
        local_vars = set(subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).split())
        test_user, test_home = "localdev_99", os.path.join("/Users", "localdev_99")
        diff_env = {**{k: v for k, v in out_env.items() if k not in local_vars}, "HOME": test_home, "USER": test_user, "LOGNAME": test_user}
        host_raw = socket.gethostname().strip().rstrip(".")
        real_local = f"{(host_raw[:-6] if host_raw.lower().endswith('.local') else host_raw.split('.', 1)[0]) or 'localhost'}.local"
        tok_gh, tok_sk = "gh" + "p_" + "A1b2C3d4" * 4 + "Zz9Y", "sk" + "-proj" + "y8R" * 8
        _dgit = lambda *a: subprocess.check_output(["git", "-C", str(drepo), "-c", "user.email=t@e", "-c", "user.name=T", *a], env=diff_env, text=True).strip()
        def _dcommit(msg: str, files: dict[str, str | bytes], rm: tuple[str, ...] = ()) -> str:
            for r in rm: _dgit("rm", "-rf", "-q", r)
            for rel_p, body in files.items():
                fp = drepo / rel_p; fp.parent.mkdir(parents=True, exist_ok=True)
                fp.write_bytes(body) if isinstance(body, bytes) else fp.write_text(body, encoding="utf-8")
            _dgit("add", "-A"); _dgit("commit", "-q", "-m", msg)
            return _dgit("rev-parse", "HEAD")
        def _expect_diff(label: str, argv: tuple[str, ...], exp_rc: int, tokens: tuple[str, ...] = (), raws: tuple[str, ...] = ()) -> None:
            r = subprocess.run([str(outbound_script), *argv], env=diff_env, capture_output=True, text=True)
            out = r.stdout + r.stderr
            if r.returncode != exp_rc or any(t not in r.stdout for t in tokens) or any(w in out for w in raws):
                errors.append(f"check-outbound.py --diff {label} failed (rc={r.returncode}): {out.strip()}")

        _dgit("init", "-q")
        dbase = _dcommit("base", {"legacy.txt": f"old={tok_gh}\nip={ip(10, 9, 9, 9)}\nkeep=1\n", "cfg.json": '"threadId":\n  "old"\n'})
        _dgit("checkout", "-q", "-b", "clean-br", dbase)
        _dcommit("clean", {
            "src/ok.py": (f"h = ({os.path.join('/Users', 'alice', 'repo')!r}, {os.path.join('/home', 'bob', 'repo')!r})\n"
                          f"t = {os.path.join('/tmp', 'run-123', 'out.png')!r}\n"
                          "c = ('10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '100.64.0.0/10', '192.168.1.0/24')\n"
                          "p = ('example-printer.local', 'qa acme-relay'); threadId = msg.threadId  # threadId: string\n"),
            "legacy.txt": "keep=1\n", "bin/a.bin": b"\x00\x01" + tok_gh.encode() + b"\x00",
            "schema.json": '{"sortByThreadId": "numeric2"}\n"sortByThreadId":\n  "numeric2"\n',
        })
        _expect_diff("clean-pass", ("--repo", str(drepo), "--diff", dbase), 0, ("PASS (0 exempted)",))

        _dgit("checkout", "-q", "-b", "hits-br", dbase)
        _dcommit("hits", {
            "src/hits.py": "\n".join((
                f"h1 = {os.path.join(test_home, 'proj')!r}", f"h2 = {os.path.join('/home', test_user, 'proj')!r}",
                f"t1 = {os.path.join('/private', 'tmp', 'shot-1.png')!r}", f"t2 = {os.path.join('/var', 'folders', 'ab', 'cd1234', 'T', 'shot.png')!r}",
                "cfg = '~/" + ".ssh/config'", "tid = '" + "mcp:" + "launch:7fd75d31'",
                f"net = '{ip(10, 1, 2, 3)}'", f"host = '{real_local}'", f"++{tok_gh}", "ch = 'acme-gw/pool-a/model-x-2'", '{"threadId": "' + "c0ffee12" + '"}',
            )) + "\n",
            "cfg.json": '"threadId":\n  "' + "c0ffee56" + '"\n',
            os.path.join("Users", test_user, "note.txt"): "ok\n", f"docs/{tok_gh}.txt": "ok\n",
        })
        _expect_diff(
            "all-hits", ("--repo", str(drepo), "--diff", dbase, "HEAD"), 1,
            ("home-path:src/hits.py:1:", "home-path:src/hits.py:2:", "temp-path:src/hits.py:3:", "temp-path:src/hits.py:4:", "config-dir:src/hits.py:5:",
             "t3-thread:src/hits.py:6:", "private-ip:src/hits.py:7:", "local-host:src/hits.py:8:", "token:src/hits.py:9:", "routing-channel:src/hits.py:10:",
             "t3-thread:src/hits.py:11:", "t3-thread:cfg.json:2:", "home-path:[masked]/note.txt:0:", "token:docs/[masked].txt:0:", "FAIL: 14 hit(s), 0 exempted"),
            (test_user, "shot-1.png", "cd1234", ".ssh", "7fd75d31", "c0ffee12", "c0ffee56", ip(10, 1, 2, 3), real_local, "A1b2C3d4", "acme-gw"),
        )

        _dgit("checkout", "-q", "-b", "exempt-ok", dbase)
        _dcommit("ex-ok", {"src/ex.py": f"a = '{ip(10, 1, 2, 3)}' # outbound-ok: private-ip\nb = '{real_local}' // outbound-ok: local-host\n"})
        _expect_diff("exempt-pass", ("--repo", str(drepo), "--diff", dbase, "HEAD"), 0, ("PASS (2 exempted)",))
        _dgit("checkout", "-q", "-b", "exempt-bad", dbase)
        _dcommit("ex-bad", {"src/bad.py": "\n".join((
            f"k = '{tok_gh}' # outbound-ok: token", f"h = '{test_home}/repo' # outbound-ok: home-path",
            "t = '" + "mcp:" + "launch:9a8b7c' # outbound-ok: t3-thread", "c = '~/" + ".aws/credentials' # outbound-ok: config-dir",
            f"p = '{ip(10, 1, 2, 4)}' # outbound-ok: local-host",
        )) + "\n"})
        _expect_diff(
            "exempt-ignored", ("--repo", str(drepo), "--diff", dbase, "HEAD"), 1,
            ("token:src/bad.py:1:", "home-path:src/bad.py:2:", "t3-thread:src/bad.py:3:",
             "config-dir:src/bad.py:4:", "private-ip:src/bad.py:5:", "FAIL: 5 hit(s), 0 exempted"),
            ("A1b2C3d4", test_user, "9a8b7c", ".aws", ip(10, 1, 2, 4)),
        )

        _dgit("checkout", "-q", "-b", "hist-br", dbase)
        _dcommit("add-secret", {"temp_secret.py": f"SECRET = '{tok_sk}'\n"}); _dcommit("del-secret", {}, rm=("temp_secret.py",))
        _expect_diff("history-caught", ("--repo", str(drepo), "--diff", dbase), 1, ("token:temp_secret.py:1:", "FAIL: 1 hit(s), 0 exempted"), ("y8Ry8R",))

        for label, argv in (("diff-no-ref", ("--diff",)), ("diff-3-refs", ("--diff", dbase, "HEAD", "x")),
                            ("diff-with-file", (str(sample), "--diff", dbase)), ("repo-only", ("--repo", str(drepo))), ("bad-flag", ("--nope",))):
            _expect_diff(label, argv, 64)
        _expect_diff("invalid-ref", ("--repo", str(drepo), "--diff", "no-such-ref", "HEAD"), 65, raws=("no-such-ref",))
        _expect_diff("missing-repo", ("--repo", str(tmp / "missing-repo"), "--diff", dbase, "HEAD"), 65, raws=(str(tmp),))
        _dgit("checkout", "-q", "--orphan", "orphan-br"); _dgit("rm", "-rf", "-q", "."); _dcommit("orphan", {"o.txt": "x\n"})
        _expect_diff("no-merge-base", ("--repo", str(drepo), "--diff", dbase, "orphan-br"), 65)
        _dgit("checkout", "-q", "-b", "cc-a", dbase); cca = _dcommit("cca", {"a.txt": "a\n"})
        _dgit("checkout", "-q", "-b", "cc-b", dbase); ccb = _dcommit("ccb", {"b.txt": "b\n"})
        _dgit("checkout", "-q", "cc-a"); _dgit("merge", "--no-ff", "-q", "-m", "mb", ccb)
        _dgit("checkout", "-q", "cc-b"); _dgit("merge", "--no-ff", "-q", "-m", "ma", cca)
        _expect_diff("multi-merge-base", ("--repo", str(drepo), "--diff", "cc-a", "cc-b"), 65)

brief_script = console_root / "scripts/check-brief.py"
if not brief_script.is_file():
    errors.append("missing babbage/scripts/check-brief.py")
elif not os.access(brief_script, os.X_OK):
    errors.append("babbage/scripts/check-brief.py must be executable")
else:
    with tempfile.TemporaryDirectory() as td:
        b_sample = pathlib.Path(td) / "brief.md"
        def _brief(label: str, text: str, exp_rc: int, tokens: tuple[str, ...] = (), forbid: tuple[str, ...] = (), flags: tuple[str, ...] = ()) -> None:
            raw_in = text.encode("utf-8")
            b_sample.write_bytes(raw_in)
            by_file, by_stdin = (subprocess.run([str(brief_script), *flags, *a], input=s, capture_output=True) for a, s in (((str(b_sample),), b""), ((), raw_in)))
            f_out, f_err = by_file.stdout.decode("utf-8"), by_file.stderr.decode("utf-8")
            s_out, s_err = by_stdin.stdout.decode("utf-8"), by_stdin.stderr.decode("utf-8")
            out = f_out + f_err + s_err
            if (by_file.returncode, f_out, f_err) != (by_stdin.returncode, s_out, s_err) or by_file.returncode != exp_rc or any(t not in f_out for t in tokens) or any(f in out for f in forbid):
                errors.append(f"check-brief.py {label} failed (rc={by_file.returncode}/{by_stdin.returncode}): {out.strip()}")

        _M_DUAL = (
            "- Review Mode: standard-dual\n- Review A: providerInstanceId=`claudeAgent`, model=`claude-opus-4`, options=`{}`\n"
            "- Review B: providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{}`\n"
            "- Gate Runner: providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{}`"
        )
        _M_VIEW = (
            "\n- Viewer: Baseline Screenshot: providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{}`"
            "\n- Viewer: Visual Review: providerInstanceId=`claudeAgent`, model=`claude-opus-4`, options=`{}`"
        )
        _M_DEGRADED = _M_DUAL.replace("standard-dual", "degraded-single").replace(
            "- Review B: providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{}`\n", ""
        )
        _T_LINK = "Tower Thread: [Tower · demo · Gen 1](https://example.test/t/1) (threadId: demo-1)\n"
        def _code_brief(
            heading: str = "# 【后端】 #170 | Add brief validator", header_extra: str = "",
            scope: str = "- Allowed Files: babbage/scripts/check-brief.py\n- Required Reads: babbage/docs/ticket-template.md",
            gates: str = "- Iteration Check: ./scripts/check.sh\n- Final Gate: ./scripts/check.sh",
            models: str = _M_DUAL, tail: str = "",
        ) -> str:
            return (
                f"{heading}\n\nRole instruction: Read /opt/babbage/docs/roles/coder.md first.\nSkill dir: /opt/babbage\n{_T_LINK}"
                "Ticket: https://github.com/org/repo/issues/170\nBase and Authorization:\n- Worktree Base: origin/main\n"
                f"- PR Base: main\n- Direct Test Evidence: authorized on temporary non-production resources for this Ticket\n{header_extra}\n"
                f"## Scope\n{scope}\n\n## Gates\n{gates}\n\n## Isolated Resources\n- none\n\n## Subagent Models\n{models}\n{tail}"
            )
        def _ro_brief(questions: str = "- How does routing resolve?\n  ```ts\n  ## Fake\n  - Allowed Files: <T>\n  export type Box<T> = { v: T };\n  ```") -> str:
            return (
                f"# Read-only | Inspect routing\n\nRole instruction: Read /opt/babbage/docs/roles/explorer.md first.\nSkill dir: /opt/babbage\n{_T_LINK}"
                f"Objective: Inspect routing resolution across skill docs.\n\n## Scope\n- Search Scope: babbage/docs/routing.md\n\n## Questions\n{questions}\n"
            )
        def _sweep_brief(allowed_body: str) -> str:
            return (
                f"# Sweep | Remove unused helpers\n\nRole instruction: Read /opt/babbage/docs/roles/sweeper-execute.md first.\nSkill dir: /opt/babbage\n{_T_LINK}"
                "Scan Base SHA: 0123456789abcdef\nBase and Authorization:\n- Worktree Base: origin/main\n- PR Base: main\n"
                "- Direct Test Evidence: authorized on temporary non-production resources for this Sweep\n\n"
                f"## Scope\n- Allowed Files:\n{allowed_body}\n- Exclusions: none\n\n## Gates\n- Final Gate: ./scripts/check.sh\n\n## Isolated Resources\n- none\n"
            )
        def _runner_brief(heading: str = "# Run | eval-2026-12 | Run nightly benchmark", code_ref: str = "0123456789abcdef" * 2 + "01234567", lock: str = "gpu:0", extra_exec: str = "", header_extra: str = "", tail: str = "") -> str:
            return (
                f"{heading}\n\nRole instruction: Read /opt/babbage/docs/roles/runner.md first.\nSkill dir: /opt/babbage\n{_T_LINK}"
                f"Code Ref: {code_ref}\n{header_extra}\n## Execution\n- Run Authorization: user-approved benchmark; no code edits or PR\n"
                f"- Artifact Storage: /srv/artifacts/eval-2026-12\n- Resource Lock: {lock}\n- Run Budget: 45m wall-clock\n"
                f"- Abort Conditions: OOM or non-zero exit\n- Run Commands: python3 bench.py --seed 7\n- Pass Criteria: p95 <= 120ms and exit 0\n{extra_exec}{tail}"
            )

        # Compliant samples
        _brief("code-backend", _code_brief(), 0, ("PASS (code,",), ("WARN:",))
        _brief("code-exclusions", _code_brief(scope="- Allowed Files: src/a.py\n- Exclusions: src/b.py\n- Required Reads: none"), 0, ("PASS (code,",), ("WARN:",))
        _brief("code-visual-capture", _code_brief(heading="# [Visual] #170 | Update card", scope="- Allowed Files: src/card.tsx\n- Required Reads: none\n- Capture Evidence: /dashboard desktop 1920x1080 @1x", models=_M_DUAL + _M_VIEW), 0, ("PASS (code,",), ("WARN:",))
        custom_visual = "# [Showcase] #170 | Update card"
        _brief("custom-visual", _code_brief(heading=custom_visual, models=_M_DUAL + _M_VIEW + ", runtimeMode=`full-access`"), 0, ("PASS (code,",), flags=("--visual",))
        _brief("custom-visual-missing-viewers", _code_brief(heading=custom_visual), 1,
               ("Viewer: Baseline Screenshot", "Viewer: Visual Review", "FAIL:"), flags=("--visual",))
        _brief("code-degraded-single", _code_brief(models=_M_DEGRADED), 0, ("PASS (code,",), ("WARN:",))
        def _co_brief(
            heading: str = "# 【后端】#170+#171 | Joint update",
            tickets: str = "Tickets: https://github.com/org/repo/issues/170, https://github.com/org/repo/issues/171",
            joint: str = "- Joint Delivery: #170, #171 (authorized batch policy)\n",
            scope: str = "- Allowed Files: src/core.py\n- Required Reads: none",
            models: str = _M_DUAL, extra_ba: str = "",
        ) -> str:
            return _code_brief(heading=heading, header_extra=joint + extra_ba, scope=scope, models=models).replace(
                "Ticket: https://github.com/org/repo/issues/170", tickets, 1
            )
        _brief("code-co-inline", _co_brief(), 0, ("PASS (code,",), ("WARN:",))
        _brief("code-co-bullets", _co_brief(
            heading="# [Backend] #170+#171 | Joint update",
            tickets="Tickets:\n- https://github.com/org/repo/issues/170\n- https://github.com/org/repo/issues/171",
        ), 0, ("PASS (code,",), ("WARN:",))
        _brief("code-co-visual", _co_brief(
            heading="# 【视觉】#170+#171 | Joint card polish",
            scope="- Allowed Files: src/card.tsx\n- Required Reads: none\n- Capture Evidence: /card desktop 1920x1080 @1x",
            models=_M_DUAL + _M_VIEW,
        ), 0, ("PASS (code,",), ("WARN:",))
        _brief("runner-sha", _runner_brief(), 0, ("PASS (runner,",), ("WARN:",))
        _brief("runner-sha256-git", _runner_brief(code_ref="0123456789abcdef" * 4), 0, ("PASS (runner,",), ("WARN:",))
        _brief("runner-digest", _runner_brief(code_ref="ghcr.io/org/eval@sha256:" + ("a1b2c3d4" * 8)), 0, ("PASS (runner,",), ("WARN:",))
        _brief(
            "ro-free-list-no-collision",
            _ro_brief("- Budget: how does check-pr-budget.sh count deletions?\n- Commands: which script runs CI?\n- Lock: how are ports reserved?\n- Storage: where are screenshots written?\n- Target: which branch is base?\n- Criteria: what blocks release?"),
            0, ("PASS (read-only,",), ("WARN:",),
        )
        long_runner = _runner_brief(extra_exec="  " + ("detail " * 550) + "\n")
        _brief("runner-over-3500", long_runner, 0, (f"WARN: runner brief length is {len(long_runner)} chars", f"PASS (runner, {len(long_runner)} chars)"))
        long_ro = _ro_brief("- Check long snippet\n  ```txt\n  " + ("中文说明" * 1000) + "\n  ```")
        _brief("ro-fenced-over-3500", long_ro, 0, (f"PASS (read-only, {len(long_ro)} chars)",), ("WARN:",))
        long_sweep = _sweep_brief(
            "  - dead-code | src/old.ts | lines 1-12\n    ```ts\n    ## Fake Section\n    - Required Reads: <T>\n"
            f"    export const note = '{'中文注释' * 800}';\n    ```\n    verifier: gpt-5-codex, refs: 0\n"
            "  - stale-doc | docs/old.md | lines 3-6\n    - Indented sub-line: kept\n    verifier: gpt-5-codex, refs: 0"
        )
        _brief("sweeper-over-3500", long_sweep, 0, (f"WARN: sweeper brief length is {len(long_sweep)} chars", f"PASS (sweeper, {len(long_sweep)} chars)"))
        long_code = _code_brief(scope="- Allowed Files: " + ("模块/" * 1000) + "a.py\n- Required Reads: none")
        _brief("code-over-3500-unicode", long_code, 0, (f"WARN: code brief length is {len(long_code)} chars", f"PASS (code, {len(long_code)} chars)"))
        cjk_under = _code_brief(scope="- Allowed Files: " + ("中文" * 700) + ".py\n- Required Reads: none")
        assert len(cjk_under) <= 3500 and len(cjk_under.encode("utf-8")) > 3500
        _brief("code-cjk-bytes-over-chars-under", cjk_under, 0, (f"PASS (code, {len(cjk_under)} chars)",), ("WARN:",))
        crlf_base = _code_brief().replace("\n", "\r\n")
        crlf_over = crlf_base.replace("check-brief.py", "a" * (3501 - len(crlf_base) + len("check-brief.py")))
        assert len(crlf_over) == 3501 and len(crlf_over.replace("\r\n", "\n")) <= 3500
        _brief("code-crlf-3501", crlf_over, 0, ("WARN: code brief length is 3501 chars", "PASS (code, 3501 chars)"))

        # Non-compliant samples
        for lbl, body, toks in (
            ("extra-section", _code_brief(tail="\n## Notes\n- Keep small\n"), ("unexpected section '## Notes'", "FAIL:")),
            ("extra-item", _code_brief(scope="- Allowed Files: a.py\n- Required Reads: none\n- Extra Hint: foo"), ("unexpected item '- Extra Hint:'", "FAIL:")),
            ("header-prose", _code_brief(header_extra="\nDo not touch unrelated code.\n"), ("unexpected prose in header", "FAIL:")),
            ("section-prose", _code_brief(scope="- Allowed Files: a.py\nUnowned prose line.\n- Required Reads: none"), ("unowned prose in '## Scope'", "FAIL:")),
            ("missing-section", _code_brief().replace("\n## Gates\n- Iteration Check: ./scripts/check.sh\n- Final Gate: ./scripts/check.sh\n", "\n"), ("missing: required section '## Gates'", "FAIL:")),
            ("missing-item", _code_brief(gates="- Iteration Check: ./scripts/check.sh"), ("missing: required item '- Final Gate:'", "FAIL:")),
            ("cross-variant-code", _code_brief(scope="- Allowed Files: a.py\n- Search Scope: src/\n- Required Reads: none"), ("cross-variant item '- Search Scope:'", "FAIL:")),
            ("cross-variant-ro", _ro_brief() + "\n## Gates\n- Final Gate: ./scripts/check.sh\n", ("cross-variant section '## Gates'", "FAIL:")),
            ("cross-variant-ro-list", _ro_brief("- Allowed Files: src/"), ("cross-variant item '- Allowed Files:' forbidden in '## Questions'", "FAIL:")),
            ("cross-variant-sweeper", _sweep_brief("  - dead-code | a.py | L1\n    verifier: gpt-5-codex, refs: 0").replace("- Final Gate:", "- Iteration Check: x\n- Final Gate:"), ("cross-variant item '- Iteration Check:'", "FAIL:")),
            ("degraded-with-review-b", _code_brief(models=_M_DUAL.replace("standard-dual", "degraded-single")), ("'- Review B:' is forbidden", "FAIL:")),
            ("route-placeholder", _code_brief(models=_M_DUAL.replace("providerInstanceId=`claudeAgent`, model=`claude-opus-4`, options=`{}`", "TBD")), ("invalid route for '- Review A:'", "FAIL:")),
            ("route-placeholder-field", _code_brief(models=_M_DUAL.replace("model=`claude-opus-4`", "model=`tbd`")), ("placeholder in route for '- Review A:'", "FAIL:")),
            ("identical-review-routes", _code_brief(models=_M_DUAL.replace(
                'providerInstanceId=`claudeAgent`, model=`claude-opus-4`, options=`{}`',
                'providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{"reasoningEffort":"high"}`',
            )), ("same providerInstanceId and model", "FAIL:")),
            ("invalid-route-options", _code_brief(models=_M_DUAL.removesuffix("`{}`") + "`{invalid}`"), ("invalid JSON object in options for '- Gate Runner:'", "FAIL:")),
            ("single-ticket-mismatch", _code_brief(heading="# [Backend] #171 | Wrong Ticket number"), ("heading Ticket #171 must match 'Ticket:' Issue #170", "FAIL:")),
            ("single-ticket-not-url", _code_brief().replace("Ticket: https://github.com/org/repo/issues/170", "Ticket: undecided"), ("invalid Issue URL 'undecided' in 'Ticket:'", "FAIL:")),
            ("hygiene-rejected", _code_brief(models=_M_DUAL + "\n- Hygiene: providerInstanceId=`codex`, model=`gpt-5-codex`, options=`{}`"), ("unexpected item '- Hygiene:'", "FAIL:")),
            ("continued-review-mode", _code_brief(models=_M_DEGRADED.replace("degraded-single", "\n  standard-dual")), ("missing: required item '- Review B:'", "FAIL:")),
            ("split-placeholder-mode", _code_brief(models=_M_DUAL.replace("standard-dual", "<standard-dual\n  or degraded-single>")), ("invalid 'Review Mode:' value", "FAIL:")),
            ("visual-missing-viewer", _code_brief(scope="- Allowed Files: a.tsx\n- Required Reads: none\n- Capture Evidence: /home desktop"), ("Viewer: Baseline Screenshot", "Viewer: Visual Review", "FAIL:")),
            ("xor-both-scope", _code_brief(scope="- Allowed Files: a.py\n- Investigation Scope: src/\n- Required Reads: none"), ("mutually exclusive items", "FAIL:")),
            ("placeholder", _code_brief().replace("/opt/babbage/docs/roles/coder.md", "<skill-dir>/docs/roles/coder.md"), ("unexpanded placeholder '<skill-dir>'", "FAIL:")),
            ("embedded-placeholder", _code_brief(scope="- Allowed Files: src/worker<Ticket number>.py\n- Required Reads: none"), ("unexpanded placeholder '<Ticket number>'", "FAIL:")),
            ("duplicate-item", _code_brief(gates="- Iteration Check: ./scripts/check.sh\n- Final Gate: ./scripts/check.sh\n- Final Gate: ./scripts/check.sh"), ("duplicate item '- Final Gate:'", "FAIL:")),
            ("duplicate-section-extra", _code_brief(tail="\n## Gates\n- Extra Hint: x\n"), ("duplicate section '## Gates'", "unexpected item '- Extra Hint:'", "FAIL: 2 violation(s)")),
            ("duplicate-section-xor", _code_brief(tail="\n## Scope\n- Allowed Files: a.py\n- Investigation Scope: src/\n- Required Reads: none\n"), ("duplicate section '## Scope'", "mutually exclusive items", "FAIL: 2 violation(s)")),
            ("multi-violations", _code_brief(header_extra="\nExtra prose.\n", scope="- Allowed Files: <files>\n- Required Reads: none", tail="\n## Bonus\n- x\n"), ("unexpected prose in header", "unexpanded placeholder '<files>'", "unexpected section '## Bonus'", "FAIL: 3 violation(s)")),
            ("runner-heading-mismatch", _runner_brief(heading="# [Backend] #196 | Wrong heading"), ("cross-variant heading (code) conflicts with runner brief", "FAIL:")),
            ("runner-bad-heading", _runner_brief(heading="# Run | missing-objective"), ("invalid heading format for runner brief", "FAIL:")),
            ("runner-missing-code-ref", _runner_brief().replace("Code Ref: 0123456789abcdef0123456789abcdef01234567\n", ""), ("missing: required header key 'Code Ref:'", "FAIL:")),
            ("runner-missing-item", _runner_brief().replace("- Pass Criteria: p95 <= 120ms and exit 0\n", ""), ("missing: required item '- Pass Criteria:'", "FAIL:")),
            ("runner-mutable-ref-main", _runner_brief(code_ref="main"), ("mutable or invalid 'Code Ref:' value 'main'", "FAIL:")),
            ("runner-mutable-ref-origin", _runner_brief(code_ref="origin/main"), ("mutable or invalid 'Code Ref:' value 'origin/main'", "FAIL:")),
            ("runner-mutable-ref-head", _runner_brief(code_ref="HEAD~1"), ("mutable or invalid 'Code Ref:' value 'HEAD~1'", "FAIL:")),
            ("runner-mutable-ref-tag", _runner_brief(code_ref="refs/tags/v2.1.0"), ("mutable or invalid 'Code Ref:' value 'refs/tags/v2.1.0'", "FAIL:")),
            ("runner-short-sha", _runner_brief(code_ref="01234567"), ("mutable or invalid 'Code Ref:' value '01234567'", "FAIL:")),
            ("runner-empty-lock-blank", _runner_brief(lock=""), ("empty value for '- Resource Lock:'", "FAIL:")),
            ("runner-empty-lock-fence", _runner_brief(lock="\n  ```\n  ```"), ("'- Resource Lock:' must name a concrete exclusive lock", "FAIL:")),
            ("runner-empty-lock-none", _runner_brief(lock="none"), ("'- Resource Lock:' must name a concrete exclusive lock", "FAIL:")),
            ("runner-empty-lock-dash", _runner_brief(lock="—"), ("'- Resource Lock:' must name a concrete exclusive lock", "FAIL:")),
            ("runner-forbid-subagent-models", _runner_brief(tail=f"\n## Subagent Models\n{_M_DUAL}\n"), ("cross-variant section '## Subagent Models'", "FAIL:")),
            ("runner-forbid-pr-base-header", _runner_brief(header_extra="Base and Authorization:\n- PR Base: main\n"), ("cross-variant header key 'Base and Authorization:'", "cross-variant item under 'Base and Authorization:' forbidden in runner brief", "FAIL:")),
            ("runner-forbid-pr-base-item", _runner_brief(extra_exec="- PR Base: main\n"), ("cross-variant item '- PR Base:' in '## Execution' for runner brief", "FAIL:")),
            ("runner-forbid-gates", _runner_brief(tail="\n## Gates\n- Final Gate: ./scripts/check.sh\n"), ("cross-variant section '## Gates'", "FAIL:")),
            ("cross-variant-ro-runner-label", _ro_brief("- Resource Lock: gpu:0"), ("cross-variant item '- Resource Lock:' forbidden in '## Questions'", "FAIL:")),
            ("code-with-runner-section", _code_brief(tail="\n## Execution\n- Resource Lock: gpu:0\n"), ("cross-variant section '## Execution'", "FAIL:")),
            ("co-both-ticket-keys", _co_brief(tickets="Ticket: https://github.com/org/repo/issues/170\nTickets: https://github.com/org/repo/issues/170, https://github.com/org/repo/issues/171"), ("mutually exclusive header keys", "FAIL:")),
            ("co-only-one-url", _co_brief(tickets="Tickets: https://github.com/org/repo/issues/170"), ("exactly 2 unique Issue URLs (got 1)", "FAIL:")),
            ("co-three-urls", _co_brief(tickets="Tickets: https://github.com/org/repo/issues/170, https://github.com/org/repo/issues/171, https://github.com/org/repo/issues/172"), ("exactly 2 unique Issue URLs (got 3)", "FAIL:")),
            ("co-dup-url", _co_brief(tickets="Tickets: https://github.com/org/repo/issues/170, https://github.com/ORG/repo/issues/170/"), ("duplicate Ticket URL in 'Tickets:'", "FAIL:")),
            ("co-cross-repo", _co_brief(tickets="Tickets: https://github.com/org/repo/issues/170, https://github.com/org/other/issues/171"), ("same repository", "FAIL:")),
            ("co-bad-url", _co_brief(tickets="Tickets: #170, #171"), ("invalid Issue URL", "FAIL:")),
            ("co-missing-joint", _co_brief(joint=""), ("missing: required item '- Joint Delivery:'", "FAIL:")),
            ("co-joint-on-single", _code_brief(header_extra="- Joint Delivery: #170, #171 (authorized batch policy)\n"), ("'- Joint Delivery:' requires 'Tickets:'", "FAIL:")),
            ("co-joint-mismatch", _co_brief(joint="- Joint Delivery: #170, #999 (authorized batch policy)\n"), ("must match 'Tickets:'", "FAIL:")),
            ("co-joint-no-policy", _co_brief(joint="- Joint Delivery: #170, #171\n"), ("invalid '- Joint Delivery:' value", "FAIL:")),
            ("co-joint-fenced-only", _co_brief(joint="- Joint Delivery:\n  ```\n  ```\n"), ("invalid '- Joint Delivery:' value", "FAIL:")),
            ("co-joint-unauthorized", _co_brief(joint="- Joint Delivery: #170, #171 (unauthorized batch policy)\n"), ("invalid '- Joint Delivery:' value", "FAIL:")),
            ("co-heading-comma", _co_brief(heading="# [Backend] #170, #171 | Joint update"), ("invalid heading format for code brief", "FAIL:")),
            ("co-heading-single", _co_brief(heading="# 【后端】#170 | Joint update"), ("heading must list both Tickets", "FAIL:")),
            ("co-heading-on-single", _code_brief(heading="# 【后端】#170+#171 | Single"), ("co-dispatch heading requires 'Tickets:'", "FAIL:")),
            ("co-with-investigation", _co_brief(scope="- Investigation Scope: src/\n- Required Reads: none"), ("'- Investigation Scope:' is incompatible with co-dispatch", "FAIL:")),
            ("co-with-test-infra", _co_brief(extra_ba="- Test-infra Ticket: tests allowed\n"), ("'- Test-infra Ticket:' is incompatible with co-dispatch", "FAIL:")),
            ("co-with-visual-baseline", _co_brief(scope="- Allowed Files: src/a.tsx\n- Required Reads: none\n- Visual Baseline: abc1234", models=_M_DUAL + _M_VIEW), ("'- Visual Baseline:' is incompatible with co-dispatch", "FAIL:")),
            ("runner-with-tickets", _runner_brief(header_extra="Tickets: https://github.com/org/repo/issues/1, https://github.com/org/repo/issues/2\n"), ("cross-variant header key 'Tickets:'", "FAIL:")),
            ("sweeper-with-joint", _sweep_brief("  - dead-code | a.py | L1\n    verifier: gpt-5-codex, refs: 0").replace("- Direct Test Evidence:", "- Joint Delivery: #1, #2 (authorized batch policy)\n- Direct Test Evidence:"), ("cross-variant item '- Joint Delivery:'", "FAIL:")),
        ):
            _brief(lbl, body, 1, toks)
        if subprocess.run([str(brief_script), "--unknown-flag"], capture_output=True, text=True).returncode != 64:
            errors.append("check-brief.py unknown flag must exit 64")

# render-card.py renders every kind with escaped text and html_render-safe CSS, and rejects bad input.
CARD_KINDS = ("candidates", "board", "closeout", "visual", "cleanup", "retro")
card_script = console_root / "scripts/render-card.py"
if not os.access(card_script, os.X_OK):
    errors.append("babbage/scripts/render-card.py must be executable")
else:
    with tempfile.TemporaryDirectory() as td:
        tdp = pathlib.Path(td).resolve()
        evil = "<script>x</script>&\"'"
        card_samples = {
            "candidates": {"summary": {evil: 1}, "rows": [{"wave": 1, "track": "后端", "change": evil, "deps": [{"text": "dep-badge", "tone": "warning"}], "status": {"text": "ok", "tone": "success"}}]},
            "board": {"tower": "Gen 1", "base": evil, "rows": [{"ticket": "#1", "pending": [evil]}]},
            "closeout": {"items": [{"ticket": "#1", "pr": "#2", "gate": evil, "reviews": ["A 9/10"], "takeover": "yes"}]},
            "visual": {"items": [{"title": evil, "spec": "desktop", "image": f"/tmp/{evil}.png", "changes": ["c"]}], "notes": evil},
            "cleanup": {"rows": [
                {"tier": "Judgment", "category": "dead-code", "id": "J-1", "path": evil, "excerpt": evil},
                {"tier": "Certain", "category": "dead-code", "id": "C-1", "path": "a.py", "range": "whole file"},
            ]},
            "retro": {"execution": [{"model": evil}], "review": [{"pair": "a / b"}], "bottlenecks": [
                {"severity": "low", "bottleneck": "B-low"}, {"severity": "high", "bottleneck": "B-high"},
            ]},
        }
        card_orders = {"cleanup": ("C-1", "J-1"), "retro": ("B-high", "B-low")}
        class BadgeDomCheck(html.parser.HTMLParser):
            def __init__(self) -> None:
                super().__init__()
                self.stack: list[tuple[str, set[str]]] = []
                self.buf: list[str] | None = None
                self.found = False

            def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
                if tag in {"meta", "img", "br", "hr", "input", "link"}:
                    return
                self.stack.append((tag, set((dict(attrs).get("class") or "").split())))
                if len(self.stack) >= 4:
                    (t0, c0), (t1, _), (t2, _), (t3, c3) = self.stack[-4:]
                    if (t0, t1, t2, t3) == ("td", "ul", "li", "span") and not (c0 & {"w", "nw"}) and "b" in c3:
                        self.buf = []

            def handle_data(self, data: str) -> None:
                if self.buf is not None:
                    self.buf.append(data)

            def handle_endtag(self, tag: str) -> None:
                if tag == "span" and self.buf is not None:
                    if "".join(self.buf).strip() == "dep-badge":
                        self.found = True
                    self.buf = None
                for i in range(len(self.stack) - 1, -1, -1):
                    if self.stack[i][0] == tag:
                        del self.stack[i:]
                        break

        for kind in CARD_KINDS:
            out = tdp / f"{kind}.html"
            payload = json.dumps({"kind": kind, "lang": "zh", **card_samples[kind]})
            p = subprocess.run([str(card_script), "--out", str(out)], input=payload, capture_output=True, text=True)
            doc = out.read_text(encoding="utf-8") if p.returncode == 0 and out.is_file() else ""
            css = m[1] if (m := re.search(r"<style>(.*?)</style>", doc, re.S)) else ""
            media_m = next((m for m in re.finditer(r"@media\s*\(max-width\s*:\s*(\d+)px\)\s*\{((?:[^{}]|\{[^{}]*\})*)\}", css, re.S) if 640 <= int(m.group(1)) < 728), None)
            base_css = re.sub(r"@media\s*\([^)]*\)\s*\{(?:[^{}]|\{[^{}]*\})*\}", "", css, flags=re.S)
            mobile_css = media_m.group(2) if media_m else ""
            first, second = card_orders.get(kind, ("", ""))
            badge_dom = BadgeDomCheck()
            if kind == "candidates":
                badge_dom.feed(doc)
            for bad, msg in (
                (p.stdout.strip() != str(out), f"rc={p.returncode} stdout={p.stdout.strip()!r} {p.stderr.strip()}"),
                (evil in doc or html.escape(evil) not in doc, "text fields must be HTML-escaped"),
                (re.search(r"\d\s*vh\b|height\s*:\s*100%|#[0-9a-fA-F]{3,8}\b|\b(?:rgba?|hsla?)\(", css), "vh, height: 100% or fixed colors"),
                (re.search(r"(?:^|[},\s])(?:html|body)\s*[{,]", css), "html/body must stay unstyled"),
                ("var(--" not in css or media_m is None, "missing theme variables or 640px narrow-pane @media"),
                (kind in card_orders and not 0 <= doc.find(first) < doc.find(second), f"{first} must render before {second}"),
                (not all(re.search(rf"(?:^|[,\n}}])\s*{sel}(?=[,\s{{])[^{{}}]*\{{[^}}]*box-sizing\s*:\s*border-box\s*(?:;|(?=\}}))", base_css) for sel in (r"\*", r"\*::before", r"\*::after")), "missing global *, *::before, *::after border-box reset"),
                (not re.search(r"(?:^|[,\n}])\s*td\.w(?=[,\s{])[^{]*\{[^}]*min-width\s*:\s*6em\s*(?:;|(?=\}))", base_css), "missing td.w min-width:6em floor"),
                (not re.search(r"(?:^|[,\n}])\s*\.b(?=[,\s{])[^{]*\{(?=[^}]*max-width\s*:\s*100%\s*(?:;|(?=\})))(?=[^}]*white-space\s*:\s*normal\s*(?:;|(?=\})))(?=[^}]*border-radius\s*:\s*var\(--radius\)\s*(?:;|(?=\})))", base_css), "missing .b default wrap, max-width:100% and var(--radius)"),
                (not re.search(r"(?:^|[,\n}])\s*td\.nw\s+\.b(?=[,\s{])[^{]*\{(?=[^}]*white-space\s*:\s*nowrap\s*(?:;|(?=\})))(?=[^}]*border-radius\s*:\s*999px\s*(?:;|(?=\})))", base_css), "missing desktop td.nw .b nowrap pill rule"),
                (not all(re.search(rf"(?:^|[,\n}}])\s*{tag}(?=[,\s{{])[^{{}}]*\{{[^}}]*display\s*:\s*block\s*(?:;|(?=\}}))", mobile_css) for tag in ("table", "tbody", "tr", "td")), "640px @media must fold table/tbody/tr/td to display:block"),
                (not re.search(r"(?:^|[,\n}])\s*td\.w(?=[,\s{])[^{]*\{[^}]*min-width\s*:\s*0\s*(?:;|(?=\}))", mobile_css), "640px @media must reset td.w min-width:0"),
                (not re.search(r"(?:^|[,\n}])\s*td\.nw\s+\.b(?=[,\s{])[^{]*\{(?=[^}]*white-space\s*:\s*normal\s*(?:;|(?=\})))(?=[^}]*border-radius\s*:\s*var\(--radius\)\s*(?:;|(?=\})))", mobile_css), "640px @media must wrap td.nw .b with var(--radius)"),
                (kind == "candidates" and not badge_dom.found, "non-.w list badge DOM must render td:not(.w,.nw) > ul > li > span.b"),
            ):
                if bad:
                    errors.append(f"render-card.py {kind}: {msg}")
        for label, bad_input in (
            ("invalid JSON", "{bad"), ("unknown kind", '{"kind": "nope"}'), ("non-string kind", '{"kind": []}'),
            ("both ticket and tickets", '{"kind": "board", "rows": [{"ticket": "#1", "tickets": ["#1", "#2"]}]}'),
            ("empty tickets", '{"kind": "candidates", "rows": [{"tickets": []}]}'),
            ("single tickets", '{"kind": "board", "rows": [{"tickets": ["#170"]}]}'),
            ("three tickets", '{"kind": "board", "rows": [{"tickets": ["#170", "#171", "#172"]}]}'),
            ("duplicate tickets", '{"kind": "board", "rows": [{"tickets": ["#170", "#170"]}]}'),
            ("non-list tickets", '{"kind": "closeout", "items": [{"tickets": "#1"}]}'),
            ("bad ticket_changes", '{"kind": "visual", "items": [{"title": "x", "ticket_changes": ["bad"]}]}'),
        ):
            bad_out = tdp / "bad.html"
            p = subprocess.run([str(card_script), "--out", str(bad_out)], input=bad_input, capture_output=True, text=True)
            if p.returncode != 65 or bad_out.exists():
                errors.append(f"render-card.py must exit 65 without output on {label} (rc={p.returncode})")
        co_cards = (
            ("candidates", {"lang": "zh", "rows": [{"wave": 1, "track": "后端", "tickets": ["#101", "#102"], "change": evil, "overlap": "src/core.py", "status": {"text": "ok", "tone": "success"}}]}, ("合车", "#101 + #102", "重叠核心文件", "src/core.py")),
            ("board", {"lang": "en", "rows": [{"wave": 1, "track": "Backend", "tickets": ["#101", "#102"], "change": "joint", "overlap": ["src/a.py", "src/b.py"], "status": "Running"}]}, ("Co-dispatch", "#101 + #102", "Overlap Files", "src/a.py")),
            ("closeout", {"lang": "zh", "items": [{"track": "后端", "tickets": ["#101", "#102"], "pr": "#210", "change": "joint", "overlap": "src/core.py", "gate": "pass"}]}, ("合车", "#101 + #102", "重叠核心文件", "src/core.py")),
            ("visual", {"lang": "zh", "items": [{"title": "Card", "tickets": ["#101", "#102"], "spec": "desktop", "image": "/tmp/a.png", "ticket_changes": [{"ticket": "#101", "changes": [evil]}, {"ticket": "#102", "changes": "pad"}]}]}, ("合车", "#101 + #102", "逐票改动点", html.escape(evil))),
            ("visual-dict", {"kind": "visual", "lang": "en", "items": [{"title": "Card", "tickets": ["#101", "#102"], "spec": "desktop", "ticket_changes": {"#101": [evil], "#102": "pad"}}]}, ("Co-dispatch", "Per-Ticket Changes", html.escape(evil))),
        )
        for lbl, payload_obj, toks in co_cards:
            co_out = tdp / f"co-{lbl}.html"
            data = {"kind": lbl, **payload_obj} if "kind" not in payload_obj else payload_obj
            p = subprocess.run([str(card_script), "--out", str(co_out)], input=json.dumps(data), capture_output=True, text=True)
            doc = co_out.read_text(encoding="utf-8") if p.returncode == 0 and co_out.is_file() else ""
            if p.returncode != 0 or evil in doc or any(t not in doc for t in toks):
                errors.append(f"render-card.py co-dispatch {lbl} failed (rc={p.returncode}): {p.stderr.strip()}")
        src, own_tmp, repo_tmp = tdp / "card.json", tdp / "tmp", tdp / "repo/tmp"
        src.write_text('{"kind": "board"}', encoding="utf-8")
        for d in (own_tmp, repo_tmp, tdp / "repo/.git"):
            d.mkdir(parents=True)
        p = subprocess.run([str(card_script), str(src)], capture_output=True, text=True, env={**os.environ, "TMPDIR": str(own_tmp)})
        default_out = pathlib.Path(p.stdout.strip()) if p.returncode == 0 and p.stdout.strip() else None
        if default_out is None or default_out.suffix != ".html" or not default_out.is_file() or default_out.parent != own_tmp:
            errors.append(f"render-card.py default output must be a new .html file in the temp dir: {p.stdout.strip()} {p.stderr.strip()}")
        p = subprocess.run([str(card_script), str(src)], capture_output=True, text=True, env={**os.environ, "TMPDIR": str(repo_tmp)})
        # Only cards count: the macOS python3 shim may drop its own cache files into TMPDIR.
        if p.returncode == 0 or any(repo_tmp.glob("*.html")):
            errors.append("render-card.py must refuse a default temp dir inside a Git worktree")

# handover-state.py: zero-daemon immutable snapshot, append-only ledger, fail-closed verify and pointer rendering.
hs_script = console_root / "scripts/handover-state.py"
if not hs_script.is_file() or not os.access(hs_script, os.X_OK):
    errors.append("babbage/scripts/handover-state.py must exist and be executable")
elif "os.replace(" in hs_script.read_text(encoding="utf-8"):
    errors.append("handover-state.py must use os.link (never os.replace)")
else:
    import hashlib, stat
    with tempfile.TemporaryDirectory() as td:
        tmp = pathlib.Path(td).resolve()
        hs_env = {**os.environ, "XDG_STATE_HOME": str(tmp / "state")}
        pid, bid = "proj-中文", "batch-gen1"
        exp_hash = hashlib.sha256(json.dumps([pid, bid], ensure_ascii=False, separators=(",", ":")).encode("utf-8")).hexdigest()[:16]
        def _hs(*args: str, stdin: str = "", cwd: pathlib.Path = tmp) -> subprocess.CompletedProcess[str]:
            return subprocess.run([str(hs_script), *args], input=stdin, cwd=str(cwd), env=hs_env, capture_output=True, text=True)
        def _app(gen: int, ev: str, did: str, st: str, exp: str, txt: str) -> subprocess.CompletedProcess[str]:
            return _hs("append", "--project-id", pid, "--batch-id", bid, "--generation", str(gen), "--event-id", ev, "--decision-id", did, "--scope", "batch", "--status", st, "--expiry", exp, "--evidence-ref", "user:1", "--text", txt)
        if any(_app(1, f"eb{i}", "d0", "active", exp, txt).returncode == 0 for i, (exp, txt) in enumerate((("none", "a\tb"), ("none", "a\nb")))):
            errors.append("handover-state.py must reject tabs and newlines in ledger fields")
        for row_t in ((1, "e1", "d-keep", "active", "none", "v1"), (1, "e2", "d-keep", "active", "none", "v2"), (1, "e3", "d-exp", "active", "2026-12-08T11:00:00Z", "past"), (1, "e4", "d-soon", "active", "2026-12-08T13:00:00.5Z", "soon"), (1, "e5", "d-ev", "active", "event:after-merge", "wait"), (1, "e6", "d-sup", "superseded", "none", "in ledger")):
            if _app(*row_t).returncode != 0: errors.append(f"handover-state.py append {row_t[1]} failed")
        if _app(1, "e2", "d-keep", "active", "none", "v2").returncode != 0 or _app(1, "e2", "d-keep", "active", "none", "diff").returncode == 0:
            errors.append("handover-state.py event_id replay idempotency/conflict check failed")
        board_item = {
            "Train": "train-1", "Wave": 1, "Runtime Mode": "auto", "Report Delivery": "Queue", "Ticket": "#10+#11", "Co-dispatch Overlap": "src/core.py", "Member Ticket State": {"#10": "coding", "#11": "coding"},
            "Allowed Files": ["src/core.py"], "PR": "https://example.com/pr/1", "Origin": "Dispatched", "Train Type": "Code Train", "Visual Workflow": "yes", "Status": "Watching", "PR Repair Batches Used": 1,
            "Resource Lock": "gpu-0:train-1", "Clean Rebase Records": [{"old_base": "a"*40, "old_head": "b"*40, "new_base": "c"*40, "new_head": "d"*40, "gate_result": "pass"}],
        }
        base_state = {
            "Skill dir": "/opt/babbage", "Tower Runtime Mode": "full-access", "Routing Cooldowns": [], "Pool Cursors": {}, "Project Ledger": "none", "Batch State": "Continuous Advance", "Authorized Ticket Scope": "#10-#12",
            "Target Base": "main", "Merged Batch Tickets": ["#9"], "In-Flight Board": [board_item], "Active Direct Subagents": [], "Pending Work": {"launch_reservations": [{"key": "k1"}], "post_archive_obligations": [{"ticket": "#9", "visual": "pending"}]},
        }
        cwd_a, cwd_b = tmp / "cwd-a", tmp / "cwd-b"; cwd_a.mkdir(); cwd_b.mkdir()
        w1 = _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "1", "--launch-id", "req-1", "--as-of", "2026-12-08T12:00:00Z", "--input", "-", stdin=json.dumps(base_state), cwd=cwd_a)
        if w1.returncode != 0: errors.append(f"handover-state.py write failed: {w1.stderr.strip()}")
        else:
            meta = json.loads(w1.stdout); snap_p = pathlib.Path(meta["path"]); sdir = snap_p.parent; ledger_p = sdir / "decisions.tsv"
            sealed_d = {d["decision_id"]: d["text"] for d in json.loads(snap_p.read_text(encoding="utf-8"))["User Decisions"]}
            if meta["scope_hash"] != exp_hash or snap_p.name != "gen-1-req-1.json" or sealed_d != {"d-keep": "v2", "d-soon": "soon", "d-ev": "wait"} or stat.S_IMODE(sdir.stat().st_mode) != 0o700 or stat.S_IMODE(snap_p.stat().st_mode) != 0o600 or stat.S_IMODE(ledger_p.stat().st_mode) != 0o600:
                errors.append(f"handover-state.py scope-hash/perms/sealed-fold mismatch: {sealed_d}")
            w1_dup = _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "1", "--launch-id", "req-1", "--as-of", "2026-12-08T12:00:00Z", "--input", "-", stdin=json.dumps(base_state), cwd=cwd_b)
            w1_mut = _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "1", "--launch-id", "req-1", "--as-of", "2026-12-08T12:00:00Z", "--input", "-", stdin=json.dumps({**base_state, "Target Base": "dev"}))
            w1_cmp = _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "1", "--launch-id", "req-2", "--as-of", "2026-12-08T12:00:00Z", "--input", "-", stdin=json.dumps(base_state))
            if w1_dup.returncode != 0 or json.loads(w1_dup.stdout)["status"] != "idempotent" or w1_mut.returncode == 0 or w1_cmp.returncode == 0:
                errors.append("handover-state.py write-once idempotency/mutation/competing-id check failed")
            if _app(1, "e-ret", "d-ret", "active", "none", "nope").returncode == 0 or _app(2, "e7", "d-ev", "closed", "none", "merged").returncode != 0 or _app(2, "e8", "d-late", "active", "none", "late rule").returncode != 0:
                errors.append("handover-state.py retired-gen block or gen 2 late append failed")
            rd = _hs("read", "--snapshot", str(snap_p), "--project-id", pid, "--batch-id", bid, "--generation", "1", "--launch-id", "req-1", "--sha256", meta["sha256"], "--as-of", "2026-12-08T14:00:00Z")
            if rd.returncode != 0: errors.append(f"handover-state.py read failed: {rd.stderr.strip()}")
            else:
                ro = json.loads(rd.stdout); got_d = {d["decision_id"]: d["text"] for d in ro["User Decisions"]}
                if got_d != {"d-keep": "v2", "d-late": "late rule"} or ro["late_events_applied"] != 2 or ro["In-Flight Board"][0]["Clean Rebase Records"][0]["new_head"] != "d"*40 or ro["Pending Work"]["post_archive_obligations"][0]["visual"] != "pending":
                    errors.append(f"handover-state.py fold/overlay or field preservation mismatch: {got_d}")
            for label, bad_p in (
                ("wrong-sha", _hs("read", "--snapshot", str(snap_p), "--project-id", pid, "--batch-id", bid, "--generation", "1", "--launch-id", "req-1", "--sha256", "0"*64, "--as-of", "2026-12-08T14:00:00Z")),
                ("wrong-gen", _hs("read", "--snapshot", str(snap_p), "--project-id", pid, "--batch-id", bid, "--generation", "2", "--launch-id", "req-1", "--sha256", meta["sha256"], "--as-of", "2026-12-08T14:00:00Z")),
                ("missing", _hs("read", "--snapshot", str(sdir / "gen-9-x.json"), "--project-id", pid, "--batch-id", bid, "--generation", "9", "--launch-id", "x", "--sha256", "0"*64, "--as-of", "2026-12-08T14:00:00Z")),
                ("drain-set", _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "2", "--launch-id", "req-d", "--as-of", "2026-12-08T15:00:00Z", "--input", "-", stdin=json.dumps({**base_state, "Drain Set": ["t1"]}))),
                ("bad-rebase", _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "2", "--launch-id", "req-r", "--as-of", "2026-12-08T15:00:00Z", "--input", "-", stdin=json.dumps({**base_state, "In-Flight Board": [{**board_item, "Clean Rebase Records": [{"old_base": "a"}]}]}))),
                ("runner-nolock", _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "2", "--launch-id", "req-l", "--as-of", "2026-12-08T15:00:00Z", "--input", "-", stdin=json.dumps({**base_state, "In-Flight Board": [{**board_item, "Ticket": "none", "Train Type": "Runner Train", "Status": "Frozen Dirty", "Resource Lock": True}]}))),
                *((f"co-{i}", _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "2", "--launch-id", f"req-c{i}", "--as-of", "2026-12-08T15:00:00Z", "--input", "-", stdin=json.dumps({**base_state, "In-Flight Board": [{**board_item, "Member Ticket State": bad_mts}]}))) for i, bad_mts in enumerate(("#10+#11", "#10 -> none, #11 -> none"))),
            ):
                if bad_p.returncode == 0: errors.append(f"handover-state.py fail-closed missed {label}")
            race_in = tmp / "race-in.json"; race_in.write_text(json.dumps(base_state), encoding="utf-8")
            p_a = subprocess.Popen([str(hs_script), "write", "--project-id", pid, "--batch-id", bid, "--generation", "2", "--launch-id", "race-a", "--as-of", "2026-12-08T15:00:00Z", "--input", str(race_in)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=hs_env)
            p_b = subprocess.Popen([str(hs_script), "write", "--project-id", pid, "--batch-id", bid, "--generation", "2", "--launch-id", "race-b", "--as-of", "2026-12-08T15:00:00Z", "--input", str(race_in)], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=hs_env)
            if sorted((p_a.wait() == 0, p_b.wait() == 0)) != [False, True]:
                errors.append(f"handover-state.py concurrent race failed: rc=({p_a.returncode}, {p_b.returncode})")
            w1_after = _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "1", "--launch-id", "req-1", "--as-of", "2026-12-08T12:00:00Z", "--input", "-", stdin=json.dumps(base_state))
            if w1_after.returncode != 0 or json.loads(w1_after.stdout)["status"] != "idempotent":
                errors.append(f"handover-state.py gen-1 exact replay after gen-2 failed: {w1_after.stderr}")
            pt = _hs("render-pointer", "--snapshot", str(snap_p))
            if pt.returncode != 0 or len(pt.stdout.splitlines()) > 30 or len(pt.stdout) > 2500 or any(tok not in pt.stdout for tok in ("Generation: Gen 2", str(snap_p), meta["sha256"], pid, bid, "req-1")) or "Project Ledger:" in pt.stdout or "Active Direct Subagents:" in pt.stdout:
                errors.append(f"handover-state.py render-pointer failed: {pt.stdout} {pt.stderr}")
            big_w = _hs("write", "--project-id", pid, "--batch-id", "batch-big", "--generation", "1", "--launch-id", "req-big", "--as-of", "2026-12-08T12:00:00Z", "--input", "-", stdin=json.dumps({**base_state, "Target Base": "x" * 2400}))
            opt_w = _hs("write", "--project-id", pid, "--batch-id", "batch-opt", "--generation", "1", "--launch-id", "req-opt", "--as-of", "2026-12-08T12:00:00Z", "--input", "-", stdin=json.dumps({**base_state, "Target Base": "main", "Project Ledger": "y" * 2400}))
            opt_pt = _hs("render-pointer", "--snapshot", json.loads(opt_w.stdout)["path"]) if opt_w.returncode == 0 else None
            if big_w.returncode == 0 or list((tmp / "state").rglob("gen-1-req-big.json")) or opt_pt is None or opt_pt.returncode != 0 or len(opt_pt.stdout) > 2500 or "Project Ledger:" in opt_pt.stdout:
                errors.append("handover-state.py pointer pre-check or optional omission failed")
            snap_p.write_text(snap_p.read_text(encoding="utf-8").replace("Continuous Advance", "Stopped", 1), encoding="utf-8")
            tam = _hs("read", "--snapshot", str(snap_p), "--project-id", pid, "--batch-id", bid, "--generation", "1", "--launch-id", "req-1", "--sha256", meta["sha256"], "--as-of", "2026-12-08T14:00:00Z")
            if tam.returncode == 0 or "sha256 mismatch" not in tam.stderr: errors.append("handover-state.py must fail closed on tampered snapshot")
            ledger_p.unlink(); miss_a, miss_w = _app(3, "e9", "d-x", "active", "none", "x"), _hs("write", "--project-id", pid, "--batch-id", bid, "--generation", "3", "--launch-id", "req-3", "--as-of", "2026-12-08T16:00:00Z", "--input", "-", stdin=json.dumps(base_state))
            (sdir / "gen-3-corrupt.json").write_text('{"schema":', encoding="utf-8")
            if miss_a.returncode == 0 or "missing decisions.tsv" not in miss_a.stderr or miss_w.returncode == 0 or "missing decisions.tsv" not in miss_w.stderr or _hs("render-pointer", "--snapshot", str(sdir / "gen-3-corrupt.json")).returncode == 0: errors.append("handover-state.py missing-ledger or truncated-snapshot check failed")

if not (root / ".gitignore").is_file():
    errors.append("missing .gitignore")
else:
    # Keep local state out of Git.
    required_ignored_paths = (
        "CLAUDE.local.md",
        "AGENTS.local.md",
        "MEMORY.md",
        "state.json",
        ".env",
        ".claude/settings.local.json",
        ".t3/state.json",
        "scratch/notes.md",
        ".worktrees/tmp/README.md",
        ".DS_Store",
    )
    for ignored_sample in required_ignored_paths:
        ignore_proc = subprocess.run(
            ["git", "-C", str(root), "check-ignore", "-q", ignored_sample],
            capture_output=True,
            text=True,
        )
        if ignore_proc.returncode != 0:
            errors.append(f".gitignore must ignore {ignored_sample}")

    tracked_all_proc = subprocess.run(
        ["git", "-C", str(root), "ls-files"],
        capture_output=True,
        text=True,
        check=True,
    )
    forbidden_prefixes = (
        ".claude/",
        ".codex/",
        ".gemini/",
        ".t3/",
        ".agents/",
        ".babbage/",
        "scratch/",
        "tmp/",
        ".tmp/",
        "local/",
        ".local/",
        "private/",
        ".worktrees/",
        "worktrees/",
        ".screenshots/",
        "screenshots/",
    )
    for tracked_rel in tracked_all_proc.stdout.splitlines():
        base_name = pathlib.PurePosixPath(tracked_rel).name
        if (
            tracked_rel in {"MEMORY.md", "state.json"}
            or base_name == ".DS_Store"
            or base_name.endswith(".local")
            or ".local." in base_name
            or (base_name == ".env" or (base_name.startswith(".env.") and base_name != ".env.example"))
            or tracked_rel.startswith(forbidden_prefixes)
        ):
            errors.append(f"{tracked_rel} must never be tracked by git")

ls_proc = subprocess.run(
    ["git", "-C", str(root), "ls-files", "--cached", "--others", "--exclude-standard", "*.md"],
    capture_output=True,
    text=True,
    check=True,
)
md_files = sorted(
    f
    for f in ls_proc.stdout.splitlines()
    if f and not f.startswith("babbage/docs/vendor/") and (root / f).is_file()
)

# Vendored docs must not look like skills to drivers that scan skill directories recursively.
for vendor_file in sorted((console_root / "docs/vendor").rglob("*")):
    vendor_rel = vendor_file.relative_to(root).as_posix()
    if vendor_file.name == "SKILL.md":
        errors.append(f"{vendor_rel}: vendored docs must not be named SKILL.md (rename to REFERENCE.md)")
        continue
    if vendor_file.suffix != ".md" or not vendor_file.is_file():
        continue
    vendor_text = vendor_file.read_text(encoding="utf-8")
    if vendor_file.name == "REFERENCE.md" and not vendor_text.startswith("# "):
        errors.append(f"{vendor_rel}: must start with a '# ' heading and carry no YAML frontmatter")
    for m in re.finditer(r"\]\(\s*<?([^)\s>#]*)|^[ \t]{0,3}\[[^\]\n]+\]:[ \t]*(?:\r?\n[ \t]*)?<?([^\s>#]*)", vendor_text, re.M):
        target = m[1] or m[2] or ""
        if target.rsplit("/", 1)[-1] == "SKILL.md":
            errors.append(f"{vendor_rel}: link to {target} must point to REFERENCE.md")

TARGET_REPO_EXAMPLES = {"docs/agents/babbage.md", "docs/agents/babbage-routing.md", "docs/agents/issue-tracker.md"}
EXTERNAL_DOC_NAMES = {
    "AGENTS.md",
    "AGENTS.override.md",
    "CLAUDE.md",
    "CONTRIBUTING.md",
    "GEMINI.md",
    "CODING_STANDARDS.md",
    "MEMORY.md",
}
SKILL_PREFIXES = (SKILL_DIR_PLACEHOLDER,)
ROOT_REPO_PATH_RE = re.compile(
    r"^(?:babbage(?:-(?:cleanup|tickets|setup|retro))?/[^\s`]+|scripts/[^\s`]+"
    r"|docs/adr(?:/[^\s`]*)?|GLOSSARY\.md|LICENSE)$"
)
CONSOLE_REPO_PATH_RE = re.compile(
    r"^docs/(?!roles/<)[^\s`]+$"
)
BARE_REL_FILE_RE = re.compile(r"^[A-Za-z0-9_./-]+\.(?:md|sh|mjs|yaml|yml)$")

anchor_cache: dict[pathlib.Path, set[str]] = {}

def md_anchors(path: pathlib.Path) -> set[str]:
    key = path.resolve()
    if key not in anchor_cache:
        content = key.read_text(encoding="utf-8")
        lines = content.splitlines()
        anchors = {
            html.unescape(m[1])
            for line_no, _ in prose_lines(lines, include_tables=True)
            for m in re.finditer(r"<a\s+(?:name|id)=\"([^\"]+)\"", lines[line_no - 1])
        }
        seen: dict[str, int] = {}
        for line_no, _ in prose_lines(lines):
            heading = re.match(r"^#{1,6}[ \t]+(.+?)[ \t#]*$", lines[line_no - 1])
            if not heading:
                continue
            label = re.sub(r"\[([^\]]*)\]\([^)]*\)|<[^>]+>", r"\1", heading[1]).strip().lower()
            slug = re.sub(r"[^\w\- ]", "", label).replace(" ", "-")
            anchors.add(f"{slug}-{seen[slug]}" if slug in seen else slug)
            seen[slug] = seen.get(slug, 0) + 1
        anchor_cache[key] = anchors
    return anchor_cache[key]

SKILL_REF_PATTERNS = tuple(
    (
        prefix,
        re.compile(
            re.escape(prefix)
            + r"([^\s`\"'<>()（）,，。；;#]+)(#(?:[^\s`\"'<>()（）,，。；;\]、：]|<[^/\s>`\"'\n][^>`\"'\n]*>)*)?"
        ),
    )
    for prefix in SKILL_PREFIXES
)
MD_LINK_RE = re.compile(r"(?<!!)\[[^\]\n]+\]\(([^)\n]+)\)")

def is_template_fragment(fragment: str) -> bool:
    return "<" in fragment or ">" in fragment or "*" in fragment

def has_broken_md_anchor(path: pathlib.Path, fragment: str) -> bool:
    return bool(
        fragment
        and not is_template_fragment(fragment)
        and path.is_file()
        and path.suffix == ".md"
        and fragment not in md_anchors(path)
    )

def _mask_earlier_skill_ref(m: re.Match[str]) -> str:
    raw = m.group(0)
    body = raw.rstrip(".,;:)")
    trail_punct = raw[len(body):]
    trail_stars = len(body) - len(body.rstrip("*"))
    return "x" + ("*" * trail_stars) + trail_punct

def _strip_prose_tail(text: str, start: int, token: str) -> str:
    token = token.rstrip(".,;:)")
    para_sep = text.rfind("\n\n", 0, start)
    cleaned = re.sub(r"`[^`]*`|<!--.*?-->|\\.", "x", text[0 if para_sep < 0 else para_sep + 2 : start], flags=re.S)
    for _, pat in SKILL_REF_PATTERNS:
        cleaned = pat.sub(_mask_earlier_skill_ref, cleaned)
    is_punct = lambda c: unicodedata.category(c)[0] in ("P", "S")
    stack: list[int] = []
    scan = cleaned + "a"
    for rm in re.finditer(r"\*+", scan):
        n = rm.end() - rm.start()
        prev = scan[rm.start() - 1] if rm.start() > 0 else " "
        nxt = scan[rm.end()] if rm.end() < len(scan) else " "
        can_close = not prev.isspace() and (not is_punct(prev) or nxt.isspace() or is_punct(nxt))
        can_open = not nxt.isspace() and (not is_punct(nxt) or prev.isspace() or is_punct(prev))
        if can_close and stack:
            while stack and n > 0 and (n >= stack[-1] or stack[-1] == 3):
                top = stack.pop()
                if top > n:
                    stack.append(top - n)
                    n = 0
                else:
                    n -= top
        if can_open and 1 <= n <= 3:
            stack.append(n)
    while stack and token.endswith("*" * stack[-1]):
        token = token[: -stack.pop()]
    return token.rstrip(".,;:)")

def iter_skill_refs(text: str, link_target_starts: set[int]):
    for prefix, pat in SKILL_REF_PATTERNS:
        for m in pat.finditer(text):
            if m.start() in link_target_starts:
                continue
            close = text.find("`", m.start()) if m.start() > 0 and text[m.start() - 1] == "`" else -1
            if close != -1 and not re.search(r"\s", text[m.start() : close]):
                raw_path, _, raw_frag = text[m.start() + len(prefix) : close].partition("#")
            elif m.group(2) is None:
                raw_path, raw_frag = _strip_prose_tail(text, m.start(), m.group(1)), ""
            else:
                raw_path, raw_frag = m.group(1), _strip_prose_tail(text, m.start(), m.group(2)[1:])
            sub = re.sub(r":\d+(?:-\d+)?$", "", raw_path)
            if "<" in sub or "*" in sub:
                continue
            yield prefix, sub, raw_frag, urllib.parse.unquote(raw_frag)

def _parse_md_link(m: re.Match[str]) -> tuple[int, str, str, str, str] | None:
    raw_target = m.group(1).strip()
    if not raw_target:
        return None
    target = raw_target.split()[0]
    target_start = m.start(1) + len(m.group(1)) - len(m.group(1).lstrip())
    # Avoid stripping `<skill-dir>/...#<placeholder>` as an outer `<...>` Markdown link wrapper.
    if target.startswith("<") and target.endswith(">") and not any(target.startswith(p) for p in SKILL_PREFIXES):
        target = target[1:-1]
        target_start += 1
    target_no_frag, _, raw_frag = target.partition("#")
    target_clean = re.sub(r":\d+(?:-\d+)?$", "", target_no_frag)
    return target_start, raw_target, target, target_clean, urllib.parse.unquote(raw_frag)

def check_md_links_and_skill_refs(
    rel: str,
    file_path: pathlib.Path,
    text: str,
    repo_root: pathlib.Path = root,
    skill_root: pathlib.Path = console_root,
) -> int:
    refs_checked = 0
    link_target_starts: set[int] = set()

    # 1. Standard Markdown links [label](target)
    for m in MD_LINK_RE.finditer(text):
        parsed = _parse_md_link(m)
        if not parsed:
            continue
        target_start, raw_target, target, target_clean, fragment = parsed
        link_target_starts.add(target_start)
        if re.match(r"^[a-zA-Z][a-zA-Z0-9+.-]*://", target) or target.startswith("mailto:"):
            continue
        if not target_clean:
            refs_checked += 1
            if fragment not in md_anchors(file_path):
                errors.append(f"{rel}: broken markdown anchor {raw_target}")
            continue
        if "*" in target_clean:
            continue
        matched_prefix = next((p for p in SKILL_PREFIXES if target_clean.startswith(p)), None)
        if matched_prefix:
            sub = target_clean[len(matched_prefix):]
            if "<" in sub:
                continue
            refs_checked += 1
            cand = skill_root / sub
            if not (cand.exists() and is_within_root(cand, skill_root)):
                errors.append(f"{rel}: broken markdown link {raw_target}")
            elif has_broken_md_anchor(cand, fragment):
                errors.append(f"{rel}: broken markdown anchor {raw_target}")
            continue
        if "<" in target_clean or target_clean.startswith(("~/", "$HOME/")):
            continue
        resolved = (repo_root / target_clean[1:]) if target_clean.startswith("/") else (file_path.parent / target_clean)
        if target_clean in TARGET_REPO_EXAMPLES:
            continue
        refs_checked += 1
        if not (resolved.exists() and is_within_root(resolved, repo_root)):
            errors.append(f"{rel}: broken markdown link {raw_target}")
        elif fragment and resolved.suffix == ".md" and fragment not in md_anchors(resolved):
            errors.append(f"{rel}: broken markdown anchor {raw_target}")

    # 2. Skill-root prefixed paths (in backticks or inline, excluding Markdown link targets checked above)
    for prefix, sub, raw_frag, fragment in iter_skill_refs(text, link_target_starts):
        refs_checked += 1
        cand = skill_root / sub
        if not (cand.exists() and is_within_root(cand, skill_root)):
            errors.append(f"{rel}: broken reference {prefix}{sub}")
        elif has_broken_md_anchor(cand, fragment):
            errors.append(f"{rel}: broken reference anchor {prefix}{sub}#{raw_frag}")

    return refs_checked

checked_refs = 0
size_summary = []
for rel in md_files:
    file_path = root / rel
    text = file_path.read_text(encoding="utf-8")
    in_console = rel.startswith("babbage/")

    longest = 0
    for line_no, length in prose_lines(text.splitlines()):
        longest = max(longest, length)
        if length > PROSE_LINE_CAP:
            errors.append(f"{rel}:{line_no}: prose line length {length} exceeds cap {PROSE_LINE_CAP}")
    size_summary.append(f"{rel}: {len(text)} chars, prose max {longest}/{PROSE_LINE_CAP}")

    if rel.split("/", 1)[0] in SKILL_NAMES:
        for line_no, line in enumerate(text.splitlines(), 1):
            if INSTALL_PATH_RE.search(line):
                errors.append(f"{rel}:{line_no}: hardcoded skill install path (use a relative link or {SKILL_DIR_PLACEHOLDER})")
        # The default web capture matrix lives only in viewer.md; other skill docs link to it.
        for spec in DEFAULT_CAPTURE_SPECS:
            if (spec in text) != (rel == VIEWER_REL):
                errors.append(f"{rel}: {'missing' if rel == VIEWER_REL else 'duplicates'} default capture spec '{spec}' (define it only in {VIEWER_REL})")

    checked_refs += check_md_links_and_skill_refs(rel, file_path, text)

    # 3. Backticked repo-internal paths and relative doc/script references
    for m in re.finditer(r"`([^`\n]+)`", text):
        token = m.group(1).strip()
        if any(token.startswith(p) for p in SKILL_PREFIXES):
            continue
        if not token or any(ch.isspace() for ch in token):
            continue
        if (
            "<" in token
            or "*" in token
            or token in TARGET_REPO_EXAMPLES
            or token in EXTERNAL_DOC_NAMES
        ):
            continue
        if ROOT_REPO_PATH_RE.match(token):
            checked_refs += 1
            cand = root / token
            if not (cand.exists() and is_within_root(cand)):
                errors.append(f"{rel}: broken repo path `{token}`")
            continue
        if CONSOLE_REPO_PATH_RE.match(token):
            if not in_console:
                errors.append(
                    f"{rel}: bare console-internal path `{token}` outside babbage/ (prefix with babbage/ or <skill-dir>/)"
                )
                continue
            checked_refs += 1
            cand = console_root / token
            if not (cand.exists() and is_within_root(cand)):
                errors.append(f"{rel}: broken console doc path `{token}`")
            continue
        if BARE_REL_FILE_RE.match(token):
            # ADRs are historical records; a file one mentions by name may since have been removed.
            if rel.startswith("docs/adr/") and "/" not in token:
                continue
            checked_refs += 1
            if token.startswith("./") or token.startswith("../"):
                cand = file_path.parent / token
                exists = cand.exists() and is_within_root(cand)
            elif in_console and rel.startswith("babbage/docs/roles/") and "/" not in token:
                exists = (console_root / "docs/roles" / token).exists()
            elif "/" not in token:
                exists = (file_path.parent / token).exists() or (root / token).exists()
                if in_console and not exists:
                    exists = (console_root / token).exists() or (console_root / "docs/roles" / token).exists()
            else:
                p_rel = file_path.parent / token
                p_root = root / token
                exists = (p_rel.exists() and is_within_root(p_rel)) or (p_root.exists() and is_within_root(p_root))
                if in_console and not exists:
                    p_console = console_root / token
                    exists = p_console.exists() and is_within_root(p_console)
            if not exists:
                errors.append(f"{rel}: broken relative reference `{token}`")

# Expand <skill-dir> and relative links as an installed agent would: the five skills symlinked into a temporary
# skills directory, resolved lexically from each file, with a temporary target repository as the working directory.
SKILL_DIR_DEF_RE = re.compile(r"`<skill-dir>` is (?:this file's directory|the sibling directory `([^`]+)`)")

def expanded_refs(doc: pathlib.Path, main_dir: str) -> list[tuple[str, str]]:
    content = doc.read_text(encoding="utf-8")
    refs: list[tuple[str, str]] = []
    link_target_starts: set[int] = set()
    for m in MD_LINK_RE.finditer(content):
        parsed = _parse_md_link(m)
        if not parsed:
            continue
        target_start, _, target, target_clean, fragment = parsed
        link_target_starts.add(target_start)
        if re.match(r"^[a-zA-Z][a-zA-Z0-9+.-]*:", target):
            continue
        if not target_clean:
            refs.append((os.path.normpath(str(doc)), fragment))
            continue
        if "*" in target_clean:
            continue
        matched_prefix = next((p for p in SKILL_PREFIXES if target_clean.startswith(p)), None)
        if matched_prefix:
            sub = target_clean[len(matched_prefix):]
            if "<" not in sub:
                refs.append((os.path.normpath(os.path.join(main_dir, sub)), fragment))
            continue
        if "<" not in target_clean and not target_clean.startswith(("~/", "$HOME/")):
            refs.append((os.path.normpath(os.path.join(doc.parent, target_clean)), fragment))
    for _, sub, _, fragment in iter_skill_refs(content, link_target_starts):
        refs.append((os.path.normpath(os.path.join(main_dir, sub)), fragment))
    return refs

def check_expanded_refs(doc: pathlib.Path, main_dir: str, base_tmp: pathlib.Path, label: str) -> None:
    for ref, fragment in expanded_refs(doc, main_dir):
        rel_ref = os.path.relpath(ref, base_tmp)
        if not os.path.exists(ref):
            errors.append(f"{label} expands to missing {rel_ref}")
        elif has_broken_md_anchor(pathlib.Path(ref), fragment):
            errors.append(f"{label} expands to broken markdown anchor {rel_ref}#{fragment}")

with tempfile.TemporaryDirectory() as td:
    tmp = pathlib.Path(td).resolve()
    skills_dir, target_repo = tmp / "skills", tmp / "target"
    skills_dir.mkdir()
    target_repo.mkdir()
    for name in SKILL_NAMES:
        (skills_dir / name).symlink_to(root / name)
    main_dir = str(skills_dir / console_root.name)
    for name in SKILL_NAMES:
        intro = (skills_dir / name / "SKILL.md").read_text(encoding="utf-8").split("\n## ", 1)[0]
        def_m = SKILL_DIR_DEF_RE.search(intro)
        if not def_m or os.path.normpath(os.path.join(skills_dir, name, def_m[1] or ".")) != main_dir:
            errors.append(f"{name}/SKILL.md: must define <skill-dir> as the main skill directory before section 1")

    for name, role in (("babbage-cleanup", "sweeper-scan.md"), ("babbage-retro", "explorer.md")):
        skill_md = skills_dir / name / "SKILL.md"
        instruction = f"Role instruction: Read {SKILL_DIR_PLACEHOLDER}docs/roles/{role} first."
        if instruction not in skill_md.read_text(encoding="utf-8"):
            errors.append(f"{name}/SKILL.md: prompt must start with `{instruction}`")
            continue
        label = f"{name}/SKILL.md: {role} prompt"
        check_expanded_refs(skill_md, main_dir, tmp, label)
        check_expanded_refs(pathlib.Path(main_dir, "docs/roles", role), main_dir, tmp, label)

    # Self-check of <skill-dir>/ Markdown anchor validation and install-simulated expansion.
    fake_repo = tmp / "anchor-repo"
    fake_skill = fake_repo / console_root.name
    fake_target = fake_skill / "docs/target.md"
    fake_target.parent.mkdir(parents=True)
    fake_target.write_text(
        '# Target\n\n## Valid Section\n\n<a id="explicit-id"></a>\n<a id="release."></a>\n',
        encoding="utf-8",
    )
    fake_skills_dir = tmp / "anchor-skills"
    fake_skills_dir.mkdir()
    (fake_skills_dir / console_root.name).symlink_to(fake_skill)
    fake_main_dir = str(fake_skills_dir / console_root.name)

    def _run_anchor_check(rel_name: str, body: str) -> tuple[list[str], list[str]]:
        src = fake_repo / rel_name
        src.parent.mkdir(parents=True, exist_ok=True)
        src.write_text(body, encoding="utf-8")
        before = len(errors)
        check_md_links_and_skill_refs(rel_name, src, body, repo_root=fake_repo, skill_root=fake_skill)
        reg_errs = errors[before:]
        del errors[before:]
        before = len(errors)
        check_expanded_refs(src, fake_main_dir, tmp, rel_name)
        sim_errs = errors[before:]
        del errors[before:]
        return reg_errs, sim_errs

    for label, rel_name, body, bad_frag in (
        ("link bad", "link_bad.md", f"See [Bad]({SKILL_DIR_PLACEHOLDER}docs/target.md#missing-link-anchor).\n", "#missing-link-anchor"),
        ("inline bad", "inline_bad.md", f"See {SKILL_DIR_PLACEHOLDER}docs/target.md#missing-inline-anchor.\n", "#missing-inline-anchor"),
        ("backtick punct bad", "backtick_bad.md", f"`{SKILL_DIR_PLACEHOLDER}docs/target.md#valid-section.`\n", "#valid-section."),
        ("backtick colon bad", "backtick_colon_bad.md", f"`{SKILL_DIR_PLACEHOLDER}docs/target.md#valid-section：missing`\n", "#valid-section：missing"),
        ("emphasis bad", "bold_bad.md", f"**{SKILL_DIR_PLACEHOLDER}docs/target.md#missing-bold-anchor**\n", "#missing-bold-anchor"),
        ("paren emphasis bad", "paren_bold_bad.md", f"See (**{SKILL_DIR_PLACEHOLDER}docs/target.md#missing**).\n", "#missing"),
        ("multiword emphasis bad", "multiword_bold_bad.md", f"**See {SKILL_DIR_PLACEHOLDER}docs/target.md#missing**\n", "#missing"),
        ("cjk colon emphasis bad", "cjk_bold_bad.md", f"参见：**{SKILL_DIR_PLACEHOLDER}docs/target.md#missing**。\n", "#missing"),
    ):
        reg_errs, sim_errs = _run_anchor_check(rel_name, body)
        for kind, got in (("regular", reg_errs), ("install-sim", sim_errs)):
            if len(got) != 1 or any(tok not in got[0] for tok in (rel_name, "docs/target.md", bad_frag)):
                errors.append(f"skill-dir anchor self-check ({kind} {label}) unexpected: {got}")

    ok_body = (
        f"[Valid]({SKILL_DIR_PLACEHOLDER}docs/target.md#valid-section)\n"
        f"[{SKILL_DIR_PLACEHOLDER}docs/target.md#valid-section]({SKILL_DIR_PLACEHOLDER}docs/target.md#valid-section)\n"
        f"`{SKILL_DIR_PLACEHOLDER}docs/target.md#release.`\n"
        f"See {SKILL_DIR_PLACEHOLDER}docs/target.md#explicit-id.\n"
        f"见 {SKILL_DIR_PLACEHOLDER}docs/target.md#valid-section、其余。\n"
        f"[Tmpl]({SKILL_DIR_PLACEHOLDER}docs/target.md#<section>)\n"
        f"**{SKILL_DIR_PLACEHOLDER}docs/target.md#step-***\n"
        f"See {SKILL_DIR_PLACEHOLDER}docs/target.md#prefix-<name>, ({SKILL_DIR_PLACEHOLDER}docs/target.md#step-*) or {SKILL_DIR_PLACEHOLDER}docs/target.md#stage-*.\n"
        f"See {SKILL_DIR_PLACEHOLDER}docs/target.md#step-*-details or {SKILL_DIR_PLACEHOLDER}docs/target.md#stage-*.\n"
        f"Use \\*name for {SKILL_DIR_PLACEHOLDER}docs/target.md#step-*.\n"
    )
    ok_reg, ok_sim = _run_anchor_check("valid_refs.md", ok_body)
    expanded_ok = expanded_refs(fake_repo / "valid_refs.md", fake_main_dir)
    target_expanded = os.path.normpath(os.path.join(fake_main_dir, "docs/target.md"))
    expected_refs = {
        (target_expanded, "valid-section"),
        (target_expanded, "explicit-id"),
        (target_expanded, "release."),
    }
    if ok_reg or ok_sim or not expected_refs.issubset(expanded_ok):
        errors.append(f"skill-dir anchor self-check (valid) failed: reg={ok_reg} sim={ok_sim} refs={expanded_ok}")

    budget_cmd = re.search(
        r'(?m)^"<skill-dir>/scripts/check-pr-budget\.sh" .*$',
        pathlib.Path(main_dir, "docs/roles/coder.md").read_text(encoding="utf-8"),
    )
    if not budget_cmd:
        errors.append("babbage/docs/roles/coder.md: missing <skill-dir>/scripts/check-pr-budget.sh command")
    else:
        local_vars = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).split()
        target_env = {k: v for k, v in os.environ.items() if k not in local_vars}

        def _target_git(*args: str) -> str:
            ident = ("-c", "user.email=test@example.com", "-c", "user.name=Test")
            cmd = ["git", "-C", str(target_repo), *ident, *args]
            return subprocess.check_output(cmd, env=target_env, text=True).strip()

        _target_git("init", "-q")
        (target_repo / "app.ts").write_text("export const x = 1;\n", encoding="utf-8")
        _target_git("add", "-A")
        _target_git("commit", "-q", "-m", "base")
        target_env["base_sha"] = _target_git("rev-parse", "HEAD")
        (target_repo / "app.ts").write_text("export const x = 2;\n", encoding="utf-8")
        _target_git("commit", "-q", "-am", "head")
        target_env["SKILL_DIR"] = main_dir
        shell_cmd = budget_cmd[0].replace("<skill-dir>", "$SKILL_DIR")
        run = subprocess.run(["/bin/bash", "-c", shell_cmd], cwd=target_repo, env=target_env, capture_output=True, text=True)
        if run.returncode != 0 or "VERDICT=PASS " not in run.stdout:
            errors.append(f"expanded coder.md budget command failed in a target repository: {run.stdout} {run.stderr}")

    installed_brief = pathlib.Path(main_dir, "scripts/check-brief.py")
    inst_brief_text = (
        f"# Read-only | Verify installed script\n\nRole instruction: Read {main_dir}/docs/roles/explorer.md first.\n"
        f"Skill dir: {main_dir}\nTower Thread: [Tower · demo · Gen 1](https://example.test/t/1) (threadId: demo-1)\n"
        "Objective: Verify installed check-brief.py runs from a target repo.\n\n## Scope\n- Search Scope: README.md\n\n## Questions\n- Does installed check-brief.py pass?\n"
    )
    inst_run = subprocess.run([str(installed_brief)], input=inst_brief_text, cwd=target_repo, capture_output=True, text=True)
    if inst_run.returncode != 0 or "PASS (read-only," not in inst_run.stdout:
        errors.append(f"installed check-brief.py failed in a target repository: {inst_run.stdout} {inst_run.stderr}")

# 4. Dynamic local-routing & local-home path leak guard across working tree and staged git index
ROUTING_HEADER = ("Slot", "Instance ID", "Model ID", "Effort", "Extra Options", "Model Family")

def local_routing_path(env: dict[str, str]) -> pathlib.Path:
    config_home = env.get("XDG_CONFIG_HOME") or os.path.join(env["HOME"], ".config")
    return pathlib.Path(config_home, "babbage", "routing.md")

def routing_table_rows(content: str):
    for line_no, line in enumerate(content.splitlines(), 1):
        if line.lstrip().startswith("|"):
            yield line_no, tuple(cell.strip() for cell in table_cells(line))

def is_table_separator(cols: tuple[str, ...]) -> bool:
    return all(re.fullmatch(r":?-+:?", cell) for cell in cols)

def collect_json_tokens(obj):
    if isinstance(obj, dict):
        for k, v in obj.items():
            if isinstance(k, str):
                yield k
            yield from collect_json_tokens(v)
    elif isinstance(obj, list):
        for item in obj:
            yield from collect_json_tokens(item)
    elif isinstance(obj, str):
        yield obj

PUBLIC_ALLOWLIST_LOWER = {
    s.lower()
    for s in (
        "codex",
        "claudeAgent",
        "antigravity",
        "openrouter",
        "gpt-5",
        "gpt-5-codex",
        "gemini-2.5",
        "gemini-2.5-pro",
        "gemini-2.5-flash",
        "claude-4",
        "claude-opus-4",
        "claude-sonnet-4",
        "deepseek-v3",
        "deepseek-chat",
        "qwen3",
        "qwen3-coder",
        "—",
        "-",
        "{}",
        "low",
        "medium",
        "high",
        "xhigh",
        "max",
        "ultra",
        "ultrathink",
        "default",
        "priority",
        "standard",
        "serviceTier",
        "reasoningEffort",
        "effort",
        "thought_level",
        "thinking",
    )
}

LOCAL_HOME_PATH_RE = re.compile(r"/(?:Users|home)/[A-Za-z0-9][A-Za-z0-9._-]*")

def private_routing_tokens(content: str) -> dict[str, set[str]]:
    tokens: dict[str, set[str]] = {}
    for _, cols in routing_table_rows(content):
        if len(cols) != 6 or cols == ROUTING_HEADER or is_table_separator(cols):
            continue
        for idx, kind in ((1, "Instance ID"), (2, "Model ID"), (5, "Model Family")):
            tok = cols[idx].strip("`").strip()
            if len(tok) >= 3 and tok.lower() not in PUBLIC_ALLOWLIST_LOWER:
                tokens.setdefault(tok, set()).add(kind)
        raw_opts = cols[4].strip("`").strip().replace(r"\|", "|")
        if raw_opts and raw_opts != "{}":
            try:
                parsed_opts = json.loads(raw_opts)
            except json.JSONDecodeError:
                if len(raw_opts) >= 4 and raw_opts.lower() not in PUBLIC_ALLOWLIST_LOWER:
                    tokens.setdefault(raw_opts, set()).add("Extra Options")
            else:
                for opt_tok in collect_json_tokens(parsed_opts):
                    tok = opt_tok.strip()
                    if len(tok) >= 4 and tok.lower() not in PUBLIC_ALLOWLIST_LOWER:
                        tokens.setdefault(tok, set()).add("Extra Options")
    return tokens

def check_local_routing(repo: pathlib.Path, env: dict[str, str]) -> None:
    table = local_routing_path(env)
    table_text = table.read_text(encoding="utf-8") if table.is_file() else None
    if table_text is not None:
        check_full_routing_table(str(table), table_text)

    token_matchers = []
    for tok, kinds in private_routing_tokens(table_text or "").items():
        if any(ch in tok for ch in ("-", ".", "/")):
            token_matchers.append((tok.lower(), None, kinds))
        else:
            pat = re.compile(rf"(?<![A-Za-z0-9_]){re.escape(tok)}(?![A-Za-z0-9_])", re.I)
            token_matchers.append((None, pat, kinds))

    def scan_content(source: str, rel_tf: str, content: str) -> None:
        for line_no, line_text in enumerate(content.splitlines(), 1):
            if LOCAL_HOME_PATH_RE.search(line_text):
                errors.append(f"{rel_tf}:{line_no} ({source}): leaks local user home path")
            line_lower = line_text.lower()
            matched_kinds: set[str] = set()
            for tok_lower, pat, kinds in token_matchers:
                if tok_lower is not None:
                    if tok_lower in line_lower:
                        matched_kinds.update(kinds)
                elif pat.search(line_text):
                    matched_kinds.update(kinds)
            if matched_kinds:
                kind_str = "/".join(sorted(matched_kinds))
                errors.append(f"{rel_tf}:{line_no} ({source}): leaks local routing {kind_str} from {table}")

    def scanned_files(*ls_args: str) -> list[str]:
        listed = subprocess.run(
            ["git", "-C", str(repo), "ls-files", *ls_args, "*.md", "*.sh", "*.yaml", "*.yml"],
            env=env,
            capture_output=True,
            text=True,
            check=True,
        ).stdout
        return sorted(f for f in listed.splitlines() if f and not f.startswith("babbage/docs/vendor/"))

    for rel_tf in scanned_files("--cached", "--others", "--exclude-standard"):
        if (repo / rel_tf).is_file():
            scan_content("working-tree", rel_tf, (repo / rel_tf).read_text(encoding="utf-8"))
    for rel_tf in scanned_files("--cached"):
        show_proc = subprocess.run(["git", "-C", str(repo), "show", f":{rel_tf}"], env=env, capture_output=True, text=True)
        if show_proc.returncode == 0:
            scan_content("staged", rel_tf, show_proc.stdout)

EXPECTED_ROUTING_SLOTS = (
    "Code: Backend",
    "Code: Frontend",
    "Code: Visual",
    "Review Primary 1",
    "Review Primary 2",
    "Review Fallback",
    "Sweeper",
    "Sweeper Verifier",
    "Gate Runner",
    "Viewer: Baseline Screenshot",
    "Viewer: Visual Review",
    "Deep Exploration",
    "Sharded Exploration",
)

COMPAT_ROUTING_SLOTS = frozenset({"Hygiene"})
OPTIONAL_ROUTING_SLOTS = frozenset({"Runner"})
OPTIONAL_SLOT_PREFIX = "Code: "
POOL_SLOT_PREFIX = "Pool: "

GEN_BUCKET_PATTERNS = (
    (re.compile(r"(?:^|/)(gpt-\d+(?:\.\d+)?)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
    (re.compile(r"(?:^|/)(gemini-\d+(?:\.\d+)?)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
    (re.compile(r"(?:^|/)claude-(?:opus|sonnet|haiku|fable)-(\d+)", re.I), lambda m: f"claude-{m.group(1)}"),
    (re.compile(r"(?:^|/)(deepseek-v\d+(?:\.\d+)?)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
    (re.compile(r"(?:^|/)(glm-\d+(?:\.\d+)?)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
    (re.compile(r"(?:^|/)(grok-\d+(?:\.\d+)?)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
    (re.compile(r"(?:^|/)(swe-\d+)(?:[-.]|$)", re.I), lambda m: m.group(1).lower()),
)

def infer_generation_bucket(model_id: str) -> str | None:
    for pat, fn in GEN_BUCKET_PATTERNS:
        m = pat.search(model_id)
        if m:
            return fn(m)
    return None

def check_full_routing_table(rel_path: str, content: str) -> None:
    content = re.sub(r"(?ms)^```.*?^```[^\n]*", lambda match: "\n" * match[0].count("\n"), content)
    rows: dict[str, list[tuple[bool, str, str, str]]] = {}
    headers = []
    malformed = []
    for line_no, cols in routing_table_rows(content):
        if len(cols) != 6:
            malformed.append(line_no)
        elif cols == ROUTING_HEADER:
            headers.append(cols)
        elif not is_table_separator(cols):
            slot, instance, model_id, family = (cols[i].strip("`").strip() for i in (0, 1, 2, 5))
            pooled = slot.startswith(POOL_SLOT_PREFIX)
            rows.setdefault(slot.removeprefix(POOL_SLOT_PREFIX), []).append((pooled, instance, model_id, family))

    if malformed:
        errors.append(f"{rel_path}: expected six columns on routing table line(s) {malformed}")
        return
    if headers != [ROUTING_HEADER]:
        errors.append(f"{rel_path}: expected one routing table header: {' | '.join(ROUTING_HEADER)}")
        return
    missing = [slot for slot in EXPECTED_ROUTING_SLOTS if slot not in rows]
    dups = sorted(slot for slot, members in rows.items() if len(members) > 1 and not all(row[0] for row in members))
    extra = [
        slot
        for slot in rows
        if slot not in EXPECTED_ROUTING_SLOTS
        and slot not in COMPAT_ROUTING_SLOTS
        and slot not in OPTIONAL_ROUTING_SLOTS
        and not (slot.startswith(OPTIONAL_SLOT_PREFIX) and slot[len(OPTIONAL_SLOT_PREFIX):].strip())
    ]
    if missing or dups or extra:
        parts = []
        if missing:
            parts.append(f"missing={missing}")
        if dups:
            parts.append(f"duplicates={dups}")
        if extra:
            parts.append(f"unexpected={extra}")
        errors.append(f"{rel_path}: routing table mismatch ({', '.join(parts)})")
        return

    mode_matches = re.findall(r"(?m)^Review Mode: (standard-dual|degraded-single)[ \t]*$", content)
    if len(mode_matches) != 1:
        errors.append(
            f"{rel_path}: expected one standalone 'Review Mode: standard-dual' or 'Review Mode: degraded-single'"
        )
        return
    is_degraded = mode_matches[0] == "degraded-single"

    bucket_to_families: dict[str, set[str]] = {}
    tail_to_families: dict[str, set[str]] = {}
    slot_to_family: dict[str, str] = {}
    placeholders = {"", "—", "-"}
    for slot, members in rows.items():
        pooled, _, model_id, fam = members[0]
        if pooled:
            instances = {instance for _, instance, _, _ in members}
            models_and_families = {(model, family) for _, _, model, family in members}
            if slot in COMPAT_ROUTING_SLOTS or (is_degraded and slot == "Review Fallback"):
                errors.append(f"{rel_path}: inactive slot '{slot}' cannot be pooled")
            elif len(members) < 2 or len(instances) != len(members) or instances & placeholders:
                errors.append(f"{rel_path}: pool '{slot}' needs at least two distinct non-empty Instance IDs")
            elif len(models_and_families) != 1 or model_id in placeholders or fam in placeholders:
                errors.append(f"{rel_path}: pool '{slot}' must share one exact Model ID and Model Family")
        if not fam or fam in {"—", "-"}:
            if is_degraded and slot == "Review Fallback":
                continue
            errors.append(f"{rel_path}: slot '{slot}' must specify a non-empty Model Family")
            continue
        slot_to_family[slot] = fam
        tail = model_id.rsplit("/", 1)[-1].strip().lower()
        if tail and tail not in {"—", "-"}:
            tail_to_families.setdefault(tail, set()).add(fam)
        b = infer_generation_bucket(model_id)
        if b:
            bucket_to_families.setdefault(b, set()).add(fam)
    for groups, label in ((tail_to_families, "the same model"), (bucket_to_families, "same-generation models")):
        if any(len(families) > 1 for families in groups.values()):
            errors.append(f"{rel_path}: slots using {label} must share one Model Family")

    review_slots = ("Review Primary 1", "Review Primary 2", "Review Fallback")
    applicable_slots = review_slots[:2] if is_degraded else review_slots
    rev_pool = {slot_to_family[s] for s in applicable_slots if s in slot_to_family}
    if is_degraded and len(rev_pool) != 2:
        errors.append(f"{rel_path}: degraded-single requires primary reviewers from two Model Families")
    writer_slots = [s for s in rows if s.startswith(OPTIONAL_SLOT_PREFIX)]
    for ws in writer_slots:
        wfam = slot_to_family.get(ws, "")
        if not wfam:
            continue
        distinct_revs = {rf for rf in rev_pool if rf != wfam}
        need = 1 if is_degraded else 2
        if len(distinct_revs) < need:
            errors.append(
                f"{rel_path}: '{ws}' has {len(distinct_revs)} distinct eligible review families (need {need})"
            )
    if slot_to_family.get("Sweeper") == slot_to_family.get("Sweeper Verifier"):
        errors.append(f"{rel_path}: Sweeper Verifier must differ in Model Family from Sweeper")

# Self-check of the routing table validator, so a loosened validator fails loudly.
def _make_valid_table(
    extra: str = "", override: dict[str, tuple[str, str]] | None = None, mode: str = "standard-dual"
) -> str:
    ov = override or {}
    default_map = {
        "Code: Backend": ("gpt-5-codex", "gpt-5"),
        "Code: Frontend": ("gemini-2.5-pro", "gemini-2.5"),
        "Code: Visual": ("gemini-2.5-pro", "gemini-2.5"),
        "Review Primary 1": ("gpt-5-codex", "gpt-5"),
        "Review Primary 2": ("gemini-2.5-pro", "gemini-2.5"),
        "Review Fallback": ("claude-opus-4", "claude-4"),
        "Sweeper": ("qwen3-coder", "qwen3"),
        "Sweeper Verifier": ("claude-sonnet-4", "claude-4"),
    }
    lines = [f"Review Mode: {mode}\n\n", f"| {' | '.join(ROUTING_HEADER)} |\n", "|---|---|---|---|---|---|\n"]
    for s in EXPECTED_ROUTING_SLOTS:
        m_id, fam = ov.get(s, default_map.get(s, ("deepseek-chat", "deepseek-v3")))
        lines.append(f"| {s} | inst | {m_id} | high | {{}} | {fam} |\n")
    return "".join(lines) + extra

_custom_slot = "| Code: Rendering | inst | gpt-5-codex | high | {} | gpt-5 |\n"
_hygiene_slot = "| Hygiene | inst | deepseek-chat | high | {} | deepseek-v3 |\n"
_runner_slot = "| Runner | inst | gpt-5-codex | high | {} | gpt-5 |\n"

def _with_pool(table: str, slot: str) -> str:
    row = next(line for line in table.splitlines(keepends=True) if line.startswith(f"| {slot} |"))
    member = row.replace(f"| {slot} |", f"| Pool: {slot} |", 1)
    return table.replace(row, member + member.replace("| inst |", "| other-inst |", 1), 1)

_backend_pool = _with_pool(_make_valid_table(), "Code: Backend")
_fallback_pool = _with_pool(_make_valid_table(), "Review Fallback")
_pool_member = "| Pool: Code: Backend | other-inst | gpt-5-codex | high | {} | gpt-5 |\n"
for _table_txt, _should_pass in (
    (_make_valid_table(), True),
    (_backend_pool, True),
    (_with_pool(_make_valid_table(_runner_slot), "Runner"), True),
    (_backend_pool.replace(_pool_member, ""), False),
    (_backend_pool.replace(_pool_member, _pool_member.replace("Pool: ", "")), False),
    (_backend_pool.replace(_pool_member, _pool_member.replace("other-inst", "inst")), False),
    (_backend_pool.replace(_pool_member, _pool_member.replace("other-inst", "—")), False),
    (_backend_pool.replace(_pool_member, _pool_member.replace("gpt-5-codex", "gpt-5-pro")), False),
    (_backend_pool.replace(_pool_member, _pool_member.replace("gpt-5 |", "other-family |")), False),
    (_with_pool(_make_valid_table(_hygiene_slot), "Hygiene"), False),
    (_fallback_pool, True),
    (_fallback_pool.replace("Review Mode: standard-dual", "Review Mode: degraded-single"), False),
    (_with_pool(_make_valid_table(override={"Review Fallback": ("gemini-2.5-pro", "gemini-2.5")}), "Review Fallback"),
     False),
    (_make_valid_table(mode="degraded-single", override={"Review Fallback": ("—", "—")}), True),
    (_make_valid_table(_custom_slot), True),
    (_make_valid_table(_hygiene_slot), True),
    (_make_valid_table(_runner_slot), True),
    (_make_valid_table(_runner_slot * 2), False),
    (_make_valid_table("| Runner | inst | gpt-5-codex | high | {} | — |\n"), False),
    (_make_valid_table("| Runner | inst | gpt-5-codex | high | {} | other-fam |\n"), False),
    (_make_valid_table(_hygiene_slot * 2), False),
    (_make_valid_table("| Hygiene | inst | deepseek-chat | high | {} | — |\n"), False),
    (_make_valid_table("| Hygiene | inst | deepseek-chat | high | {} | other-fam |\n"), False),
    ("".join(ln for ln in _make_valid_table(_hygiene_slot).splitlines(True) if not ln.startswith("| Gate Runner |")), False),
    (_make_valid_table(_custom_slot * 2), False),
    (_make_valid_table("| Code: | inst | gpt-5-codex | high | {} | gpt-5 |\n"), False),
    (_make_valid_table("| Unknown Slot | inst | gpt-5-codex | high | {} | gpt-5 |\n"), False),
    # Splitting same-generation Gemini 2.5 models into distinct Model Family labels must fail
    (_make_valid_table(override={"Viewer: Visual Review": ("gemini-2.5-flash", "gemini-2.5-flash")}), False),
    (_make_valid_table(
        extra="\nUse `Review Mode: degraded-single` for degraded mode.\n",
        override={"Review Fallback": ("gpt-5-codex", "gpt-5")},
    ), False),
    # Empty/placeholder Model Family on writer slot (with or without space before trailing ||) must fail
    (_make_valid_table(override={"Code: Backend": ("gpt-5-codex", "—")}), False),
    (_make_valid_table("|Code: Rendering|inst|qwen3-coder|high|{}||\n"), False),
    # Same model_id given different Model Family across two rows must fail
    (_make_valid_table(override={
        "Code: Backend": ("qwen3-coder", "qwen-a"), "Sweeper": ("qwen3-coder", "qwen-b"),
    }), False),
    # Same family for sweeper and sweeper-verifier must fail
    (_make_valid_table(override={"Sweeper Verifier": ("qwen3-coder", "qwen3")}), False),
):
    _before = len(errors)
    check_full_routing_table("<self-check>", _table_txt)
    _passed = len(errors) == _before
    del errors[_before:]
    if _passed != _should_pass:
        errors.append(f"routing table self-check failed (expected {_should_pass}) for:\n{_table_txt}")

example_routing_text = (console_root / "docs/routing.example.md").read_text(encoding="utf-8")
check_full_routing_table("babbage/docs/routing.example.md", example_routing_text)
if any(cols[0].strip("`").strip() == "Hygiene" for _, cols in routing_table_rows(example_routing_text) if len(cols) == 6):
    errors.append("babbage/docs/routing.example.md: bundled 13-slot template must not include retired 'Hygiene' row")

# Self-check of the local routing checks in a temporary repository, with the table under XDG_CONFIG_HOME or HOME.
with tempfile.TemporaryDirectory() as td:
    tmp = pathlib.Path(td).resolve()
    repo_td, notes = tmp / "repo", tmp / "repo/notes.md"
    git_vars = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).split()
    home_env = {k: v for k, v in os.environ.items() if k not in git_vars and k != "XDG_CONFIG_HOME"}
    home_env["HOME"] = str(tmp / "home")
    xdg_env = {**home_env, "XDG_CONFIG_HOME": str(tmp / "xdg")}
    tables = (tmp / "xdg/babbage/routing.md", tmp / "home/.config/babbage/routing.md")
    valid_table = _make_valid_table().replace("| inst |", "| acme-relay |")
    for table in tables:
        table.parent.mkdir(parents=True)
        table.write_text(valid_table, encoding="utf-8")

    def _git(*args: str) -> None:
        ident = ("-c", "user.email=test@example.com", "-c", "user.name=Test")
        subprocess.run(["git", "-C", str(repo_td), *ident, *args], env=home_env, capture_output=True, check=True)

    def _expect(label: str, env: dict[str, str], expected: list[str]) -> None:
        before = len(errors)
        check_local_routing(repo_td, env)
        got = errors[before:]
        del errors[before:]
        if got != expected:
            errors.append(f"local routing self-check '{label}' expected {expected}, got {got}")

    repo_td.mkdir()
    _git("init", "-q")
    notes.write_text("Clean.\n", encoding="utf-8")
    _git("add", "notes.md")
    _git("commit", "-q", "-m", "base")
    for env, table in zip((xdg_env, home_env), tables):
        leak = lambda source: f"notes.md:1 ({source}): leaks local routing Instance ID from {table}"
        notes.write_text("Route via acme-relay.\n", encoding="utf-8")
        _git("add", "notes.md")
        _expect(f"tracked leak via {table}", env, [leak("working-tree"), leak("staged")])
        notes.write_text("Clean.\n", encoding="utf-8")
        _expect(f"staged-only leak via {table}", env, [leak("staged")])
        _git("add", "notes.md")
    tables[0].write_text(
        valid_table + "| Hygiene | `hyg-private` | `hyg-gw/pool-h/model-h-1` | `high` | `{}` | `model-h` |\n",
        encoding="utf-8",
    )
    notes.write_text("Clean.\n", encoding="utf-8")
    _git("add", "notes.md")
    _expect("historical Hygiene row clean", xdg_env, [])
    notes.write_text("Old hyg-private.\n", encoding="utf-8")
    _expect("historical Hygiene leak", xdg_env, [f"notes.md:1 (working-tree): leaks local routing Instance ID from {tables[0]}"])
    notes.write_text("Clean.\n", encoding="utf-8")
    tables[0].write_text(
        "".join(line for line in valid_table.splitlines(True) if not line.startswith("| Gate Runner |")),
        encoding="utf-8",
    )
    _expect("broken table", xdg_env, [f"{tables[0]}: routing table mismatch (missing=['Gate Runner'])"])
    # A legacy Chinese header is a plain structural error with no migration hint.
    legacy_header = " | ".join(("岗位", "实例 ID", "模型 ID", "档位", "附加参数", "基座族"))
    tables[0].write_text(valid_table.replace(" | ".join(ROUTING_HEADER), legacy_header), encoding="utf-8")
    _expect("legacy header", xdg_env, [f"{tables[0]}: expected one routing table header: {' | '.join(ROUTING_HEADER)}"])
    for table in tables:
        table.unlink()
    # Joined at runtime so this script does not trip its own home path scan.
    notes.write_text(f"Route via acme-relay from {os.path.join('/home', 'alice')}.\n", encoding="utf-8")
    for env in (xdg_env, home_env):
        _expect("no table", env, ["notes.md:1 (working-tree): leaks local user home path"])

check_local_routing(root, dict(os.environ))
guide_text = (console_root / "docs/routing-guide.md").read_text(encoding="utf-8")
for slot in EXPECTED_ROUTING_SLOTS:
    if slot not in guide_text:
        errors.append(f"babbage/docs/routing-guide.md: missing slot '{slot}'")
for slot in sorted(OPTIONAL_ROUTING_SLOTS):
    if not re.search(rf"(?m)^\|[ \t]*`{re.escape(slot)}`(?:\s*\(optional\))?[ \t]*\|", guide_text):
        errors.append(f"babbage/docs/routing-guide.md: missing optional slot row for '{slot}'")

for req_doc in (
    "docs/routing.md",
    "docs/pr-ops.md",
    "docs/handover.md",
    "docs/ticket-template.md",
    "docs/thread-titles.md",
    "docs/outbound.md",
    "docs/pr-budget.md",
):
    if not (console_root / req_doc).is_file():
        errors.append(f"missing babbage/{req_doc}")

# Section 1 of babbage/SKILL.md is the single source for built-in Track labels; other runtime docs link to it.
TRACKS_LINK = "../babbage/SKILL.md#1-tracks"
BUILTIN_TRACK_LABEL_RE = re.compile(r"(?i)(?<![A-Za-z0-9_-])track:(?:backend|frontend|visual)(?![A-Za-z0-9_-])")
console_skill_text = (console_root / "SKILL.md").read_text(encoding="utf-8")
tracks_m = re.search(r"(?ms)^## 1\. Tracks\n.*?(?=^## |\Z)", console_skill_text)
if not tracks_m or len({m[0].lower() for m in BUILTIN_TRACK_LABEL_RE.finditer(tracks_m[0])}) < 3:
    errors.append("babbage/SKILL.md: section `## 1. Tracks` must map all three built-in Track labels")
TRACK_LABEL_DOCS = {f"{name}/SKILL.md" for name in SKILL_NAMES} | {"babbage-setup/root-doc-check.md"}
for rel in md_files:
    if rel not in TRACK_LABEL_DOCS and not rel.startswith("babbage/docs/"):
        continue
    text = (root / rel).read_text(encoding="utf-8")
    for m in BUILTIN_TRACK_LABEL_RE.finditer(text):
        if rel != "babbage/SKILL.md" or not tracks_m or not tracks_m.start() <= m.start() < tracks_m.end():
            line_no = text.count("\n", 0, m.start()) + 1
            errors.append(f"{rel}:{line_no}: built-in Track label `{m[0]}` belongs only in babbage/SKILL.md section 1")
for rel in ("babbage-tickets/SKILL.md", "babbage-setup/root-doc-check.md"):
    if TRACKS_LINK not in (root / rel).read_text(encoding="utf-8"):
        errors.append(f"{rel}: missing link to the Track label mapping ({TRACKS_LINK})")

# Built-in Tracks must declare both English and Chinese prefixes in babbage/SKILL.md and babbage/docs/routing.md.
BUILTIN_TRACKS = (("Backend", "【后端】"), ("Frontend", "【前端】"), ("Visual", "【视觉】"))
TRACKS_SEC_RE = r"(?ms)^## 1\. Tracks\n.*?(?=^## |\Z)"
LOOKUP_SEC_RE = r"(?ms)^### Code Slot Lookup\n.*?(?=^#{1,3} |\Z)"

def check_builtin_track_prefixes(skill_text: str, routing_text: str) -> list[str]:
    errs: list[str] = []
    tracks_sec = re.search(TRACKS_SEC_RE, skill_text)
    if not tracks_sec:
        errs.append("babbage/SKILL.md: missing section `## 1. Tracks`")
    else:
        items = [" ".join(block.split()) for block in re.split(r"\n(?=- )", tracks_sec[0])]
        for name, zh in BUILTIN_TRACKS:
            label, slot = f"track:{name.lower()}", f"Code: {name}"
            for prefix in (f"[{name}]", zh):
                if not any(f"`{prefix}`" in item and f"`{label}`" in item and f"`{slot}`" in item for item in items):
                    errs.append(f"babbage/SKILL.md: `## 1. Tracks` missing built-in mapping `{prefix}` -> `{label}` / `{slot}`")
    lookup_sec = re.search(LOOKUP_SEC_RE, routing_text)
    if not lookup_sec:
        errs.append("babbage/docs/routing.md: missing section `### Code Slot Lookup`")
    else:
        slot_rows = [cols for _, cols in routing_table_rows(lookup_sec[0]) if len(cols) == 2 and not is_table_separator(cols)]
        for name, zh in BUILTIN_TRACKS:
            slot = f"Code: {name}"
            for prefix in (f"[{name}]", zh):
                if not any(f"`{prefix}`" in cols[0] and cols[1] == f"`{slot}`" for cols in slot_rows):
                    errs.append(f"babbage/docs/routing.md: Code Slot Lookup missing `{prefix}` -> `{slot}`")
    return errs

def _strip_from_section(doc: str, sec_re: str, token: str) -> str:
    return re.sub(sec_re, lambda m: m[0].replace(token, ""), doc, count=1)

routing_text = (console_root / "docs/routing.md").read_text(encoding="utf-8")
errors.extend(check_builtin_track_prefixes(console_skill_text, routing_text))
for name, zh in BUILTIN_TRACKS:
    for prefix in (f"[{name}]", zh):
        if not check_builtin_track_prefixes(_strip_from_section(console_skill_text, TRACKS_SEC_RE, f"`{prefix}`"), routing_text):
            errors.append(f"built-in prefix self-check missed removal of `{prefix}` from babbage/SKILL.md")
        if not check_builtin_track_prefixes(console_skill_text, _strip_from_section(routing_text, LOOKUP_SEC_RE, f"`{prefix}`")):
            errors.append(f"built-in prefix self-check missed removal of `{prefix}` from babbage/docs/routing.md")

# Tower Handover is the single source for handover rules; SKILL.md may only link to it.
for section in re.split(r"(?m)^(?=## )", (console_root / "SKILL.md").read_text(encoding="utf-8")):
    in_handover = re.match(r"(?i)## .*hand\s*over", section)
    for sentence in re.split(r"(?<=[.!?])\s+", " ".join(section.split())):
        if (in_handover or re.search(r"(?i)hand\s*over", sentence)) and re.search(
            r"(?i)supersed|overrid|replac|precedence|instead of", sentence
        ):
            errors.append(f"babbage/SKILL.md: overrides Tower Handover instead of linking to it: {sentence[:100]}")

# babbage/docs/thread-titles.md is the single source for thread titles. Each launch action must require
# the `title` parameter and link there; prose such as "Ticket title" does not count.
THREAD_TITLE_SITES = (
    ("babbage/SKILL.md", "for Tower's direct subagents"),
    ("babbage/docs/dispatch-reference.md", "Pass `modelSelection`"),
    ("babbage/docs/roles/coder.md", "Use local `delegate_task` calls"),
    ("babbage/docs/roles/common-discipline.md", "Subagents started with `delegate_task`"),
    ("babbage/docs/handover.md", "Use local `t3_thread_launch`"),
    ("babbage/docs/pr-takeover.md", "use local `delegate_task`"),
    ("babbage/docs/pr-ops-branches-recovery.md", "Reuse the existing `Deep Exploration` slot"),
    ("babbage/docs/pr-ops-branches-recovery.md", "Run the final closeout gate"),
    ("babbage/docs/pr-closeout-exceptions.md", "Use local `delegate_task` with the `Deep Exploration`"),
    ("babbage-cleanup/SKILL.md", "Dispatch locally with `delegate_task`"),
    ("babbage-cleanup/SKILL.md", "Use `Sweeper Verifier` to recheck"),
    ("babbage-cleanup/SKILL.md", "Train with `t3_thread_launch`"),
    ("babbage-retro/SKILL.md", "Dispatch locally with `delegate_task`"),
)
for rel, marker in THREAD_TITLE_SITES:
    blocks = re.split(r"\n[ \t]*\n|\n(?=[ \t]*(?:[-*]|\d+\.)[ \t])", (root / rel).read_text(encoding="utf-8"))
    sites = [site for site in (" ".join(block.split()) for block in blocks) if marker in site]
    if not sites:
        errors.append(f"{rel}: launch action `{marker}` not found")
    for site in sites:
        if "`title`" not in site or "thread-titles.md)" not in site:
            errors.append(f"{rel}: launch action `{marker}` must require a `title` linked to thread-titles.md")

# Thin reference single-source and deduplication guards across runtime docs.
SINGLE_SOURCE_HEADINGS = (
    ("babbage/docs/thread-titles.md", re.compile(r"(?m)^#{1,6}[ \t]+Thread Titles\b")),
    ("babbage/docs/outbound.md", re.compile(r"(?m)^#{1,6}[ \t]+Model Names\b")),
    ("babbage/docs/outbound.md", re.compile(r"(?m)^#{1,6}[ \t]+Outbound Check\b")),
    ("babbage/docs/outbound.md", re.compile(r"(?m)^#{1,6}[ \t]+Source and History Outbound Scan\b")),
    ("babbage/docs/pr-budget.md", re.compile(r"(?m)^#{1,6}[ \t]+PR Budget\b")),
    ("babbage/docs/roles/sweeper-scan.md", re.compile(r"(?m)^#{1,6}[ \t]+Retention Cascade\b")),
    ("babbage/docs/dispatch-reference.md", re.compile(r"(?m)^#{1,6}[ \t]+HTML Card Rendering\b")),
    ("babbage/docs/dispatch-reference.md", re.compile(r"(?m)^#{1,6}[ \t]+Dispatch Concurrency\b")),
    ("babbage/docs/dispatch-reference.md", re.compile(r"(?m)^#{1,6}[ \t]+Controlled Co-dispatch\b")),
    ("babbage/docs/pr-closeout-exceptions.md", re.compile(r"(?m)^#{1,6}[ \t]+De-bundle\b")),
    ("babbage/docs/retro-reference.md", re.compile(r"(?m)^#{1,6}[ \t]+Trace Shard\b")),
    ("babbage/docs/retro-reference.md", re.compile(r"(?m)^#{1,6}[ \t]+Analysis Guardrails\b")),
    ("babbage/docs/roles/common-discipline.md", re.compile(r"(?m)^#{1,6}[ \t]+Optional Structured Output\b")),
)
OUTBOUND_HIT_BOILERPLATE_RE = re.compile(r"(?i)on a hit,\s*(?:write nothing|post nothing|do not commit)|writing nothing on a hit")
RETENTION_CASCADE_DUP_RE = re.compile(r"(?i)include its references\s+again|referenced by retained content|whenever a unit is retained")
runtime_md_files = [rel for rel in md_files if rel.split("/", 1)[0] in SKILL_NAMES]
for owner, pat in SINGLE_SOURCE_HEADINGS:
    owner_text = (root / owner).read_text(encoding="utf-8") if (root / owner).is_file() else ""
    if not pat.search(owner_text):
        errors.append(f"{owner}: missing single-source heading matching {pat.pattern}")
    for rel in runtime_md_files:
        if rel == owner:
            continue
        if pat.search((root / rel).read_text(encoding="utf-8")):
            errors.append(f"{rel}: duplicates single-source section owned by {owner}")
for rel in runtime_md_files:
    text = (root / rel).read_text(encoding="utf-8")
    if rel != "babbage/docs/outbound.md" and OUTBOUND_HIT_BOILERPLATE_RE.search(text):
        errors.append(f"{rel}: duplicates outbound hit boilerplate (link to babbage/docs/outbound.md instead)")
    if rel != "babbage/docs/roles/sweeper-scan.md" and RETENTION_CASCADE_DUP_RE.search(text):
        errors.append(f"{rel}: duplicates retention cascade rules (link to sweeper-scan.md#retention-cascade instead)")

for rel in ("babbage-tickets/SKILL.md", "babbage-retro/SKILL.md"):
    flat = " ".join((root / rel).read_text(encoding="utf-8").split())
    if "../babbage/docs/outbound.md)" not in flat or not re.search(r"outbound\.md\)[^.]*\btitle\b[^.]*\bbody\b", flat, re.I):
        errors.append(f"{rel}: must check each Ticket title and body under ../babbage/docs/outbound.md")

template_path = console_root / "docs/ticket-template.md"
if template_path.is_file():
    template_text = template_path.read_text(encoding="utf-8")
    variant_specs = (
        (
            "Code Train",
            (
                "Role instruction: Read <skill-dir>/docs/roles/coder.md first.", "Ticket:", "Base and Authorization:",
                "- Worktree Base:", "- PR Base:", "- Direct Test Evidence:", "## Scope", "- Allowed Files:",
                "- Required Reads:", "## Gates", "- Iteration Check:", "- Final Gate:", "## Isolated Resources",
                "## Subagent Models", "- Review Mode:", "- Review A:", "- Review B:", "- Gate Runner:",
            ),
            ("Objective:", "Scan Base SHA:", "Code Ref:", "- Search Scope:", "## Questions", "## Execution", "- Hygiene:"),
            ("- Exclusions:", "- Investigation Scope:", "- Capture Evidence:", "- Visual Baseline:", "- PR-only brake:", "- Test-infra Ticket:"),
        ),
        (
            "Read-only Train",
            ("# Read-only |", "Role instruction: Read <skill-dir>/docs/roles/explorer.md first.", "Objective:", "## Scope", "- Search Scope:", "## Questions"),
            ("Ticket:", "Scan Base SHA:", "Code Ref:", "Base and Authorization:", "- Visual Baseline:", "## Gates", "## Isolated Resources", "## Subagent Models", "## Execution"),
            (),
        ),
        (
            "Sweeper",
            (
                "# Sweep |", "Role instruction: Read <skill-dir>/docs/roles/sweeper-execute.md first.",
                "Scan Base SHA:", "Base and Authorization:", "- Worktree Base:", "- PR Base:",
                "- Direct Test Evidence:", "## Scope", "- Allowed Files:", "- Exclusions:", "## Gates",
                "- Final Gate:", "## Isolated Resources",
            ),
            ("Ticket:", "Objective:", "Code Ref:", "- Iteration Check:", "- Required Reads:", "- Visual Baseline:", "## Subagent Models", "## Execution"),
            (),
        ),
        (
            "Runner Train",
            (
                "# Run |", "Role instruction: Read <skill-dir>/docs/roles/runner.md first.",
                "Code Ref:", "## Execution", "- Run Authorization:", "- Artifact Storage:",
                "- Resource Lock:", "- Run Budget:", "- Abort Conditions:", "- Run Commands:", "- Pass Criteria:",
            ),
            ("Ticket:", "Objective:", "Scan Base SHA:", "Base and Authorization:", "- PR Base:", "## Scope", "## Gates", "## Isolated Resources", "## Subagent Models"),
            (),
        ),
    )
    variant_sections: dict[str, list[str]] = {}
    cur_variant: str | None = None
    in_fence = False
    for line in template_text.splitlines():
        if re.match(r"^[ \t]*`{3,}", line):
            in_fence = not in_fence
        elif not in_fence and line.startswith("## "):
            cur_variant = line[3:].strip()
            if cur_variant in variant_sections:
                errors.append(f"babbage/docs/ticket-template.md: duplicate variant section '## {cur_variant}'")
            variant_sections.setdefault(cur_variant, [])
            continue
        if cur_variant is not None:
            variant_sections[cur_variant].append(line)
    for variant, req_fields, forbid_fields, doc_fields in variant_specs:
        if variant not in variant_sections:
            errors.append(f"babbage/docs/ticket-template.md: missing variant section '## {variant}'")
            continue
        sec_body = "\n".join(variant_sections[variant])
        fences = re.findall(r"(?m)^```\n(.*?)\n```$", sec_body, re.S)
        if len(fences) != 1:
            errors.append(f"babbage/docs/ticket-template.md: '## {variant}' must have exactly one fenced template block")
            continue
        block = fences[0]
        for req in req_fields:
            if req not in block:
                errors.append(f"babbage/docs/ticket-template.md: '{variant}' template missing '{req}'")
        for forbid in forbid_fields:
            if forbid in block:
                errors.append(f"babbage/docs/ticket-template.md: '{variant}' template must not include '{forbid}'")
        for doc_req in doc_fields:
            if doc_req not in sec_body:
                errors.append(f"babbage/docs/ticket-template.md: '## {variant}' missing documented field '{doc_req}'")

for rel, req_tokens in (
    ("babbage/SKILL.md", ("<skill-dir>/scripts/check-brief.py", "pre-dispatch-brief-check", "stop on failure", "verbatim")),
    ("babbage-cleanup/SKILL.md", ("<skill-dir>/scripts/check-brief.py", "pre-dispatch-brief-check", "stop on failure", "verbatim")),
    ("babbage/docs/dispatch-reference.md", ("## Pre-Dispatch Brief Check", "<skill-dir>/scripts/check-brief.py", "do not dispatch", "exact passing text verbatim")),
):
    flat = " ".join((root / rel).read_text(encoding="utf-8").split())
    for tok in req_tokens:
        if tok not in flat:
            errors.append(f"{rel}: pre-dispatch brief check contract missing `{tok}`")

# Visual convergence contract: single-source owners (viewer.md, pr-ops-branches-recovery.md, ticket-template.md)
# plus cross-doc pointers without locking copied prose.
VISUAL_CONVERGENCE_CHECKS = (
    (
        "babbage/docs/ticket-template.md",
        r"(?ms)^## Code Train\n.*?(?=^## Read-only Train\b|\Z)",
        (
            "- Visual Baseline:",
            "shots:",
            "remaining:",
            "(pr-ops-branches-recovery.md#partial-visual-tickets)",
            "(roles/viewer.md)",
        ),
    ),
    (
        "babbage/docs/roles/coder.md",
        r"(?ms)^### 1\. Implement, Verify and Commit\n.*?(?=^### |\Z)",
        ("`Visual Baseline`", '`isolation: "worktree"`', "(viewer.md)"),
    ),
    (
        "babbage/docs/roles/viewer.md",
        r"(?ms).*",
        (
            "`Visual Baseline`",
            "exact target `baseline SHA`",
            "skip `Viewer: Baseline Screenshot`",
            '`isolation: "worktree"`',
            "shared worktree",
            "Before (<baseline SHA>):",
        ),
    ),
    (
        "babbage/docs/dispatch-reference.md",
        r"(?ms)^## Visual Track Guidance\n.*?(?=^## |\Z)",
        (
            "`Visual Baseline:`",
            "(ticket-template.md#code-train)",
            "(pr-ops-branches-recovery.md#partial-visual-tickets)",
            "(roles/viewer.md)",
        ),
    ),
    (
        "babbage/docs/pr-ops-branches-recovery.md",
        r"(?ms)^### Partial Visual Tickets\n.*?(?=^## |\Z)",
        (
            "montage-only",
            "repository diff",
            "`Visual Baseline:`",
            "(roles/viewer.md)",
            "(ticket-template.md#code-train)",
        ),
    ),
    (
        "babbage/docs/tickets-reference.md",
        r"(?ms)^### Partial Visual Tickets\n.*?(?=^### |\Z)",
        (
            "`Visual Baseline:`",
            "(pr-ops-branches-recovery.md#partial-visual-tickets)",
        ),
    ),
)

def check_visual_convergence_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_tokens in VISUAL_CONVERGENCE_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected visual convergence section")
            continue
        flat = " ".join(sec_m[0].split())
        for tok in req_tokens:
            if tok not in flat:
                errs.append(f"{rel}: visual convergence contract missing `{tok}`")
    return errs

vc_docs = {
    rel: (root / rel).read_text(encoding="utf-8")
    for rel, _, _ in VISUAL_CONVERGENCE_CHECKS
    if (root / rel).is_file()
}
errors.extend(check_visual_convergence_contract(vc_docs))
for rel, sec_re, req_tokens in VISUAL_CONVERGENCE_CHECKS:
    if rel not in vc_docs:
        continue
    for tok in req_tokens:
        tok_re = r"\s+".join(re.escape(p) for p in tok.split())
        mutated_sec = re.sub(sec_re, lambda m, p=tok_re: re.sub(p, "", m[0]), vc_docs[rel], count=1)
        got_errs = check_visual_convergence_contract({**vc_docs, rel: mutated_sec})
        if not any(f"missing `{tok}`" in e for e in got_errs):
            errors.append(f"visual convergence self-check missed removal of `{tok}` from {rel}")

# Case-sensitive legacy identifier guard across tracked repository files.
# Parts are joined so this script stays clean under the same scan.
LEGACY_NAME_PATTERN = (
    "tower" + "-"
    + "|" + "TOWER" + "_"
    + "|" + r"\." + "tower" + "/"
    + "|" + "Tower" + " (Skill|Console|Setup|Tickets|Cleanup|Retro)"
)

def check_legacy_names(repo: pathlib.Path, env: dict[str, str]) -> None:
    proc = subprocess.run(
        ["git", "-C", str(repo), "-c", "core.quotepath=false", "grep", "-nIE", "-e", LEGACY_NAME_PATTERN],
        env=env,
        capture_output=True,
        text=True,
    )
    if proc.returncode not in (0, 1):
        errors.append(f"legacy identifier scan failed (rc={proc.returncode}): {proc.stderr.strip()}")
        return
    for hit in proc.stdout.splitlines():
        rel_p, _, rest = hit.partition(":")
        line_no, _, _ = rest.partition(":")
        errors.append(f"{rel_p}:{line_no}: legacy identifier matched")

with tempfile.TemporaryDirectory() as td:
    tmp = pathlib.Path(td).resolve()
    repo_td, sample_doc, utf8_doc = tmp / "repo", tmp / "repo/sample.md", tmp / "repo/说明.md"
    git_vars = subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).split()
    clean_env = {k: v for k, v in os.environ.items() if k not in git_vars}
    repo_td.mkdir()
    ident = ("-c", "user.email=test@example.com", "-c", "user.name=Test")
    subprocess.run(["git", "-C", str(repo_td), *ident, "init", "-q"], env=clean_env, capture_output=True, check=True)
    preserved_role_text = (
        "Tower, Tower-approved, Tower-dispatched, [Tower Handover], "
        "[Tower Closeout Approval], Tower Thread, Tower · repo · Gen 2.\n"
    )
    sample_doc.write_text(preserved_role_text, encoding="utf-8")
    utf8_doc.write_text("clean\n", encoding="utf-8")
    (repo_td / "draft.txt").write_text("tower" + "-retro\n", encoding="utf-8")
    subprocess.run(
        ["git", "-C", str(repo_td), *ident, "add", "sample.md", "说明.md"],
        env=clean_env,
        capture_output=True,
        check=True,
    )
    subprocess.run(["git", "-C", str(repo_td), *ident, "commit", "-q", "-m", "base"], env=clean_env, capture_output=True, check=True)

    before = len(errors)
    check_legacy_names(repo_td, clean_env)
    got_preserved = errors[before:]
    del errors[before:]
    if got_preserved:
        errors.append(f"legacy identifier self-check flagged preserved role literals or untracked draft: {got_preserved}")

    forbidden_samples = (
        "tower" + "-console",
        "TOWER" + "_EXTRA_SKILL_DIRS",
        "." + "tower/",
        *(f"{'Tower'} {suffix}" for suffix in ("Skill", "Console", "Setup", "Tickets", "Cleanup", "Retro")),
    )
    for bad in forbidden_samples:
        sample_doc.write_text(f"bad: {bad}\n", encoding="utf-8")
        before = len(errors)
        check_legacy_names(repo_td, clean_env)
        got_bad = errors[before:]
        del errors[before:]
        if not got_bad:
            errors.append(f"legacy identifier self-check missed forbidden sample `{bad}`")
    sample_doc.write_text(preserved_role_text, encoding="utf-8")
    utf8_doc.write_text("tower" + "-setup\n", encoding="utf-8")
    before = len(errors)
    check_legacy_names(repo_td, clean_env)
    got_utf8 = errors[before:]
    del errors[before:]
    if not got_utf8:
        errors.append("legacy identifier self-check missed non-ASCII tracked filename")

check_legacy_names(root, dict(os.environ))

# Train terminology guard and backward-compatibility assertions (custom Visual Car, =car/=car-1, handover fields).
CAR_TERM_RE = re.compile(r"(?i)(?<![A-Za-z])cars?(?![A-Za-z])")
EFFORT_CAR_RE = re.compile(r"`=car(?:-1)?(?:\s*\([^)]+\))?`")
VISUAL_CAR_COMPAT_RE = re.compile(r"`Visual Car`")
HANDOVER_COMPAT_RE = re.compile(r"`(?:Transferred Cars|Car|Car Type|Code Car|Visual Car|Read-only Car)`")
CUSTOM_TRACK_SEC_RE = r"(?ms)^## Custom Track Declarations\n.*?(?=^## |\Z)"
CUSTOM_FALLBACK_RE = r"(?ms)^If the effective table has no explicit custom slot,.*?(?:\n\n|\Z)"
EFFORT_SEC_RE = r"(?ms)^## 3\. Table Header and Dynamic Effort\n.*?(?=^## |\Z)"
EFFORT_GUIDE_SEC_RE = r"(?ms)^### Effort Notation\n.*?(?=^## |\Z)"
INCOMING_SEC_RE = r"(?ms)^## 4\. Incoming Tower\n.*?(?=^## |\Z)"

def check_train_terminology(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, text in sorted(docs.items()):
        cleaned = text
        if rel in {"babbage/docs/routing.md", "babbage/docs/routing-guide.md", "babbage/docs/routing.example.md"}:
            cleaned = EFFORT_CAR_RE.sub("", cleaned)
        if rel in {"babbage/docs/dispatch-reference.md", "babbage/docs/routing.md", "babbage-setup/root-doc-check.md"}:
            cleaned = VISUAL_CAR_COMPAT_RE.sub("", cleaned)
        if rel == "babbage/docs/handover.md":
            cleaned = re.sub(INCOMING_SEC_RE, lambda m: HANDOVER_COMPAT_RE.sub("", m[0]), cleaned, count=1)
        for line_no, line in enumerate(cleaned.splitlines(), 1):
            for m in CAR_TERM_RE.finditer(line):
                errs.append(f"{rel}:{line_no}: legacy English term `{m[0]}` (use Train)")
    glossary = docs.get("GLOSSARY.md", "")
    for req in ("**车** (`Train`)", "**代码车** (`Code Train`)", "**只读车** (`Read-only Train`)", "**执行车** (`Runner Train`)"):
        if req not in glossary:
            errs.append(f"GLOSSARY.md: missing Train terminology `{req}`")
    if "**视觉车**" in glossary:
        errs.append("GLOSSARY.md: standalone `**视觉车**` must be collapsed into `**代码车** (`Code Train`)`")
    return errs

def check_train_compat(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    dispatch_sec = re.search(CUSTOM_TRACK_SEC_RE, docs.get("babbage/docs/dispatch-reference.md", ""))
    if not dispatch_sec or "`Visual Workflow: yes | no`" not in dispatch_sec[0] or "`Visual Car`" not in dispatch_sec[0]:
        errs.append("babbage/docs/dispatch-reference.md: Custom Track Declarations must define `Visual Workflow: yes | no` and `Visual Car` compatibility")
    lookup_sec = re.search(LOOKUP_SEC_RE, docs.get("babbage/docs/routing.md", ""))
    fallback_m = re.search(CUSTOM_FALLBACK_RE, lookup_sec[0]) if lookup_sec else None
    if not fallback_m or "`Visual Car`" not in fallback_m[0] or "`Code: Visual`" not in fallback_m[0]:
        errs.append("babbage/docs/routing.md: custom-slot fallback rule must retain `Visual Car` -> `Code: Visual`")
    effort_sec = re.search(EFFORT_SEC_RE, docs.get("babbage/docs/routing.md", ""))
    if not effort_sec or "`=car`" not in effort_sec[0] or "`=car-1`" not in effort_sec[0]:
        errs.append("babbage/docs/routing.md: section 3 must retain frozen `=car` and `=car-1` syntax")
    guide_sec = re.search(EFFORT_GUIDE_SEC_RE, docs.get("babbage/docs/routing-guide.md", ""))
    if not guide_sec or "`=car`" not in guide_sec[0] or "`=car-1`" not in guide_sec[0]:
        errs.append("babbage/docs/routing-guide.md: Effort Notation must retain frozen `=car` and `=car-1` syntax")
    if "`=car`" not in docs.get("babbage/docs/routing.example.md", ""):
        errs.append("babbage/docs/routing.example.md: must retain frozen `=car` syntax")
    handover = docs.get("babbage/docs/handover.md", "")
    outgoing_sec = re.search(r"(?ms)^## 2\. Outgoing Tower\n.*?(?=^## |\Z)", handover)
    outgoing_txt = outgoing_sec[0] if outgoing_sec else ""
    for req in ("`Train`", "`Train Type`", "`Visual Workflow`"):
        if req not in outgoing_txt:
            errs.append(f"babbage/docs/handover.md: section 2 missing snapshot Train field {req}")
    for forbidden in ("Car Type", "Visual Car"):
        if forbidden in outgoing_txt:
            errs.append(f"babbage/docs/handover.md: section 2 must emit Train fields, not `{forbidden}`")
    incoming_sec = re.search(INCOMING_SEC_RE, handover)
    for req in ("`Transferred Cars`", "`Car`", "`Car Type`", "`Code Car`", "`Visual Car`", "`Read-only Car`"):
        if not incoming_sec or req not in incoming_sec[0]:
            errs.append(f"babbage/docs/handover.md: section 4 missing transitional compatibility for {req}")
    return errs

train_docs: dict[str, str] = {
    rel: (root / rel).read_text(encoding="utf-8")
    for rel in [*runtime_md_files, "GLOSSARY.md", "README.md", "README.en.md", *(f"{s}/agents/openai.yaml" for s in SKILL_NAMES)]
    if (root / rel).is_file()
}
errors.extend(check_train_terminology(train_docs))
errors.extend(check_train_compat(train_docs))

# Self-checks for Train terminology and compatibility guards.
for label, mutated in (
    ("stray Code Car", {**train_docs, "babbage/SKILL.md": train_docs["babbage/SKILL.md"] + "\nDispatch Code Car.\n"}),
    ("stray Visual Car in role", {**train_docs, "babbage/docs/roles/coder.md": train_docs["babbage/docs/roles/coder.md"] + "\nVisual Car.\n"}),
    ("stray Cars in openai.yaml", {**train_docs, "babbage/agents/openai.yaml": 'short_description: "dispatch Cars"\n'}),
    ("standalone 视觉车 in glossary", {**train_docs, "GLOSSARY.md": train_docs["GLOSSARY.md"] + "\n**视觉车** (`Visual Train`):\n"}),
):
    if not check_train_terminology(mutated):
        errors.append(f"train terminology self-check missed: {label}")
for label, rel, sec_re, tok in (
    ("custom Visual Workflow flag", "babbage/docs/dispatch-reference.md", CUSTOM_TRACK_SEC_RE, "`Visual Workflow: yes | no`"),
    ("custom Visual Car", "babbage/docs/dispatch-reference.md", CUSTOM_TRACK_SEC_RE, "`Visual Car`"),
    ("routing Visual Car fallback", "babbage/docs/routing.md", CUSTOM_FALLBACK_RE, "`Visual Car`"),
    ("routing Code: Visual fallback", "babbage/docs/routing.md", CUSTOM_FALLBACK_RE, "`Code: Visual`"),
    ("routing =car-1", "babbage/docs/routing.md", EFFORT_SEC_RE, "`=car-1`"),
    ("guide =car", "babbage/docs/routing-guide.md", EFFORT_GUIDE_SEC_RE, "`=car`"),
    ("example =car", "babbage/docs/routing.example.md", r"(?s).*", "`=car`"),
    ("handover compat Car Type", "babbage/docs/handover.md", INCOMING_SEC_RE, "`Car Type`"),
    ("handover outgoing Train Type", "babbage/docs/handover.md", r"(?ms)^## 2\. Outgoing Tower\n.*?(?=^## |\Z)", "`Train Type`"),
):
    mutated = {**train_docs, rel: _strip_from_section(train_docs[rel], sec_re, tok)}
    if not check_train_compat(mutated):
        errors.append(f"train compatibility self-check missed removal of {label}")

# Unified runtime root-doc entry points: optional AGENTS.md + CONTRIBUTING.md, no parallel CLAUDE.md reads.
ROOT_DOC_SEC_CHECKS = (
    (
        "babbage/SKILL.md",
        r"(?ms)\*\*Cold start\.\*\*.*?(?=^## |\Z)",
        (
            r"Open references when their branch applies", r"\(docs/handover\.md#4-incoming-tower\)",
            r"new batch[^.]*\(docs/dispatch-reference\.md#local-skill-baseline\)",
            r"`AGENTS\.md`", r"`CONTRIBUTING\.md`", r"\(docs/dispatch-reference\.md#preflight-edge-cases\)",
        ),
        (r"(?i)\ball three\b",),
    ),
    (
        "babbage/docs/dispatch-reference.md",
        r"(?ms)^## Preflight Edge Cases\n.*?(?=^## |\Z)",
        (
            r"`AGENTS\.md`",
            r"`CONTRIBUTING\.md`",
            r"`120000`",
            r"(?i)relative symlink",
            r"(?i)\bstop\b[^.]*structural errors",
            r"(?i)skip rereading `AGENTS\.md`[^.]*resolved target[^.]*blob SHA",
            r"`docs/agents/issue-tracker\.md`.*?\bstop\b",
        ),
        (),
    ),
    (
        "babbage/docs/routing.md",
        r"(?ms)^## 1\. Lookup Priority and Cold Start\n.*?(?=^## |\Z)",
        (r"`AGENTS\.md`", r"`CONTRIBUTING\.md`", r"`docs/agents/babbage-routing\.md`", r"origin <default-branch>", r"\(dispatch-reference\.md#preflight-edge-cases\)"),
        (),
    ),
    (
        "babbage/docs/roles/coder.md",
        r"(?ms)^## Boundaries\n.*?(?=^## |\Z)",
        (r"`AGENTS\.md`", r"`CONTRIBUTING\.md`", r"\(\.\./dispatch-reference\.md#preflight-edge-cases\)", r"`<skill-dir>`", r"adjacent code in the same module"),
        (),
    ),
    (
        "babbage/docs/roles/viewer.md",
        r"(?ms)^## Procedure\n.*?(?=^## |\Z)",
        (r"`AGENTS\.md`", r"`CONTRIBUTING\.md`"),
        (),
    ),
    (
        "babbage/docs/pr-ops-branches-recovery.md",
        r"(?ms)^## Failures and Exceptions\n.*?(?=^## |\Z)",
        (r"`AGENTS\.md`", r"`CONTRIBUTING\.md`"),
        (),
    ),
    (
        "babbage-cleanup/SKILL.md",
        r"(?ms)^## 1\. Set Scope and Protections\n.*?(?=^## |\Z)",
        (r"`AGENTS\.md`", r"`CONTRIBUTING\.md`", r"\(\.\./babbage/docs/dispatch-reference\.md#preflight-edge-cases\)"),
        (),
    ),
    (
        "babbage-tickets/SKILL.md",
        r"(?ms)^## 1\. Establish scope\n.*?(?=^## |\Z)",
        (r"`AGENTS\.md`", r"`CONTRIBUTING\.md`", r"\(\.\./babbage/docs/dispatch-reference\.md#preflight-edge-cases\)", r"(?i)dispatch base"),
        (),
    ),
    (
        "babbage-setup/root-doc-check.md",
        r"(?ms)^## 1\. Cross-driver entry points\n.*?(?=^## |\Z)",
        (r"`CLAUDE\.md`.*?without `AGENTS\.md`.*?hard conflict",),
        (r"non-`claudeAgent`",),
    ),
    (
        "babbage-setup/root-doc-check.md",
        r"(?ms)^## 4\. Gates and extension pointers\n.*?(?=^## |\Z)",
        (
            r"`AGENTS\.md`", r"`CONTRIBUTING\.md`", r"`CLAUDE\.md`",
            r"broken or conflicting pointers, and invalid formats as hard conflicts",
            r"hard conflict for a Custom Track whose slug is missing, invalid, or a case-insensitive duplicate",
        ),
        (r"(?i)all three files",),
    ),
    (
        "babbage-setup/SKILL.md",
        r"(?ms)^## 1\. Inspect the current setup\n.*?(?=^## |\Z)",
        (
            r"13 built-in slots, unique non-empty `Code: <name>` rows, optional `Runner`",
            r"unknown headers/slots/modes as structural errors",
            r"Healthy table with no requested changes \(target repo fast path\)",
            r"Skip guide reads, local preview and the preview's optional prompts",
            r"initial setup, structural errors, stale selections or requested changes, prepare the local preview",
        ),
        (),
    ),
    (
        "babbage-setup/SKILL.md",
        r"(?ms)^## 2\. Prepare, validate and confirm the local table\n.*?(?=^## |\Z)",
        (
            r"In the local preview, proactively offer project-specific `Code: <TrackName>` slots",
            r"an optional `Runner` slot",
            r"\(\.\./babbage/docs/dispatch-reference\.md#custom-track-declarations\)",
            r"required declaration file and its link from the target repo's root docs",
            r"Either option can be skipped to continue with \[routing defaults\]",
        ),
        (),
    ),
    (
        "babbage-setup/root-doc-check.md",
        r"(?ms)^## 5\. Report and resolve\n.*?(?=^## |\Z)",
        (
            r"initial repository onboarding audit with no Custom Track declared and no Track declaration conflict",
            r"non-blocking note in the report",
            r"\(\.\./babbage/docs/dispatch-reference\.md#custom-track-declarations\)",
            r"\(\.\./babbage/docs/routing\.md#code-slot-lookup\) for the optional `Runner` slot",
            r"can skip both and continue with defaults",
            r"explicit repository approval before applying them, independently of any local preview",
        ),
        (),
    ),
)

def check_root_doc_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, text in sorted(docs.items()):
        if rel != "babbage-setup/root-doc-check.md" and re.search(r"\bCLAUDE\.md\b", text):
            errs.append(f"{rel}: runtime doc must not reference CLAUDE.md (use optional AGENTS.md and CONTRIBUTING.md)")
    if re.search(r"(?i)\bthis skill\b", docs.get("babbage/docs/roles/coder.md", "")):
        errs.append("babbage/docs/roles/coder.md: ambiguous `this skill` (use `<skill-dir>` docs)")
    for rel, sec_re, req_pats, forbid_pats in ROOT_DOC_SEC_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected root-doc section")
            continue
        flat = " ".join(sec_m[0].split())
        for pat in req_pats:
            if not re.search(pat, flat):
                errs.append(f"{rel}: root-doc contract missing /{pat}/")
        for pat in forbid_pats:
            if re.search(pat, flat):
                errs.append(f"{rel}: root-doc contract must not match /{pat}/")
    return errs

root_doc_files = {rel: (root / rel).read_text(encoding="utf-8") for rel in runtime_md_files}
errors.extend(check_root_doc_contract(root_doc_files))
for label, mutated, expected_err in (
    ("CLAUDE.md in babbage/SKILL.md", {**root_doc_files, "babbage/SKILL.md": root_doc_files["babbage/SKILL.md"] + "\nRead `CLAUDE.md`.\n"}, "must not reference CLAUDE.md"),
    ("CLAUDE.md in coder.md", {**root_doc_files, "babbage/docs/roles/coder.md": root_doc_files["babbage/docs/roles/coder.md"] + "\nRead `CLAUDE.md`.\n"}, "must not reference CLAUDE.md"),
    ("this skill in coder.md", {**root_doc_files, "babbage/docs/roles/coder.md": root_doc_files["babbage/docs/roles/coder.md"] + "\nRead this skill.\n"}, "ambiguous `this skill`"),
    ("missing stop on broken symlink", {**root_doc_files, "babbage/docs/dispatch-reference.md": "## Preflight Edge Cases\nRead `AGENTS.md` and `CONTRIBUTING.md` (`120000` relative symlink). Report structural errors. Skip rereading `AGENTS.md` when resolved target blob SHA matches. Follow `docs/agents/issue-tracker.md` and stop.\n"}, "structural errors"),
    ("missing resolved-target context-skip", {**root_doc_files, "babbage/docs/dispatch-reference.md": "## Preflight Edge Cases\nRead `AGENTS.md` and `CONTRIBUTING.md` (`120000` relative symlink). Stop and report structural errors. Follow `docs/agents/issue-tracker.md` and stop.\n"}, "resolved target"),
    ("missing origin override in routing.md", {**root_doc_files, "babbage/docs/routing.md": "## 1. Lookup Priority and Cold Start\nRead `AGENTS.md` or `CONTRIBUTING.md` for `docs/agents/babbage-routing.md` per (dispatch-reference.md#preflight-edge-cases) from HEAD.\n"}, "origin <default-branch>"),
    ("missing dispatch base in babbage-tickets", {**root_doc_files, "babbage-tickets/SKILL.md": "## 1. Establish scope\nRead `AGENTS.md` and `CONTRIBUTING.md` per (../babbage/docs/dispatch-reference.md#preflight-edge-cases) locally.\n"}, "dispatch base"),
    ("non-claudeAgent gate in root-doc-check.md", {**root_doc_files, "babbage-setup/root-doc-check.md": "## 1. Cross-driver entry points\nIf `CLAUDE.md` exists without `AGENTS.md` and routing has non-`claudeAgent`, report a hard conflict.\n## 4. Gates and extension pointers\nCheck `AGENTS.md`, `CONTRIBUTING.md` and `CLAUDE.md`.\n"}, "must not match /non-`claudeAgent`/"),
    ("all three files in root-doc-check.md", {**root_doc_files, "babbage-setup/root-doc-check.md": "## 1. Cross-driver entry points\n`CLAUDE.md` without `AGENTS.md` is a hard conflict.\n## 4. Gates and extension pointers\nCheck `AGENTS.md`, `CONTRIBUTING.md` and `CLAUDE.md`; fail if missing in all three files.\n"}, "must not match /(?i)all three files/"),
):
    if not any(expected_err in e for e in check_root_doc_contract(mutated)):
        errors.append(f"root-doc contract self-check missed: {label}")

for rel, removed in (
    ("babbage-setup/SKILL.md", "proactively offer project-specific `Code: <TrackName>` slots"),
    ("babbage-setup/SKILL.md", "Either option can be"),
    ("babbage-setup/SKILL.md", "#custom-track-declarations"),
    ("babbage-setup/SKILL.md", "the preview's optional prompts"),
    ("babbage-setup/SKILL.md", "unknown headers/slots/modes"),
    ("babbage-setup/root-doc-check.md", "non-blocking note in the report"),
    ("babbage-setup/root-doc-check.md", "independently of any local preview"),
):
    mutated = {**root_doc_files, rel: root_doc_files[rel].replace(removed, "", 1)}
    if not any(err.startswith(f"{rel}: root-doc contract missing") for err in check_root_doc_contract(mutated)):
        errors.append(f"setup contract self-check missed removal from {rel}: {removed}")

# Strip pure T3 Code harness duplicates while preserving Babbage-specific overrides.
HARNESS_DUP_RE = re.compile(
    r"(?i)gh --watch|delegation tool's async instructions|"
    r"follow its `next` instructions|(?:omit|and no) `threadId`|link it immediately|"
    r"call `link_issue` for every published|call `link_pull_request` first|return the `link` verbatim"
)
HARNESS_OVERRIDE_CHECKS = (
    (
        "babbage/docs/roles/common-discipline.md",
        r"(?ms)^- (?:(?!\n- |\n## ).)*`manage_task`(?:(?!\n- |\n## ).)*",
        (r"`antigravity`", r"`task-\*`", r"`manage_task`", r"(?i)(?:never|not)[^.]*`delegate_task`"),
    ),
    (
        "babbage/docs/roles/common-discipline.md",
        r"(?ms)^## Top-Level Trains\n.*?(?=^## |\Z)",
        (r'`t3_thread_send` \(`mode: "queue"`\)', r'`t3_thread_organize` \(`action: "settle"`\)'),
    ),
    (
        "babbage/docs/roles/coder.md",
        r"(?ms)^## Boundaries\n.*?(?=^## |\Z)",
        (r"Never call `watch_pull_request`",),
    ),
    (
        "babbage/docs/roles/coder.md",
        r"(?ms)^### 4\. Collect Evidence, Push and Open a PR\n.*?(?=^### |\Z)",
        (r"commit statuses once for `head SHA`", r"\bsettle\b"),
    ),
    (
        "babbage/docs/pr-ops.md",
        r"(?ms)^## 3\. Remote CI and Recovery\n.*?(?=^## |\Z)",
        (r"`watch_pull_request`", r"`unwatch_pull_request`", r"`delete_scheduled_task`"),
    ),
    (
        "babbage/docs/routing.md",
        r"(?ms)^## 2\. Local Execution and Availability\n.*?(?=^## |\Z)",
        (
            r"Omit `environmentId`",
            r"(?i)generation[^.]*`orchestrator_capabilities`[^.]*cache",
            r"(?i)recheck only when[^.]*new role or model[^.]*dispatch error",
        ),
    ),
    (
        "babbage/SKILL.md",
        r"(?ms)^## 4\. Train Closeout and Release\n.*?(?=^## |\Z)",
        (r"Tower owns CI waits and wait cleanup",),
    ),
)

def check_harness_boundary_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, text in sorted(docs.items()):
        m = HARNESS_DUP_RE.search(" ".join(text.split()))
        if m:
            errs.append(f"{rel}: duplicates T3 Code harness rule `{m[0]}`")
    for rel, sec_re, req_pats in HARNESS_OVERRIDE_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected harness-override section")
            continue
        flat = " ".join(sec_m[0].split())
        for pat in req_pats:
            if not re.search(pat, flat):
                errs.append(f"{rel}: harness-override contract missing /{pat}/")
    return errs

errors.extend(check_harness_boundary_contract(root_doc_files))
if check_harness_boundary_contract({
    **root_doc_files,
    "babbage/docs/roles/common-discipline.md": (
        "## All Trains and Subagents\n"
        "- On `antigravity`, follow a background `task-*` shell command with `manage_task` (`status`).\n"
        "  This applies only to `antigravity` `task-*` shell commands, never to `delegate_task` subagents.\n"
        "## Top-Level Trains\n"
        "- Send with `t3_thread_send` (`mode: \"queue\"`) and `t3_thread_organize` (`action: \"settle\"`).\n"
    ),
}):
    errors.append("harness-boundary contract self-check rejected two-sentence manage_task bullet")
for label, mutated, expected_err in (
    ("dup gh --watch", {**root_doc_files, "babbage/docs/pr-ops.md": root_doc_files["babbage/docs/pr-ops.md"] + "\nNo gh --watch.\n"}, "duplicates T3 Code harness rule"),
    ("dup omit threadId across lines", {**root_doc_files, "babbage/SKILL.md": root_doc_files["babbage/SKILL.md"] + "\nCall tool (omit\n`threadId`).\n"}, "duplicates T3 Code harness rule"),
    ("unscoped manage_task", {**root_doc_files, "babbage/docs/roles/common-discipline.md": "## All Trains and Subagents\n- Follow `task-*` with `manage_task`.\n- Pass a `title` to `delegate_task`.\n## Top-Level Trains\n- Send with `t3_thread_send` (`mode: \"queue\"`) and `t3_thread_organize` (`action: \"settle\"`).\n"}, "harness-override contract missing"),
    ("missing coder watch ban", {**root_doc_files, "babbage/docs/roles/coder.md": "## Boundaries\n6. Tower owns remote CI.\n### 4. Collect Evidence, Push and Open a PR\nRead commit statuses once for `head SHA` and settle.\n"}, "watch_pull_request"),
    ("missing generation capabilities cache", {**root_doc_files, "babbage/docs/routing.md": "## 2. Local Execution and Availability\nOmit `environmentId`. Call `orchestrator_capabilities` once per wave.\n"}, "orchestrator_capabilities"),
):
    if not any(expected_err in e for e in check_harness_boundary_contract(mutated)):
        errors.append(f"harness-boundary contract self-check missed: {label}")

# Tower cold-start & inventory overhead guards: HTML path rendering, deferred capabilities + truncated-output
# filtering, minimal thread-identity pagination, and on-demand routing-guide reads.
COLD_START_SEC_CHECKS = (
    (
        "babbage/docs/dispatch-reference.md",
        r"(?ms)^## HTML Card Rendering\n.*?(?=^## |\Z)",
        (
            r"(?i)temporary `\.html` file[^.]*outside[^.]*worktree",
            r"`path`[^.]*`html_preview`[^.]*`html_render`",
            r"(?i)instead of[^.]*inlin(?:e|ing)[^.]*`html`",
            r"(?i)local edits?[^.]*`\.html` file[^.]*`html_preview`[^.]*`html_render`",
        ),
        (),
    ),
    (
        "babbage/SKILL.md",
        r"(?ms)^## 5\. Reporting\n.*?(?=^## |\Z)",
        (
            r"`html_preview`[^.]*`html_render`[^.]*`path`",
            r"\(docs/dispatch-reference\.md#html-card-rendering\)",
        ),
        (r"(?i)outside[^.]*worktree|temporary `\.html`|mktemp",),
    ),
    (
        "babbage-cleanup/SKILL.md",
        r"(?ms)^## 3\. Verify, Present, and Recompute the Selected Subset\n.*?(?=^## |\Z)",
        (
            r"`html_preview`[^.]*`html_render`[^.]*`path`",
            r"\(\.\./babbage/docs/dispatch-reference\.md#html-card-rendering\)",
        ),
        (r"(?i)outside[^.]*worktree|temporary `\.html`|mktemp",),
    ),
    (
        "babbage/docs/dispatch-reference.md",
        r"(?ms)^## Thread Identity Self-Check\n.*?(?=^## |\Z)",
        (
            r"`t3_thread_list`\s*\(`limit: 1`\)",
            r"`t3_thread_read`\s*\(`threadId: currentThreadId`,\s*`limit: 1`\)",
        ),
        (),
    ),
    (
        "babbage/docs/routing.md",
        r"(?ms)^## 2\. Local Execution and Availability\n.*?(?=^## |\Z)",
        (
            r"(?i)only[^.]*first actual Train[^.]*direct subagent[^.]*`orchestrator_capabilities`[^.]*cache[^.]*generation",
            r"(?i)skip[^.]*read-only inventory[^)]*`盘点`[^)]*`list candidates`",
            r"(?i)local-table and repo-override freshness",
            r"(?i)truncated[^.]*filter[^.]*routed instances[^.]*models[^.]*instead of reading[^.]*raw JSON",
        ),
        (r"(?i)first actual Train dispatch in each wave",),
    ),
    (
        "babbage/docs/routing.md",
        r"(?ms)^## 3\. Table Header and Dynamic Effort\n.*?(?=^## |\Z)",
        (
            r"(?i)effort ladder[^.]*routine dispatch",
            r"(?i)read \[Effort Notation\]\(routing-guide\.md#effort-notation\) only on",
        ),
        (),
    ),
    (
        "babbage/docs/routing.md",
        r"(?ms)^## 4\. Model Family Diversity and Review Fallback\n.*?(?=^## |\Z)",
        (
            r"(?i)routine dispatch[^.]*`Model Family` column[^.]*directly",
            r"(?i)skip `routing-guide\.md` unless[^.]*override[^.]*\(routing-guide\.md#1-model-family-diversity-and-review-mode\)",
        ),
        (),
    ),
    (
        "babbage/docs/roles/coder.md",
        r"(?ms)^# Coder Role\n.*?(?=^## |\Z)",
        (
            r"\[Outbound Check\]\(\.\./outbound\.md\)[^;]*before[^;]*commit[^;]*push",
            r"\[PR Operations\]\(\.\./pr-ops\.md\)[^.]*Step 4",
        ),
        (),
    ),
    (
        "babbage/docs/roles/coder.md",
        r"(?ms)^## Boundaries\n.*?(?=^## |\Z)",
        (
            r"Brief `Required Reads`",
            r"(?i)`<skill-dir>` docs only (?:upon|when) entering the step linking them",
            r"(?i)(?:>200|over 200) lines or (?:>16|16) KB[^.]*search[^.]*line numbers[^.]*bounded (?:slices|line ranges)[^.]*never dump or concatenate whole files",
        ),
        (r"allowed files,\s*`<skill-dir>` docs,",),
    ),
)

def check_cold_start_overhead_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats, forbid_pats in COLD_START_SEC_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected cold-start overhead section")
            continue
        flat = " ".join(sec_m[0].split())
        for pat in req_pats:
            if not re.search(pat, flat):
                errs.append(f"{rel}: cold-start overhead contract missing /{pat}/")
        for pat in forbid_pats:
            if re.search(pat, flat):
                errs.append(f"{rel}: cold-start overhead contract must not match /{pat}/")
    return errs

errors.extend(check_cold_start_overhead_contract(root_doc_files))
cold_start_ok_fixture = {
    "babbage/docs/dispatch-reference.md": (
        "## Thread Identity Self-Check\n"
        "- Call `t3_thread_list` (`limit: 1`).\n"
        "- Fall back to `t3_thread_read` (`threadId: currentThreadId`, `limit: 1`).\n"
        "## HTML Card Rendering\n"
        "- Write to a temporary `.html` file outside the worktree and pass `path` to `html_preview` and `html_render` instead of inlining `html`.\n"
        "- Apply local edit to that `.html` file before rerunning `html_preview` and `html_render`.\n"
    ),
    "babbage/SKILL.md": (
        "## 5. Reporting\n"
        "Use `html_preview` then `html_render` via `path` per [HTML](docs/dispatch-reference.md#html-card-rendering).\n"
    ),
    "babbage-cleanup/SKILL.md": (
        "## 3. Verify, Present, and Recompute the Selected Subset\n"
        "Use `html_preview` then `html_render` via `path` per [HTML](../babbage/docs/dispatch-reference.md#html-card-rendering).\n"
    ),
    "babbage/docs/routing.md": (
        "## 2. Local Execution and Availability\n"
        "Only before this generation's first actual Train or direct subagent dispatch, call `orchestrator_capabilities` and cache it for this generation (skip during read-only inventory `盘点` / `list candidates`, keeping local-table and repo-override freshness). "
        "When truncated, filter routed instances and models instead of reading raw JSON.\n"
        "## 3. Table Header and Dynamic Effort\n"
        "Use the effort ladder for routine dispatch; read [Effort Notation](routing-guide.md#effort-notation) only on ambiguity.\n"
        "## 4. Model Family Diversity and Review Fallback\n"
        "For routine dispatch use the `Model Family` column directly; skip `routing-guide.md` unless an override requires it "
        "([Routing Guide](routing-guide.md#1-model-family-diversity-and-review-mode)).\n"
    ),
    "babbage/docs/roles/coder.md": (
        "# Coder Role\n"
        "Read [Common Discipline](common-discipline.md) first (stage-gate other docs per Boundary 2).\n"
        "- Stage docs: [Outbound Check](../outbound.md) before commit or push; [PR Operations](../pr-ops.md) at Step 4.\n"
        "## Boundaries\n"
        "2. Read Brief `Required Reads`, allowed files, and adjacent code. Read `<skill-dir>` docs only when entering the step linking them. "
        "For source/test files over 200 lines or 16 KB, search line numbers first and read bounded line ranges; never dump or concatenate whole files.\n"
    ),
}
if check_cold_start_overhead_contract(cold_start_ok_fixture):
    errors.append("cold-start overhead contract self-check rejected compliant alternate phrasing")
for label, mutated, expected_err in (
    (
        "missing html path rule",
        {**cold_start_ok_fixture, "babbage/docs/dispatch-reference.md": cold_start_ok_fixture["babbage/docs/dispatch-reference.md"].replace("`path`", "`html`")},
        "cold-start overhead contract missing",
    ),
    (
        "missing html local edit rule",
        {**cold_start_ok_fixture, "babbage/docs/dispatch-reference.md": cold_start_ok_fixture["babbage/docs/dispatch-reference.md"].replace("- Apply local edit to that `.html` file before rerunning `html_preview` and `html_render`.\n", "")},
        "local edits?",
    ),
    (
        "missing babbage reporting pointer",
        {**cold_start_ok_fixture, "babbage/SKILL.md": "## 5. Reporting\nUse `html_preview` then `html_render` by `path`.\n"},
        "html-card-rendering",
    ),
    (
        "dup html temp rule in babbage/SKILL.md",
        {**cold_start_ok_fixture, "babbage/SKILL.md": "## 5. Reporting\nWrite a temporary `.html` file and use `html_preview` then `html_render` by `path` per [HTML](docs/dispatch-reference.md#html-card-rendering).\n"},
        "must not match",
    ),
    (
        "missing cleanup card pointer",
        {**cold_start_ok_fixture, "babbage-cleanup/SKILL.md": "## 3. Verify, Present, and Recompute the Selected Subset\nUse `html_preview` then `html_render` by `path`.\n"},
        "html-card-rendering",
    ),
    (
        "dup html temp rule in babbage-cleanup/SKILL.md",
        {**cold_start_ok_fixture, "babbage-cleanup/SKILL.md": "## 3. Verify, Present, and Recompute the Selected Subset\nWrite outside the worktree and use `html_preview` then `html_render` by `path` per [HTML](../babbage/docs/dispatch-reference.md#html-card-rendering).\n"},
        "must not match",
    ),
    (
        "missing thread list limit 1",
        {**cold_start_ok_fixture, "babbage/docs/dispatch-reference.md": cold_start_ok_fixture["babbage/docs/dispatch-reference.md"].replace("`t3_thread_list` (`limit: 1`)", "`t3_thread_list`")},
        "t3_thread_list",
    ),
    (
        "missing thread read fallback",
        {**cold_start_ok_fixture, "babbage/docs/dispatch-reference.md": cold_start_ok_fixture["babbage/docs/dispatch-reference.md"].replace("`t3_thread_read` (`threadId: currentThreadId`, `limit: 1`)", "`t3_thread_read`")},
        "t3_thread_read",
    ),
    (
        "per-wave capability regression",
        {**cold_start_ok_fixture, "babbage/docs/routing.md": cold_start_ok_fixture["babbage/docs/routing.md"].replace("first actual Train or direct subagent dispatch", "first actual Train dispatch in each wave or direct subagent dispatch")},
        "must not match",
    ),
    (
        "missing inventory skip for capabilities",
        {**cold_start_ok_fixture, "babbage/docs/routing.md": cold_start_ok_fixture["babbage/docs/routing.md"].replace("skip during read-only inventory `盘点` / `list candidates`, ", "")},
        "read-only inventory",
    ),
    (
        "missing truncated json filter",
        {**cold_start_ok_fixture, "babbage/docs/routing.md": cold_start_ok_fixture["babbage/docs/routing.md"].replace("When truncated, filter routed instances and models instead of reading raw JSON.\n", "")},
        "raw JSON",
    ),
    (
        "missing truncated json models filter",
        {**cold_start_ok_fixture, "babbage/docs/routing.md": cold_start_ok_fixture["babbage/docs/routing.md"].replace("routed instances and models", "routed instances")},
        "models",
    ),
    (
        "missing on-demand effort guide guard",
        {**cold_start_ok_fixture, "babbage/docs/routing.md": cold_start_ok_fixture["babbage/docs/routing.md"].replace("Use the effort ladder for routine dispatch; read [Effort Notation](routing-guide.md#effort-notation) only on ambiguity.", "See [Effort Notation](routing-guide.md#effort-notation).")},
        "effort ladder",
    ),
    (
        "missing on-demand family guide guard",
        {**cold_start_ok_fixture, "babbage/docs/routing.md": cold_start_ok_fixture["babbage/docs/routing.md"].replace("For routine dispatch use the `Model Family` column directly; skip `routing-guide.md` unless an override requires it ([Routing Guide](routing-guide.md#1-model-family-diversity-and-review-mode)).", "See [Routing Guide](routing-guide.md#1-model-family-diversity-and-review-mode).")},
        "Model Family",
    ),
    (
        "missing coder pr-ops stage label",
        {**cold_start_ok_fixture, "babbage/docs/roles/coder.md": cold_start_ok_fixture["babbage/docs/roles/coder.md"].replace("at Step 4", "upfront")},
        "PR Operations",
    ),
    (
        "missing coder outbound stage label",
        {**cold_start_ok_fixture, "babbage/docs/roles/coder.md": cold_start_ok_fixture["babbage/docs/roles/coder.md"].replace("before commit or push", "at release")},
        "Outbound Check",
    ),
    (
        "broad coder skill-dir read regression",
        {**cold_start_ok_fixture, "babbage/docs/roles/coder.md": cold_start_ok_fixture["babbage/docs/roles/coder.md"].replace("allowed files, and adjacent code.", "allowed files, `<skill-dir>` docs, and adjacent code.")},
        "must not match",
    ),
    (
        "missing coder large-file slice rule",
        {**cold_start_ok_fixture, "babbage/docs/roles/coder.md": cold_start_ok_fixture["babbage/docs/roles/coder.md"].replace("over 200 lines or 16 KB", "large files")},
        "lines or",
    ),
):
    if not any(expected_err in e for e in check_cold_start_overhead_contract(mutated)):
        errors.append(f"cold-start overhead contract self-check missed: {label}")

# HTML Card Rendering documents render-card.py and its six kinds; the retro report format links to it.
CARD_DOC_CHECKS = (
    (
        "babbage/docs/dispatch-reference.md",
        r"(?ms)^## HTML Card Rendering\n.*?(?=^## |\Z)",
        (r"`<skill-dir>/scripts/render-card\.py`", r"`--out <path>`", *(rf"`{k}`:" for k in CARD_KINDS)),
    ),
    ("babbage/docs/retro-reference.md", r"(?ms)^## 2\. .*?(?=^## |\Z)", (r"`retro` card", r"\(dispatch-reference\.md#html-card-rendering\)")),
)

def check_card_doc_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats in CARD_DOC_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        flat = " ".join(sec_m[0].split()) if sec_m else ""
        errs += [f"{rel}: render-card contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
    return errs

errors.extend(check_card_doc_contract(root_doc_files))
for label, rel, old in (
    ("missing retro kind", "babbage/docs/dispatch-reference.md", "  - `retro`:"),
    ("missing retro pointer", "babbage/docs/retro-reference.md", "(dispatch-reference.md#html-card-rendering)"),
):
    if not check_card_doc_contract({**root_doc_files, rel: root_doc_files[rel].replace(old, "")}):
        errors.append(f"render-card doc contract self-check missed: {label}")

# HTML cards default strictly to human decision points; routine In-Flight Board and monitoring stay plain text.
_HTML_SENT = r"(?:[^.]|\.(?!\s|$))*"
HTML_CARD_SCOPE_CHECKS = (
    (
        "babbage/SKILL.md",
        r"(?ms)^## 5\. Reporting\n.*?(?=^## |\Z)",
        (
            rf"(?i)`html_preview`{_HTML_SENT}`html_render`{_HTML_SENT}`path`{_HTML_SENT}only at human decision points{_HTML_SENT}explicit request",
            rf"(?i)plain text{_HTML_SENT}routine In-Flight Board{_HTML_SENT}monitoring rounds",
        ),
        (
            r"(?i)for candidate lists,\s*closeouts,\s*the In-Flight Board",
            rf"(?i)by default only{_HTML_SENT}(?:`board`|In-Flight Board)",
        ),
    ),
    (
        "babbage/docs/dispatch-reference.md",
        r"(?ms)^## HTML Card Rendering\n.*?(?=^## |\Z)",
        (
            rf"(?i)HTML cards by default only at human decision points{_HTML_SENT}`candidates`{_HTML_SENT}`visual`{_HTML_SENT}`closeout`{_HTML_SENT}human{_HTML_SENT}`cleanup`{_HTML_SENT}`retro`",
            rf"(?i)do not render HTML cards by default for routine `In-Flight Board`{_HTML_SENT}monitoring rounds{_HTML_SENT}plain text",
            rf"(?i)render{_HTML_SENT}`board`{_HTML_SENT}`closeout`{_HTML_SENT}structure/dependency diagrams{_HTML_SENT}user explicitly asks",
        ),
        (
            rf"(?i)by default only{_HTML_SENT}(?:`board`|In-Flight Board)",
        ),
    ),
)

def check_html_card_scope_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats, forbid_pats in HTML_CARD_SCOPE_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected HTML card scope section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: html-card-scope contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
        errs += [f"{rel}: html-card-scope contract must not match /{pat}/" for pat in forbid_pats if re.search(pat, flat)]
    return errs

errors.extend(check_html_card_scope_contract(root_doc_files))
html_card_scope_ok_fixture = {
    "babbage/SKILL.md": (
        "## 5. Reporting\n"
        "Use `html_preview` then `html_render` by `path` only at human decision points or on explicit request "
        "(including for the In-Flight Board) per [HTML Card Rendering](docs/dispatch-reference.md#html-card-rendering); "
        "use plain text for routine In-Flight Board updates and monitoring rounds.\n"
    ),
    "babbage/docs/dispatch-reference.md": (
        "## HTML Card Rendering\n"
        "- Render HTML cards by default only at human decision points: `candidates`, `visual`, `closeout` when human "
        "sign-off is required, `cleanup`, and `retro`.\n"
        "- Do not render HTML cards by default for routine `In-Flight Board` updates or scheduled monitoring rounds; "
        "report them in plain text.\n"
        "- Still render `board`, `closeout`, or structure/dependency diagrams when the user explicitly asks.\n"
    ),
}
if check_html_card_scope_contract(html_card_scope_ok_fixture):
    errors.append("html-card-scope contract self-check rejected compliant fixture (incl. explicit In-Flight Board request)")
if check_html_card_scope_contract(
    {
        **html_card_scope_ok_fixture,
        "babbage/SKILL.md": html_card_scope_ok_fixture["babbage/SKILL.md"]
        + "Use `html_render` for dependency diagrams only on explicit request and use plain text for the In-Flight Board on every update.\n",
    }
):
    errors.append("html-card-scope contract self-check rejected compliant plain-text In-Flight Board phrasing")
for label, rel, mutated_sec, expected_err in (
    (
        "SKILL.md restores former default In-Flight Board instruction alongside new policy",
        "babbage/SKILL.md",
        html_card_scope_ok_fixture["babbage/SKILL.md"]
        + "Use `html_preview` then `html_render` by `path` per "
        "[HTML Card Rendering](docs/dispatch-reference.md#html-card-rendering) for candidate lists, closeouts, "
        "the In-Flight Board, and structure or dependency diagrams.\n",
        "must not match",
    ),
    (
        "SKILL.md adds In-Flight Board to default-only scope",
        "babbage/SKILL.md",
        html_card_scope_ok_fixture["babbage/SKILL.md"]
        + "Render HTML cards by default only for candidates and the In-Flight Board.\n",
        "must not match",
    ),
    (
        "SKILL.md drops human decision points gate",
        "babbage/SKILL.md",
        html_card_scope_ok_fixture["babbage/SKILL.md"].replace(
            "only at human decision points or on explicit request (including for the In-Flight Board)",
            "for all reports",
        ),
        "missing",
    ),
    (
        "SKILL.md drops monitoring rounds plain-text rule",
        "babbage/SKILL.md",
        html_card_scope_ok_fixture["babbage/SKILL.md"].replace("updates and monitoring rounds", "updates"),
        "missing",
    ),
    (
        "dispatch-reference adds board to default scope",
        "babbage/docs/dispatch-reference.md",
        html_card_scope_ok_fixture["babbage/docs/dispatch-reference.md"].replace("`candidates`,", "`candidates`, `board`,"),
        "must not match",
    ),
    (
        "dispatch-reference drops human sign-off qualifier on closeout",
        "babbage/docs/dispatch-reference.md",
        html_card_scope_ok_fixture["babbage/docs/dispatch-reference.md"].replace(
            "`closeout` when human sign-off is required",
            "`closeout` on every merge",
        ),
        "missing",
    ),
    (
        "dispatch-reference drops routine In-Flight Board plain-text ban",
        "babbage/docs/dispatch-reference.md",
        html_card_scope_ok_fixture["babbage/docs/dispatch-reference.md"].replace(
            "- Do not render HTML cards by default for routine `In-Flight Board` updates or scheduled monitoring rounds; "
            "report them in plain text.\n",
            "- Render the In-Flight Board card on each update.\n",
        ),
        "missing",
    ),
    (
        "dispatch-reference drops explicit user request exception",
        "babbage/docs/dispatch-reference.md",
        html_card_scope_ok_fixture["babbage/docs/dispatch-reference.md"].replace(
            "- Still render `board`, `closeout`, or structure/dependency diagrams when the user explicitly asks.\n",
            "- Never render `board` cards.\n",
        ),
        "missing",
    ),
):
    mutated = {**html_card_scope_ok_fixture, rel: mutated_sec}
    got = check_html_card_scope_contract(mutated)
    if mutated[rel] == html_card_scope_ok_fixture[rel] or not any(expected_err in e for e in got):
        errors.append(f"html-card-scope contract self-check missed: {label}")

# Retro Trace Shard budget and analysis guardrails: one compact contract per section, link handover thresholds.
RETRO_REF = "babbage/docs/retro-reference.md"
RETRO_TRACE_CHECKS = (
    (RETRO_REF, r"(?ms)^### Trace Shard\b.*?(?=^##)", (
        r"(?i)no Closeout", r"`limit: 1`[^.]*handover\.md#1-checkpoints-and-thresholds",
        r"`maxCharsPerItem` of at most [1-9]\d{0,2}\b[^.]*`itemId`", r"(?i)stop at \d+ paged reads per shard", r"(?i)raw trace payloads inside",
        r"(?i)cold start, inventory, dispatch, execution, review, closeout",
    )),
    (RETRO_REF, r"(?ms)^### Analysis Guardrails\n.*?(?=^##)", (
        r"(?i)only within one driver", r"(?i)same Track and \[PR Budget\]\(pr-budget\.md\)[^.]*same SHA", r"(?i)at least n = \d+", r"(?i)never delete a rule only because no trigger",
        r"(?i)safety, outbound, irreversible-action and ADR rules", r"(?i)out of Train role docs and Briefs",
        r"(?i)public Ticket drafts describe patterns",
        r"(?i)6\.\s+(?:\*\*)?Structural root-cause and subtraction check\.(?:\*\*)?[^.]*bloat,\s*repetition or workflow friction[^.]*deleting redundant rules \(within guardrail 3\),\s*externalizing structured state or adding a deterministic script[^.]*new prompt clauses only when",
    )),
    ("babbage-retro/SKILL.md", r"(?ms)^## 2\. .*?(?=^## )", (r"`Trace Shard`", r"retro-reference\.md#1-")),
)
RETRO_THRESHOLD_COPY_RE = re.compile(r"(?:runCount|itemCount)`?\s*(?:>=|≥|>|=)\s*\d")

def check_retro_trace_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats in RETRO_TRACE_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        flat = " ".join(sec_m[0].split()) if sec_m else ""
        errs += [f"{rel}: retro trace contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
    errs += [
        f"{rel}: copies handover thresholds (link handover.md#1-checkpoints-and-thresholds instead)"
        for rel in (RETRO_REF, "babbage-retro/SKILL.md") if RETRO_THRESHOLD_COPY_RE.search(docs.get(rel, ""))
    ]
    return errs

errors.extend(check_retro_trace_contract(root_doc_files))
for label, rel, old, new in (
    ("missing non-Closeout segment", RETRO_REF, "with no Closeout", "with a Closeout"),
    ("missing handover anchor", RETRO_REF, "handover.md#1-checkpoints-and-thresholds", "handover.md"),
    ("copied handover threshold", RETRO_REF, "(`limit: 1`)", "(`limit: 1`, hand over at `itemCount >= 250`)"),
    ("missing drill-down budget", RETRO_REF, "only by `itemId`", "in full"),
    ("unbounded profile scan", RETRO_REF, "`maxCharsPerItem` of at most ", "`maxCharsPerItem` of at most 20000 or "),
    ("missing stratification", RETRO_REF, "same Track and [PR Budget](pr-budget.md) `VERDICT`", "available samples"),
    ("missing ADR exemption", RETRO_REF, "irreversible-action and ADR rules", "irreversible-action rules"),
    ("missing Goodhart guard", RETRO_REF, "out of Train role docs and Briefs", "in Briefs"),
    ("missing guardrail 6 subtraction check", RETRO_REF, "deleting redundant rules (within guardrail 3), externalizing structured state", "adding a new prompt rule"),
    ("missing SKILL pointer", "babbage-retro/SKILL.md", "`Trace Shard`", "trace shard"),
):
    mutated = {**root_doc_files, rel: root_doc_files[rel].replace(old, new)}
    if mutated[rel] == root_doc_files[rel] or not check_retro_trace_contract(mutated):
        errors.append(f"retro trace contract self-check missed: {label}")

# Retro two-stage decision gate: no Stage 1 drafts, no unapproved Stage 2 writes.
RETRO_GATE_CHECKS = (
    (
        "babbage-retro/SKILL.md",
        r"(?ms)^## 4\. .*?(?=^## |\Z)",
        (
            r"retro-reference\.md#2-two-stage-decision-gate\)",
            r"(?i)Stage 1[^;]*;\s*(?:\*\*)?never emit full Ticket drafts;\s*stop for direction approval(?:\*\*)?\s*\(allows Stage 2 drafting only,\s*no external writes\)",
            r"(?i)Stage 2[^;]*After direction approval,.*?babbage-tickets/SKILL\.md\)[^;]*;\s*(?:\*\*)?stop for explicit publish approval(?:\*\*)?\s*before external writes",
        ),
    ),
    (
        RETRO_REF,
        r"(?ms)^### Stage 1:.*?(?=^### |\Z)",
        (
            r"(?i)symptom-level patches vs\. structural or subtractive alternatives",
            r"(?i)Never emit full Ticket drafts in Stage 1",
            r"(?i)Stop and wait for explicit user confirmation of scope and direction",
            r"(?i)Direction approval authorizes in-chat Ticket drafting in Stage 2 only;\s*it never authorizes external writes",
        ),
    ),
    (
        RETRO_REF,
        r"(?ms)^### Stage 2:.*?(?=^### |\Z)",
        (
            r"(?i)only after explicit user confirmation of the Stage 1 scope and direction",
            r"(?i)babbage-tickets/SKILL\.md\),[^.]*target GitHub repository,\s*labels and dependencies",
            r"(?i)Stop and wait for explicit publish approval before any external write",
            r"(?i)Outbound Check\]\(outbound\.md\)[^.]*Ticket title and body",
        ),
    ),
)

def check_retro_gate_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats in RETRO_GATE_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected retro decision-gate section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: retro decision-gate contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
    return errs

errors.extend(check_retro_gate_contract(root_doc_files))
for label, rel, pat, repl in (
    ("SKILL allows premature Stage 1 drafts", "babbage-retro/SKILL.md", r"never emit full Ticket drafts", "emit full Ticket drafts"),
    ("SKILL allows external writes on Stage 1 approval", "babbage-retro/SKILL.md", r"allows Stage 2 drafting only,\s*no external\s+writes", "allows Stage 2 drafting and external writes"),
    ("SKILL drops Stage 2 publish approval stop", "babbage-retro/SKILL.md", r"stop for explicit publish approval", "proceed to external writes"),
    ("retro ref allows premature Stage 1 drafts", RETRO_REF, r"Never emit full Ticket drafts in Stage 1", "Emit full Ticket drafts in Stage 1"),
    ("retro ref conflates direction and publish approval", RETRO_REF, r"it never authorizes external writes", "it authorizes external writes"),
    ("retro ref drops Stage 2 publish approval stop", RETRO_REF, r"Stop and wait for explicit publish approval before any external write", "Publish approved direction immediately"),
    ("retro ref drops Stage 2 outbound check", RETRO_REF, r"pass \[Outbound Check\]\(outbound\.md\) for each new Ticket title and body", "skip checks for each new Ticket title and body"),
):
    mutated = {**root_doc_files, rel: re.sub(pat, repl, root_doc_files[rel], count=1)}
    if mutated[rel] == root_doc_files[rel] or not check_retro_gate_contract(mutated):
        errors.append(f"retro decision-gate contract self-check missed: {label}")

# Tower Handover thresholds, snapshot/pointer transfer, self-retirement, predecessor isolation and bounded monitoring.
HANDOVER_REF = "babbage/docs/handover.md"
HANDOVER_MAX_LINES = 140
HANDOVER_POINTER_REQUIRED = (
    ("Header", r"^\[Tower Handover v2\] Read <skill-dir>/SKILL\.md and <skill-dir>/docs/handover\.md, then take over as Tower\.$"),
    ("Pointer Schema", r"^Pointer Schema: babbage\.handover\.pointer\.v1$"),
    ("Skill dir", r"^Skill dir:[ \t]*\S"),
    ("Generation", r"^Generation: Gen <n>$"),
    ("Project ID", r"^Project ID:[ \t]*\S"),
    ("Batch ID", r"^Batch ID:[ \t]*\S"),
    ("Snapshot Generation", r"^Snapshot Generation:[ \t]*\S"),
    ("Launch Request ID", r"^Launch Request ID:[ \t]*\S"),
    ("Snapshot Path", r"^Snapshot Path:[ \t]*\S"),
    ("Snapshot SHA-256", r"^Snapshot SHA-256:[ \t]*\S"),
    ("As Of", r"^As Of:[ \t]*\S"),
    ("Batch State", r"^Batch State:[ \t]*\S"),
    ("Target Base", r"^Target Base:[ \t]*\S"),
)
HANDOVER_CONTRACT_CHECKS = (
    (HANDOVER_REF, r"(?ms)^## 1\. Checkpoints and Thresholds\n.*?(?=^## )", (
        r"(?i)before each Train launch", r"(?i)end of every turn while a `Drain Set`", r"`itemCount >= 450`",
        r"`itemCount >= 600`[^.]*`context compaction`", r"(?i)even while draining", r"(?i)every effective wakeup",
        r"no further `t3_thread_launch` or `delegate_task`[^.]*except the handover's own `t3_thread_launch`",
        r"(?i)shrink-only `Drain Set`[^:]*: only `Queue` Trains that are `Watching` with an open PR",
        r"(?i)Takeover debounce:\*\*[^.;]*first turn[^.;]*formal handover", r"(?i)`Drain Set`[^.]*current-gen only[^.]*never enters the handover snapshot",
    ), (r"runCount`?\s*(?:>=|≥|>)",)),
    (HANDOVER_REF, r"(?ms)^## 2\. Outgoing Tower\n.*?(?=^## |\Z)", (
        r"<skill-dir>/scripts/handover-state\.py.*?`projectId` = thread metadata; `batchId` = Gen 1's verified `threadId`, unchanged across gens/retries \(`--project-id`, `--batch-id`, `--generation`\)",
        r"decisions\.tsv",
        r"handover-state\.py append[^.]*`User Decisions`[^.]*never inline",
        r"`Wave`, `Runtime Mode`, `Report Delivery`.*?`Ticket`.*?`Test Infrastructure Authorization`, `Allowed Files`, `Isolated Resources`, `PR`, `Origin`",
        r"per-Train progress markers, next check times and no-progress counts",
        r"handover-state\.py write[^.]*final state mutation",
        r"handover-state\.py render-pointer[^.]*`≤ 30` lines / `≤ 2,500` chars[^.]*fail before launch without truncation",
        r"`\[A-Za-z0-9\._-\]\{1,128\}`",
        r"Uncertain delivery retries with the exact same snapshot (?:and|&) `clientRequestId`",
        r"confirmed failure[^.]*stay on duty in-session for stops, brakes and late decisions.*?never `write` a second `launchRequestId` or `append` to `decisions\.tsv` for the sealed gen",
        r"On success[^.]*route later stops/decisions to `Gen g\+1`",
    ), ()),
    (HANDOVER_REF, r"(?ms)^## 3\. Retire the Outgoing Tower\n.*?(?=^## |\Z)", (
        r'After presenting the successor link[^.]*`t3_thread_organize` with only `action: "unpin"`',
        r"\[Tower Relay\][^.]*\..*?Once delivery succeeds[^.]*\[Environment Cleanup\]",
        r'`t3_thread_organize` at turn end with only `action: "settle"`[^.]*no direct subagent[^.]*no result[^.]*cleanup is complete',
        r"retirement never archives the thread automatically",
    ), ()),
    (HANDOVER_REF, INCOMING_SEC_RE, (
        r"Read only `SKILL\.md`, this file and any listed Project Ledger",
        r"Without an explicit user request, never read, wait on, inspect the queues of, or organize any predecessor Tower",
        r"Ignore legacy `Outgoing Tower`, `Outgoing Towers`, `Transferred Trains`",
        r"`\[Tower Handover v2\]`.*?`Pointer Schema: babbage\.handover\.pointer\.v1` and `Generation == Snapshot Generation \+ 1` before claiming Trains, then run `handover-state\.py read` checking `sha256`, `generation` \(`Snapshot Generation`\), `projectId`, `batchId`, `launchRequestId` at `--as-of <current UTC takeover time>`",
        r"fail closed — stop and report without legacy fallback, empty batch or predecessor reads",
        r"read-only legacy parsing only on a positive `\[Tower Handover\]` match \(no `v2`/pointer headers",
        r"After pinning and verifying identity[^.]*claim each in-flight `Queue` Train",
        r"Pull reports for `Pull Reports` Trains with `t3_thread_read` on their Train threads",
        r"pending-decision PR[^.]*link only[^.]*\. Defer full checks",
        r"Before release, verify the current head and full checks",
        r"equals `Tower Runtime Mode`[^.]*without opening `routing\.md`",
        r"`read_issue`[^.]*\(dispatch-reference\.md#ticket-selection-branches\)",
    ), (
        r"(?i)Read the skill, routing table", r"\b(?:activeRunId|pendingBackgroundTasks)\b",
        r'`action: "(?:archive|unpin|settle)"`', r"`t3_queue`.*`t3_queue`",
    )),
    (HANDOVER_REF, r"(?ms)^## 5\. Bounded Train Monitoring\n.*", (
        r"\*\*`Queue`\.\*\*[^.]*\. Arm a silence check[^,]*`PR-only Brake`[^,]*expects a Train report",
        r"one deduplicated one-shot `schedule_task` for both modes",
        r"`t3_thread_read` immediately on each still-eligible Train whose next check time is at or before now",
        r"process each usable report once[^.]*reset on progress; increment on no-progress checks", r"At `4` such checks[^.]*stop monitoring that Train[^.]*escalate\.", r"If scheduling is unavailable, report which Trains lack a silence check\.", r"Cancel the timer via `delete_scheduled_task` on handover, on `Stopped`, or when none remain eligible",
    ), ()),
    ("babbage/docs/dispatch-reference.md", r"(?ms)^## Thread Identity Self-Check\n.*?(?=^## )", (), (
        r"Cross-driver Tool Approval Limits",
    )),
    ("babbage/docs/dispatch-reference.md", r"(?ms)^## Visual Track Guidance\n.*?(?=^## )", (
        r"handover snapshot's `Pending Work`[^)]*\(handover\.md#2-outgoing-tower\)",
    ), ()),
    ("babbage/docs/dispatch-reference.md", r"(?ms)^## Dispatch Concurrency\n.*?(?=^## )", (
        r"Decision Ledger[^.]*`User Decisions`[^.]*\(handover\.md#2-outgoing-tower\)[^.]*`decisions\.tsv`[^.]*`handover-state\.py append`",
    ), ()),
    ("babbage/docs/pr-ops-branches-recovery.md", r"(?ms)^### Base Divergence and Rebase\n.*?(?=^### |\Z)", (
        r"structured `Clean Rebase Records` \(`old_base`, `old_head`, `new_base`, `new_head`, `gate_result`\)[^.]*handover snapshot[^)]*\(handover\.md#2-outgoing-tower\)",
    ), ()),
    ("babbage/docs/pr-ops-branches-recovery.md", r"(?ms)^### Integration Branches\n.*?(?=^### |\Z)", (
        r"handover snapshot's `Pending Work`[^)]*\(handover\.md#2-outgoing-tower\)",
    ), ()),
    ("babbage/docs/pr-ops-branches-recovery.md", r"(?ms)^### Partial Visual Tickets\n.*?(?=^## |\Z)", (
        r"handover snapshot's `Pending Work`[^)]*\(handover\.md#2-outgoing-tower\)",
    ), ()),
    ("babbage/docs/pr-ops-branches-recovery.md", r"(?ms)^### Optional CI Backoff\n.*?(?=^### |\Z)", (
        r"handover snapshot's `Pending Work`[^)]*\(handover\.md#2-outgoing-tower\)",
    ), ()),
)

def check_handover_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    handover_txt = docs.get(HANDOVER_REF, "")
    line_count = len(handover_txt.splitlines())
    if line_count > HANDOVER_MAX_LINES:
        errs.append(f"{HANDOVER_REF}: line count {line_count} exceeds cap {HANDOVER_MAX_LINES}")
    template_m = re.search(r"```\n(.*?)\n```", handover_txt, re.S)
    template = template_m[1] if template_m else ""
    if len(template.splitlines()) > 30 or len(template) > 2500:
        errs.append(f"{HANDOVER_REF}: pointer template exceeds 30 lines / 2500 chars")
    for field, pattern in HANDOVER_POINTER_REQUIRED:
        if not re.search(pattern, template, re.M):
            errs.append(f"{HANDOVER_REF}: pointer template missing `{field}`")
    if re.search(r"(?im)^\s*(?:-\s+)?(?:Outgoing Towers?|Tower|Transferred (?:Trains|Cars)|Drain Set)\s*[:(]", template):
        errs.append(f"{HANDOVER_REF}: pointer template contains a predecessor or Drain Set field")
    for rel, sec_re, req_pats, forbid_pats in HANDOVER_CONTRACT_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing handover contract section /{sec_re}/")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: handover contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
        errs += [f"{rel}: handover contract must not match /{pat}/" for pat in forbid_pats if re.search(pat, flat)]
    return errs

errors.extend(check_handover_contract(root_doc_files))
for label, rel, old, new in (
    ("runCount trigger", HANDOVER_REF, "(`itemCount >= 450`)", "(`runCount >= 15` or `itemCount >= 450`)"),
    ("missing Drain Set", HANDOVER_REF, "shrink-only `Drain Set`", "shrink-only set"),
    ("not shrink-only", HANDOVER_REF, "shrink-only `Drain Set`", "`Drain Set`"),
    ("missing tool ban", HANDOVER_REF, "no further `t3_thread_launch` or `delegate_task`", "no further Train"),
    ("missing handover exemption", HANDOVER_REF, ", except the handover's own\n  `t3_thread_launch`", ""),
    ("missing per-turn recheck", HANDOVER_REF, "end of every turn while a `Drain Set`", "next checkpoint"),
    ("broad incoming reads", HANDOVER_REF, "Read only `SKILL.md`, this file", "Read the skill, routing table"),
    ("eager pending-decision CI", HANDOVER_REF, "link only on takeover", "pull full checks on takeover"),
    ("predecessor ledger field", HANDOVER_REF, "Target Base: <default branch or Integration Branch>",
     "Outgoing Towers (unarchived):\n- Tower: <threadId and link>\nTarget Base: <default branch or Integration Branch>"),
    ("predecessor ID field", HANDOVER_REF, "Target Base: <default branch or Integration Branch>",
     "Outgoing Tower: <threadId and link>\nTarget Base: <default branch or Integration Branch>"),
    ("predecessor Train field", HANDOVER_REF, "Target Base: <default branch or Integration Branch>",
     "  Transferred Trains: <Train IDs>\nTarget Base: <default branch or Integration Branch>"),
    ("Drain Set in pointer", HANDOVER_REF, "Target Base: <default branch or Integration Branch>",
     "Drain Set: train-1\nTarget Base: <default branch or Integration Branch>"),
    ("missing pointer sha256", HANDOVER_REF, "Snapshot SHA-256: <64-hex sha256>", "Snapshot Hash: <64-hex sha256>"),
    ("handover over 140 lines", HANDOVER_REF, "## 5. Bounded Train Monitoring",
     ("\n" * (HANDOVER_MAX_LINES + 1 - len(root_doc_files[HANDOVER_REF].splitlines()))) + "## 5. Bounded Train Monitoring"),
    ("missing board req Wave", HANDOVER_REF, "`Wave`, `Runtime Mode`", "`Runtime Mode`"),
    ("missing gen parity check", HANDOVER_REF, "and `Generation == Snapshot Generation + 1` before claiming Trains", ""),
    ("missing batchId source", HANDOVER_REF, "Gen 1's verified `threadId`", "current threadId"),
    ("allow pointer truncation", HANDOVER_REF, "fail before launch without truncation", "truncate oversized fields"),
    ("allow second launchRequestId", HANDOVER_REF,
     "never `write` a second `launchRequestId` or `append` to `decisions.tsv` for the sealed gen",
     "increment attempt and `write` a second `launchRequestId`"),
    ("allow legacy fallback on corrupt v2", HANDOVER_REF, "fail closed — stop and report without legacy fallback",
     "fall back to legacy inline parsing"),
    ("predecessor archive read", HANDOVER_REF, "## 4. Incoming Tower\n",
     "## 4. Incoming Tower\n\nRead the predecessor with `t3_thread_read` and archive it once `activeRunId` is null.\n"),
    ("predecessor archive loop", HANDOVER_REF, "## 4. Incoming Tower\n",
     "## 4. Incoming Tower\n\nRecheck predecessors and archive them once `pendingBackgroundTasks` is empty.\n"),
    ("added predecessor queue read", HANDOVER_REF, "**Diagnostics.**",
     "**Diagnostics.** On a missed relay, read the predecessor queue via `t3_queue`."),
    ("missing predecessor isolation", HANDOVER_REF,
     "Without an explicit user request, never read, wait on, inspect the queues of, or organize any\npredecessor Tower.", ""),
    ("missing self-unpin", HANDOVER_REF, 'with only `action: "unpin"`', ""),
    ("unconditional self-settle", HANDOVER_REF,
     "when no direct subagent is in flight, no result is waiting to be relayed and owned\ncleanup is complete",
     "unconditionally"),
    ("missing Train claim", HANDOVER_REF, "claim each in-flight `Queue` Train", "review each in-flight `Queue` Train"),
    ("identity routing recheck", "babbage/docs/dispatch-reference.md", "- Write only this verified",
     "- Verify routing under [Cross-driver Tool Approval Limits](routing.md).\n- Write only this verified"),
    ("dispatch-reference missing Decision Ledger", "babbage/docs/dispatch-reference.md", "Decision\n  Ledger", "handover text"),
    ("recovery missing snapshot Clean Rebase Records", "babbage/docs/pr-ops-branches-recovery.md",
     "structured `Clean Rebase Records`", "rebase notes"),
    ("missing Queue silence check", HANDOVER_REF, "**`Queue`.**", "**Other Trains.**"),
    ("Queue silence check disabled during brake", HANDOVER_REF,
     "silence check in `Continuous Advance` or `PR-only Brake`", "silence check in `Continuous Advance`"),
    ("missing next check time on transfer", HANDOVER_REF, "markers, next check times and\n   no-progress counts",
     "markers and no-progress counts"),
):
    mutated = {**root_doc_files, rel: root_doc_files[rel].replace(old, new)}
    if mutated[rel] == root_doc_files[rel] or not check_handover_contract(mutated):
        errors.append(f"handover contract self-check missed: {label}")

# Pure-engineering adjudication, 50-line closeout cap, 2-cycle seam review, and orchestration-overhead contracts.
ENG_ADJ_CHECKS = (
    ("babbage/docs/dispatch-reference.md", r"(?ms)^## Ticket Selection Branches\n.*?(?=^## |\Z)", (
        r"(?i)single paginated list pass.*?targeted `read_issue`.*?`url` or a pure numeric string `key`.*?\"193\".*?`GET \.\.\./dependencies/blocked_by`",
        r"(?i)routing holds\.\*\*[^.]*required-slot preflight.*?keep filling open execution slots with independent",
        r"(?i)`351–1000`[^.]*without requesting a pre-dispatch user size ruling",
        r"(?i)never overrides.*?check-pr-budget\.sh.*?actual diff \(code, tests, assets and deletions\)",
        r"(?i)clearly over `1000` lines or carries separable product tradeoffs",
        r"(?i)pure-engineering Supersede directly within authorized batch scope",
    ), (r"(?i)user's ruling on its size",)),
    ("babbage/docs/pr-budget.md", r"(?ms)^# PR Budget\n.*", (
        r"(?i)`≤ 350` handwritten lines", r"(?i)`351–1000` lines never overrides.*?check-pr-budget\.sh.*?actual diff",
    ), (r"(?i)unless a user size ruling is recorded|accounting for any recorded user size ruling",)),
    ("babbage/docs/roles/coder.md", r"(?ms)^### 1\. Implement, Verify and Commit\n.*?(?=^### |\Z)", (r"≤ 350 handwritten lines",), (r"user's recorded Ticket size ruling",)),
    ("babbage/docs/roles/coder.md", r"(?ms)^### 2\. Review\n.*?(?=^### |\Z)", (
        r"zero open in-scope `\[Blocking\]` findings remain after R1 \(excluding any Tower Split-Ticket Overrule",
    ), ()),
    ("babbage/docs/pr-closeout.md", r"(?ms)^## Closeout Checks\n.*?(?=^## |\Z)", (
        r"Zero open in-scope blockers may remain after any recorded \[Split-Ticket Overrule\]",
    ), ()),
    ("babbage-tickets/SKILL.md", r"(?ms)^## 2\. Size and slice\n.*?(?=^## |\Z)", (r"≤ 350 handwritten lines", r"351–1000-line", r"> 1000 lines"), (r"let the user rule on its size",)),
    ("README.md", r"(?ms)^## 核心设计理念\n.*?(?=^---|\Z)", (r"起草以 ≤350 手写行为目标",), (r"硬性行数预算约束（默认 ≤350",)),
    ("README.en.md", r"(?ms)^## Design Principles\n.*?(?=^---|\Z)", (r"targeting ≤350 handwritten lines at drafting",), (r"hard handwritten-line budget \(350 lines by default\)",)),
    ("babbage/docs/pr-closeout-exceptions.md", r"(?ms)^## Supersede\n.*?(?=^## |\Z)", (
        r"(?i)pure-engineering Supersede[^.]*without changing acceptance intent, product scope, visuals, architecture, public interfaces or sources of truth",
        r"(?i)Ordinary Ticket creation, retrospective proposals[^.]*still require explicit user approval",
        r"(?i)close the original last as not planned.*?unfinished Supersede steps across \[Tower Handover\]\(handover\.md\)",
    ), ()),
    ("babbage/docs/pr-closeout-exceptions.md", r"(?ms)^## Split-Ticket Overrule\n.*?(?=^## |\Z)", (
        r"(?i)mandatory Ticket and `git diff` inspection.*?overrule a Reviewer's split-Ticket `\[Blocking\]`",
        r"(?i)Preserve the Reviewer's original report verbatim.*?reviewed SHA.*?overruled finding ID",
        r"(?i)Recompute only the deduction\(s\) and blocker cap[^.]*PR budget `SCORE_CAP`[^.]*`≥ 7/10`",
    ), ()),
    ("babbage/docs/pr-closeout.md", r"(?ms)^## Adjudication\n.*?(?=^## |\Z)", (
        r"split-ticket-overrule", r"\(pr-closeout-exceptions\.md#r2-closeout-fix\)",
        r"\(pr-closeout-exceptions\.md#investigation-closeout\)",
    ), (r"at most \d+ lines|irreproducible",)),
    ("babbage/docs/pr-closeout-exceptions.md", r"(?ms)^## R2 Closeout Fix\n.*?(?=^## |\Z)", (
        r"at most 50 lines \(51\+ ineligible\)",
        r"added plus deleted lines in handwritten code and procedure documents",
        r"from the frozen R2 `HEAD` to the fix head",
        r"Exclude lockfiles and mechanically generated output",
        r"one `R2-closeout` recheck on the original blocking route",
    ), (r"\b30[- ]line",)),
    ("babbage/docs/pr-closeout-exceptions.md", r"(?ms)^## Large-Diff Evidence\n.*?(?=^## |\Z)", (r"\(#r2-closeout-fix\)",), ()),
    ("babbage/docs/roles/coder-exceptions.md", r"(?ms)^## Review and Gate Escalations\n.*?(?=^## |\Z)", (
        r"\(\.\./pr-closeout-exceptions\.md#r2-closeout-fix\)",
    ), (r"at most \d+ lines",)),
    ("babbage/docs/roles/coder-debug-first.md", r"(?ms)^# Investigate Before Fixing\n.*", (
        r"\*\*Scenario ran without the symptom\.\*\* Report the executed SHA, input and observed behavior",
        r"\*\*Scenario blocked before execution\.\*\*.*?missing prerequisite and observed error.*?retry",
        r"\(\.\./pr-closeout-exceptions\.md#investigation-closeout\)",
    ), ()),
    ("babbage/docs/pr-closeout-exceptions.md", r"(?ms)^## Investigation Closeout\n.*?(?=^## |\Z)", (
        r"\*\*Scenario ran without the symptom\.\*\*.*?user confirmation to close",
        r"\*\*Scenario blocked before execution\.\*\* Keep the Ticket open\..*?retry condition",
    ), ()),
    ("babbage/docs/roles/coder-exceptions.md", r"(?ms)^## Conflicting or Bundled Tickets\n.*?(?=^## |\Z)", (r"split-ticket-overrule", r"pure-engineering \[Supersede\]"), ()),
    ("babbage/docs/roles/coder-closeout.md", r"(?ms)^## Closeout Report\n.*", (r"split-ticket-overrule", r"preserve the Reviewer's original report"), ()),
    ("babbage/docs/roles/reviewer.md", r"(?ms)^## Review Scope and Severity\n.*?(?=^## |\Z)", (
        r"split-ticket-overrule",
        r"two delivery boundaries that can each be merged and accepted independently",
        r"coupling seams in the diff.*?preserves their contracts and behavior",
        r"explicit single-delivery authorization in the Dispatch Brief or directly from the user for the scope it names",
        r"`Joint Delivery:` authorization.*?bar split-Ticket blockers",
    ), (r"single-delivery decision in the Ticket",)),
    ("babbage/docs/roles/reviewer.md", r"(?ms)^## Scoring \(1–10\)\n.*?(?=^## |\Z)", (
        r"Apply split-Ticket caps only to findings that qualify under \[Review Scope and Severity\]\(#review-scope-and-severity\)",
    ), ()),
    ("babbage/docs/tickets-reference.md", r"(?ms)^## 2\. GitHub Publishing and Readback\n.*", (
        r"outside the pure-engineering scope of \[Supersede\]\(pr-closeout-exceptions\.md#supersede\)", r"explicit user approval",
    ), (r"product/visual/architecture Supersedes",)),
    ("GLOSSARY.md", r"(?ms)\*\*换票\*\*.*", (r"纯工程换票可由\*\*塔台\*\*直接执行，其余须经用户批准",), ()),
    ("docs/adr/0014-one-outcome-per-ticket-and-supersede.md", r"(?ms)^# .*", (r"351–1000", r"驳回错误拆票阻断", r"纯工程换票由塔台直接执行"), ()),
    ("babbage/docs/pr-ops-branches-recovery.md", r"(?ms)^### Integration Branches\n.*?(?=^### |\Z)", (
        r"At most two automatic repair cycles",
        r"Round 2 handles only deterministic, in-scope, non-product `\[Blocking\]` findings that newly appear after Round 1",
        r"prior blocking ID remains unresolved or recurs",
        r"serially whenever they share production or test files",
        r"cycles spent \(`0–2`\), prior blocking IDs, reviewed SHA and repair child Tickets[^—]*`PR Repair Batches Used`",
    ), (r"At most one automatic repair cycle",)),
    ("babbage/docs/routing.md", r"(?ms)^### Required Slots and Table Health\n.*?(?=^## |\Z)", (
        r"Summarize defects across the local table and applicable override", r"For each candidate, resolve",
        r"`/babbage-setup`", r"stop that assignment before launch",
    ), ()),
    ("babbage/docs/pr-ops-branches-recovery.md", r"(?ms)^### Base Divergence and Rebase\n.*?(?=^### |\Z)", (
        r"Clean sync-only rebase.*?without conflicts.*?range-diff.*?Final Gate.*?uses no PR repair batch",
        r"Conflicts, changed patches or check failures introduced by the rebase[^.]*repair rules",
    ), ()),
    ("babbage/docs/pr-ops-branches-recovery.md", r"(?ms)^### Optional CI Backoff\n.*?(?=^### |\Z)", (
        r"Reset the no-progress count[^.]*on progress", r"timed recheck[^.]*doubles the next delay",
        r"`4` consecutive timed rechecks without progress", r"`30m` from the first optional wait on that head",
        r"cancel it via `delete_scheduled_task` before arming the replacement",
    ), ()),
    ("babbage/docs/pr-ops.md", r"(?ms)^## 4\. Global Brake and Stop\n.*", (
        r"\(handover\.md#5-bounded-train-monitoring\) for the new batch state",
        r"Keep PR watches and CI timers off", r"restore its full \[optional CI wait state\]",
    ), ()),
    ("babbage/docs/handover.md", r"(?ms)^## 2\. Outgoing Tower\n.*?(?=^## |\Z)", (
        r"cycles spent `0–2`, prior blocking IDs, reviewed SHA and repair child Tickets, distinct from per-Train `PR Repair Batches Used`",
    ), ()),
    ("docs/adr/0016-integration-seam-review.md", r"(?ms)^# .*", (r"最多 2 轮自动修复", r"第 2 轮仅处理第 1 轮后新出现的确定性非产品阻塞"), (r"最多 1 轮自动修复",)),
    ("babbage/SKILL.md", r"(?ms)^## 6\. Automatic Handover\n.*?(?=^## |\Z)", (r"before each Train launch",), (r"before a wave",)),
    ("babbage/docs/roles/explorer.md", r"(?ms)^# Exploration\n.*?(?=^## |\Z)", (
        r"\(common-discipline\.md#top-level-trains\)", r"\(common-discipline\.md#all-trains-and-subagents\)",
    ), (r"t3_thread_send|t3_thread_organize",)),
)

def check_eng_adjudication_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats, forbid_pats in ENG_ADJ_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected engineering-adjudication section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: engineering-adjudication contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
        errs += [f"{rel}: engineering-adjudication contract must not match /{pat}/" for pat in forbid_pats if re.search(pat, flat)]
    return errs

eng_adj_docs = {
    **root_doc_files,
    **{rel: (root / rel).read_text(encoding="utf-8") for rel in (
        "GLOSSARY.md", "README.md", "README.en.md",
        "docs/adr/0014-one-outcome-per-ticket-and-supersede.md",
        "docs/adr/0016-integration-seam-review.md",
    )},
}
errors.extend(check_eng_adjudication_contract(eng_adj_docs))
for label, rel, old, new in (
    ("restored 350 pre-dispatch ruling", "babbage/docs/dispatch-reference.md", "without requesting a pre-dispatch user\n    size ruling", "unless the user's ruling on its size is recorded"),
    ("restored README 350 hard cap", "README.en.md", "targeting ≤350 handwritten lines at drafting", "under a hard handwritten-line budget (350 lines by default)"),
    ("30-line closeout cap regression", "babbage/docs/pr-closeout-exceptions.md", "at most 50 lines (51+ ineligible)", "at most 30 lines"),
    ("split without coupling evidence", "babbage/docs/roles/reviewer.md", "Cite the coupling seams in the diff and show how each separate delivery preserves their contracts and behavior.", "List the files that would change."),
    ("split scoring bypasses severity", "babbage/docs/roles/reviewer.md", "Apply split-Ticket caps only to findings that qualify under", "Apply split-Ticket caps to any splittable diff, including those covered by"),
    ("closeout counting full PR", "babbage/docs/pr-closeout-exceptions.md", "from the frozen R2\n`HEAD` to the fix head", "from the original base SHA to the fix head"),
    ("closure after environment block", "babbage/docs/pr-closeout-exceptions.md", "Keep the Ticket open.", "Request user confirmation to close the Ticket."),
    ("1-cycle seam review regression", "babbage/docs/pr-ops-branches-recovery.md", "At most two automatic repair cycles", "At most one automatic repair cycle"),
    ("missing seam serial rule", "babbage/docs/pr-ops-branches-recovery.md", "serially whenever they share production or test files", "in parallel"),
    ("batch-wide routing block", "babbage/docs/dispatch-reference.md", "keep\n  filling open execution slots with independent", "wait before dispatching other"),
    ("clean rebase charged", "babbage/docs/pr-ops-branches-recovery.md", "uses no PR repair\nbatch", "uses a PR repair batch"),
    ("optional CI loses progress reset", "babbage/docs/pr-ops-branches-recovery.md", "Reset the no-progress count", "Preserve the no-progress count"),
    ("before a wave regression", "babbage/SKILL.md", "before each Train launch", "before a wave"),
    ("explorer duplicates t3_thread_send", "babbage/docs/roles/explorer.md", "common-discipline.md#top-level-trains", "t3_thread_send"),
    ("missing split-ticket overrule", "babbage/docs/pr-closeout-exceptions.md", "Preserve the Reviewer's original report verbatim", "Replace the Reviewer's original report"),
    ("missing pure-engineering supersede guard", "babbage/docs/pr-closeout-exceptions.md", "still require explicit user approval", "are also executed directly"),
):
    mutated = {**eng_adj_docs, rel: eng_adj_docs[rel].replace(old, new)}
    if mutated[rel] == eng_adj_docs[rel] or not check_eng_adjudication_contract(mutated):
        errors.append(f"engineering-adjudication contract self-check missed: {label}")

# Lean QA-free Runner Train contracts: thin role doc, optional routing, handover lock continuity and closeout cleanup.
RUNNER_ROLE_CHAR_CAP = 4500
RUNNER_CONTRACT_CHECKS = (
    ("babbage/docs/roles/runner.md", r"(?ms)^# Runner Train\n.*", (r"`Code Ref`", r"`Executed SHA`", r"`Resource Lock`", r"`Run Budget`", r"`Abort Conditions`", r"`Stopped`", r"mode: \"auto\"", r"`Artifact Storage`", r"Resource Release: FAILED \(FROZEN_DIRTY\)", r"\(common-discipline\.md#top-level-trains\)", r"(?i)open no PR")),
    ("babbage/SKILL.md", r"(?ms)^## 3\. Dispatch\n.*?(?=^## |\Z)", (r"When the Brief template defines `## Subagent Models`",)),
    ("babbage/docs/dispatch-reference.md", r"(?ms)^## Train Launch\n.*?(?=^## |\Z)", (r"\(ticket-template\.md#runner-train\)",)),
    ("babbage/docs/pr-ops.md", r"(?ms)^## 4\. Global Brake and Stop\n.*", (r"running `Runner Train`[^.]*`t3_thread_send` \(`mode: \"auto\"`", r"confirm job exit and `Resource Release`")),
    ("babbage-setup/root-doc-check.md", r"(?ms)^## 4\. Gates and extension pointers\n.*?(?=^## |\Z)", (r"optional `Runner` row",)),
    ("babbage/docs/routing.md", LOOKUP_SEC_RE, (r"optional `Runner` slot", r"inherit the effective `Code: Backend`", r"Apply preflight to an explicit `Runner` row")),
    ("babbage/docs/thread-titles.md", r"(?ms)^# Thread Titles\n.*", (r"`Run · <run-id>`",)),
    ("babbage/docs/dispatch-reference.md", r"(?ms)^## Pre-Dispatch Brief Check\n.*?(?=^## |\Z)", (r"Runner Train", r"Code, Sweeper and Runner Briefs")),
    ("babbage/docs/handover.md", r"(?ms)^## 1\. Checkpoints and Thresholds\n.*?(?=^## )", (r"PR-less `Runner Train`s",)),
    ("babbage/docs/handover.md", r"(?ms)^## 2\. Outgoing Tower\n.*?(?=^## )", (r"`Run ID`", r"`Code Ref`", r"`Job Handle`", r"`Resource Lock`", r"`Budget Remaining`", r"`Last Progress / Artifacts`", r"Frozen Dirty")),
    ("babbage/docs/handover.md", INCOMING_SEC_RE, (r"`FROZEN_DIRTY` `Runner Train`s[^.]*`Resource Lock` ownership before dispatching any new Train", r"(?i)keep `FROZEN_DIRTY` locks held and visible")),
    ("babbage/docs/pr-closeout.md", r"(?ms)^## Closeout Checks\n.*?(?=^## |\Z)", (r"verify the diff stays within it", r"\*\*Runner Train\.\*\*", r"`Executed SHA`", r"`Artifact Storage`", r"Resource Release: FAILED \(FROZEN_DIRTY\)")),
    ("babbage/docs/pr-closeout.md", r"(?ms)^## Environment Cleanup\n.*?(?=^## |\Z)", (r"`Runner Train`[^.]*isolated read-only run checkout", r"never delete the primary project root or external `Artifact Storage`")),
)

def check_runner_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    role_txt = docs.get("babbage/docs/roles/runner.md", "")
    if len(role_txt) > RUNNER_ROLE_CHAR_CAP:
        errs.append(f"babbage/docs/roles/runner.md: char count {len(role_txt)} exceeds thin-role cap {RUNNER_ROLE_CHAR_CAP}")
    for rel, sec_re, req_pats in RUNNER_CONTRACT_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        flat = " ".join(sec_m[0].split()) if sec_m else ""
        errs += [f"{rel}: runner contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
    return errs

errors.extend(check_runner_contract(root_doc_files))
for label, rel, old, new in (
    ("runner role char cap", "babbage/docs/roles/runner.md", "# Runner Train", "# Runner Train\n" + ("x" * RUNNER_ROLE_CHAR_CAP)),
    ("runner role FROZEN_DIRTY", "babbage/docs/roles/runner.md", "Resource Release: FAILED (FROZEN_DIRTY)", "Resource Release: FAILED"),
    ("routing Runner fallback", "babbage/docs/routing.md", "inherit the effective `Code: Backend`", "require explicit config"),
    ("handover Runner Drain Set exclusion", "babbage/docs/handover.md", "PR-less `Runner Train`s or ", ""),
    ("handover Runner lock-first restore", "babbage/docs/handover.md", "before dispatching any new Train", "after dispatching"),
    ("closeout Runner cleanup boundary", "babbage/docs/pr-closeout.md", "never delete\nthe primary project root or external `Artifact Storage`", "delete all paths"),
):
    mutated = {**root_doc_files, rel: root_doc_files[rel].replace(old, new)}
    if mutated[rel] == root_doc_files[rel] or not check_runner_contract(mutated):
        errors.append(f"runner contract self-check missed: {label}")

# Default dispatch concurrency (3) with automatic slot refill, user override carry-forward and guardrail precedence.
CONCURRENCY_CHECKS = (
    (
        "babbage/SKILL.md",
        r"(?ms)^### Collision Checks and Batch State\n.*?(?=^## |\Z)",
        (
            r"`Continuous Advance`[^|\n]*up to 3[^|\n]*active Trains by default",
            r"(?i)user-overridable",
            r"\(docs/dispatch-reference\.md#dispatch-concurrency\)",
        ),
        (r"(?i)\brefill\b|`Drain Set`|Project Ledger",),
    ),
    (
        "babbage/SKILL.md",
        r"(?ms)^## 3\. Dispatch\n.*?(?=^## |\Z)",
        (r"(?i)handover before each launch", r"(?i)fill(?:ing)? (?:open )?slots.*?report and end the turn"),
        (),
    ),
    (
        "babbage/docs/dispatch-reference.md",
        r"(?ms)^## Dispatch Concurrency\n.*?(?=^## |\Z)",
        (
            r"(?i)`Continuous Advance`[^.]*`PR-only Brake`[^.]*up to `3` active executing Trains by default",
            r"(?i)currently executing[^.]*`Running`[^.]*concurrency cap",
            r"(?i)frees its execution slot[^.]*collision checks",
            r"(?i)automatically refill freed slots[^.]*next effective wakeup",
            r"(?i)do not wait for the entire current wave to clear",
            r"(?i)override[^.]*`User Decisions`[^.]*\(handover\.md#2-outgoing-tower\)",
            r"(?i)\(\.\./SKILL\.md#collision-checks-and-batch-state\)",
            r"(?i)\(pr-ops\.md#4-global-brake-and-stop\)[^.]*`Stopped` halts all dispatches[^,]*,\s*whereas `PR-only Brake` blocks merges only",
            r"(?i)\(handover\.md#1-checkpoints-and-thresholds\)[^.]*`Drain Set`[^.]*stop launching new Trains",
        ),
        (r"(?:itemCount|runCount)`?\s*(?:>=|≥|>|=)\s*\d", r"(?i)unarchived in-flight Trains|Project Ledger|`Pending Work`|`Investigation Scope`|`Resource Lock`"),
    ),
    (
        "babbage/docs/handover.md",
        r"(?ms)^## 2\. Outgoing Tower\n.*?(?=^## |\Z)",
        (
            r"temporary user instructions[^.]*\(dispatch-reference\.md#dispatch-concurrency\)",
        ),
        (),
    ),
    (
        "babbage/docs/handover.md",
        INCOMING_SEC_RE,
        (r"(?i)apply `User Decisions`[^.]*concurrency override",),
        (),
    ),
    (
        "babbage/docs/pr-ops.md",
        r"(?ms)^## 4\. Global Brake and Stop\n.*",
        (r"(?i)\*\*PR-only Brake\.\*\*[^.]*merges only[^.]*dispatch boundaries unchanged[^.]*\.\s*Mark every open batch PR",),
        (r"(?i)Mark dequeued PRs",),
    ),
)

def check_dispatch_concurrency_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats, forbid_pats in CONCURRENCY_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing dispatch-concurrency section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: dispatch-concurrency contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
        errs += [f"{rel}: dispatch-concurrency contract must not match /{pat}/" for pat in forbid_pats if re.search(pat, flat)]
    return errs

errors.extend(check_dispatch_concurrency_contract(root_doc_files))
concurrency_ok_fixture = {
    "babbage/SKILL.md": (
        "### Collision Checks and Batch State\n"
        "| `发车` | Enter `Continuous Advance`: launch up to 3 collision-free active Trains by default "
        "(user-overridable; [Dispatch Concurrency](docs/dispatch-reference.md#dispatch-concurrency)). |\n"
        "## 3. Dispatch\n"
        "3. Check handover before each launch. After filling open slots, report and end the turn.\n"
    ),
    "babbage/docs/dispatch-reference.md": (
        "## Dispatch Concurrency\n"
        "- In `Continuous Advance` or `PR-only Brake`, run up to `3` active executing Trains by default.\n"
        "- Count Trains currently executing (`Running`) toward the concurrency cap; leaving active execution "
        "frees its execution slot while open PRs stay in collision checks. Automatically refill freed slots on "
        "the next effective wakeup; do not wait for the entire current wave to clear.\n"
        "- Carry any override in `User Decisions` via [Tower Handover](handover.md#2-outgoing-tower).\n"
        "- Respect [Collision Checks](../SKILL.md#collision-checks-and-batch-state), "
        "[Global Brake](pr-ops.md#4-global-brake-and-stop) (`Stopped` halts all dispatches, whereas "
        "`PR-only Brake` blocks merges only), and [Handover](handover.md#1-checkpoints-and-thresholds) "
        "(`Drain Set` requires Tower to stop launching new Trains).\n"
    ),
    "babbage/docs/handover.md": (
        "## 2. Outgoing Tower\n"
        "1. Record temporary user instructions ([Dispatch Concurrency](dispatch-reference.md#dispatch-concurrency)).\n"
        "## 4. Incoming Tower\n"
        "1. Apply `User Decisions`, including the concurrency override.\n"
    ),
    "babbage/docs/pr-ops.md": (
        "## 4. Global Brake and Stop\n"
        "- **PR-only Brake.** Block merges only (dispatch boundaries unchanged). Mark every open batch PR braked.\n"
    ),
}
if check_dispatch_concurrency_contract(concurrency_ok_fixture):
    errors.append("dispatch-concurrency self-check rejected compliant alternate phrasing")
for label, rel, old, new in (
    ("missing default 3 in SKILL.md", "babbage/SKILL.md", "up to 3", "up to 1"),
    ("leaked Drain Set in SKILL.md", "babbage/SKILL.md", "user-overridable;", "user-overridable (`Drain Set`);"),
    ("single-launch turn end in SKILL.md", "babbage/SKILL.md", "After filling open slots", "After launching one Train"),
    ("unarchived slot count regression", "babbage/docs/dispatch-reference.md", "Count Trains currently executing (`Running`)", "Count unarchived in-flight Trains"),
    ("missing slot refill", "babbage/docs/dispatch-reference.md", "Automatically refill freed slots", "Schedule next wave"),
    ("missing no-wave-wait", "babbage/docs/dispatch-reference.md", "do not wait for the entire current wave to clear", "wait for the wave"),
    ("duplicated collision list", "babbage/docs/dispatch-reference.md", "collision checks.", "collision checks (`Investigation Scope`)."),
    ("copied handover threshold", "babbage/docs/dispatch-reference.md", "`Drain Set`", "`Drain Set` (`itemCount >= 450`)"),
    ("missing outgoing override pointer", "babbage/docs/handover.md", "(dispatch-reference.md#dispatch-concurrency)", "(dispatch-reference.md)"),
    ("missing incoming override restore", "babbage/docs/handover.md", "Apply `User Decisions`, including the concurrency override", "Restore batch state"),
    ("narrowed dequeued PRs in pr-ops", "babbage/docs/pr-ops.md", "Mark every open batch PR", "Mark dequeued PRs"),
):
    mutated = {**concurrency_ok_fixture, rel: concurrency_ok_fixture[rel].replace(old, new)}
    if mutated[rel] == concurrency_ok_fixture[rel] or not check_dispatch_concurrency_contract(mutated):
        errors.append(f"dispatch-concurrency self-check missed: {label}")

# Real-device web capture contract: single-source rules in viewer.md, synchronized with Ticket drafting and dispatch.
REAL_DEVICE_CAPTURE_CHECKS = (
    (
        "babbage/docs/roles/viewer.md",
        r"(?ms)^## Web Capture Specs\n.*?(?=^## |\Z)",
        (
            r"(?i)full-page web[^.]*real[^.]*device",
            r"(?i)real device model[^.]*standard desktop resolution[^.]*`@<DPR>x`",
            r"(?i)never invent[^.]*non-device[^.]*CSS[^.]*breakpoint",
            r"(?i)(?:host container[^.]*only[^.]*embedded component|only[^.]*embedded component[^.]*host container)",
            r"(?i)`host-container:[^`]*`[^.]*never[^.]*real[^.]*desktop or mobile",
            r"(?i)without a DPR[^.]*`@1x`",
            r"(?i)without an explicit `host-container:`[^.]*DPR[^.]*device emulation[^.]*violation[^.]*silently",
        ),
    ),
    (
        "babbage/docs/roles/viewer.md",
        r"(?ms)^## Report Format\n.*",
        (r"host-container", r"(?i)violations"),
    ),
    (
        "babbage/docs/tickets-reference.md",
        r"(?ms)^## 1\. Draft Structure and Label Binding\n.*?(?=^## |\Z)",
        (
            r"\(roles/viewer\.md#web-capture-specs\)",
            r"(?i)full-page web[^.]*real-device[^.]*`@<DPR>x`",
            r"(?i)never[^.]*invent[^.]*CSS[^.]*breakpoint",
            r"(?i)embedded component[^.]*`host-container:`",
        ),
    ),
    (
        "babbage/docs/dispatch-reference.md",
        r"(?ms)^## Visual Track Guidance\n.*?(?=^## |\Z)",
        (
            r"`Capture Evidence:`",
            r"\(roles/viewer\.md#web-capture-specs\)",
            r"(?i)real-device[^.]*full-page web",
            r"(?i)never[^.]*invent[^.]*non-device[^.]*CSS[^.]*breakpoint",
            r"(?i)`host-container:`[^.]*embedded component",
        ),
    ),
)

def check_real_device_capture_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats in REAL_DEVICE_CAPTURE_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing real-device capture section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: real-device capture contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
    return errs

errors.extend(check_real_device_capture_contract(root_doc_files))
capture_spec_ok_fixture = {
    "babbage/docs/roles/viewer.md": (
        "## Web Capture Specs\n"
        "- Full-page web runs must use real desktop and mobile device specs. Custom devices must specify a real "
        "device model or standard desktop resolution with `@<DPR>x`. Never invent non-device widths or CSS "
        "breakpoint widths as viewports.\n"
        "- Capture at a host container width only for an embedded component with `host-container: T3 card 728px`, "
        "and never pose as a real desktop or mobile viewport.\n"
        "- Complete an old spec without a DPR as `@1x`. Flag an invented width without an explicit `host-container:` "
        "or failed DPR / device emulation as a violation instead of silently accepting it.\n"
        "## Report Format\n"
        "- <page> <viewport or host-container spec>: <path>\n"
        "Spec violations (if any):\n"
    ),
    "babbage/docs/tickets-reference.md": (
        "## 1. Draft Structure and Label Binding\n"
        "- Under [Web Capture Specs](roles/viewer.md#web-capture-specs), full-page web criteria require real-device "
        "specs (default matrix or named device with `@<DPR>x`) and must never invent CSS breakpoint widths; "
        "an embedded component must carry an explicit `host-container:` spec.\n"
    ),
    "babbage/docs/dispatch-reference.md": (
        "## Visual Track Guidance\n"
        "- Fill missing `Capture Evidence:` using [Web Capture Specs](roles/viewer.md#web-capture-specs): "
        "use real-device specs for full-page web pages, never invent non-device or CSS breakpoint widths, and "
        "use `host-container:` labels for any embedded component.\n"
    ),
}
if check_real_device_capture_contract(capture_spec_ok_fixture):
    errors.append("real-device capture self-check rejected compliant alternate phrasing")
for label, rel, old, new in (
    ("viewer missing real-device rule", "babbage/docs/roles/viewer.md", "real desktop and mobile device specs", "any width"),
    ("viewer missing breakpoint ban", "babbage/docs/roles/viewer.md", "Never invent non-device widths or CSS breakpoint widths as viewports.", ""),
    ("viewer missing embedded-only guard", "babbage/docs/roles/viewer.md", "only for an embedded component", "for an embedded component or page"),
    ("viewer missing host-container isolation", "babbage/docs/roles/viewer.md", "`host-container: T3 card 728px`", "`mobile 728×600 @1x`"),
    ("viewer missing @1x compatibility", "babbage/docs/roles/viewer.md", "without a DPR as `@1x`", "by default"),
    ("viewer missing violation reporting", "babbage/docs/roles/viewer.md", "as a violation instead of silently accepting it", "silently"),
    ("tickets-reference missing pointer", "babbage/docs/tickets-reference.md", "(roles/viewer.md#web-capture-specs)", "(roles/viewer.md)"),
    ("tickets-reference missing breakpoint ban", "babbage/docs/tickets-reference.md", "and must never invent CSS breakpoint widths", ""),
    ("tickets-reference missing host-container", "babbage/docs/tickets-reference.md", "`host-container:`", "container"),
    ("dispatch-reference missing breakpoint ban", "babbage/docs/dispatch-reference.md", "never invent non-device or CSS breakpoint widths, ", ""),
    ("dispatch-reference missing host-container", "babbage/docs/dispatch-reference.md", "`host-container:`", "custom"),
):
    mutated = {**capture_spec_ok_fixture, rel: capture_spec_ok_fixture[rel].replace(old, new)}
    if mutated[rel] == capture_spec_ok_fixture[rel] or not check_real_device_capture_contract(mutated):
        errors.append(f"real-device capture self-check missed: {label}")

# Controlled Co-dispatch, 501-1000 discretionary release, and silent De-bundle contracts.
CO_DISPATCH_CHECKS = (
    ("GLOSSARY.md", r"(?ms)^### 任务与调度\n.*?(?=^### |\Z)", (r"\*\*合车\*\* \(`Co-dispatch`\)", r"\*\*解编\*\* \(`De-bundle`\)"), ()),
    ("docs/adr/0019-controlled-co-dispatch-and-de-bundle.md", r"(?ms)^# .*", (r"0014-one-outcome-per-ticket-and-supersede\.md", r"501–1000", r"WARN_500_SPLIT_CHECK", r"解编"), ()),
    ("babbage/SKILL.md", r"(?ms)^### Collision Checks and Batch State\n.*?(?=^## |\Z)", (r"\(docs/dispatch-reference\.md#controlled-co-dispatch\)",), (r"400|Blocked by|blacklist",)),
    ("babbage/SKILL.md", r"(?ms)^## 4\. Train Closeout and Release\n.*?(?=^## |\Z)", (r"\(docs/pr-closeout-exceptions\.md#de-bundle\)",), ()),
    ("babbage/docs/dispatch-reference.md", r"(?ms)^## Controlled Co-dispatch\n.*?(?=^## |\Z)", (
        r"`N = 2`", r"silently fall back", r"same page or component", r"Partial Visual Tickets",
        r"`Investigation Scope`", r"neither Ticket may have a `Blocked by`", r"never read business source code",
        r"non-blacklisted core source file", r"`≤ 350`", r"`≤ 400`",
    ), ()),
    ("babbage/docs/ticket-template.md", r"(?ms)^## Code Train\n.*?(?=^## Read-only Train\b|\Z)", (r"`Tickets:`", r"- Joint Delivery:", r"authorized batch policy"), ()),
    ("babbage/docs/roles/coder.md", r"(?ms)^# Coder Role\n.*?(?=^## |\Z)", (r"`Tickets:` with `- Joint Delivery:`", r"\(coder-exceptions\.md#joint-co-dispatch-execution\)"), ()),
    ("babbage/docs/roles/coder-exceptions.md", r"(?ms)^## Joint Co-dispatch Execution\n.*", (r"`WARN_500_SPLIT_CHECK`", r"OVER_1000_MUST_SPLIT", r"strip every code, test and doc change", r"restart Review at \*\*R1\*\*"), ()),
    ("babbage/docs/roles/reviewer.md", r"(?ms)^## Review Scope and Severity\n.*?(?=^## |\Z)", (r"`Joint Delivery:`", r"never exempting intra-Ticket bundling"), ()),
    ("babbage/docs/roles/reviewer.md", r"(?ms)^## Scoring \(1–10\)\n.*?(?=^## |\Z)", (r"`WARN_500_SPLIT_CHECK`", r"`8/10` `SCORE_CAP`", r"silent De-bundle"), ()),
    ("babbage/docs/pr-budget.md", r"(?ms)^# PR Budget\n.*", (r"discretionary release", r"`standard-dual` passes with both routes `≥ 7/10`", r"triggers silent \[De-bundle\]\(pr-closeout-exceptions\.md#de-bundle\)"), ()),
    ("babbage/docs/pr-ops.md", r"(?ms)^### Ticket Links\n.*?(?=^## |\Z)", (r"one per member Ticket \(`2` unique lines\)",), ()),
    ("babbage/docs/pr-closeout.md", r"(?ms)^## Closeout Checks\n.*?(?=^## |\Z)", (r"`Ticket:` or `Tickets:`", r"Link each member Ticket individually with `link_issue`", r'exact set match `\["<base>",\["Closes #<n1>",\.\.\.\],\|N\|,N\]`'), ()),
    ("babbage/docs/pr-closeout.md", r"(?ms)^## Release\n.*?(?=^## |\Z)", (r"each Ticket with `read_issue`", r"`state\.category`[^.]*`closed` on default or `open` on an Integration Branch", r"\(pr-closeout-exceptions\.md#de-bundle\)"), ()),
    ("babbage/docs/pr-closeout-exceptions.md", r"(?ms)^## De-bundle\n.*?(?=^## |\Z)", (r"if a joint PR already exists, disable auto-merge", r"completely strip every code, test and doc change belonging to `#B`", r"Restart Review at R1", r"if no PR exists yet"), ()),
    ("babbage/docs/handover.md", r"(?ms)^## 2\. Outgoing Tower\n.*?(?=^## |\Z)", (r"`Co-dispatch Overlap`", r"`Member Ticket State`", r"unfinished Supersede or De-bundle steps"), ()),
    ("babbage/docs/handover.md", INCOMING_SEC_RE, (r"transferred Co-dispatch Train", r"`Co-dispatch Overlap`", r"`Member Ticket State`"), ()),
)

def check_co_dispatch_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats, forbid_pats in CO_DISPATCH_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected co-dispatch section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: co-dispatch contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
        errs += [f"{rel}: co-dispatch contract must not match /{pat}/" for pat in forbid_pats if re.search(pat, flat)]
    return errs

co_docs = {
    **root_doc_files,
    "GLOSSARY.md": (root / "GLOSSARY.md").read_text(encoding="utf-8"),
    "docs/adr/0019-controlled-co-dispatch-and-de-bundle.md": (root / "docs/adr/0019-controlled-co-dispatch-and-de-bundle.md").read_text(encoding="utf-8") if (root / "docs/adr/0019-controlled-co-dispatch-and-de-bundle.md").is_file() else "",
}
errors.extend(check_co_dispatch_contract(co_docs))
for label, rel, old, new in (
    ("missing glossary co-dispatch", "GLOSSARY.md", "**合车** (`Co-dispatch`)", "**合车**"),
    ("missing 400 cap", "babbage/docs/dispatch-reference.md", "`≤ 400`", "`≤ 500`"),
    ("missing discretionary release", "babbage/docs/pr-budget.md", "discretionary release", "manual review"),
    ("missing de-bundle code strip", "babbage/docs/pr-closeout-exceptions.md", "completely strip every code, test and doc", "delete Closes #B instead of stripping"),
    ("missing handover overlap", "babbage/docs/handover.md", "`Co-dispatch Overlap`", "`Overlap`"),
):
    mutated = {**co_docs, rel: co_docs[rel].replace(old, new)}
    if mutated[rel] == co_docs[rel] or not check_co_dispatch_contract(mutated):
        errors.append(f"co-dispatch contract self-check missed: {label}")

# T3 native PR/Issue tools, handover batch PR linking, and preserved GitHub/Git fallbacks.
MIGRATED_GH_RE = re.compile(
    r"\bgh\s+(?:issue\s+view|pr\s+create(?!\s+--head\b)|pr\s+merge(?!\s+<URL>\s+--match-head-commit\b))"
)
T3_NATIVE_CHECKS = (
    ("babbage/docs/pr-closeout.md", r"(?ms)^## Closeout Checks\n.*?(?=^## |\Z)", (r"gh pr view <URL> --json baseRefName,body,closingIssuesReferences",), ()),
    ("babbage/docs/pr-closeout.md", r"(?ms)^## Release\n.*?(?=^## |\Z)", (r"repo's agreed merge method via `pull_request_merge`[^.]*`expectedHeadSha`", r"`auto` and `stack` explicitly disabled", r"`gh pr merge <URL> --match-head-commit <sha>`[^.]*merge queue", r"`pull_request_read`[^.]*`isCrossRepository: false`[^.]*`head\.repo\.full_name == base\.repo\.full_name`", r"`read_issue`[^.]*dispatch-reference\.md#ticket-selection-branches"), ()),
    ("babbage/docs/pr-ops.md", r"(?ms)^## 1\. PR Writing, Formal PRs and Public Comments\n.*?(?=^## |\Z)", (r"`pull_request_create`", r"`pull_request_update`", r"`pull_request_list`", r"`pull_request_read`", r"`gh api user -q \.login`", r"`pull_request_respond`.*?`resolved: true`"), ()),
    ("babbage/docs/pr-ops.md", r"(?ms)^## 3\. Remote CI and Recovery\n.*?(?=^## |\Z)", (r"`pull_request_read`", r"`ci_logs`", r"`/check-runs/<id>/annotations`"), ()),
    ("babbage/docs/pr-ops.md", r"(?ms)^## 4\. Global Brake and Stop\n.*", (r"`pull_request_list`", r"disable auto-merge and dequeue[^.]*GitHub CLI/API"), ()),
    ("babbage/docs/pr-ops-branches-recovery.md", r"(?ms)^### Integration Branches\n.*?(?=^### |\Z)", (r"`pull_request_create` only from a thread checked out on the verified Integration Branch", r"`gh pr create --head <integration-branch>"), ()),
    ("babbage/docs/pr-ops-branches-recovery.md", r"(?ms)^## Failures and Exceptions\n.*", (r"`ci_logs`", r"`pull_request_read`", r"`gh api rate_limit`", r"`disable-auto-merge`", r"`git range-diff`"), ()),
    ("babbage/docs/handover.md", INCOMING_SEC_RE, (r"`link_pull_requests`", r"`list_thread_pull_requests`", r"`unlink_pull_request`[^.]*`unlink_pull_requests`[^.]*`unwatch_pull_request`", r"`link_issue`"), ()),
    ("babbage/docs/dispatch-reference.md", r"(?ms)^## Ticket Selection Branches\n.*?(?=^## |\Z)", (r"`commentsTruncated: true`[^.]*`gh api --paginate repos/<owner>/<repo>/issues/<n>/comments`",), ()),
    ("babbage/docs/tickets-reference.md", r"(?ms)^## 2\. GitHub Publishing and Readback\n.*", (r"`create_issue` cannot create or modify labels", r"`dependencies/blocked_by` and `sub_issues`", r"`read_issue`[^.]*dispatch-reference\.md#ticket-selection-branches"), ()),
    ("babbage/docs/pr-closeout-exceptions.md", r"(?ms)^## Supersede\n.*?(?=^## |\Z)", (r"`comment_on_issue`", r"`set_issue_state`[^.]*`closeReason` is `not-planned`", r"`pull_request_update`"), ()),
    ("babbage/docs/outbound.md", r"(?ms)^## Outbound Check\n.*?(?=^## |\Z)", (r"Before every `git push`, `pull_request_create` or `pull_request_update`[^.]*`--diff`",), ()),
    ("babbage/docs/outbound.md", r"(?ms)^### History Scan Reuse\n.*?(?=^## |\Z)", (
        r"only edits existing PR metadata[^.]*exit-`0` history scan[^.]*\(base, head\)[^.]*scanner version and effective source rules",
        r"Always sanitize and scan the exact changed text", r"Tower release each require a fresh history scan",
    ), ()),
    ("babbage/docs/pr-budget.md", r"(?ms)^## Shared Review Trial\n.*?(?=^## |\Z)", (
        r"same repository, `\(base, head\)` and merge-base,[^.]*mode, authorization flags, script version and effective rules",
        r"Coder and Tower still run their own `--mode enforce` checks",
    ), ()),
    ("babbage/docs/pr-takeover.md", r"(?ms)^## Write Authorization\n.*", (r"`pull_request_create` only from a thread checked out", r"`gh pr create --head <branch>", r"`--diff` before edits[^.]*`pull_request_update` \(`state: \"closed\"`"), ()),
    ("babbage/docs/roles/coder.md", r"(?ms)^## Boundaries\n.*?(?=^## |\Z)", (r"`read_issue`[^)]*dispatch-reference\.md#ticket-selection-branches",), ()),
    ("babbage/docs/roles/coder.md", r"(?ms)^### 4\. Collect Evidence, Push and Open a PR\n.*?(?=^### |\Z)", (r"`pull_request_create`", r"`pull_request_update`", r"`pull_request_read`"), ()),
    ("babbage/docs/roles/coder-lightweight-check.md", r"(?ms)^# Same-PR Lightweight Check\n.*", (r"`pull_request_update`", r"`check-outbound\.py --diff`"), ()),
    ("babbage/docs/roles/reviewer.md", r"(?ms)^## Inputs\n.*?(?=^## |\Z)", (r"`read_issue`[^)]*dispatch-reference\.md#ticket-selection-branches",), ()),
    ("babbage/docs/roles/sweeper-execute.md", r"(?ms)^# Sweeper Stage 2.*", (r"`read_issue`", r"`pull_request_create`"), ()),
    ("babbage/docs/roles/sweeper-scan.md", r"(?ms)^## 1\. Low-value Existing Tests\n.*?(?=^## |\Z)", (r"`read_issue`",), ()),
    ("babbage/SKILL.md", r"(?ms)^### Collision Checks and Batch State\n.*?(?=^## |\Z)", (r"`pull_request_list`",), ()),
    ("babbage/SKILL.md", r"(?ms)^## 4\. Train Closeout and Release\n.*?(?=^## |\Z)", (r"`comment_on_issue`",), ()),
    ("babbage-cleanup/SKILL.md", r"(?ms)^## 1\. Set Scope and Protections\n.*?(?=^## |\Z)", (r"`pull_request_list`",), ()),
)

def check_t3_native_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, text in sorted(docs.items()):
        for m in MIGRATED_GH_RE.finditer(text):
            line_no = text.count("\n", 0, m.start()) + 1
            errs.append(f"{rel}:{line_no}: routine CLI `{m[0]}` must use T3 native PR/Issue tool")
    for rel, sec_re, req_pats, forbid_pats in T3_NATIVE_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected T3-native section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: T3-native contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
        errs += [f"{rel}: T3-native contract must not match /{pat}/" for pat in forbid_pats if re.search(pat, flat)]
    return errs

errors.extend(check_t3_native_contract(root_doc_files))
for label, rel, old, new in (
    ("unpinned gh pr merge", "babbage/docs/pr-closeout.md", "`gh pr merge <URL> --match-head-commit <sha>`", "`gh pr merge <URL>`"),
    ("missing isCrossRepository guard", "babbage/docs/pr-closeout.md", "`isCrossRepository: false`", "`pull_request_read`"),
    ("missing auto/stack disable", "babbage/docs/pr-closeout.md", "`auto` and `stack` explicitly disabled", "default options"),
    ("missing pull_request_update diff", "babbage/docs/outbound.md", "or `pull_request_update`", ""),
    ("unchecked edited PR text", "babbage/docs/outbound.md", "Always sanitize and scan the exact changed text", "Reuse the previous text scan"),
    ("trial treated as release enforcement", "babbage/docs/pr-budget.md", "own `--mode enforce` checks", "reuse the trial on release"),
    ("missing batch link_pull_requests", "babbage/docs/handover.md", "`link_pull_requests`", "`link_pull_request`"),
    ("missing commentsTruncated pagination", "babbage/docs/dispatch-reference.md", "`commentsTruncated: true`", "`comments`"),
    ("routine gh pr create", "babbage/docs/outbound.md", "`pull_request_create`", "`gh pr create`"),
    ("stray gh issue view", "babbage/docs/roles/reviewer.md", "`read_issue`", "`gh issue view`"),
):
    mutated = {**root_doc_files, rel: root_doc_files[rel].replace(old, new)}
    if mutated[rel] == root_doc_files[rel] or not check_t3_native_contract(mutated):
        errors.append(f"T3-native contract self-check missed: {label}")

# T3 native Viewer preview_* / device_* capture contract and real-device DPR/UA boundary.
VIEWER_NATIVE_CHECKS = (
    (
        "babbage/docs/roles/viewer.md",
        r"(?ms)^## Web Capture Specs\n.*?(?=^## |\Z)",
        (
            r"(?i)`preview_resize`[^.]*CSS[^.]*(?:does not|without)[^.]*DPR[^.]*(?:user agent|\bUA\b)",
            r"(?i)verify actual DPR[^.]*output PNG pixel dimensions",
            r"(?i)dedicated real-device emulation capture channel[^.]*silently downgrading",
        ),
    ),
    (
        "babbage/docs/roles/viewer.md",
        r"(?ms)^## Procedure\n.*?(?=^## |\Z)",
        (
            r"`preview_status`.*?`preview_open\([^)]*environment-port[^)]*\)`.*?`preview_resize`.*?`preview_wait_for`.*?`preview_act`.*?`preview_snapshot\(save: true\)`.*?`screenshotPath`.*?`t3_preview_close`",
            r"(?i)`preview_resize`[^.]*CSS[^.]*DPR or UA.*?dedicated real-device emulation capture channel",
            r"`device_list`.*?`device_open\(hostId, deviceId\)`.*?`agent-device`.*?`device_screenshot`.*?`device_close`",
            r"`<skill-dir>/scripts/stitch-compare\.sh`",
        ),
    ),
    (
        "babbage/docs/pr-takeover.md",
        r"(?ms)^## Three-State Preflight\n.*?(?=^## |\Z)",
        (
            r"\(roles/viewer\.md#procedure\)",
            r"\(roles/viewer\.md#web-capture-specs\)",
            r"`preview_\*`.*?`preview_snapshot\(save: true\)`.*?`t3_preview_close`",
            r"`device_\*`.*?`agent-device`.*?`device_screenshot`",
            r"(?i)`preview_resize`[^.]*DPR/UA[^.]*real-device emulation channel[^.]*\(roles/viewer\.md#web-capture-specs\)",
            r"`<skill-dir>/scripts/stitch-compare\.sh`",
        ),
    ),
)

def check_viewer_native_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats in VIEWER_NATIVE_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected viewer native-tool section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: viewer native-tool contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
    return errs

errors.extend(check_viewer_native_contract(root_doc_files))
for label, rel, old, new in (
    ("viewer missing preview_resize DPR/UA boundary", "babbage/docs/roles/viewer.md", "does not control DPR or", "matches host"),
    ("viewer missing preview_open environment-port", "babbage/docs/roles/viewer.md", '`preview_open(target: { kind: "environment-port", port })`', "`preview_open(url)`"),
    ("viewer missing preview_snapshot save: true", "babbage/docs/roles/viewer.md", "`preview_snapshot(save: true)`", "`preview_snapshot()`"),
    ("viewer missing t3_preview_close", "babbage/docs/roles/viewer.md", "`t3_preview_close`", "closing the tab"),
    ("viewer missing device_* flow", "babbage/docs/roles/viewer.md", "`device_screenshot`", "manual screenshot"),
    ("viewer missing dedicated emulation fallback", "babbage/docs/roles/viewer.md", "dedicated real-device emulation capture channel", "best-effort viewport"),
    ("takeover missing preview_* cleanup", "babbage/docs/pr-takeover.md", "`t3_preview_close`", "closing tabs"),
    ("takeover missing device_* flow", "babbage/docs/pr-takeover.md", "`device_screenshot`", "screenshots"),
    ("takeover missing preview_resize DPR/UA boundary pointer", "babbage/docs/pr-takeover.md", "`preview_resize` DPR/UA boundary", "default viewport"),
):
    mutated = {**root_doc_files, rel: root_doc_files[rel].replace(old, new)}
    if mutated[rel] == root_doc_files[rel] or not check_viewer_native_contract(mutated):
        errors.append(f"viewer native-tool contract self-check missed: {label}")

# T3 native thread diagnostics (clientRequestId, t3_queue, t3_pending_request, t3_worktree_*, t3_thread_search).
T3_THREAD_TOOLS_CHECKS = (
    (
        "babbage/SKILL.md",
        r"(?ms)^## 3\. Dispatch\n.*?(?=^## |\Z)",
        (
            r"\(docs/dispatch-reference\.md#train-launch\)",
            r"\(docs/routing\.md#runtime-provider-failure\)",
        ),
    ),
    (
        "babbage/docs/dispatch-reference.md",
        r"(?ms)^## Train Launch\n.*?(?=^## |\Z)",
        (
            r"ordinary `t3_thread_launch`[^.]*stable `clientRequestId`",
            r"exact request with the same key",
        ),
    ),
    (
        "babbage/docs/roles/coder.md",
        r"(?ms)^## Workflow\n.*?(?=^### |\Z)",
        (r"\(coder-exceptions\.md#single-slot-brief-amendment\)",),
    ),
    (
        "babbage/docs/roles/coder-exceptions.md",
        r"(?ms)^## Single-Slot Brief Amendment\n.*?(?=^## |\Z)",
        (r"\(\.\./routing\.md#runtime-provider-failure\)",),
    ),
    (
        "babbage/docs/handover.md",
        r"(?ms)^## 2\. Outgoing Tower\n.*?(?=^## |\Z)",
        (
            r"`t3_thread_launch`[^.]*stable `clientRequestId`",
            r"(?i)fresh thread.*?never substitute `t3_thread_transfer` \(`fork` or `merge_back`\)[^.]*resource locks, authorizations, PR watches, timers or uncollected reports",
        ),
    ),
    (
        "babbage/docs/handover.md",
        INCOMING_SEC_RE,
        (
            r'`t3_thread_send`[^.]*`mode: "queue"`[^.]*stable `clientRequestId`[^.]*this Tower\'s verified thread ID, generation and the Train thread ID',
            r'(?i)`t3_queue` \(`action: "list"` or `"read"`\) for read-only diagnostics only on this Tower thread and in-flight Train threads\.\s*Do not cancel a queued Train resend',
            r'(?i)`t3_pending_request` \(`action: "list"` or `"read"`\)[^.]*pending user questions only[^.]*approvals are not listed\)\.\s*`action: "respond"` cannot approve permission requests or release work',
        ),
    ),
    (
        "babbage/docs/pr-closeout.md",
        r"(?ms)^## Environment Cleanup\n.*?(?=^## |\Z)",
        (
            r"`t3_worktree_status` and `t3_worktree_list`[^.]*optional discovery aids only[^.]*omit detached worktrees[^.]*primary-root first-entry order nor clean/dirty state",
            r"`git worktree list --porcelain`[^.]*verified deletion[^.]*sole source of truth",
        ),
    ),
    (
        "babbage-setup/SKILL.md",
        r"(?ms)^## 1\. Inspect the current setup\n.*?(?=^## |\Z)",
        (
            r"`t3_worktree_status` / `t3_worktree_list`[^)]*optional discovery[^)]*`git worktree list --porcelain`[^)]*\(\.\./babbage/docs/pr-closeout\.md#environment-cleanup\)",
        ),
    ),
    (
        "babbage-retro/SKILL.md",
        r"(?ms)^## 1\. Set Read-only Scope and Routing\n.*?(?=^## |\Z)",
        (
            r"`t3_thread_search`[^.]*initial lead discovery[^.]*searches active threads only, skips subagent threads and is not exhaustive[^.]*bounded `activity` drill-down and sample verification",
        ),
    ),
)

def check_t3_thread_tools_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats in T3_THREAD_TOOLS_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected T3 thread-tools section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: T3 thread-tools contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
    return errs

errors.extend(check_t3_thread_tools_contract(root_doc_files))
for label, rel, pat, repl in (
    ("ordinary launch missing stable key", "babbage/docs/dispatch-reference.md", r"pass a stable `clientRequestId`", "pass a fresh key"),
    ("Coder missing amendment pointer", "babbage/docs/roles/coder.md", r"\(coder-exceptions\.md#single-slot-brief-amendment\)", "(coder-exceptions.md)"),
    ("handover launch missing clientRequestId", "babbage/docs/handover.md", r"(`t3_thread_launch`[^.]*?)and\s+a\s+stable\s+`clientRequestId`", r"\1"),
    ("handover claim missing clientRequestId", "babbage/docs/handover.md", r'(`mode: "queue"`\s+)and a stable `clientRequestId`', r"\1"),
    ("handover allows t3_thread_transfer", "babbage/docs/handover.md", r"never\s+substitute\s+`t3_thread_transfer`", "or use `t3_thread_transfer`"),
    ("handover missing t3_queue diagnostics", "babbage/docs/handover.md", r'`t3_queue`\s+\(`action:\s+"list"`\s+or\s+`"read"`\)', "`t3_thread_read`"),
    ("handover allows predecessor queue diagnostics", "babbage/docs/handover.md", r"and in-flight Train threads\.", "and in-flight Train threads or predecessor Towers."),
    ("handover missing t3_pending_request no-approval guard", "babbage/docs/handover.md", r"approvals\s+are\s+not\s+listed", "approvals are included"),
    ("handover missing t3_pending_request respond guard", "babbage/docs/handover.md", r'`action:\s+"respond"`\s+cannot\s+approve\s+permission\s+requests\s+or\s+release\s+work', '`action: "respond"` can release work'),
    ("closeout missing worktree discovery boundary", "babbage/docs/pr-closeout.md", r"omit\s+detached\s+worktrees\s+and\s+prove", "list all worktrees and prove"),
    ("closeout missing porcelain sole truth", "babbage/docs/pr-closeout.md", r"as\s+the\s+sole\s+source\s+of\s+truth", "as a fallback"),
    ("setup missing worktree discovery pointer", "babbage-setup/SKILL.md", r"\(\.\./babbage/docs/pr-closeout\.md#environment-cleanup\)", "(../babbage/docs/pr-closeout.md)"),
    ("retro missing t3_thread_search non-exhaustive guard", "babbage-retro/SKILL.md", r"is\s+not\s+exhaustive", "is exhaustive"),
    ("retro missing bounded activity retention", "babbage-retro/SKILL.md", r"bounded\s+`activity`\s+drill-down\s+and\s+sample\s+verification", "full thread reads"),
):
    mutated = {**root_doc_files, rel: re.sub(pat, repl, root_doc_files[rel], count=1)}
    if mutated[rel] == root_doc_files[rel] or not check_t3_thread_tools_contract(mutated):
        errors.append(f"T3 thread-tools contract self-check missed: {label}")

# Optional top-level Train outputSchema / t3_submit_output reporting and compatibility boundaries.
STRUCTURED_OUTPUT_CHECKS = (
    (
        "babbage/docs/roles/common-discipline.md",
        r"(?ms)^## All Trains and Subagents\n.*?(?=^## |\Z)",
        (
            r"(?i)`delegate_task`[^.]*do not currently support `outputSchema`[^.]*plain-text format[^.]*Reviewer, Viewer, Gate Runner",
            r"(?i)Reserve `t3_thread_send`, `t3_submit_output` and `t3_thread_organize` for top-level Trains",
        ),
    ),
    (
        "babbage/docs/roles/common-discipline.md",
        r"(?ms)^### Optional Structured Output\n.*?(?=^#{2,3} |\Z)",
        (
            r"(?i)optional `outputSchema`[^.]*`t3_thread_launch` or `t3_thread_send`[^.]*`t3_thread_wait` \(`threadId`, `runId`, `untilOutput: true`\)",
            r"(?i)earlier run's `outputSchema`[^.]*write[^.]*full local text report in this thread first[^.]*then call `t3_submit_output` \(`json`[^)]*\)[^.]*Queue[^.]*Pull delivery and settle",
            r"(?i)retain full Evidence, Review Tally, Rejection List and verbatim reviewer wording",
            r"(?i)no `outputSchema`[^.]*mixed-generation Trains[^.]*existing text report",
            r"(?i)abnormal stop, freeze or escalation[^.]*never fabricate placeholder completion fields[^.]*submit only if the schema explicitly models that stop state[^.]*skip `t3_submit_output`[^.]*fall back(?:\s+\w+)?\s+to the (?:standard )?text stop report",
            r"(?i)cross-generation handover[^.]*\(\.\./handover\.md#4-incoming-tower\)",
        ),
    ),
    (
        "babbage/docs/roles/coder-closeout.md",
        r"(?ms)^## Closeout Report\n.*",
        (
            r"\(common-discipline\.md#optional-structured-output\)",
            r"(?i)`outputSchema`.*?`PR`[^.]*`Head SHA`[^.]*`PR Budget`[^.]*review scores/verdicts[^.]*`Visible Change`[^.]*`t3_submit_output`",
            r"(?i)complete `Evidence`, `Review Tally \(R1\)`, `Rejection List` and verbatim reviewer wording",
        ),
    ),
    (
        "babbage/docs/roles/sweeper-execute.md",
        r"(?ms)^# Sweeper Stage 2.*",
        (
            r"\(common-discipline\.md#top-level-trains\)",
            r"\(common-discipline\.md#optional-structured-output\)",
            r"(?i)`outputSchema`.*?`PR`.*?`head SHA`.*?`Gate`.*?`Added lines`.*?`Not deleted`.*?`t3_submit_output`",
        ),
    ),
    (
        "babbage/docs/roles/runner.md",
        r"(?ms)^## Reporting and Settle Handoff\n.*",
        (
            r"\(common-discipline\.md#optional-structured-output\)",
            r"(?i)`outputSchema`.*?`Run ID`.*?`Executed SHA`.*?`Status`.*?`Resource Release`.*?`Artifacts`.*?`t3_submit_output`",
        ),
    ),
    (
        "babbage/docs/roles/explorer.md",
        r"(?ms)^## Report Format\n.*",
        (
            r"\(common-discipline\.md#optional-structured-output\)",
            r"(?i)standalone Read-only Train[^.]*`outputSchema`.*?question-answer summary.*?`t3_submit_output`[^.]*full cited text report",
            r"(?i)delegated Explorer \(`delegate_task`\) does not use `outputSchema` or `t3_submit_output`",
        ),
    ),
    (
        "babbage/docs/handover.md",
        INCOMING_SEC_RE,
        (
            r"(?i)`t3_submit_output` never automatically notifies or wakes the incoming Tower\. Handover delivery[^.]*`Queue` resends[^.]*`Pull Reports` reads \(`t3_thread_read`\)",
            r"(?i)structured readback and plain-text fallback[^.]*`outputSchema`[^.]*\(roles/common-discipline\.md#optional-structured-output\)",
        ),
    ),
)

def check_structured_output_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats in STRUCTURED_OUTPUT_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected structured-output section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: structured-output contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
    return errs

errors.extend(check_structured_output_contract(root_doc_files))
for label, rel, pat, repl in (
    ("common-discipline allows delegate_task outputSchema", "babbage/docs/roles/common-discipline.md", r"do\s+not\s+currently\s+support\s+`outputSchema`", "support `outputSchema`"),
    ("common-discipline missing untilOutput wait", "babbage/docs/roles/common-discipline.md", r",\s*`untilOutput:\s+true`", ""),
    ("common-discipline drops local-report-first order", "babbage/docs/roles/common-discipline.md", r"write\s+the\s+role's\s+full\s+local\s+text\s+report\s+in\s+this\s+thread\s+first,\s+then\s+call", "finalize facts and call"),
    ("common-discipline drops verbatim reviewer wording", "babbage/docs/roles/common-discipline.md", r"and\s+verbatim\s+reviewer\s+wording", ""),
    ("common-discipline drops stop-state schema condition", "babbage/docs/roles/common-discipline.md", r"submit\s+only\s+if\s+the\s+schema\s+explicitly\s+models\s+that\s+stop\s+state;\s*", ""),
    ("common-discipline allows fabricated stop fields", "babbage/docs/roles/common-discipline.md", r"never\s+fabricate\s+placeholder\s+completion\s+fields", "fill placeholder fields"),
    ("coder-closeout missing structured output pointer", "babbage/docs/roles/coder-closeout.md", r"\(common-discipline\.md#optional-structured-output\)", "(common-discipline.md)"),
    ("sweeper missing structured output pointer", "babbage/docs/roles/sweeper-execute.md", r"\(common-discipline\.md#optional-structured-output\)", "(common-discipline.md)"),
    ("runner missing structured output pointer", "babbage/docs/roles/runner.md", r"\(common-discipline\.md#optional-structured-output\)", "(common-discipline.md)"),
    ("explorer allows delegated outputSchema", "babbage/docs/roles/explorer.md", r"does\s+not\s+use\s+`outputSchema`\s+or\s+`t3_submit_output`", "uses `t3_submit_output`"),
    ("handover claims auto-notification", "babbage/docs/handover.md", r"never\s+automatically\s+notifies\s+or\s+wakes\s+the\s+incoming\s+Tower", "automatically wakes the incoming Tower"),
    ("handover missing structured output pointer", "babbage/docs/handover.md", r"\(roles/common-discipline\.md#optional-structured-output\)", "(roles/common-discipline.md)"),
):
    mutated = {**root_doc_files, rel: re.sub(pat, repl, root_doc_files[rel], count=1)}
    if mutated[rel] == root_doc_files[rel] or not check_structured_output_contract(mutated):
        errors.append(f"structured-output contract self-check missed: {label}")

# Private Train closeout report, <=25-line Tower summary pointer, <=12-line delta update, and Review Tally (R1).
CLOSEOUT_POINTER_CHECKS = (
    (
        "babbage/docs/roles/coder-closeout.md",
        r"(?ms)^## Closeout Report\n.*?(?=^## |\Z)",
        (
            r"`\[Closeout Report\] <full Head SHA> #<seq>`",
            r"(?i)Never leak private report content[^.]*into the PR body or public comments",
            r"≤ 25`-line",
            r"Report Locator: <Train threadId> marker \[Closeout Report\] <full Head SHA> #<seq>",
            r"(?i)exempt from the 25-line cap",
            r"VERDICT=PASS SCORE_CAP=10/10 code_budget=<n> non_lock=<n>",
            r"(?i)exit code is `0`, `VERDICT=PASS`, no `WARN=` field appears, no exemption flag[^.]*`non_lock <= 1000`",
            r"(?i)`code_budget`.*?`code_add`.*?`code_del >= 4 \* code_add`.*?`code_add \+ code_del`",
            r"(?i)any `WARN=` such as `WARN=WARN_TEST_QUOTA`[^.]*full script output line",
            r"(?i)Omit empty default items \(`Visible Change: none`, empty `Screenshots`, empty `Rejection List`",
            r"Review Tally \(R1\): - <reviewer model>:",
            r"(?i)R2 or `R2-closeout`[^.]*`R2 New Findings:`[^.]*never mix them into `Review Tally \(R1\):`",
        ),
    ),
    (
        "babbage/docs/roles/coder-closeout.md",
        r"(?ms)^## Delta Update\n.*?(?=^## |\Z)",
        (
            r"≤ 12`-line delta update",
            r"git range-diff <old-base>\.\.<old-head> <new-base>\.\.<new-head>",
            r"Reviewed Anchor SHA ancestry and cumulative diff checks",
            r"\[Delta Update\] <full Head SHA> #<seq>",
            r"carried forward from <anchor>: <count> views",
            r"Baseline Locator: <Train threadId> marker \[Closeout Report\] <baseline full Head SHA> #<base-seq>",
            r"via \[Delta Update\]",
            r"(?i)Never recopy historical review rounds, unchanged viewports or raw PR budget strings",
        ),
    ),
    (
        "babbage/docs/roles/coder-closeout.md",
        r"(?ms)^## Readback Lookup\n.*",
        (
            r'`t3_thread_read` \(`view: "messages"`, `limit: 5`\)[^.]*`beforePosition`',
            r"`itemId`/`textOffset`",
            r"latest `\[Closeout Report\] <full Head SHA> #<seq>`[^.]*`PR` URL and full `Head SHA` match the target head \(live PR head for Tower release, or the shard's recorded head SHA for retrospectives\)",
            r"current `\[Delta Update\] <full Head SHA> #<seq>` by `PR` URL and target `Head SHA`[^.]*`via \[Delta Update\]`[^.]*`Baseline Locator`[^.]*own marker, `PR` URL and recorded SHA",
            r"queues `\[Report Request\]` and holds release; retrospectives apply the unmarked-report fallback.*?before marking that sample unavailable",
        ),
    ),
    (
        "babbage/docs/roles/coder-lightweight-check.md",
        r"(?ms)^# Same-PR Lightweight Check\n.*",
        (
            r"\[Delta Update\]\(coder-closeout\.md#delta-update\)",
            r"`Lightweight Check \(anchor <SHA>\): <command> → pass`",
        ),
    ),
    (
        "babbage/docs/pr-closeout.md",
        r"(?ms)^- \*\*Code Train report readback\.\*\*.*?(?=\n- |\n## |\Z)",
        (
            r"(?i)Routine green releases may use the compact summary or delta update.*?independent budget, outbound and CI checks",
            r"Code Train `Pull Reports`",
            r"visible/visual",
            r"non-`PASS`",
            r"`WARN=`",
            r"`< 8/10`",
            r"rejections?/overrules?",
            r"`partial`",
            r"\[Readback Lookup\]\(roles/coder-closeout\.md#readback-lookup\)",
            r"queue `\[Report Request\]` and hold release",
        ),
    ),
    (
        "babbage/docs/roles/common-discipline.md",
        r"(?ms)^## Top-Level Trains\n.*?(?=^## |\Z)",
        (
            r"(?i)write the role's full report in this thread[^.]*routine Code Train closeouts and delta updates follow \[Coder Closeout\]\(coder-closeout\.md#closeout-report\)",
            r"(?i)resend the last unacknowledged Tower notice verbatim",
        ),
    ),
    (
        "babbage/docs/handover.md",
        INCOMING_SEC_RE,
        (
            r"Resend your last unacknowledged Tower notice \(compact summary, delta update, or full stop/role report\) verbatim\.",
            r"Pull reports for `Pull Reports` Trains with `t3_thread_read` on their Train threads, matching each Train's role format \(applying \[Closeout Checks\]\(pr-closeout\.md#closeout-checks\) for Code Train locator lookup\)",
        ),
    ),
    (
        "babbage/docs/retro-reference.md",
        r"(?ms)^### Sample Shards\b.*?(?=^### |\Z)",
        (
            r"in its \*\*Train thread\*\* via \[Readback Lookup\]\(roles/coder-closeout\.md#readback-lookup\) against the shard's recorded head SHA",
            r"(?i)legacy unmarked full reports in the Train thread \(`PR:` \+ `Head SHA:` \+ `Review Tally:`\) on an exact PR and Head SHA match",
            r"(?i)mark that sample as unavailable",
            r"(?i)legacy `Review Tally` and `Review Tally \(R1\)` without double-counting the same report, keeping R2 new findings separate",
        ),
    ),
)

def check_closeout_pointer_contract(docs: dict[str, str]) -> list[str]:
    errs: list[str] = []
    for rel, sec_re, req_pats in CLOSEOUT_POINTER_CHECKS:
        sec_m = re.search(sec_re, docs.get(rel, ""))
        if not sec_m:
            errs.append(f"{rel}: missing expected closeout-pointer section")
            continue
        flat = " ".join(sec_m[0].split())
        errs += [f"{rel}: closeout-pointer contract missing /{pat}/" for pat in req_pats if not re.search(pat, flat)]
    return errs

errors.extend(check_closeout_pointer_contract(root_doc_files))
for label, rel, pat, repl in (
    ("readback requires live head for retro", "babbage/docs/roles/coder-closeout.md", r"target head \(live PR\s+head for Tower release, or the shard's recorded head SHA for retrospectives\)", "live PR head"),
    ("routine PASS drops non_lock<=1000 guard", "babbage/docs/roles/coder-closeout.md", r"and `non_lock <= 1000`", ""),
    ("routine PASS drops deletion-heavy code_budget rule", "babbage/docs/roles/coder-closeout.md", r"`code_del >= 4 \* code_add`", "`code_del > 0`"),
    ("WARN PASS allowed to abbreviate", "babbage/docs/roles/coder-closeout.md", r"no\s+`WARN=` field appears,\s*", ""),
    ("Tower drops WARN readback trigger", "babbage/docs/pr-closeout.md", r"or\s+`WARN=` budgets", "budgets"),
    ("Tower drops Code Train Pull Reports scope", "babbage/docs/pr-closeout.md", r"Code Train `Pull Reports`", "`Pull Reports`"),
    ("Tower drops Report Request hold", "babbage/docs/pr-closeout.md", r"queue\s+`\[Report Request\]`\s+and\s+hold\s+release", "proceed with summary"),
    ("readback drops beforePosition paging", "babbage/docs/roles/coder-closeout.md", r",\s*paging older with `beforePosition`", ""),
    ("delta chain drops own-SHA verification", "babbage/docs/roles/coder-closeout.md", r"against its own marker, `PR` URL and\s+recorded SHA", "against the live SHA"),
    ("delta drops baseline locator", "babbage/docs/roles/coder-closeout.md", r"Baseline Locator: <Train threadId> marker \[Closeout Report\] <baseline full Head SHA> #<base-seq>", "Baseline: prior PR"),
    ("delta drops four-endpoint range-diff", "babbage/docs/roles/coder-closeout.md", r"git range-diff <old-base>\.\.<old-head> <new-base>\.\.<new-head>", "git diff"),
    ("Review Tally drops R1 qualifier", "babbage/docs/roles/coder-closeout.md", r"Review Tally \(R1\):\n- <reviewer model>:", "Review Tally:\n- <reviewer model>:"),
    ("Review Tally mixes R2 findings", "babbage/docs/roles/coder-closeout.md", r"never mix them into `Review Tally \(R1\):`", "merge them into `Review Tally (R1):`"),
    ("retro drops legacy unmarked report compat", "babbage/docs/retro-reference.md", r"legacy unmarked full reports in the\s+Train thread", "marked reports in the Train thread"),
    ("retro drops dual-format dedup", "babbage/docs/retro-reference.md", r"without double-counting the same report", "counting each mention"),
    ("handover forces non-Code Pull Reports into locator", "babbage/docs/handover.md", r"for Code Train locator lookup", "for all Trains"),
    ("handover resends full report", "babbage/docs/handover.md", r"Tower notice \(compact summary, delta update, or full stop/role report\)", "stop or completion report"),
):
    mutated = {**root_doc_files, rel: re.sub(pat, repl, root_doc_files[rel], count=1)}
    if mutated[rel] == root_doc_files[rel] or not check_closeout_pointer_contract(mutated):
        errors.append(f"closeout-pointer contract self-check missed: {label}")

# Core entry docs obey a non-increasing char-count ratchet: min(static ceiling, git-base len(text)).
ENTRY_CHAR_CAPS: dict[str, int] = {
    "babbage/SKILL.md": 11498,
    "babbage-setup/SKILL.md": 4243,
    "babbage-tickets/SKILL.md": 4426,
    "babbage-cleanup/SKILL.md": 5899,
    "babbage-retro/SKILL.md": 4382,
    "babbage/docs/roles/coder.md": 6120,
    "babbage/docs/roles/common-discipline.md": 3771,
    "babbage/docs/handover.md": 12535,
    "babbage/docs/pr-ops.md": 9328,
    "babbage/docs/pr-closeout.md": 9846,
}
if "babbage/docs/roles/coder-closeout.md" in ENTRY_CHAR_CAPS:
    errors.append("babbage/docs/roles/coder-closeout.md is an on-demand doc and must not have a static ENTRY_CHAR_CAPS ceiling")

def _git_rev_commit(repo: pathlib.Path, env: dict[str, str], rev: str) -> str | None:
    proc = subprocess.run(
        ["git", "-C", str(repo), "rev-parse", "--verify", "--quiet", f"{rev}^{{commit}}"],
        env=env, capture_output=True, text=True,
    )
    return proc.stdout.strip() if proc.returncode == 0 and proc.stdout.strip() else None

def resolve_ratchet_base(repo: pathlib.Path, env: dict[str, str]) -> tuple[str | None, str | None, str | None]:
    override = env.get("BABBAGE_RATCHET_BASE", "").strip()
    gh_base = env.get("GITHUB_BASE_REF", "").strip()
    top = subprocess.run(
        ["git", "-C", str(repo), "rev-parse", "--show-toplevel"],
        env=env, capture_output=True, text=True,
    )
    in_git = top.returncode == 0 and bool(top.stdout.strip()) and pathlib.Path(top.stdout.strip()).resolve() == repo.resolve()
    if not in_git:
        if override:
            return None, None, f"entry-doc ratchet: BABBAGE_RATCHET_BASE={override!r} requires a Git repository"
        return None, None, None
    if gh_base:
        sha = _git_rev_commit(repo, env, f"refs/remotes/origin/{gh_base}")
        if sha:
            return sha, f"origin/{gh_base}", None
        return None, None, (
            f"entry-doc ratchet: GITHUB_BASE_REF={gh_base!r} is set but origin/{gh_base} is missing "
            "(fetch the PR base ref before running check.sh)"
        )
    if override:
        sha = _git_rev_commit(repo, env, override)
        if not sha:
            return None, None, f"entry-doc ratchet: BABBAGE_RATCHET_BASE={override!r} does not resolve to a commit"
        return sha, override, None
    sym = subprocess.run(
        ["git", "-C", str(repo), "symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"],
        env=env, capture_output=True, text=True,
    )
    if sym.returncode == 0 and sym.stdout.strip():
        sym_ref = sym.stdout.strip()
        sha = _git_rev_commit(repo, env, sym_ref)
        if sha:
            return sha, sym_ref.removeprefix("refs/remotes/"), None
    sha = _git_rev_commit(repo, env, "refs/remotes/origin/main")
    if sha:
        return sha, "origin/main", None
    return None, None, None

def check_entry_char_ratchet(
    repo: pathlib.Path,
    env: dict[str, str],
    caps: dict[str, int] = ENTRY_CHAR_CAPS,
) -> list[str]:
    errs: list[str] = []
    base_sha, base_label, base_err = resolve_ratchet_base(repo, env)
    if base_err:
        errs.append(base_err)
    for rel, static_cap in caps.items():
        file_path = repo / rel
        if not file_path.is_file():
            errs.append(f"{rel}: missing controlled entry doc")
            continue
        cur_len = len(file_path.read_text(encoding="utf-8"))
        base_len: int | None = None
        if base_sha is not None:
            blob = subprocess.run(
                ["git", "-C", str(repo), "cat-file", "blob", f"{base_sha}:{rel}"],
                env=env, capture_output=True, text=True, encoding="utf-8",
            )
            if blob.returncode == 0:
                base_len = len(blob.stdout)
        if base_len is not None:
            effective_cap = min(static_cap, base_len)
            cap_source = f"static={static_cap}, {base_label}={base_len}"
        else:
            effective_cap = static_cap
            cap_source = f"static={static_cap}, {'absent in ' + base_label if base_label else 'no git base'}"
        if cur_len > effective_cap:
            errs.append(
                f"{rel}: char count {cur_len} exceeds effective cap {effective_cap} ({cap_source}); "
                "entry docs must not grow — move low-frequency details to on-demand reference docs"
            )
    return errs

with tempfile.TemporaryDirectory() as td:
    tmp = pathlib.Path(td).resolve()
    git_vars = set(subprocess.check_output(["git", "rev-parse", "--local-env-vars"], text=True).split())
    ratchet_env = {k: v for k, v in os.environ.items() if k not in git_vars and k not in {"GITHUB_BASE_REF", "BABBAGE_RATCHET_BASE"}}

    def _expect_ratchet(label: str, target: pathlib.Path, env: dict[str, str], caps: dict[str, int], ok: bool, tokens: tuple[str, ...] = ()) -> None:
        got = check_entry_char_ratchet(target, env, caps)
        joined = "\n".join(got)
        if (not got) != ok or any(tok not in joined for tok in tokens):
            errors.append(f"entry-doc ratchet self-check '{label}' unexpected: {got}")

    # No-history fallback: plain exported directory and git-archive initial commit without remote refs.
    export_td = tmp / "export"
    export_td.mkdir()
    (export_td / "entry.md").write_text("x" * 20, encoding="utf-8")
    _expect_ratchet("export static equal", export_td, ratchet_env, {"entry.md": 20}, True)
    (export_td / "entry.md").write_text("x" * 21, encoding="utf-8")
    _expect_ratchet("export static over", export_td, ratchet_env, {"entry.md": 20}, False, ("entry.md", "21", "effective cap 20", "no git base", "reference docs"))

    repo_td = tmp / "repo"
    repo_td.mkdir()
    entry_file = repo_td / "entry.md"
    ident = ("-c", "user.email=test@example.com", "-c", "user.name=Test")
    _rgit = lambda *args: subprocess.check_output(["git", "-C", str(repo_td), *ident, *args], env=ratchet_env, text=True).strip()

    _rgit("init", "-q")
    entry_file.write_text("x" * 20, encoding="utf-8")
    _rgit("add", "entry.md")
    _rgit("commit", "-q", "-m", "initial")
    c1 = _rgit("rev-parse", "HEAD")

    _expect_ratchet("no-remote static equal", repo_td, ratchet_env, {"entry.md": 20}, True)
    entry_file.write_text("x" * 21, encoding="utf-8")
    _expect_ratchet("no-remote static over", repo_td, ratchet_env, {"entry.md": 20}, False, ("entry.md", "21", "effective cap 20", "no git base", "reference docs"))
    entry_file.write_text("x" * 20, encoding="utf-8")

    # Git-base ratchet: equal passes, shorter passes, +1 after shorter merge fails even when static cap is raised.
    _rgit("update-ref", "refs/remotes/origin/main", c1)
    _rgit("symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/main")
    _expect_ratchet("equal to base", repo_td, ratchet_env, {"entry.md": 20}, True)

    entry_file.write_text("x" * 15, encoding="utf-8")
    _rgit("commit", "-q", "-am", "shorten")
    c2 = _rgit("rev-parse", "HEAD")
    _expect_ratchet("shorter than base", repo_td, ratchet_env, {"entry.md": 20}, True)

    _rgit("update-ref", "refs/remotes/origin/main", c2)
    _expect_ratchet("equal to shorter base", repo_td, ratchet_env, {"entry.md": 20}, True)
    entry_file.write_text("x" * 16, encoding="utf-8")
    _expect_ratchet("plus-one after shorter merge", repo_td, ratchet_env, {"entry.md": 20}, False, ("entry.md", "16", "effective cap 15", "origin/main=15", "reference docs"))
    _expect_ratchet("same PR raises static cap", repo_td, ratchet_env, {"entry.md": 999}, False, ("entry.md", "16", "effective cap 15", "static=999", "origin/main=15", "reference docs"))

    # Precedence: GITHUB_BASE_REF > BABBAGE_RATCHET_BASE > origin/<default-branch>, and missing explicit refs fail.
    _rgit("update-ref", "refs/remotes/origin/main", c1)
    _rgit("update-ref", "refs/remotes/origin/release", c2)
    _expect_ratchet(
        "GITHUB_BASE_REF overrides BABBAGE_RATCHET_BASE and origin/HEAD",
        repo_td,
        {**ratchet_env, "GITHUB_BASE_REF": "release", "BABBAGE_RATCHET_BASE": c1},
        {"entry.md": 999},
        False,
        ("effective cap 15", "origin/release=15"),
    )
    _expect_ratchet(
        "BABBAGE_RATCHET_BASE overrides origin/HEAD",
        repo_td,
        {**ratchet_env, "BABBAGE_RATCHET_BASE": c2},
        {"entry.md": 999},
        False,
        ("effective cap 15", f"{c2}=15"),
    )
    _expect_ratchet("missing GITHUB_BASE_REF remote fails", repo_td, {**ratchet_env, "GITHUB_BASE_REF": "missing"}, {"entry.md": 999}, False, ("GITHUB_BASE_REF", "origin/missing"))
    _expect_ratchet("invalid BABBAGE_RATCHET_BASE fails", repo_td, {**ratchet_env, "BABBAGE_RATCHET_BASE": "no-such-commit"}, {"entry.md": 999}, False, ("BABBAGE_RATCHET_BASE", "no-such-commit"))

errors.extend(check_entry_char_ratchet(root, dict(os.environ)))

if errors:
    for err in errors:
        print(f"FAIL: {err}", file=sys.stderr)
    sys.exit(1)

print(f"Checked {len(md_files)} markdown files, {checked_refs} internal path refs")
print("\n".join(size_summary))
print("ALL CHECKS PASSED")
PY
