#!/bin/bash

# Claude Configuration Skills Validation Tool
# ===========================================
# SKILL.md 파일의 형식과 무결성을 검증하는 스크립트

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

echo -e "${BLUE}"
cat << 'EOF'
╔═══════════════════════════════════════════════════════════════╗
║                                                               ║
║        Claude Configuration Skills Validation Tool            ║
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
WARNING_CHECKS=0

# 검증 결과 기록
record_pass() {
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
    PASSED_CHECKS=$((PASSED_CHECKS + 1))
}

record_fail() {
    TOTAL_CHECKS=$((TOTAL_CHECKS + 1))
    FAILED_CHECKS=$((FAILED_CHECKS + 1))
}

record_warning() {
    WARNING_CHECKS=$((WARNING_CHECKS + 1))
}

# YAML frontmatter 추출
extract_frontmatter() {
    local file="$1"
    # 첫 번째 --- 와 두 번째 --- 사이의 내용 추출
    sed -n '/^---$/,/^---$/p' "$file" | sed '1d;$d'
}

# 필드 값 추출
get_field() {
    local content="$1"
    local field="$2"
    echo "$content" | grep "^${field}:" | sed "s/^${field}:[[:space:]]*//"
}

# SKILL.md 파일 검증
validate_skill() {
    local skill_file="$1"
    local relative_path="${skill_file#$BACKUP_DIR/}"
    local skill_errors=0

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    info "검증 중: $relative_path"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    # 1. YAML frontmatter 존재 확인
    if ! head -1 "$skill_file" | grep -q "^---$"; then
        error "YAML frontmatter 없음 (첫 줄이 '---'가 아님)"
        record_fail
        skill_errors=$((skill_errors + 1))
    else
        success "YAML frontmatter 시작 확인"
        record_pass
    fi

    # frontmatter 종료 확인
    local frontmatter_end
    frontmatter_end=$(awk 'NR>1 && /^---$/ {print NR; exit}' "$skill_file")
    if [ -z "$frontmatter_end" ]; then
        error "YAML frontmatter 종료 마커 없음"
        record_fail
        skill_errors=$((skill_errors + 1))
    else
        success "YAML frontmatter 종료 확인 (${frontmatter_end}번째 줄)"
        record_pass
    fi

    # frontmatter 추출
    local frontmatter
    frontmatter=$(extract_frontmatter "$skill_file")

    # 2. name 필드 검증
    local name
    name=$(get_field "$frontmatter" "name")

    if [ -z "$name" ]; then
        error "name 필드 없음"
        record_fail
        skill_errors=$((skill_errors + 1))
    else
        # name 형식 검증: 소문자, 숫자, 하이픈만 허용
        if ! echo "$name" | grep -qE "^[a-z0-9-]+$"; then
            error "name 형식 오류: '$name' (소문자, 숫자, 하이픈만 허용)"
            record_fail
            skill_errors=$((skill_errors + 1))
        else
            success "name 형식 유효: '$name'"
            record_pass
        fi

        # name 길이 검증 (최대 64자)
        local name_length=${#name}
        if [ $name_length -gt 64 ]; then
            error "name 길이 초과: ${name_length}자 (최대 64자)"
            record_fail
            skill_errors=$((skill_errors + 1))
        else
            success "name 길이 유효: ${name_length}자"
            record_pass
        fi
    fi

    # 3. description 필드 검증
    local description
    description=$(get_field "$frontmatter" "description")

    if [ -z "$description" ]; then
        error "description 필드 없음"
        record_fail
        skill_errors=$((skill_errors + 1))
    else
        # description 길이 검증 (최대 1024자)
        local desc_length=${#description}
        if [ $desc_length -gt 1024 ]; then
            error "description 길이 초과: ${desc_length}자 (최대 1024자)"
            record_fail
            skill_errors=$((skill_errors + 1))
        else
            success "description 유효: ${desc_length}자"
            record_pass
        fi

        # Description minimum length check (trigger quality)
        if [ $desc_length -lt 100 ]; then
            warning "description이 스킬 트리거에 불충분할 수 있음 (${desc_length}자 < 100)"
            record_warning
        fi
    fi

    # 4. iso_class 필드 검증 (issue #597)
    # P1 grace period: 누락 시 WARNING. 다음 릴리즈에서 hard FAIL로 전환 예정 (TODO)
    local iso_class
    iso_class=$(get_field "$frontmatter" "iso_class")
    if [ -z "$iso_class" ]; then
        warning "iso_class 필드 없음 (P1 grace period: 다음 릴리즈에서 hard FAIL로 전환 예정)"
        record_warning
    else
        # iso_class 값 검증: A | B | C | none
        if ! echo "$iso_class" | grep -qE "^(A|B|C|none)$"; then
            warning "iso_class 값 형식 오류: '$iso_class' (허용: A | B | C | none) (P1 grace period)"
            record_warning
        else
            success "iso_class 유효: '$iso_class'"
            record_pass
        fi
    fi

    # 5. 파일 라인 수 검증 (권장: 500줄 이하)
    local line_count
    line_count=$(wc -l < "$skill_file" | tr -d ' ')
    if [ "$line_count" -gt 500 ]; then
        warning "파일 길이 경고: ${line_count}줄 (권장: 500줄 이하)"
        record_warning
    else
        success "파일 길이 적정: ${line_count}줄"
        record_pass
    fi

    # 6. reference 디렉토리 확인
    local skill_dir
    skill_dir=$(dirname "$skill_file")
    if [ -d "${skill_dir}/reference" ]; then
        local ref_count
        ref_count=$(find "${skill_dir}/reference" -name "*.md" | wc -l | tr -d ' ')
        success "reference 디렉토리 존재: ${ref_count}개 문서"
        record_pass

        # Reference directory orphan check
        if [ "$(ls -A "${skill_dir}/reference" 2>/dev/null)" ]; then
            if ! grep -q "reference/" "$skill_file"; then
                warning "reference/ 디렉토리가 존재하지만 SKILL.md에서 참조하지 않음 (고아 가능성)"
                record_warning
            fi
        fi
    else
        # Only warn about missing reference/ for skills approaching the 500-line limit.
        # Skills under 250 lines don't benefit from progressive disclosure splitting.
        if [ "$line_count" -ge 250 ]; then
            warning "reference 디렉토리 없음 (${line_count}줄 — reference/ 분할 검토 권장)"
            record_warning
        fi
    fi

    # 7. 프론트매터 대 본문 일관성 (drift)
    if echo "$frontmatter" | grep -qE "^(max_iterations|halt_condition|halt_conditions):"; then
        if ! grep -qiE "(loop|retry|iteration|poll)" "$skill_file"; then
            warning "max_iterations/halt_condition(s) 선언되었으나 본문에 loop/retry/iteration/poll 참조 없음"
            record_warning
        else
            success "loop 메타데이터 본문 일관성 확인"
            record_pass
        fi
    fi

    # 7a. P1-c (issue #458): legacy halt_condition 단일 키 deprecation
    if echo "$frontmatter" | grep -qE "^halt_condition:[[:space:]]"; then
        warning "halt_condition (legacy) 키가 사용됨 — halt_conditions array form으로 마이그레이션 필요 (P1 grace period; 다음 릴리즈에서 제거 예정)"
        record_warning
    fi

    if echo "$frontmatter" | grep -qE "^loop_safe:[[:space:]]*false"; then
        if ! grep -qiE "^#+[[:space:]]+.*([Ss]ide.[Ee]ffect|[Ii]dempoten|[Ll]oop.?[Ss]afety|[Nn]on-idempoten)" "$skill_file"; then
            warning "loop_safe: false 선언되었으나 side-effect/idempoten 섹션 없음"
            record_warning
        else
            success "loop_safe: false 본문 일관성 확인"
            record_pass
        fi
    fi

    return $skill_errors
}

# CLAUDE.md 라우팅 원칙 검증
# 비헤딩, 비블랭크 라인을 routing 또는 prose로 분류하고
# prose/(routing+prose) 비율이 임계값(AUDIT_PROSE_RATIO, 기본 0.30)을 초과하면 실패
validate_claude_md() {
    local file="$1"
    local relative_path="${file#$BACKUP_DIR/}"

    echo ""
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    info "라우팅 감사: $relative_path"
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

    if [ ! -f "$file" ]; then
        warning "파일 없음 — 건너뜀: $relative_path"
        record_warning
        return 0
    fi

    local routing=0 prose=0 in_invariants=0

    while IFS= read -r line || [ -n "$line" ]; do
        # CRLF 정리
        line="${line%$'\r'}"

        # 첫 --- 를 푸터 구분자로 간주하고 이후 라인은 무시
        # (harness CLAUDE.md 파일은 YAML frontmatter를 사용하지 않는다는 전제)
        if [[ "$line" == "---" ]]; then
            break
        fi

        # 공백 전용 라인 스킵
        [ -z "${line//[[:space:]]/}" ] && continue

        # 헤딩 처리 + invariants zone 플래그 토글
        if [[ "$line" =~ ^#+[[:space:]] ]]; then
            if [[ "$line" =~ [Ii]nvariant ]]; then
                in_invariants=1
            elif [[ "$line" =~ ^##[[:space:]] ]]; then
                in_invariants=0
            fi
            continue
        fi

        # invariants 블록 내부: 모든 라인은 routing-equivalent로 간주
        if [ $in_invariants -eq 1 ]; then
            routing=$((routing + 1))
            continue
        fi

        # 본문 라인 분류
        if [[ "$line" =~ ^[[:space:]]*[-*+][[:space:]] ]] || \
           [[ "$line" =~ ^\| ]] || \
           [[ "$line" =~ ^[[:space:]]*@\./ ]] || \
           [[ "$line" =~ ^@AGENTS\.md$ ]] || \
           [[ "$line" =~ ^\> ]]; then
            routing=$((routing + 1))
        else
            prose=$((prose + 1))
        fi
    done < "$file"

    local total=$((routing + prose))
    if [ $total -eq 0 ]; then
        warning "검사 가능한 콘텐츠 없음: $relative_path"
        record_warning
        return 0
    fi

    local threshold="${AUDIT_PROSE_RATIO:-0.30}"
    local ratio
    ratio=$(awk -v p="$prose" -v t="$total" 'BEGIN { printf "%.3f", p/t }')
    local ratio_pct
    ratio_pct=$(awk -v r="$ratio" 'BEGIN { printf "%.1f", r*100 }')
    local threshold_pct
    threshold_pct=$(awk -v t="$threshold" 'BEGIN { printf "%.0f", t*100 }')

    if awk -v r="$ratio" -v t="$threshold" 'BEGIN { exit !(r > t) }'; then
        error "산문 비율 초과: ${ratio_pct}% > ${threshold_pct}% (prose=${prose}, routing/invariant=${routing})"
        info "힌트: 절차 규칙은 docs/, global/skills/, 또는 프로젝트 rule 파일로 이동"
        record_fail
        return 1
    else
        success "라우팅 규율 유효: prose=${prose}, routing/invariant=${routing}, ratio=${ratio_pct}% (임계 ${threshold_pct}%)"
        record_pass
        return 0
    fi
}

# 메인 로직
echo ""
echo "======================================================"
info "Skills 디렉토리 검색"
echo "======================================================"
echo ""

# Skills 디렉토리 위치
SKILL_DIRS=(
    "$BACKUP_DIR/project/.claude/skills"
    "$BACKUP_DIR/plugin/skills"
    "$BACKUP_DIR/plugin-lite/skills"
    "$BACKUP_DIR/global/skills"
)

SKILL_FILES=()
for dir in "${SKILL_DIRS[@]}"; do
    if [ -d "$dir" ]; then
        info "디렉토리 발견: ${dir#$BACKUP_DIR/}"
        while IFS= read -r -d '' file; do
            SKILL_FILES+=("$file")
        done < <(find "$dir" -name "SKILL.md" -print0)
    fi
done

if [ ${#SKILL_FILES[@]} -eq 0 ]; then
    error "SKILL.md 파일을 찾을 수 없습니다"
    exit 1
fi

info "총 ${#SKILL_FILES[@]}개의 SKILL.md 파일 발견"

# 각 SKILL.md 파일 검증
TOTAL_SKILL_ERRORS=0
for skill_file in "${SKILL_FILES[@]}"; do
    validate_skill "$skill_file"
    TOTAL_SKILL_ERRORS=$((TOTAL_SKILL_ERRORS + $?))
done

# Shared skill tree (#1080): every skill is core/skills/<name>/SKILL.md, one
# level deep. Gemini CLI looks for SKILL.md and */SKILL.md only, so a skill in
# a group directory (the old _internal/<name>/ form) or inside another skill
# is never found there.
echo ""
echo "======================================================"
info "공유 스킬 트리 깊이 검증 (core/skills/<name>/SKILL.md)"
echo "======================================================"

SHARED_SKILL_DIR="$BACKUP_DIR/core/skills"
if [ -d "$SHARED_SKILL_DIR" ]; then
    while IFS= read -r -d '' skill_file; do
        rel="${skill_file#$SHARED_SKILL_DIR/}"
        case "$rel" in
            */*/*|SKILL.md)
                error "core/skills/$rel: 공유 스킬은 core/skills/<name>/SKILL.md 한 단계 깊이여야 함"
                record_fail
                ;;
            *)
                record_pass
                ;;
        esac
    done < <(find "$SHARED_SKILL_DIR" -name "SKILL.md" -print0)
    for entry in "$SHARED_SKILL_DIR"/*; do
        [ -e "$entry" ] || continue
        if [ ! -f "$entry/SKILL.md" ]; then
            error "core/skills/$(basename "$entry"): SKILL.md 없음 (core/skills/에는 스킬 디렉토리만 둠)"
            record_fail
        fi
    done
    success "core/skills 깊이 검증 완료"
fi

# CLAUDE.md 라우팅 감사
echo ""
echo "======================================================"
info "CLAUDE.md 라우팅 감사"
echo "======================================================"

CLAUDE_MD_FILES=(
    "$BACKUP_DIR/global/CLAUDE.md"
    "$BACKUP_DIR/project/CLAUDE.md"
    "$BACKUP_DIR/enterprise/CLAUDE.md"
)

for claude_md in "${CLAUDE_MD_FILES[@]}"; do
    validate_claude_md "$claude_md" || TOTAL_SKILL_ERRORS=$((TOTAL_SKILL_ERRORS + 1))
done

# YAML 구문 검증 (Python + PyYAML 사용 가능한 경우)
echo ""
echo "======================================================"
info "YAML 구문 검증"
echo "======================================================"
echo ""

# PyYAML 사용 가능 여부 확인
if python3 -c "import yaml" 2>/dev/null; then
    for skill_file in "${SKILL_FILES[@]}"; do
        relative_path="${skill_file#$BACKUP_DIR/}"

        # A native (non-cygwin) python3 — common on Windows Git Bash / Cygwin —
        # cannot open a /x/... POSIX-style absolute path. Convert to a mixed
        # Windows path (D:/...) via cygpath when available; on Linux/macOS
        # cygpath is absent and the path is used as-is.
        py_skill_file="$skill_file"
        if command -v cygpath >/dev/null 2>&1; then
            py_skill_file="$(cygpath -m "$skill_file")"
        fi

        # 파일에서 직접 frontmatter 추출 및 YAML 검증
        if python3 -c "
import yaml
import sys

with open('$py_skill_file', 'r', encoding='utf-8') as f:
    content = f.read()

# frontmatter 추출
lines = content.split('\n')
if lines[0] != '---':
    sys.exit(1)

end_idx = -1
for i, line in enumerate(lines[1:], 1):
    if line == '---':
        end_idx = i
        break

if end_idx == -1:
    sys.exit(1)

frontmatter = '\n'.join(lines[1:end_idx])
yaml.safe_load(frontmatter)
" 2>/dev/null; then
            success "$relative_path: YAML 구문 유효"
            record_pass
        else
            error "$relative_path: YAML 구문 오류"
            record_fail
        fi
    done
else
    warning "PyYAML 모듈을 찾을 수 없어 YAML 구문 검증을 건너뜁니다"
    info "설치: pip3 install pyyaml"
fi

# Schema-based validation against canonical Claude Code 2026 spec.
# Soft-fail (warn-only) so this incremental check can land without breaking
# downstream consumers. Tighten by removing --warn-only after a grace period.
echo ""
echo "======================================================"
info "공식 스펙 검증 (spec_lint)"
echo "======================================================"
echo ""

if [ -x "$SCRIPT_DIR/spec_lint.sh" ]; then
    if "$SCRIPT_DIR/spec_lint.sh" --warn-only --quiet; then
        success "spec_lint: 위반 사항 없음"
        record_pass
    else
        warning "spec_lint: 위반 사항 발견 (warn-only)"
        record_warning
    fi
else
    warning "spec_lint.sh 누락 — 스키마 검증 건너뜀"
    record_warning
fi

# Workspace prefix convention (P3) — warn-only during rollout
echo ""
echo "======================================================"
info "Workspace 접두사 검증 (NN_<phase>.<ext>)"
echo "======================================================"
echo ""

if [ -x "$SCRIPT_DIR/check_workspace_prefix.sh" ]; then
    ws_out="$("$SCRIPT_DIR/check_workspace_prefix.sh" "$BACKUP_DIR" 2>&1)" || true
    ws_warn="$(echo "$ws_out" | sed -n 's/.*warnings=\([0-9]*\).*/\1/p' | tail -n1)"
    if [ "${ws_warn:-0}" = "0" ]; then
        success "check_workspace_prefix: 위반 사항 없음"
        record_pass
    else
        echo "$ws_out"
        warning "check_workspace_prefix: ${ws_warn}개 파일이 NN_<phase>.<ext> 컨벤션을 따르지 않음 (warn-only)"
        record_warning
    fi
else
    warning "check_workspace_prefix.sh 누락 — workspace 접두사 검증 건너뜀"
    record_warning
fi

# 검증 결과 요약
echo ""
echo "======================================================"
info "검증 결과 요약"
echo "======================================================"
echo ""

echo "  총 검사 항목:   $TOTAL_CHECKS"
echo "  통과:          $PASSED_CHECKS"
echo "  실패:          $FAILED_CHECKS"
echo "  경고:          $WARNING_CHECKS"

echo ""
if [ $FAILED_CHECKS -eq 0 ]; then
    success "모든 검증 통과!"
    if [ $WARNING_CHECKS -gt 0 ]; then
        warning "${WARNING_CHECKS}개의 경고가 있습니다. 권장사항을 확인하세요."
    fi
    exit 0
else
    error "${FAILED_CHECKS}개의 검증 실패"
    echo ""
    info "SKILL.md 형식 요구사항:"
    echo "  - YAML frontmatter: '---' 로 시작하고 끝나야 함"
    echo "  - name: 소문자, 숫자, 하이픈만 허용 (최대 64자)"
    echo "  - description: 비어있지 않아야 함 (최대 1024자)"
    exit 1
fi
