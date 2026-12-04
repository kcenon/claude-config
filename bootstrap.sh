#!/bin/bash

# Claude Configuration Bootstrap Script
# ======================================
# 원라인 설치 스크립트 - GitHub에서 직접 실행 가능
#
# 사용법:
#   curl -sSL https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.sh | bash
#
# 또는 (Private repo의 경우):
#   curl -sSL -H "Authorization: token YOUR_GITHUB_TOKEN" \
#     https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.sh | bash
#
# Tools (#1083): --tools claude,codex or INSTALL_TOOLS; unset, the tools found
# on this machine, Claude Code when none is found. --yes accepts every default.

set -euo pipefail

# 색상 정의
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# GitHub 저장소 설정
GITHUB_USER="${GITHUB_USER:-kcenon}"
GITHUB_REPO="${GITHUB_REPO:-common_harness}"

# Pin install source to a release tag for SLSA-aligned supply-chain hardening.
# Floating refs (e.g. `main`) ship whatever HEAD is at install time, leaving no
# integrity baseline if `main` is briefly compromised. Override with GITHUB_REF.
if [ -n "${GITHUB_BRANCH:-}" ]; then
    echo "warning: GITHUB_BRANCH is deprecated, use GITHUB_REF" >&2
    GITHUB_REF="${GITHUB_REF:-$GITHUB_BRANCH}"
fi
GITHUB_REF="${GITHUB_REF:-v1.17.0}"

# Anthropic Claude Code installer pin (M1.2b — supply-chain hardening, see #565).
# The Anthropic-hosted install script is pinned by sha256 to prevent MITM
# substitution. Rotation policy: docs/SUPPLY_CHAIN.md. The weekly drift check
# workflow `.github/workflows/check-anthropic-installer.yml` fails when the
# upstream sha256 deviates from this value.
ANTHROPIC_INSTALLER_URL="${ANTHROPIC_INSTALLER_URL:-https://claude.ai/install.sh}"
ANTHROPIC_INSTALLER_SHA256="${ANTHROPIC_INSTALLER_SHA256:-3a68d3406cf674e17bed1733a4dcf37805e2e47d87417700007d7e1aa766a944}"  # pinned 2026-09-10

# 설치 디렉토리
INSTALL_DIR="${INSTALL_DIR:-$HOME/claude_config_backup}"

# ── Argument parsing + non-interactive prompt helper (issue #778) ─────────────
# Mirrors the scripts/install.sh FORCE_MODE / --type contract so the advertised
# `curl ... | bash` one-liner keeps working: env overrides and --yes enable
# fully unattended installs, and a /dev/tty fallback restores real prompts when
# stdin is the piped script body rather than a keyboard.
FORCE_MODE="${FORCE_MODE:-0}"
_PENDING_TYPE=""
_ARG_TOOLS=""
_arg_prev=""
for _arg in "$@"; do
    if [ "$_arg_prev" = "--type" ]; then
        _PENDING_TYPE="$_arg"; _arg_prev=""; continue
    fi
    if [ "$_arg_prev" = "--tools" ]; then
        _ARG_TOOLS="$_arg"; _arg_prev=""; continue
    fi
    case "$_arg" in
        --yes|-y) FORCE_MODE=1 ;;
        --type|--tools) ;;  # value consumed on the next iteration via _arg_prev
        --tools=*) _ARG_TOOLS="${_arg#*=}" ;;
        -h|--help)
            sed -n '3,15p' "${BASH_SOURCE[0]}" 2>/dev/null | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *)
            echo "bootstrap.sh: unknown argument '$_arg'" >&2
            echo "Run with --help for usage." >&2
            exit 2 ;;
    esac
    _arg_prev="$_arg"
done
[ -n "$_PENDING_TYPE" ] && INSTALL_TYPE="${INSTALL_TYPE:-$_PENDING_TYPE}"
unset _arg _arg_prev _PENDING_TYPE

# bootstrap_read <varname> <prompt> <default>
# Resolve a prompt value, in priority order:
#   1. a pre-set non-empty env var of the same name (install.sh vocabulary:
#      INSTALL_TYPE / PROJECT_DIR / INSTALL_NPM / OVERWRITE / ...),
#   2. under FORCE_MODE (--yes/-y): the default, with no prompt,
#   3. an interactive prompt, read from /dev/tty when stdin is not a terminal
#      (the `curl | bash` case where stdin is the script body),
#   4. the default when no terminal is available at all (CI / non-tty).
# The `|| true` keeps an EOF read from aborting under `set -euo pipefail`.
bootstrap_read() {
    local __var="$1" __prompt="$2" __default="$3" __reply=""
    if [ -n "${!__var:-}" ]; then return 0; fi
    if [ "${FORCE_MODE:-0}" = "1" ]; then
        printf -v "$__var" '%s' "$__default"; return 0
    fi
    if [ -t 0 ]; then
        read -r -p "$__prompt" __reply || true
    elif [ -r /dev/tty ]; then
        read -r -p "$__prompt" __reply < /dev/tty || true
    fi
    printf -v "$__var" '%s' "${__reply:-$__default}"
}

# Test-only prompt-resolution mode for CI smoke tests. It runs after argument
# parsing and bootstrap_read are loaded, but before dependency checks, cloning,
# or filesystem installation, so tests can exercise the piped non-tty entry
# point hermetically.
if [ "${CLAUDE_CONFIG_BOOTSTRAP_TEST_MODE:-}" = "prompt-resolution" ]; then
    bootstrap_read INSTALL_TYPE "선택 (1-4) [기본값: 1]: " "1"
    printf 'FORCE_MODE=%s\n' "${FORCE_MODE:-0}"
    printf 'INSTALL_TYPE=%s\n' "${INSTALL_TYPE:-}"
    if [ -t 0 ]; then
        printf 'STDIN_TTY=1\n'
    else
        printf 'STDIN_TTY=0\n'
    fi
    exit 0
fi
# ──────────────────────────────────────────────────────────────────────────────
CLAUDE_DIR="$HOME/.claude"

echo -e "${BLUE}"
cat << 'EOF'
╔═══════════════════════════════════════════════════════════════╗
║                                                               ║
║       Claude Configuration Bootstrap Installer               ║
║                                                               ║
╚═══════════════════════════════════════════════════════════════╝
EOF
echo -e "${NC}"

# 함수 정의
info() { echo -e "${BLUE}ℹ️  $1${NC}"; }
success() { echo -e "${GREEN}✅ $1${NC}"; }
warning() { echo -e "${YELLOW}⚠️  $1${NC}"; }
error() { echo -e "${RED}❌ $1${NC}"; exit 1; }

# Path-guarded rm helper (M1.3, see #566).
# This file is consumed via `curl | bash`, so the canonical helper at
# scripts/lib/safe-rm.sh is unavailable when clone_repository() removes
# a stale $INSTALL_DIR. The function is intentionally inlined here and
# kept byte-equivalent in semantics with scripts/lib/safe-rm.sh.
# Resolves the canonical path via portable `realpath`, then asserts it lies
# under an allow-listed prefix before deleting. See safe-rm.sh for the
# full threat model and allow-list rationale.
safe_rm_rf() {
    local raw="${1:-}"
    if [ -z "$raw" ]; then
        echo "safe_rm_rf: target required" >&2
        return 1
    fi
    # Idempotent: missing target is not an error.
    if [ ! -e "$raw" ] && [ ! -L "$raw" ]; then
        return 0
    fi
    local target home_root tmp_root
    target=$(realpath -- "$raw") || {
        echo "safe_rm_rf: cannot resolve $raw" >&2
        return 1
    }
    if [ ! -e "$target" ]; then
        echo "safe_rm_rf: cannot resolve $raw" >&2
        return 1
    fi
    home_root=$(realpath -- "$HOME") || {
        echo "safe_rm_rf: cannot resolve HOME allow-list root" >&2
        return 1
    }
    tmp_root=$(realpath -- /tmp) || {
        echo "safe_rm_rf: cannot resolve /tmp allow-list root" >&2
        return 1
    }
    case "$target" in
        "$home_root"/.claude/*) ;;
        "$home_root"/.claude-backup/*) ;;
        "$home_root"/claude_config_backup/*) ;;
        "$tmp_root"/claude-*) ;;
        *)
            echo "safe_rm_rf: refused — $target is outside allow-listed prefix" >&2
            return 1
            ;;
    esac
    rm -rf -- "$target"
}

# 의존성 확인
check_dependencies() {
    info "의존성 확인 중..."

    # Required tools enforced by common_harness hooks (see PREREQUISITES.md).
    # `gh` and `perl` are checked in addition to git/curl because the
    # merge-gate-guard PreToolUse guard and the `lib/timeout-wrapper.sh`
    # fallback rely on them.
    local missing=()
    for cmd in jq gh git perl; do
        if ! command -v "$cmd" >/dev/null 2>&1; then
            missing+=("$cmd")
        fi
    done

    if ! command -v curl &> /dev/null && ! command -v wget &> /dev/null; then
        missing+=("curl-or-wget")
    fi

    if [ ${#missing[@]} -gt 0 ]; then
        error "필수 도구가 설치되어 있지 않습니다: ${missing[*]}. 설치 안내는 PREREQUISITES.md를 참고하세요."
    fi

    success "의존성 확인 완료"
}

# Claude Code CLI 설치 확인 및 자동 설치
# batch-issue-work.sh 등이 `claude` 명령을
# 호출하므로 미설치 시 silent failure가 발생한다. 본 함수는 부트스트랩 시점에
# 사용자 동의 하에 Anthropic 공식 native installer로 Claude Code CLI를 설치한다.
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
    echo "  Claude Code CLI는 batch scripts(issue-work, pr-work) 등이"
    echo "  의존하는 핵심 도구입니다. 미설치 상태에서는 일부 기능이 동작하지 않습니다."
    echo ""

    bootstrap_read INSTALL_CLAUDE "Claude Code CLI를 지금 설치하시겠습니까? (y/n) [기본값: y]: " "y"

    if [ "$INSTALL_CLAUDE" != "y" ]; then
        warning "Claude Code CLI 설치 건너뜀. 추후 수동 설치 가이드:"
        echo "    https://code.claude.com/docs/en/setup"
        echo "  또는 본 스크립트를 다시 실행해 sha256 검증된 자동 설치를 진행하세요."
        return 0
    fi

    # Native installer는 Anthropic 공식 권장 방식이며 백그라운드 자동 업데이트를 지원한다.
    # 설치 경로: ~/.local/bin/claude → ~/.local/share/claude/versions/<ver>
    #
    # Supply-chain hardening (M1.2b, see #565; lib extraction #620):
    # Delegates to hooks/lib/installer-fetch.sh which encapsulates the
    # download → verify-sha256 → run contract. Source it from the clone so
    # bootstrap.sh, scripts/install.sh and bootstrap.ps1 share one
    # implementation; the lib is fetched as part of the tagged repo, so the
    # GITHUB_REF pin is the integrity root for every subsequent verification.
    local install_status=1
    # Guard the sourced lib (mirrors scripts/install.sh and bootstrap.ps1):
    # a missing lib must not abort the whole run under `set -euo pipefail`.
    if [ ! -f "$INSTALL_DIR/hooks/lib/installer-fetch.sh" ]; then
        warning "installer-fetch.sh missing — skipping CLI install (clone may be incomplete)"
        return 0
    fi
    # shellcheck disable=SC1091
    source "$INSTALL_DIR/hooks/lib/installer-fetch.sh"
    if installer_fetch_verify_run \
        "$ANTHROPIC_INSTALLER_URL" \
        "$ANTHROPIC_INSTALLER_SHA256" \
        "claude-installer"; then
        install_status=0
    fi

    if [ $install_status -eq 0 ]; then
        # 새로 만들어진 ~/.local/bin이 현재 셸 PATH에 없을 수 있으므로 일시 prepend.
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
        echo "  Anthropic 공식 설치 가이드를 참고하세요: https://code.claude.com/docs/en/setup"
        echo "  또는 본 스크립트를 다시 실행해 sha256 검증된 자동 설치를 재시도하세요."
    fi
}

# 저장소 클론
clone_repository() {
    info "저장소 클론 중..."

    if [ -d "$INSTALL_DIR" ]; then
        warning "기존 설치 디렉토리가 존재합니다: $INSTALL_DIR"
        bootstrap_read OVERWRITE "덮어쓰시겠습니까? (y/n) [기본값: n]: " "n"

        if [ "$OVERWRITE" = "y" ]; then
            safe_rm_rf "$INSTALL_DIR"
        else
            info "기존 디렉토리를 사용합니다. git pull 실행..."
            cd "$INSTALL_DIR"
            git pull origin "$GITHUB_REF"
            return
        fi
    fi

    # GitHub에서 클론 (pinned to GITHUB_REF, --depth 1 for bandwidth efficiency)
    git clone --branch "$GITHUB_REF" --depth 1 "https://github.com/$GITHUB_USER/$GITHUB_REPO.git" "$INSTALL_DIR"
    success "저장소 클론 완료: $INSTALL_DIR (ref: $GITHUB_REF)"
}

# copy_bootstrap_files <source_dir> <dest_dir> <glob> <executable:0|1> [manifest_key_prefix]
copy_bootstrap_files() {
    local src_dir="$1" dest_dir="$2" pattern="$3" executable="$4" key_prefix="${5:-}"
    local src dest

    mkdir -p "$dest_dir" || return 1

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

deploy_bootstrap_hooks() {
    local hooks_src="$INSTALL_DIR/adapters/claude/hooks"
    local hooks_dst="$CLAUDE_DIR/hooks"
    local hooks_lib_src="$hooks_src/lib"
    local guards_src="$INSTALL_DIR/core/guards"
    local shared_lib_src="$INSTALL_DIR/hooks/lib"
    local lib

    if [ ! -d "$hooks_src" ]; then
        echo "hook source directory missing: $hooks_src" >&2
        return 1
    fi

    copy_bootstrap_files "$hooks_src" "$hooks_dst" "*.sh" 1 "hooks" || return 1

    # adapters/claude/hooks/lib/*.sh (issue #586). The *.sh glob above does not
    # recurse, so libraries under lib/ need their own copy.
    if [ -d "$hooks_lib_src" ]; then
        copy_bootstrap_files "$hooks_lib_src" "$hooks_dst/lib" "*.sh" 1 "hooks/lib" || return 1
    fi

    # The core guards (#1077) go to hooks/guards/, where the Claude entries of
    # the same name source them. tokenize-shell.sh and timeout-wrapper.sh,
    # which dangerous-command-guard and merge-gate-guard source at run time,
    # keep their installed place in hooks/lib/; a core guard reads it when no
    # lib/ sits beside it.
    if [ -d "$guards_src" ]; then
        copy_bootstrap_files "$guards_src" "$hooks_dst/guards" "*.sh" 1 "hooks/guards" || return 1
        copy_bootstrap_files "$guards_src/lib" "$hooks_dst/lib" "*.sh" 1 "hooks/lib" || return 1
    fi

    # 공유 검증 라이브러리 설치. 이를 쓰던 PreToolUse 가드는 #964에서 제거되었지만
    # scripts/install.sh와 같은 런타임 계약을 유지한다.
    if [ -d "$shared_lib_src" ]; then
        for lib in validate-commit-message.sh validate-language.sh validate-traceability.sh; do
            if [ -f "$shared_lib_src/$lib" ]; then
                copy_bootstrap_files "$shared_lib_src" "$hooks_dst/lib" "$lib" 1 "hooks/lib" || return 1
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

deploy_bootstrap_scripts() {
    local scripts_src="$INSTALL_DIR/global/scripts"
    local scripts_dst="$CLAUDE_DIR/scripts"
    local memory_script

    if [ -d "$scripts_src" ]; then
        copy_bootstrap_files "$scripts_src" "$scripts_dst" "*.sh" 1 "scripts" || return 1
    fi

    # Memory sync scripts and validators (issue #958), same set as
    # scripts/install.sh. settings.json registers memory-write-guard.sh, which
    # allows the write unchecked when ~/.claude/scripts/memory/ lacks the
    # validators, so they ship before settings.json is published. Unix-only
    # (#795): bootstrap.ps1 has no counterpart.
    if [ -d "$INSTALL_DIR/scripts/memory" ]; then
        for memory_script in memory-sync.sh memory-status.sh memory-notify.sh; do
            if [ -f "$INSTALL_DIR/scripts/$memory_script" ]; then
                copy_bootstrap_files "$INSTALL_DIR/scripts" "$scripts_dst" "$memory_script" 1 "scripts" || return 1
            fi
        done
        copy_bootstrap_files "$INSTALL_DIR/scripts/memory" "$scripts_dst/memory" "*.sh" 1 "scripts/memory" || return 1
    fi

    return 0
}

install_bootstrap_settings_and_hooks() {
    local settings_src="$INSTALL_DIR/global/settings.json"
    local settings_dst="$CLAUDE_DIR/settings.json"
    local settings_tmp="$CLAUDE_DIR/.settings.json.tmp.$$"
    local agent_language="${AGENT_LANGUAGE:-korean}"
    local content_language="${CONTENT_LANGUAGE:-english}"
    local settings_updated=0

    [ -f "$settings_src" ] || return 0

    # Stage settings first, then publish only after hook deployment succeeds.
    # This keeps ~/.claude/settings.json from pointing at missing runtime hooks.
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

    # The guard ask mode (#1094): INSTALL_GUARD_ASK_MODE (ask, resolve or
    # auto), else the installed one.
    local guard_mode="${INSTALL_GUARD_ASK_MODE:-}"
    [ -n "$guard_mode" ] || guard_mode="$(guard_ask_mode_of_settings "$settings_dst")"
    apply_guard_ask_mode "$settings_tmp" "$guard_mode" || {
        rm -f "$settings_tmp"
        error "the guard ask mode could not be written. settings.json was not changed."
    }

    # Status 1 means there is no jq, which the summary below reports.
    local update_status=0
    update_claude_settings_json "$settings_tmp" "$agent_language" "$content_language" || update_status=$?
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

    if ! deploy_bootstrap_hooks; then
        rm -f "$settings_tmp"
        error "Hook 스크립트 배포 실패. settings.json을 변경하지 않았습니다."
    fi

    if ! deploy_bootstrap_scripts; then
        rm -f "$settings_tmp"
        error "Utility 스크립트 배포 실패. settings.json을 변경하지 않았습니다."
    fi

    mv -f "$settings_tmp" "$settings_dst" || {
        rm -f "$settings_tmp"
        error "settings.json 게시 실패"
    }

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
        warning "guard ask mode: $guard_mode -- confirmation prompts of the guards are not sent to you (HOOKS.md, Guard ask mode). Reinstall with INSTALL_GUARD_ASK_MODE=ask to turn it off."
    fi
    if [ "$settings_updated" = "1" ]; then
        success "settings.json (에이전트: $agent_language, 컨텐츠: $content_language) 설치 완료"
    else
        success "settings.json 설치 완료 (기본값)"
    fi
    success "Hook 스크립트 (hooks/ + lib/) 설치 완료!"
}

# 글로벌 설정 설치
install_global() {
    info "글로벌 설정 설치 중..."

    # ~/.claude 디렉토리 생성
    mkdir -p "$CLAUDE_DIR"

    # 설치 매니페스트 헬퍼 로드 (SHA-256 해시 기반 로컬 변경 보존)
    # shellcheck disable=SC1091
    source "$INSTALL_DIR/scripts/install-manifest.sh"
    manifest_reset_managed_keys
    # shellcheck disable=SC1091
    source "$INSTALL_DIR/scripts/lib/install-prompts.sh"

    # 파일 복사 (매니페스트 가드: 로컬 편집은 기본적으로 유지)
    #
    # git-identity.md is seeded on a staged copy of the SOURCE, never on the
    # deployed file. Seeding afterwards left the manifest holding the repo hash
    # while the file on disk held the seeded one, so the next install saw a
    # divergence it had created itself and prompted for it, every time (#916).
    for gf in CLAUDE.md commit-settings.md git-identity.md token-management.md; do
        # commit-settings.md is rendered from its .tmpl below, once the language
        # policy is known. Copying the raw file stated the English policy under
        # every other one (#984).
        if [ "$gf" = "commit-settings.md" ] && [ -f "$INSTALL_DIR/global/commit-settings.md.tmpl" ]; then
            continue
        fi
        src="$INSTALL_DIR/global/$gf"
        dest="$CLAUDE_DIR/$gf"
        [ -f "$src" ] || continue
        seed_tmp=""
        if [ "$gf" = "git-identity.md" ]; then
            seed_tmp="$(manifest_mktemp git-identity)" || error "git-identity.md could not be staged."
            cp "$src" "$seed_tmp"
            if seed_git_identity "$seed_tmp"; then
                src="$seed_tmp"
                success "git-identity.md: git config로 자동 채우기 완료 (${SEED_GIT_IDENTITY_NAME} <${SEED_GIT_IDENTITY_EMAIL}>)"
            else
                rm -f "$seed_tmp"
                seed_tmp=""
            fi
        fi
        if manifest_copy_file "$src" "$dest" "$gf"; then
            success "$gf 설치됨"
        else
            info "$gf 로컬 변경 유지"
        fi
        [ -n "$seed_tmp" ] && rm -f "$seed_tmp"
    done
    unset seed_tmp

    # Reinstall: keep the previously chosen language policy (issue #780).
    seed_language_from_settings "$HOME/.claude/settings.json"

    # Language policy selection (Unified Language Profile)
    prompt_language_profile

    # Shared instructions (#1079): the same rendered ~/.agents/instructions.md
    # scripts/install.sh deploys, imported by ~/.claude/CLAUDE.md.
    # shellcheck disable=SC1091
    source "$INSTALL_DIR/scripts/lib/shared-instructions.sh"
    install_shared_instructions "$INSTALL_DIR" || error "~/.agents/instructions.md could not be installed."
    BOOTSTRAP_SHARED_INSTALLED=1

    # conversation-language.md 템플릿 처리
    if [ -f "$INSTALL_DIR/global/conversation-language.md.tmpl" ]; then
        local template_status=0
        guarded_template_copy "$INSTALL_DIR/global/conversation-language.md.tmpl" "$CLAUDE_DIR/conversation-language.md" "conversation-language.md" "$AGENT_DISPLAY_LANG" || template_status=$?
        [ "$template_status" -le 1 ] || error "conversation-language.md could not be rendered."
        if [ "$template_status" -eq 0 ]; then
            manifest_track_key "conversation-language.md"
            success "conversation-language.md 설치됨 (언어: $AGENT_DISPLAY_LANG)"
        else
            manifest_track_key "conversation-language.md"
            info "conversation-language.md 로컬 변경 유지"
        fi
    else
        # Static-file fallback. The default repo ships only the .tmpl, so this
        # branch is unreachable in normal use. It exists to support fork users
        # who replace the .tmpl with a hand-edited static .md — preserving
        # their file via guarded_copy instead of silently dropping it.
        if [ -f "$INSTALL_DIR/global/conversation-language.md" ]; then
            if guarded_copy "$INSTALL_DIR/global/conversation-language.md" "$CLAUDE_DIR/conversation-language.md" "conversation-language.md"; then
                manifest_track_key "conversation-language.md"
                success "conversation-language.md 설치됨"
            else
                manifest_track_key "conversation-language.md"
                info "conversation-language.md 로컬 변경 유지"
            fi
        fi
    fi

    # global/.claudeignore. Guaranteed under ~/.claude/ by
    # docs/CLAUDE_DOCKER_CONTRACT.md for every full-install entry point,
    # including bootstrap; only install.sh honoured it before #914.
    if [ -f "$INSTALL_DIR/global/.claudeignore" ]; then
        if manifest_copy_file "$INSTALL_DIR/global/.claudeignore" "$CLAUDE_DIR/.claudeignore" ".claudeignore"; then
            success ".claudeignore 설치됨"
        else
            info ".claudeignore 로컬 변경 유지"
        fi
    fi

    # Legacy settings.json migration warning (informational only).
    warn_legacy_settings_value "$HOME/.claude/settings.json" || true

    # settings.json + hooks 디렉토리 설치 (settings.json이 참조하는 런타임 가드)
    # settings.json은 ~/.claude/hooks/*.sh 가드 다수를 참조하므로, 설정 복사와
    # 훅 배포를 한 트랜잭션으로 처리해 "설정은 있는데 훅이 없는" 조용한 보안
    # 공백을 막는다. Hook 배포 실패 시 settings.json은 게시하지 않는다.
    install_bootstrap_settings_and_hooks

    # 글로벌 skills 및 commands 설치
    # `_internal/` 하위 격리 + `disable-model-invocation: true`가 적용된 스킬군은
    # Claude Code 슬래시 카탈로그에 노출되지 않으며, 글로벌 CLAUDE.md의
    # "Skill Aliases" 키워드 목록에 따라 leading keyword 호출로만 실행된다.
    if [ -d "$INSTALL_DIR/global/skills" ]; then
        mkdir -p "$CLAUDE_DIR/skills"
        manifest_copy_tree "$INSTALL_DIR/global/skills" "$CLAUDE_DIR/skills" "skills"
        skill_count=$(find "$CLAUDE_DIR/skills" -name "SKILL.md" | wc -l | tr -d ' ')
        success "글로벌 skills 설치 완료 (${skill_count}개)"
    fi
    if [ -d "$INSTALL_DIR/global/commands" ]; then
        mkdir -p "$CLAUDE_DIR/commands"
        manifest_copy_tree "$INSTALL_DIR/global/commands" "$CLAUDE_DIR/commands" "commands"
        success "글로벌 commands 설치 완료"
    fi

    manifest_seed_retired_managed "$CLAUDE_DIR" \
        "commands/_policy.md" "dc099752233e505ecec34e8ea87f0b4d5af2409fef2090fb36719caa0faf58c8" \
        "commands/branch-cleanup.md" "3e7fc38c324cfc9cea639e95394d7819e7768364d12023ec0b36b91f9230b09d" \
        "commands/doc-review.md" "be659114c43ef29423c74d7b33e0f594b80c134b38fb7c5b61e6935cae88c26f" \
        "commands/implement-all-levels.md" "b675f8e689e8aca71eb67e8666acc98018ad70b746d16655476b5939380737be" \
        "commands/issue-create.md" "c654ab412f320b9d97553f92a510cf5de13a5d0a7ed5e14212ca62534887ae71" \
        "commands/issue-work.md" "048a26140b03862c5b10630853115ee656056f45cedfd0a0b6ec814bf7225684" \
        "commands/pr-work.md" "2ecf1a78271c553e2310b57b2a1deb026a07ae01b84c1f856638293ab41f1199" \
        "commands/release.md" "93fd6d2f7800deada2868b97b65ef486f42482b5e2f1224c35f732ebfeb1c013" \
        "hooks/known-issues.json" "2b853ec2b2f40482e44f7d88996af00d97e97ca8bf6376ab7ea22bc1307a6e07"
    manifest_prune_tracked "$CLAUDE_DIR"

    # tmux 설정 설치
    if [ -f "$INSTALL_DIR/global/tmux.conf" ]; then
        cp "$INSTALL_DIR/global/tmux.conf" "$HOME/.tmux.conf"
        mkdir -p "$HOME/.local/tmux_logs"
        success "tmux 설정 설치 완료"
    fi

    # ccstatusline 설정 설치 (~/.config/ccstatusline/ — ccstatusline 기본 설정 경로)
    if [ -d "$INSTALL_DIR/global/ccstatusline" ]; then
        mkdir -p "$HOME/.config/ccstatusline"
        cp "$INSTALL_DIR/global/ccstatusline/settings.json" "$HOME/.config/ccstatusline/"
        success "ccstatusline 설정 설치 완료"
    fi

    # npm 패키지 설치 (statusline 의존성)
    if command -v npm &> /dev/null; then
        bootstrap_read INSTALL_NPM "Statusline npm 패키지를 설치하시겠습니까? (y/n) [기본값: y]: " "y"
        if [ "$INSTALL_NPM" = "y" ]; then
            if npm install -g ccstatusline claude-limitline 2>/dev/null; then
                success "npm 패키지 설치 완료 (ccstatusline, claude-limitline)"
            else
                warning "npm 패키지 설치 실패. 수동 설치: npm install -g ccstatusline claude-limitline"
            fi
        fi
    else
        warning "npm 미설치. Statusline 의존성: npm install -g ccstatusline claude-limitline"
    fi

    success "글로벌 설정 설치 완료"
}

# Git identity 개인화 안내
personalize_git_identity() {
    echo ""
    if grep -qE "YOUR NAME|YOUR EMAIL" "$CLAUDE_DIR/git-identity.md" 2>/dev/null; then
        warning "Git Identity에 기본 placeholder가 남아 있습니다. 개인 정보로 수정하세요."
    else
        info "Git Identity가 준비되었습니다. 필요하면 값을 확인하거나 수정하세요."
    fi
    echo ""
    echo "  현재 설정:"
    grep -E "^(name|email):" "$CLAUDE_DIR/git-identity.md" 2>/dev/null || true
    echo ""
    echo "  수정 방법:"
    echo "    vi ~/.claude/git-identity.md"
    echo ""

    bootstrap_read EDIT_NOW "지금 수정하시겠습니까? (y/n) [기본값: n]: " "n"

    if [ "$EDIT_NOW" = "y" ]; then
        ${EDITOR:-vi} "$CLAUDE_DIR/git-identity.md"
        success "Git identity 수정 완료"
    fi
}

# 설치 타입 선택
select_install_type() {
    echo ""
    info "설치 타입을 선택하세요:"
    echo "  1) 글로벌 설정만 설치 (~/.claude/)"
    echo "  2) 프로젝트 설정만 설치 (현재 디렉토리)"
    echo "  3) 둘 다 설치 (권장)"
    echo "  4) 저장소만 클론 (수동 설치)"
    echo ""
    bootstrap_read INSTALL_TYPE "선택 (1-4) [기본값: 1]: " "1"
}

# 프로젝트 설정 설치
install_project() {
    echo ""
    bootstrap_read PROJECT_DIR "프로젝트 디렉토리 경로 [기본값: $(pwd)]: " "$(pwd)"

    if [ ! -d "$PROJECT_DIR" ]; then
        error "디렉토리가 존재하지 않습니다: $PROJECT_DIR"
    fi

    info "프로젝트 설정 설치 중: $PROJECT_DIR"

    # 정책 템플릿 렌더링 준비 (issue #760)
    # install-prompts.sh는 render_policy_tmpls_in_dir와 언어 프로파일 프롬프트를
    # 제공한다. 프로젝트-단독 설치(타입 2)에서는 install_global이 호출되지 않으므로
    # 이 시점에 lib 소싱과 언어 프로파일 해소가 모두 필요하다. 둘 다 멱등:
    #   - lib는 INSTALL_PROMPTS_SH_LOADED 가드로 재소싱이 no-op
    #   - 언어 변수가 이미 설정된 경우(타입 3에서 install_global이 프롬프트함)
    #     재프롬프트하지 않도록 미설정일 때만 prompt_language_profile 호출
    # shellcheck disable=SC1091
    source "$INSTALL_DIR/scripts/lib/install-prompts.sh"
    # Reinstall: keep the previously chosen language policy (issue #780).
    seed_language_from_settings "$HOME/.claude/settings.json"
    if [ -z "${AGENT_LANGUAGE:-}" ] || [ -z "${CONTENT_LANGUAGE:-}" ]; then
        prompt_language_profile
    fi

    if ! type manifest_copy_file >/dev/null 2>&1; then
        # shellcheck disable=SC1091
        source "$INSTALL_DIR/scripts/install-manifest.sh"
    fi

    local previous_manifest_path="${MANIFEST_PATH:-}"

    # 파일 복사
    mkdir -p "$PROJECT_DIR/.claude"
    MANIFEST_PATH="$PROJECT_DIR/.claude/.install-manifest.json"
    manifest_reset_managed_keys

    if manifest_copy_file "$INSTALL_DIR/project/CLAUDE.md" "$PROJECT_DIR/CLAUDE.md" "CLAUDE.md"; then
        success "프로젝트 CLAUDE.md 설치 완료"
    else
        info "프로젝트 CLAUDE.md 로컬 변경 유지"
    fi

    # AGENTS.md, which the template CLAUDE.md imports (#1079).
    # shellcheck disable=SC1091
    source "$INSTALL_DIR/scripts/lib/shared-instructions.sh"
    install_project_agents_md "$INSTALL_DIR" "$PROJECT_DIR" || error "AGENTS.md could not be installed."

    # .claude 디렉토리 설치
    if [ -d "$INSTALL_DIR/project/.claude/rules" ]; then
        local rules_tmp
        rules_tmp="$(manifest_mktemp rules -d)" || error "the project rules could not be rendered."
        cp -R "$INSTALL_DIR/project/.claude/rules"/. "$rules_tmp/"
        # issue #760: 복사된 rules/ 안의 .md.tmpl을 정책 phrase로 치환
        # (install.sh와 동일한 single-source 렌더 함수)
        render_policy_tmpls_in_dir "$rules_tmp"
        manifest_copy_tree "$rules_tmp" "$PROJECT_DIR/.claude/rules" ".claude/rules"
        rm -rf "$rules_tmp"
    fi
    [ -d "$INSTALL_DIR/project/.claude/reference" ] && manifest_copy_tree "$INSTALL_DIR/project/.claude/reference" "$PROJECT_DIR/.claude/reference" ".claude/reference"
    [ -d "$INSTALL_DIR/project/.claude/skills" ] && manifest_copy_tree "$INSTALL_DIR/project/.claude/skills" "$PROJECT_DIR/.claude/skills" ".claude/skills"
    [ -d "$INSTALL_DIR/project/.claude/commands" ] && manifest_copy_tree "$INSTALL_DIR/project/.claude/commands" "$PROJECT_DIR/.claude/commands" ".claude/commands"
    [ -d "$INSTALL_DIR/project/.claude/agents" ] && manifest_copy_tree "$INSTALL_DIR/project/.claude/agents" "$PROJECT_DIR/.claude/agents" ".claude/agents"
    [ -f "$INSTALL_DIR/project/.claude/settings.json" ] && manifest_copy_file "$INSTALL_DIR/project/.claude/settings.json" "$PROJECT_DIR/.claude/settings.json" ".claude/settings.json" || true
    [ -f "$INSTALL_DIR/project/.claudeignore" ] && manifest_copy_file "$INSTALL_DIR/project/.claudeignore" "$PROJECT_DIR/.claudeignore" ".claudeignore" || true

    manifest_seed_retired_managed "$PROJECT_DIR" \
        ".claude/commands/_policy.md" "7144bf54352362eb3d523d05a1712732aec8e82fc95ea9db0cbc79269e2bf9b1" \
        ".claude/commands/code-quality.md" "8c1e6ca0470582936fb96491d4aff7e23706da45b96ba38c51d43ba255f8f544" \
        ".claude/commands/git-status.md" "4602f6ea8ffb18b05d5698c85d060b3d6f01913a4258e778bd6b898611ca9d33" \
        ".claude/commands/pr-review.md" "3dbd7d788b1e19b1d04654e03eaf8531c933e6b7462120ffdc03d5d7f9658711"
    manifest_prune_tracked "$PROJECT_DIR"
    MANIFEST_PATH="$previous_manifest_path"

    success "프로젝트 설정 설치 완료"
}

# resolve_bootstrap_tools: the tool selection of scripts/install.sh (#1083),
# from the cloned scripts/lib/install-prompts.sh. A Codex found on this
# machine without jq, which its hook entry needs, is skipped.
resolve_bootstrap_tools() {
    # shellcheck disable=SC1091
    source "$INSTALL_DIR/scripts/lib/install-prompts.sh"
    resolve_install_tools "${_ARG_TOOLS:-${INSTALL_TOOLS:-}}" "${INSTALL_CODEX:-}" "${INSTALL_TYPE:-}" \
        || error "$(resolve_install_tools "${_ARG_TOOLS:-${INSTALL_TOOLS:-}}" "${INSTALL_CODEX:-}" "${INSTALL_TYPE:-}" 2>&1 >/dev/null)"
    if install_tools_has "$INSTALL_TOOLS" codex && ! command -v jq > /dev/null 2>&1; then
        if [ "$INSTALL_TOOLS_SOURCE" = "detected" ]; then
            warning "Codex CLI was found, but jq is missing, which its hook entry needs: the Codex adapter is skipped."
            INSTALL_TOOLS="$(normalize_install_tools "${INSTALL_TOOLS%codex}")" || INSTALL_TOOLS=claude
        else
            error "Codex target: jq is required by the hook entry and was not found; install jq and run again."
        fi
    fi
    if [ "$INSTALL_TOOLS_SOURCE" = "detected" ]; then
        info "Tools: $INSTALL_TOOLS (found on this machine; choose with --tools claude,codex)"
    else
        info "Tools: $INSTALL_TOOLS"
    fi
}

# install_bootstrap_codex: the shared tree, unless the global install wrote it
# in this run, and the Codex CLI adapter (scripts/lib/codex-target.sh).
install_bootstrap_codex() {
    info "Codex CLI adapter 설치 중..."
    if ! type manifest_copy_file >/dev/null 2>&1; then
        # shellcheck disable=SC1091
        source "$INSTALL_DIR/scripts/install-manifest.sh"
    fi
    if [ "${BOOTSTRAP_SHARED_INSTALLED:-0}" != "1" ]; then
        [ -n "${CONTENT_LANGUAGE:-}" ] || CONTENT_LANGUAGE="$(read_settings_content_language "$HOME/.claude/settings.json")"
        CONTENT_LANGUAGE="${CONTENT_LANGUAGE:-english}"
        # shellcheck disable=SC1091
        source "$INSTALL_DIR/scripts/lib/shared-instructions.sh"
        install_shared_instructions "$INSTALL_DIR" || error "~/.agents could not be installed."
        BOOTSTRAP_SHARED_INSTALLED=1
    fi
    # shellcheck disable=SC1091
    source "$INSTALL_DIR/scripts/lib/codex-target.sh"
    install_codex_target "$INSTALL_DIR" || error "Codex target install failed. See the message above."
}

# 메인 실행
main() {
    check_dependencies
    # clone_repository must run before ensure_claude_cli — the latter sources
    # hooks/lib/installer-fetch.sh from the just-cloned tag (#620). Trust
    # root: GITHUB_REF tag → cloned hooks/lib/* → pinned sha256 verification.
    clone_repository
    resolve_bootstrap_tools
    if ! install_tools_has "$INSTALL_TOOLS" claude; then
        # Codex alone: no Claude Code CLI check, no install type, no ~/.claude.
        install_bootstrap_codex
        echo ""
        success "설치 완료! (shared tree: ~/.agents, Codex CLI: ${CODEX_HOME:-$HOME/.codex})"
        info "확인: cd $INSTALL_DIR && ./scripts/verify.sh --tools codex"
        return 0
    fi
    ensure_claude_cli
    select_install_type

    case $INSTALL_TYPE in
        1)
            install_global
            personalize_git_identity
            ;;
        2)
            install_project
            ;;
        3)
            install_global
            install_project
            personalize_git_identity
            ;;
        4)
            info "저장소가 클론되었습니다: $INSTALL_DIR"
            info "수동으로 ./scripts/install.sh를 실행하세요."
            ;;
        *)
            error "잘못된 선택입니다."
            ;;
    esac
    if install_tools_has "$INSTALL_TOOLS" codex && [ "$INSTALL_TYPE" != "4" ]; then
        install_bootstrap_codex
    fi

    echo ""
    echo "======================================================"
    success "설치 완료!"
    echo "======================================================"
    echo ""

    info "설치된 위치:"
    echo "  📂 백업 저장소: $INSTALL_DIR"
    [ "$INSTALL_TYPE" = "1" ] || [ "$INSTALL_TYPE" = "3" ] && echo "  📂 글로벌 설정: $CLAUDE_DIR"
    [ "$INSTALL_TYPE" = "2" ] || [ "$INSTALL_TYPE" = "3" ] && echo "  📂 프로젝트 설정: $PROJECT_DIR"
    if install_tools_has "$INSTALL_TOOLS" codex && [ "$INSTALL_TYPE" != "4" ]; then
        echo "  📂 Codex CLI: ${CODEX_HOME:-$HOME/.codex} (shared tree: ~/.agents)"
    fi

    echo ""
    info "다음 단계:"
    echo "  1. Claude Code 재시작"
    echo "  2. 설정 확인: cat ~/.claude/CLAUDE.md"
    echo "  3. Statusline 패키지: npm install -g ccstatusline claude-limitline"
    echo "  4. 동기화: cd $INSTALL_DIR && ./scripts/sync.sh"
    echo ""

    success "Happy Coding with Claude! 🎉"
}

if [ "${CLAUDE_CONFIG_BOOTSTRAP_TEST_MODE:-}" = "atomic-deploy" ]; then
    mkdir -p "$CLAUDE_DIR"
    # shellcheck disable=SC1091
    source "$INSTALL_DIR/scripts/install-manifest.sh"
    install_bootstrap_settings_and_hooks
    exit 0
fi

# Test-only: the global install from INSTALL_DIR, with no clone and no CLI check,
# so that a test can run it on a checked-out tree.
if [ "${CLAUDE_CONFIG_BOOTSTRAP_TEST_MODE:-}" = "global-install" ]; then
    install_global
    exit 0
fi

# 스크립트 실행
main "$@"
