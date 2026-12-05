# 설치 안내

첫 화면을 짧게 두려고 [README](../../README.ko.md)에서 옮겼습니다. English: [INSTALLATION.md](INSTALLATION.md).

## 원라인 설치

### Public Repository

```bash
curl -sSL https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.sh | bash
```

```powershell
irm https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.ps1 | iex
```

> **bootstrap이 자동으로 처리하는 것.** Claude Code CLI 미설치 시 사용자 동의 후 Anthropic 공식 native installer(`https://claude.ai/install.sh`)를 실행해 `claude` 바이너리를 `~/.local/bin/`에 배치하고 백그라운드 자동 업데이트를 활성화합니다. npm 패키지 `@anthropic-ai/claude-code`는 더 이상 사용되지 않습니다. PowerShell은 `claude.ai/install.ps1`로 동일하게 동작합니다. 자세한 내용은 [PREREQUISITES.md → Auto-installed by bootstrap](../../PREREQUISITES.md#auto-installed-by-bootstrap).

### 비대화형 설치

CI·무인 설치 환경에서는 `scripts/install.sh`와 동일한 환경 변수로 응답을 미리
지정하거나(프롬프트 없음), `--yes`로 모든 기본값을 강제할 수 있습니다:

```bash
# 무인 설치: 설치 타입만 env로 지정하고 나머지는 기본값 사용
curl -sSL https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.sh | INSTALL_TYPE=3 bash

# 모든 프롬프트를 기본값으로 강제
curl -sSL https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.sh | bash -s -- --yes
```

```powershell
# 무인 설치: 설치 타입만 env로 지정하고 나머지는 기본값 사용
$env:INSTALL_TYPE = '3'; irm https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.ps1 | iex

# 모든 프롬프트를 기본값으로 강제
$env:FORCE_MODE = '1'; irm https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.ps1 | iex
```

인식되는 오버라이드: `INSTALL_TOOLS`, `INSTALL_TYPE`, `PROJECT_DIR`, `INSTALL_NPM`, `OVERWRITE`,
`AGENT_LANGUAGE`, `CONTENT_LANGUAGE`, `INSTALL_GUARD_ASK_MODE`(`ask`, `resolve`, `auto`;
[HOOKS.md](../../HOOKS.md#guard-ask-mode) 참고). PowerShell은 Bash의 `--yes`와 같은
기본값 강제 무인 경로로 `FORCE_MODE=1`도 인식합니다. `curl | bash`로
대화형 실행 시, bootstrap은 스크립트 본문 대신 `/dev/tty`에서 응답을 읽습니다.

### 도구 선택

설치기는 공유 트리 하나를 `~/.agents/`(지침, 필요할 때 읽는 규칙, 스킬)에 두고, 고른
도구마다 그 위에 어댑터를 설치합니다: Claude Code는 `~/.claude/`, Codex CLI는
`~/.codex/`(#1083).

```bash
./scripts/install.sh --tools claude          # Claude Code만
./scripts/install.sh --tools claude,codex    # 둘 다
./scripts/install.sh --tools codex           # Codex CLI만; ~/.claude는 건드리지 않음
./scripts/verify.sh --tools claude,codex     # 도구마다 결과 한 줄
./scripts/install.sh --uninstall codex       # 도구 하나 제거; ~/.agents와 다른 도구는 그대로
./scripts/clean-install.sh --tools claude,codex --type 1   # 백업 후 제거하고 깨끗한 상태에서 다시 설치
curl -sSL https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.sh | INSTALL_TOOLS=claude,codex bash
```

```powershell
.\scripts\install.ps1 -Tools claude,codex
.\scripts\verify.ps1 -Tools claude,codex
.\scripts\install.ps1 -Uninstall codex
.\scripts\clean-install.ps1 -Tools claude,codex
$env:INSTALL_TOOLS = 'claude,codex'; irm https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.ps1 | iex
```

선택하지 않으면 머신에서 발견된 도구(`PATH`의 `claude`·`codex` 명령, 또는 이 저장소가 전에
설치한 도구)를 설치하고, 아무것도 없으면 Claude Code를 설치합니다. **따라서 `PATH`에 Codex
CLI가 있는 머신에서는, 전에는 묻지 않았던 Codex 어댑터가 무인 설치에도 들어갑니다**. 예전
결과를 원하면 `--tools claude`를 주세요. #1078의 이름도 그대로 동작합니다: `--codex`는
`--tools claude,codex`, `--codex-only`는 `--tools codex`이고, `INSTALL_CODEX=y`·`only`도
같습니다. 제거할 때 무엇이 남는지 등 자세한 내용은 [docs/install.md](../install.md#tool-selection)에 있습니다.

### Private Repository

```bash
# GitHub Personal Access Token 사용
curl -sSL -H "Authorization: token YOUR_GITHUB_TOKEN" \
  https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.sh | bash
```

### Git Clone 방식

```bash
# 1. 저장소 클론
git clone https://github.com/kcenon/common_harness.git ~/claude_config_backup

# 2. 설치 스크립트 실행
cd ~/claude_config_backup
./scripts/install.sh

# 3. Git identity 확인 (누락되었거나 틀린 경우에만 수정)
grep -E "^(name|email):" ~/.claude/git-identity.md
```

### Plugin 설치 (Beta)

Claude Code Plugin으로 설치하여 쉽게 배포하고 업데이트할 수 있습니다:

```bash
# 마켓플레이스 추가
/plugin marketplace add kcenon/common_harness

# 플러그인 설치 (마켓플레이스: kcenon-plugins)
/plugin install common-harness@kcenon-plugins
```

또는 로컬에서 테스트:

```bash
# 플러그인 직접 로드 (개발/테스트용)
claude --plugin-dir ./plugin
```

자세한 내용은 [plugin/README.md](../../plugin/README.md)를 참조하세요.

플러그인 이름은 #1085 전에는 `claude-config`, `claude-config-lite`였습니다.
예전 이름으로 설치한 플러그인은 제거한 뒤 새 이름으로 다시 설치합니다.
절차는 [docs/install.md](../install.md#plugin)에 있으며, 이름이 바뀐 마켓플레이스에서 실행해 보지 않았습니다.

### Windows (PowerShell)

```powershell
# 1. 저장소 클론
git clone https://github.com/kcenon/common_harness.git ~\claude_config_backup

# 2. 설치 스크립트 실행 (PowerShell 7+ 필요)
cd ~\claude_config_backup
.\scripts\install.ps1
```

> **참고**: PowerShell 7+ (`pwsh`)가 필요합니다. `winget install Microsoft.PowerShell`로 설치하세요.
> 실행 정책 오류 시: `Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser`

#### Docker 호환 dual-variant 설치

`install.ps1`은 모든 hook 및 유틸리티 스크립트의 PowerShell(`.ps1`)·bash(`.sh`) 변종을 **둘 다** `~/.claude/hooks/`와 `~/.claude/scripts/`에 배포합니다. `.sh` 파일은 LF 줄바꿈(UTF-8, BOM 없음)으로 작성됩니다.

이는 Windows 호스트의 `~/.claude/`가 Linux Claude Code 컨테이너에 bind-mount될 때(예: 동반 [claude-docker](https://github.com/kcenon/claude-docker) 프로젝트) 중요합니다: 컨테이너 entrypoint가 `pwsh ... -File foo.ps1` hook 명령을 `foo.sh`로 재작성하는데, 마운트에 대응 `.sh` 파일이 있어야만 동작합니다. 설치 스크립트는 페어링 감사를 실행해 `.sh` 짝이 없는 `.ps1`(또는 그 반대)을 경고하여 Docker 측 재작성이 누락 파일로 조용히 해석되지 않게 합니다.

### 경량 Plugin (Behavioral Guardrails Only)

전체 구성 없이 핵심 동작 교정만 원하시나요?

```bash
# lite plugin 설치 (마켓플레이스: kcenon-plugins)
claude plugin marketplace add kcenon/common_harness
claude plugin install common-harness-lite@kcenon-plugins

# 또는 로컬 테스트
claude --plugin-dir ./plugin-lite
```

| 방식 | 포함 내용 |
|------|----------|
| Full plugin | 모든 스킬, 에이전트, 훅을 포함한 전체 설정 |
| **Lite plugin** | LLM 코딩 실수를 위한 핵심 동작 가드레일 |
| Bootstrap 스크립트 | ~/.claude/에 배포되는 전체 시스템 설정 |

자세한 내용은 [plugin-lite/README.md](../../plugin-lite/README.md)를 참조하세요.

## 프로젝트가 받는 파일

`scripts/install.sh`(설치 타입 2 또는 3), `bootstrap.sh`, `scripts/init-project.sh`와 각각의 PowerShell 판은 프로젝트에 다음 파일을 둡니다.

| 파일 | 읽는 도구 | 내용 |
|---|---|---|
| `AGENTS.md` | Codex CLI는 바로, Claude Code는 `CLAUDE.md`의 import로 | 모든 코딩 에이전트가 따르는 프로젝트 규칙: 원칙, 작업 환경, 코드·문서 언어, 커밋 형식, 브랜치 전략, 필요할 때 읽는 규칙의 표 |
| `.agents/rules/` | `AGENTS.md`의 표가 파일을 가리킬 때 모든 코딩 에이전트 (#1082) | 필요할 때 읽는 규칙과, `reference/` 아래의 참고 문서 |
| `CLAUDE.md` | Claude Code | `@AGENTS.md`와 Claude Code만 읽는 내용 |
| `.claude/rules/`, `.claude/reference/`, `.claude/settings.json` | Claude Code | 경로별 규칙, 나머지 Claude 상시 규칙, 참고 문서, 권한 |

`AGENTS.md`는 `core/instructions/project.md.tmpl`을 설치 시 고른 산출물 언어 정책에 맞춰 렌더링한 것입니다. 글로벌 설치는 짝이 되는 `~/.agents/instructions.md`를 쓰고 `~/.claude/CLAUDE.md`가 이를 import 하며, Codex 어댑터를 고르면(`--tools`에 `codex`) 같은 글이 `~/.codex/AGENTS.md`에도 들어갑니다.

이미 자기 `CLAUDE.md`나 `AGENTS.md`가 있는 프로젝트는 그 파일을 그대로 둡니다. 설치기는 다른 파일과 마찬가지로, 자신이 썼고 그 뒤 아무도 고치지 않은 파일만 바꿉니다. Claude Code는 프로젝트에 `CLAUDE.md`가 없을 때만 `AGENTS.md`를 스스로 읽으므로, 남겨 둔 `CLAUDE.md`에 `@AGENTS.md` 줄이 없으면 설치기가 이를 알리고 추가할 줄을 출력합니다.

## Enterprise 설정

Enterprise 설정은 조직의 모든 개발자에게 적용되는 조직 전체 정책을 제공합니다. Claude Code의 메모리 계층에서 **가장 높은 우선순위**를 가집니다.

### 메모리 계층

| 레벨 | 위치 | 범위 | 우선순위 |
|------|------|------|----------|
| **Enterprise Policy** | 시스템 전체 | 조직 | **최고** |
| Project Memory | `./CLAUDE.md` | 팀 | 높음 |
| Project Rules | `./.claude/rules/*.md` | 팀 | 높음 |
| User Memory | `~/.claude/CLAUDE.md` | 개인 | 중간 |
| Project Local | `./CLAUDE.local.md` | 개인 | 낮음 |

### OS별 Enterprise 경로

| OS | 경로 |
|----|------|
| **macOS** | `/Library/Application Support/ClaudeCode/CLAUDE.md` |
| **Linux** | `/etc/claude-code/CLAUDE.md` |
| **Windows** | `C:\Program Files\ClaudeCode\CLAUDE.md` |

### Enterprise 설정 설치

```bash
./scripts/install.sh

# 옵션 선택:
#   4) Enterprise 설정만 설치 (관리자 권한 필요)
#   5) 전체 설치 (Enterprise + Global + Project)
```

**참고**: Enterprise 설치는 관리자 권한이 필요합니다 (macOS/Linux에서 `sudo`).

### Enterprise 템플릿 내용

기본 enterprise 템플릿에는 다음이 포함됩니다:
- **보안 요구사항**: 커밋 서명, 비밀 정보 보호, 접근 제어
- **컴플라이언스**: 데이터 처리, 감사 요구사항, 규정 준수
- **승인된 도구**: 패키지 레지스트리, 컨테이너 이미지, 의존성
- **코드 표준**: 품질 게이트, 리뷰 요구사항, 브랜치 보호

배포 전에 조직의 정책에 맞게 `enterprise/CLAUDE.md`를 커스터마이즈하세요.

두 설치기 모두 이 트리의 SHA-256 매니페스트를 `<enterprise-dir>/.install-manifest.json`에 기록합니다. 따라서 재설치가 로컬에서 편집한 정책 파일을 덮어쓰지 않고 보존하며, 드리프트 점검이 낡은 배포와 편집된 파일을 구분할 수 있습니다. 프롬프트 없이 덮어쓰려면 `BOOTSTRAP_FORCE=1`을 설정하세요. POSIX에서는 enterprise 루트에 쓰기 권한이 없을 때 복사와 매니페스트 배치가 `sudo`를 거치며, 매니페스트 자체는 읽기 가능하게 남겨 두어 감사에 권한이 필요 없습니다. 퇴역한 규칙은 삭제되지 않습니다. [docs/install.md](../../docs/install.md)를 참고하세요.

## 개인 설정 (CLAUDE.local.md)

버전 관리에 포함되지 않아야 하는 머신별 설정은 프로젝트 루트에 `CLAUDE.local.md`를 생성하세요.

```bash
# 템플릿 복사
cp project/CLAUDE.local.md.template CLAUDE.local.md
```

로컬 서버 URL, 머신별 경로, 개인 워크플로우 선호도에 사용하세요. 자격 증명이나 API 키는 여기에 넣지 **마세요** — 환경 변수를 사용하세요.

이 파일은 gitignore되며 Claude Code의 메모리 계층에서 가장 낮은 우선순위를 가집니다.

## 고급 사용법

### GitHub Actions 자동 동기화

`.github/workflows/sync.yml` 파일 생성:

```yaml
name: Sync Common Harness

on:
  push:
    branches: [main]
  schedule:
    - cron: '0 0 * * 0'  # 매주 일요일

jobs:
  verify:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - name: Verify backup integrity
        run: ./scripts/verify.sh
```

### 특정 파일만 백업

```bash
# 글로벌 CLAUDE.md만 백업
cp ~/.claude/CLAUDE.md ~/claude_config_backup/global/

# 프로젝트 설정만 백업
cp -r ~/project/.claude ~/claude_config_backup/project/
```

### 환경 변수로 커스터마이즈

```bash
# bootstrap.sh 사용 시
GITHUB_USER=your-username \
GITHUB_REPO=your-repo \
GITHUB_REF=v1.18.0 \
INSTALL_DIR=~/my-common_harness \
bash -c "$(curl -sSL https://raw.githubusercontent.com/kcenon/common_harness/main/bootstrap.sh)"
```

| 변수 | 기본값 | 목적 |
|------|--------|------|
| `GITHUB_USER` | `kcenon` | 저장소를 소유한 GitHub user/org |
| `GITHUB_REPO` | `common_harness` | 저장소 이름 |
| `GITHUB_REF` | 최신 release tag (예: `v1.18.0`) | clone할 tag, branch, commit. tag pinning은 SLSA-aligned supply-chain hardening으로 설치를 재현 가능하게 하고 `main`의 일시적 손상에 덜 취약하게 만듭니다. 개발 테스트에만 `develop`으로 override하세요. |
| `INSTALL_DIR` | `~/claude_config_backup` | 저장소를 clone할 위치 |

> **Deprecated**: `GITHUB_BRANCH`는 `GITHUB_REF`의 한 release alias로 보존되며, 설정 시 stderr deprecation warning을 출력합니다. 다음 major release 전 `GITHUB_REF`로 이전하세요.
