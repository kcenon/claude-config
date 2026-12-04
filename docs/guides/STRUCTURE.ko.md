# 저장소 구조

첫 화면을 짧게 두려고 [README](../../README.ko.md)에서 옮겼습니다. English: [STRUCTURE.md](STRUCTURE.md).

## 구조

<details>
<summary>디렉토리 구조 펼치기</summary>

```
claude_config_backup/
├── enterprise/                  # Enterprise 설정 (시스템 전체)
│   ├── CLAUDE.md               # 조직 전체 정책
│   └── rules/                  # Enterprise 규칙
│       ├── security.md         # 보안 규칙 템플릿
│       └── compliance.md       # 컴플라이언스 규칙 템플릿
│
├── core/                        # 도구 중립 원본 (에픽 #1074)
│   ├── instructions/           # 항상 적용되는 지침: global.md.tmpl, project.md.tmpl과 영어 렌더링 결과 (#1079)
│   ├── skills/                 # 공유 스킬, 스킬마다 디렉터리 하나 (#1080)
│   ├── agents/                 # 에이전트마다 역할 파일 하나: 이름, 설명, 쓰기 여부, 지침 (#1081)
│   ├── rules/                  # 필요할 때 읽는 규칙(paths: 포함)과 reference/ 문서 (#1082)
│   └── guards/                 # 명령 가드: 명령 문자열을 받아 allow/block/ask와 이유를 돌려줌 (#1077)
│       ├── dangerous-command-guard.sh/.ps1
│       ├── merge-gate-guard.sh/.ps1
│       ├── bash-sensitive-read-guard.ps1   # Windows 전용
│       ├── shell-env-secret-guard.ps1      # Windows 전용
│       └── lib/               # bash 가드가 source하는 라이브러리
│           ├── timeout-wrapper.sh
│           └── tokenize-shell.sh
│
├── adapters/                    # 도구별 어댑터 (에픽 #1074)
│   ├── claude/
│   │   ├── agents/             # 역할별 Claude Code 설정 (model, tools 등), tools/gen_agents.py가 읽음
│   │   ├── rules/              # Claude Code만 읽는 규칙 (communication, environment, session-resume)
│   │   ├── skills/             # Claude Code 전용 스킬과 나뉜 공유 스킬의 Claude Code 부분 (#1080)
│   │   └── hooks/              # Claude Code 훅, ~/.claude/hooks/로 설치 — 전체 정본 목록은 HOOKS.md 참조
│   │       ├── *.sh/.ps1      # 진입점: 페이로드를 읽고 core 가드를 실행해 Claude Code JSON으로 응답
│   │       └── lib/
│   │           └── CommonHelpers.psm1  # PowerShell 공유 모듈
│   └── codex/
│       ├── agents/             # 생성된 Codex 에이전트 파일 (<name>.toml), 직접 고치지 않음
│       ├── config/             # config.toml 템플릿 (POSIX, Windows), docs/guides/CODEX.md 참조
│       ├── rules/              # Codex 명령 규칙 (default.rules)
│       └── hooks/              # core 가드의 Codex 진입점 (#1078), docs/guides/CODEX.md 참조
│
├── tools/                       # 빌드 스크립트 (에픽 #1074)
│   ├── gen_agents.py           # core/agents/로 project/.claude/agents/와 adapters/codex/agents/를 생성
│   ├── gen_rules.py            # core/rules/로 project/.claude/rules/, project/.claude/reference/와 라우팅 표를 생성
│   ├── gen_skills.py           # core/skills/와 adapters/claude/skills/로 global/skills/_internal/과 project/.claude/skills/를 생성
│   └── compare-codex-port.sh   # 손으로 만든 Codex 포트의 가드를 core/guards/와 비교 (#1078)
│
├── global/                      # 글로벌 설정 백업 (~/.claude/)
│   ├── CLAUDE.md               # 메인 설정 파일
│   ├── settings.json           # Hook 설정 (macOS/Linux)
│   ├── settings.windows.json   # Hook 설정 (Windows PowerShell)
│   ├── commit-settings.md      # 커밋/PR 정책 (Claude 정보 비활성화)
│   ├── tmux.conf               # tmux 자동 로깅 설정
│   ├── ccstatusline/           # 상태줄 설정
│   ├── scripts/                # 유틸리티 스크립트
│   │   ├── statusline-command.sh/.ps1
│   │   └── weekly-usage.sh/.ps1
│   └── skills/                 # 글로벌 Skills (사용자 호출형)
│       └── _internal/          # Claude Code 사본, core/skills/와 adapters/claude/skills/에서 생성 (스킬 절 참고)
│           ├── _shared/        # 스킬 공통 헬퍼 (invariants.md)
│           ├── branch-cleanup/ # 병합/오래된 브랜치 정리
│           ├── ci-fix/         # CI 실패 수정 워크플로우
│           ├── doc-index/      # 문서 인덱스 파일 생성
│           ├── doc-review/     # 마크다운 문서 리뷰
│           ├── evidence-pack/  # 릴리스 증거 패키지 조립
│           ├── fleet-orchestrator/ # Fleet 오케스트레이션 패턴
│           ├── harness/        # Agent team & skill 아키텍처 설계
│           ├── implement-all-levels/ # 완전 구현 강제
│           ├── issue-create/   # GitHub 이슈 생성 (5W1H)
│           ├── issue-work/     # GitHub 이슈 워크플로우
│           ├── memory-review/  # 오래된/플래그/중복 메모리 검토
│           ├── pr-work/        # PR CI/CD 실패 수정
│           ├── preflight/      # 푸시 전 CI 사전점검
│           ├── release/        # 자동 릴리스 생성
│           ├── research/       # 리서치/문헌 조사
│           ├── risk-control/   # 위험/해저드 기록 관리 (규제 트랙)
│           ├── sonar-fix/      # SonarCloud 결함 분류 및 수정
│           ├── soup-inventory/ # SOUP(서드파티) 레지스터 관리
│           └── traceability/   # 양방향 추적성 매트릭스
│
├── project/                     # 프로젝트 설정 백업
│   ├── CLAUDE.md               # 프로젝트 메인 설정
│   ├── CLAUDE.local.md.template # 로컬 설정 템플릿 (커밋 제외)
│   ├── .mcp.json               # MCP 서버 설정 템플릿
│   ├── .mcp.json.example       # MCP 설정 예시
│   ├── claude-guidelines/      # 독립형 가이드라인 (.claude 비의존)
│   └── .claude/
│       ├── settings.json       # 권한 설정 (Hook 없음)
│       ├── settings.local.json.template  # 로컬 설정 템플릿
│       ├── rules/              # tools/gen_rules.py가 core/rules/와 adapters/claude/rules/에서 생성, 직접 고치지 않음
│       │   ├── coding/         # 코딩 표준
│       │   │   ├── essentials.md
│       │   │   └── cpp-specifics.md
│       │   ├── api/            # API 및 아키텍처
│       │   │   ├── api-design.md
│       │   │   ├── architecture.md
│       │   │   ├── observability.md
│       │   │   └── rest-api.md
│       │   ├── compliance/     # 규제 트랙 규칙 (IEC 62304, ISO 13485, ISO 14971)
│       │   ├── workflow/       # 워크플로우 및 GitHub 가이드라인
│       │   │   ├── git-conflict-resolution.md
│       │   │   ├── github-issue-5w1h.md
│       │   │   ├── github-pr-5w1h.md
│       │   │   ├── build-verification.md
│       │   │   ├── ci-resilience.md
│       │   │   ├── performance-analysis.md
│       │   │   └── session-resume.md
│       │   ├── core/           # 핵심 설정
│       │   │   ├── environment.md
│       │   │   └── communication.md
│       │   ├── project-management/
│       │   │   ├── build.md
│       │   │   ├── testing.md
│       │   │   └── documentation.md
│       │   ├── operations/
│       │   │   └── ops.md
│       │   └── tools/
│       │       └── gh-cli-scripts.md
│       ├── reference/          # core/rules/reference/에서 생성, 온디맨드 문서, 자동 로드 안 됨
│       │   ├── coding/         # anti-patterns.md, 전체 코딩 규칙, 예시
│       │   ├── operations/     # 전체 ops.md
│       │   ├── project-management/ # 전체 testing.md, documentation.md, 예시, 템플릿
│       │   └── workflow/       # 전체 ci-resilience.md, 5W1H 예시, 레이블, 자동화, Agent Teams
│       ├── agents/             # tools/gen_agents.py가 core/agents/에서 생성, 직접 고치지 않음
│       │   ├── analyst.md
│       │   ├── code-reviewer.md
│       │   ├── codebase-analyzer.md
│       │   ├── dependency-auditor.md
│       │   ├── documentation-writer.md
│       │   ├── qa-reviewer.md
│       │   ├── refactor-assistant.md
│       │   ├── structure-explorer.md
│       │   └── test-strategist.md
│       └── skills/             # tools/gen_skills.py가 core/skills/에서 생성, 직접 고치지 않음
│           ├── coding-guidelines/
│           ├── security-audit/
│           ├── performance-review/
│           ├── api-design/
│           ├── project-workflow/
│           ├── documentation/
│           ├── ci-debugging/
│           ├── code-quality/   # 사용자 호출형
│           ├── doc-update/     # 사용자 호출형
│           ├── git-status/     # 사용자 호출형
│           └── pr-review/      # 사용자 호출형
│
├── scripts/                     # 자동화 스크립트
│   ├── install.sh              # 새 시스템에 설치 (macOS/Linux)
│   ├── install.ps1             # 새 시스템에 설치 (Windows PowerShell)
│   ├── backup.sh               # 현재 설정 백업
│   ├── sync.sh                 # 설정 동기화
│   ├── verify.sh               # 백업 무결성 검증
│   ├── validate_skills.sh      # SKILL.md 파일 검증
│   └── gh/                     # GitHub CLI 헬퍼 스크립트
│
├── hooks/                       # Git hooks
│   ├── pre-commit              # 커밋 전 스킬 검증
│   ├── pre-push                # 보호 브랜치 직접 푸시 차단
│   ├── pre-push.ps1            # Pre-push (PowerShell)
│   ├── commit-msg              # 커밋 메시지 형식 검증
│   ├── install-hooks.sh/.ps1   # Hook 설치 스크립트
│   └── lib/
│       ├── InstallerFetch.psm1
│       ├── installer-fetch.sh
│       ├── validate-commit-message.sh  # 공유 검증 라이브러리
│       ├── validate-language.sh
│       └── validate-traceability.sh
│
├── .github/
│   └── workflows/              # PR 검증, 예약 드리프트 점검, 릴리스 자동화
│
├── docs/                        # 설계 문서 및 가이드
│   ├── branching-strategy.md   # 브랜치 모델, CI 정책, 릴리스 워크플로우
│   ├── CLAUDE_DOCKER_CONTRACT.md  # claude-docker와의 통합 계약 (SSOT)
│   ├── install.md              # 설치 흐름, 매니페스트, 사후 검증
│   ├── SANDBOX_TLS.md          # 샌드박스/TLS 트러블슈팅 (gh, curl)
│   ├── TOKEN_OPTIMIZATION.md
│   ├── SKILL_TOKEN_REPORT.md
│   ├── CUSTOM_EXTENSIONS.md
│   ├── ad-sdlc-integration.md
│   ├── plugin-vs-global.md
│   ├── hooks-ownership.md
│   └── design/                 # 아키텍처 설계 문서
│       ├── optimization-discoveries.md
│       ├── optimization-phases.md
│       └── command-optimization.md
│
├── plugin/                      # Claude Code Plugin (Beta)
│   ├── .claude-plugin/
│   │   └── plugin.json         # 플러그인 매니페스트
│   ├── agents/                 # 번들 에이전트 정의
│   ├── skills/                 # 독립형 스킬 (심볼릭 링크 없음)
│   └── hooks/                  # 플러그인 후크
│
├── plugin-lite/                 # 경량 Plugin (Guardrails Only)
│   ├── .claude-plugin/
│   │   └── plugin.json
│   └── skills/
│       └── behavioral-guardrails/
│           └── SKILL.md        # 단일 행동 가드레일 스킬
│
├── tests/                       # Hook + skill 골든 코퍼스, 회귀 러너
├── bootstrap.sh/.ps1            # 원라인 설치 스크립트 (Claude Code CLI 자동 설치 포함)
├── VERSION_MAP.yml              # 컴포넌트 SemVer SSOT (아래 "버전 관리" 섹션 참조)
├── COMPATIBILITY.md             # Claude Code 릴리스 대비 settings.json 필드 안정성 매트릭스
├── ENFORCEMENT.md               # 어트리뷰션/커밋 가드 3-레이어 강제 모델
├── PREREQUISITES.md             # 도구 목록과 플랫폼별 설치 명령
├── THIRD_PARTY_NOTICES.md       # 외부 출처 코드 스니펫 어트리뷰션
├── README.md                    # 상세 가이드 (영문)
├── README.ko.md                 # 상세 가이드 (한글)
├── QUICKSTART.md                # 빠른 시작 가이드
└── HOOKS.md                     # Hook 설정 가이드
```

</details>

## 목표 구조

위 트리는 현재 구조입니다. 에픽 #1074(완료)는 원본을 `core/`(지침, 규칙, 스킬, 에이전트, 가드) 아래의 도구 중립 트리와 `adapters/` 아래의 도구별 어댑터로 옮겼습니다. 빌드 스크립트는 `tools/`에 있고, 설치·검증 스크립트는 `scripts/`에 그대로 있습니다. 명령 가드는 `core/guards/`, Claude Code 훅은 `adapters/claude/hooks/`에 있으며(#1077), 이 둘이 `global/hooks/`를 대체했습니다. 설치 경로 `~/.claude/hooks/`는 바뀌지 않았습니다. 에이전트 역할은 `core/agents/`에 한 번만 씁니다(#1081). 역할은 거기서, 역할의 Claude Code 설정은 `adapters/claude/agents/`에서 고친 뒤 `python3 tools/gen_agents.py`를 실행하면 `project/.claude/agents/`와 `adapters/codex/agents/`가 다시 써집니다. 지침, 규칙, 스킬은 아래 절에서 설명합니다. 생성 파일은 손으로 고치지 않습니다. 생성 파일이 스크립트 출력과 다르면 CI가 실패합니다.

[docs/design/tool-neutral-layout.md](../design/tool-neutral-layout.md)에 목표 트리, 도구별 설치 위치, 단계 순서, 각 선택의 근거가 된 도구 사실과 아직 검증하지 않은 항목이 있습니다.

## 항상 적용되는 지침

#1079부터 모든 세션이 읽는 규칙의 원본은 `core/instructions/` 하나이고, 도구마다 그 원본에서 만든 진입 파일을 받습니다. 예전 규칙 `core/principles.md`, `workflow/branching-strategy.md`, `workflow/git-commit-format.md`는 `project/.claude/rules/`에서 빠졌고, 이 내용은 이제 프로젝트 지침에 있습니다. `communication.md`와 `environment.md`에는 Claude Code 기능을 가리키는 줄만 남았습니다.

| 원본 | 설치 위치 | Claude Code가 읽는 방법 | Codex CLI가 읽는 방법 |
|---|---|---|---|
| `core/instructions/global.md.tmpl` | `~/.agents/instructions.md` | `~/.claude/CLAUDE.md`의 `@~/.agents/instructions.md` | `~/.codex/AGENTS.md`에 둔 사본(`--tools codex`) |
| `core/instructions/project.md.tmpl` | 프로젝트의 `AGENTS.md` | 프로젝트 `CLAUDE.md`의 `@AGENTS.md` | `AGENTS.md`를 바로 읽음 |
| `global/CLAUDE.md`, `global/commit-settings.md`, `global/conversation-language.md.tmpl` | `~/.claude/` | 바로 읽음 | 읽지 않음 |
| `project/CLAUDE.md`, `project/.claude/rules/` | 프로젝트 | 바로 읽음 | 읽지 않음 |

설치기는 `.tmpl` 파일을 설치 시 고른 산출물 언어 정책에 맞춰 렌더링합니다. `core/instructions/global.md`, `core/instructions/project.md`, `project/AGENTS.md`는 영어 렌더링 결과로 저장소에 두며, `tests/scripts/test-language-policy-drift.sh`가 템플릿과 일치하는지 확인합니다. Claude Code는 프로젝트에 `CLAUDE.md`가 없을 때만 `AGENTS.md`를 스스로 읽으므로 템플릿 `CLAUDE.md`가 이를 import 하며, `tests/scripts/test-shared-instructions.sh`가 import 줄이 있는지 확인합니다.

## 필요할 때 읽는 규칙

#1082부터 일부 파일에만 적용되는 규칙과 레퍼런스 문서의 원본은 `core/rules/` 하나입니다. 규칙은 영역별(`api/`, `coding/`, `compliance/`, `operations/`, `project-management/`, `tools/`, `workflow/`)로, 문서는 `core/rules/reference/` 아래에 있습니다. 각 규칙은 공유 파일에서도 `paths:`와 `alwaysApply: false` 프런트매터를 유지합니다. 다른 도구는 이를 일반 텍스트로 읽고, 라우팅 표는 이 프런트매터로 만듭니다. Claude Code 기능에 관한 세 규칙(`core/communication.md`, `core/environment.md`, `workflow/session-resume.md`)은 `adapters/claude/rules/`에 있고 Claude Code에만 전달됩니다.

| 원본 | 설치 위치 | Claude Code가 닿는 방법 | Codex CLI가 닿는 방법 |
|---|---|---|---|
| `core/rules/<영역>/` | 프로젝트의 `.agents/rules/`, `~/.agents/rules/` | 프로젝트의 `.claude/rules/`, `paths:`에 맞는 파일을 다룰 때 스스로 로드 | `AGENTS.md`의 Rules Read on Demand 표, 작업이 맞으면 모델이 파일을 읽음 |
| `core/rules/reference/` | `.agents/rules/reference/`, `~/.agents/rules/reference/` | `.claude/reference/`, 스스로 로드하지 않음 | `AGENTS.md`의 Reference Documents 목록, 작업에 필요할 때 읽음 |
| `adapters/claude/rules/` | 프로젝트의 `.claude/rules/` | 시작할 때 로드(`alwaysApply: true`) | 읽지 않음 |

`python3 tools/gen_rules.py`는 `project/.claude/rules/`와 `project/.claude/reference/`를 바이트 단위로 같은 사본으로 쓰므로, Claude Code 프로젝트 설치는 옮기기 전과 같은 파일을 받습니다. 또 `core/instructions/project.md.tmpl`, `core/instructions/project.md`, `project/AGENTS.md`에 규칙마다 한 행씩 `paths:` 패턴을 담은 표를 씁니다. CI가 `--check`로 실행하므로 표와 Claude Code 트리거는 어긋날 수 없고, 행이 없는 규칙은 실패합니다. `~/.agents/instructions.md`와 프로젝트 `AGENTS.md`를 쓰는 설치기는 그 옆에 `core/rules/`를 복사하고, `scripts/init-project.sh`는 모든 프로필에서 복사합니다.

## 스킬

#1080부터 스킬의 원본은 두 곳입니다. `core/skills/<이름>/`에는 한 에이전트의 도구가 아니라 동작을 적은 27개 스킬이 있습니다. 프로젝트 스킬 11개와 글로벌 스킬 16개(`branch-cleanup`, `ci-fix`, `doc-index`, `doc-review`, `evidence-pack`, `implement-all-levels`, `issue-create`, `issue-work`, `pr-work`, `preflight`, `release`, `research`, `risk-control`, `sonar-fix`, `soup-inventory`, `traceability`)입니다. `adapters/claude/skills/<이름>/`에는 Claude Code 기능을 지시하는 3개(`fleet-orchestrator`, `harness`, `memory-review`)와, 나뉜 공유 스킬의 Claude Code 부분이 있습니다. Claude Code 부분은 공유 스킬과 이름이 같고 `SKILL.md`가 없는 디렉터리입니다(#1101부터 `issue-work`. team mode와 `--auto-restart`가 여기에 있습니다. #1102부터 `pr-work`. `gh`와 Claude Code 샌드박스에 관한 설명도 여기에 있습니다. #1103부터 `release`. team mode가 여기에 있습니다). Gemini CLI가 한 단계보다 깊이 찾지 않으므로 공유 트리는 한 단계 깊이입니다. 두 트리의 규칙은 `global/skills/_policy.md`에 있습니다.

| 원본 | 설치 위치 | Claude Code가 읽는 방법 | Codex CLI가 읽는 방법 |
|---|---|---|---|
| `core/skills/<이름>/`, 글로벌 | `~/.agents/skills/<이름>/` | 이전과 같은 `~/.claude/skills/_internal/<이름>/`의 사본 | `~/.agents/skills/`를 직접 읽음 |
| `core/skills/<이름>/`, 프로젝트 | 프로젝트의 `.agents/skills/<이름>/` | 이전과 같은 `.claude/skills/<이름>/`의 사본 | `.agents/skills/`를 직접 읽음 |
| `adapters/claude/skills/<이름>/` | `~/.claude/skills/_internal/<이름>/` | 직접 읽음 | 읽지 않음 |
| 공유 `<이름>`에 대한, `SKILL.md`가 없는 `adapters/claude/skills/<이름>/` | `<이름>`의 Claude Code 사본에 더해짐 | 공유 파일과 함께 읽음 | 읽지 않음 |

`python3 tools/gen_skills.py`는 Claude Code 사본 `global/skills/_internal/<이름>/`과 `project/.claude/skills/<이름>/`을 바이트 단위로 같게 씁니다. 그래서 Claude Code 설치는 옮기기 전과 같은 스킬 이름과 경로를 받고, `global/CLAUDE.md`의 키워드 별칭 경로도 그대로입니다. `disable-model-invocation: true`인 공유 스킬에는 `policy.allow_implicit_invocation: false`를 담은 `agents/openai.yaml`도 써서 Codex가 그 스킬을 스스로 시작하지 않게 합니다. 이 파일은 Claude Code 사본에 넣지 않습니다. 나뉜 스킬의 Claude Code 부분의 파일은 그 스킬의 Claude Code 사본에만 더하고, 그 부분에 `SKILL.md`가 있거나 공유 파일과 같은 경로의 파일이 있으면 거부합니다. 그래서 공유 파일은 두 사본에서 늘 같습니다. 생성기는 `SKILL.md` 본문에 Claude Code 도구, 경로, `CLAUDE.md`, `/loop`를 적은 공유 스킬을 거부하고, CI는 `--check`로 실행합니다. `~/.agents/instructions.md`와 프로젝트 `AGENTS.md`를 쓰는 설치기는 그 범위의 공유 스킬을 옆에 복사하고, `scripts/init-project.sh`는 full 프로필에서 프로젝트 스킬을 복사합니다.
