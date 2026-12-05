#!/usr/bin/env bash
# Refresh the `size` and `sections` of doc-index manifest entries whose
# document changed, so that scripts/validate-doc-index.sh passes again.
#
# This is not /doc-index. It writes no title, description, tag, bundle or
# graph, and it adds no entry for a new document. It only brings the
# entries of documents that are already indexed back in line:
#   - `size` becomes the byte length git would commit
#   - `sections` is rebuilt when the entry can be reproduced from the base
#     version of the document, so new headings are added and removed ones
#     dropped; otherwise the indexed headings keep their order and only
#     their line numbers move
#
# An entry is left untouched, and the script exits 1, when an indexed
# heading is no longer in the document. Run /doc-index for that document.
#
# Usage:
#   scripts/refresh-doc-index.sh [--base REF] [--check] [repo-root] [manifest-path]
#
#   --base REF   version the manifest was last in line with (default: HEAD)
#   --check      change nothing; exit 1 when an entry would change

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE="HEAD"
CHECK=0
POSITIONAL=()

while [ "$#" -gt 0 ]; do
    case "$1" in
        --base)
            if [ "$#" -lt 2 ]; then
                echo "refresh-doc-index: --base needs a ref" >&2
                exit 2
            fi
            BASE="$2"
            shift 2
            ;;
        --check)
            CHECK=1
            shift
            ;;
        -h|--help)
            sed -n '2,22p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        --*)
            echo "refresh-doc-index: unknown option: $1" >&2
            exit 2
            ;;
        *)
            POSITIONAL+=("$1")
            shift
            ;;
    esac
done

ROOT_DIR="${POSITIONAL[0]:-$(dirname "$SCRIPT_DIR")}"
MANIFEST="${POSITIONAL[1]:-$ROOT_DIR/docs/.index/manifest.yaml}"

PYTHON=""
for candidate in python3 python; do
    if command -v "$candidate" >/dev/null 2>&1; then
        PYTHON="$candidate"
        break
    fi
done

if [ -z "$PYTHON" ]; then
    echo "refresh-doc-index: python3/python not found" >&2
    exit 2
fi

"$PYTHON" - "$ROOT_DIR" "$MANIFEST" "$BASE" "$CHECK" <<'PY'
from pathlib import Path
import json
import re
import subprocess
import sys

root = Path(sys.argv[1]).resolve()
manifest = Path(sys.argv[2]).resolve()
base = sys.argv[3]
check = sys.argv[4] == "1"

if not manifest.is_file():
    print(f"refresh-doc-index: manifest not found: {manifest}", file=sys.stderr)
    sys.exit(2)

HEADING = re.compile(r"^(#{1,6})\s+(.+?)\s*$")
FENCE = re.compile(r"^\s*(```|~~~)")
PATH_LINE = re.compile(r'^  - path: "?(.*?)"?$')
SECTION_LINE = re.compile(r'^      - \{h: (".*"), l: (\d+), e: (\d+)\}$')


def git(*args):
    try:
        done = subprocess.run(["git", "-C", str(root), *args], capture_output=True)
    except OSError:
        return 1, b""
    return done.returncode, done.stdout


in_git = git("rev-parse", "--is-inside-work-tree")[0] == 0

# Paths git stores with LF but that sit in the working tree with CRLF. Their
# committed size is the LF size, which is what CI measures.
crlf_in_tree = set()
if in_git:
    code, out = git("ls-files", "--eol")
    if code == 0:
        for line in out.decode("utf-8", "replace").splitlines():
            info, _, name = line.partition("\t")
            fields = info.split()
            if len(fields) >= 2 and fields[0] == "i/lf" and fields[1] == "w/crlf":
                crlf_in_tree.add(name)


def committed_bytes(rel):
    data = (root / rel).read_bytes()
    if rel in crlf_in_tree:
        data = data.replace(b"\r\n", b"\n")
    return data


def base_bytes(rel):
    if not in_git:
        return None
    code, out = git("show", f"{base}:{rel}")
    return out if code == 0 else None


def headings(data, max_level=6, skip_fences=False):
    """Return [(heading, line, end line)] with the validator's heading rule."""
    lines = data.decode("utf-8").splitlines()
    found, fenced = [], False
    for number, line in enumerate(lines, 1):
        if skip_fences and FENCE.match(line):
            fenced = not fenced
            continue
        if fenced:
            continue
        match = HEADING.match(line)
        if match and len(match.group(1)) <= max_level:
            text = re.sub(r"\s+#+\s*$", "", match.group(2)).strip()
            found.append((re.sub(r"\s+", " ", text).strip(), number))
    out = []
    for index, (text, number) in enumerate(found):
        end = found[index + 1][1] - 1 if index + 1 < len(found) else len(lines)
        out.append((text, number, end))
    return out


def moved(current, data):
    """Keep the indexed headings in order and move their line numbers.

    Returns None when an indexed heading is no longer in the document.
    """
    total = len(data.decode("utf-8").splitlines())
    # A heading outside a code fence is preferred; a fenced line is used
    # only when nothing else matches, since the validator counts it too.
    for skip_fences in (True, False):
        pool = headings(data, 6, skip_fences)
        position, placed = 0, []
        for text, line, end in current:
            while position < len(pool) and pool[position][0] != text:
                position += 1
            if position == len(pool):
                placed = None
                break
            placed.append((text, pool[position][1], line, end))
            position += 1
        if placed is not None:
            break
    if placed is None:
        return None
    out = []
    for index, (text, new_line, line, end) in enumerate(placed):
        following = current[index + 1][1] if index + 1 < len(current) else None
        if following is None:
            new_end = total
        elif end == following - 1:
            # The section ran up to the next indexed heading; keep it so.
            new_end = placed[index + 1][1] - 1
        else:
            new_end = end + (new_line - line)
        out.append((text, new_line, new_end))
    return out


def render(sections):
    return [f"      - {{h: {json.dumps(text, ensure_ascii=False)}, l: {line}, e: {end}}}"
            for text, line, end in sections]


raw = manifest.read_bytes().decode("utf-8")
newline = "\r\n" if "\r\n" in raw else "\n"
lines = raw.split(newline)

starts = [i for i, line in enumerate(lines) if PATH_LINE.match(line)]
changes, problems = [], []

# Entries are handled last to first so that a rebuilt section list, which
# can change the line count, does not shift the entries still to come.
for order in range(len(starts) - 1, -1, -1):
    start = starts[order]
    stop = starts[order + 1] if order + 1 < len(starts) else len(lines)
    rel = PATH_LINE.match(lines[start]).group(1)
    target = root / rel
    size_at = next((i for i in range(start, stop) if lines[i].startswith("    size: ")), None)
    if size_at is None:
        continue
    if not target.exists() and not target.is_symlink():
        problems.append(f"{rel}: missing file")
        continue
    if target.is_symlink():
        # The validator measures the link itself, not its target.
        size = target.lstat().st_size
        data = None
    else:
        data = committed_bytes(rel)
        size = len(data)

    section_at = [i for i in range(start, stop) if lines[i].startswith("      - {h: ")]
    current, readable = [], data is not None
    for i in section_at:
        match = SECTION_LINE.match(lines[i])
        try:
            current.append((json.loads(match.group(1)), int(match.group(2)), int(match.group(3))))
        except (AttributeError, ValueError):
            # Extra keys or another quoting: leave these sections alone.
            readable = False
            break
    if readable and current:
        try:
            live = {line: text for text, line, _ in headings(data)}
        except UnicodeDecodeError:
            readable = False

    fresh = None
    if readable and current:
        in_place = all(live.get(line) == text for text, line, _ in current)
        if not in_place or f"    size: {size}" != lines[size_at]:
            old = base_bytes(rel)
            rule = None
            if old is not None:
                try:
                    rule = next(((level, skip) for level in range(1, 7) for skip in (True, False)
                                 if headings(old, level, skip) == current), None)
                except UnicodeDecodeError:
                    rule = None
            if rule is not None:
                fresh, how = headings(data, *rule), "sections rebuilt"
            elif in_place:
                fresh, how = current, "size"
            else:
                fresh, how = moved(current, data), "sections moved"
                if fresh is None:
                    problems.append(f"{rel}: an indexed heading is gone; run /doc-index for this document")
                    continue
    if fresh is None:
        fresh, how = current, "size"

    new_size_line = f"    size: {size}"
    new_block = render(fresh) if readable and current else None
    old_block = [lines[i] for i in section_at]
    if new_size_line == lines[size_at] and (new_block is None or new_block == old_block):
        continue
    changes.append(f"{rel}: {how}")
    lines[size_at] = new_size_line
    if new_block is not None and new_block != old_block:
        lines[section_at[0]:section_at[-1] + 1] = new_block

for entry in sorted(changes):
    print(("would update " if check else "updated ") + entry)
for problem in sorted(problems):
    print(f"FAIL: {problem}", file=sys.stderr)

if changes and not check:
    manifest.write_bytes(newline.join(lines).encode("utf-8"))

verb = "would change" if check else "changed"
print(f"refresh-doc-index: {len(changes)} entr{'y' if len(changes) == 1 else 'ies'} {verb}, "
      f"{len(problems)} problem(s)")
if problems or (check and changes):
    sys.exit(1)
PY
