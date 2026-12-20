"""Portable CLI contracts. Run with Python 3.12+ and Git on PATH."""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from functools import cache
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

if __package__:
    from .runtime_fixtures import TmpGit, clean_git_env, _code_brief, handover_state
else:
    from runtime_fixtures import TmpGit, clean_git_env, _code_brief, handover_state

SCRIPTS = Path(__file__).resolve().parents[1] / "babbage/scripts"


class StitchTests(unittest.TestCase):
    script = SCRIPTS / "stitch-compare.py"

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.before, self.after, self.out = (Path(temp.name) / d for d in ("before", "after", "out"))
        self.before.mkdir()
        self.after.mkdir()

    def stitch(self, *args, error=None):
        p = subprocess.run([sys.executable, "-I", "-S", "-X", "utf8", self.script, *args],
                           env=dict(os.environ, PATH=""), capture_output=True, encoding="utf-8")
        self.assertEqual(p.returncode, 1 if error else 0, p.stderr)
        if error:
            self.assertIn(error, p.stderr)
        return p.stdout

    @staticmethod
    def png(path, color, row, width=2, height=1, *, palette=b"", trns=b"", depth=8, interlace=0):
        def chunk(tag, data):
            return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
        header = struct.pack(">IIBBBBB", width, height, depth, color, 0, 0, interlace)
        chunks = [(b"IHDR", header), (b"PLTE", palette), (b"tRNS", trns),
                  (b"IDAT", zlib.compress((b"\0" + row) * height))]
        path.write_bytes(b"\x89PNG\r\n\x1a\n" + b"".join(chunk(t, d) for t, d in chunks if d) + chunk(b"IEND", b""))

    def test_colors_and_layout(self):
        left, right = self.before / "left.png", self.after / "right.png"
        rgb = b"abcdef"
        rgba = b"abc\x80def\xff"
        self.png(right, 6, rgba, height=2)
        for color, row, options, expected in (
            (0, b"ab", {}, b"aaa\xffbbb\xff"),
            (0, b"ab", dict(trns=b"\0b"), b"aaa\xffbbb\0"),
            (2, rgb, {}, b"abc\xffdef\xff"),
            (2, rgb, dict(trns=b"\0a\0b\0c"), b"abc\0def\xff"),
            (3, b"\1\0", dict(palette=rgb, trns=b"\x80"), b"def\xffabc\x80"),
            (4, b"a\0b\x40", {}, b"aaa\0bbb\x40"),
        ):
            with self.subTest(color=color, options=options):
                self.png(left, color, row, **options)
                self.stitch(left, right, self.out)
                data = self.out.read_bytes()
                self.assertEqual(struct.unpack(">IIBB", data[16:26]), (16, 38, 8, 6))
                pos, compressed = 8, bytearray()
                while pos < len(data):
                    size, tag = struct.unpack_from(">I4s", data, pos)
                    if tag == b"IDAT":
                        compressed.extend(data[pos + 8:pos + 8 + size])
                    pos += size + 12
                scan = zlib.decompress(compressed)
                body = 36 * (1 + 16 * 4)
                self.assertEqual(scan[body:body + 9], b"\0" + expected)
                self.assertEqual(scan[-8:], rgba)
        self.stitch(left, right, right, error="Output path must differ")

    def test_hardlink_output(self):
        left, right = self.before / "left.png", self.after / "right.png"
        self.png(left, 0, b"ab")
        self.png(right, 0, b"cd")
        for src in (left, right):
            original = src.read_bytes()
            os.link(src, self.out)
            self.stitch(left, right, self.out, error="Output path must differ")
            self.assertEqual(src.read_bytes(), original)
            self.out.unlink()

    def test_rejected_formats(self):
        image = self.before / "sample.png"
        for row, options, error in ((b"abcd", dict(depth=16), "depth=16"), (b"a\0b", dict(interlace=1), "interlace=1")):
            self.png(image, 0, row, **options)
            self.stitch(image, image, self.out, error=error)
            self.assertFalse(self.out.exists())

    def test_directory(self):
        if os.name == "posix":
            self.assertTrue(os.access(self.script, os.X_OK))
        sizes = {"desktop.png": ((1920, 1080), (3864, 1140)), "mobile.png": ((1206, 2622), (2427, 2690))}
        for directory in (self.before, self.after):
            for name, ((w, h), _) in sizes.items():
                self.png(directory / name, 6, b"abc\xff" * w, w, h)
        self.png(self.before / "old.png", 0, b"ab")
        self.png(self.after / "new.png", 0, b"cd")
        self.stitch("--dir", self.out, self.after, self.before, error="must exist")
        self.stitch("--dir", self.before, self.after, self.before, error="out_dir must differ")
        output = self.stitch("--dir", self.before, self.after, self.out)
        self.assertIn("ONLY_BEFORE old.png", output)
        self.assertIn("ONLY_AFTER new.png", output)
        self.assertEqual({p.name for p in self.out.iterdir()}, set(sizes))
        for name, (_, size) in sizes.items():
            self.assertIn(f"STITCHED {name}", output)
            self.assertEqual(struct.unpack(">II", (self.out / name).read_bytes()[16:24]), size)


class RuntimeTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.env = clean_git_env(extra={"XDG_CONFIG_HOME": temp.name, "PYTHONUTF8": "1"})
        self.repo = TmpGit(Path(temp.name) / "repo", self.env)
        self.repo.git("config", "core.autocrlf", "false")
        self.repo.git("config", "core.filemode", "false")
        self.base = self.repo.commit("base", {"src/ui/a": "keep\ndrop\n", "src/b": b"\x00bin", "src/empty": ""})

    def check(self, script, *args, text="", rc=0, expected="PASS"):
        p = subprocess.run([sys.executable, "-B", SCRIPTS / f"check-{script}.py", *args],
                           cwd=self.repo.path, input=text.encode(), env=self.env, capture_output=True)
        output = (p.stdout + p.stderr).decode()
        self.assertEqual(p.returncode, rc, output)
        self.assertIn(expected, output)
        return output

    def budget(self, label, base, head, rc, tokens, flags=("--mode", "enforce"), forbid=(), endswith=""):
        with self.subTest(label=label):
            out = self.check("pr-budget", "--repo", ".", *flags, base, head, rc=rc,
                             expected="error:" if rc in (64, 65) else "VERDICT=")
            for token in tokens:
                self.assertIn(token, out)
            for token in forbid:
                self.assertNotIn(token, out)
            self.assertTrue(out.rstrip().endswith(endswith), out)

    def test_budget_categories(self):
        commit, git = self.repo.commit, self.repo.git
        commit("c1", {"src/app.ts": "export const x = 2;\nexport const y = 3;\n", "tests/contract.test.ts": "assert(x === 2);\n" * 10, "pnpm-lock.yaml": "lock: true\n" * 1500})
        self.budget("c1-pass", self.base, "HEAD", 0, ("VERDICT=PASS ", " lock=1500 "))

        # Rust lexical #[cfg(test)] (comment/string/const) + UTF-8 path + rename + nested #![cfg(test)] union + interHunkContext=6
        c2_sha = commit("c2", {
            "tests/中文用例.test.ts": "assert(1 === 1);\n" * 15,
            "src/lib.rs": "// #[cfg(test)] comment\npub fn prod_fn() -> &'static str { \"}\" }\n#[cfg(test)]\nconst SEED: i32 = 7;\npub fn prod2() -> i32 { 42 }\n#[cfg(test)]\nfn helper() {\n    let _s = \"}\";\n" + ("    assert_eq!(2, 2);\n" * 138) + "}\n",
        })
        self.budget("c2-trial", self.base, "HEAD", 0, ("VERDICT=TEST_BLOAT_CHECK ", " inline_test_add=144 ", " test_add=169 "), ("--mode", "trial"))
        self.budget("c2-enforce", self.base, "HEAD", 2, ("VERDICT=TEST_BLOAT_CHECK ",))
        git("mv", "src/lib.rs", "src/renamed_lib.rs")
        commit("c2b-rename", {"src/renamed_lib.rs": (self.repo.path / "src/renamed_lib.rs").read_text(encoding="utf-8") + "pub fn extra() -> i32 { 1 }\n"})
        self.budget("c2b-rename", c2_sha, "HEAD", 0, ("VERDICT=PASS ", " code_add=1 ", " inline_test_add=0 "))
        c2c_sha = commit("c2c-inner", {
            "src/inline_inner.rs": ("pub fn p() -> i32 { 1 }\n" * 121) + "mod tests {\n    #![cfg(test)]\n    #[cfg(test)]\n    mod fixture {\n" + ("        pub const K: i32 = 1;\n" * 60) + "    }\n    #[test]\n    fn ok() { assert_eq!(fixture::K, 1); }\n}\n",
        }, rm=("tests", "src/renamed_lib.rs"))
        self.budget("c2c-union", c2_sha, "HEAD", 0, ("VERDICT=PASS ", " code_add=121 ", " inline_test_add=68 "))
        git("config", "diff.interHunkContext", "6")
        commit("c2d-ih", {"src/inline_inner.rs": ("pub fn p() -> i32 { 1 }\n" * 120) + "pub fn p2() -> i32 { 2 }\nmod tests {\n    #![cfg(test)]\n" + ("    #[test] fn t() { assert_eq!(1, 1); }\n" * 60) + "}\n"})
        self.budget("c2d-interhunk", c2c_sha, "HEAD", 0, ("VERDICT=PASS ", " code_add=1 ", " test_add=60 "))

    def test_budget_assets_and_tests(self):
        commit = self.repo.commit
        commit("c3", {"presets/items.json": '{"k":1}\n' * 500, "LICENSE-GPL-3.0.txt": "GNU GPL v3\n" * 650})
        self.budget("c3-asset-green", self.base, "HEAD", 0, ("VERDICT=PASS SCORE_CAP=10/10 ", " asset_data=1150 "))
        commit("c3b", {"presets/more.json": '{"k":2}\n' * 400})
        self.budget("c3b-asset-orange", self.base, "HEAD", 1, ("VERDICT=AUDIT_LARGE_TOWER_REVIEW SCORE_CAP=10/10 ", " asset_data=1550 ", " BLOCKS=AUDIT_LARGE_TOWER_REVIEW "))
        c4_sha = commit("c4", {"src/license.ts": "export const c = true;\n" * 650, "data.csv": "a,b\n" * 400}, rm=("presets", "LICENSE-GPL-3.0.txt"))
        self.budget("c4-license-ts-yellow", self.base, "HEAD", 0, ("VERDICT=AUDIT_ELASTIC_500_1500 SCORE_CAP=10/10 ", " code_add=650 ", " asset_data=400 "))
        c4b_sha = commit("c4b-giant-test", {"tests/giant_suite.py": "def test_x(): assert True\n" * 1501})
        self.budget("c4b-giant-test-orange", c4_sha, "HEAD", 1, ("VERDICT=AUDIT_LARGE_TOWER_REVIEW SCORE_CAP=10/10 ", " BLOCKS=AUDIT_LARGE_TOWER_REVIEW "), ("--mode", "enforce", "--allow-tests"))
        commit("c4c-trim-test", {"tests/giant_suite.py": "def test_keep(): assert True\n"})
        self.budget("c4c-trim-test", c4b_sha, "HEAD", 0, ("VERDICT=PASS SCORE_CAP=10/10 ", " test_budget=1 "))

    def test_budget_renames(self):
        commit, git = self.repo.commit, self.repo.git
        seed = commit("r0", {
            "src/move_code.ts": "export const k = 1;\n" * 1600,
            "src/move_rust.rs": ("pub fn f() -> i32 { 1 }\n" * 300) + "#[cfg(test)]\nmod t {\n" + ("    #[test] fn a() {}\n" * 300) + "}\n",
            "tests/move_test.test.ts": "assert(true);\n" * 500,
        })
        (self.repo.path / "src/moved").mkdir(parents=True, exist_ok=True)
        (self.repo.path / "tests/moved").mkdir(parents=True, exist_ok=True)
        git("mv", "src/move_code.ts", "src/moved/move_code.ts")
        git("mv", "src/move_rust.rs", "src/moved/move_rust.rs")
        git("mv", "tests/move_test.test.ts", "tests/moved/move_test.test.ts")
        pure = commit("r1-pure", {})
        self.budget("pure-renames-zero", seed, pure, 0,
                    ("VERDICT=PASS SCORE_CAP=10/10 ", " non_lock=0 ", " code_budget=0 test_budget=0 ", " code_files=0 test_files=0 "))
        git("mv", "src/moved/move_code.ts", "tests/moved/from_code.test.ts")
        moved_test = (self.repo.path / "tests/moved/from_code.test.ts").read_text(encoding="utf-8") + "assert(1);\n"
        git("mv", "src/moved/move_rust.rs", "src/moved/edited_rust.rs")
        edited_rust = (self.repo.path / "src/moved/edited_rust.rs").read_text(encoding="utf-8").replace(
            "pub fn f() -> i32 { 1 }\n", "pub fn f() -> i32 { 2 }\n", 1
        ).replace("    #[test] fn a() {}\n", "    #[test] fn a() { assert!(true); }\n", 1)
        commit("r2-mod-rename", {"tests/moved/from_code.test.ts": moved_test, "src/moved/edited_rust.rs": edited_rust})
        self.budget("modified-renames", pure, "HEAD", 0,
                    ("VERDICT=PASS SCORE_CAP=10/10 ", " code_add=1 code_del=1 test_add=2 test_del=1 inline_test_add=1 ",
                     " code_files=1 test_files=1 "))

    def test_budget_file_count(self):
        commit, wide_base = self.repo.commit, self.base
        commit("c6-wide", {f"src/wide/m{i:02}.ts": "export const w = 1;\n" * (20 if i == 0 else 16) for i in range(16)})
        self.budget("c6-wide-pass", wide_base, "HEAD", 0, ("VERDICT=PASS ", "SCORE_CAP=10/10 ", " code_add=260 ", " code_files=16 "))
        commit("c6-500", {"src/wide/big.ts": "export const b = 1;\n" * 240})
        self.budget("c6-at-500", wide_base, "HEAD", 0, ("VERDICT=PASS ", "SCORE_CAP=10/10 ", " code_add=500 "), forbid=("WARN=",))
        commit("c6-big", {"src/wide/big.ts": "export const b = 1;\n" * 241})
        self.budget("c6-over-500", wide_base, "HEAD", 0, ("VERDICT=AUDIT_ELASTIC_500_1500 SCORE_CAP=10/10 ", " code_add=501 "), forbid=("WARN=", "8/10", "6/10"),)

    def test_budget_merge_base(self):
        commit, git = self.repo.commit, self.repo.git
        mb_sha = commit("c7-mb", {"src/div.ts": "export const a = 1;\n", "src/div.rs": "pub fn f() -> i32 { 1 }\n#[cfg(test)]\nmod t { #[test] fn ok() {} }\n"})
        mb_short = git("rev-parse", "--short", mb_sha)
        git("checkout", "-q", "-b", "div-base", mb_sha)
        commit("c7-base-adv", {
            "src/base_only.ts": "export const b = 1;\n" * 1050,
            "src/div.rs": "pub fn f() -> i32 { 1 }\n#[cfg(test)]\nmod t {\n" + ("    #[test] fn extra() {}\n" * 150) + "}\n",
        })
        git("checkout", "-q", "-b", "div-train", mb_sha)
        commit("c7-train-ts", {"src/div.ts": "export const a = 1;\nexport const c = 2;\n"})
        self.budget("c7-diverged-pass", "div-base", "div-train", 0, ("VERDICT=PASS ", " non_lock=1 ", " code_add=1 ", " code_del=0 "), endswith=f" merge_base={mb_short}")
        self.budget("c7-diverged-closeout", "div-base", "div-train", 0, ("VERDICT=PASS_INTEGRATION_CLOSEOUT ", " non_lock=1 "), ("--mode", "enforce", "--integration-closeout"), endswith=f" merge_base={mb_short}")
        commit("c7-train-rs", {"src/div.rs": "pub fn f() -> i32 { 1 }\npub fn g() -> i32 { 2 }\n#[cfg(test)]\nmod t { #[test] fn ok() {} }\n"})
        self.budget("c7-diverged-rs", "div-base", "div-train", 0, ("VERDICT=PASS ", " code_add=2 ", " test_add=0 "), endswith=f" merge_base={mb_short}")

        self.budget("c7-invalid-ref", "no-such-ref", "div-train", 65, (), forbid=("VERDICT",))
        git("checkout", "-q", "--orphan", "orphan-br")
        git("rm", "-rf", "-q", ".")
        commit("c7-orphan", {"orphan.txt": "alone\n"})
        self.budget("c7-no-mb", "div-base", "orphan-br", 65, (), forbid=("VERDICT",))

        git("checkout", "-q", "-b", "cc-a", mb_sha)
        cc_a1 = commit("c7-cc-a1", {"cc_a.txt": "a\n"})
        git("checkout", "-q", "-b", "cc-b", mb_sha)
        cc_b1 = commit("c7-cc-b1", {"cc_b.txt": "b\n"})
        git("checkout", "-q", "cc-a")
        git("merge", "--no-ff", "-q", "-m", "merge b1", cc_b1)
        git("checkout", "-q", "cc-b")
        git("merge", "--no-ff", "-q", "-m", "merge a1", cc_a1)
        self.budget("c7-multi-mb", "cc-a", "cc-b", 65, (), forbid=("VERDICT",))
        cc_a1_short = git("rev-parse", "--short", cc_a1)
        self.budget("c7-explicit-base", cc_a1, "cc-b", 0, ("VERDICT=PASS ",), endswith=f" merge_base={cc_a1_short}")

    def test_budget_rewrites(self):
        for add, delete, budget in [(0, 1600, 0), (250, 999, 999), (250, 1000, 250), (251, 1600, 1600),
                                    (600, 450, 600), (500, 501, 501), (1500, 1200, 1500)]:
            base = self.repo.commit("old", {"src/a": "old\n" * delete})
            head = self.repo.commit("rewrite", {"src/a": "new\n" * add})
            verdict = "AUDIT_LARGE_TOWER_REVIEW" if budget > 1500 else "AUDIT_ELASTIC_500_1500" if budget > 500 else "PASS"
            self.budget((add, delete), base, head, 1 if budget > 1500 else 0,
                        (f"VERDICT={verdict} SCORE_CAP=10/10 ", f" non_lock={add + delete} code_add={add} code_del={delete} ", f" code_budget={budget} "))
        paths = ("tests/a", "a.csv", "a.snap")
        base = self.repo.commit("seed", {path: "old\n" * 1200 for path in paths})
        for add, counts in [(0, (0, 0, 0)), (50, (50, 50, 50)), (51, (51, 1251, 1251)), (120, (120, 1320, 1320)), (121, (1200, 1321, 1321))]:
            self.repo.commit("replace", {path: "new\n" * add for path in paths})
            self.budget(add, base, "HEAD", 0, (f" test_budget={counts[0]} asset_budget={counts[1]} snapshot_budget={counts[2]} ",), ("--mode", "trial"))
        # Net-growth precondition: large additions block, equal/shrinking rewrites and pure deletions pass.
        tbase = self.repo.commit("t-seed", {"tests/r": "old\n" * 450})
        for label, add, exp_b, exp_rc, exp_v, exp_cap in (
            ("test-pure-del", 0, 0, 0, "PASS", 10),
            ("test-shrink-rewrite", 400, 450, 0, "PASS", 10),
            ("test-equal-rewrite", 450, 450, 0, "PASS", 10),
            ("test-net-growth-bloat", 451, 451, 2, "TEST_BLOAT_CHECK", 5),
        ):
            thead = self.repo.commit(label, {"tests/r": "new\n" * add})
            self.budget(label, tbase, thead, exp_rc,
                        (f"VERDICT={exp_v} SCORE_CAP={exp_cap}/10 ", f" test_add={add} test_del=450 ", f" test_budget={exp_b} "),
                        forbid=("WARN=",))

    def test_budget_thresholds(self):
        ok, yellow, orange = ("PASS", 10, 0), ("AUDIT_ELASTIC_500_1500", 10, 0), ("AUDIT_LARGE_TOWER_REVIEW", 10, 1)
        bloat, rust, warn, quota = ("TEST_BLOAT_CHECK", 5, 2), ("RUST_CFG_PARSE_CHECK", 7, 1), ("PASS", 8, 0), "WARN_TEST_QUOTA"
        @cache
        def diff(code, tests, assets, uncertain):
            return self.repo.commit("budget", {"src/q": "c\n" * code, "tests/q": "t\n" * tests, "q.csv": "a\n" * assets,
                                               "src/q.rs": "#[cfg(test)]\nmod unclosed {\n" if uncertain else ""})

        def case(code, tests, result, flags=(), warning=None, assets=0, uncertain=False, blocks=None):
            label = f"{code}/{tests}/{assets}/{uncertain} {flags}"
            head = diff(code, tests, assets, uncertain)
            verdict, cap, rc = result
            tokens = [f"VERDICT={verdict} SCORE_CAP={cap}/10 "]
            if warning:
                tokens.append(f" WARN={warning} ")
            if blocks:
                tokens.append(f" BLOCKS={blocks} ")
            if not uncertain:
                tokens.extend((f" code_budget={code} ", f" hw_b={code + tests} eff_non_lock={code + tests + assets} "))
            self.budget(label, self.base, head, rc, tokens, ("--mode", "enforce", *flags), () if warning else ("WARN=",))

        for tests, result in [(200, ok), (201, warn), (350, warn), (351, bloat)]:
            case(250, tests, result, (), quota if result == warn else None)
        for code in (0, 40):
            for tests, result in [(80, ok), (81, warn), (150, warn), (151, bloat)]:
                case(code, tests, result, (), quota if result == warn else None)
        case(41, 82, ok)
        case(51, 153, warn, (), quota)
        for code, result in [(20, ok), (500, ok), (501, yellow), (1000, yellow), (1500, yellow), (1501, orange), (1600, orange)]:
            case(code, 0, result, blocks="AUDIT_LARGE_TOWER_REVIEW" if result == orange else None)
        case(400, 0, ok, assets=1100)
        case(400, 0, orange, assets=1101, blocks="AUDIT_LARGE_TOWER_REVIEW")
        case(501, 0, yellow, assets=999)
        case(501, 0, orange, assets=1000, blocks="AUDIT_LARGE_TOWER_REVIEW")
        case(501, 201, ("AUDIT_ELASTIC_500_1500", 8, 0), (), quota)
        case(501, 351, bloat, blocks="TEST_BLOAT_CHECK")
        case(1501, 201, ("AUDIT_LARGE_TOWER_REVIEW", 8, 1), (), quota, blocks="AUDIT_LARGE_TOWER_REVIEW")
        case(1501, 351, bloat, blocks="TEST_BLOAT_CHECK,AUDIT_LARGE_TOWER_REVIEW")
        case(1501, 0, rust, uncertain=True, blocks="RUST_CFG_PARSE_CHECK,AUDIT_LARGE_TOWER_REVIEW")
        case(0, 1500, ok, ("--allow-tests",))
        case(0, 1501, orange, ("--allow-tests",), blocks="AUDIT_LARGE_TOWER_REVIEW")
        case(1600, 0, ("PASS_INTEGRATION_CLOSEOUT", 10, 0), ("--integration-closeout",))
        for flags in [("--integration",), ("--allow-migration",), ("--confirm-necessary",)]:
            self.budget(flags, self.base, "HEAD", 64, (), flags, ("VERDICT=",))

    def test_code_gate_and_environment(self):
        args = ("brief", "--repo", ".", "--base", "HEAD")
        brief = _code_brief(scope="- Allowed Files: src/\n- Required Reads: none")
        env = "## Environment\n- Worktree Dependencies: read-only link from approved vendor cache\n"
        no_runner = brief.split("- Gate Runner:")[0]
        direct = no_runner.replace("## Gates", "## Gates\n- Direct Final Gate: loopback")
        for body in (brief, direct, brief + env, direct + env, direct.replace("loopback", "docker"),
                     direct.replace("loopback", "local-cache")):
            self.check(*args, text=body)
        for body, error in (
            (no_runner + env, "required item '- Gate Runner:'"),
            (direct.replace("loopback", "yes"), "invalid '- Direct Final Gate:'"),
            (direct.replace("loopback", "loopback\n  extra"), "invalid '- Direct Final Gate:'"),
            (brief.replace("## Gates", "## Gates\n- Direct Final Gate: docker"), "conflicts"),
            (brief + "## Environment\n", "required item '- Worktree Dependencies:'"),
            (brief + env + env, "duplicate section"),
        ):
            self.check(*args, text=body, rc=1, expected=error)

    def test_installed_baseline(self):
        repo = self.repo
        skill = repo.path / "babbage"
        repo.commit("install", {"babbage/SKILL.md": "entry", "babbage/.gitignore": "*.old\n"})
        upstream = repo.path.parent / "remote.git"
        repo.git("clone", "-q", "--bare", ".", str(upstream))
        repo.git("--git-dir", str(upstream), "update-ref", "refs/remotes/origin/HEAD", "HEAD")
        repo.git("remote", "add", "origin", str(upstream))
        installed = skill
        if os.name != "nt":
            installed = repo.path.parent / "installed"
            installed.symlink_to(skill, target_is_directory=True)
            self.check("baseline", skill)
        self.check("baseline", installed)
        for filename, error in (("retired.old", "extra files"), ("untracked", "dirty"), ("SKILL.md", "dirty")):
            (skill / filename).write_bytes(b"changed")
            self.check("baseline", installed, rc=1, expected=error)
            (skill / filename).unlink()
        repo.git("restore", "babbage/SKILL.md")
        repo.commit("advance", {"babbage/new": "new"})
        self.check("baseline", installed, rc=1, expected="local HEAD")
        repo.git("remote", "remove", "origin")
        self.check("baseline", installed, rc=2, expected="baseline unverified")
        if installed != skill:
            skill.rename(repo.path / "moved")
            self.check("baseline", installed, rc=2, expected="baseline unverified")

        sha256_repo = TmpGit(repo.path.parent / "sha256-repo", self.env)
        shutil.rmtree(sha256_repo.path / ".git")
        sha256_repo.git("init", "-q", "--object-format=sha256")
        sha256_repo.commit("install", {"babbage/SKILL.md": "entry\n"})
        sha256_upstream = repo.path.parent / "sha256-remote.git"
        sha256_repo.git("clone", "-q", "--bare", ".", str(sha256_upstream))
        sha256_repo.git("remote", "add", "origin", str(sha256_upstream))
        self.check("baseline", sha256_repo.path / "babbage")
        sha256_copied = repo.path.parent / "sha256-copied" / "babbage"
        shutil.copytree(sha256_repo.path / "babbage", sha256_copied)
        self.check("baseline", sha256_repo.path / "babbage", "--write-manifest", sha256_copied)
        self.check("baseline", sha256_copied, expected="matches upstream")

    def test_copied_baseline_manifest(self):
        repo = self.repo
        skill = repo.path / "babbage"
        head = repo.commit("install", {
            "babbage/SKILL.md": "entry\n",
            "babbage/scripts/helper.py": "print('ok')\n",
            "babbage/docs/中文.md": "说明\n",
            "babbage/.gitignore": "*.old\n",
        })
        upstream = repo.path.parent / "remote.git"
        repo.git("clone", "-q", "--bare", ".", str(upstream))
        repo.git("--git-dir", str(upstream), "update-ref", "refs/remotes/origin/HEAD", "HEAD")
        repo.git("remote", "add", "origin", "../remote.git")

        self.check("baseline", skill, "--write-manifest", skill, rc=2, expected="Git repository")
        self.assertFalse((skill / ".baseline.json").exists())
        if os.name != "nt":
            git_link = repo.path.parent / "git-link"
            git_link.symlink_to(skill, target_is_directory=True)
            self.check("baseline", skill, "--write-manifest", git_link, rc=2, expected="Git repository")
            self.assertFalse((skill / ".baseline.json").exists())
        other_repo = TmpGit(repo.path.parent / "other-repo", self.env)
        other_dir = other_repo.path / "babbage"
        shutil.copytree(skill, other_dir)
        self.check("baseline", skill, "--write-manifest", other_dir, rc=2, expected="Git repository")
        self.assertFalse((other_dir / ".baseline.json").exists())

        copied = repo.path.parent / "copied" / "babbage"
        shutil.copytree(skill, copied)
        self.check("baseline", copied, rc=2, expected="missing baseline manifest")

        self.check("baseline", skill, "--write-manifest", copied)
        self.assertFalse((skill / ".baseline.json").exists())
        manifest_path = copied / ".baseline.json"
        manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        self.assertEqual(manifest["upstream_url"], str(upstream.resolve()))
        self.assertEqual(manifest["commit"], head)
        self.assertEqual(set(manifest["files"]), {"SKILL.md", "scripts/helper.py", "docs/中文.md", ".gitignore"})
        self.assertEqual(manifest["files"]["SKILL.md"], hashlib.sha256((skill / "SKILL.md").read_bytes()).hexdigest())
        self.check("baseline", copied, expected="matches upstream")
        if os.name != "nt":
            copied_link = repo.path.parent / "copied-link"
            copied_link.symlink_to(copied, target_is_directory=True)
            self.check("baseline", copied_link, expected="matches upstream")
        self.check("baseline", skill, "--write-manifest", copied)

        (copied / "SKILL.md").write_text("tampered\n", encoding="utf-8")
        self.check("baseline", copied, rc=1, expected="modified file")
        (copied / "SKILL.md").write_bytes((skill / "SKILL.md").read_bytes())

        (copied / "scripts/helper.py").unlink()
        self.check("baseline", copied, rc=1, expected="missing files")
        (copied / "scripts/helper.py").write_bytes((skill / "scripts/helper.py").read_bytes())

        for extra_rel in ("extra.txt", "docs/.baseline.json"):
            extra_file = copied / extra_rel
            extra_file.write_text("junk", encoding="utf-8")
            self.check("baseline", copied, rc=1, expected="extra files")
            extra_file.unlink()

        if os.name != "nt":
            rogue_link = copied / "rogue-link"
            rogue_link.symlink_to(copied / "SKILL.md")
            self.check("baseline", copied, rc=1, expected="symlink")
            rogue_link.unlink()

        valid_manifest = manifest_path.read_bytes()
        for bad_text in (
            "{not-json",
            json.dumps({**manifest, "commit": "short"}),
            json.dumps({**manifest, "upstream_url": "--upload-pack=evil"}),
            json.dumps({**manifest, "files": {**manifest["files"], "../escape": "0" * 64}}),
            json.dumps({**manifest, "files": {**manifest["files"], ".baseline.json": "0" * 64}}),
        ):
            manifest_path.write_text(bad_text, encoding="utf-8")
            self.check("baseline", copied, rc=2, expected="baseline unverified")
        manifest_path.write_bytes(valid_manifest)
        self.check("baseline", copied)

        repo.commit("advance", {"babbage/new.md": "v2\n"})
        repo.git("push", "-q", "origin", "HEAD")
        self.check("baseline", copied, rc=1, expected="manifest commit")
        self.check("baseline", skill, "--write-manifest", copied, rc=1, expected="missing files")

        upstream.rename(repo.path.parent / "remote-offline.git")
        self.check("baseline", copied, rc=2, expected="baseline unverified")
        (copied / "SKILL.md").write_text("tampered-offline\n", encoding="utf-8")
        self.check("baseline", copied, rc=1, expected="modified file")

    def test_migration_brief_removed(self):
        args = ("brief", "--repo", ".", "--base", "HEAD")
        body = _code_brief(header_extra="- Migration Authorization: allowed\n", scope="- Allowed Files: src/\n- Required Reads: none")
        self.check(*args, text=body, rc=1, expected="unexpected item '- Migration Authorization:'")

    def test_utf8_output(self):
        self.env["PYTHONIOENCODING"] = "cp1252"
        self.check("brief", "--repo", ".", "--base", "HEAD", text=self.brief("缺失.py"), rc=1, expected="缺失.py")
        self.repo.commit("edit", {"中文.py": "pass"})
        self.check("scope", "--allow", "src", self.base, rc=1, expected="OUT_OF_SCOPE: 中文.py")
        self.check("outbound", text=r"路径 C:\work\file", rc=1, expected="路径 [masked]")
        self.check("baseline", "不存在", rc=2, expected="不存在")
        self.check("pr-budget", "--mode", "错误", self.base, rc=64, expected="错误")
        self.check("closeout", "--ticket", "错误", rc=64, expected="错误")
        image = self.repo.path / "图.png"
        StitchTests.png(image, 0, b"ab")
        for script, args, data, name in (
            ("stitch-compare", [image, image], b"", "对比.png"),
            ("render-card", ["--out"], b'{"kind":"board"}', "卡片.html"),
        ):
            out = self.repo.path / name
            proc = subprocess.run([sys.executable, "-B", SCRIPTS / f"{script}.py", *args, out],
                                  env=self.env, input=data, capture_output=True)
            self.assertEqual(proc.returncode, 0, proc.stderr)
            self.assertEqual(proc.stdout.decode().strip(), str(out.resolve()))
            self.assertTrue(out.is_file())

    def test_outbound(self):
        self.env.update(USERPROFILE=r"E:\Profiles\Dev One", USERNAME="WinTester")
        temp = r"AppData\Local/Temp"
        docs = f"{temp} or {temp}/<segment>"
        self.check("outbound", text=docs)
        paths = [r"d:\USERS/WinTester\hidden", r"e:/profiles\Dev One/hidden", r"C:\\Users\\WinTester\\hidden",
                 rf"D:\Users\Other/{temp}\hidden file", r"F:\scratch\hidden"]
        for path in paths:
            category = "temp-path:" if "AppData" in path else "home-path:"
            out = self.check("outbound", text=f'"{path}"', rc=1, expected=category)
            self.assertIn("[masked]", out)
            self.assertNotIn("hidden", out)
        out = self.check("outbound", text="Path " + paths[1], rc=1, expected="FAIL: 1 hit(s)")
        self.assertNotIn("hidden", out)
        clean = self.repo.commit("samples", {"examples": docs + "\n" + paths[-1] + "\n" + r"c:\Users\example/project"})
        self.check("outbound", "--diff", self.base, clean)
        self.env["HOME"] = self.env["USERPROFILE"]
        compare = r"Compare C:\Users\example\project with " + paths[-2].split()[0]
        self.repo.commit("local", {"config": "\n".join([*(f'"{p}"' for p in paths[:-1]), compare])})
        out = self.check("outbound", "--diff", clean, rc=1, expected="temp-path:config:4:")
        self.assertIn(r"Compare C:\Users\example\project with [masked]", out)
        self.assertEqual(out.count("home-path:"), 3, out)
        for n in range(1, 4): self.assertIn(f"home-path:config:{n}:", out)
        for raw in ("hidden", "Dev One", "WinTester", "Other"): self.assertNotIn(raw, out)

    def test_unquoted_windows_suffix(self):
        self.env["USERNAME"] = "WinTester"
        text = "\n".join([r"Path C:\Users\WinTester\My Work\private.txt",
                          r"Temp D:\AppData\Local" + r"\Temp\file name.log " + "gh" + "p_example"])
        self.repo.commit("paths", {"config": text})
        for args, stdin in (((), text), (("--diff", self.base), "")):
            out = self.check("outbound", *args, text=stdin, rc=1, expected="Path [masked]")
            self.assertIn("Temp [masked]", out)
            self.assertIn("token:", out)
            self.assertNotIn("private.txt", out)
            self.assertNotIn("name.log", out)

    def brief(self, path, skill="/opt/babbage"):
        body = _code_brief(scope=f"- Allowed Files: {path}\n- Required Reads: none")
        return body.replace("/opt/babbage/docs/roles/", skill + "\\docs/roles\\").replace("/opt/babbage", skill.replace("\\", "/"))

    def test_path_rules(self):
        self.repo.commit("edit", {"src/ui/a": "keep\n"})
        for skill in (r"C:\Tools/babbage", r"\\host\share/babbage"):
            self.check("brief", "--repo", ".", "--base", "HEAD", text=self.brief(r"src\ui/a", skill))
        for bad in (r"C:\Tools/x", r"\\host\share/x", r"src\..\src/ui/a", r"./C:foo", r"src/ui/..\ui"):
            self.check("brief", "--repo", ".", "--base", "HEAD", text=self.brief(bad), rc=1, expected="forbidden" if ".." not in bad else "traversal")
            self.check("scope", "--allow", bad, self.base, rc=64, expected="invalid --allow")
        for bad in (r"C:relative", r"D:\a/..\b", r"\\host\share\..\bad"):
            self.check("brief", "--repo", ".", "--base", "HEAD", text=self.brief("src", bad), rc=1, expected="absolute")
        self.check("scope", "--allow", r"src\ui/a", self.base)
        self.check("scope", "--allow", "src", "--exclude", r"src\ui/a", self.base, rc=1, expected="EXCLUDED:")

    @unittest.skipUnless(os.name == "posix", "literal backslashes require POSIX filenames")
    def test_literal(self):
        literal = r"src\notes"
        self.check("brief", "--repo", ".", "--base", self.base, text=self.brief("new: " + literal))
        self.repo.commit("literal", {literal: "root file"})
        self.check("brief", "--repo", ".", "--base", "HEAD", text=self.brief(literal))
        self.check("scope", "--allow", literal, self.base)
        self.check("scope", "--allow", "src", self.base, rc=1, expected="OUT_OF_SCOPE: " + literal)
        self.check("scope", "--allow", literal, "--exclude", literal, self.base, rc=1, expected="EXCLUDED:")

    @unittest.skipUnless(os.name == "posix", "literal backslashes require POSIX filenames")
    def test_literal_cannot_redirect_allow(self):
        literal = r"src\module"
        base = self.repo.commit("module", {"src/module": "original"})
        self.repo.commit("shadow", {literal: "root file"})
        for path in (literal, "src/module"):
            self.check("brief", "--repo", ".", "--base", base, text=self.brief(path))
            self.check("scope", "--allow", path, base, rc=1, expected="OUT_OF_SCOPE: " + literal)
        self.repo.commit("both", {"src/module": "edit", literal: "edit"})
        self.check("scope", "--allow", literal, "HEAD~1", rc=1, expected="OUT_OF_SCOPE: src/module")
        self.check("scope", "--allow", "src", "--allow", literal, "--exclude", literal, "HEAD~1",
                   rc=1, expected="excluded=2")

    def test_standalone_git_env(self):
        other = TmpGit(self.repo.path.parent / "other", self.env)
        other.commit("base", {"other": "clean"})
        other.commit("small", {"other": "edit"})
        self.repo.commit("target", {"config": "gh" + "p_" + "A1b2C3d4" * 4 + "Zz9Y\n", "big": "x\n" * 1501})
        self.env.update(GIT_DIR=str(other.path / ".git"), GIT_WORK_TREE=str(other.path))
        self.check("pr-budget", "--repo", ".", "--mode", "enforce", "HEAD~1", rc=1, expected="code_add=1502")
        self.check("outbound", "--repo", ".", "--diff", "HEAD~1", rc=1, expected="token:config:")

    def test_co_dispatch_rejected(self):
        self.check("pr-budget", "--co-dispatch", self.base, "HEAD", rc=64, expected="--co-dispatch")
        closeout = ("closeout", "--repo", ".", "--base-name", "main", "--skip-gh", "--reviewed-sha", self.base,
                    "--allow", "src", "--exclude", "none", "--ticket", "1", "--ticket", "2")
        self.check(*closeout, "--co-dispatch", self.base, "HEAD", rc=64, expected="--co-dispatch")
        self.check(*closeout, self.base, "HEAD", rc=64, expected="wrong Ticket count")

    def test_closeout_pr(self):
        head = self.repo.commit("change", {"src/ui/a": "keep\n"})
        url = "https://github.com/org/repo/pull/7"
        # Stub only gh. Run the actual CLI and all three Python gates on every platform.
        runner = """
import os, runpy, subprocess, sys
original = subprocess.check_output
def output(command, **kwargs):
    if command[0] != "gh":
        return original(command, **kwargs)
    assert command == ["gh", "pr", "view", sys.argv[6], "--json", "baseRefName,baseRefOid,headRefOid,body,closingIssuesReferences"]
    return os.environ["PR_DATA"].encode()
subprocess.check_output = output
sys.argv.pop(0)
sys.path.insert(0, os.path.dirname(sys.argv[0]))
runpy.run_path(sys.argv[0], run_name="__main__")
"""
        def check(body, numbers, *flags, rc=0, owner="org", repo=".", base=self.base, tip=head, **fields):
            args = ["--repo", repo, "--base-name", "main", "--pr", url, "--reviewed-sha", tip,
                    "--allow", "src", "--exclude", "none", base, tip]
            refs = [{"number": n, "repository": {"name": "repo", "owner": {"login": owner}}} for n in numbers]
            data = dict(baseRefName="main", baseRefOid=base, headRefOid=tip, body=body, closingIssuesReferences=refs)
            env = dict(self.env, PR_DATA=json.dumps({**data, **fields}))
            proc = subprocess.run([sys.executable, "-B", "-c", runner, SCRIPTS / "check-closeout.py", *args, *flags],
                                  cwd=self.repo.path, capture_output=True, env=env)
            self.assertEqual(proc.returncode, rc, (proc.stdout, proc.stderr))
            if not rc:
                self.assertIn(b"CLOSEOUT PASS", proc.stdout)
            return proc.stdout

        one, two = ("--ticket", "1"), ("--ticket", "2")
        check("Closes #1", [1], *one)
        check("Closes #1", [1], *one, owner="other", rc=1)
        check("Refs #1", [], "--integration-child", *one)
        check("Refs #1\nFixes: org/repo#8", [], "--integration-child", *one, rc=1)
        check("Closes #1\nCloses #2\nCloses #3", [3, 1, 2], "--integration-closeout", *one, *two, "--ticket", "3")
        check("", [], "--deletion-only")
        check("", [], "--ticketless", headRefOid=self.base, rc=1)
        check("", [], "--ticketless", baseRefOid=head, rc=1)
        check("", [], "--ticketless", closingIssuesReferences=None, rc=65)

        self.repo.git("checkout", "-q", "--detach", self.base)
        advanced = self.repo.commit("unrelated", {"other": "new"})
        sweep = ("--deletion-only", "--sweep-base", self.base)
        check("", [], *sweep, base=advanced)
        check("", [], *sweep, base=advanced, baseRefOid=self.base, rc=1)
        check("", [], "--deletion-only", "--sweep-base", head, base=advanced, rc=1)

        self.repo.git("config", "diff.relative", "true")
        large = self.repo.commit("large", {"src/big": "x\n" * 1501})
        self.check("pr-budget", "--repo", "src/ui", "--mode", "enforce", advanced, large,
                   rc=1, expected="code_add=1501")
        out = check("Closes #1", [1], *one, repo="src/ui", base=advanced, tip=large, rc=1)
        self.assertIn(b"code_add=1501", out)

    def test_closeout_local(self):
        args = ("closeout", "--repo", ".", "--base-name", "main", "--skip-gh", "--allow", "src",
                "--exclude", "none", "--ticket", "1")
        head = self.repo.commit("remove", {"src/ui/a": "keep\n"})
        self.check(*args, self.base, head, rc=64, expected="--reviewed-sha")
        def run(*flags, rc=3, expected="DO NOT RELEASE", anchor=head):
            return self.check(*args, "--reviewed-sha", anchor, self.base, "HEAD", *flags, rc=rc, expected=expected)
        run()
        run(anchor=self.base, rc=1, expected="review does not cover")
        run("--exclude", "src/ui", rc=1, expected="EXCLUDED")
        extra = self.repo.commit("copy", {"src/c": "new\n"})
        run("--post-review", "defense", head, extra, "verified", rc=1, expected="NOT_DELETION_ONLY")
        chain = ("--post-review", "defense", self.base, head, "verified",
                 "--post-review", "lightweight", head, extra, "iteration passed")
        run(*chain, anchor=self.base)
        run(*chain, rc=1, expected="invalid review chain")
        run("--post-review", "r2-closeout", head, extra, "approved and rechecked")
        run("--post-review", "unapproved", head, extra, "none", rc=1, expected="unknown post-review")
        for mode in ("--ticketless", "--deletion-only"):
            self.check(*args[:-2], "--reviewed-sha", extra, self.base, extra, mode, "--allow-tests",
                       rc=64, expected="incompatible delivery")
        for removed in ("--allow-migration", "--confirm-necessary"):
            self.check(*args, "--reviewed-sha", extra, self.base, extra, removed, rc=64, expected="usage error")
        for bad_ruling in ("OVER_1000_MUST_SPLIT", "OVER_1000_NECESSITY_CHECK", "AUDIT_ELASTIC_500_1500", "TEST_BLOAT_CHECK"):
            run("--budget-ruling", bad_ruling, self.base, extra, anchor=extra, rc=64, expected="ineligible")
        rust = self.repo.commit("ambiguous", {"src/q.rs": "#[cfg(test)]\nmod unclosed {\n"})
        run("--budget-ruling", "RUST_CFG_PARSE_CHECK", self.base, rust, anchor=rust, expected="Board ruling applied")
        yellow = self.repo.commit("elastic", {"src/big": "x\n" * 1200}, rm=("src/q.rs",))
        run(anchor=yellow, expected="AUDIT_ELASTIC_500_1500")
        ruling = ("--budget-ruling", "AUDIT_LARGE_TOWER_REVIEW", self.base)
        run(*ruling, yellow, anchor=yellow, rc=1, expected="does not match current verdict")
        large = self.repo.commit("oversized", {"src/big": "x\n" * 1600})
        run(anchor=large, rc=1, expected="pr-budget rejected")
        run(*ruling, rust, anchor=large, rc=1, expected="does not cover")
        run(*ruling, large, anchor=large, expected="Board ruling applied")
        run(*ruling, large, "--integration-closeout", anchor=large, rc=64, expected="ineligible")
        mixed = self.repo.commit("quota", {"src/big": "x\n" * 1200, "src/tests/t": "t\n" * 400})
        run(*ruling, mixed, anchor=mixed, rc=1, expected="BLOCKS=TEST_BLOAT_CHECK,AUDIT_LARGE_TOWER_REVIEW")
        rust_rule = ("--budget-ruling", "RUST_CFG_PARSE_CHECK", self.base)
        both = self.repo.commit("compound", {"src/q.rs": "#[cfg(test)]\nmod unclosed {\n", "src/a.snap": "s\n" * 1600},
                                rm=("src/tests/t", "src/big"))
        run(*rust_rule, both, anchor=both, rc=1, expected="pr-budget rejected")
        run(*ruling, both, anchor=both, rc=1, expected="pr-budget rejected")
        run(*rust_rule, rust, *ruling, both, anchor=both, rc=1, expected="does not cover")
        run(*rust_rule, both, *ruling, both, anchor=both, expected="Board ruling applied")
        leak = self.repo.commit("local", {"src/config": "gh" + "p_" + "A1b2C3d4" * 4 + "Zz9Y"})
        run(*ruling, leak, anchor=leak, rc=1, expected="outbound rejected")

    def test_closeout_sync(self):
        old = self.repo.commit("patch", {"src/c": "change\n"})
        self.repo.git("checkout", "-q", "--detach", self.base)
        new = self.repo.commit("advance", {"src/d": "other\n"})
        self.repo.git("cherry-pick", old)
        args = ("closeout", "--repo", ".", "--allow", "src/c", "--exclude", "none", "--base-name", "main",
                "--ticket", "1", "--skip-gh", "--reviewed-sha", old, new, "HEAD", "--post-review", "sync", old)
        bases = f"{self.base}..{new}"
        tip = self.repo.git("rev-parse", "HEAD")
        self.check(*args, tip, bases, rc=3, expected="INCOMPLETE")
        wrong_base = [self.base if arg == new else arg for arg in args]
        self.check(*wrong_base, tip, bases, rc=1, expected="ancestry mismatch")
        changed = self.repo.commit("different", {"src/c": "new\n"})
        self.check(*args, changed, bases, rc=1, expected="range-diff changed")

    def test_deletion_only(self):
        args = ("--allow", "src", "--deletion-only")
        good = self.repo.commit("delete", {"src/ui/a": "keep\n"}, rm=("src/empty",))
        self.check("scope", *args, self.base, good)
        self.check("scope", *args, "--exclude", "src/ui", self.base, good, rc=1, expected="EXCLUDED:")
        for label, files, remove in (("add", {"src/zz": "extra\n", "src/ui/a": "keep\n"}, ()), ("empty", {"src/new": ""}, ()),
                                     ("binary", {"src/b": b"\x00new"}, ()), ("remove binary", {}, ("src/b",)),
                                     ("rename", {}, ()), ("chmod", {}, ()), ("remove", {}, ("src/ui/a",))):
            with self.subTest(label=label):
                self.repo.git("checkout", "-q", "--detach", self.base)
                if label == "rename": self.repo.git("mv", "src/ui/a", "src/moved")
                if label == "chmod": self.repo.git("update-index", "--chmod=+x", "src/ui/a")
                head = self.repo.commit(label, files, rm=remove)
                if label == "remove":
                    self.check("scope", *args, self.base, head)
                else:
                    self.check("scope", *args, self.base, head, rc=1, expected="NOT_DELETION_ONLY")
        self.check("scope", *args, self.base, good)
        self.check("scope", *args, self.base, self.base, rc=1, expected="NOT_DELETION_ONLY")

    def test_deletion_uses_both_endpoints(self):
        advanced = self.repo.commit("base advances", {"src/other": "keep\n"})
        self.repo.git("checkout", "-q", "--detach", self.base)
        head = self.repo.commit("delete", {"src/ui/a": "keep\n"})
        self.check("scope", "--allow", "src/ui", "--deletion-only", advanced, head, rc=1, expected="OUT_OF_SCOPE: src/other")
        self.check("scope", "--allow", "src", "--deletion-only", head, advanced, rc=1, expected="NOT_DELETION_ONLY")


class CooldownTests(unittest.TestCase):
    manual = ("--until", "manual-user-lift")
    status = ("status", "--instances", "a", "b")

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.state = self.root / "状态"
        self.path = self.state / "babbage/cooldowns.json"
        self.env = dict(os.environ, HOME=str(self.root), USERPROFILE=str(self.root),
                        LOCALAPPDATA=str(self.root / "local"), XDG_STATE_HOME=str(self.state))
        for project in ("one", "two"):
            (self.root / project).mkdir()

    def cli(self, args, project="one", rc=0):
        p = subprocess.run([sys.executable, "-B", SCRIPTS / "pool-cooldown.py", *args],
                           cwd=self.root / project, env=self.env, capture_output=True)
        self.assertIn(p.returncode, (rc,) if isinstance(rc, int) else rc, p.stderr)
        if p.returncode:
            self.assertFalse(p.stdout)
            self.assertNotIn(b"Traceback", p.stderr)
            return p.stderr
        return json.loads(p.stdout)

    def record(self, instance, *timing):
        return ("record", "--instance-id", instance, "--model", "m", "--source", "provider",
                "--reason", "quota-exhausted", *timing)

    def test_shared_writers_and_conditional_clear(self):
        record = self.record("a", *self.manual)
        with ThreadPoolExecutor(2) as pool:
            first = pool.submit(self.cli, record)
            self.cli(self.record("b", *self.manual), "two")
            old = first.result()
            rows = self.cli(self.status)
            self.assertEqual(rows["a"], dict(old, status="cooling"))
            self.assertEqual(rows["b"]["until"], "manual-user-lift")
            clear = ("clear", "--instance-id", "a", "--confirmed-by", "provider", "--if-record", old["record_id"])
            racing = pool.submit(self.cli, clear, "two", (0, 1))
            fresh = self.cli(record)
            racing.result()
        self.assertIn(b"stale clear", self.cli(clear, rc=1))
        self.assertEqual(self.cli(self.status, "two")["a"]["record_id"], fresh["record_id"])
        self.cli((*clear[:-1], fresh["record_id"]))
        self.assertEqual(self.cli(self.status)["a"]["status"], "healthy")

    def test_read_only_expiry(self):
        self.assertEqual(self.cli(self.status)["b"]["status"], "healthy")
        self.assertFalse(self.state.exists())
        self.cli(self.record("a", "--reset-at", "2000-01-01T00:00:00Z"))
        delta = timedelta(hours=1, minutes=2, seconds=3)
        start = datetime.now(timezone.utc)
        b = self.cli(self.record("b", "--reset-at", "Resets in 1h2m3s"))
        reset = datetime.fromisoformat(b["reset_at"].replace("Z", "+00:00"))
        self.assertLessEqual(start + delta, reset)
        self.assertLessEqual(reset, datetime.now(timezone.utc) + delta)
        def snapshot():
            return {p.name: (p.read_bytes(), p.stat().st_mtime_ns) for p in self.path.parent.iterdir()}
        before = snapshot()
        self.assertEqual(self.cli(self.status), {"a": {"status": "healthy"}, "b": dict(b, status="cooling")})
        self.assertEqual(self.cli(self.status[:-1]), {"a": {"status": "healthy"}})
        self.assertEqual(snapshot(), before)

    def test_utf8_error(self):
        self.env["PYTHONIOENCODING"] = "cp1252"
        self.assertIn("错误", self.cli(["错误"], rc=2).decode())

    def test_invalid_evidence_and_corruption(self):
        record = self.record("a", *self.manual)
        self.cli((*record[:-3], "429", *self.manual), rc=2)
        self.cli(self.record("a", "--reset-at", "tomorrow"), rc=1)
        self.assertFalse(self.state.exists())
        row = self.cli(record)
        clear = ("clear", "--instance-id", "a", "--confirmed-by", "user", "--if-record", row["record_id"])
        for bad in (b"{", b'{"b": {}}', b'{"a": null, "a": null}'):
            self.path.write_bytes(bad)
            for cmd in (self.status[:-1], record, clear):
                self.cli(cmd, rc=1)
                self.assertEqual(self.path.read_bytes(), bad)


class HandoverTests(unittest.TestCase):
    identity = ("--project-id", "项目", "--batch-id", "batch")
    seal = (*identity, "--generation", "1", "--as-of", "2026-12-08T12:00:00Z", "--launch-id")
    write = ("write", "--input", "-", *seal, "first")

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.env = dict(os.environ, HOME=str(self.root), USERPROFILE=str(self.root), PYTHONIOENCODING="ascii",
                        LOCALAPPDATA=str(self.root / "local"), XDG_STATE_HOME=str(self.root / "状态"))
        self.state = handover_state()
        self.state["Target Base"] = "主线"

    def cli(self, args, *, prefix=(), error=None):
        p = subprocess.run([sys.executable, "-B", *prefix, SCRIPTS / "handover-state.py", *args],
                           env=self.env, cwd=self.root, input=json.dumps(self.state, ensure_ascii=False).encode(),
                           capture_output=True)
        if error is not None:
            self.assertEqual(p.returncode, 1, p.stderr)
            self.assertEqual(p.stdout, b"")
            self.assertIn(error, p.stderr.decode())
            return p.stderr.decode()
        self.assertEqual(p.returncode, 0, p.stderr)
        self.assertNotIn(b"\r", p.stdout)
        return p.stdout

    def event(self, n, gen="1", status="active"):
        return ("append", *self.identity, "--generation", gen, "--event-id", str(n), "--decision-id", str(n),
                "--scope", "batch", "--status", status, "--expiry", "none", "--evidence-ref", "user", "--text", "决定")

    def test_concurrent_ledger_and_seal(self):
        with ThreadPoolExecutor(4) as pool:
            events = list(pool.map(self.cli, map(self.event, range(4))))
            ledger = Path(json.loads(events[0])["path"])
            self.assertEqual(ledger.read_bytes().count("决定\n".encode()), 4)
            results = [json.loads(out) for out in pool.map(self.cli, [self.write] * 2)]
            self.assertCountEqual([r["status"] for r in results], ["written", "idempotent"])
            meta = results[0]
            read = ("read", *self.seal, "first", "--snapshot", meta["path"], "--sha256", meta["sha256"])
            outputs = list(pool.map(self.cli, [self.event(4, "2"), read, self.event(5, "2"), read]))
        for out in outputs[1::2]:
            self.assertIn(len(json.loads(out)["User Decisions"]), range(4, 7))
        self.assertEqual(json.loads(self.cli(read))["late_events_applied"], 2)
        self.cli(self.event(6), error="retired")
        self.cli((*self.write[:-1], "second"), error="competing launchRequestId")
        self.assertEqual(json.loads(self.cli(self.write))["status"], "idempotent")
        ledger.write_bytes(ledger.read_bytes() + b"broken\n")
        for cmd in (self.event(7, "2"), read, self.write):
            self.cli(cmd, error="malformed row")

    def test_migration_handover_removed(self):
        self.state["In-Flight Board"][0]["Migration Authorization"] = "allowed"
        self.cli(self.write, error="Board[0] keys")

    def test_pointer_and_integrity(self):
        pointer = self.cli((*self.write, "--print-pointer"))
        meta = json.loads(self.cli(self.write))
        path = Path(meta["path"])
        self.assertIn(self.root / "状态", path.parents)
        self.assertNotIn(b"\r", path.read_bytes())
        self.assertTrue(pointer.startswith(b"[Tower Handover v2]"))
        self.assertIn(meta["sha256"].encode(), pointer)
        self.assertEqual(pointer, self.cli(("render-pointer", "--snapshot", path)))
        self.assertEqual(pointer, self.cli((*self.write, "--print-pointer")))
        self.state["Target Base"] = "dev"
        self.cli(self.write, error="byte mismatch")
        path.write_bytes(path.read_bytes().replace("主线".encode(), b"dev"))
        self.cli(("render-pointer", "--snapshot", path), error="sha256 mismatch")

    listing = ("list-merged", *identity)
    record = ("record-merged", *identity, "--pr-url", "https://github.com/org/repo/pull/15",
              "--head-sha", "a" * 40, "--train-thread-id", "train-1", "--merged-at", "2026-12-08T11:00:00Z",
              "--generation", "1", "--ticket", "#10")

    def test_merged_index(self):
        self.cli(self.listing, error="missing")
        self.assertFalse(Path(self.env["XDG_STATE_HOME"]).exists())
        pair = (*self.record, "--ticket", "org/repo2#11")
        with ThreadPoolExecutor(2) as pool:
            results = [json.loads(out) for out in pool.map(self.cli, [pair, pair])]
        self.assertCountEqual([r["status"] for r in results], ["appended", "duplicate"])
        path = Path(results[0]["path"])
        raw = path.read_bytes()
        shared = b"\thttps://github.com/org/repo/pull/15\t" + b"a" * 40 + b"\ttrain-1\t2026-12-08T11:00:00Z\t1\n"
        self.assertEqual(raw, b"#10" + shared + b"org/repo2#11" + shared)
        self.assertEqual(json.loads(self.cli(self.listing)), results[0]["rows"])
        alias = (*self.record[:-1], "ORG/Repo#10")
        self.assertEqual(json.loads(self.cli(alias))["status"], "duplicate")
        self.cli((*self.record, "--ticket", "org/repo#10"), error="distinct")
        self.cli((*self.record[:-1], "#12", "--train-thread-id", "other"), error="conflicting merge")
        self.cli((*self.record[:-1], "#12", "--ticket", "#10", "--head-sha", "b"*40), error="conflicting")
        self.assertEqual(path.read_bytes(), raw)
        self.cli(self.write)
        self.cli(self.record, error="retired")
        closeout = (*self.record, "--pr-url", "https://github.com/org/repo/pull/16", "--generation", "2",
                    "--ticket", "#11", "--ticket", "#12")
        self.cli(closeout)
        self.assertEqual(json.loads(self.cli((*closeout, "--ticket", "#13")))["status"], "appended")
        self.assertEqual(len(json.loads(self.cli(self.listing))), 6)
        self.assertEqual(json.loads(self.cli((*self.listing, "--generation", "1"))), results[0]["rows"])
        self.assertEqual(json.loads(self.cli(self.write))["status"], "idempotent")

    def test_merged_corruption(self):
        path = Path(json.loads(self.cli(self.record))["path"])
        raw = path.read_bytes()
        for bad, error in [(raw[:-1], "truncated"), (raw * 2, "duplicate"), (raw + b"x\n", "six columns"),
                           (b"", "empty"), (raw.replace(b"train", b"tr\rain"), "train_thread_id"),
                           (raw.replace(b"\t1\n", b"\t0\n"), "generation")]:
            path.write_bytes(bad)
            for cmd in (self.listing, self.record): self.cli(cmd, error=error)
            self.assertEqual(path.read_bytes(), bad)
        path.unlink()
        self.cli(self.listing, error="missing")
        self.cli(self.record, error="missing")
        for flag, bad in [("pr-url", "not a PR"), ("head-sha", "abc"), ("train-thread-id", "bad\tfield"),
                          ("merged-at", "2026-12-08T12:00:00+01:00")]:
            self.cli((*self.record, "--" + flag, bad), error=flag.replace("-", "_"))
        self.assertFalse(path.exists())

    def test_compact_tickets_and_legacy_replay(self):
        key = "Merged Batch Tickets"
        legacy = "#10 " + "long title " * 100
        for bad in ("#0", "#01", "#10+#11", "org/#10", {}, legacy):
            self.state[key] = [bad]
            self.cli(self.write, error=key)
        self.state[key] = ["#10", "org/repo#11"]
        meta = json.loads(self.cli(self.write))
        path = Path(meta["path"])
        self.state[key] = [legacy]
        # Rebuild the legacy v1 envelope independently of the current writer.
        snap = json.loads(path.read_bytes())
        old_item = {**snap["In-Flight Board"][0], "Ticket": "#10, #11"}
        snap["In-Flight Board"] = self.state["In-Flight Board"] = [old_item]
        snap[key] = [legacy]
        del snap["sha256"]
        canonical = json.dumps(snap, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode()
        snap["sha256"] = hashlib.sha256(canonical).hexdigest()
        raw = (json.dumps(snap, ensure_ascii=False, sort_keys=True, indent=2) + "\n").encode()
        path.write_bytes(raw)
        path.with_name("merged-trains.tsv").write_bytes(b"corrupt")
        read = ("read", *self.seal, "first", "--snapshot", path, "--sha256", snap["sha256"])
        restored = json.loads(self.cli(read))
        self.assertEqual(restored[key], [legacy])
        self.assertEqual(restored["In-Flight Board"], [old_item])
        self.assertIn(snap["sha256"].encode(), self.cli(("render-pointer", "--snapshot", path)))
        self.assertEqual(json.loads(self.cli(self.write))["status"], "idempotent")
        self.assertEqual(path.read_bytes(), raw)

    def test_state_discovery(self):
        self.env.update(XDG_STATE_HOME="relative", LOCALAPPDATA="")
        path = Path(json.loads(self.cli(self.write))["path"])
        self.assertIn(self.root / ".local/state", path.parents)
        self.env["LOCALAPPDATA"] = str(self.root / "local")
        self.cli(self.event(1), error="retired")
        if os.name == "nt":
            other = self.event(2) + ("--batch-id", "new")
            self.assertIn(self.root / "local", Path(json.loads(self.cli(other))["path"]).parents)

    def test_link_failure(self):
        stub = ("import os, runpy, sys; from unittest.mock import Mock; "
                "os.link = Mock(side_effect=OSError('unsupported')); "
                "sys.argv.pop(0); sys.path.insert(0, os.path.dirname(sys.argv[0])); runpy.run_path(sys.argv[0], run_name='__main__')")
        self.cli((*self.write, "--print-pointer"), prefix=("-c", stub), error="hard links")
        self.assertFalse(list(self.root.rglob("gen-*.json")))
        self.assertFalse(list(self.root.rglob(".tmp-*")))

    def test_enum_errors(self):
        self.state["In-Flight Board"][0]["Origin"] = []
        msg = self.cli(self.write, error="Board[0].Origin")
        for value in ("Dispatched", "Taken Over"): self.assertIn(value, msg)
        self.assertIn("superseded", self.cli(self.event(1, status="bad"), error="append.status"))
        self.state["Batch State"] = "bad"
        self.assertIn("PR-only Brake", self.cli(self.write, error="Batch State"))


if __name__ == "__main__":
    unittest.main()
