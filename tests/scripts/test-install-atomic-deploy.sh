#!/bin/bash
# Regression test for issue #813.
#
# Verifies that scripts/install.sh publishes ~/.claude/settings.json only after
# runtime hook deployment succeeds. A hook deployment failure must leave the
# previously installed settings.json untouched.
#
# Run: bash tests/scripts/test-install-atomic-deploy.sh

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

PASS=0
FAIL=0
ERRORS=()

pass() {
    PASS=$((PASS + 1))
    echo "  PASS: $1"
}

fail() {
    FAIL=$((FAIL + 1))
    ERRORS+=("$1")
    echo "  FAIL: $1"
}

assert_true() {
    local label="$1"
    if eval "$2"; then
        pass "$label"
    else
        fail "$label"
    fi
}

make_fake_bin() {
    local dir="$1"
    mkdir -p "$dir"
    cat > "$dir/claude" <<'SH'
#!/bin/sh
echo "claude test"
SH
    chmod +x "$dir/claude"
}

make_fixture() {
    local fixture="$1"
    local lib

    mkdir -p \
        "$fixture/scripts/lib" \
        "$fixture/global" "$fixture/adapters/claude/hooks" "$fixture/core/guards/lib" \
        "$fixture/hooks/lib"

    cp "$REPO_ROOT/scripts/install.sh" "$fixture/scripts/install.sh"
    cp "$REPO_ROOT/scripts/install-manifest.sh" "$fixture/scripts/install-manifest.sh"
    cp "$REPO_ROOT/scripts/lib/install-prompts.sh" "$fixture/scripts/lib/install-prompts.sh"
    # The shared instructions install.sh renders (#1079).
    cp "$REPO_ROOT/scripts/lib/shared-instructions.sh" "$fixture/scripts/lib/shared-instructions.sh"
    cp "$REPO_ROOT/scripts/lib/shared-rules.sh" "$fixture/scripts/lib/shared-rules.sh"
    cp "$REPO_ROOT/scripts/lib/shared-skills.sh" "$fixture/scripts/lib/shared-skills.sh"
    mkdir -p "$fixture/core/instructions"
    cp "$REPO_ROOT"/core/instructions/*.md.tmpl "$fixture/core/instructions/"

    cat > "$fixture/global/settings.json" <<'JSON'
{
  "fixture": "bash"
}
JSON
    cat > "$fixture/adapters/claude/hooks/example.sh" <<'SH'
#!/bin/sh
exit 0
SH
    for lib in tokenize-shell.sh timeout-wrapper.sh; do
        cat > "$fixture/core/guards/lib/$lib" <<'SH'
#!/bin/sh
return 0 2>/dev/null || exit 0
SH
    done
    for lib in validate-commit-message.sh validate-language.sh validate-traceability.sh; do
        cat > "$fixture/hooks/lib/$lib" <<'SH'
#!/bin/sh
return 0 2>/dev/null || exit 0
SH
    done
}

run_install() {
    local home_dir="$1" fixture="$2" fake_bin="$3"
    env \
        HOME="$home_dir" \
        USERPROFILE="$home_dir" \
        PATH="$fake_bin:$PATH" \
        AGENT_LANGUAGE=english \
        CONTENT_LANGUAGE=english \
        INSTALL_NPM=n \
        INSTALL_TOOLS=claude \
        bash "$fixture/scripts/install.sh" --type 1 --yes >"$OUTPUT" 2>&1
}

WORK="$(mktemp -d "${TMPDIR:-/tmp}/install-atomic.XXXXXX" 2>/dev/null || mktemp -d)"
OUTPUT="$WORK/install-atomic-bash.out"
trap 'rm -rf "$WORK"' EXIT

echo "=== Clone installer atomic deploy test (bash, #813) ==="
echo ""

fake_bin="$WORK/fake-bin"
make_fake_bin "$fake_bin"

success_fixture="$WORK/success-fixture"
success_home="$WORK/success-home"
make_fixture "$success_fixture"
mkdir -p "$success_home"

if run_install "$success_home" "$success_fixture" "$fake_bin"; then
    pass "successful hook deployment exits 0"
else
    fail "successful hook deployment exits 0"
    sed 's/^/    /' "$OUTPUT"
fi

assert_true "settings.json published after successful hook deployment" \
    "grep -q '\"fixture\": \"bash\"' '$success_home/.claude/settings.json'"
assert_true "top-level hook deployed executable" \
    "[ -x '$success_home/.claude/hooks/example.sh' ]"
assert_true "hook lib deployed executable" \
    "[ -x '$success_home/.claude/hooks/lib/tokenize-shell.sh' ]"
assert_true "shared validator lib deployed executable" \
    "[ -x '$success_home/.claude/hooks/lib/validate-traceability.sh' ]"
if command -v jq >/dev/null 2>&1; then
    assert_true "staged settings receive agent language update" \
        "[ \"\$(jq -r '.language' '$success_home/.claude/settings.json')\" = 'english' ]"
fi

failure_fixture="$WORK/failure-fixture"
failure_home="$WORK/failure-home"
make_fixture "$failure_fixture"
mkdir -p "$failure_home/.claude"
printf '%s\n' '{"sentinel":"keep"}' > "$failure_home/.claude/settings.json"
printf '%s\n' 'not a directory' > "$failure_home/.claude/hooks"

set +e
run_install "$failure_home" "$failure_fixture" "$fake_bin"
rc=$?

if [ "$rc" -ne 0 ]; then
    pass "failed hook deployment exits non-zero"
else
    fail "failed hook deployment exits non-zero"
fi

assert_true "existing settings.json preserved when hook deployment fails" \
    "grep -q '\"sentinel\":\"keep\"' '$failure_home/.claude/settings.json'"
assert_true "staged settings temp removed after hook deployment failure" \
    "! find '$failure_home/.claude' -maxdepth 1 -name '.settings.json.tmp.*' | grep -q ."
assert_true "hook deployment failure reports blocked settings publication" \
    "grep -q 'settings.json을 변경하지 않았습니다' '$OUTPUT'"

missing_lib_fixture="$WORK/missing-lib-fixture"
missing_lib_home="$WORK/missing-lib-home"
make_fixture "$missing_lib_fixture"
rm -f "$missing_lib_fixture/core/guards/lib/tokenize-shell.sh"
mkdir -p "$missing_lib_home/.claude"
printf '%s\n' '{"sentinel":"missing-lib"}' > "$missing_lib_home/.claude/settings.json"

set +e
run_install "$missing_lib_home" "$missing_lib_fixture" "$fake_bin"
rc=$?

if [ "$rc" -ne 0 ]; then
    pass "missing required runtime lib exits non-zero"
else
    fail "missing required runtime lib exits non-zero"
fi

assert_true "existing settings.json preserved when required runtime lib is missing" \
    "grep -q '\"sentinel\":\"missing-lib\"' '$missing_lib_home/.claude/settings.json'"
assert_true "missing runtime lib failure reports blocked settings publication" \
    "grep -q 'settings.json을 변경하지 않았습니다' '$OUTPUT'"

# Temp files of the settings helpers (#1056). The shim stands in for a
# sandbox that allows writes under TMPDIR only; with MKTEMP_SHIM_DENY_ALL it
# refuses every temp file. The live settings.json holds a machine-local key,
# so the installer has a merged file to write.
if command -v jq >/dev/null 2>&1; then
    shim_bin="$WORK/shim-bin"
    mkdir -p "$shim_bin"
    cp "$REPO_ROOT/tests/scripts/lib/mktemp-sandbox-shim.sh" "$shim_bin/mktemp"
    chmod +x "$shim_bin/mktemp"
    MKTEMP_SHIM_REAL="$(command -v mktemp)"
    : "${TMPDIR:=/tmp}"
    export MKTEMP_SHIM_REAL TMPDIR

    tmpdir_only_fixture="$WORK/tmpdir-only-fixture"
    tmpdir_only_home="$WORK/tmpdir-only-home"
    make_fixture "$tmpdir_only_fixture"
    mkdir -p "$tmpdir_only_home/.claude"
    printf '%s\n' '{"sentinel":"local"}' > "$tmpdir_only_home/.claude/settings.json"
    if run_install "$tmpdir_only_home" "$tmpdir_only_fixture" "$shim_bin:$fake_bin"; then
        pass "writes under TMPDIR only: the install exits 0"
    else
        fail "writes under TMPDIR only: the install exits 0"
        sed 's/^/    /' "$OUTPUT"
    fi
    assert_true "writes under TMPDIR only: the profile is published with the machine-local key" \
        "[ \"\$(jq -r '.fixture + \"/\" + .sentinel' '$tmpdir_only_home/.claude/settings.json')\" = 'bash/local' ]"

    no_temp_fixture="$WORK/no-temp-fixture"
    no_temp_home="$WORK/no-temp-home"
    make_fixture "$no_temp_fixture"
    mkdir -p "$no_temp_home/.claude"
    printf '%s\n' '{"sentinel":"keep"}' > "$no_temp_home/.claude/settings.json"
    MKTEMP_SHIM_DENY_ALL=1 run_install "$no_temp_home" "$no_temp_fixture" "$shim_bin:$fake_bin"
    rc=$?
    if [ "$rc" -ne 0 ]; then
        pass "no temp file: the install exits non-zero"
    else
        fail "no temp file: the install exits non-zero"
    fi
    assert_true "no temp file: the existing settings.json is byte for byte the same" \
        "[ \"\$(cat '$no_temp_home/.claude/settings.json')\" = '{\"sentinel\":\"keep\"}' ]"
    assert_true "no temp file: the staged settings file is removed" \
        "! find '$no_temp_home/.claude' -maxdepth 1 -name '.settings.json.tmp.*' | grep -q ."
    assert_true "no temp file: the failure names the temp file and the unchanged settings.json" \
        "grep -q 'cannot create a temp file' '$OUTPUT' && grep -q 'settings.json was not changed' '$OUTPUT'"
    assert_true "no temp file: the install does not report settings.json as installed" \
        "! grep -q 'settings.json) 설치 완료' '$OUTPUT'"
else
    echo "  SKIP: no jq, so the settings helpers do nothing here"
fi

echo ""
echo "=== Results: ${PASS} passed, ${FAIL} failed ==="

if [ "$FAIL" -gt 0 ]; then
    echo ""
    echo "Errors:"
    for err in "${ERRORS[@]}"; do
        echo "  - $err"
    done
    exit 1
fi

exit 0
