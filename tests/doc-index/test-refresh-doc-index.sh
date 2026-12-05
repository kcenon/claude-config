#!/usr/bin/env bash
# Test suite for scripts/refresh-doc-index.sh.
# Run: bash tests/doc-index/test-refresh-doc-index.sh

set -uo pipefail

cd "$(dirname "$0")/../.." || exit 1
ROOT_DIR="$PWD"
REFRESH="$ROOT_DIR/scripts/refresh-doc-index.sh"

if ! command -v python3 >/dev/null 2>&1 && ! command -v python >/dev/null 2>&1; then
    echo "SKIP: python3/python not in PATH" >&2
    exit 0
fi
if ! command -v git >/dev/null 2>&1; then
    echo "SKIP: git not in PATH" >&2
    exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

PASS=0
FAIL=0
ERRORS=()

# write_manifest <repo> <size> [section line ...]
write_manifest() {
    local repo="$1" size="$2"
    shift 2
    mkdir -p "$repo/docs/.index"
    {
        echo '_meta: {schema: "1.0.0", generated: "2026-07-02", docs: 2, size_mb: 0.00}'
        echo 'documents:'
        echo '  - path: "docs/a.md"'
        echo '    title: "Fixture"'
        echo "    size: $size"
        echo '    tags: []'
        if [ "$#" -eq 0 ]; then
            echo '    sections: []'
        else
            echo '    sections:'
            for section in "$@"; do
                echo "      - $section"
            done
        fi
        echo '  - path: "docs/b.md"'
        echo '    title: "Untouched"'
        echo '    size: 5'
        echo '    tags: []'
        echo '    sections: []'
    } > "$repo/docs/.index/manifest.yaml"
}

# new_repo <name> <git|plain>: a repo with docs/b.md of 5 bytes
new_repo() {
    local repo="$WORK/$1"
    mkdir -p "$repo/docs"
    printf 'hello' > "$repo/docs/b.md"
    if [ "$2" = "git" ]; then
        git -C "$repo" init -q
    fi
    echo "$repo"
}

commit_all() {
    # A line-ending notice from a local autocrlf setting is not part of the test.
    git -C "$1" add -A 2>/dev/null
    git -C "$1" -c user.name=test -c user.email=test@example.invalid \
        -c core.hooksPath=/dev/null commit -q -m "test: base"
}

assert_exit() {
    local expected="$1" actual="$2" label="$3"
    if [ "$actual" -eq "$expected" ]; then
        PASS=$((PASS + 1))
        echo "  PASS: $label"
    else
        FAIL=$((FAIL + 1))
        ERRORS+=("FAIL: $label -- expected exit $expected, got $actual")
        echo "  FAIL: $label (expected $expected, got $actual)"
    fi
}

assert_contains() {
    local needle="$1" haystack="$2" label="$3"
    if echo "$haystack" | grep -Fq -- "$needle"; then
        PASS=$((PASS + 1))
        echo "  PASS: $label"
    else
        FAIL=$((FAIL + 1))
        ERRORS+=("FAIL: $label -- did not contain '$needle': $haystack")
        echo "  FAIL: $label"
    fi
}

assert_absent() {
    local needle="$1" haystack="$2" label="$3"
    if echo "$haystack" | grep -Fq -- "$needle"; then
        FAIL=$((FAIL + 1))
        ERRORS+=("FAIL: $label -- contained '$needle': $haystack")
        echo "  FAIL: $label"
    else
        PASS=$((PASS + 1))
        echo "  PASS: $label"
    fi
}

echo "=== refresh-doc-index.sh tests ==="

# 1. No sections: only the size changes, and other entries stay as they are.
REPO="$(new_repo size plain)"
printf 'hello world' > "$REPO/docs/a.md"
write_manifest "$REPO" 5
out=$(bash "$REFRESH" "$REPO" 2>&1); rc=$?
manifest=$(cat "$REPO/docs/.index/manifest.yaml")
assert_exit 0 "$rc" "size drift is refreshed"
assert_contains "size: 11" "$manifest" "size is the new byte length"
assert_contains "updated docs/a.md: size" "$out" "size update is reported"
assert_contains "size: 5" "$manifest" "untouched entry keeps its size"
out=$(bash "$REFRESH" "$REPO" 2>&1); rc=$?
assert_exit 0 "$rc" "second run exits 0"
assert_contains "0 entries changed" "$out" "second run changes nothing"

# 2. The entry reproduces from the base version: sections are rebuilt, so a
#    new heading is added and the ends follow.
REPO="$(new_repo rebuilt git)"
printf '# T\n\n## A\ntext\n\n## B\ntext\n' > "$REPO/docs/a.md"
write_manifest "$REPO" 26 '{h: "T", l: 1, e: 2}' '{h: "A", l: 3, e: 5}' '{h: "B", l: 6, e: 7}'
commit_all "$REPO"
printf '# T\n\n## A\ntext\n\n## New\nmore\n\n## B\ntext\n' > "$REPO/docs/a.md"
out=$(bash "$REFRESH" "$REPO" 2>&1); rc=$?
manifest=$(cat "$REPO/docs/.index/manifest.yaml")
assert_exit 0 "$rc" "reproducible entry is rebuilt"
assert_contains "sections rebuilt" "$out" "rebuild is reported"
assert_contains '{h: "New", l: 6, e: 8}' "$manifest" "new heading is added"
assert_contains '{h: "B", l: 9, e: 10}' "$manifest" "later heading moves"
assert_contains "size: 39" "$manifest" "rebuilt entry has the new size"

# 3. The entry indexes only some headings: they move, nothing is added, and
#    an end that ran to the next indexed heading still does.
REPO="$(new_repo moved git)"
printf '# T\n\n## A\ntext\n\n## B\ntext\n\n## C\nend\n' > "$REPO/docs/a.md"
write_manifest "$REPO" 36 '{h: "A", l: 3, e: 4}' '{h: "C", l: 9, e: 10}'
commit_all "$REPO"
printf '# T\nintro\nintro\n\n## A\ntext\n\n## B\ntext\n\n## C\nend\n' > "$REPO/docs/a.md"
out=$(bash "$REFRESH" "$REPO" 2>&1); rc=$?
manifest=$(cat "$REPO/docs/.index/manifest.yaml")
assert_exit 0 "$rc" "partly indexed entry is moved"
assert_contains "sections moved" "$out" "move is reported"
assert_contains '{h: "A", l: 5, e: 6}' "$manifest" "indexed heading moves with its end"
assert_contains '{h: "C", l: 11, e: 12}' "$manifest" "last indexed heading ends at the last line"
assert_absent '{h: "B"' "$manifest" "unindexed heading is not added"

# 4. --check reports drift, exits 1 and writes nothing.
REPO="$(new_repo check plain)"
printf 'hello world' > "$REPO/docs/a.md"
write_manifest "$REPO" 5
before=$(cat "$REPO/docs/.index/manifest.yaml")
out=$(bash "$REFRESH" --check "$REPO" 2>&1); rc=$?
assert_exit 1 "$rc" "--check exits 1 on drift"
assert_contains "would update docs/a.md" "$out" "--check names the entry"
if [ "$before" = "$(cat "$REPO/docs/.index/manifest.yaml")" ]; then
    PASS=$((PASS + 1)); echo "  PASS: --check writes nothing"
else
    FAIL=$((FAIL + 1)); ERRORS+=("FAIL: --check changed the manifest"); echo "  FAIL: --check writes nothing"
fi

# 5. An indexed heading is gone: the entry is left alone and the run fails.
REPO="$(new_repo gone plain)"
printf '# T\n\n## Other\ntext\n' > "$REPO/docs/a.md"
write_manifest "$REPO" 99 '{h: "Removed", l: 3, e: 4}'
out=$(bash "$REFRESH" "$REPO" 2>&1); rc=$?
manifest=$(cat "$REPO/docs/.index/manifest.yaml")
assert_exit 1 "$rc" "missing indexed heading fails"
assert_contains "an indexed heading is gone" "$out" "missing heading is reported"
assert_contains "size: 99" "$manifest" "failed entry keeps its size"
assert_contains '{h: "Removed", l: 3, e: 4}' "$manifest" "failed entry keeps its sections"

# 6. When an indexed heading has to move, a heading outside a code fence is
#    preferred to the same text inside one.
REPO="$(new_repo fence plain)"
printf 'intro\n```\n## Run\n```\n\n## Run\ntext\n' > "$REPO/docs/a.md"
write_manifest "$REPO" 1 '{h: "Run", l: 1, e: 2}'
out=$(bash "$REFRESH" "$REPO" 2>&1); rc=$?
manifest=$(cat "$REPO/docs/.index/manifest.yaml")
assert_exit 0 "$rc" "fenced duplicate is handled"
assert_contains '{h: "Run", l: 6, e: 7}' "$manifest" "heading outside the fence is preferred"

# 7. A file git stores with LF but that sits in the tree with CRLF is
#    measured at its LF size.
REPO="$(new_repo crlf git)"
printf '* text eol=lf\n' > "$REPO/.gitattributes"
printf 'one\ntwo\n' > "$REPO/docs/a.md"
write_manifest "$REPO" 1
commit_all "$REPO"
printf 'one\r\ntwo\r\n' > "$REPO/docs/a.md"
if git -C "$REPO" ls-files --eol -- docs/a.md | grep -q 'w/crlf'; then
    out=$(bash "$REFRESH" "$REPO" 2>&1); rc=$?
    manifest=$(cat "$REPO/docs/.index/manifest.yaml")
    assert_exit 0 "$rc" "CRLF working copy is refreshed"
    assert_contains "size: 8" "$manifest" "size is the LF byte length"
else
    echo "  SKIP: CRLF working copy (git did not report w/crlf)"
fi

# 8. Usage errors.
out=$(bash "$REFRESH" --nope 2>&1); rc=$?
assert_exit 2 "$rc" "unknown option exits 2"
out=$(bash "$REFRESH" "$WORK/absent" 2>&1); rc=$?
assert_exit 2 "$rc" "missing manifest exits 2"

echo ""
echo "=== Summary ==="
echo "  $PASS passed, $FAIL failed"
if [ "${#ERRORS[@]}" -gt 0 ]; then
    echo ""
    echo "Errors:"
    for err in "${ERRORS[@]}"; do
        echo "  $err"
    done
    exit 1
fi
exit 0
