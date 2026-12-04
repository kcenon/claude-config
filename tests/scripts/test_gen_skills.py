"""Behavior tests for tools/gen_skills.py (#1080).

Each case names the defect it catches.
Run: python3 tests/scripts/test_gen_skills.py
"""

import contextlib
import importlib.util
import io
import os
from pathlib import Path
import re
import shutil
import stat
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "tools" / "gen_skills.py"
spec = importlib.util.spec_from_file_location("gen_skills", SCRIPT)
gen = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = gen
spec.loader.exec_module(gen)

TREES = (gen.SHARED_DIR, gen.CLAUDE_DIR, gen.GLOBAL_OUT, gen.PROJECT_OUT)

# The count #1080 made of each SKILL.md body: Claude Code tool names, its
# paths and its /loop command. Written out here, apart from the generator's
# own list, so that emptying or breaking that list cannot pass this file.
ISSUE_COUNT = re.compile(
    r"Agent\(|SendMessage|AskUserQuestion|~/\.claude|CLAUDE\.md|(?<![\w/])/loop\b"
    r"|Task(?:Create|Update|List|Get|Output|Stop)|Team(?:Create|Delete)"
    r"|subagent_type|run_in_background")

# The skill names a Claude Code install had before #1080.
GLOBAL_BEFORE = {
    "branch-cleanup", "ci-fix", "doc-index", "doc-review", "evidence-pack",
    "fleet-orchestrator", "harness", "implement-all-levels", "issue-create",
    "issue-work", "memory-review", "pr-work", "preflight", "release", "research",
    "risk-control", "sonar-fix", "soup-inventory", "traceability",
}
PROJECT_BEFORE = {
    "api-design", "ci-debugging", "code-quality", "coding-guidelines", "doc-update",
    "documentation", "git-status", "performance-review", "pr-review",
    "project-workflow", "security-audit",
}


def run(root, *args):
    """Run the generator against root; return (exit code, stderr)."""
    err = io.StringIO()
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
        code = gen.main(["--root", str(root), *args])
    return code, err.getvalue()


def body_of(path):
    lines = path.read_text(encoding="utf-8").split("\n")
    end = lines.index("---", 1)
    return "\n".join(lines[end + 1:])


def frontmatter_of(path):
    lines = path.read_text(encoding="utf-8").split("\n")
    return lines[1:lines.index("---", 1)]


def skill_names(directory):
    return {p.parent.name for p in directory.glob("*/SKILL.md")}


class Sandbox(unittest.TestCase):
    """A copy of the skill sources and generated trees to change."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for tree in TREES:
            shutil.copytree(REPO / tree, self.root / tree)

    def edit(self, rel, old, new):
        path = self.root / rel
        text = path.read_text(encoding="utf-8")
        self.assertIn(old, text, f"fixture text not found in {rel}")
        path.write_text(text.replace(old, new, 1), encoding="utf-8")

    def write(self, rel, text):
        path = self.root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding="utf-8")

    def skill(self, name, front="", body="Body.\n"):
        return (f"---\nname: {name}\ndescription: A test skill.\n{front}---\n\n# {name}\n\n{body}")


class CommittedTreeTests(unittest.TestCase):
    def test_committed_files_equal_generator_output(self):
        # Defect: a shared skill changed without regenerating, or a Claude
        # Code copy or a Codex policy file changed by hand.
        code, err = run(REPO, "--check")
        self.assertEqual(code, 0, err)

    def test_no_shared_skill_body_names_a_claude_only_feature(self):
        # Defect: a reference only Claude Code can follow (a tool call, a
        # ~/.claude path, CLAUDE.md, /loop) in a skill every agent reads.
        # Counted with the pattern of #1080, not the generator's list.
        skills = sorted((REPO / gen.SHARED_DIR).glob("*/SKILL.md"))
        self.assertEqual(len(skills), 27)
        for path in skills:
            self.assertEqual(ISSUE_COUNT.findall(body_of(path)), [],
                             path.relative_to(REPO).as_posix())

    def test_claude_code_copies_have_the_skill_names_of_before(self):
        # Defect: a Claude Code install that lists other skills than before
        # the move: one dropped, one in the other scope, or a new one.
        self.assertEqual(skill_names(REPO / gen.GLOBAL_OUT), GLOBAL_BEFORE)
        self.assertEqual(skill_names(REPO / gen.PROJECT_OUT), PROJECT_BEFORE)

    def test_claude_code_part_of_a_split_skill_is_in_its_claude_code_copy_only(self):
        # Defect: the Claude-only team mode, restart or sandbox text of a
        # split skill reaches the shared tree, or drops out of the Claude
        # Code copy.
        parts = {
            "issue-work": ("reference/team-mode.md", "reference/auto-restart.md"),
            "pr-work": ("reference/team-mode.md", "reference/auto-restart.md",
                        "reference/gh-sandbox.md"),
            "release": ("reference/team-mode.md",),
        }
        for name, part in parts.items():
            for sub in part:
                with self.subTest(skill=name, file=sub):
                    self.assertTrue((REPO / gen.CLAUDE_DIR / name / sub).is_file())
                    self.assertTrue((REPO / gen.GLOBAL_OUT / name / sub).is_file())
                    self.assertFalse((REPO / gen.SHARED_DIR / name / sub).exists())

    def test_every_hidden_shared_skill_is_hidden_on_codex_too(self):
        # Defect: Codex starts by itself a skill that Claude Code runs only
        # when the user names it. Read without the generator's parser.
        for path in sorted((REPO / gen.SHARED_DIR).glob("*/SKILL.md")):
            hidden = "disable-model-invocation: true" in frontmatter_of(path)
            policy = path.parent / gen.CODEX_POLICY
            name = path.parent.name
            if hidden:
                lines = policy.read_text(encoding="utf-8").split("\n")
                self.assertIn("policy:", lines, name)
                self.assertEqual(lines[lines.index("policy:") + 1],
                                 "  allow_implicit_invocation: false", name)
            else:
                self.assertFalse(policy.exists(), name)


class SourceRuleTests(Sandbox):
    def test_claude_only_reference_in_a_shared_body_is_rejected(self):
        # Defect: the gate that keeps the count at 0 does not fire, so the
        # first edit that names a Claude Code tool ships to every agent.
        self.edit("core/skills/git-status/SKILL.md", "\n# ",
                  "\nAsk with `AskUserQuestion` first.\n\n# ")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("core/skills/git-status/SKILL.md", err)
        self.assertIn("AskUserQuestion", err)

    def test_claude_only_keys_in_frontmatter_and_in_adapter_skills_are_kept(self):
        # Defect: the gate reads the frontmatter, where Claude-only keys may
        # stay (every tool ignores a key it does not know), or the Claude
        # Code adapter, whose skills are about Claude Code features.
        self.edit("core/skills/git-status/SKILL.md", "\nname: git-status\n",
                  "\nname: git-status\nagent: see CLAUDE.md\n")
        self.edit("adapters/claude/skills/harness/SKILL.md", "\n# ",
                  "\nRead ~/.claude/CLAUDE.md first.\n\n# ")
        self.assertEqual(run(self.root)[0], 0)
        self.assertEqual(run(self.root, "--check")[0], 0)

    def test_shared_skill_deeper_than_one_level_is_rejected(self):
        # Defect: a skill Gemini CLI never finds, because it looks for
        # SKILL.md and */SKILL.md only (G2); the old _internal/<name>/ form.
        self.write("core/skills/_internal/inner/SKILL.md", self.skill("inner"))
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("core/skills/_internal", err)

    def test_skill_inside_a_shared_skill_is_rejected(self):
        # Defect: the same, hidden in a skill that has its own SKILL.md.
        self.write("core/skills/git-status/extra/SKILL.md", self.skill("extra"))
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("core/skills/git-status/extra/SKILL.md", err)

    def test_adapter_skill_with_a_shared_name_is_rejected(self):
        # Defect: two sources write one installed directory, and whichever
        # is written last wins without a word.
        shutil.copytree(self.root / "core/skills/git-status",
                        self.root / "adapters/claude/skills/git-status")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("same name", err)


class OverlayTests(Sandbox):
    """The Claude Code part of a shared skill (#1101)."""

    def test_overlay_file_reaches_the_claude_code_copy_only(self):
        # Defect: an overlay file is dropped, lands in the shared source (and
        # so in ~/.agents/skills/), or in the wrong scope's Claude Code copy.
        self.write("adapters/claude/skills/git-status/reference/claude-part.md", "Part.\n")
        self.assertEqual(run(self.root)[0], 0)
        self.assertEqual(run(self.root, "--check")[0], 0)
        self.assertTrue((self.root / gen.PROJECT_OUT / "git-status/reference/claude-part.md").is_file())
        self.assertFalse((self.root / gen.GLOBAL_OUT / "git-status").exists())
        self.assertFalse((self.root / "core/skills/git-status/reference/claude-part.md").exists())

    def test_overlay_with_a_skill_md_is_rejected(self):
        # Defect: an overlay that brings its own SKILL.md replaces the
        # shared body in the Claude Code copy, or one nested deeper is
        # copied as a second skill.
        self.write("adapters/claude/skills/issue-work/SKILL.md", self.skill("issue-work"))
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("same name", err)
        (self.root / "adapters/claude/skills/issue-work/SKILL.md").unlink()
        self.write("adapters/claude/skills/issue-work/reference/SKILL.md", self.skill("inner"))
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("adapters/claude/skills/issue-work/reference/SKILL.md", err)

    def test_overlay_file_with_the_path_of_a_shared_file_is_rejected(self):
        # Defect: the overlay silently replaces a shared file in the Claude
        # Code copy, so the two copies of one skill read differently.
        self.write("adapters/claude/skills/issue-work/reference/batch-mode.md", "Other.\n")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("same path", err)

    def test_overlay_directory_where_the_shared_skill_has_a_file_is_rejected(self):
        # Defect: the generator crashes on writing below a file, or the
        # overlay shadows a shared script.
        self.write("adapters/claude/skills/issue-work/scripts/triage.sh/extra.md", "Extra.\n")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("core/skills/issue-work/scripts/triage.sh has the same path", err)

    def test_directory_without_skill_md_or_shared_skill_is_rejected(self):
        # Defect: an overlay whose shared skill was renamed or removed is
        # skipped without a word, and its files never reach any copy.
        self.write("adapters/claude/skills/no-such-skill/reference/part.md", "Part.\n")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("adapters/claude/skills/no-such-skill: no SKILL.md", err)


class GeneratedTreeTests(Sandbox):
    def test_codex_policy_follows_disable_model_invocation(self):
        # Defect: a skill that stops being hidden keeps a policy file that
        # still hides it from Codex, or a new hidden skill gets none.
        self.edit("core/skills/git-status/SKILL.md", "disable-model-invocation: true",
                  "disable-model-invocation: false")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn("core/skills/git-status/agents/openai.yaml", err)
        self.edit("core/skills/code-quality/SKILL.md", "\nname: code-quality\n",
                  "\nname: code-quality\ndisable-model-invocation: true\n")
        self.assertEqual(run(self.root)[0], 0)
        self.assertTrue((self.root / "core/skills/code-quality/agents/openai.yaml").is_file())

    def test_codex_policy_stays_out_of_the_claude_code_copy(self):
        # Defect: the Claude Code install gains a Codex file, so its files
        # are no longer those it had before the move.
        self.assertEqual(run(self.root)[0], 0)
        self.assertTrue((self.root / "core/skills/ci-fix/agents/openai.yaml").is_file())
        self.assertFalse((self.root / gen.GLOBAL_OUT / "ci-fix/agents").exists())
        self.assertFalse((self.root / gen.PROJECT_OUT / "git-status/agents").exists())

    def test_executable_bit_of_a_script_is_checked(self):
        # Defect: an installed skill script that can no longer be run,
        # because the copy lost the bit its source has.
        copy = self.root / gen.GLOBAL_OUT / "preflight/scripts/run-all.sh"
        self.assertTrue(copy.stat().st_mode & stat.S_IXUSR)
        os.chmod(copy, 0o644)
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn("executable bit", err)
        self.assertEqual(run(self.root)[0], 0)
        self.assertTrue(copy.stat().st_mode & stat.S_IXUSR)

    def test_hand_edit_of_a_copy_is_drift(self):
        # Defect: a fix made in the installed copy, which the next
        # generation silently undoes.
        self.edit(f"{gen.PROJECT_OUT}/git-status/SKILL.md", "\n# ", "\nHand edit.\n\n# ")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn(f"{gen.PROJECT_OUT}/git-status/SKILL.md", err)

    def test_copy_without_a_source_is_reported_and_shared_helpers_are_not(self):
        # Defect: a skill deleted from the sources keeps being installed,
        # or the shared helpers next to the Claude Code copies, which no
        # source generates, are reported as stale.
        self.write(f"{gen.GLOBAL_OUT}/retired/SKILL.md", self.skill("retired"))
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn(f"{gen.GLOBAL_OUT}/retired/SKILL.md", err)
        self.assertNotIn("_shared", err)


if __name__ == "__main__":
    unittest.main(verbosity=2)
