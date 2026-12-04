#!/bin/bash

# Claude Configuration Auto-Installer
# ====================================
# 백업된 CLAUDE.md 설정을 새 시스템에 자동으로 설치하는 스크립트
#
# Usage:
#   scripts/install.sh                        # interactive (default)
#   scripts/install.sh --yes                  # non-interactive, accept all defaults
#   scripts/install.sh -y                     # alias for --yes
#   scripts/install.sh --type 3               # pre-select install type (1-5)
#   scripts/install.sh --type 1 --yes         # combined
#   scripts/install.sh --uninstall-memory-sync
#   scripts/install.sh --tools claude,codex   # tools to install (claude, codex)
#   scripts/install.sh --uninstall codex      # remove one tool's adapter
#   scripts/install.sh --codex                # alias of --tools claude,codex
#   scripts/install.sh --codex-only           # alias of --tools codex
#   scripts/install.sh --guard-ask-mode resolve  # ask, resolve or auto (HOOKS.md)
#
# Non-interactive environment overrides (combined with or without --yes):
#   INSTALL_TOOLS       claude,codex  tools to install; unset: the tools found
#                       on this machine, Claude Code when none is found
#   UNINSTALL_TOOL      claude | codex  same as --uninstall
#   INSTALL_TYPE        1-5   install type selection (Claude Code)
#   AGENT_LANGUAGE      english | korean
#   CONTENT_LANGUAGE    english | exclusive_bilingual | korean_plus_english | any
#   PROJECT_DIR         absolute path to project directory
#   INSTALL_NPM         y | n  (install ccstatusline / claude-limitline)
#   INSTALL_CODEX       y | only | n  (legacy; INSTALL_TOOLS wins over it)
#   INSTALL_GUARD_ASK_MODE  ask | resolve | auto  (unset: keep the installed one)
#
# Every tool gets the shared tree in ~/.agents first (docs/install.md). When
# --yes is given, prompts not covered by env vars fall back to the same
# defaults that the interactive prompts show (INSTALL_TYPE=3, AGENT_LANGUAGE
# default=korean, CONTENT_LANGUAGE default=english, PROJECT_DIR=pwd,
# INSTALL_NPM=y, CREATE_LOCAL=y).

set -euo pipefail  # 에러, 미정의 변수, 파이프 실패 시 스크립트 중단

# ── Argument parsing (mirrors hooks/install-hooks.sh FORCE_MODE pattern) ──────
FORCE_MODE=0
_PENDING_TYPE=""
_ARG_TOOLS=""
_arg_prev=""
for _arg in "$@"; do
    if [ "$_arg_prev" = "--type" ]; then
        _PENDING_TYPE="$_arg"
        _arg_prev=""
        continue
    fi
    if [ "$_arg_prev" = "--tools" ]; then
        _ARG_TOOLS="$_arg"
        _arg_prev=""
        continue
    fi
    if [ "$_arg_prev" = "--uninstall" ]; then
        UNINSTALL_TOOL="$_arg"
        _arg_prev=""
        continue
    fi
    if [ "$_arg_prev" = "--guard-ask-mode" ]; then
        # The guard ask mode is off unless asked for (#1094).
        INSTALL_GUARD_ASK_MODE="$_arg"
        _arg_prev=""
        continue
    fi
    case "$_arg" in
        --yes|-y)
            FORCE_MODE=1
            ;;
        --type|--guard-ask-mode|--tools|--uninstall)
            # value is the next argument; handled via _arg_prev
            ;;
        --tools=*)
            _ARG_TOOLS="${_arg#*=}"
            ;;
        --uninstall=*)
            UNINSTALL_TOOL="${_arg#*=}"
            ;;
        --uninstall-memory-sync)
            # handled later in the script; pass through
            ;;
        --codex)
            # Legacy names of a tool selection (#1078, #1083).
            INSTALL_CODEX=y
            ;;
        --codex-only)
            INSTALL_CODEX=only
            ;;
        -h|--help)
            sed -n '3,37p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "install.sh: unknown argument '$_arg'" >&2
            echo "Run with --help for usage." >&2
            exit 2
            ;;
    esac
    _arg_prev="$_arg"
done
# Apply --type value if provided
[ -n "$_PENDING_TYPE" ] && INSTALL_TYPE="${INSTALL_TYPE:-$_PENDING_TYPE}"
unset _arg _arg_prev _PENDING_TYPE
# ──────────────────────────────────────────────────────────────────────────────

# 색상 정의
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# 스크립트 디렉토리 경로
SCRIPT_DIR="$( cd "$( dirname "${BASH_SOURCE[0]}" )" && pwd )"
BACKUP_DIR="$(dirname "$SCRIPT_DIR")"

echo -e "${BLUE}"
cat << 'EOF'
╔═══════════════════════════════════════════════════════════════╗
║                                                               ║
║       Claude Configuration Auto-Installer                    ║
║                                                               ║
╚═══════════════════════════════════════════════════════════════╝
EOF
echo -e "${NC}"

# 함수: 정보 메시지
info() {
    echo -e "${BLUE}ℹ️  $1${NC}"
}

# 함수: 성공 메시지
success() {
    echo -e "${GREEN}✅ $1${NC}"
}

# 함수: 경고 메시지
warning() {
    echo -e "${YELLOW}⚠️  $1${NC}"
}

# 함수: 에러 메시지
# Terminal by design: every `cmd || error "..."` site (notably the enterprise
# CLAUDE.md / rules copies — the highest-priority policy path) must abort
# rather than fall through to a false `success`. `set -euo pipefail` alone
# does not catch a failure on the left of `||`. Non-fatal diagnostics use
# warning() instead (e.g. check_dependencies, which collects all missing
# commands before its own exit).
error() {
    echo -e "${RED}❌ $1${NC}" >&2
    exit 1
}

# 함수: 디렉토리 생성
ensure_dir() {
    local dir="$1"
    if [ ! -d "$dir" ]; then
        mkdir -p "$dir" || error "디렉토리 생성 실패: $dir"
        success "디렉토리 생성: $dir"
    fi
}

# 함수: 의존성 확인
check_dependencies() {
    local missing_deps=0
    for cmd in cp mkdir chmod grep sed; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            warning "필수 명령어 '$cmd'가 설치되어 있지 않습니다."
            missing_deps=1
        fi
    done
    if [ $missing_deps -ne 0 ]; then
        exit 1
    fi
}

# 함수: Claude Code CLI 설치 확인 및 자동 설치
# batch-issue-work.sh / batch-pr-work.sh가
# `claude` 명령을 직접 호출한다. 미설치 상태에서 설정만
# 배포되면 silent failure가 발생하므로 설치 시점에 Anthropic 공식 native
# installer를 통한 동의 기반 자동 설치를 제공한다.
# 참고: https://code.claude.com/docs/en/setup
ensure_claude_cli() {
    info "Claude Code CLI 확인 중..."

    if command -v claude >/dev/null 2>&1; then
        local cc_version
        cc_version="$(claude --version 2>/dev/null | head -n1)"
        success "Claude Code CLI 이미 설치됨: ${cc_version:-version unknown}"
        return 0
    fi

    warning "Claude Code CLI가 설치되어 있지 않습니다."
    echo "  설치된 batch 스크립트가 'claude' 명령을 호출하므로,"
    echo "  미설치 상태에서는 일부 기능이 정상 동작하지 않습니다."
    echo ""

    if [ "${FORCE_MODE:-0}" = "1" ]; then
        INSTALL_CLAUDE="y"
    else
        read -p "Claude Code CLI를 지금 설치하시겠습니까? (y/n) [기본값: y]: " INSTALL_CLAUDE
        INSTALL_CLAUDE=${INSTALL_CLAUDE:-y}
    fi

    if [ "$INSTALL_CLAUDE" != "y" ]; then
        warning "Claude Code CLI 설치 건너뜀. 추후 수동 설치:"
        echo "    curl -fsSL https://claude.ai/install.sh | bash"
        return 0
    fi

    # Native installer는 Anthropic 공식 권장 방식이며 백그라운드 자동 업데이트를 지원한다.
    # 설치 경로: ~/.local/bin/claude → ~/.local/share/claude/versions/<ver>
    #
    # Supply-chain hardening (#620): delegates to hooks/lib/installer-fetch.sh
    # for download → sha256 verify → run. The default below is a copy of the
    # ANTHROPIC_INSTALLER_SHA256 pin in bootstrap.sh: rotate both in the same
    # PR (scripts/check-installer-pins.sh fails when they differ). Bare
    # 'curl | bash' is no longer used — every install path verifies.
    local installer_url="${ANTHROPIC_INSTALLER_URL:-https://claude.ai/install.sh}"
    local installer_sha="${ANTHROPIC_INSTALLER_SHA256:-3a68d3406cf674e17bed1733a4dcf37805e2e47d87417700007d7e1aa766a944}"
    local install_status=1

    local script_dir repo_root
    script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
    repo_root="$(dirname "$script_dir")"
    if [ ! -f "$repo_root/hooks/lib/installer-fetch.sh" ]; then
        warning "installer-fetch.sh not found at $repo_root/hooks/lib/ — refusing unverified install"
        return 0
    fi
    # shellcheck disable=SC1091
    source "$repo_root/hooks/lib/installer-fetch.sh"
    info "Native installer 실행 중: $installer_url"
    if installer_fetch_verify_run "$installer_url" "$installer_sha" "claude-installer"; then
        install_status=0
    fi

    if [ $install_status -eq 0 ]; then
        if ! command -v claude >/dev/null 2>&1 && [ -x "$HOME/.local/bin/claude" ]; then
            export PATH="$HOME/.local/bin:$PATH"
        fi
        if command -v claude >/dev/null 2>&1; then
            local cc_version
            cc_version="$(claude --version 2>/dev/null | head -n1)"
            success "Claude Code CLI 설치 완료: ${cc_version:-version unknown}"
            echo "  설치 위치: $(command -v claude)"
        else
            warning "Native installer는 종료되었으나 'claude'를 PATH에서 찾을 수 없습니다."
            echo "  새 셸을 열거나 ~/.local/bin을 PATH에 추가하세요:"
            echo "    export PATH=\"\$HOME/.local/bin:\$PATH\""
        fi
    else
        warning "Claude Code CLI 자동 설치 실패."
        echo "  수동 설치:"
        echo "    curl -fsSL https://claude.ai/install.sh | bash"
        echo "  또는 Anthropic 공식 가이드: https://code.claude.com/docs/en/setup"
    fi
}

# 함수: CLAUDE.local.md 생성
create_local_claude() {
    local project_dir="$1"
    local local_file="$project_dir/CLAUDE.local.md"
    local template_file="$BACKUP_DIR/project/CLAUDE.local.md.template"

    # Create CLAUDE.local.md from template if not exists
    if [ ! -f "$local_file" ]; then
        if [ -f "$template_file" ]; then
            cp "$template_file" "$local_file"
            success "Created $local_file from template"
        fi
    else
        info "CLAUDE.local.md already exists, skipping..."
    fi

    # Ensure gitignore entry
    if [ -f "$project_dir/.gitignore" ]; then
        if ! grep -q "CLAUDE.local.md" "$project_dir/.gitignore"; then
            echo "" >> "$project_dir/.gitignore"
            echo "# Claude Code local settings (personal, do not commit)" >> "$project_dir/.gitignore"
            echo "CLAUDE.local.md" >> "$project_dir/.gitignore"
            success "Added CLAUDE.local.md to .gitignore"
        fi
    fi
}

ensure_install_dir() {
    local dir="$1"
    [ -d "$dir" ] && return 0
    mkdir -p "$dir"
}

copy_install_files() {
    local src_dir="$1" dest_dir="$2" pattern="$3" executable="${4:-0}" key_prefix="${5:-}"
    local src dest

    [ -d "$src_dir" ] || return 0
    ensure_install_dir "$dest_dir" || return 1

    if [ -n "$key_prefix" ] && type manifest_copy_files >/dev/null 2>&1; then
        manifest_copy_files "$src_dir" "$dest_dir" "$key_prefix" "$pattern" "$executable"
        return 0
    fi

    for src in "$src_dir"/$pattern; do
        [ -f "$src" ] || continue
        dest="$dest_dir/$(basename "$src")"
        cp "$src" "$dest" || return 1
        if [ "$executable" = "1" ]; then
            chmod +x "$dest" || return 1
        fi
    done

    return 0
}

deploy_install_hooks() {
    local hooks_src="$BACKUP_DIR/adapters/claude/hooks"
    local hooks_dst="$HOME/.claude/hooks"
    local hooks_lib_src="$hooks_src/lib"
    local guards_src="$BACKUP_DIR/core/guards"
    local shared_lib_src="$BACKUP_DIR/hooks/lib"
    local lib

    if [ ! -d "$hooks_src" ]; then
        echo "hook source directory missing: $hooks_src" >&2
        return 1
    fi

    copy_install_files "$hooks_src" "$hooks_dst" "*.sh" 1 "hooks" || return 1

    # Deploy adapters/claude/hooks/lib/*.sh. The top-level *.sh copy is
    # non-recursive.
    if [ -d "$hooks_lib_src" ]; then
        copy_install_files "$hooks_lib_src" "$hooks_dst/lib" "*.sh" 1 "hooks/lib" || return 1
    fi

    # The core guards (#1077) go to hooks/guards/, where the Claude entries of
    # the same name source them. The libraries they source (tokenize-shell.sh,
    # timeout-wrapper.sh) keep their installed place in hooks/lib/, which a
    # core guard reads when no lib/ sits beside it.
    if [ -d "$guards_src" ]; then
        copy_install_files "$guards_src" "$hooks_dst/guards" "*.sh" 1 "hooks/guards" || return 1
        copy_install_files "$guards_src/lib" "$hooks_dst/lib" "*.sh" 1 "hooks/lib" || return 1
    fi

    # Shared validator libraries used by commit/language/traceability guards.
    if [ -d "$shared_lib_src" ]; then
        for lib in validate-commit-message.sh validate-language.sh validate-traceability.sh; do
            if [ -f "$shared_lib_src/$lib" ]; then
                copy_install_files "$shared_lib_src" "$hooks_dst/lib" "$lib" 1 "hooks/lib" || return 1
            fi
        done
    fi

    for lib in \
        tokenize-shell.sh \
        timeout-wrapper.sh \
        validate-commit-message.sh \
        validate-language.sh \
        validate-traceability.sh; do
        if [ ! -f "$hooks_dst/lib/$lib" ]; then
            echo "required hook runtime library missing after deploy: hooks/lib/$lib" >&2
            return 1
        fi
    done

    return 0
}

# write_full_suite_probe <settings-deployed>
#   <settings-deployed> is "true" when this run published global/settings.json.
#   The probe key "sensitive-file-guard" keeps its name for installed plugins
#   (schema 1), but since #964 no hook file backs it: the full suite covers
#   sensitive files through permissions.deny in settings.json, so the key
#   follows the settings deployment instead of a hook file's presence.
write_full_suite_probe() {
    local settings_deployed="${1:-false}"
    local probe_dir="$HOME/.claude"
    local probe_file="$probe_dir/.full-suite-active"
    local tmp_probe sens_guard=false dang_guard=false

    [ "$settings_deployed" = "true" ] && sens_guard=true
    [ -f "$HOME/.claude/hooks/dangerous-command-guard.sh" ] && dang_guard=true

    if command -v python3 >/dev/null 2>&1; then
        tmp_probe="$(mktemp "${TMPDIR:-/tmp}/claude-probe.XXXXXX")"
        if SENS="$sens_guard" DANG="$dang_guard" python3 - "$tmp_probe" <<'PY' 2>/dev/null
import json, os, sys
path = sys.argv[1]
def flag(name):
    return os.environ.get(name, "false").lower() == "true"
doc = {
    "schema": 1,
    "hooks": {
        "sensitive-file-guard": flag("SENS"),
        "dangerous-command-guard": flag("DANG"),
    },
}
with open(path, "w") as f:
    json.dump(doc, f)
    f.write("\n")
PY
        then
            if mv "$tmp_probe" "$probe_file"; then
                chmod 644 "$probe_file" 2>/dev/null || true
                success "Full-suite probe 작성됨 (.full-suite-active)"
            fi
        else
            rm -f "$tmp_probe"
            warning "Full-suite probe 작성 실패 (python3 JSON 직렬화 오류)"
        fi
    else
        warning "python3 부재로 Full-suite probe 건너뜀 (플러그인 가드는 계속 활성화됨)"
    fi
}

install_global_settings_and_hooks() {
    local settings_src="$BACKUP_DIR/global/settings.json"
    local settings_dst="$HOME/.claude/settings.json"
    local settings_tmp="$HOME/.claude/.settings.json.tmp.$$"
    local settings_updated=0

    if [ ! -f "$settings_src" ]; then
        if [ -d "$BACKUP_DIR/adapters/claude/hooks" ]; then
            deploy_install_hooks || error "Hook 스크립트 배포 실패."
            success "Hook 스크립트 (hooks/ + lib/) 설치 완료!"
            write_full_suite_probe false
        fi
        return 0
    fi

    # Stage settings first, then publish only after hook deployment succeeds.
    # This prevents settings.json from pointing at missing runtime hooks.
    rm -f "$settings_tmp"
    cp "$settings_src" "$settings_tmp" || error "settings.json 스테이징 실패"

    # Carry machine-local keys forward before the policy injection, so the
    # policy still wins on the keys it owns (issue #915).
    local carried_keys retired_keys
    retired_keys="$(retired_local_settings_keys "$settings_tmp" "$settings_dst" | tr '\n' ' ' | sed -e 's/ *$//')"
    # Each helper below reports its own reason on stderr. Its status is read
    # before the output goes through a pipe, which would hide it, and a
    # failure stops here: settings.json is not published from a staged file a
    # helper could not finish (#1056).
    carried_keys="$(merge_local_settings_keys "$settings_tmp" "$settings_dst")" || {
        rm -f "$settings_tmp"
        error "machine-local settings keys could not be carried forward. settings.json was not changed."
    }
    carried_keys="$(printf '%s' "$carried_keys" | tr '\n' ' ' | sed -e 's/ *$//')"

    # The guard ask mode (#1094): the one asked for, else the installed one.
    local guard_mode="${INSTALL_GUARD_ASK_MODE:-}"
    [ -n "$guard_mode" ] || guard_mode="$(guard_ask_mode_of_settings "$settings_dst")"
    apply_guard_ask_mode "$settings_tmp" "$guard_mode" || {
        rm -f "$settings_tmp"
        error "the guard ask mode could not be written. settings.json was not changed."
    }

    # CLAUDE_CONTENT_LANGUAGE env 주입 및 Agent Language 속성 업데이트
    # Status 1 means there is no jq, which the summary below reports.
    local update_status=0
    update_claude_settings_json "$settings_tmp" "$AGENT_LANGUAGE" "$CONTENT_LANGUAGE" || update_status=$?
    case "$update_status" in
        0) settings_updated=1 ;;
        1) ;;
        *)
            rm -f "$settings_tmp"
            error "the language settings could not be written. settings.json was not changed."
            ;;
    esac

    # The memory hooks are registered only where memory sync is set up (#1024).
    local dropped_memory_hooks
    dropped_memory_hooks="$(drop_memory_hooks_unless_synced "$settings_tmp")" || {
        rm -f "$settings_tmp"
        error "the memory hooks could not be removed from the staged settings. settings.json was not changed."
    }
    dropped_memory_hooks="$(printf '%s' "$dropped_memory_hooks" | tr '\n' ' ' | sed -e 's/ *$//')"

    if ! deploy_install_hooks; then
        rm -f "$settings_tmp"
        error "Hook 스크립트 배포 실패. settings.json을 변경하지 않았습니다."
    fi

    mv -f "$settings_tmp" "$settings_dst" || {
        rm -f "$settings_tmp"
        error "settings.json 게시 실패"
    }

    success "Hook 설정 (settings.json) 설치 완료!"
    if [ -n "$carried_keys" ]; then
        info "machine-local settings keys preserved: $carried_keys"
    fi
    if [ -n "$retired_keys" ]; then
        info "removed retired setting: $retired_keys"
    fi
    if [ -n "$dropped_memory_hooks" ]; then
        info "memory sync not set up, so these hooks are not registered: $dropped_memory_hooks (rerun the installer after setting it up; see docs/MEMORY_SYNC.md)"
    fi
    if [ "$guard_mode" != "ask" ]; then
        warning "guard ask mode: $guard_mode -- confirmation prompts of the guards are not sent to you (HOOKS.md, Guard ask mode). Reinstall with --guard-ask-mode ask to turn it off."
    fi
    if [ "$settings_updated" = "1" ]; then
        success "settings.json: language=$AGENT_LANGUAGE, CLAUDE_CONTENT_LANGUAGE=$CONTENT_LANGUAGE 업데이트 완료."
    else
        warning "jq가 설치되어 있지 않아 settings.json을 자동 업데이트할 수 없습니다."
        if [ "$CONTENT_LANGUAGE" != "english" ]; then
            echo "  수동으로 ~/.claude/settings.json 의 env 섹션에 다음을 추가하세요:"
            echo "    \"CLAUDE_CONTENT_LANGUAGE\": \"$CONTENT_LANGUAGE\""
        fi
        echo "  그리고 루트 레벨에 다음을 추가/수정하세요:"
        echo "    \"language\": \"$AGENT_LANGUAGE\""
    fi

    success "Hook 스크립트 (hooks/ + lib/) 설치 완료!"
    write_full_suite_probe true
}

# Note: get_policy_phrase, render_policy_tmpl, and render_policy_tmpls_in_dir
# are provided by scripts/lib/install-prompts.sh, which is sourced before any
# callers (the prompt section sources it explicitly). The render helpers were
# moved into the lib (issue #760) so the bootstrap install path can render the
# copied rules too; both install.sh and bootstrap.sh now call the same single
# source. The bash, PowerShell, and drift-test definitions stay in lockstep.

# 함수: Enterprise 경로 감지
get_enterprise_dir() {
    case "$(uname -s)" in
        Darwin)
            echo "/Library/Application Support/ClaudeCode"
            ;;
        Linux)
            echo "/etc/claude-code"
            ;;
        MINGW*|MSYS*|CYGWIN*)
            echo "C:/Program Files/ClaudeCode"
            ;;
        *)
            echo "/etc/claude-code"
            ;;
    esac
}

# 함수: Enterprise 설정 설치
install_enterprise() {
    local enterprise_dir
    enterprise_dir="$(get_enterprise_dir)"

    echo ""
    echo "======================================================"
    info "Enterprise 설정 설치 중..."
    echo "======================================================"
    echo ""

    # Check if template has been customized (match footer marker line starting with *)
    if grep -q "^\*This is a template\." "$BACKUP_DIR/enterprise/CLAUDE.md" 2>/dev/null; then
        echo ""
        warning "============================================================"
        warning "enterprise/CLAUDE.md has NOT been customized yet!"
        warning "============================================================"
        echo ""
        echo -e "${YELLOW}The managed policy path has the HIGHEST priority in Claude Code."
        echo -e "Deploying an uncustomized template will enforce requirements"
        echo -e "that have no supporting implementation:${NC}"
        echo ""
        echo "  - GPG signing for all commits (no guidance configured)"
        echo "  - Sign-off required (--signoff not mentioned elsewhere)"
        echo "  - 80% test coverage minimum (conflicts with testing.md)"
        echo "  - Security team approval (no process defined)"
        echo "  - Squash merge preferred (not in PR guidelines)"
        echo ""
        echo -e "${YELLOW}Recommendation: Customize enterprise/CLAUDE.md first, then re-run.${NC}"
        echo ""
        if [ "${FORCE_MODE:-0}" = "1" ]; then
            DEPLOY_TEMPLATE="n"
        else
            read -p "Deploy uncustomized template anyway? (y/n) [default: n]: " DEPLOY_TEMPLATE
            DEPLOY_TEMPLATE=${DEPLOY_TEMPLATE:-n}
        fi
        if [ "$DEPLOY_TEMPLATE" != "y" ]; then
            info "Enterprise installation skipped. Customize enterprise/CLAUDE.md first."
            return 0
        fi
        warning "Proceeding with uncustomized template deployment."
    fi

    info "Enterprise 경로: $enterprise_dir"
    warning "관리자 권한이 필요합니다."
    echo ""

    # The manifest helper cannot be assumed in scope here. install_enterprise
    # runs before the global block that sources it, and INSTALL_TYPE=4 never
    # enters that block at all, so under `set -euo pipefail` an enterprise-only
    # install would die on the first helper call.
    if ! type manifest_copy_file >/dev/null 2>&1; then
        # shellcheck source=scripts/install-manifest.sh
        source "$BACKUP_DIR/scripts/install-manifest.sh"
    fi

    # One deployment path, one privilege decision. This used to be three
    # near-identical branches (sudo POSIX / plain POSIX / Windows), which is how
    # a bare-cp defect survived here in triplicate.
    local needs_sudo=0
    if [ "$(uname -s)" = "Darwin" ] || [ "$(uname -s)" = "Linux" ]; then
        if [ ! -w "$(dirname "$enterprise_dir")" ]; then
            needs_sudo=1
            info "sudo를 사용하여 설치합니다."
        fi
    fi

    # The enterprise tree gets its OWN manifest file, keyed relative to the
    # enterprise root. It cannot share ~/.claude/.install-manifest.json: the
    # global tree already tracks a key named `CLAUDE.md`, so the two roots would
    # overwrite each other's stored hash and every later guarded copy would
    # compare against the wrong baseline.
    #
    # Restoring MANIFEST_PATH matters more here than in the project layer,
    # because install_enterprise runs BEFORE the global block: a leaked value
    # would redirect the entire ~/.claude manifest into the enterprise root.
    local previous_manifest_path="${MANIFEST_PATH:-}"
    local previous_elevate="${MANIFEST_ELEVATE:-}"
    MANIFEST_PATH="$enterprise_dir/.install-manifest.json"
    if [ "$needs_sudo" = "1" ]; then
        MANIFEST_ELEVATE="sudo"
    fi
    manifest_reset_managed_keys

    _manifest_run mkdir -p "$enterprise_dir"
    _manifest_run mkdir -p "$enterprise_dir/rules"

    manifest_copy_file "$BACKUP_DIR/enterprise/CLAUDE.md" \
        "$enterprise_dir/CLAUDE.md" "CLAUDE.md" || true
    success "CLAUDE.md 설치됨"

    if [ -d "$BACKUP_DIR/enterprise/rules" ] && [ -n "$(ls -A "$BACKUP_DIR/enterprise/rules" 2>/dev/null)" ]; then
        manifest_copy_tree "$BACKUP_DIR/enterprise/rules" \
            "$enterprise_dir/rules" "rules"
        success "rules 디렉토리 설치됨"
    fi

    # 권한 설정 (읽기 전용)
    if [ "$needs_sudo" = "1" ]; then
        sudo chmod 755 "$enterprise_dir"
        sudo chmod 644 "$enterprise_dir/CLAUDE.md"
        sudo chmod 755 "$enterprise_dir/rules"
        if [ -n "$(ls -A "$enterprise_dir/rules" 2>/dev/null)" ]; then
            sudo chmod 644 "$enterprise_dir/rules"/* || error "rules 권한 설정 실패"
        fi
        # World-readable by design: a drift audit must be able to hash the
        # deployed files and the manifest without elevation.
        sudo chmod 644 "$MANIFEST_PATH"
    fi

    # Deliberately no manifest_prune_tracked here, matching the Windows side.
    # Tracking exists so drift becomes visible; deleting files out of a managed
    # policy directory is a separate decision.

    MANIFEST_PATH="$previous_manifest_path"
    MANIFEST_ELEVATE="$previous_elevate"

    success "Enterprise 설정 설치 완료!"
    echo ""
    warning "중요: enterprise/CLAUDE.md를 조직 정책에 맞게 수정하세요!"
}

# ----- Memory Sync Scheduler (issue #527) -----
#
# Installs the platform-native scheduler that invokes memory-sync.sh hourly.
# macOS: launchd LaunchAgent at ~/Library/LaunchAgents/com.kcenon.claude-memory-sync.plist
# Linux: systemd user units at ~/.config/systemd/user/memory-sync.{service,timer}
#
# Skipped silently when CLAUDE_MEMORY_REPO_URL is unset. Installs are idempotent:
# re-running unloads/disables the prior unit cleanly, then re-loads/enables.
#
# Test/dry-run overrides (no destructive launchctl/systemctl side effects):
#   LAUNCHD_TARGET_DIR=/tmp/foo     redirect plist destination away from
#                                   ~/Library/LaunchAgents (also skips launchctl)
#   SYSTEMD_USER_DIR=/tmp/bar       redirect unit destination away from
#                                   ~/.config/systemd/user (also skips systemctl)
# These overrides also disable the launchctl bootstrap / systemctl enable steps
# so the install function can be exercised on CI runners and dev sandboxes
# without modifying real launchd / systemd state.

install_launchd_agent() {
    local src_plist="$BACKUP_DIR/scripts/launchd/com.kcenon.claude-memory-sync.plist"
    if [ ! -f "$src_plist" ]; then
        warning "launchd plist source not found: $src_plist"
        return 1
    fi

    local target_dir="${LAUNCHD_TARGET_DIR:-$HOME/Library/LaunchAgents}"
    local target_plist="$target_dir/com.kcenon.claude-memory-sync.plist"

    ensure_dir "$target_dir"
    cp "$src_plist" "$target_plist"
    chmod 644 "$target_plist"

    # Skip launchctl when redirected to a test directory.
    if [ -n "${LAUNCHD_TARGET_DIR:-}" ]; then
        info "[install] LAUNCHD_TARGET_DIR set; skipping launchctl bootstrap"
        success "launchd plist staged at $target_plist (test mode)"
        return 0
    fi

    # Idempotent activation: bootout (ignore failure if not loaded) then bootstrap.
    local domain="gui/$(id -u)"
    launchctl bootout "$domain" "$target_plist" 2>/dev/null || true
    if launchctl bootstrap "$domain" "$target_plist" 2>/dev/null; then
        success "launchd agent loaded ($domain com.kcenon.claude-memory-sync)"
    else
        warning "launchctl bootstrap failed; falling back to load/unload"
        launchctl unload "$target_plist" 2>/dev/null || true
        launchctl load "$target_plist" || warning "launchctl load failed"
    fi
}

install_systemd_timer() {
    local src_dir="$BACKUP_DIR/scripts/systemd"
    if [ ! -f "$src_dir/memory-sync.service" ] || [ ! -f "$src_dir/memory-sync.timer" ]; then
        warning "systemd unit sources not found in $src_dir"
        return 1
    fi

    local target_dir="${SYSTEMD_USER_DIR:-$HOME/.config/systemd/user}"
    ensure_dir "$target_dir"
    cp "$src_dir/memory-sync.service" "$target_dir/"
    cp "$src_dir/memory-sync.timer" "$target_dir/"
    chmod 644 "$target_dir/memory-sync.service" "$target_dir/memory-sync.timer"

    # Skip systemctl when redirected to a test directory.
    if [ -n "${SYSTEMD_USER_DIR:-}" ]; then
        info "[install] SYSTEMD_USER_DIR set; skipping systemctl enable"
        success "systemd units staged at $target_dir (test mode)"
        return 0
    fi

    if command -v systemctl >/dev/null 2>&1; then
        systemctl --user daemon-reload 2>/dev/null || warning "systemctl daemon-reload failed"
        if systemctl --user enable --now memory-sync.timer 2>/dev/null; then
            success "systemd user timer enabled (memory-sync.timer)"
        else
            warning "systemctl --user enable failed; check 'loginctl enable-linger' and DBUS_SESSION_BUS_ADDRESS"
        fi
    else
        warning "systemctl not found; units copied but timer not enabled"
    fi
}

install_memory_sync() {
    if [ -z "${CLAUDE_MEMORY_REPO_URL:-}" ]; then
        info "[install] CLAUDE_MEMORY_REPO_URL not set; skipping memory sync setup"
        return 0
    fi

    if [ ! -d "$HOME/.claude/memory-shared/.git" ]; then
        info "[install] cloning memory repo from $CLAUDE_MEMORY_REPO_URL"
        if ! git clone "$CLAUDE_MEMORY_REPO_URL" "$HOME/.claude/memory-shared"; then
            warning "[install] memory repo clone failed; aborting scheduler install"
            return 1
        fi
        if [ -x "$HOME/.claude/memory-shared/scripts/install-hooks.sh" ]; then
            (cd "$HOME/.claude/memory-shared" && ./scripts/install-hooks.sh) || \
                warning "[install] memory repo install-hooks.sh failed"
        else
            # A clone of a branch without the hook installer (#959) would
            # otherwise leave the data-side pre-commit gate missing silently.
            warning "[install] memory repo has no scripts/install-hooks.sh; pre-commit validator gate not installed"
        fi
    else
        info "[install] memory repo already cloned at $HOME/.claude/memory-shared"
    fi

    case "$(uname -s)" in
        Darwin)
            install_launchd_agent
            ;;
        Linux)
            install_systemd_timer
            ;;
        *)
            warning "[install] platform $(uname -s) not supported for memory sync; scheduler skipped"
            ;;
    esac
}

uninstall_memory_sync() {
    case "$(uname -s)" in
        Darwin)
            local target_dir="${LAUNCHD_TARGET_DIR:-$HOME/Library/LaunchAgents}"
            local target_plist="$target_dir/com.kcenon.claude-memory-sync.plist"
            if [ -f "$target_plist" ]; then
                if [ -z "${LAUNCHD_TARGET_DIR:-}" ]; then
                    launchctl bootout "gui/$(id -u)" "$target_plist" 2>/dev/null || \
                        launchctl unload "$target_plist" 2>/dev/null || true
                fi
                rm -f "$target_plist"
                success "launchd agent removed ($target_plist)"
            else
                info "launchd agent not present at $target_plist"
            fi
            ;;
        Linux)
            local target_dir="${SYSTEMD_USER_DIR:-$HOME/.config/systemd/user}"
            if [ -z "${SYSTEMD_USER_DIR:-}" ] && command -v systemctl >/dev/null 2>&1; then
                systemctl --user disable --now memory-sync.timer 2>/dev/null || true
            fi
            rm -f "$target_dir/memory-sync.service" "$target_dir/memory-sync.timer"
            if [ -z "${SYSTEMD_USER_DIR:-}" ] && command -v systemctl >/dev/null 2>&1; then
                systemctl --user daemon-reload 2>/dev/null || true
            fi
            success "systemd units removed from $target_dir"
            ;;
        *)
            info "platform $(uname -s) has no memory sync scheduler to remove"
            ;;
    esac
    success "[uninstall] memory sync scheduler removed"
}

# Early exit path for --uninstall-memory-sync (issue #527).
# Honored before the interactive install prompts so users can clean up
# the scheduler without re-running the full installer.
_check_uninstall() {
    for _a in "$@"; do [ "$_a" = "--uninstall-memory-sync" ] && return 0; done
    return 1
}
if _check_uninstall "$@"; then
    uninstall_memory_sync
    exit 0
fi
unset -f _check_uninstall

# Tool selection (#1083): --tools or INSTALL_TOOLS, else the legacy --codex,
# --codex-only or INSTALL_CODEX, else the tools found on this machine (Claude
# Code when none is found). The functions are in scripts/lib/install-prompts.sh.
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/install-prompts.sh"

# uninstall_claude_global: removes the global Claude Code install by its
# manifest, ~/.claude/.install-manifest.json. A file edited since the install
# is kept. settings.json is not in the manifest (the installer merges it with
# machine-local keys), and it registers the hooks removed here, so it is moved
# aside to settings.json.uninstalled rather than left pointing at them.
uninstall_claude_global() {
    local root="$HOME/.claude" aside
    if [ ! -f "$root/.install-manifest.json" ]; then
        info "Claude Code: no install manifest in $root, so nothing of this installer is there to remove."
        return 0
    fi
    info "Removing the Claude Code adapter from $root"
    MANIFEST_PATH="$root/.install-manifest.json"
    manifest_remove_tracked "$root" || return 1
    if [ -f "$root/settings.json" ]; then
        aside="$root/settings.json.uninstalled"
        [ ! -e "$aside" ] || aside="$aside.$(date +%Y%m%d%H%M%S)"
        mv "$root/settings.json" "$aside" || return 1
        warning "settings.json registered the removed hooks; it was moved to $aside. Copy back any key of your own."
    fi
    rm -f "$root/.full-suite-active"
    info "Left in place: ~/.agents/, the other tools' files, your own files and session data in $root, project and enterprise installs, ~/.config/ccstatusline, npm packages (and the memory sync scheduler: --uninstall-memory-sync)."
}

# --uninstall <tool>: removes one tool's adapter and ends here. The shared
# tree and the other tools' files stay (#1083).
if [ -n "${UNINSTALL_TOOL:-}" ]; then
    _uninstall_list="$(normalize_install_tools "$UNINSTALL_TOOL")" || error "--uninstall: $(normalize_install_tools "$UNINSTALL_TOOL" 2>&1 >/dev/null)"
    # shellcheck disable=SC1091
    source "$BACKUP_DIR/scripts/install-manifest.sh"
    # shellcheck disable=SC1091
    source "$BACKUP_DIR/scripts/lib/codex-target.sh"
    if install_tools_has "$_uninstall_list" claude; then
        uninstall_claude_global || error "Claude Code uninstall failed. See the message above."
    fi
    if install_tools_has "$_uninstall_list" codex; then
        uninstall_codex_target || error "Codex CLI uninstall failed. See the message above."
    fi
    echo ""
    success "Uninstalled: $_uninstall_list. ~/.agents/ was left in place."
    exit 0
fi

resolve_install_tools "${_ARG_TOOLS:-${INSTALL_TOOLS:-}}" "${INSTALL_CODEX:-}" "${INSTALL_TYPE:-}" \
    || error "$(resolve_install_tools "${_ARG_TOOLS:-${INSTALL_TOOLS:-}}" "${INSTALL_CODEX:-}" "${INSTALL_TYPE:-}" 2>&1 >/dev/null)"
unset _ARG_TOOLS
if install_tools_has "$INSTALL_TOOLS" codex && ! command -v jq > /dev/null 2>&1; then
    # The Codex entry blocks every Bash call without jq. A detected Codex is
    # skipped, so an unattended install that worked before still does.
    if [ "$INSTALL_TOOLS_SOURCE" = "detected" ]; then
        warning "Codex CLI was found, but jq is missing, which its hook entry needs: the Codex adapter is skipped. Install jq and run again with --tools claude,codex."
        INSTALL_TOOLS="$(normalize_install_tools "${INSTALL_TOOLS%codex}")" || INSTALL_TOOLS=claude
    else
        error "Codex target: jq is required by the hook entry and was not found; install jq and run again. Nothing was written."
    fi
fi
if [ "$INSTALL_TOOLS_SOURCE" = "detected" ]; then
    info "Tools: $INSTALL_TOOLS (found on this machine; choose with --tools claude,codex)"
else
    info "Tools: $INSTALL_TOOLS"
fi
SHARED_TREE_INSTALLED=0
if install_tools_has "$INSTALL_TOOLS" codex; then
    # shellcheck disable=SC1091
    source "$BACKUP_DIR/scripts/lib/codex-target.sh"
fi

# Guard ask mode (#1094): --guard-ask-mode or INSTALL_GUARD_ASK_MODE. Unset
# keeps the mode the installed settings.json holds (ask when there is none).
case "${INSTALL_GUARD_ASK_MODE:-}" in
    ''|ask|resolve|auto) ;;
    *) error "INSTALL_GUARD_ASK_MODE must be ask, resolve or auto, not '${INSTALL_GUARD_ASK_MODE}'" ;;
esac
if ! install_tools_has "$INSTALL_TOOLS" claude; then
    # Codex alone: the shared tree and the Codex adapter. Nothing under
    # ~/.claude is written, and the Claude Code CLI check and the language
    # prompts do not run. The content-language policy is CONTENT_LANGUAGE,
    # else the one an earlier Claude Code install recorded, else english, so
    # that this run does not re-render the file ~/.claude/CLAUDE.md imports.
    # shellcheck disable=SC1091
    source "$BACKUP_DIR/scripts/install-manifest.sh"
    [ -n "${CONTENT_LANGUAGE:-}" ] || CONTENT_LANGUAGE="$(read_settings_content_language "$HOME/.claude/settings.json")"
    CONTENT_LANGUAGE="${CONTENT_LANGUAGE:-english}"
    echo ""
    info "Installing the shared tree ($HOME/.agents) and the Codex CLI adapter ($(codex_target_home))"
    # shellcheck disable=SC1091
    source "$BACKUP_DIR/scripts/lib/shared-instructions.sh"
    install_shared_instructions "$BACKUP_DIR" || error "~/.agents could not be installed."
    install_codex_target "$BACKUP_DIR" || error "Codex target install failed. See the message above."
    echo ""
    success "Codex target installed. Check it with: ./scripts/verify.sh --tools codex"
    exit 0
fi

# 의존성 확인
check_dependencies
ensure_claude_cli

# 설치 타입 선택
echo ""
info "설치 타입을 선택하세요:"
echo "  1) 글로벌 설정만 설치 (~/.claude/)"
echo "  2) 프로젝트 설정만 설치 (현재 디렉토리)"
echo "  3) 둘 다 설치 (권장)"
echo "  4) Enterprise 설정만 설치 (관리자 권한 필요)"
echo "  5) 전체 설치 (Enterprise + Global + Project)"
echo ""
# Non-interactive guard: INSTALL_TYPE may be pre-set via --type N or env var.
# FORCE_MODE=1 (--yes/-y) applies the default (3) when neither is set.
if [ -z "${INSTALL_TYPE:-}" ]; then
    if [ "$FORCE_MODE" = "1" ]; then
        INSTALL_TYPE="3"
    else
        read -p "선택 (1-5) [기본값: 3]: " INSTALL_TYPE
        INSTALL_TYPE=${INSTALL_TYPE:-3}
    fi
fi

# Language selection prompts. Single source of truth in scripts/lib/install-prompts.sh
# (mirrored by scripts/lib/InstallPrompts.psm1 for PowerShell). The simplified UI
# offers English/Korean only; advanced policies (korean_plus_english, any) remain
# accepted by the validator but must be set via direct settings.json edit.
# Only the Global / Enterprise install paths touch settings.json; "english" leaves
# the dispatcher at its default and skips writing settings.json.
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/install-prompts.sh"
# Reinstall: seed the prior language policy from an existing settings.json so a
# re-run keeps the previous choice instead of resetting to Hybrid (issue #780).
seed_language_from_settings "$HOME/.claude/settings.json"
prompt_language_profile

# Legacy settings.json migration warning (informational only).
# If the existing settings.json holds a CLAUDE_CONTENT_LANGUAGE value the
# simplified UI no longer surfaces (korean_plus_english, any), warn the
# operator before the new selection overwrites it.
warn_legacy_settings_value "$HOME/.claude/settings.json" || true

# Enterprise CLAUDE.md 충돌 감지 (issue #411)
# Enterprise 정책 경로는 Claude Code에서 최상위 우선순위를 가집니다 (install.sh:122-124 참조).
# 배포된 enterprise CLAUDE.md가 영어 강제인데 사용자가 더 허용적인 값을 골랐다면 경고합니다.
if [ "$CONTENT_LANGUAGE" != "english" ]; then
    ENTERPRISE_CLAUDE="$(get_enterprise_dir)/CLAUDE.md"
    if [ -f "$ENTERPRISE_CLAUDE" ] && grep -qi "written in english" "$ENTERPRISE_CLAUDE" 2>/dev/null; then
        echo ""
        warning "Enterprise 정책 충돌 감지"
        warning "  경로: $ENTERPRISE_CLAUDE"
        warning "  Enterprise CLAUDE.md가 영어 강제를 명시하지만, 선택한 정책은 '$CONTENT_LANGUAGE' 입니다."
        warning "  Enterprise 경로는 최상위 우선순위로 로드되므로 이 선택은 enterprise 정책 위반이 될 수 있습니다."
        echo ""
        if [ "$FORCE_MODE" = "1" ]; then
            OVERRIDE_ENTERPRISE="n"
        else
            read -p "그래도 '$CONTENT_LANGUAGE' 로 계속하시겠습니까? (y/n) [기본값: n]: " OVERRIDE_ENTERPRISE
            OVERRIDE_ENTERPRISE=${OVERRIDE_ENTERPRISE:-n}
        fi
        if [ "$OVERRIDE_ENTERPRISE" != "y" ]; then
            info "english로 재설정합니다."
            CONTENT_LANGUAGE="english"
        fi
    fi
fi

# Enterprise 설정 설치
if [ "$INSTALL_TYPE" = "4" ] || [ "$INSTALL_TYPE" = "5" ]; then
    install_enterprise
fi

# 글로벌 설정 설치
if [ "$INSTALL_TYPE" = "1" ] || [ "$INSTALL_TYPE" = "3" ] || [ "$INSTALL_TYPE" = "5" ]; then
    echo ""
    echo "======================================================"
    info "글로벌 설정 설치 중..."
    echo "======================================================"
    echo ""

    # ~/.claude 디렉토리 생성
    ensure_dir "$HOME/.claude"
    chmod 700 "$HOME/.claude"

    # 설치 매니페스트 헬퍼 로드
    # shellcheck disable=SC1091
    source "$BACKUP_DIR/scripts/install-manifest.sh"
    manifest_reset_managed_keys

    # 파일 설치 (매니페스트 가드 사용)
    _seeded_identity=""
    for gf in CLAUDE.md commit-settings.md git-identity.md token-management.md; do
        # commit-settings.md is rendered from its .tmpl further down. Copying
        # the raw file here first guarded the same file twice, so a local edit
        # got two prompts and the first one offered the unrendered text (#974).
        if [ "$gf" = "commit-settings.md" ] && [ -f "$BACKUP_DIR/global/commit-settings.md.tmpl" ]; then
            continue
        fi
        if [ -f "$BACKUP_DIR/global/$gf" ]; then
            # git-identity.md is seeded on a staged copy of the SOURCE, never on
            # the deployed file. Seeding afterwards left the manifest holding the
            # repo hash while the file on disk held the seeded one, so the next
            # install saw a divergence it had created itself and prompted for it,
            # every time (#916).
            _src="$BACKUP_DIR/global/$gf"
            _seed_tmp=""
            if [ "$gf" = "git-identity.md" ]; then
                _seed_tmp="$(manifest_mktemp git-identity)" || error "git-identity.md could not be staged."
                cp "$_src" "$_seed_tmp"
                if seed_git_identity "$_seed_tmp"; then
                    _src="$_seed_tmp"
                    _seeded_identity="${SEED_GIT_IDENTITY_NAME} <${SEED_GIT_IDENTITY_EMAIL}>"
                else
                    rm -f "$_seed_tmp"
                    _seed_tmp=""
                fi
            fi
            if manifest_copy_file "$_src" "$HOME/.claude/$gf" "$gf"; then
                if [ "$gf" = "git-identity.md" ] || [ "$gf" = "token-management.md" ]; then
                    chmod 600 "$HOME/.claude/$gf"
                else
                    chmod 644 "$HOME/.claude/$gf"
                fi
                success "$gf 설치됨"
            else
                info "$gf 로컬 변경 유지"
            fi
            [ -n "$_seed_tmp" ] && rm -f "$_seed_tmp"
        fi
    done
    unset _src _seed_tmp

    # Git identity auto-fill (issue #748; extracted to shared lib in #777;
    # moved ahead of the copy in #916). The messaging below still distinguishes
    # "already customized" from "git config missing", which the seed result
    # alone cannot.
    _git_identity_target="$HOME/.claude/git-identity.md"
    if [ -n "$_seeded_identity" ]; then
        success "git-identity.md: git global config로 자동 채우기 완료 (${_seeded_identity})"
    elif [ -f "$_git_identity_target" ]; then
        # Not seeded: either the file was already customized, or git config is
        # missing. Preserve the pre-extraction messaging for both cases.
        if git config --global user.name >/dev/null 2>&1 \
            && git config --global user.email >/dev/null 2>&1; then
            info "git-identity.md: 이미 사용자 정의 값 유지"
        else
            warning "git config --global user.name / user.email 미설정 — git-identity.md를 수동으로 편집하세요"
        fi
    fi
    unset _git_identity_target _seeded_identity

    # conversation-language.md 템플릿 렌더링
    # AGENT_DISPLAY_LANG is populated by prompt_language_profile() in
    # scripts/lib/install-prompts.sh (derived from $profileChoice); fall
    # back if the prompt was skipped (e.g. project-only install path).
    if [ -f "$BACKUP_DIR/global/conversation-language.md.tmpl" ]; then
        if [ -z "${AGENT_DISPLAY_LANG:-}" ]; then
            if [ "${AGENT_LANGUAGE:-korean}" = "english" ]; then
                AGENT_DISPLAY_LANG="English"
            else
                AGENT_DISPLAY_LANG="Korean"
            fi
        fi

        template_status=0
        guarded_template_copy "$BACKUP_DIR/global/conversation-language.md.tmpl" "$HOME/.claude/conversation-language.md" "conversation-language.md" "$AGENT_DISPLAY_LANG" || template_status=$?
        [ "$template_status" -le 1 ] || error "conversation-language.md could not be rendered."
        if [ "$template_status" -eq 0 ]; then
            manifest_track_key "conversation-language.md"
            chmod 644 "$HOME/.claude/conversation-language.md"
            success "conversation-language.md 설치됨 (언어: $AGENT_DISPLAY_LANG)"
        else
            manifest_track_key "conversation-language.md"
            info "conversation-language.md 로컬 변경 유지"
        fi
    fi

    # settings.json + hooks 디렉토리 설치 (settings.json이 참조하는 런타임 가드)
    # settings.json은 ~/.claude/hooks/*.sh 가드 다수를 참조하므로, 설정 게시와
    # 훅/라이브러리 배포 사이의 실패 공백을 막는다. Hook 배포 실패 시
    # settings.json은 게시하지 않는다.
    install_global_settings_and_hooks

    # scripts 디렉토리 설치 (statusline 등)
    if [ -d "$BACKUP_DIR/global/scripts" ]; then
        ensure_dir "$HOME/.claude/scripts"
        manifest_copy_files "$BACKUP_DIR/global/scripts" "$HOME/.claude/scripts" "scripts" "*.sh" 1
        chmod +x "$HOME/.claude/scripts/"*.sh 2>/dev/null || true
        success "Statusline 스크립트 (scripts/) 설치 완료!"
    fi

    # Memory sync scripts and validators (issue #958). They live in scripts/,
    # not global/, so the copy above never reached them. memory-write-guard.sh
    # is registered by every global install and allows the write unchecked when
    # ~/.claude/scripts/memory/{validate,secret-check,injection-check}.sh are
    # missing, so they ship whether or not CLAUDE_MEMORY_REPO_URL is set. They
    # must be tracked before manifest_prune_tracked below, or every reinstall
    # prunes them. Unix-only (#795): install.ps1 has no counterpart.
    if [ -d "$BACKUP_DIR/scripts/memory" ]; then
        for _memory_script in memory-sync.sh memory-status.sh memory-notify.sh; do
            manifest_copy_file "$BACKUP_DIR/scripts/$_memory_script" \
                "$HOME/.claude/scripts/$_memory_script" "scripts/$_memory_script" 1 || true
        done
        unset _memory_script
        manifest_copy_files "$BACKUP_DIR/scripts/memory" "$HOME/.claude/scripts/memory" "scripts/memory" "*.sh" 1
        success "메모리 동기화 스크립트 및 검증기 (scripts/memory/) 설치 완료!"
    fi

    # Shared instructions (#1079): core/instructions/global.md.tmpl rendered
    # for the content-language policy to ~/.agents/instructions.md, which
    # ~/.claude/CLAUDE.md imports. commit-settings.md now holds only the
    # Claude Code part and is copied by the loop above.
    # shellcheck disable=SC1091
    source "$BACKUP_DIR/scripts/lib/shared-instructions.sh"
    install_shared_instructions "$BACKUP_DIR" || error "~/.agents/instructions.md could not be installed."
    SHARED_TREE_INSTALLED=1

    # .claudeignore 설치
    if [ -f "$BACKUP_DIR/global/.claudeignore" ]; then
        manifest_copy_file "$BACKUP_DIR/global/.claudeignore" "$HOME/.claude/.claudeignore" ".claudeignore" || true
        success ".claudeignore 설치 완료!"
    fi

    # tmux.conf is intentionally NOT deployed here. tmux reads ~/.tmux.conf,
    # which bootstrap.{sh,ps1} install; the copy this block used to place at
    # ~/.claude/tmux.conf was read by nothing, is absent from the guaranteed
    # subtree in docs/CLAUDE_DOCKER_CONTRACT.md, and had no Windows peer --
    # the only global/ payload the two installers disagreed on (issue #914).

    # policies 디렉토리 설치 (있는 경우 정책 JSON 파일 배포)
    if [ -d "$BACKUP_DIR/global/policies" ]; then
        ensure_dir "$HOME/.claude/policies"
        manifest_copy_files "$BACKUP_DIR/global/policies" "$HOME/.claude/policies" "policies" "*.json" 0
        success "정책 파일 (policies/) 설치 완료!"
    fi

    # skills 디렉토리 설치 (global skills: harness, pr-work, issue-work, etc.)
    # `_internal/` 하위 격리 + `disable-model-invocation: true`가 적용된 스킬군은
    # Claude Code 슬래시 카탈로그에 노출되지 않으며, 글로벌 CLAUDE.md의
    # "Skill Aliases" 키워드 목록에 따라 leading keyword 호출로만 실행된다.
    # `cp -r src/. dst/` 점 트릭으로 _policy.md 같은 루트 레벨 파일까지 복사한다.
    if [ -d "$BACKUP_DIR/global/skills" ]; then
        mkdir -p "$HOME/.claude/skills"
        manifest_copy_tree "$BACKUP_DIR/global/skills" "$HOME/.claude/skills" "skills"
        skill_count=$(find "$HOME/.claude/skills" -name "SKILL.md" | wc -l | tr -d ' ')
        success "Global Skills (${skill_count}개) 설치 완료!"
    fi

    # commands 디렉토리 설치
    if [ -d "$BACKUP_DIR/global/commands" ]; then
        mkdir -p "$HOME/.claude/commands"
        manifest_copy_tree "$BACKUP_DIR/global/commands" "$HOME/.claude/commands" "commands"
        success "Commands 디렉토리 설치 완료!"
    fi

    # Retired files that can sit in ~/.claude without a manifest entry, each
    # with the hash of its upstream copy. hooks/known-issues.json (one
    # revision, removed in #969) reached installs untracked, so the prune
    # never saw it (#974).
    manifest_seed_retired_managed "$HOME/.claude" \
        "commands/_policy.md" "dc099752233e505ecec34e8ea87f0b4d5af2409fef2090fb36719caa0faf58c8" \
        "commands/branch-cleanup.md" "3e7fc38c324cfc9cea639e95394d7819e7768364d12023ec0b36b91f9230b09d" \
        "commands/doc-review.md" "be659114c43ef29423c74d7b33e0f594b80c134b38fb7c5b61e6935cae88c26f" \
        "commands/implement-all-levels.md" "b675f8e689e8aca71eb67e8666acc98018ad70b746d16655476b5939380737be" \
        "commands/issue-create.md" "c654ab412f320b9d97553f92a510cf5de13a5d0a7ed5e14212ca62534887ae71" \
        "commands/issue-work.md" "048a26140b03862c5b10630853115ee656056f45cedfd0a0b6ec814bf7225684" \
        "commands/pr-work.md" "2ecf1a78271c553e2310b57b2a1deb026a07ae01b84c1f856638293ab41f1199" \
        "commands/release.md" "93fd6d2f7800deada2868b97b65ef486f42482b5e2f1224c35f732ebfeb1c013" \
        "hooks/known-issues.json" "2b853ec2b2f40482e44f7d88996af00d97e97ca8bf6376ab7ea22bc1307a6e07"
    manifest_prune_tracked "$HOME/.claude"

    # ccstatusline 설정 복사 (~/.config/ccstatusline/ — ccstatusline의 기본 설정 경로)
    if [ -d "$BACKUP_DIR/global/ccstatusline" ]; then
        ensure_dir "$HOME/.config/ccstatusline"
        cp "$BACKUP_DIR/global/ccstatusline/settings.json" "$HOME/.config/ccstatusline/"
        success "ccstatusline 설정 설치 완료!"
    fi

    # npm 패키지 설치 (statusline 의존성)
    echo ""
    if command -v npm &> /dev/null; then
        # Non-interactive guard: INSTALL_NPM may be pre-set via env var or --yes.
        if [ -z "${INSTALL_NPM:-}" ]; then
            if [ "$FORCE_MODE" = "1" ]; then
                INSTALL_NPM="y"
            else
                read -p "Statusline npm 패키지를 설치하시겠습니까? (ccstatusline, claude-limitline) (y/n) [기본값: y]: " INSTALL_NPM
                INSTALL_NPM=${INSTALL_NPM:-y}
            fi
        fi
        if [ "$INSTALL_NPM" = "y" ]; then
            info "npm 패키지 설치 중..."
            if npm install -g ccstatusline claude-limitline 2>/dev/null; then
                success "npm 패키지 설치 완료! (ccstatusline, claude-limitline)"
            else
                warning "npm 패키지 설치 실패. 수동으로 설치하세요:"
                echo "    npm install -g ccstatusline claude-limitline"
            fi
        else
            info "npm 패키지 설치 건너뜀"
            echo "  수동 설치: npm install -g ccstatusline claude-limitline"
        fi
    else
        warning "npm이 설치되어 있지 않습니다."
        echo "  Node.js/npm 설치 후 아래 명령을 실행하세요:"
        echo "    npm install -g ccstatusline claude-limitline"
    fi

    success "글로벌 설정 설치 완료!"

    # Memory sync scheduler (issue #527).
    # Opt-in via CLAUDE_MEMORY_REPO_URL env var; no-op when unset.
    # Installed only on global-touching profiles (1, 3, 5) since the scheduler
    # invokes ~/.claude/scripts/memory-sync.sh, which the memory scripts block
    # above deploys from scripts/ (the source does not live under global/).
    echo ""
    info "메모리 동기화 스케줄러 설치 중..."
    install_memory_sync

    # Git identity 개인화 안내
    echo ""
    if grep -qE "YOUR NAME|YOUR EMAIL" "$HOME/.claude/git-identity.md" 2>/dev/null; then
        warning "git-identity.md에 기본 placeholder가 남아 있습니다. 개인 정보로 수정하세요."
        echo "  편집: vi ~/.claude/git-identity.md"
    else
        info "git-identity.md가 준비되었습니다. 필요하면 값을 확인하거나 수정하세요."
        echo "  확인: grep -E \"^(name|email):\" ~/.claude/git-identity.md"
    fi
fi

# 프로젝트 설정 설치
if [ "$INSTALL_TYPE" = "2" ] || [ "$INSTALL_TYPE" = "3" ] || [ "$INSTALL_TYPE" = "5" ]; then
    echo ""
    echo "======================================================"
    info "프로젝트 설정 설치 중..."
    echo "======================================================"
    echo ""

    # 설치 디렉토리 확인
    DEFAULT_PROJECT_DIR="$(pwd)"
    # Non-interactive guard: PROJECT_DIR may be pre-set via env var or --yes.
    if [ -z "${PROJECT_DIR:-}" ]; then
        if [ "$FORCE_MODE" = "1" ]; then
            PROJECT_DIR="$DEFAULT_PROJECT_DIR"
        else
            read -p "프로젝트 디렉토리 경로 [기본값: $DEFAULT_PROJECT_DIR]: " PROJECT_DIR
            PROJECT_DIR=${PROJECT_DIR:-$DEFAULT_PROJECT_DIR}
        fi
    fi

    if [ ! -d "$PROJECT_DIR" ]; then
        error "디렉토리가 존재하지 않습니다: $PROJECT_DIR"
        exit 1
    fi

    info "설치 경로: $PROJECT_DIR"

    ensure_dir "$PROJECT_DIR/.claude"
    if ! type manifest_copy_file >/dev/null 2>&1; then
        # shellcheck disable=SC1091
        source "$BACKUP_DIR/scripts/install-manifest.sh"
    fi
    previous_manifest_path="${MANIFEST_PATH:-}"
    MANIFEST_PATH="$PROJECT_DIR/.claude/.install-manifest.json"
    # A manifest from an earlier run marks a reinstall. The project then has
    # CLAUDE.local.md only if its owner kept it, so the default below is not
    # to create it again (#1064).
    had_project_install=0
    if [ -f "$MANIFEST_PATH" ]; then had_project_install=1; fi
    manifest_reset_managed_keys

    # 파일 복사
    if manifest_copy_file "$BACKUP_DIR/project/CLAUDE.md" "$PROJECT_DIR/CLAUDE.md" "CLAUDE.md"; then
        success "프로젝트 CLAUDE.md 설치 완료!"
    else
        info "프로젝트 CLAUDE.md 로컬 변경 유지"
    fi

    # AGENTS.md: the rules every coding agent reads, which the template
    # CLAUDE.md imports (#1079). A CLAUDE.md kept above without the import
    # gets a warning with the line to add.
    # shellcheck disable=SC1091
    source "$BACKUP_DIR/scripts/lib/shared-instructions.sh"
    install_project_agents_md "$BACKUP_DIR" "$PROJECT_DIR" || error "AGENTS.md could not be installed."

    # .claude 디렉토리 설치

    # settings.json 설치 (권한 설정)
    if [ -f "$BACKUP_DIR/project/.claude/settings.json" ]; then
        manifest_copy_file "$BACKUP_DIR/project/.claude/settings.json" "$PROJECT_DIR/.claude/settings.json" ".claude/settings.json" || true
        success "프로젝트 권한 설정 (.claude/settings.json) 설치 완료!"
    fi

    # rules 디렉토리 설치
    if [ -d "$BACKUP_DIR/project/.claude/rules" ]; then
        rules_tmp="$(manifest_mktemp rules -d)" || error "the project rules could not be rendered."
        cp -R "$BACKUP_DIR/project/.claude/rules"/. "$rules_tmp/"
        # issue #411: rules/ 안의 .md.tmpl을 정책 phrase로 치환
        render_policy_tmpls_in_dir "$rules_tmp"
        manifest_copy_tree "$rules_tmp" "$PROJECT_DIR/.claude/rules" ".claude/rules"
        rm -rf "$rules_tmp"
        success "Rules 디렉토리 설치 완료! (policy phrase: $(get_policy_phrase))"
    fi

    # reference 디렉토리 설치 (on-demand docs, rules/ 밖으로 이전 — issue #714)
    if [ -d "$BACKUP_DIR/project/.claude/reference" ]; then
        manifest_copy_tree "$BACKUP_DIR/project/.claude/reference" "$PROJECT_DIR/.claude/reference" ".claude/reference"
        success "Reference 디렉토리 설치 완료!"
    fi

    # Skills 디렉토리 설치
    if [ -d "$BACKUP_DIR/project/.claude/skills" ]; then
        manifest_copy_tree "$BACKUP_DIR/project/.claude/skills" "$PROJECT_DIR/.claude/skills" ".claude/skills"
        success "Skills 디렉토리 설치 완료!"
    fi

    # commands 디렉토리 설치
    if [ -d "$BACKUP_DIR/project/.claude/commands" ]; then
        manifest_copy_tree "$BACKUP_DIR/project/.claude/commands" "$PROJECT_DIR/.claude/commands" ".claude/commands"
        success "Commands 디렉토리 설치 완료!"
    fi

    # agents 디렉토리 설치
    if [ -d "$BACKUP_DIR/project/.claude/agents" ]; then
        manifest_copy_tree "$BACKUP_DIR/project/.claude/agents" "$PROJECT_DIR/.claude/agents" ".claude/agents"
        success "Agents 디렉토리 설치 완료!"
    fi

    # .claudeignore 설치 (token optimization)
    if [ -f "$BACKUP_DIR/project/.claudeignore" ]; then
        manifest_copy_file "$BACKUP_DIR/project/.claudeignore" "$PROJECT_DIR/.claudeignore" ".claudeignore" || true
        success ".claudeignore 설치 완료!"
    fi

    manifest_seed_retired_managed "$PROJECT_DIR" \
        ".claude/commands/_policy.md" "7144bf54352362eb3d523d05a1712732aec8e82fc95ea9db0cbc79269e2bf9b1" \
        ".claude/commands/code-quality.md" "8c1e6ca0470582936fb96491d4aff7e23706da45b96ba38c51d43ba255f8f544" \
        ".claude/commands/git-status.md" "4602f6ea8ffb18b05d5698c85d060b3d6f01913a4258e778bd6b898611ca9d33" \
        ".claude/commands/pr-review.md" "3dbd7d788b1e19b1d04654e03eaf8531c933e6b7462120ffdc03d5d7f9658711"
    manifest_prune_tracked "$PROJECT_DIR"
    MANIFEST_PATH="$previous_manifest_path"

    # CLAUDE.local.md 생성 (개인 설정용)
    echo ""
    # CREATE_LOCAL=y|n answers without a prompt. Otherwise the default is y on
    # a first install and n on a reinstall; --yes accepts that default.
    if [ -z "${CREATE_LOCAL:-}" ]; then
        default_local="y"
        if [ "$had_project_install" = "1" ]; then default_local="n"; fi
        if [ "$FORCE_MODE" = "1" ]; then
            CREATE_LOCAL="$default_local"
        else
            read -p "개인용 CLAUDE.local.md를 생성하시겠습니까? (y/n) [기본값: $default_local]: " CREATE_LOCAL
            CREATE_LOCAL=${CREATE_LOCAL:-$default_local}
        fi
    fi
    if [ "$CREATE_LOCAL" = "y" ]; then
        create_local_claude "$PROJECT_DIR"
    fi

    success "프로젝트 설정 설치 완료!"

    # 프로젝트별 커스터마이징 안내
    echo ""
    info "프로젝트에 맞게 설정을 커스터마이즈하세요:"
    echo "  - AGENTS.md: 모든 코딩 에이전트가 읽는 프로젝트 규칙"
    echo "  - CLAUDE.md: 프로젝트 개요 수정"
    echo "  - .claude/rules/: 프로젝트별 코딩 표준 조정"
    echo "  - CLAUDE.local.md: 개인 환경 설정 (커밋 제외)"
fi

# Codex CLI adapter (#1078), when the tool selection names it (#1083). An
# install type without the global part (2, 4) has not installed the shared
# tree yet, which the Codex adapter builds on.
if install_tools_has "$INSTALL_TOOLS" codex; then
    echo ""
    echo "======================================================"
    info "Codex CLI adapter ($(codex_target_home))"
    echo "======================================================"
    if ! type manifest_copy_file >/dev/null 2>&1; then
        # shellcheck disable=SC1091
        source "$BACKUP_DIR/scripts/install-manifest.sh"
    fi
    if [ "$SHARED_TREE_INSTALLED" != "1" ]; then
        # shellcheck disable=SC1091
        source "$BACKUP_DIR/scripts/lib/shared-instructions.sh"
        install_shared_instructions "$BACKUP_DIR" || error "~/.agents could not be installed."
        SHARED_TREE_INSTALLED=1
    fi
    install_codex_target "$BACKUP_DIR" || error "Codex target install failed. See the message above."
fi

# 설치 완료 요약
echo ""
echo "======================================================"
success "설치 완료!"
echo "======================================================"
echo ""

info "설치된 파일:"
if [ "$INSTALL_TYPE" = "4" ] || [ "$INSTALL_TYPE" = "5" ]; then
    echo "  📂 Enterprise 설정:"
    echo "    - $(get_enterprise_dir)/CLAUDE.md"
    echo "    - $(get_enterprise_dir)/rules/"
fi

if [ "$INSTALL_TYPE" = "1" ] || [ "$INSTALL_TYPE" = "3" ] || [ "$INSTALL_TYPE" = "5" ]; then
    echo "  📂 글로벌 설정:"
    echo "    - ~/.agents/ (shared tree: instructions.md imported by CLAUDE.md, rules/, skills/)"
    echo "    - ~/.claude/CLAUDE.md"
    echo "    - ~/.claude/commit-settings.md"
    for gf in conversation-language.md git-identity.md token-management.md; do
        [ -f "$HOME/.claude/$gf" ] && echo "    - ~/.claude/$gf"
    done
    echo "    - ~/.claude/.claudeignore"
    echo "    - ~/.claude/settings.json (Hook 설정)"
    echo "    - ~/.claude/hooks/ (외부 Hook 스크립트)"
    echo "    - ~/.claude/skills/ (Global Skills)"
    [ -d "$HOME/.claude/commands" ] && echo "    - ~/.claude/commands/ (Global Commands)"
    echo "    - ~/.claude/scripts/ (Statusline 스크립트)"
    echo "    - ~/.config/ccstatusline/ (ccstatusline 설정)"
fi

if [ "$INSTALL_TYPE" = "2" ] || [ "$INSTALL_TYPE" = "3" ] || [ "$INSTALL_TYPE" = "5" ]; then
    echo "  📂 프로젝트 설정:"
    echo "    - $PROJECT_DIR/AGENTS.md (shared rules, imported by CLAUDE.md)"
    echo "    - $PROJECT_DIR/CLAUDE.md"
    echo "    - $PROJECT_DIR/.claudeignore (Token Optimization)"
    echo "    - $PROJECT_DIR/.claude/rules/ (Guidelines)"
    echo "    - $PROJECT_DIR/.claude/reference/ (On-demand reference docs)"
    echo "    - $PROJECT_DIR/.claude/settings.json (권한 설정)"
    if [ -d "$BACKUP_DIR/project/.claude/skills" ]; then
        echo "    - $PROJECT_DIR/.claude/skills/ (Skills)"
    fi
    if [ -d "$BACKUP_DIR/project/.claude/commands" ]; then
        echo "    - $PROJECT_DIR/.claude/commands/ (Commands)"
    fi
    if [ -d "$BACKUP_DIR/project/.claude/agents" ]; then
        echo "    - $PROJECT_DIR/.claude/agents/ (Agents)"
    fi
fi

if install_tools_has "$INSTALL_TOOLS" codex; then
    echo "  📂 Codex CLI:"
    echo "    - ~/.agents/ (shared tree)"
    echo "    - $(codex_target_home)/ (hooks/, agents/, hooks.json, AGENTS.md)"
fi

echo ""
echo "======================================================"
info "다음 단계"
echo "======================================================"
echo ""
echo "1. ⚙️  Git identity 확인:"
echo "     grep -E \"^(name|email):\" ~/.claude/git-identity.md"
echo "     # placeholder가 남으면 vi ~/.claude/git-identity.md"
echo ""
echo "2. 🔄 Claude Code 재시작:"
echo "     새 터미널을 열거나 현재 세션 종료 후 재시작"
echo ""
echo "3. ✅ 설정 확인:"
echo "     cat ~/.claude/CLAUDE.md"
echo ""
echo "4. 📦 Statusline npm 패키지 (미설치 시):"
echo "     npm install -g ccstatusline claude-limitline"
echo ""
echo "5. 📚 사용 가이드:"
echo "     cat CLAUDE_CODE_REAL_GUIDE.md"
echo ""

success "설치가 완료되었습니다! 🎉"
