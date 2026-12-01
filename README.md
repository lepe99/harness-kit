# harness-kit

> **Claude Code · Codex · Antigravity CLI(agy)로 실제 프로젝트를 개발할 때 쓰는 경량 운영 하네스**  
> 버전 **v4.4.1** (2026-12-01) · [`CHANGELOG.md`](./CHANGELOG.md) · [`CONTRIBUTING.md`](./CONTRIBUTING.md) · [`examples/`](./examples/) · [MIT](./LICENSE)

별도 서버나 프레임워크 없이, **짧은 규칙 파일(111줄)과 쉘 스크립트**를 프로젝트에 복사해 바로 씁니다.  
핵심 목표는 세 가지입니다. **토큰은 아끼고, 시크릿은 지키고, 에이전트가 짠 코드의 품질을 기계적으로 끌어올리는 것.**

---

## 목차

- [왜 필요한가요?](#왜-필요한가요)
- [어떤 프로젝트에 쓸 수 있나요?](#어떤-프로젝트에-쓸-수-있나요)
- [설치](#설치)
- [어떻게 쓰나요? (처음부터 PR까지)](#어떻게-쓰나요-처음부터-pr까지)
- [상황별 확장 레시피](#상황별-확장-레시피) (외부 스킬과 함께 쓰기는 [D](#d-외부-스킬과-함께-쓰기-맷-포콕-skills--pstack))
- [명령어 한눈에 보기](#명령어-한눈에-보기)
- [참고 가이드](#참고-가이드) · [고급 옵션 (선택)](#고급-옵션-선택)

---

## 왜 필요한가요?

AI 코딩 에이전트로 작은 예제가 아니라 **실제 프로젝트**를 여러 세션에 걸쳐 개발하면, 모델이 좋아져도 비슷한 문제가 반복됩니다.

### 1. 컨텍스트와 토큰이 조용히 새어 나갑니다
규칙·체크리스트·폴더 구조를 전부 `CLAUDE.md`에 적어 두면 매 턴 수천 토큰이 고정으로 빠지고, 테스트가 한 번 실패할 때마다 수백 줄짜리 스택트레이스가 컨텍스트를 채워 금방 한도에 걸립니다.
- **해결**: 매 세션 상시 로드되는 규칙을 **111줄**(`AGENTS.md` + `.harness/HARNESS.md`)로 제한하고, 린트·테스트·검증은 **0토큰 쉘 래퍼**(`scripts/check.sh`)가 돌려 **핵심 1~15줄 요약**만 에이전트에게 넘깁니다.

### 2. "말로 한 주의"는 몇 턴 뒤 다시 깨집니다
`AGENTS.md`에 *"컨트롤러에서 레포지토리를 직접 부르지 마"*라고 적어 둬도, 대화가 길어지면 에이전트는 똑같은 실수를 반복합니다.
- **해결**: 반복되는 실수는 문서 문장을 늘리는 대신 **린트·아키텍처 규칙(`LINT_CMD`·`ARCH_CHECK_CMD`)이나 타입·구조로 승격**해 커밋 전에 기계적으로 막습니다([교정 승격 루프](#교정-승격-루프)).

### 3. 같은 모델의 자기 리뷰는 맹점이 있고, 기다리면 흐름이 끊깁니다
코드를 짠 세션에 그대로 리뷰를 맡기면 방금 세운 잘못된 가정을 그대로 통과시키기 쉽습니다. 그렇다고 리뷰가 끝날 때까지 기다리면 작업이 멈춥니다.
- **해결**: 커밋 직후 **다른 벤더의 CLI**(예: 메인 `claude` ↔ 리뷰 `codex`)가 **격리된 읽기 전용 worktree에서 비동기로 교차 리뷰**합니다. 메인 세션은 기다리지 않고 바로 다음 태스크를 진행합니다.

### 4. `.env`와 비밀 값이 실수로 노출될 수 있습니다
프로젝트 폴더 안에 `.env`가 있으면 에이전트가 파일을 읽거나, 로그·문서·커밋에 비밀 값이 섞일 위험이 항상 남습니다.
- **해결**: 비밀 값은 **저장소 밖 파일 하나**(`../.secrets/<repo>.env`)에만 두고, 도구 차단(`.claude/settings.json`) · 프로세스 주입(`run-local.sh`) · 커밋 훅(`.githooks/pre-commit`) · 점검(`env-check.sh`)으로 5중 격리합니다.

---

## 어떤 프로젝트에 쓸 수 있나요?

**Git을 쓰는 모든 개발 프로젝트(언어·프레임워크 무관)에서 쓸 수 있습니다.**  
하네스의 핵심은 `harness.conf`에 적힌 내 프로젝트의 린트·테스트·검증 명령을 대신 실행해 주는 것이라 언어 제약이 없습니다.

`install.sh`는 편의를 위해 아래 **7개 스택을 자동 감지**해 `harness.conf`를 채워 줍니다.

| 스택 | 자동 감지 기준 | 자동으로 채워 주는 항목 |
|---|---|---|
| **Java / Kotlin (Gradle)** | `build.gradle(.kts)` | 테스트 · JUnit 리포트 (+ Spring Boot면 빌드·기동) |
| **Java / Kotlin (Maven)** | `pom.xml` | 테스트 · Surefire 리포트 (+ Spring Boot면 빌드·기동) |
| **Node / TypeScript** | `package.json` (`npm`·`pnpm`·`yarn`·`bun`) | `test` · `lint` · `build` · `start` 스크립트 |
| **Python** | `pyproject.toml` · `requirements.txt` 등 (`uv`·`poetry`) | `pytest`(JUnit 리포트) · `ruff` |
| **Go** | `go.mod` | `go test ./...` · `golangci-lint`(설정 파일 있을 때) |
| **Rust** | `Cargo.toml` | `cargo test` · `cargo clippy`(설치돼 있을 때) |
| **Terraform** | `*.tf` | `terraform validate` · `tflint` |
| **모노레포 (스택 2곳 이상)** | 하위 폴더 2곳 이상에서 위 스택 감지 | `.harness/stacks.conf` 제안 → 확인 시(또는 `--write-stacks`) 생성 + `harness.conf` 연결 |
| **그 외 언어 (C++ · Ruby 등) / 빈 폴더** | 미감지 | 빈 `harness.conf`로 설치 → 명령만 직접 적으면 동일하게 동작 |

> **굳이 안 써도 되는 경우**: 테스트·PR 없이 한두 번 질문하고 끝나는 1회성 스크립트.

---

## 설치

**필요 환경**: macOS(기본 Bash 3.2) · Linux · Windows(WSL) / `git`, `bash`, `curl`, `rsync`  
*(외부 오케스트레이터 · API 키 · `jq` 없이 코어 전체가 바로 동작합니다.)*  
**교차 리뷰어로 `claude` CLI를 쓸 때**: **2.1.332 이상**을 씁니다(실측으로 검증한 버전. 2.1.274 미만은 빈 MCP 설정에서 첫 턴이 지연되는 CLI 버그가 있고, 그 사이 버전은 리뷰어 플래그 지원을 확인하지 않았습니다). 리뷰가 `unknown option`으로 실패하면 `claude update`로 올립니다.  
**교차 리뷰어로 `codex` CLI를 쓸 때**: **0.172.0 이상**을 씁니다(실측으로 검증한 버전. 리뷰 대화를 `~/.codex/sessions`에 남기지 않는 `--ephemeral`을 씁니다). 리뷰가 `unknown option`으로 실패하면 `codex update`로 올립니다.

```bash
# 키트는 프로젝트 밖 한 곳(~/.cache/harness-kit)에 받아 둔다. 두 번째부터는 최신으로 갱신만 한다
git clone --depth 1 https://github.com/lepe99/harness-kit.git ~/.cache/harness-kit 2>/dev/null \
  || git -C ~/.cache/harness-kit pull --ff-only
cd <내_프로젝트> && ~/.cache/harness-kit/install.sh .
```

- **프로젝트 안에 키트 폴더가 남지 않습니다.** 한 곳에 두면 기존 파일과 합칠 때 키트 양식(`~/.cache/harness-kit/AGENTS.md`)을 참고하거나, 나중에 `--update` · `--pack`을 같은 명령으로 쓰기 편합니다.
- **기존 파일과 Git 훅을 덮어쓰지 않습니다**: 이미 있는 `AGENTS.md`·`harness.conf`·`.env.example`·`.claude/settings.json`·기존 훅(`.husky`·`.git/hooks/`)은 보존하고 합칠 방법만 안내합니다.
- **자주 쓰는 설치 옵션**:
  ```bash
  ~/.cache/harness-kit/install.sh . --dry-run                 # 바꾸지 않고 예정 작업만 미리 보기
  ~/.cache/harness-kit/install.sh . --pack ui --pack cli      # 도메인 팩 추가 (ui | infra | cli)
  ~/.cache/harness-kit/install.sh . --write-stacks            # 모노레포 .harness/stacks.conf 자동 생성
  ~/.cache/harness-kit/install.sh . --update                  # 키트 스크립트·템플릿만 안전 갱신
  ```
- 다른 경로에 클론해도 됩니다(`<클론 경로>/install.sh <프로젝트>`). 프로젝트 안에 클론했다면 설치 후 지우거나 `.gitignore`에 넣으세요.

### 설치 후 초기 세팅 — AI에게 맡기기

#### 기존 프로젝트에 붙일 때
설치한 프로젝트에서 평소 쓰는 에이전트(Claude Code · Codex · Antigravity CLI)를 열고 아래를 그대로 붙여 넣습니다.

```text
harness-kit 초기 세팅을 해 줘.
1) 빌드 파일과 폴더 구조를 보고 harness.conf 명령(모노레포면 .harness/stacks.conf)을 맞춘 뒤 scripts/check.sh로 확인해.
2) AGENTS.md의 <...>는 저장소에서 확인되는 것만 채우고, 확인할 수 없는 것(명세 경로·보안 정책 등)은 그대로 두고 나에게 질문 목록으로 줘.
3) AGENTS.md는 150줄 이내로 유지하고 .env·시크릿 파일은 열지 마.
4) 기존 AGENTS.md·CLAUDE.md가 있었다면 내용은 유지하고 ~/.cache/harness-kit/AGENTS.md 양식의 필요한 절과 하네스 연결만 합쳐.
5) 끝나면 scripts/doctor.sh 결과를 요약해 줘.
```

#### 새 빈 프로젝트에서 시작할 때
코드가 아직 없는 빈 폴더에도 먼저 설치하고 시작할 수 있습니다. `harness.conf`가 비어 있어도 `scripts/check.sh`는 `PASS / 미설정`으로 정상 통과합니다.

```bash
mkdir <새_프로젝트> && cd <새_프로젝트>
git init
~/.cache/harness-kit/install.sh .
git add -A && git commit -m "chore: harness-kit 설치"
```

그다음 에이전트를 열고 아래 프롬프트로 **설계 → 스캐폴딩 → 게이트 연결** 순서대로 시작합니다.

```text
새 프로젝트를 시작할 거야. 만들고 싶은 것과 스택은 다음과 같아: <프로젝트 설명 · 언어/프레임워크>
1) 먼저 docs/design.md에 핵심 설계를 정리하고, AGENTS.md의 <...>(경로·명세 요약·구조·보안 규칙, 150줄 이내)와 .harness/NEXT.md(태스크 순서)를 채워 줘.
2) 프로젝트 초기 스캐폴딩과 최소 테스트 1개를 만든 뒤, harness.conf(모노레포면 .harness/stacks.conf)에 LINT_CMD·TEST_CMD·START_CMD를 연결해 줘.
3) scripts/doctor.sh와 scripts/check.sh가 모두 통과하는지 확인하고 결과를 요약해 줘.
```

**스킬을 함께 쓸 때** ([D. 외부 스킬과 함께 쓰기](#d-외부-스킬과-함께-쓰기-맷-포콕-skills--pstack)의 스킬을 `~/.claude/skills`에 설치한 경우): 위 1)을 스킬 순서로 바꿉니다. 각 스킬은 사용자가 직접 부르는 스킬이라, 단계마다 슬래시 명령을 입력합니다.
```text
1) /setup-matt-pocock-skills — 이슈 트래커는 Local markdown(.scratch/)으로 해 줘.
2) /grill-with-docs — <프로젝트 설명>을 설계해 줘. 용어는 GLOSSARY.md, 결정은 docs/adr/에 남겨.
3) /to-spec — 지금까지 합의한 내용으로 명세를 써 줘.
4) /to-tickets — 명세를 수직 슬라이스 티켓으로 나눠 줘.
5) AGENTS.md 0절에 GLOSSARY.md·docs/adr/·명세 경로를 적고 1·2절을 채워 줘(150줄 이내).
   .harness/NEXT.md 진행 순서에는 .scratch/<기능>/issues/의 티켓 파일 경로를 순서대로 한 줄씩 넣어 줘.
   harness.conf의 MD_ALLOW_RE 끝에 |^\.scratch/|^docs/agents/ 를 더해 줘.
6) 스캐폴딩·harness.conf 연결·doctor.sh/check.sh 확인은 위 2)·3)과 같아.
```

직접 채워도 됩니다. 손댈 파일은 딱 두 개입니다.
1. **`AGENTS.md`**: `<...>` 자리(프로젝트 경로 · 구조 규칙 · 보안 규칙)를 채웁니다. 실제 완성 예시는 [`examples/`](./examples/)를 참고하세요.
2. **`harness.conf`**: 테스트·린트 명령이 맞는지 확인합니다(비워 둬도 `scripts/check.sh`는 `미설정` 표시와 함께 통과).

세팅이 끝나면 상태를 확인하고 커밋합니다.
```bash
scripts/doctor.sh      # 설치·빈칸·훅·시크릿·교차 리뷰 CLI 상태를 한 화면에 진단
scripts/check.sh       # 린트 → 경계 → 테스트 요약 실행
git add -A && git commit -m "chore: harness-kit 초기 세팅"
```

---

## 어떻게 쓰나요? (처음부터 PR까지)

### 먼저 알면 편한 것: 누가 무엇을 하나요?

스크립트가 많아 보이지만 **사람이 커밋마다 명령을 다 칠 필요는 없습니다.**  
설치가 끝나면 각 AI CLI가 하네스 규칙(`AGENTS.md` + `.harness/HARNESS.md`)을 자동으로 읽고, **에이전트가 스스로 스크립트를 실행하며 일합니다.**

- **Claude Code** → `CLAUDE.md` 자동 로드 / **Codex** · **Antigravity CLI(agy)** → `AGENTS.md` 자동 로드 (Gemini CLI는 지원 종료)

| 역할 | 하는 일 |
|---|---|
| **사람 (사용자)** | `.harness/NEXT.md`에 브랜치·할 일 적기 → 에이전트에게 태스크 지시 → 막힌 의사결정·보안 설정·PR 승인 |
| **메인 에이전트 1개** | `NEXT.md` 순서대로 구현 → 커밋 전 `scripts/check.sh` 통과 → 커밋 → `scripts/dispatch.sh review` 백그라운드 실행 → 다음 태스크 진행 → 태스크 사이 `scripts/review-status.sh` 확인·수정 |
| **다른 벤더 리뷰어 (비동기)** | 커밋 시점의 읽기 전용 worktree에서 diff 교차 리뷰 → `.harness/reviews/<ID>.md`에 판정과 `[PROMOTE-TO-LINT]` 기록 |

```mermaid
flowchart LR
  M["메인 세션 1개<br/>Claude · Codex · agy"] -->|구현| C["scripts/check.sh<br/>린트·경계·테스트 (0토큰)"]
  C -->|PASS| H["pre-commit 훅<br/>비밀 검사"]
  H --> K[("git commit")]
  K -->|"선택: dispatch.sh review"| R["다른 벤더 CLI<br/>비동기 · 읽기 전용 리뷰"]
  K -.->|"기다리지 않고 다음 태스크"| M
  R --> S["scripts/review-status.sh<br/>BLOCKER·MAJOR 요약"]
  S -->|"반복 실수 → LESSON"| L["린트·경계 규칙 승격"]
  L --> C
```

---

### 실제 4단계 개발 루프

#### 1단계: 태스크 준비 (기능 시작 시 1회)
- `.harness/NEXT.md` 맨 위에 작업 브랜치와 구현할 태스크 목록을 적습니다.
- 설계·계약이 복잡한 기능이면 설계 티어 모델(예: Opus)로 `AGENTS.md`·설계 문서를 정리하고, 구현에 들어가면 구현 티어(예: Sonnet)로 전환합니다.

#### 2단계: 구현 → 0토큰 게이트 → 커밋 (태스크마다 반복)
에이전트에게 평소처럼 *"NEXT.md 1번 태스크 구현해 줘"*라고 지시하면 아래 순서로 진행됩니다.

```bash
# 커밋 전: 린트 → 아키텍처 경계 → 테스트 (통과 시 3줄, 실패 시 핵심 오류 최대 15줄만 출력)
scripts/check.sh
```
```text
[LINT] PASS (2초)
[ARCH] PASS (3초)
[TEST] PASS (6초) 테스트 42 / 실패 0 / 오류 0 / 건너뜀 0
결과: PASS (11초)
```

통과하면 커밋합니다(`.githooks/pre-commit`이 `.env` · 키 패턴 · 실제 시크릿 값 유출을 자동 차단).

#### 3단계: 비동기 교차 리뷰 & 실수 승격 (기다리지 않음)
다른 벤더 CLI가 설치돼 있다면 커밋 직후 백그라운드로 리뷰를 띄우고 **바로 다음 태스크를 시작**합니다.

```bash
# 커밋 직후 — 띄우고 기다리지 않는다
scripts/dispatch.sh review T01 HEAD~1..HEAD "AGENTS.md 4절"

# 다음 태스크가 끝난 뒤에만 요약 확인 (리뷰 원문 전체를 열지 않아 토큰 절약)
scripts/review-status.sh
```
```text
== T01 — 판정: FIX_REQUIRED (승격 후보 1)
   - [BLOCKER] src/order/OrderController.java:18 — controller에서 repository 직접 호출 — ... [PROMOTE-TO-LINT] ...
.. T02: 진행 중 (1분)
```

- **`..` 진행 중**: 기다리지 않고 다음 태스크를 계속합니다.
- **`BLOCKER`**: 확인 즉시 수정 커밋(`T01fix`) → 재리뷰 → 처리 끝나면 `scripts/review-status.sh --done T01`.
- **`MAJOR`**: 다음 확인 전까지 수정하거나 `NEXT.md` 보류에 이유를 적습니다. **`MINOR`**는 최종 감사까지 미룹니다.
- **`(승격 후보 N)` 누적 시**: 태스크 5개마다 `NEXT.md`의 `LESSON` 작업으로 모아 `LINT_CMD`·`ARCH_CHECK_CMD` 규칙으로 승격합니다.
- **컨텍스트 관리**: 태스크 3~4개마다(또는 150k 토큰 초과 시) `NEXT.md` "현재 상태"를 갱신하고 `/compact` 또는 새 세션을 엽니다.

#### 4단계: PR 마무리
```bash
scripts/check.sh                                    # 클린 상태 전체 검사
scripts/verify.sh                                   # 런타임 검증 증거 (.harness/verify/latest/summary.md)
scripts/env-check.sh                                # 시크릿 권한·유출 최종 점검
scripts/dispatch.sh review PR-order main..HEAD      # 브랜치 전체 교차 리뷰 (+ 필요 시 audit FINAL)
```
리뷰의 `BLOCKER`·`MAJOR`를 처리한 뒤, `.harness/templates/pr.md` 순서(변경 요약 → `check.sh` 결과 → 검증 `summary.md` → 리뷰 판정)대로 PR 본문을 작성합니다.

---

## 상황별 확장 레시피

처음부터 다 켤 필요는 없습니다. 내 프로젝트에 해당하는 항목만 골라 적용하세요.

### A. API 키 · DB 비밀번호를 쓰는 프로젝트 (시크릿 격리)
```bash
echo 'API_KEY=' >> .env.example          # 1) 이름만 등록(값 비움) — .env.example만 커밋
scripts/init-secrets.sh                  # 2) 저장소 밖 ../.secrets/<repo>.env 생성(700/600)
# → 편집기로 실제 값을 직접 입력 (에이전트에게 보여 주지 않음)
scripts/env-check.sh                     # 3) 권한·유출·양식 점검 (FAIL 0건 확인)
scripts/run-local.sh ./gradlew bootRun   # 4) 로컬 실행 시 그 프로세스에만 시크릿 주입
```

### B. 메인 모델이 Codex/Antigravity이거나 설치된 CLI가 다른 경우
기본값은 메인 `claude` + 리뷰 `codex/default`입니다. `scripts/doctor.sh --cli`를 실행하면 현재 환경에 맞는 `.harness/models.local.env` 예시를 바로 알려 줍니다.
```bash
# .harness/models.local.env (gitignore — 개인 환경에 맞게 덮어쓰기)
MAIN_VENDOR="codex"                  # claude | codex | antigravity
ROLE_REVIEW="claude/default:medium"  # 메인과 다른 벤더로 교차 검증
```

### C. 프로젝트 성격별 추가 설정
| 프로젝트 성격 | 추가할 것 |
|---|---|
| **웹 서버 · API** | `harness.conf`에 `START_CMD` 설정 + `scripts/smoke.d/` 시나리오 추가 → `scripts/verify.sh`로 기동·API 검증 |
| **프론트엔드 · 풀스택 UI** | `install.sh . --pack ui` → Playwright 데스크톱·모바일 스크린샷 + 콘솔 오류·5xx 0건 자동 단언 |
| **모노레포 (스택 2개+)** | `install.sh . --write-stacks` → `.harness/stacks.conf` 생성, 바뀐 스택만 자동 검사([멀티 스택](#멀티-스택)) |
| **CLI · SDK · 인프라** | `install.sh . --pack cli` 또는 `--pack infra` → `VERIFY_CMD` 연결([도메인 팩](#도메인-팩)) |

### D. 외부 스킬과 함께 쓰기 (맷 포콕 skills · pstack)
키트는 외부 스킬 없이 100% 동작합니다. 함께 쓴다면 역할을 나눕니다. **하네스는 운영 레일(실행·검증·리뷰·시크릿), 외부 스킬은 메인 세션에서 단계당 한 번 쓰는 플레이북**입니다. 스킬이 만든 파일이 하네스의 정해진 자리에 떨어지면, 그다음은 하네스 명령이 이어받습니다.

**설치 위치 — 리뷰어 토큰에 영향을 줍니다.** 리뷰어는 메인 세션의 전역 스킬 목록을 매 호출 읽을 수 있습니다(v4.4.1 실측, 더미 스킬 50개 기준 호출당 입력).

| 스킬 위치 | `claude` 리뷰어 | `codex` 리뷰어 | `agy` 리뷰어 |
|---|---|---|---|
| `~/.claude/skills` | 읽지 않음 | 읽지 않음 | 읽지 않음 |
| `~/.agents/skills` | 읽지 않음 | **+3,221 토큰** | **+3,806 토큰** |
| `~/.codex/skills` | 읽지 않음 | **+3,241 토큰** | (미측정) |

- 메인이 Claude면 외부 스킬은 **`~/.claude/skills`**에 둡니다. 어느 리뷰어도 읽지 않습니다(`claude` 리뷰어는 `--disable-slash-commands`로 끕니다).
- 메인이 `codex`·`agy`라 `~/.agents/skills`가 필요하면, 리뷰어를 `claude`로 두는 쪽이 스킬 비용이 가장 적습니다. `agy`는 스킬을 끄는 옵션이 없고, `--disable-slash-commands`로도 스킬 목록이 빠지지 않습니다.
- `scripts/doctor.sh`가 충돌 스킬, 하네스에 연결되지 않은 검증 스킬, 리뷰어가 읽는 전역 스킬이 20개 이상인 경우를 경고합니다(감지만 하고 고치지는 않습니다).
  - Claude 플러그인으로 설치한 스킬은 `~/.claude/plugins/cache` 아래를 훑어 찾습니다. 캐시 구조가 바뀌면 놓칠 수 있습니다.
  - `~/.gemini/config/skills`는 `agy`(Antigravity CLI)의 스킬 경로라서 함께 봅니다.

**단계별 접점**
| 단계 | 스킬 (출처) | 결과물이 떨어지는 곳 | 다음 하네스 동작 |
|---|---|---|---|
| 준비 (1회) | `setup-matt-pocock-skills` (맷 포콕) | `CLAUDE.md`의 `## Agent skills` 블록, `docs/agents/` | 트래커는 **Local markdown**(`.scratch/`)을 고릅니다 |
| 설계 | `grill-with-docs` (맷 포콕, `grilling`·`domain-modeling` 함께 설치) | `GLOSSARY.md`, `docs/adr/` | `AGENTS.md` 0절 용어집·설계 결정 칸에 경로, 2절 구조 규칙 |
| 명세 | `to-spec` (맷 포콕) | `.scratch/<기능>/spec.md` | `AGENTS.md` 0절 명세 경로, 1절 요약 |
| 태스크 분해 | `to-tickets` (맷 포콕) | `.scratch/<기능>/issues/NN-*.md` (티켓당 1파일, 수직 슬라이스) | `.harness/NEXT.md` 진행 순서에 티켓 파일 경로를 한 줄씩 |
| 구현 | `tdd` (맷 포콕 또는 pstack 중 **하나만**) | 태스크 안 | `scripts/check.sh` → 커밋 → `dispatch.sh review`. `loop-guard`는 2회 실패를 TDD 정상 흐름으로 봅니다 |
| 위험한 변경 전 | `blast-radius` (pstack) | 커밋 전 1회 영향 점검 | 큰 변경에 권하는 `arena`(여러 모델 병렬) 단계는 건너뜁니다 |
| 검증 구축 | `create-verification-skill` (pstack) | 기본 `.cursor/skills/verify-<app>/` → **`.claude/skills/verify-<app>/`에 만들라고 지시** | 스킬이 만든 일괄 실행 스크립트(Launch→Drive→Evidence→Cleanup)를 `VERIFY_CMD`에 연결하고 증거는 `$VERIFY_OUT`에 쓰게 합니다. 일괄 스크립트가 없으면 `scripts/smoke.d/`로 옮깁니다 |
| 교정 승격 | `correct` (pstack) | 반복 실수 → 구조·타입·린트 | 규칙 표는 `AGENTS.md`가 아닌 `docs/`에 두라고 지시합니다(150줄 원칙). 외부 위임은 `dispatch.sh task LESSON` |
| PR 직전 | (외부 스킬 없음) | — | `dispatch.sh task NOCOMMENT` 목록 → 메인이 적용 |

**쓰지 않는 스킬** — 메인 세션 하나·메인 한도·상시 로드 원칙과 겹칩니다.
| 스킬 | 이유 | 하네스에서는 |
|---|---|---|
| `poteto-mode` (pstack) | 자체 라우팅이 진행 순서를 덮어씁니다 | `.harness/NEXT.md` |
| `swarm` · `arena` (pstack), `implement-spec` (맷 포콕) | 병렬 작업자·서브에이전트를 메인 한도로 띄웁니다 | 메인 단독 구현 + `dispatch.sh task` |
| `code-review` (맷 포콕), `interrogate` (pstack) | 병렬·다중 모델 리뷰를 메인 한도로 돌립니다 | `dispatch.sh review`(다른 벤더, 비동기) |
| `implement` (맷 포콕) | 끝에 `code-review`를 반드시 부릅니다 | `tdd` 직접 사용 + `dispatch.sh review` |
| `setup-pstack` | `~/.claude/rules`에 항상 읽히는 규칙을 씁니다 | `.harness/models.env` |
| `handoff` · `retro` (맷 포콕) | 인수인계·회고 문서가 따로 생깁니다 | `NEXT.md` "현재 상태" · LESSON |
| `no-comments` (pstack) | 단독 설치로는 동작하지 않습니다(`comment-sicko` 에이전트·`poteto-mode`에 의존) | `dispatch.sh task NOCOMMENT` |

- `maintain-verification-skill`(pstack)은 기능별 병렬 서브에이전트를 띄우고 PR을 만듭니다. 기능 동결 뒤 한 번 정도만 쓰고, PR은 요청할 때만 만듭니다.
- `.scratch/`·`docs/agents/`의 새 마크다운은 커밋 훅의 "요청받지 않은 문서" 경고에 걸립니다. 이 스킬들을 쓴다면 `harness.conf`의 `MD_ALLOW_RE` 끝에 `|^\.scratch/|^docs/agents/`를 더합니다.
- 시작 프롬프트는 [새 빈 프로젝트에서 시작할 때](#새-빈-프로젝트에서-시작할-때)의 "스킬을 함께 쓸 때"에 있습니다.

---

## 명령어 한눈에 보기

### 매일 쓰는 핵심 4개
| 명령 | 언제 | 하는 일 |
|---|---|---|
| **`scripts/check.sh`** | 커밋 전 | 린트 → 경계 → 테스트, 단계별 1줄 요약 (`--lint`, `--all`) |
| **`scripts/verify.sh`** | 기능 완료 · PR 전 | 런타임 검증 실행 + 증거(`summary.md`) 저장 |
| **`scripts/dispatch.sh`** | 커밋 직후 · 보조 작업 | `review <ID> <A..B> ["참고"]` 교차 리뷰(`--auto`), `task <ID> "<지시>"` 보조 작업(`--fast`), `audit FINAL` 전체 감사 |
| **`scripts/review-status.sh`** | 태스크 사이 | 도착한 리뷰 판정·BLOCKER/MAJOR·승격 후보 요약 (`--done <ID>`, `--drop <ID>`) |

<details>
<summary>보조 명령 · 내부 엔진 전체 목록</summary>

**보조 명령**
| 명령 | 용도 |
|---|---|
| `scripts/doctor.sh` | 설치·세팅 상태 한 화면 진단: `AGENTS.md` 빈칸·명령 설정·훅·시크릿(`env-check.sh` 요약)·교차 리뷰 CLI·의사결정 레이어 (읽기 전용, `--cli`는 CLI만) |
| `scripts/test.sh` | 테스트만 실행, 요약 출력 (`--tests ...` 개별 재실행, `--live` 시크릿 주입 외부 테스트) |
| `scripts/init-secrets.sh` | 저장소 밖 시크릿 파일 양식 생성 (`--home`: `~/.config/harness/secrets/`) |
| `scripts/pull-secrets.sh` | AWS SSM Parameter Store에서 시크릿 내려받기 |
| `scripts/env-check.sh` | 시크릿 권한(600/700)·git 유출·양식 대조 점검 |
| `scripts/run-local.sh <명령>` | 시크릿을 그 프로세스에만 주입해 로컬 실행 |
| `scripts/probe.sh <모델>` | 외부 API 실제 요청·응답 스펙 실측 → `AGENTS.md` 3절 |

**내부 엔진 (핵심 명령이 내부적으로 호출)**
| 파일 | 역할 |
|---|---|
| `scripts/lib.sh` | 설정 로드 · 시크릿 경로 · 비밀 키 판정 · 레닥션 패턴 |
| `scripts/orch.sh`, `scripts/orch.d/` | 외부 에이전트 실행 어댑터 (`cli` 기본, `paseo` 선택) |
| `scripts/gate-commit.sh` | 커밋 범위 리뷰 강도·스모크 판단 (`dispatch.sh review --auto`) |
| `scripts/decide.sh`, `scripts/gate-questions.json`, `scripts/metrics.sh` | 선택 의사결정 레이어 · 질문 정의 · 섀도 리포트([의사결정 레이어](#의사결정-레이어)) |
| `scripts/smoke.sh`, `scripts/stack-run.sh` | 웹 서버 스모크 · 모노레포 스택 디스패처 |

</details>

---

# 참고 가이드

## 결정론적 게이트
`scripts/check.sh`는 `harness.conf`의 `LINT_CMD` → `ARCH_CHECK_CMD` → `scripts/test.sh`를 순서대로 실행하고 단계별 1줄만 출력합니다. 실패 시 핵심 오류 최대 15줄과 로그 경로(`.harness/check.log`, `.harness/test.log`)를 보여 줍니다.
- **오류 우선 추출**(`check.sh`·`test.sh`·`verify.sh`·`smoke.sh` 공통): 15줄은 ① 오류 줄(`error`·`Error:`·`FAIL`·`Exception`·`✖` 등) → ② `파일:줄` 위치 줄 → ③ 경고 줄 순으로 채우고 원래 순서대로 보여 줍니다. 경고가 앞에 많아도 실제 오류가 밀려나지 않고, ESLint처럼 파일 경로가 위 헤더 줄에만 있는 출력은 그 경로 줄도 함께 보여 줍니다. javac의 `symbol:`·`location:` 설명 줄과 Rust 패닉(`panicked at …`) 다음 줄의 메시지는 오류 줄 바로 아래에 붙이고, cargo 진행 줄(`Compiling foo-error v1.0`)은 오류로 보지 않습니다. `test.sh`는 JUnit XML이 있으면 실패 목록을 먼저 씁니다.
  - 예전 방식이 필요하면 `CHECK_ERR_RE`(check·verify)·`FAIL_RE`(test)에 패턴을 지정합니다. 지정하면 그 패턴(`grep -E`)에 걸린 줄만 보여 줍니다.
  - `smoke.sh`는 빌드·기동 실패 때 `build.log`·`app.log`의 오류 줄을 함께 출력합니다. 앱은 시크릿과 함께 돌기 때문에 이 출력과 `test.sh --live` 출력은 시크릿 값을 `[REDACTED]`로 가립니다.
- **반복 실패 루프 브레이커**(`scripts/loop-guard.sh`): 같은 원인의 실패가 **3회 연속**이면 `[loop-guard] ⚠ 동일 원인 실패 3회 연속(TEST) — …` 한 줄이 붙습니다. 같은 방향의 재시도를 멈추고 원인을 다시 보라는 신호입니다.
  - 단계(LINT·ARCH·TEST·TEST_LIVE·VERIFY·SMOKE)별로 따로 세고, 그 단계가 통과하면 기록을 지웁니다. 2회는 TDD의 정상 흐름이라 알리지 않습니다(`LOOP_GUARD_THRESHOLD`로 조정).
  - "같은 원인"은 오류 줄에서 경로·줄 번호·숫자·UUID를 정규화한 서명으로 판단합니다. `FAILURE: Build failed`처럼 매번 같은 요약 줄은 서명에서 빼고, 실패 순서만 바뀐 경우는 같은 원인으로 봅니다.
  - `.harness/metrics/loop-<단계>`에 `<해시> <횟수>`만 저장합니다(로그 원문 없음). 외부 호출이 없어 `DECIDER_PROVIDER="none"`에서도 동작합니다.
- 비운 단계는 `미설정`으로 표시하고 통과합니다(`scripts/test.sh` 단독 호출은 `TEST_CMD` 없으면 실패).
- 커스텀 린트·경계 규칙은 오류 메시지에 **금지 이유 + 대안 API/모듈**을 함께 적어 에이전트가 바로 고치게 합니다.
- **`.githooks/pre-commit`**: 비밀 파일(`.env`·`*.pem`)·키 패턴·시크릿 파일 실제 값을 커밋 전에 차단합니다(fail-closed). 허용 패턴(`MD_ALLOW_RE`) 밖의 새 `.md`는 경고만, `PRECOMMIT_LINT=1`이면 `check.sh --lint` 실패 시 차단합니다.

## 런타임 검증
`scripts/verify.sh`가 진입점입니다.
- `VERIFY_CMD` 있음 → 실행 후 `.harness/verify/<시각>-<PID>/summary.md` 생성(CLI·인프라·데이터 등). 시크릿 미주입.
- `VERIFY_CMD` 없고 `START_CMD` 있음 → `scripts/smoke.sh`로 전환해 앱을 전용 포트로 띄우고 `scripts/smoke.d/*.sh` 실행 후 자동 종료(`.harness/smoke/latest/summary.md`).
- 둘 다 없음 → `검증 미설정`(exit 2)으로 생략.
- `VERIFY_CMD`·`START_CMD`·`BUILD_CMD`·`LIVE_TEST_CMD`는 보안상 `harness.conf` 값만 읽습니다(빌드 생략은 `smoke.sh --no-build`).

## 멀티 스택
모노레포에서는 `.harness/stacks.conf`에 스택별 명령을 적고 `harness.conf`에서 `scripts/stack-run.sh`를 연결합니다. `install.sh`가 하위 폴더 스택을 감지하면 이 내용을 만들어 보여 주고, 확인하거나 `--write-stacks`를 주면 파일 생성과 연결까지 합니다. 완성 예시는 [`examples/monorepo/`](./examples/monorepo/)에 있습니다.
```text
# .harness/stacks.conf — <디렉터리>|<lint|arch|test>|<명령>
backend|lint|./gradlew -p backend checkstyleMain --console=plain
backend|test|./gradlew -p backend test --console=plain
web|lint|npm --prefix web run lint
web|test|npm --prefix web test -- --reporter=junit --outputFile=../reports/junit-web.xml
```
```bash
# harness.conf
LINT_CMD="scripts/stack-run.sh lint"; ARCH_CHECK_CMD="scripts/stack-run.sh arch"
TEST_CMD="scripts/stack-run.sh test"; TEST_REPORTS="reports/junit-*.xml"
```
- **변경된 스택만** 실행하고, 문서만 바뀌면 스킵합니다. 작업 트리가 깨끗하거나(PR 전) 스택 밖 공용 파일이 바뀌면 안전하게 전체 실행합니다.

## 도메인 팩
코어만으로 모든 프로젝트가 동작하며, 필요한 도메인 팩만 `--pack <이름>`으로 추가합니다.

| 팩 | 넣는 파일 | 용도 |
|---|---|---|
| `ui` | `docs/design-system.md`, `scripts/smoke.d/10-ui-visual.sh`, `.harness/templates/ui-review.md` | 데스크톱·모바일 스크린샷 + 콘솔 오류·5xx 0건 단언(Playwright / `UI_DRIVER_CMD`) |
| `infra` | `docs/design-infra.md`, `.claude/settings.infra.example.json`, `harness.conf.infra.example` | 읽기 전용 검사 + `terraform plan` 검증, IaC `GATE_PRIV_RE` 예시 |
| `cli` | `scripts/verify-cli.sh`, `harness.conf.cli.example` | 임시 디렉터리 사례별 종료 코드·stdout·stderr 스냅샷 검증 |

<details>
<summary>도메인 팩 상세 주의사항</summary>

- **UI 시각 검수**: 메인 세션이 `.harness/smoke/<실행 폴더>/*.png`를 직접 보거나 `scripts/dispatch.sh task UIREV ".harness/templates/ui-review.md를 읽고 따른다. 이미지: <절대경로>/*.png"`로 넘깁니다(`latest` 링크·`cookies.txt` 금지).
- **UI 분리형 모노레포**: `smoke.sh`는 `START_CMD` 하나만 띄우므로 프론트·백엔드 통합 기동 스크립트를 연결합니다.
- **인프라 deny 목록**: Claude Code 보조 장치일 뿐이므로 **1차 경계는 에이전트 환경에 읽기 전용 자격증명만 두는 것**입니다.

</details>

## 교정 승격 루프
Lauren Tan의 Poteto Pyramid를 참고해, 반복되는 에이전트 실수는 문서 문장 대신 **구조(API·타입) → 정적 분석(린트·경계 검사·테스트) → 런타임 검증 → 문서 → 사람 리뷰** 순으로 막습니다.
1. 리뷰어가 기계화 가능한 위반에 `[PROMOTE-TO-LINT]` 태그를 붙이고, `review-status.sh`가 `(승격 후보 N)`을 표시합니다.
2. 태스크 5개마다 `NEXT.md`의 `LESSON` 보조 작업으로 모아 `LINT_CMD`·`ARCH_CHECK_CMD` 규칙이나 코드 구조로 승격하고, 기존 우회 코드도 함께 청소합니다.

## 모델 슬롯
`.harness/models.env`(팀 기본, 커밋) → `.harness/models.local.env`(개인, gitignore) → 환경변수 순으로 적용합니다.  
형식은 `"<provider>/<model>[:<thinking>]"`이며 `default`는 각 CLI의 기본(구독) 모델을 씁니다.
```bash
# .harness/models.local.env 예시 — Codex를 메인으로 쓰는 경우
MAIN_VENDOR="codex"                  # claude | codex | antigravity
ROLE_REVIEW="claude/default:medium"  # 메인과 다른 벤더로 교차 리뷰
```
- `ROLE_REVIEW`가 `MAIN_VENDOR`와 같은 벤더면 `ROLE_REVIEW_FALLBACK`으로 자동 전환합니다.
- 300줄 이하 diff는 프롬프트에 인라인 첨부, 40줄 이하는 thinking을 `low`로 낮춥니다. `DRY_RUN=1`로 미리 볼 수 있습니다.
- 300줄 또는 32KB(`DISPATCH_INLINE_MAX`·`DISPATCH_INLINE_BYTES`, 32KB ≈ 8~10K 토큰)를 넘는 diff는 **핵심 파일만 골라** 32KB 안에 첨부합니다(리뷰어가 `git diff`를 여러 번 부르는 왕복을 줄입니다).
  - 순서: ① 권한·보안·계약 파일(`PRIV_RE`·`CONTRACT_RE`) → ② 나머지 소스 → ③ 테스트(예산이 남을 때만). 문서·CI·스냅샷·바이너리는 첨부하지 않습니다. 같은 순위 안에서는 경로순이고, 예산에 안 맞는 파일은 건너뛰고 다음 파일을 넣습니다.
  - 첨부하지 못한 파일은 `(+추가 / -삭제)`와 함께 나열하고 "직접 확인할 것"을 안내합니다. 삭제가 많은 테스트 파일(테스트 약화 의심) → 소스 → 나머지 테스트 → 문서·CI 순이고, 최대 `DISPATCH_UNLISTED_MAX`(40)개까지 적습니다.
  - **계측**: 리뷰를 띄울 때마다 첨부 방식(`full`·`selective`·`none`)·첨부 바이트·미첨부 수를 `.harness/metrics/dispatch.jsonl`에 남기고, 기본 `cli` 어댑터는 jq가 있으면 리뷰어의 턴·도구 호출·`git diff` 호출·토큰을 `reviewer-usage.jsonl`에 남깁니다(claude `--output-format stream-json`, codex `--json`, agy `stream-json`. paseo는 `review-status.sh --done` 때 `paseo logs`로 도구·`git diff` 호출 수만 — 토큰 합계는 주지 않음). `REVIEW_USAGE=0`이면 남기지 않습니다. `scripts/metrics.sh` 6절이 **슬롯(리뷰어)별로 나눠** 첨부 방식을 비교하므로, 예산(`DISPATCH_INLINE_BYTES`)을 바꿔 가며 실제 효과를 확인할 수 있습니다. 의사결정 레이어 없이도 동작합니다.
  - **공유**: `scripts/metrics.sh --share`는 리뷰 ID를 뺀 리포트에 환경 한 줄(OS·bash·오케스트레이터·의사결정 레이어)을 붙여 ```` ```text ```` 블록으로 출력합니다. 저장소 이름·경로·커밋 SHA·시크릿은 나오지 않고 네트워크도 쓰지 않습니다. 출력을 확인한 뒤 이슈 템플릿 "실측 지표 공유"에 붙이면 됩니다(`CONTRIBUTING.md` "실측 제보"). `.jsonl` 원본은 경로·SHA가 들어 있어 올리지 않습니다.
  - 실측(대형 커밋이 많은 프로젝트, 194커밋 중 91건이 16KB 상한 초과): 프로덕션 변경 줄 커버리지 중앙값이 16KB에서 40.7%, 32KB에서 100%(평균 79.6%)였습니다. 미첨부 파일은 어차피 리뷰어가 따로 읽어야 하고, 도구 호출마다 대화 전체가 다시 입력되므로 처음에 첨부하는 편이 대개 싸서 기본값을 32KB로 둡니다.

## 오케스트레이터 어댑터 (`ORCH_BACKEND`)
기본값 `cli`는 외부 도구 없이 벤더 CLI를 **읽기 전용 백그라운드 프로세스**로 띄웁니다(전체 권한·bypass 모드 금지).
- `claude/<model>`: `claude -p --permission-mode dontAsk --tools Read,Grep,Glob,Bash` (Read·Grep·Glob·git 조회만 허용)
  - 리뷰어가 쓰지 않는 사용자 전역 스킬·슬래시 커맨드·MCP 서버를 싣지 않습니다(`--disable-slash-commands --strict-mcp-config --mcp-config '{"mcpServers":{}}' --no-session-persistence --no-chrome`). 프로젝트 `CLAUDE.md`·`.claude/settings.json`(deny)은 그대로 읽습니다.
  - 실측(v4.3, 리뷰 3건): 스킬 목록이 2번째 호출부터 매 턴 ~11.6만 토큰을 더하던 것이 빠져 입력 -80%, 비용 -76%, 판정·MAJOR 수 유지. **절감 폭은 사용자의 전역 스킬·MCP·플러그인 설정 크기에 비례합니다.**
- `codex/<model>`: `codex exec --sandbox read-only --output-last-message <ID>.md.tmp`
- `antigravity/<model>`(별칭 `agy/<model>`): `agy --mode plan --sandbox` + `--settings`로 읽기 명령(`git diff/log/show`·`grep`·`ls`·`cat`·`head`·`tail`·`wc`)만 허용(agy는 거부를 당하면 빈 응답으로 끝나므로 리뷰에 필요한 읽기 명령을 함께 허용하고, 프롬프트에 쓸 수 있는 수단(허용 명령·내장 읽기 도구)을 적으며, 그래도 거부 뒤 판정 없이 끝나면 같은 대화로 1회 재요청), 프롬프트는 `--input-format stream-json`으로 표준 입력에 넘깁니다(jq 필요). plan 모드여야 작업 폴더 쓰기·목록 밖 명령이 비대화형에서 거부됩니다(기본 모드는 실행되므로 쓰지 않습니다). 모델이 claude·gpt면 교차 검증 벤더도 그쪽으로 봅니다.
- `gemini/<model>`: Gemini CLI가 deprecated되어 **지원 종료**했습니다. `antigravity/<model>`로 바꿉니다(`MAIN_VENDOR="gemini"`는 `antigravity`로 간주).
- **git 보호막**: git 읽기 명령에도 쓰기·명령 실행 옵션이 있어(`diff/log/show --output=<경로>`, `grep -O<명령>`·`--open-files-in-pager`), 실행기가 리뷰어 CLI의 PATH 맨 앞에 이를 거부하는 `git` 래퍼를 둡니다. git이 받아 주는 긴 옵션 축약(`--op=…`)과 짧은 옵션 묶음(`-nO…`)까지 막습니다(agy `--sandbox`는 작업 폴더 밖 쓰기를 막지 못했다 — 실측. claude는 CLI가 스스로 거부했다).
- 프롬프트는 권한 600 임시 파일 → stdin으로 전달하며, 정상 종료 + `판정:` 줄이 있을 때만 `<ID>.md`로 저장합니다. 새 도구는 `scripts/orch.d/<이름>.sh`에 함수 6개(`scripts/orch.sh` 주석)만 구현하면 됩니다. 사용량 기록은 선택 함수 `orch_usage`로 붙입니다(paseo 구현).

## 보안
비밀 값은 **저장소 밖 파일 하나**(`../.secrets/<repo>.env`, 폴더 700 / 파일 600)에만 두고, 저장소에는 값이 빈 `.env.example`만 커밋합니다.

| 방어층 | 장치 | 막는 것 |
|---|---|---|
| 0. 위치 격리 | `../.secrets/`, `init-secrets.sh`, `pull-secrets.sh` | 워크스페이스·Git·리뷰 worktree 안에 시크릿 자체가 없음 |
| 1. 도구 차단 | `.claude/settings.json` `deny` | 시크릿 파일 Read/Edit, `--no-verify`·`git add -f` 우회 |
| 2. 프로세스 주입 | `run-local.sh`, `test.sh --live`, `smoke.sh`, `probe.sh` | 실행 프로세스에만 주입(에이전트 화면·메인 쉘 미노출) |
| 3. 커밋 훅 | `.githooks/pre-commit` | `.env`·`*.pem`, 키 패턴, 시크릿 실제 값 커밋 차단 |
| 4. 점검 | `scripts/env-check.sh` | 권한 위반, 과거 커밋 유출, 양식 불일치 |

<details>
<summary>보안 경계 한계 · 업데이트 · 프로젝트에 복사되는 파일 상세</summary>

- **보안 한계**: 1층은 실수 방지용(간접 읽기 미차단)이므로 0층 격리가 기본입니다. 기존 `.claude/settings.json`이 있으면 `deny` 항목을 직접 합치세요. `smoke.d/`와 `harness.conf` 변경은 `gate-commit.sh`가 `high`로 분류합니다.
- **업데이트 (`install.sh . --update`)**: 키트 소유 파일(`scripts/` 중 `smoke.d/` 제외, `.githooks/`, `.harness/HARNESS.md`, 기본 템플릿 4개)만 `.bak` 백업 후 갱신하고, 사용자 파일(`AGENTS.md`·`harness.conf`·`NEXT.md`·`models.env`·`.claude/settings.json`·`.env.example`·`smoke.d/`)은 건드리지 않습니다.
- **커밋할 파일**: `AGENTS.md`·`CLAUDE.md`·`harness.conf`·`.harness/models.env`·`.harness/templates/`·`.env.example`·`.githooks/` (리뷰어가 worktree에서 읽음). 상시 로드 문서(`AGENTS.md` + `HARNESS.md`)는 111줄 / 10,785B 이하 유지.

</details>

---

# 고급 옵션 (선택)

기본 설치에는 전혀 필요 없습니다. 팀·장기 프로젝트에서 필요할 때만 펼쳐서 사용하세요.

## 의사결정 레이어
기본값(`DECIDER_PROVIDER="none"`)에서는 외부 호출·`jq` 없이 로컬 규칙으로만 동작합니다.  
`scripts/gate-commit.sh <A..B>` + `dispatch.sh review --auto`(또는 `AUTO_ROUTE=1`)로 커밋별 리뷰 강도·참고 절(`AGENTS.md 0절`)을 자동 결정합니다.

<details>
<summary>로컬 규칙 · TypeSafe Jev 연동 · 모드(shadow / escalate / enforce) · 레닥션 상세</summary>

- **로컬 규칙(`none`)**: `scripts/`·`.harness/`·`.githooks/`·`harness.conf`·인증/보안 → `high` / 문서(`docs/` 이미지·PDF 포함)만 → `skip` / 주석만·40줄 이하 → `low` / 그 외 → `medium` / 계약 파일 → 최소 `medium` / 테스트·CI만 변경 → 스모크 생략(`GATE_TEST_RE`로 조정).
- **TypeSafe Jev 연동(`jev`)**: "판단은 Jev, 결정은 코드" — `scripts/gate-questions.json`의 관찰 질문 6개(실행 동작·인증/권한·공유 상태·외부 계약·예외 처리·입력 검증)만 묻고, `gate-commit.sh` 진리표가 강도를 정합니다. 테스트·CI 파일은 발췌에서 빼고, 테스트·CI만 바뀌었거나 발췌가 비면 묻지 않습니다.
  ```bash
  # .harness/models.local.env
  DECIDER_PROVIDER="jev"
  DECIDER_BASE_URL="https://api.typesafe.ai/v1/systemone"   # 직접 API (검증됨: 2026-11-30 · jev-1.14.0 · ~0.2초)
  DECIDER_MODEL=""                                          # 비우면 jev-latest
  ```
  시크릿 파일에 `DECIDER_API_KEY=<TypeSafe API 키>`를 넣고 `scripts/decide.sh --probe`로 확인합니다. (Vercel·ngrok·OpenRouter 게이트웨이는 해당 URL 사용, 미검증. `custom`은 범용 엔드포인트용.)
- **모드(`DECIDER_MODE`)**:
  - `shadow`(기본): 기록만, 실제 실행은 규칙대로
  - `escalate`(**장기 권장 운영 모드**): 상향·계약만 반영, 하향·스모크 생략은 기록만(작은 고위험 커밋 포착, 리뷰어 토큰 소폭 증가). shadow로 기록을 조금 모은 뒤 여기로 옮겨 계속 쓰는 것을 권장합니다.
  - `enforce`: 하향·스모크 생략까지 반영. 아래를 **모두** `scripts/metrics.sh`로 확인한 뒤에만 전환합니다.
    - 현재 모델·질문 버전에서 하향 제안 **5건 이상**이 리뷰 완료되었고 그중 BLOCKER·MAJOR **0건**(3절) + 하향 커밋 표본을 사람이 직접 확인
    - 폴백률 **5% 미만**(1절), 지연 p95 ≤ `DECIDER_TIMEOUT_SEC / 2`(1절)
    - 하향 제안은 드뭅니다(공개 저장소 194커밋 실측 약 1~1.5%). 5건이 모이려면 **약 330~500커밋**이 필요하고, 모델·질문 버전이 바뀌면 처음부터 다시 셉니다. 그 전까지는 `escalate`로 운영합니다.
- **관측**: `review-status.sh --done`이 `reviews.jsonl`에 결과를 남기고, `scripts/metrics.sh`가 ID로 대조해 하향 안전성·승격 효과·질문별 애매 비율을 보여 줍니다. (공개 저장소 194커밋 실측: 승격 약 20%, 하향 약 1%.)
  - **질문 버전**: `gate-questions.json`의 `version`이 기록마다 `questions_version`으로 남습니다(없던 옛 기록은 1). 모델 버전처럼 바뀌면 `!! 질문 버전 변경 감지`로 알리고 2~5절은 **현재 모델 + 현재 질문 버전** 기록만 집계합니다. 질문 문구를 고치면 `version`을 올리세요(그 시점부터 2~5절 누적치가 다시 쌓입니다).
- **레닥션·보존·폴백**: 전송 전 모든 문자열에서 시크릿 값(8자 이상)·`DECIDER_API_KEY`·`REDACT_RE`를 `[REDACTED]`로 치환하고 사후 검사합니다(실패 시 전송 중단·규칙 폴백). TypeSafe는 고객 요청으로 학습하지 않지만 ZDR은 엔터프라이즈 전용입니다([Legal](https://docs.typesafe.ai/legal.md)). 비용은 입력 `$0.042/Mtok`·출력 무료(2026-11 기준). 타임아웃·오류 시 규칙 폴백(`--fail-closed`면 exit 1).

</details>

<details>
<summary>paseo 오케스트레이터 · OS 샌드박스 · TokenEconomizer</summary>

- **`paseo` 오케스트레이터**: `.harness/models.local.env`에 `ORCH_BACKEND="paseo"` 설정. 에이전트가 결과 파일을 직접 쓰고 권한 대기(`perm`) 상태가 보입니다. 기본 모드: `claude`·`antigravity`=`auto`, `codex`=`auto-review`.
- **OS 샌드박스 (Claude Code, macOS)**: `.claude/settings.json`에 `sandbox.enabled: true`, `filesystem.denyRead: ["../.secrets", "./.env"]`, `excludedCommands`에 `scripts/test.sh --live`, `smoke.sh`, `verify.sh`, `probe.sh`, `run-local.sh` 등록(`allowUnsandboxedCommands: false`).
- **`TokenEconomizer`**: 같은 저장소에서 5세션 이상 반복하는 장기 프로젝트에서만 `Tool pruning`·`Failure-loop guard` 위주로 사용하세요.

</details>

---

## 참고 자료

- Lauren Tan (`@poteto`), [All Code Is Slop (Except Mine)](https://www.youtube.com/watch?v=O_zcc6Xl12g) ([AI Engineer Talk Page](https://ai.engineer/talks/O_zcc6Xl12g-all-code-is-slop-except-mine)) — Poteto Pyramid, 교정 승격 루프, 주석 정리
- [`cursor/plugins` `pstack`](https://github.com/cursor/plugins/tree/main/pstack) — 선택 외부 스킬(검증·교정 승격) — [D. 외부 스킬과 함께 쓰기](#d-외부-스킬과-함께-쓰기-맷-포콕-skills--pstack)
- [`mattpocock/skills`](https://github.com/mattpocock/skills) — 선택 외부 스킬(설계·명세·태스크 분해)
- [TypeSafe AI (System One / Jev)](https://docs.typesafe.ai/) — 선택 의사결정 레이어 API 규격
