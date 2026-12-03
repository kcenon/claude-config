#!/usr/bin/env python3
"""Build the Claude Code rule tree and the routing table from core/rules/.

Sources:
  core/rules/<area>/<name>.md      a rule read on demand. Its frontmatter
                                   keeps `paths:` (and `alwaysApply: false`),
                                   which Claude Code reads and every other
                                   tool sees as plain text
  core/rules/reference/...         reference documents: examples and
                                   templates, read when a task calls for them
  adapters/claude/rules/...        rules only Claude Code reads (always-on,
                                   about a Claude Code feature); no other tool
                                   is pointed at them

Generated:
  project/.claude/rules/...        byte-for-byte copies of the rules of
                                   core/rules/ (without reference/) and of
                                   adapters/claude/rules/; Claude Code loads
                                   a rule when a file matching its `paths:`
                                   is worked on
  project/.claude/reference/...    byte-for-byte copies of core/rules/reference/
  the section "Rules Read on Demand" of core/instructions/project.md.tmpl,
  core/instructions/project.md and project/AGENTS.md
                                   one table row per rule of core/rules/,
                                   naming the file and the patterns of its
                                   `paths:`; a tool without path triggers
                                   reads the file when the work matches

The copies carry no generated mark, so a project installed from them gets the
same bytes as before the move (#1082). The table is built from the same
`paths:` that Claude Code reads, so the two cannot disagree.

Usage:
  python3 tools/gen_rules.py           write the generated files
  python3 tools/gen_rules.py --check   exit 2 when a generated file differs

Exit codes: 0 in sync (or written), 1 source error, 2 drift (--check only).
Standard library only; runs on Python 3.8 and later.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

GENERATOR = "tools/gen_rules.py"
RULE_DIR = "core/rules"
REFERENCE_SUBDIR = "reference"
CLAUDE_RULE_DIR = "adapters/claude/rules"
CLAUDE_RULES_OUT = "project/.claude/rules"
CLAUDE_REFERENCE_OUT = "project/.claude/reference"
INSTRUCTION_FILES = (
    "core/instructions/project.md.tmpl",
    "core/instructions/project.md",
    "project/AGENTS.md",
)
SECTION_HEADING = "## Rules Read on Demand"

SECTION_INTRO = (
    "Some rules apply only to certain files. Before you create or change a "
    "file that matches a pattern in the second column, read the rule file in "
    "the first column. The paths are relative to `.agents/` in this "
    "repository, or to `~/.agents/` when the repository has no "
    "`.agents/rules/`."
)


class SourceError(Exception):
    pass


def split_frontmatter(text: str, where: str):
    """Return the frontmatter lines and the body of a rule file."""
    lines = text.split("\n")
    if not lines or lines[0] != "---":
        raise SourceError(f"{where}: must start with a '---' line")
    for i in range(1, len(lines)):
        if lines[i] == "---":
            return lines[1:i], lines[i + 1:]
    raise SourceError(f"{where}: frontmatter has no closing '---' line")


def unquote(value: str, where: str) -> str:
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    if not value:
        raise SourceError(f"{where}: empty pattern in paths:")
    return value


def read_paths(front: list, where: str) -> list:
    """The patterns of `paths:`, in the inline or the block list form."""
    for i, line in enumerate(front):
        if not line.startswith("paths:"):
            continue
        rest = line[len("paths:"):].strip()
        if rest:
            try:
                values = json.loads(rest)
            except ValueError:
                raise SourceError(f"{where}: paths: is not a list of quoted patterns")
            if not isinstance(values, list) or not all(isinstance(v, str) for v in values):
                raise SourceError(f"{where}: paths: is not a list of strings")
            return values
        values = []
        for item in front[i + 1:]:
            match = re.match(r"^\s+-\s+(.*)$", item)
            if not match:
                break
            values.append(unquote(match.group(1), where))
        return values
    return []


def title_of(body: list, where: str) -> str:
    for line in body:
        if line.startswith("# "):
            return line[2:].strip()
    raise SourceError(f"{where}: no '# ' title line")


def read_rule(path: Path, root: Path) -> dict:
    where = path.relative_to(root).as_posix()
    text = path.read_bytes().decode("utf-8")
    if "\r" in text:
        raise SourceError(f"{where}: use LF line endings")
    front, body = split_frontmatter(text, where)
    patterns = read_paths(front, where)
    if not patterns:
        raise SourceError(
            f"{where}: a rule in {RULE_DIR}/ needs paths:. A rule every session "
            f"loads goes to core/instructions/, one only Claude Code reads to "
            f"{CLAUDE_RULE_DIR}/")
    if "**/*" in patterns or "**" in patterns:
        raise SourceError(f"{where}: a catch-all pattern in paths: makes the rule always-on")
    return {
        "file": "rules/" + path.relative_to(root / RULE_DIR).as_posix(),
        "title": title_of(body, where),
        "paths": patterns,
    }


def files_under(directory: Path):
    if not directory.is_dir():
        return []
    return sorted(p for p in directory.rglob("*") if p.is_file())


def cell(text: str) -> str:
    return text.replace("|", "\\|")


def render_section(rules: list) -> str:
    rows = [
        f"| `{rule['file']}` ({cell(rule['title'])}) | "
        + ", ".join(f"`{cell(p)}`" for p in rule["paths"]) + " |"
        for rule in rules
    ]
    return "\n".join([
        SECTION_HEADING,
        "",
        SECTION_INTRO,
        "",
        "| Rule file | Files it applies to |",
        "|---|---|",
        *rows,
    ]) + "\n"


def replace_section(text: str, section: str, where: str) -> str:
    """Put the section in place of the old one, or at the end of the file."""
    lines = text.split("\n")
    starts = [i for i, line in enumerate(lines) if line == SECTION_HEADING]
    if len(starts) > 1:
        raise SourceError(f"{where}: '{SECTION_HEADING}' appears more than once")
    if not starts:
        return text.rstrip("\n") + "\n\n" + section
    start = starts[0]
    end = len(lines)
    for j in range(start + 1, len(lines)):
        if lines[j].startswith("## "):
            end = j
            break
    head = "\n".join(lines[:start])
    tail = "\n".join(lines[end:])
    return head + "\n" + section + ("\n" + tail if tail else "")


def build(root: Path) -> dict:
    """Return {relative output path: bytes} for every generated file."""
    rule_root = root / RULE_DIR
    reference_root = rule_root / REFERENCE_SUBDIR
    outputs = {}
    rules = []
    for path in files_under(rule_root):
        rel = path.relative_to(rule_root).as_posix()
        if rel.startswith(REFERENCE_SUBDIR + "/"):
            outputs[f"{CLAUDE_REFERENCE_OUT}/{rel[len(REFERENCE_SUBDIR) + 1:]}"] = path.read_bytes()
            continue
        if not rel.endswith(".md"):
            raise SourceError(f"{RULE_DIR}/{rel}: only .md rules are supported")
        rules.append(read_rule(path, root))
        outputs[f"{CLAUDE_RULES_OUT}/{rel}"] = path.read_bytes()
    if not rules:
        raise SourceError(f"{RULE_DIR}/: no rule files")
    if not files_under(reference_root):
        raise SourceError(f"{RULE_DIR}/{REFERENCE_SUBDIR}/: no reference documents")
    for path in files_under(root / CLAUDE_RULE_DIR):
        rel = path.relative_to(root / CLAUDE_RULE_DIR).as_posix()
        out = f"{CLAUDE_RULES_OUT}/{rel}"
        if out in outputs:
            raise SourceError(f"{CLAUDE_RULE_DIR}/{rel}: {RULE_DIR}/{rel} has the same installed path")
        outputs[out] = path.read_bytes()

    section = render_section(rules)
    for rel in INSTRUCTION_FILES:
        path = root / rel
        if not path.is_file():
            raise SourceError(f"{rel}: missing")
        text = path.read_bytes().decode("utf-8")
        if "\r" in text:
            raise SourceError(f"{rel}: use LF line endings")
        outputs[rel] = replace_section(text, section, rel).encode("utf-8")
    return outputs


def stale_outputs(root: Path, outputs: dict) -> list:
    """Files in the generated trees that no source produces."""
    stale = []
    for out_dir in (CLAUDE_RULES_OUT, CLAUDE_REFERENCE_OUT):
        for path in files_under(root / out_dir):
            rel = path.relative_to(root).as_posix()
            if rel not in outputs:
                stale.append(rel)
    return stale


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("--check", action="store_true",
                        help="report generated files that differ, write nothing")
    parser.add_argument("--root", type=Path,
                        default=Path(__file__).resolve().parent.parent,
                        help="repository root (default: the one holding this script)")
    args = parser.parse_args(argv)
    root = args.root.resolve()

    try:
        outputs = build(root)
    except SourceError as exc:
        print(f"gen_rules: {exc}", file=sys.stderr)
        return 1

    stale = stale_outputs(root, outputs)
    if args.check:
        drift = []
        for rel, content in outputs.items():
            path = root / rel
            if not path.is_file():
                drift.append(f"{rel}: missing")
            elif path.read_bytes() != content:
                drift.append(f"{rel}: differs from what {GENERATOR} writes")
        drift.extend(f"{rel}: no file in {RULE_DIR}/ or {CLAUDE_RULE_DIR}/ generates it"
                     for rel in stale)
        if drift:
            for line in drift:
                print(f"gen_rules: {line}", file=sys.stderr)
            print(f"gen_rules: edit {RULE_DIR}/ or {CLAUDE_RULE_DIR}/, then run "
                  f"python3 {GENERATOR}", file=sys.stderr)
            return 2
        print(f"gen_rules: OK ({len(outputs)} generated files in sync)")
        return 0

    for rel, content in outputs.items():
        path = root / rel
        path.parent.mkdir(parents=True, exist_ok=True)
        if not path.is_file() or path.read_bytes() != content:
            path.write_bytes(content)
    for rel in stale:
        # A file nothing generates may be someone's work; report it, keep it.
        print(f"gen_rules: {rel} has no source in {RULE_DIR}/ or {CLAUDE_RULE_DIR}/; "
              f"move it there or delete it", file=sys.stderr)
    print(f"gen_rules: wrote {len(outputs)} files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
