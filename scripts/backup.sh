#!/bin/bash

# Claude Configuration Backup Tool
# =================================
# 현재 시스템의 CLAUDE.md 설정을 백업하는 스크립트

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

# Path-guarded rm helper (M1.3, see #566). Replaces direct `rm -rf` on
# variable-derived targets with an allow-list check on the resolved
# canonical path.
# shellcheck disable=SC1091
source "$SCRIPT_DIR/lib/safe-rm.sh"

echo -e "${BLUE}"
cat << 'EOF'
╔═══════════════════════════════════════════════════════════════╗
║                                                               ║
║         Claude Configuration Backup Tool                     ║
║                                                               ║
╚═══════════════════════════════════════════════════════════════╝
EOF
echo -e "${NC}"

# 함수 정의
info() { echo -e "${BLUE}ℹ️  $1${NC}"; }
success() { echo -e "${GREEN}✅ $1${NC}"; }
warning() { echo -e "${YELLOW}⚠️  $1${NC}"; }
error() {
    echo -e "${RED}❌ $1${NC}" >&2
    exit 1
}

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

# 백업 타입 선택
echo ""
info "백업 타입을 선택하세요:"
echo "  1) 글로벌 설정만 백업 (~/.claude/)"
echo "  2) 프로젝트 설정만 백업"
echo "  3) 둘 다 백업 (권장)"
echo "  4) Enterprise 설정만 백업 (관리자 권한 필요할 수 있음)"
echo "  5) 전체 백업 (Enterprise + Global + Project)"
echo ""
read -p "선택 (1-5) [기본값: 3]: " BACKUP_TYPE
BACKUP_TYPE=${BACKUP_TYPE:-3}

# 백업 디렉토리 생성
TIMESTAMP=$(date +%Y%m%d_%H%M%S)
TEMP_BACKUP="$BACKUP_DIR/backup_$TIMESTAMP"
mkdir -p "$TEMP_BACKUP/global"
mkdir -p "$TEMP_BACKUP/project/.claude/rules"
mkdir -p "$TEMP_BACKUP/enterprise/rules"

# Enterprise 설정 백업
if [ "$BACKUP_TYPE" = "4" ] || [ "$BACKUP_TYPE" = "5" ]; then
    echo ""
    echo "======================================================"
    info "Enterprise 설정 백업 중..."
    echo "======================================================"

    ENTERPRISE_DIR="$(get_enterprise_dir)"
    info "Enterprise 경로: $ENTERPRISE_DIR"

    if [ -d "$ENTERPRISE_DIR" ]; then
        if [ -f "$ENTERPRISE_DIR/CLAUDE.md" ]; then
            cp "$ENTERPRISE_DIR/CLAUDE.md" "$TEMP_BACKUP/enterprise/"
            success "CLAUDE.md 백업됨"
        else
            warning "CLAUDE.md 없음"
        fi

        if [ -d "$ENTERPRISE_DIR/rules" ] && [ -n "$(ls -A "$ENTERPRISE_DIR/rules" 2>/dev/null)" ]; then
            cp -r "$ENTERPRISE_DIR/rules"/* "$TEMP_BACKUP/enterprise/rules/" || error "rules 디렉토리 백업 실패"
            success "rules 디렉토리 백업됨"
        fi
    else
        warning "Enterprise 디렉토리가 존재하지 않습니다: $ENTERPRISE_DIR"
    fi
fi

# 글로벌 설정 백업
if [ "$BACKUP_TYPE" = "1" ] || [ "$BACKUP_TYPE" = "3" ] || [ "$BACKUP_TYPE" = "5" ]; then
    echo ""
    echo "======================================================"
    info "글로벌 설정 백업 중..."
    echo "======================================================"

    if [ -f "$HOME/.claude/CLAUDE.md" ]; then
        cp "$HOME/.claude/CLAUDE.md" "$TEMP_BACKUP/global/"
        success "CLAUDE.md 백업됨"
    else
        warning "CLAUDE.md 없음"
    fi

    if [ -f "$HOME/.claude/conversation-language.md" ]; then
        cp "$HOME/.claude/conversation-language.md" "$TEMP_BACKUP/global/"
        success "conversation-language.md 백업됨"
    fi

    if [ -f "$HOME/.claude/git-identity.md" ]; then
        cp "$HOME/.claude/git-identity.md" "$TEMP_BACKUP/global/"
        success "git-identity.md 백업됨"
    fi

    if [ -f "$HOME/.claude/token-management.md" ]; then
        cp "$HOME/.claude/token-management.md" "$TEMP_BACKUP/global/"
        success "token-management.md 백업됨"
    fi

    if [ -f "$HOME/.claude/settings.json" ]; then
        cp "$HOME/.claude/settings.json" "$TEMP_BACKUP/global/"
        success "settings.json 백업됨"
    fi

    # Hook scripts are not backed up (#1089). They are repository sources
    # (adapters/claude/hooks, core/guards) that the installer copies; nothing
    # reads a global/hooks directory any more.
    if [ -d "$HOME/.claude/hooks" ]; then
        info "Hook scripts are not backed up: they are installed from this repository."
        echo "  An edited installed hook is reported by ./scripts/verify.sh; put the edit into"
        echo "  adapters/claude/hooks/ or core/guards/ to keep it."
    fi
fi

# 프로젝트 설정 백업
if [ "$BACKUP_TYPE" = "2" ] || [ "$BACKUP_TYPE" = "3" ] || [ "$BACKUP_TYPE" = "5" ]; then
    echo ""
    echo "======================================================"
    info "프로젝트 설정 백업 중..."
    echo "======================================================"

    # 프로젝트 디렉토리 입력
    read -p "프로젝트 디렉토리 경로: " PROJECT_DIR

    if [ -z "$PROJECT_DIR" ]; then
        warning "프로젝트 디렉토리 미지정, 건너뜀"
    elif [ ! -d "$PROJECT_DIR" ]; then
        error "디렉토리가 존재하지 않음: $PROJECT_DIR"
    else
        if [ -f "$PROJECT_DIR/CLAUDE.md" ]; then
            cp "$PROJECT_DIR/CLAUDE.md" "$TEMP_BACKUP/project/"
            success "프로젝트 CLAUDE.md 백업됨"
        fi

        # .claude/rules 디렉토리 백업
        if [ -d "$PROJECT_DIR/.claude/rules" ]; then
            cp -r "$PROJECT_DIR/.claude/rules"/* "$TEMP_BACKUP/project/.claude/rules/"
            success ".claude/rules 디렉토리 백업됨"
        fi

        # Reference 디렉토리 백업
        if [ -d "$PROJECT_DIR/.claude/reference" ]; then
            mkdir -p "$TEMP_BACKUP/project/.claude/reference"
            cp -r "$PROJECT_DIR/.claude/reference"/* "$TEMP_BACKUP/project/.claude/reference/"
            success "reference 디렉토리 백업됨"
        fi

        # .claude/settings.json 백업
        if [ -f "$PROJECT_DIR/.claude/settings.json" ]; then
            cp "$PROJECT_DIR/.claude/settings.json" "$TEMP_BACKUP/project/.claude/"
            success ".claude/settings.json 백업됨"
        fi

        # Skills 디렉토리 백업
        if [ -d "$PROJECT_DIR/.claude/skills" ]; then
            mkdir -p "$TEMP_BACKUP/project/.claude/skills"
            cp -r "$PROJECT_DIR/.claude/skills"/* "$TEMP_BACKUP/project/.claude/skills/"
            success "skills 디렉토리 백업됨"
        fi

        # Commands 디렉토리 백업
        if [ -d "$PROJECT_DIR/.claude/commands" ]; then
            mkdir -p "$TEMP_BACKUP/project/.claude/commands"
            cp -r "$PROJECT_DIR/.claude/commands"/* "$TEMP_BACKUP/project/.claude/commands/"
            success "commands 디렉토리 백업됨"
        fi

        # Agents 디렉토리 백업
        if [ -d "$PROJECT_DIR/.claude/agents" ]; then
            mkdir -p "$TEMP_BACKUP/project/.claude/agents"
            cp -r "$PROJECT_DIR/.claude/agents"/* "$TEMP_BACKUP/project/.claude/agents/"
            success "agents 디렉토리 백업됨"
        fi
    fi
fi

# 백업 완료 후 처리
echo ""
echo "======================================================"
info "백업 완료 처리 중..."
echo "======================================================"

# 기존 백업 대체 여부 확인
echo ""
read -p "기존 백업을 이 백업으로 대체하시겠습니까? (y/n) [기본값: y]: " REPLACE
REPLACE=${REPLACE:-y}

if [ "$REPLACE" = "y" ]; then
    # enterprise 디렉토리 업데이트 (copy-then-swap: 복사 실패 시 기존 백업 보존)
    if [ -d "$TEMP_BACKUP/enterprise" ] && [ -n "$(ls -A "$TEMP_BACKUP/enterprise" 2>/dev/null)" ]; then
        ENT_STAGING="$BACKUP_DIR/enterprise.new.$$"
        safe_rm_rf "$ENT_STAGING"
        mkdir -p "$ENT_STAGING/rules"
        if ! cp -r "$TEMP_BACKUP/enterprise"/* "$ENT_STAGING/"; then
            safe_rm_rf "$ENT_STAGING"
            error "Enterprise 백업 업데이트 실패"
        fi
        safe_rm_rf "$BACKUP_DIR/enterprise"
        mv "$ENT_STAGING" "$BACKUP_DIR/enterprise"
        success "Enterprise 백업 업데이트됨"
    fi

    # global 디렉토리 업데이트 (copy-then-swap: 복사 실패 시 기존 백업 보존)
    if [ -d "$TEMP_BACKUP/global" ] && [ -n "$(ls -A "$TEMP_BACKUP/global" 2>/dev/null)" ]; then
        GLOBAL_STAGING="$BACKUP_DIR/global.new.$$"
        safe_rm_rf "$GLOBAL_STAGING"
        mkdir -p "$GLOBAL_STAGING"
        if ! cp -r "$TEMP_BACKUP/global"/* "$GLOBAL_STAGING/"; then
            safe_rm_rf "$GLOBAL_STAGING"
            error "글로벌 백업 업데이트 실패"
        fi
        safe_rm_rf "$BACKUP_DIR/global"
        mv "$GLOBAL_STAGING" "$BACKUP_DIR/global"
        success "글로벌 백업 업데이트됨"
    fi

    # project 디렉토리 업데이트 (copy-then-swap: 복사 실패 시 기존 백업 보존)
    if [ -d "$TEMP_BACKUP/project" ] && [ -n "$(ls -A "$TEMP_BACKUP/project" 2>/dev/null)" ]; then
        PROJ_STAGING="$BACKUP_DIR/project.new.$$"
        safe_rm_rf "$PROJ_STAGING"
        mkdir -p "$PROJ_STAGING"
        if ! cp -r "$TEMP_BACKUP/project"/* "$PROJ_STAGING/"; then
            safe_rm_rf "$PROJ_STAGING"
            error "프로젝트 백업 업데이트 실패"
        fi
        safe_rm_rf "$BACKUP_DIR/project"
        mv "$PROJ_STAGING" "$BACKUP_DIR/project"
        success "프로젝트 백업 업데이트됨"
    fi

    # 임시 백업 제거
    safe_rm_rf "$TEMP_BACKUP"
    info "임시 백업 제거됨"
else
    success "타임스탬프 백업 유지: $TEMP_BACKUP"
fi

# 백업 요약
echo ""
echo "======================================================"
success "백업 완료!"
echo "======================================================"
echo ""

info "백업된 파일 위치: $BACKUP_DIR"
echo ""

if [ -d "$BACKUP_DIR/enterprise" ] && [ "$(ls -A "$BACKUP_DIR/enterprise" 2>/dev/null)" ]; then
    echo "  📂 Enterprise 설정:"
    if [ -f "$BACKUP_DIR/enterprise/CLAUDE.md" ]; then
        echo "    - CLAUDE.md"
    fi
    if [ -d "$BACKUP_DIR/enterprise/rules" ] && [ "$(ls -A "$BACKUP_DIR/enterprise/rules" 2>/dev/null)" ]; then
        echo "    - rules/"
    fi
    echo ""
fi

echo "  📂 글로벌 설정:"
ls -1 "$BACKUP_DIR/global/" 2>/dev/null | sed 's/^/    - /' || echo "    (없음)"

echo ""
echo "  📂 프로젝트 설정:"
if [ -f "$BACKUP_DIR/project/CLAUDE.md" ]; then
    echo "    - CLAUDE.md"
fi
if [ -d "$BACKUP_DIR/project/.claude/rules" ] && [ "$(ls -A "$BACKUP_DIR/project/.claude/rules" 2>/dev/null)" ]; then
    echo "    - .claude/rules/"
fi
if [ -d "$BACKUP_DIR/project/.claude/reference" ] && [ "$(ls -A "$BACKUP_DIR/project/.claude/reference" 2>/dev/null)" ]; then
    echo "    - .claude/reference/"
fi
if [ -d "$BACKUP_DIR/project/.claude/skills" ] && [ "$(ls -A "$BACKUP_DIR/project/.claude/skills" 2>/dev/null)" ]; then
    echo "    - .claude/skills/"
fi
if [ -d "$BACKUP_DIR/project/.claude/commands" ] && [ "$(ls -A "$BACKUP_DIR/project/.claude/commands" 2>/dev/null)" ]; then
    echo "    - .claude/commands/"
fi
if [ -d "$BACKUP_DIR/project/.claude/agents" ] && [ "$(ls -A "$BACKUP_DIR/project/.claude/agents" 2>/dev/null)" ]; then
    echo "    - .claude/agents/"
fi

echo ""
info "다음 단계:"
echo "  1. 백업 내용 확인: ls -la $BACKUP_DIR"
echo "  2. 다른 시스템에 복사"
echo "  3. 새 시스템에서 ./scripts/install.sh 실행"
echo ""

success "백업이 완료되었습니다! 🎉"
