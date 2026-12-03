"""Behavior tests for tools/gen_rules.py (#1082).

Each case names the defect it catches.
Run: python3 tests/scripts/test_gen_rules.py
"""

import contextlib
import importlib.util
import io
from pathlib import Path
import re
import shutil
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "tools" / "gen_rules.py"
spec = importlib.util.spec_from_file_location("gen_rules", SCRIPT)
gen = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = gen
spec.loader.exec_module(gen)

TREES = (gen.RULE_DIR, gen.CLAUDE_RULE_DIR, gen.CLAUDE_RULES_OUT, gen.CLAUDE_REFERENCE_OUT,
         "core/instructions")
FILES = ("project/AGENTS.md",)
TEMPLATE = gen.INSTRUCTION_FILES[0]


def run(root, *args):
    """Run the generator against root; return (exit code, stderr)."""
    err = io.StringIO()
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
        code = gen.main(["--root", str(root), *args])
    return code, err.getvalue()


def rule_files(root=REPO):
    base = root / gen.RULE_DIR
    return sorted(p for p in base.rglob("*.md")
                  if not p.relative_to(base).as_posix().startswith(gen.REFERENCE_SUBDIR + "/"))


def patterns_in_frontmatter(path):
    """The quoted patterns of paths:, read without the generator's parser."""
    lines = path.read_text(encoding="utf-8").split("\n")
    end = lines.index("---", 1)
    found, inside = [], False
    for line in lines[1:end]:
        if line.startswith("paths:"):
            inside = True
            found += re.findall(r'"([^"]+)"', line)
            continue
        if inside and re.match(r"^\s+-\s", line):
            found += re.findall(r'"([^"]+)"', line)
        elif inside:
            break
    return found


def section_rows(text):
    lines = text.split("\n")
    start = lines.index(gen.SECTION_HEADING)
    rows = []
    for line in lines[start + 1:]:
        if line.startswith("## "):
            break
        if line.startswith("| `rules/"):
            rows.append(line)
    return rows


class Sandbox(unittest.TestCase):
    """A copy of the rule sources and generated files to change."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for tree in TREES:
            shutil.copytree(REPO / tree, self.root / tree)
        for rel in FILES:
            (self.root / rel).parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(REPO / rel, self.root / rel)

    def edit(self, rel, old, new):
        path = self.root / rel
        text = path.read_text(encoding="utf-8")
        self.assertIn(old, text, f"fixture text not found in {rel}")
        path.write_text(text.replace(old, new, 1), encoding="utf-8")

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")


class CommittedTreeTests(unittest.TestCase):
    def test_committed_files_equal_generator_output(self):
        # Defect: a rule changed without regenerating, or a Claude copy or the
        # table changed by hand, in the repository itself.
        code, err = run(REPO, "--check")
        self.assertEqual(code, 0, err)

    def test_every_path_scoped_rule_has_one_row_with_its_patterns(self):
        # Defect: the table misses a rule, or names patterns the Claude
        # trigger does not have, so a tool reading the table and Claude Code
        # apply the rule to different files. Read without the generator's
        # parser, so a parser bug cannot hide itself.
        rules = rule_files()
        self.assertGreaterEqual(len(rules), 20)
        for rel in gen.INSTRUCTION_FILES:
            rows = section_rows((REPO / rel).read_text(encoding="utf-8"))
            self.assertEqual(len(rows), len(rules), rel)
            for path in rules:
                name = "rules/" + path.relative_to(REPO / gen.RULE_DIR).as_posix()
                matching = [r for r in rows if r.startswith(f"| `{name}` ")]
                self.assertEqual(len(matching), 1, f"{rel}: {name}")
                cells = re.findall(r"`([^`]+)`", matching[0].split(" | ", 1)[1])
                self.assertEqual(cells, patterns_in_frontmatter(path), f"{rel}: {name}")

    def test_no_reference_document_is_a_claude_rule(self):
        # Defect: a reference document lands in .claude/rules/, where Claude
        # Code loads it at launch (no paths:) or on every matching file.
        reference = {p.relative_to(REPO / gen.RULE_DIR / gen.REFERENCE_SUBDIR).as_posix()
                     for p in (REPO / gen.RULE_DIR / gen.REFERENCE_SUBDIR).rglob("*") if p.is_file()}
        claude_reference = {p.relative_to(REPO / gen.CLAUDE_REFERENCE_OUT).as_posix()
                            for p in (REPO / gen.CLAUDE_REFERENCE_OUT).rglob("*") if p.is_file()}
        self.assertEqual(reference, claude_reference)
        self.assertFalse((REPO / gen.CLAUDE_RULES_OUT / gen.REFERENCE_SUBDIR).exists())


class DriftTests(Sandbox):
    def test_unchanged_copy_passes(self):
        code, err = run(self.root, "--check")
        self.assertEqual(code, 0, err)

    def test_missing_table_row_fails(self):
        # Defect: a row is deleted from the table by hand; Claude Code still
        # loads the rule, every other tool never reads it.
        row = section_rows((self.root / TEMPLATE).read_text(encoding="utf-8"))[0]
        self.edit(TEMPLATE, row + "\n", "")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn(TEMPLATE, err)

    def test_new_rule_without_regeneration_fails(self):
        # Defect: a rule is added to core/rules/ and neither the table nor
        # the Claude copy is written.
        self.write(f"{gen.RULE_DIR}/coding/new-rule.md",
                   '---\nalwaysApply: false\npaths: ["**/*.zig"]\n---\n\n# New Rule\n')
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn(f"{gen.CLAUDE_RULES_OUT}/coding/new-rule.md: missing", err)
        self.assertIn("project/AGENTS.md", err)

    def test_changed_paths_without_regeneration_fail(self):
        # Defect: a rule's trigger changes and the table keeps the old
        # patterns, so the table and the Claude trigger disagree.
        self.edit(f"{gen.RULE_DIR}/tools/gh-cli-scripts.md", '"scripts/gh/**"', '"tools/gh/**"')
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn(TEMPLATE, err)

    def test_hand_edit_of_claude_copy_fails(self):
        # Defect: the installed Claude rule is edited in project/.claude/ and
        # drifts from the text every other tool reads.
        self.edit(f"{gen.CLAUDE_RULES_OUT}/coding/essentials.md", "# Coding Essentials", "# Edited")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn("coding/essentials.md: differs", err)

    def test_file_without_source_fails(self):
        # Defect: a rule is added straight to project/.claude/rules/ and no
        # other tool ever sees it.
        self.write(f"{gen.CLAUDE_REFERENCE_OUT}/stray.md", "# Stray\n")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn("stray.md: no file in", err)

    def test_write_mode_repairs_a_hand_edit(self):
        self.edit(f"{gen.CLAUDE_RULES_OUT}/coding/essentials.md", "# Coding Essentials", "# Edited")
        row = section_rows((self.root / "project/AGENTS.md").read_text(encoding="utf-8"))[0]
        self.edit("project/AGENTS.md", row + "\n", "")
        self.assertEqual(run(self.root)[0], 0)
        code, err = run(self.root, "--check")
        self.assertEqual(code, 0, err)
        self.assertEqual((self.root / gen.CLAUDE_RULES_OUT / "coding/essentials.md").read_bytes(),
                         (REPO / gen.RULE_DIR / "coding/essentials.md").read_bytes())


class SourceTests(Sandbox):
    def test_rule_without_paths_is_rejected(self):
        # Defect: an always-on rule is put in core/rules/; Claude Code would
        # load it in every session and no table row could route it.
        self.write(f"{gen.RULE_DIR}/coding/always.md", "---\nalwaysApply: true\n---\n\n# Always\n")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("needs paths:", err)

    def test_catch_all_pattern_is_rejected(self):
        # Defect: paths: ["**/*"] turns the rule always-on in Claude Code.
        self.write(f"{gen.RULE_DIR}/coding/all.md",
                   '---\nalwaysApply: false\npaths: ["**/*"]\n---\n\n# All\n')
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("catch-all", err)

    def test_claude_rule_shadowing_a_shared_rule_is_rejected(self):
        # Defect: an adapter rule with the installed path of a shared rule
        # silently replaces it in .claude/rules/.
        self.write(f"{gen.CLAUDE_RULE_DIR}/coding/essentials.md", "---\nalwaysApply: true\n---\n# X\n")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("same installed path", err)

    def test_crlf_rule_is_rejected(self):
        # Defect: a CRLF rule makes the copies differ by platform.
        path = self.root / gen.RULE_DIR / "tools/gh-cli-scripts.md"
        path.write_bytes(path.read_bytes().replace(b"\n", b"\r\n"))
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("LF line endings", err)


class ParseTests(unittest.TestCase):
    def test_inline_and_block_lists_give_the_same_patterns(self):
        # Defect: one of the two YAML list forms the rules use is misread.
        inline = gen.read_paths(['paths: ["a/**", "**/*.c"]'], "x")
        block = gen.read_paths(["paths:", '  - "a/**"', "  - '**/*.c'", "alwaysApply: false"], "x")
        self.assertEqual(inline, ["a/**", "**/*.c"])
        self.assertEqual(block, inline)

    def test_pipe_in_a_pattern_does_not_split_the_row(self):
        # Defect: a pattern with '|' breaks the Markdown table row.
        section = gen.render_section([{"file": "rules/x.md", "title": "X", "paths": ["a|b"]}])
        self.assertIn(r"`a\|b`", section)


if __name__ == "__main__":
    unittest.main(verbosity=2)
