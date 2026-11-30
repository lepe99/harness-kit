# harness-kit

> **Claude Code · Codex · Gemini CLI로 실제 프로젝트를 개발할 때 쓰는 경량 운영 하네스**  
> 버전 **v4.1.1** (2026-11-30) · [`CHANGELOG.md`](./CHANGELOG.md) · [`CONTRIBUTING.md`](./CONTRIBUTING.md) · [MIT](./LICENSE)

별도 서버나 프레임워크 없이, **짧은 규칙 파일(111줄)과 쉘 스크립트**를 프로젝트에 복사해 바로 씁니다.

| AI 코딩에서 자주 생기는 문제 | `harness-kit`의 해결 |
|---|---|
| 규칙 문서가 길어져 매 턴 토큰이 폭증 | 상시 로드 규칙을 **111줄**(`AGENTS.md` + `.harness/HARNESS.md`)로 고정 |
| 테스트·린트를 건너뛰거나 긴 로그로 컨텍스트 오염 | **0토큰 게이트**(`scripts/check.sh`)로 린트·경계·테스트 1줄 요약 강제 |
| 같은 모델이 자기 코드를 리뷰해 버그 누락 | 커밋 직후 **다른 벤더 CLI가 별도 worktree에서 비동기 리뷰** (메인은 안 기다림) |
| `.env` 유출 · 같은 실수 반복 | 비밀은 **저장소 밖 파일 하나**(`../.secrets/`), 반복 실수는 **린트 규칙으로 승격** |

---

## 어떤 프로젝트에 쓸 수 있나요?

**Git을 쓰는 모든 개발 프로젝트(언어·프레임워크 무관)에서 쓸 수 있습니다.**  
핵심 동작은 `harness.conf`에 적힌 내 프로젝트의 린트·테스트·실행 명령을 대신 돌려 주는 것이라 언어 제한이 없습니다.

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
| **모노레포 (스택 2곳 이상)** | 하위 폴더 2곳 이상에서 위 스택 감지 | `.harness/stacks.conf` 내용을 보여 주고, 확인하면(또는 `--write-stacks`) 파일 생성 + `harness.conf` 연결 |
| **그 외 언어 (C++ · Ruby 등) / 빈 폴더** | 미감지 | 빈 `harness.conf`로 설치 → 명령만 직접 적으면 동일하게 동작 |

> 굳이 안 써도 되는 경우: 테스트·PR 없이 한두 번 질문하고 끝나는 1회성 스크립트.

---

## 설치

**필요 환경**: macOS(기본 Bash 3.2) · Linux · Windows(WSL) / `git`, `bash`, `curl`, `rsync`
*(외부 오케스트레이터 · API 키 · `jq` 없이 코어 전체가 바로 동작합니다.)*

```bash
# 키트는 프로젝트 밖 한 곳(~/.cache/harness-kit)에 받아 둔다. 두 번째부터는 최신으로 갱신만 한다
git clone --depth 1 https://github.com/lepe99/harness-kit.git ~/.cache/harness-kit 2>/dev/null \
  || git -C ~/.cache/harness-kit pull --ff-only
cd <내_프로젝트> && ~/.cache/harness-kit/install.sh .
```

- **프로젝트 안에는 키트 폴더가 남지 않습니다.** 키트를 한 곳에 두는 이유는 두 가지입니다.
  - 기존 파일과 합칠 때 키트 양식(`~/.cache/harness-kit/AGENTS.md` 등)을 볼 수 있습니다.
  - 업데이트·팩 추가를 같은 명령으로 할 수 있습니다.
- **기존 파일을 덮어쓰지 않습니다**: 이미 있는 `AGENTS.md`·`harness.conf`·`.env.example`·`.claude/settings.json`·기존 Git 훅(`.husky`·`.git/hooks/`)은 그대로 두고 합칠 방법만 안내합니다.
- **미리 보기 / 도메인 팩 / 업데이트** (업데이트도 위 `git clone … || git pull` 줄을 먼저 실행해 키트를 최신으로 만든 뒤):
  ```bash
  ~/.cache/harness-kit/install.sh . --dry-run                 # 파일 변경 없이 예정 작업만 확인
  ~/.cache/harness-kit/install.sh . --pack ui --pack cli      # 도메인 팩 추가 (ui | infra | cli)
  ~/.cache/harness-kit/install.sh . --update                  # 키트 스크립트·템플릿만 안전 갱신
  ```
- 다른 위치에 클론해도 됩니다(`<클론 경로>/install.sh <프로젝트>`). 프로젝트 안에 클론했다면 설치 후 그 폴더를 지우거나 `.gitignore`에 넣으세요.

### 설치 후 초기 세팅 — AI에게 맡기기
설치한 프로젝트에서 평소 쓰는 에이전트(Claude Code · Codex · Gemini CLI)를 열고 아래를 그대로 붙여 넣습니다.

```text
harness-kit 초기 세팅을 해 줘.
1) 빌드 파일과 폴더 구조를 보고 harness.conf 명령(모노레포면 .harness/stacks.conf)을 맞춘 뒤 scripts/check.sh로 확인해.
2) AGENTS.md의 <...>는 저장소에서 확인되는 것만 채우고, 확인할 수 없는 것(명세 경로·보안 정책 등)은 그대로 두고 나에게 질문 목록으로 줘.
3) AGENTS.md는 150줄 이내로 유지하고 .env·시크릿 파일은 열지 마.
4) 기존 AGENTS.md·CLAUDE.md가 있었다면 내용은 유지하고 ~/.cache/harness-kit/AGENTS.md 양식의 필요한 절과 하네스 연결만 합쳐.
5) 끝나면 scripts/doctor.sh 결과를 요약해 줘.
```

- 직접 채워도 됩니다. 손댈 파일은 두 개입니다.
  1. **`AGENTS.md`**: `<...>` 자리(프로젝트 경로·구조 규칙·보안 규칙)를 채웁니다. 어느 정도 밀도로 쓰는지는 [`examples/`](./examples/)의 완성 예시를 봅니다.
  2. **`harness.conf`**: 자동 감지된 테스트·린트 명령이 맞는지 확인합니다(비워 둬도 `scripts/check.sh`는 `미설정` 표시와 함께 통과).
- 세팅 상태는 `scripts/doctor.sh`로 한 번에 확인합니다(읽기 전용, 값 출력 없음).

그다음 첫 커밋을 하고 평소 쓰는 AI 에이전트를 열면 끝입니다.
```bash
scripts/doctor.sh
scripts/check.sh
git add -A && git commit -m "chore: harness-kit 설치"
```
- **Claude Code**는 `CLAUDE.md`, **Gemini CLI**는 `GEMINI.md`, **Codex**는 `AGENTS.md`를 통해 하네스 규칙을 자동으로 읽습니다.

---

## 어떻게 쓰나요?

### 매일 반복하는 작업 흐름

```mermaid
flowchart LR
  M["메인 세션 1개<br/>Claude · Codex · Gemini"] -->|구현| C["scripts/check.sh<br/>린트·경계·테스트 (0토큰)"]
  C -->|PASS| H["pre-commit 훅<br/>비밀 검사"]
  H --> K[("git commit")]
  K -->|"선택: dispatch.sh review"| R["다른 벤더 CLI<br/>비동기 · 읽기 전용 리뷰"]
  K -.->|"기다리지 않고 다음 태스크"| M
  R --> S["scripts/review-status.sh<br/>BLOCKER·MAJOR 요약"]
  S -->|"반복 실수"| L["린트·경계 규칙 승격"]
  L --> C
```

1. **할 일 적기**: `.harness/NEXT.md`에 브랜치와 태스크 목록을 적습니다.
2. **구현 → 검사 → 커밋**: 메인 세션 하나가 태스크를 구현하고, 커밋 전마다 `scripts/check.sh`를 통과시킨 뒤 커밋합니다(`.githooks/pre-commit`이 시크릿 유출을 자동 차단).
3. **(선택) 비동기 교차 리뷰**: 커밋 직후 `scripts/dispatch.sh review T01 HEAD~1..HEAD`를 띄우고 **기다리지 않고 바로 다음 태스크로 넘어갑니다.** 태스크 사이에만 `scripts/review-status.sh`로 `BLOCKER`·`MAJOR`만 확인하고, 끝나면 `--done T01`로 정리합니다.
4. **PR 마무리**: `scripts/check.sh` → `scripts/verify.sh`(런타임 증거) → `scripts/env-check.sh`(보안 점검) 통과 후 `.harness/templates/pr.md` 순서대로 PR을 씁니다.

### 필요한 기능만 골라 켜기

처음부터 다 설정할 필요 없습니다. 아래 3가지는 프로젝트에 필요할 때만 켜세요.

| 필요할 때 | 하는 일 |
|---|---|
| **API 키 · DB 비번을 쓸 때** (시크릿 격리) | `.env.example`에 `API_KEY=`(빈 값) 추가 → `scripts/init-secrets.sh`로 저장소 밖 `../.secrets/<repo>.env` 생성 → 값 직접 입력 → `scripts/env-check.sh` 확인. 실행은 `scripts/run-local.sh <명령>` |
| **다른 AI로 교차 리뷰할 때** (`codex`·`claude`·`gemini` 중 2개 이상 보유) | 기본은 메인 `claude` + 리뷰 `codex/default`. 다른 조합이면 `.harness/models.local.env`에 슬롯 지정([모델 슬롯](#모델-슬롯)) → 커밋 후 `scripts/dispatch.sh review` + `scripts/review-status.sh` |
| **웹 스모크 · CLI 검증 · 모노레포일 때** | `harness.conf`에 `VERIFY_CMD` 또는 `START_CMD` 설정 후 `scripts/verify.sh`. 모노레포는 `.harness/stacks.conf`([멀티 스택](#멀티-스택)), 도메인별 템플릿은 `--pack ui\|infra\|cli`([도메인 팩](#도메인-팩)) |

---

## 핵심 명령어

### 매일 쓰는 4개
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
반복되는 에이전트 실수는 문서 문장 대신 **구조(API·타입) → 린트·경계 검사 → 테스트 → 문서** 순으로 막습니다.
1. 리뷰어가 기계화 가능한 위반에 `[PROMOTE-TO-LINT]` 태그를 붙이고, `review-status.sh`가 `(승격 후보 N)`을 표시합니다.
2. 태스크 5개마다 `NEXT.md`의 `LESSON` 보조 작업으로 모아 `LINT_CMD`·`ARCH_CHECK_CMD` 규칙이나 코드 구조로 승격하고, 기존 우회 코드도 함께 청소합니다.

## 모델 슬롯
`.harness/models.env`(팀 기본, 커밋) → `.harness/models.local.env`(개인, gitignore) → 환경변수 순으로 적용합니다.  
형식은 `"<provider>/<model>[:<thinking>]"`이며 `default`는 각 CLI의 기본(구독) 모델을 씁니다.
```bash
# .harness/models.local.env 예시 — Codex를 메인으로 쓰는 경우
MAIN_VENDOR="codex"                  # claude | codex | gemini
ROLE_REVIEW="claude/default:medium"  # 메인과 다른 벤더로 교차 리뷰
```
- `ROLE_REVIEW`가 `MAIN_VENDOR`와 같은 벤더면 `ROLE_REVIEW_FALLBACK`으로 자동 전환합니다.
- 300줄 이하 diff는 프롬프트에 인라인 첨부, 40줄 이하는 thinking을 `low`로 낮춥니다. `DRY_RUN=1`로 미리 볼 수 있습니다.

## 오케스트레이터 어댑터 (`ORCH_BACKEND`)
기본값 `cli`는 외부 도구 없이 벤더 CLI를 **읽기 전용 백그라운드 프로세스**로 띄웁니다(전체 권한·bypass 모드 금지).
- `claude/<model>`: `claude -p --permission-mode dontAsk --tools Read,Grep,Glob,Bash` (Read·Grep·Glob·git 조회만 허용)
- `codex/<model>`: `codex exec --sandbox read-only --output-last-message <ID>.md.tmp`
- `gemini/<model>`: `gemini -p --approval-mode default` (**실험적**)
- 프롬프트는 권한 600 임시 파일 → stdin으로 전달하며, 정상 종료 + `판정:` 줄이 있을 때만 `<ID>.md`로 저장합니다. 새 도구는 `scripts/orch.d/<이름>.sh`에 함수 6개(`scripts/orch.sh` 주석)만 구현하면 됩니다.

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
<summary>보안 경계 한계 및 업데이트 · 파일 구성 상세</summary>

- **보안 한계**: 1층은 실수 방지용(간접 읽기 미차단)이므로 0층 격리가 기본입니다. 기존 `.claude/settings.json`이 있으면 `deny` 항목을 직접 합치세요. `smoke.d/`와 `harness.conf` 변경은 `gate-commit.sh`가 `high`로 분류합니다.
- **업데이트 (`install.sh <프로젝트> --update`)**: 키트 소유 파일(`scripts/` 중 `smoke.d/` 제외, `.githooks/`, `.harness/HARNESS.md`, 기본 템플릿 4개)만 `.bak` 백업 후 갱신하고, 사용자 파일(`AGENTS.md`·`harness.conf`·`NEXT.md`·`models.env`·`.claude/settings.json`·`.env.example`·`smoke.d/`)은 건드리지 않습니다.
- **커밋할 파일**: `AGENTS.md`·`CLAUDE.md`·`GEMINI.md`·`harness.conf`·`.harness/models.env`·`.harness/templates/`·`.env.example`·`.githooks/` (리뷰어가 worktree에서 읽음). 상시 로드 문서(`AGENTS.md` + `HARNESS.md`)는 111줄 / 10,785B 이하 유지.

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
  - `escalate`(권장 운영): 상향·계약만 반영, 하향·스모크 생략은 기록만(작은 고위험 커밋 포착, 리뷰어 토큰 소폭 증가)
  - `enforce`: 하향·스모크 생략까지 반영(현재 모델 버전 기준 하향 제안 15건+ BLOCKER·MAJOR 0건 & 지연 p95 ≤ `DECIDER_TIMEOUT_SEC / 2` 확인 후 전환)
- **관측**: `review-status.sh --done`이 `reviews.jsonl`에 결과를 남기고, `scripts/metrics.sh`가 ID로 대조해 하향 안전성·승격 효과·질문별 애매 비율을 보여 줍니다. (공개 저장소 194커밋 실측: 승격 약 20%, 하향 약 1%.)
- **레닥션·보존·폴백**: 전송 전 모든 문자열에서 시크릿 값(8자 이상)·`DECIDER_API_KEY`·`REDACT_RE`를 `[REDACTED]`로 치환하고 사후 검사합니다(실패 시 전송 중단·규칙 폴백). TypeSafe는 고객 요청으로 학습하지 않지만 ZDR은 엔터프라이즈 전용입니다([Legal](https://docs.typesafe.ai/legal.md)). 비용은 입력 `$0.042/Mtok`·출력 무료(2026-11 기준). 타임아웃·오류 시 규칙 폴백(`--fail-closed`면 exit 1).

</details>

<details>
<summary>paseo 오케스트레이터 · OS 샌드박스 · 외부 스킬 · TokenEconomizer</summary>

- **`paseo` 오케스트레이터**: `.harness/models.local.env`에 `ORCH_BACKEND="paseo"` 설정. 에이전트가 결과 파일을 직접 쓰고 권한 대기(`perm`) 상태가 보입니다. 기본 모드: `claude`·`antigravity`=`auto`, `codex`=`auto-review`.
- **OS 샌드박스 (Claude Code, macOS)**: `.claude/settings.json`에 `sandbox.enabled: true`, `filesystem.denyRead: ["../.secrets", "./.env"]`, `excludedCommands`에 `scripts/test.sh --live`, `smoke.sh`, `verify.sh`, `probe.sh`, `run-local.sh` 등록(`allowUnsandboxedCommands: false`).
- **외부 스킬(선택)**: 키트 단독으로 100% 동작합니다. 함께 쓰려면 개인 전역(`~/.agents/skills/`)에 필요한 것만 선별 설치하세요(설계 `grill-me`·`domain-modeling`·`codebase-design`, 검증 `create-verification-skill`, 정리 `no-comments`). `pstack`의 `poteto-mode`·`swarm`·`setup-pstack`은 오케스트레이션이 충돌하므로 설치하지 않습니다.
- **`TokenEconomizer`**: 같은 저장소에서 5세션 이상 반복하는 장기 프로젝트에서만 `Tool pruning`·`Failure-loop guard` 위주로 사용하세요.

</details>
