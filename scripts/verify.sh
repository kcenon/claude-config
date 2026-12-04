#!/bin/bash

# Claude Configuration Verification Tool
# =======================================
# 백업의 무결성과 완전성을 확인하는 스크립트

set -euo pipefail

# 색상 정의
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# 스크립트 디렉토리
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
BACKUP_DIR="$(dirname "$SCRIPT_DIR")"

# --project-dir <dir>: installed project to compare with project/. When
# omitted, the current directory is used if it holds a project install
# manifest and is not this checkout; otherwise the comparison is skipped.
#
# --tools claude,codex: the adapters to compare with the repository (#1083),
# each after the shared tree in ~/.agents, with a summary per tool. Without
# it, the tools this repository installed (their install manifest exists),
# or claude when there is none. The checks of the repository and of ~/.claude
# run only when claude is among them. --codex (claude,codex) and --codex-only
# (codex) are the names of #1078 for the same.
PROJECT_DIR=""
VERIFY_TOOLS=""
while [ $# -gt 0 ]; do
    case "$1" in
        --codex)
            VERIFY_TOOLS="claude,codex"
            shift
            ;;
        --codex-only)
            VERIFY_TOOLS="codex"
            shift
            ;;
        --tools)
            [ $# -ge 2 ] || { echo "--tools needs a list, such as claude,codex" >&2; exit 2; }
            VERIFY_TOOLS="$2"
            shift 2
            ;;
        --tools=*)
            VERIFY_TOOLS="${1#*=}"
            shift
            ;;
        --project-dir)
            [ $# -ge 2 ] || { echo "--project-dir needs a directory" >&2; exit 2; }
            PROJECT_DIR="$2"
            shift 2
            ;;
        --project-dir=*)
            PROJECT_DIR="${1#*=}"
            shift
            ;;
        -h | --help)
            echo "usage: $0 [--project-dir <dir>] [--tools claude,codex | --codex | --codex-only]"
            exit 0
            ;;
        *)
            echo "unknown argument: $1" >&2
            exit 2
            ;;
    esac
done

echo -e "${BLUE}"
cat << 'EOF'
╔═══════════════════════════════════════════════════════════════╗
║                                                               ║
║       Claude Configuration Verification Tool                 ║
║                                                               ║
╚═══════════════════════════════════════════════════════════════╝
EOF
echo -e "${NC}"

# 함수 정의
info() { echo -e "${BLUE}ℹ️  $1${NC}"; }
success() { echo -e "${GREEN}✅ $1${NC}"; }
warning() { echo -e "${YELLOW}⚠️  $1${NC}"; }
error() { echo -e "${RED}❌ $1${NC}"; }

# 카운터
TOTAL_CHECKS=0
PASSED_CHECKS=0
FAILED_CHECKS=0

# 검증 함수
check_file() {
    local file="$1"
    local desc="$2"
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))

    if [ -f "$file" ]; then
        local size=$(wc -c < "$file" | tr -d ' ')
        success "$desc (${size} bytes)"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
        return 0
    else
        error "$desc (없음)"
        FAILED_CHECKS=$((FAILED_CHECKS + 1))
        return 1
    fi
}

check_dir() {
    local dir="$1"
    local desc="$2"
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))

    if [ -d "$dir" ]; then
        local count=$(find "$dir" -type f | wc -l | tr -d ' ')
        success "$desc (${count} 파일)"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
        return 0
    else
        error "$desc (없음)"
        FAILED_CHECKS=$((FAILED_CHECKS + 1))
        return 1
    fi
}

check_executable() {
    local file="$1"
    local desc="$2"
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))

    if [ -x "$file" ]; then
        success "$desc (실행 가능)"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
        return 0
    else
        warning "$desc (실행 권한 없음)"
        FAILED_CHECKS=$((FAILED_CHECKS + 1))
        return 1
    fi
}

# npm 패키지 확인 (경고만, 실패 카운터 미포함)
WARNING_CHECKS=0
check_npm_package() {
    local pkg="$1"
    local desc="$2"
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))

    if command -v "$pkg" &> /dev/null; then
        local version
        # stdin is closed because a statusline command such as
        # claude-limitline ignores --version and waits for input (#944).
        version=$("$pkg" --version < /dev/null 2>/dev/null || echo "unknown")
        success "$desc (v${version})"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
        return 0
    else
        warning "$desc (미설치 - 선택사항)"
        WARNING_CHECKS=$((WARNING_CHECKS + 1))
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
        return 1
    fi
}

# Import 문법 검증 함수
# Claude Code의 @import 문법은 상대 경로에 ./ 접두사가 필요합니다.
# 올바른 예: @./path/to/file.md, @~/path/to/file.md, @/absolute/path.md
# 잘못된 예: @path/to/file.md (./가 없음)
validate_import_syntax() {
    local file="$1"
    local invalid_imports

    # @로 시작하되 ./, ~/, /, http로 시작하지 않는 import 찾기
    # 단, 예제 구문(@load:, @skip:, @focus:, @context:)과 Python 데코레이터(@app., @pytest. 등)는 제외
    # @AGENTS.md는 Claude Code 문서가 쓰는 형태 그대로 허용 (#1079)
    invalid_imports=$(grep -n '^@[^./~@]' "$file" 2>/dev/null | grep -v '^[0-9]*:@AGENTS\.md$' | grep -v '^@https' | grep -v '^@load:' | grep -v '^@skip:' | grep -v '^@focus:' | grep -v '^@context:' | grep -v '@app\.' | grep -v '@pytest\.' | grep -v '@limiter\.' | grep -v '@before_' | grep -v '@after_' || true)

    if [ -n "$invalid_imports" ]; then
        error "Invalid import syntax in $file"
        echo "  Use @./path for relative or @~/path for home directory"
        echo "  Found:"
        echo "$invalid_imports" | while read -r line; do
            echo "    $line"
        done
        return 1
    fi
    return 0
}

# Which tools to check (#1083); the functions are in install-prompts.sh.
# shellcheck disable=SC1091
. "$BACKUP_DIR/scripts/lib/install-prompts.sh"
if [ -z "$VERIFY_TOOLS" ]; then
    [ ! -f "$HOME/.claude/.install-manifest.json" ] || VERIFY_TOOLS="claude"
    [ ! -f "${CODEX_HOME:-$HOME/.codex}/.install-manifest.json" ] || VERIFY_TOOLS="${VERIFY_TOOLS:+$VERIFY_TOOLS,}codex"
fi
VERIFY_TOOLS="$(normalize_install_tools "${VERIFY_TOOLS:-claude}")" || exit 2
info "Tools: $VERIFY_TOOLS (choose with --tools claude,codex)"
if install_tools_has "$VERIFY_TOOLS" codex; then
    # shellcheck disable=SC1091
    . "$BACKUP_DIR/scripts/lib/codex-target.sh"
fi

SYNC_TOTAL=0
SYNC_OK=0
SYNC_DIFF=0
SYNC_MISS=0

# File content as the installers leave it: a UTF-8 BOM dropped and CR removed
# (the PowerShell installer rewrites every .sh with LF endings).
_sync_text() {
    LC_ALL=C sed "1s/^$(printf '\357\273\277')//" "$1" | tr -d '\r'
}

# Compare a source file with its installed counterpart
check_sync() {
    local src="$1"
    local dst="$2"
    local label="$3"
    SYNC_TOTAL=$((SYNC_TOTAL + 1))

    if [ ! -f "$dst" ]; then
        warning "MISS: $label"
        SYNC_MISS=$((SYNC_MISS + 1))
    elif cmp -s <(_sync_text "$src") <(_sync_text "$dst"); then
        success "SYNC: $label"
        SYNC_OK=$((SYNC_OK + 1))
    else
        error "DIFF: $label"
        SYNC_DIFF=$((SYNC_DIFF + 1))
    fi
}

# A rule rendered from X.md.tmpl at install time carries the chosen language
# policy, so it cannot equal any source file. Check instead that it exists and
# that no placeholder or tmpl-contract marker survived the rendering.
check_sync_rendered() {
    local dst="$1"
    local label="$2"
    SYNC_TOTAL=$((SYNC_TOTAL + 1))

    if [ ! -f "$dst" ]; then
        warning "MISS: $label"
        SYNC_MISS=$((SYNC_MISS + 1))
    elif grep -qE '\{\{[A-Z_]+\}\}|tmpl-contract' "$dst"; then
        error "DIFF: $label (unrendered placeholder)"
        SYNC_DIFF=$((SYNC_DIFF + 1))
    else
        success "SYNC: $label (rendered)"
        SYNC_OK=$((SYNC_OK + 1))
    fi
}

# check_sync_tree <src_dir> <dst_dir> <label_prefix> <depth> <name pattern>...
# Compares the files under src_dir that match a pattern with their copies
# under dst_dir. depth is "top" (non-recursive, like the hook copies) or "all"
# (like manifest_copy_tree). The installers render X.md.tmpl over its X.md
# sibling, so X.md is checked with check_sync_rendered instead.
check_sync_tree() {
    local src_dir="$1" dst_dir="$2" prefix="$3" depth="$4"
    shift 4
    [ -d "$src_dir" ] || return 0

    local find_args=("$src_dir")
    [ "$depth" = "top" ] && find_args+=(-maxdepth 1)
    find_args+=(-type f "(")
    local pat first=1
    for pat in "$@"; do
        [ "$first" -eq 1 ] || find_args+=(-o)
        find_args+=(-name "$pat")
        first=0
    done
    find_args+=(")")

    local src_file rel
    while IFS= read -r src_file; do
        rel="${src_file#"$src_dir"/}"
        case "$rel" in
            *.md.tmpl)
                check_sync_rendered "$dst_dir/${rel%.tmpl}" "$prefix/${rel%.tmpl}"
                continue
                ;;
        esac
        [ -f "$src_file.tmpl" ] && continue
        check_sync "$src_file" "$dst_dir/$rel" "$prefix/$rel"
    done < <(find "${find_args[@]}" | LC_ALL=C sort)
}

# verify_shared_tree: the shared tree every tool builds on (#1079, #1080,
# #1082), counted into the SYNC_* totals and into SHARED_OK, SHARED_DIFF and
# SHARED_MISS for the summary per tool. ~/.agents/instructions.md is rendered
# for the policy ~/.claude/settings.json records, english when it records
# none. With "any" and no recorded policy (a Codex-only machine) it counts
# when it is the render of any policy, as ~/.codex/AGENTS.md does.
verify_shared_tree() {
    local ok0="$SYNC_OK" diff0="$SYNC_DIFF" miss0="$SYNC_MISS" policy rendered dst="$HOME/.agents/instructions.md" skill p
    policy="$(read_settings_content_language "$HOME/.claude/settings.json" || true)"
    if ! rendered="$(mktemp "${TMPDIR:-/tmp}/verify-shared.XXXXXX" 2>&1)"; then
        SYNC_TOTAL=$((SYNC_TOTAL + 1))
        error "FAIL: ~/.agents/instructions.md -- could not render the template: $(printf '%s' "$rendered" | tr '\n' ' ')"
        SYNC_DIFF=$((SYNC_DIFF + 1))
        rendered=""
    elif [ -z "$policy" ] && [ "${1:-}" = "any" ] && [ -f "$dst" ]; then
        policy="english"
        while IFS= read -r p; do
            CONTENT_LANGUAGE="$p" render_policy_tmpl "$BACKUP_DIR/core/instructions/global.md.tmpl" "$rendered"
            if cmp -s <(_sync_text "$rendered") <(_sync_text "$dst"); then policy="$p"; break; fi
        done < <(all_policy_values)
    fi
    if [ -n "$rendered" ]; then
        CONTENT_LANGUAGE="${policy:-english}" render_policy_tmpl "$BACKUP_DIR/core/instructions/global.md.tmpl" "$rendered"
        check_sync "$rendered" "$dst" "~/.agents/instructions.md (rendered: ${policy:-english})"
        rm -f "$rendered"
    fi
    # The rule files the shared instructions name (#1082).
    check_sync_tree "$BACKUP_DIR/core/rules" "$HOME/.agents/rules" "~/.agents/rules" all "*"
    # The global shared skills, which Codex reads there (#1080).
    # shellcheck disable=SC1091
    . "$BACKUP_DIR/scripts/lib/shared-skills.sh"
    for skill in $(shared_skill_names "$BACKUP_DIR" global); do
        check_sync_tree "$BACKUP_DIR/core/skills/$skill" "$HOME/.agents/skills/$skill" "~/.agents/skills/$skill" all "*"
    done
    SHARED_OK=$((SYNC_OK - ok0))
    SHARED_DIFF=$((SYNC_DIFF - diff0))
    SHARED_MISS=$((SYNC_MISS - miss0))
}

# tool_summary_line <label> <ok> <diff> <miss>
tool_summary_line() {
    echo "  $1: $(($2 + $3 + $4)) checks, in sync: $2, different: $3, missing: $4"
}

# Without claude: the shared tree and the Codex adapter, with their own
# summary; the checks of the repository and of ~/.claude do not run.
if ! install_tools_has "$VERIFY_TOOLS" claude; then
    echo ""
    echo "======================================================"
    info "Shared tree (source vs $HOME/.agents)"
    echo "======================================================"
    echo ""
    verify_shared_tree any
    echo ""
    echo "======================================================"
    info "Codex CLI target (source vs $(codex_target_home))"
    echo "======================================================"
    echo ""
    verify_codex_target "$BACKUP_DIR"
    echo ""
    tool_summary_line "Shared tree (~/.agents)" "$SHARED_OK" "$SHARED_DIFF" "$SHARED_MISS"
    tool_summary_line "Codex CLI ($(codex_target_home))" "$CODEX_VERIFY_OK" "$CODEX_VERIFY_DIFF" "$CODEX_VERIFY_MISS"
    if [ $((SHARED_DIFF + SHARED_MISS + CODEX_VERIFY_DIFF + CODEX_VERIFY_MISS)) -gt 0 ]; then
        echo ""
        warning "The installed files differ from the source. Reinstall them: ./scripts/install.sh --tools codex"
        exit 1
    fi
    success "The shared tree and the Codex target match the source."
    exit 0
fi

# 백업 디렉토리 구조 검증
echo ""
echo "======================================================"
info "백업 구조 검증"
echo "======================================================"
echo ""

echo "📂 디렉토리 구조:"
check_dir "$BACKUP_DIR/global" "글로벌 설정 디렉토리"
check_dir "$BACKUP_DIR/project" "프로젝트 설정 디렉토리"
check_dir "$BACKUP_DIR/scripts" "스크립트 디렉토리"

# 글로벌 설정 파일 검증
echo ""
echo "======================================================"
info "글로벌 설정 파일 검증"
echo "======================================================"
echo ""

check_file "$BACKUP_DIR/global/CLAUDE.md" "CLAUDE.md"
check_file "$BACKUP_DIR/global/commit-settings.md" "commit-settings.md"
check_file "$BACKUP_DIR/core/instructions/global.md.tmpl" "core/instructions/global.md.tmpl (shared instructions)"
check_file "$BACKUP_DIR/core/instructions/project.md.tmpl" "core/instructions/project.md.tmpl (project AGENTS.md)"
check_file "$BACKUP_DIR/global/settings.json" "settings.json (Hook 설정)"
check_file "$BACKUP_DIR/global/ccstatusline/settings.json" "ccstatusline/settings.json (설치 대상: ~/.config/ccstatusline/)"

# JSON 유효성 검사
if [ -f "$BACKUP_DIR/global/settings.json" ]; then
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
    if python3 -m json.tool "$BACKUP_DIR/global/settings.json" > /dev/null 2>&1; then
        success "settings.json JSON 유효성 검사 통과"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        error "settings.json JSON 유효성 검사 실패"
        FAILED_CHECKS=$((FAILED_CHECKS + 1))
    fi
fi

# Core guard library check (issue #586 regression guard). Catches a tree that
# ships without the .sh libraries install.sh / install.ps1 deploy from
# core/guards/lib/ to ~/.claude/hooks/lib/ (#1077): the core
# dangerous-command-guard sources tokenize-shell.sh and the core
# merge-gate-guard sources timeout-wrapper.sh, so a missing file weakens the
# Bash-channel guards.
check_file "$BACKUP_DIR/core/guards/lib/tokenize-shell.sh" "core/guards/lib/tokenize-shell.sh"
check_file "$BACKUP_DIR/core/guards/lib/timeout-wrapper.sh" "core/guards/lib/timeout-wrapper.sh"

# 프로젝트 설정 파일 검증
echo ""
echo "======================================================"
info "프로젝트 설정 파일 검증"
echo "======================================================"
echo ""

check_file "$BACKUP_DIR/project/CLAUDE.md" "프로젝트 CLAUDE.md"
check_dir "$BACKUP_DIR/project/.claude" ".claude 디렉토리"
check_dir "$BACKUP_DIR/project/.claude/rules" ".claude/rules 디렉토리"
check_dir "$BACKUP_DIR/project/.claude/reference" ".claude/reference 디렉토리"
check_file "$BACKUP_DIR/project/.claude/settings.json" "프로젝트 settings.json (권한 설정)"

# 프로젝트 settings.json JSON 유효성 검사
if [ -f "$BACKUP_DIR/project/.claude/settings.json" ]; then
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
    if python3 -m json.tool "$BACKUP_DIR/project/.claude/settings.json" > /dev/null 2>&1; then
        success "프로젝트 settings.json JSON 유효성 검사 통과"
        PASSED_CHECKS=$((PASSED_CHECKS + 1))
    else
        error "프로젝트 settings.json JSON 유효성 검사 실패"
        FAILED_CHECKS=$((FAILED_CHECKS + 1))
    fi
fi

# Skills 디렉토리 검증
echo ""
echo "======================================================"
info "Skills 디렉토리 검증"
echo "======================================================"
echo ""

check_dir "$BACKUP_DIR/project/.claude/skills" "skills 디렉토리"

# 각 Skill의 SKILL.md 파일 존재 확인
if [ -d "$BACKUP_DIR/project/.claude/skills" ]; then
    for skill_dir in "$BACKUP_DIR/project/.claude/skills"/*/; do
        if [ -d "$skill_dir" ]; then
            skill_name=$(basename "$skill_dir")
            TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
            if [ -f "${skill_dir}SKILL.md" ]; then
                success "${skill_name}/SKILL.md 존재"
                PASSED_CHECKS=$((PASSED_CHECKS + 1))
            else
                warning "${skill_name}/SKILL.md 없음"
                FAILED_CHECKS=$((FAILED_CHECKS + 1))
            fi
        fi
    done
fi

if [ -d "$BACKUP_DIR/project/.claude/rules" ]; then
    check_dir "$BACKUP_DIR/project/.claude/rules/coding" "rules/coding"
    check_dir "$BACKUP_DIR/project/.claude/rules/operations" "rules/operations"
    check_dir "$BACKUP_DIR/project/.claude/rules/project-management" "rules/project-management"
    check_dir "$BACKUP_DIR/project/.claude/rules/workflow" "rules/workflow"
    check_dir "$BACKUP_DIR/project/.claude/rules/api" "rules/api"
    check_dir "$BACKUP_DIR/project/.claude/rules/core" "rules/core"
fi

# 스크립트 검증
echo ""
echo "======================================================"
info "스크립트 검증"
echo "======================================================"
echo ""

check_file "$BACKUP_DIR/scripts/install.sh" "install.sh"
check_executable "$BACKUP_DIR/scripts/install.sh" "install.sh 실행 권한"

check_file "$BACKUP_DIR/scripts/backup.sh" "backup.sh"
check_executable "$BACKUP_DIR/scripts/backup.sh" "backup.sh 실행 권한"

check_file "$BACKUP_DIR/scripts/sync.sh" "sync.sh"
check_executable "$BACKUP_DIR/scripts/sync.sh" "sync.sh 실행 권한"

# npm 패키지 검증 (선택사항)
echo ""
echo "======================================================"
info "npm 패키지 검증 (선택사항)"
echo "======================================================"
echo ""

# A missing optional package returns 1; under set -e that ended the whole
# script here, before the sync section, on every machine without both (#944).
check_npm_package "ccstatusline" "ccstatusline (Statusline 디스플레이)" || true
check_npm_package "claude-limitline" "claude-limitline (사용량 표시)" || true

if [ $WARNING_CHECKS -gt 0 ]; then
    echo ""
    info "누락된 npm 패키지 설치:"
    echo "    npm install -g ccstatusline claude-limitline"
fi

# 문서 검증
echo ""
echo "======================================================"
info "문서 검증"
echo "======================================================"
echo ""

check_file "$BACKUP_DIR/README.md" "README.md"
check_file "$BACKUP_DIR/QUICKSTART.md" "QUICKSTART.md"
check_file "$BACKUP_DIR/HOOKS.md" "HOOKS.md (Hook 가이드)"

# Import 문법 검증
echo ""
echo "======================================================"
info "Import 문법 검증 (@import syntax)"
echo "======================================================"
echo ""

# CLAUDE.md 파일들의 import 문법 검증
IMPORT_CHECK_FILES=(
    "$BACKUP_DIR/global/CLAUDE.md"
    "$BACKUP_DIR/project/CLAUDE.md"
)

for check_file in "${IMPORT_CHECK_FILES[@]}"; do
    if [ -f "$check_file" ]; then
        TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
        if validate_import_syntax "$check_file"; then
            success "$(basename "$(dirname "$check_file")")/$(basename "$check_file") import 문법 검증 통과"
            PASSED_CHECKS=$((PASSED_CHECKS + 1))
        else
            FAILED_CHECKS=$((FAILED_CHECKS + 1))
        fi
    fi
done

# SKILL.md 파일들의 import 문법 검증
if [ -d "$BACKUP_DIR/project/.claude/skills" ]; then
    for skill_file in "$BACKUP_DIR/project/.claude/skills"/*/SKILL.md; do
        if [ -f "$skill_file" ]; then
            skill_name=$(basename "$(dirname "$skill_file")")
            TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
            if validate_import_syntax "$skill_file"; then
                success "skills/${skill_name}/SKILL.md import 문법 검증 통과"
                PASSED_CHECKS=$((PASSED_CHECKS + 1))
            else
                FAILED_CHECKS=$((FAILED_CHECKS + 1))
            fi
        fi
    done
fi

if [ -d "$BACKUP_DIR/plugin/skills" ]; then
    for skill_file in "$BACKUP_DIR/plugin/skills"/*/SKILL.md; do
        if [ -f "$skill_file" ]; then
            skill_name=$(basename "$(dirname "$skill_file")")
            TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
            if validate_import_syntax "$skill_file"; then
                success "plugin/skills/${skill_name}/SKILL.md import 문법 검증 통과"
                PASSED_CHECKS=$((PASSED_CHECKS + 1))
            else
                FAILED_CHECKS=$((FAILED_CHECKS + 1))
            fi
        fi
    done
fi

# 시스템 동기화 검증 (source vs ~/.claude/)
echo ""
echo "======================================================"
info "시스템 동기화 검증 (source vs ~/.claude/)"
echo "======================================================"
echo ""

# A Windows tree (Git Bash / MSYS) is deployed by install.ps1, which ships
# settings.windows.json and the .ps1 hooks as well; POSIX is deployed by
# install.sh.
case "${OS:-}$(uname -s 2> /dev/null)" in
    Windows_NT* | *MINGW* | *MSYS* | *CYGWIN*) windows_tree=1 ;;
    *) windows_tree=0 ;;
esac
if [ "$windows_tree" -eq 1 ]; then
    INSTALL_CMD="./scripts/install.ps1"
else
    INSTALL_CMD="./scripts/install.sh"
fi

# settings.json cannot be diffed against its source profile: the installer
# republishes it through jq (install-manifest.sh) rather than copying bytes,
# so the deployed file is machine-serialized while the profile is
# hand-formatted. What the repo owns here is `permissions` (security) and
# `hooks` (the runtime guards settings.json points at). Scalar preferences
# such as model and effortLevel are machine-local; see issue #915.
check_sync_settings() {
    local src="$1"
    local dst="$2"
    local label="settings.json (hooks + permissions)"
    SYNC_TOTAL=$((SYNC_TOTAL + 1))

    if [ ! -f "$dst" ]; then
        warning "MISS: $label"
        SYNC_MISS=$((SYNC_MISS + 1))
        return
    fi

    if ! command -v python3 > /dev/null 2>&1; then
        SYNC_TOTAL=$((SYNC_TOTAL - 1))
        warning "SKIP: $label (python3 unavailable)"
        return
    fi

    # The installers leave the memory hooks out where memory sync is not set
    # up (#1024), and write the guard ask mode the deployed file holds into it
    # (#1094), so compare with the profile as this machine receives it. The
    # installer's own helper builds it, in a subshell so that the set -e and
    # globals of install-manifest.sh stay out of this script.
    #
    # A step that fails here is reported as what it is. Comparing with the
    # unfiltered profile instead showed a correct install as a difference in
    # hooks, when all that had failed was a temp file (#1056).
    local expected build_error=""
    if ! expected="$(mktemp "${TMPDIR:-/tmp}/verify-settings.XXXXXX" 2>&1)"; then
        build_error="$expected"
        expected=""
    elif ! build_error="$(cp "$src" "$expected" 2>&1)"; then
        [ -n "$build_error" ] || build_error="cannot copy the profile"
    elif build_error="$( ( . "$BACKUP_DIR/scripts/install-manifest.sh" \
            && drop_memory_hooks_unless_synced "$expected" > /dev/null \
            && apply_guard_ask_mode "$expected" "$(guard_ask_mode_of_settings "$dst")" ) 2>&1 )"; then
        build_error=""
        src="$expected"
    elif [ -z "$build_error" ]; then
        build_error="drop_memory_hooks_unless_synced failed"
    fi
    if [ -n "$build_error" ]; then
        [ -z "$expected" ] || rm -f "$expected"
        error "FAIL: $label -- could not build the expected profile: $(printf '%s' "$build_error" | tr '\n' ' ')"
        SYNC_DIFF=$((SYNC_DIFF + 1))
        return
    fi

    local mismatch
    mismatch="$(python3 - "$src" "$dst" <<'PY'
import json, sys

def canon(node):
    # sort_keys makes object key order irrelevant; array order is preserved
    # because hook order within a matcher is significant.
    return json.dumps(node, sort_keys=True, separators=(",", ":"))

def without_notes(node):
    # A `_note` beside a matcher documents the profile and registers nothing.
    # A deployed file loses it when it is rewritten after the install, and the
    # hooks it registers are then still the profile's (#1063).
    if isinstance(node, dict):
        return {k: without_notes(v) for k, v in node.items() if k != "_note"}
    if isinstance(node, list):
        return [without_notes(v) for v in node]
    return node

try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        a = json.load(fh)
    with open(sys.argv[2], encoding="utf-8") as fh:
        b = json.load(fh)
except (OSError, ValueError):
    print("unparseable JSON")
    sys.exit(0)

for key in ("permissions", "hooks"):
    left, right = a.get(key), b.get(key)
    if key == "hooks":
        left, right = without_notes(left), without_notes(right)
    if canon(left) != canon(right):
        print(key)
        sys.exit(0)

# The installers keep the profile's value for each env key the profile names
# and carry over only the keys it lacks (merge_local_settings_keys), so a
# profile key whose deployed value differs is what a reinstall replaces. Keys
# only the deployed file has are machine-local, among them the
# CLAUDE_CONTENT_LANGUAGE the installer writes for the chosen policy (#1062).
profile_env = a.get("env")
deployed_env = b.get("env")
if isinstance(profile_env, dict):
    if not isinstance(deployed_env, dict):
        deployed_env = {}
    for name, value in profile_env.items():
        if name not in deployed_env or canon(deployed_env[name]) != canon(value):
            print("env")
            sys.exit(0)
PY
)"
    [ -z "$expected" ] || rm -f "$expected"

    if [ -z "$mismatch" ]; then
        success "SYNC: $label"
        SYNC_OK=$((SYNC_OK + 1))
    else
        error "DIFF: $label -- $mismatch"
        SYNC_DIFF=$((SYNC_DIFF + 1))
    fi
}

GLOBAL_DST="$HOME/.claude"

# A file deployed from a .tmpl (the shared instructions since #1079) is rendered
# with the content-language policy of the install, so it equals the
# english-canonical .md only under the english policy. Render the template the way
# the installer does (render_policy_tmpl), for the policy the installed
# settings.json records, and compare with that (#974).
# shellcheck disable=SC1091
. "$BACKUP_DIR/scripts/lib/install-prompts.sh"
INSTALLED_CONTENT_LANGUAGE="$(read_settings_content_language "$GLOBAL_DST/settings.json" || true)"
INSTALLED_CONTENT_LANGUAGE="${INSTALLED_CONTENT_LANGUAGE:-english}"

# check_sync_policy_tmpl <src.tmpl> <dst> <label>
check_sync_policy_tmpl() {
    local rendered
    if ! rendered="$(mktemp "${TMPDIR:-/tmp}/verify-render.XXXXXX" 2>&1)"; then
        SYNC_TOTAL=$((SYNC_TOTAL + 1))
        error "FAIL: $3 -- could not render the template: $(printf '%s' "$rendered" | tr '\n' ' ')"
        SYNC_DIFF=$((SYNC_DIFF + 1))
        return
    fi
    CONTENT_LANGUAGE="$INSTALLED_CONTENT_LANGUAGE" render_policy_tmpl "$1" "$rendered"
    check_sync "$rendered" "$2" "$3"
    rm -f "$rendered"
}

# Global config files. settings.json is excluded from the byte-wise loop and
# handled by check_sync_settings below.
info "글로벌 설정 파일 동기화:"
for f in CLAUDE.md commit-settings.md .claudeignore; do
    if [ -f "$BACKUP_DIR/global/$f.tmpl" ]; then
        check_sync_policy_tmpl "$BACKUP_DIR/global/$f.tmpl" "$GLOBAL_DST/$f" \
            "$f (rendered: $INSTALLED_CONTENT_LANGUAGE)"
    elif [ -f "$BACKUP_DIR/global/$f" ]; then
        check_sync "$BACKUP_DIR/global/$f" "$GLOBAL_DST/$f" "$f"
    fi
done
# The shared tree: the instructions ~/.claude/CLAUDE.md imports (#1079), the
# rule files they name (#1082) and the global shared skills (#1080).
echo ""
info "Shared tree (source vs ~/.agents/):"
verify_shared_tree

# A Windows tree publishes settings.windows.json as ~/.claude/settings.json,
# and this script also runs under Git Bash / MSYS on such a tree.
if [ "$windows_tree" -eq 1 ]; then
    settings_profile='settings.windows.json'
else
    settings_profile='settings.json'
fi
if [ -f "$BACKUP_DIR/global/$settings_profile" ]; then
    check_sync_settings "$BACKUP_DIR/global/$settings_profile" "$GLOBAL_DST/settings.json"
fi
# Which guard ask mode is installed (#1094). Not a sync check: the mode is the
# user's choice, and the check above already compares the profile of that mode.
if [ -f "$GLOBAL_DST/settings.json" ]; then
    INSTALLED_GUARD_ASK_MODE="$( ( . "$BACKUP_DIR/scripts/install-manifest.sh" \
        && guard_ask_mode_of_settings "$GLOBAL_DST/settings.json" ) 2> /dev/null )" || INSTALLED_GUARD_ASK_MODE=""
    case "${INSTALLED_GUARD_ASK_MODE:-ask}" in
        ask) info "guard ask mode: ask (the guards ask you to confirm)" ;;
        resolve) warning "guard ask mode: resolve -- an ask the model can resolve is refused with the steps instead of reaching you (HOOKS.md, Guard ask mode)" ;;
        auto) warning "guard ask mode: auto -- the asks without such steps, and every call no guard refuses, go to the auto mode classifier instead of you (HOOKS.md, Guard ask mode)" ;;
    esac
fi

# Global skills: every file, not only *.md -- skills also ship scripts and
# JSON (#944).
echo ""
info "글로벌 스킬 동기화:"
check_sync_tree "$BACKUP_DIR/global/skills" "$GLOBAL_DST/skills" "skills" all "*"

# Global hooks: the same file lists the installers deploy (install.sh
# deploy_install_hooks, install.ps1 Deploy-InstallHooks). Before #944 only the
# top-level .sh files were checked, so lib/ and every .ps1 hook were not. The
# Claude Code entries come from adapters/claude/hooks/, the core guards they
# source from core/guards/, and the libraries of the core guards from
# core/guards/lib/ to hooks/lib/ (#1077).
echo ""
info "글로벌 Hook 스크립트 동기화:"
if [ "$windows_tree" -eq 1 ]; then
    check_sync_tree "$BACKUP_DIR/adapters/claude/hooks" "$GLOBAL_DST/hooks" "hooks" top "*.ps1" "*.sh" "*.json"
    check_sync_tree "$BACKUP_DIR/adapters/claude/hooks/lib" "$GLOBAL_DST/hooks/lib" "hooks/lib" top "*.ps1" "*.psm1" "*.sh"
    check_sync_tree "$BACKUP_DIR/core/guards" "$GLOBAL_DST/hooks/guards" "hooks/guards" top "*.ps1" "*.sh"
    check_sync_tree "$BACKUP_DIR/core/guards/lib" "$GLOBAL_DST/hooks/lib" "hooks/lib" top "*.ps1" "*.sh"
else
    check_sync_tree "$BACKUP_DIR/adapters/claude/hooks" "$GLOBAL_DST/hooks" "hooks" top "*.sh"
    check_sync_tree "$BACKUP_DIR/adapters/claude/hooks/lib" "$GLOBAL_DST/hooks/lib" "hooks/lib" top "*.sh"
    check_sync_tree "$BACKUP_DIR/core/guards" "$GLOBAL_DST/hooks/guards" "hooks/guards" top "*.sh"
    check_sync_tree "$BACKUP_DIR/core/guards/lib" "$GLOBAL_DST/hooks/lib" "hooks/lib" top "*.sh"
fi
for lib in validate-commit-message.sh validate-language.sh validate-traceability.sh; do
    if [ -f "$BACKUP_DIR/hooks/lib/$lib" ]; then
        check_sync "$BACKUP_DIR/hooks/lib/$lib" "$GLOBAL_DST/hooks/lib/$lib" "hooks/lib/$lib"
    fi
done

# Memory sync scripts and validators, deployed from scripts/ by install.sh and
# bootstrap.sh (#958). Memory sync is Unix-only (#795): install.ps1 does not
# deploy them, so a Windows tree skips the section.
if [ "$windows_tree" -eq 0 ]; then
    echo ""
    info "메모리 동기화 스크립트 동기화:"
    for f in memory-sync.sh memory-status.sh memory-notify.sh; do
        if [ -f "$BACKUP_DIR/scripts/$f" ]; then
            check_sync "$BACKUP_DIR/scripts/$f" "$GLOBAL_DST/scripts/$f" "scripts/$f"
        fi
    done
    check_sync_tree "$BACKUP_DIR/scripts/memory" "$GLOBAL_DST/scripts/memory" "scripts/memory" top "*.sh"
fi

# Installed project, compared with project/ the way the installers deploy it.
# A directory is detected only through its install manifest, so running verify
# inside an unrelated project skips this section.
echo ""
if [ -z "$PROJECT_DIR" ] && [ -f "$PWD/.claude/.install-manifest.json" ] \
    && [ "$(cd "$PWD" && pwd -P)" != "$(cd "$BACKUP_DIR" && pwd -P)" ]; then
    PROJECT_DIR="$PWD"
fi
if [ -z "$PROJECT_DIR" ]; then
    info "프로젝트 설치본 동기화: 건너뜀 (--project-dir <경로>로 지정)"
elif [ ! -d "$PROJECT_DIR" ]; then
    info "프로젝트 설치본 동기화: $PROJECT_DIR"
    warning "MISS: project directory $PROJECT_DIR"
    SYNC_TOTAL=$((SYNC_TOTAL + 1))
    SYNC_MISS=$((SYNC_MISS + 1))
else
    info "프로젝트 설치본 동기화: $PROJECT_DIR"
    for f in CLAUDE.md .claudeignore .claude/settings.json; do
        if [ -f "$BACKUP_DIR/project/$f" ]; then
            check_sync "$BACKUP_DIR/project/$f" "$PROJECT_DIR/$f" "project/$f"
        fi
    done
    check_sync_policy_tmpl "$BACKUP_DIR/core/instructions/project.md.tmpl" "$PROJECT_DIR/AGENTS.md" \
        "project/AGENTS.md (rendered: $INSTALLED_CONTENT_LANGUAGE)"
    check_sync_tree "$BACKUP_DIR/core/rules" "$PROJECT_DIR/.agents/rules" "project/.agents/rules" all "*"
    for skill in $(shared_skill_names "$BACKUP_DIR" project); do
        check_sync_tree "$BACKUP_DIR/core/skills/$skill" "$PROJECT_DIR/.agents/skills/$skill" "project/.agents/skills/$skill" all "*"
    done
    for d in rules reference skills commands agents; do
        check_sync_tree "$BACKUP_DIR/project/.claude/$d" "$PROJECT_DIR/.claude/$d" "project/.claude/$d" all "*"
    done
fi

# The checks so far beyond the shared tree are the Claude Code adapter's.
CLAUDE_OK=$((SYNC_OK - SHARED_OK))
CLAUDE_DIFF=$((SYNC_DIFF - SHARED_DIFF))
CLAUDE_MISS=$((SYNC_MISS - SHARED_MISS))

# The Codex CLI target, when the tool selection names it (#1078, #1083).
if install_tools_has "$VERIFY_TOOLS" codex; then
    echo ""
    info "Codex CLI target 동기화:"
    verify_codex_target "$BACKUP_DIR"
    SYNC_TOTAL=$((SYNC_TOTAL + CODEX_VERIFY_OK + CODEX_VERIFY_DIFF + CODEX_VERIFY_MISS))
    SYNC_OK=$((SYNC_OK + CODEX_VERIFY_OK))
    SYNC_DIFF=$((SYNC_DIFF + CODEX_VERIFY_DIFF))
    SYNC_MISS=$((SYNC_MISS + CODEX_VERIFY_MISS))
fi

# Sync summary, then the same per tool (#1083).
echo ""
tool_summary_line "Shared tree (~/.agents)" "$SHARED_OK" "$SHARED_DIFF" "$SHARED_MISS"
tool_summary_line "Claude Code (~/.claude)" "$CLAUDE_OK" "$CLAUDE_DIFF" "$CLAUDE_MISS"
if install_tools_has "$VERIFY_TOOLS" codex; then
    tool_summary_line "Codex CLI ($(codex_target_home))" "$CODEX_VERIFY_OK" "$CODEX_VERIFY_DIFF" "$CODEX_VERIFY_MISS"
fi
echo "  ─────────────────────────────────────────"
echo "  동기화 검사:   ${SYNC_TOTAL}개"
echo -e "  ${GREEN}일치:          ${SYNC_OK}개${NC}"
if [ "$SYNC_DIFF" -gt 0 ]; then
    echo -e "  ${RED}불일치:        ${SYNC_DIFF}개${NC}"
fi
if [ "$SYNC_MISS" -gt 0 ]; then
    echo -e "  ${YELLOW}미설치:        ${SYNC_MISS}개${NC}"
fi
echo "  ─────────────────────────────────────────"

if [ "$SYNC_DIFF" -gt 0 ] || [ "$SYNC_MISS" -gt 0 ]; then
    echo ""
    warning "시스템이 소스와 동기화되지 않았습니다."
    info "동기화 방법: $INSTALL_CMD (1: 글로벌, 2: 프로젝트, 3: 둘 다)"
fi

# Add sync failures to main failure count
FAILED_CHECKS=$((FAILED_CHECKS + SYNC_DIFF + SYNC_MISS))
PASSED_CHECKS=$((PASSED_CHECKS + SYNC_OK))
TOTAL_CHECKS=$((TOTAL_CHECKS + SYNC_TOTAL))

# 통계
echo ""
echo "======================================================"
info "통계 정보"
echo "======================================================"
echo ""

# 전체 파일 수
TOTAL_FILES=$(find "$BACKUP_DIR" -type f | wc -l | tr -d ' ')
info "총 파일 수: $TOTAL_FILES"

# 전체 크기
TOTAL_SIZE=$(du -sh "$BACKUP_DIR" | cut -f1)
info "전체 크기: $TOTAL_SIZE"

# 파일 타입별 통계
MD_COUNT=$(find "$BACKUP_DIR" -name "*.md" | wc -l | tr -d ' ')
SH_COUNT=$(find "$BACKUP_DIR" -name "*.sh" | wc -l | tr -d ' ')
info "Markdown 파일: $MD_COUNT"
info "Shell 스크립트: $SH_COUNT"

# 검증 결과 요약
echo ""
echo "======================================================"
info "검증 결과 요약"
echo "======================================================"
echo ""

echo "  총 검사 항목:   $TOTAL_CHECKS"
echo "  통과:          $PASSED_CHECKS"
echo "  실패:          $FAILED_CHECKS"
echo "  경고 (선택사항): $WARNING_CHECKS"

SUCCESS_RATE=$((PASSED_CHECKS * 100 / TOTAL_CHECKS))

echo ""
if [ $FAILED_CHECKS -eq 0 ]; then
    success "모든 검증 통과! (100%)"
    echo ""
    info "백업이 완전하고 사용 가능합니다."
    echo ""
    echo "다음 단계:"
    echo "  1. 다른 시스템에 복사"
    echo "  2. $INSTALL_CMD 실행"
    exit 0
else
    warning "일부 검증 실패 (성공률: ${SUCCESS_RATE}%)"
    # Sync failures are fixed by reinstalling; only the remaining failures
    # concern the backup tree itself.
    if [ $((SYNC_DIFF + SYNC_MISS)) -gt 0 ]; then
        echo ""
        info "설치본이 소스와 다릅니다. 다시 설치하세요:"
        echo "  $INSTALL_CMD"
    fi
    if [ $((FAILED_CHECKS - SYNC_DIFF - SYNC_MISS)) -gt 0 ]; then
        echo ""
        info "누락된 파일이 있습니다. 백업을 다시 생성하세요:"
        echo "  ./scripts/backup.sh"
    fi
    exit 1
fi
