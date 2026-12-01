# harness-kit

> **Claude Code · Codex · Antigravity CLI(agy)로 실제 프로젝트를 개발할 때 쓰는 경량 운영 하네스**  
> 버전 **v4.4.2** (2026-12-01) · [`CHANGELOG.md`](./CHANGELOG.md) · [`CONTRIBUTING.md`](./CONTRIBUTING.md) · [`examples/`](./examples/) · [`guides/`](./guides/) · [MIT](./LICENSE)

별도 서버나 프레임워크 없이, **짧은 규칙 파일(111줄)과 쉘 스크립트**만 프로젝트에 복사해 바로 씁니다.

- **토큰 절약** — 상시 로드 규칙은 111줄로 유지하고, 린트·테스트는 LLM 토큰을 쓰지 않는 쉘 스크립트(`check.sh`)가 돌려 핵심 1~15줄만 에이전트에게 넘깁니다.
- **시크릿 격리** — 비밀 값은 저장소 밖 파일 하나에만 두고 도구 차단·프로세스 주입·커밋 훅·점검으로 5중 방어합니다.
- **기계적 품질** — 반복 실수는 말 대신 린트·구조 규칙으로 승격하고, 커밋마다 **다른 벤더 CLI**가 기다림 없이 교차 리뷰합니다.

---

## 목차
- **소개**: [어떻게 돌아가나요?](#어떻게-돌아가나요) · [왜 필요한가요?](#왜-필요한가요) · [어떤 프로젝트에 쓸 수 있나요?](#어떤-프로젝트에-쓸-수-있나요)
- **시작과 일상**: [설치](#설치) · [설치 후 초기 세팅](#설치-후-초기-세팅--ai에게-맡기기) · [매일 쓰는 흐름](#매일-쓰는-흐름-처음부터-pr까지) · [명령어 한눈에 보기](#명령어-한눈에-보기) · [문제가 생겼을 때](#문제가-생겼을-때)
- **참고와 확장**: [참고 가이드](#참고-가이드) · [고급 옵션 (선택)](#고급-옵션-선택) · 심화 가이드 [`guides/`](./guides/)

---

## 어떻게 돌아가나요?

설치가 끝나면 AI CLI가 하네스 규칙(`AGENTS.md` + `.harness/HARNESS.md`)을 자동으로 읽고, **에이전트가 스스로 스크립트를 실행하며 일합니다.** 사람이 커밋마다 명령을 직접 칠 필요는 없습니다.
(Claude Code → `CLAUDE.md` 자동 로드 / Codex · Antigravity CLI(agy) → `AGENTS.md` 자동 로드 · Gemini CLI는 지원 종료)

| 누가 | 하는 일 |
|---|---|
| **사람** | `.harness/NEXT.md`에 할 일을 적고 태스크를 지시합니다. 막힌 의사결정·보안 설정·PR 승인을 맡습니다 |
| **메인 에이전트 1개** | `NEXT.md` 순서대로 구현 → `scripts/check.sh` 통과 → 커밋 후 `dispatch.sh review`를 백그라운드로 띄우고 바로 다음 태스크로 넘어갑니다. 태스크 사이에 `review-status.sh`로 결과를 확인·수정합니다 |
| **다른 벤더 리뷰어** | 커밋 시점의 읽기 전용 worktree에서 diff를 교차 리뷰하고, `.harness/reviews/<ID>.md`에 판정과 `[PROMOTE-TO-LINT]` 후보를 남깁니다 |

```mermaid
flowchart LR
  A["규칙 로드<br/>AGENTS.md + HARNESS.md (111줄)"] --> M["메인 세션 1개<br/>구현"]
  M --> C["scripts/check.sh<br/>린트·경계·테스트 (0토큰)"]
  C -->|PASS| H["pre-commit 훅<br/>비밀 검사"]
  H --> K[("git commit")]
  K -->|"dispatch.sh review"| R["다른 벤더 CLI<br/>비동기 · 읽기 전용 리뷰"]
  K -.->|"기다리지 않고 다음 태스크"| M
  R --> S["review-status.sh<br/>BLOCKER·MAJOR 요약"]
  S -->|"반복 실수"| L["린트·구조 규칙 승격"]
  L --> C
  S --> X[".harness/metrics/<br/>계측 (metrics.sh)"]
```

**파일 지도 — 이 파일은 누가 읽고 누가 고치나요?**
| 파일 | 읽는 쪽 | 고치는 쪽 | 커밋 |
|---|---|---|---|
| `AGENTS.md` | 모든 에이전트(매 세션) | 사람·에이전트 (프로젝트 규칙, 150줄 이내) | O |
| `.harness/HARNESS.md` | 메인 에이전트(매 세션) | 키트(`--update`) — 직접 고치지 않음 | O |
| `.harness/NEXT.md` | 메인 에이전트 | 사람(할 일)·에이전트(진행 기록) | O |
| `harness.conf` | `check.sh`·`verify.sh` 등 | 사람·에이전트 (린트·테스트·기동 명령) | O |
| `.harness/models.env` / `.harness/models.local.env` | `dispatch.sh`·`doctor.sh` | 팀 / 개인 (`scripts/configure.sh`) | O / X |
| `.env.example` | `env-check.sh`·`init-secrets.sh` | 사람 (비밀 키 **이름만**, 값은 비움) | O |
| `../.secrets/<repo>.env` | 실행 프로세스에만 주입 | 사람만 (에이전트는 열지 않음) | 저장소 밖 |
| `.githooks/pre-commit` | Git (커밋마다) | 키트 — 직접 고치지 않음 | O |

---

## 왜 필요한가요?

| 자주 겪는 문제 | 하네스의 해결 |
|---|---|
| 규칙을 `CLAUDE.md`에 다 적으면 매 턴 수천 토큰이 빠지고, 긴 실패 로그가 컨텍스트를 채움 | 상시 로드 **111줄** + 0토큰 쉘 스크립트(`check.sh`)가 **핵심 1~15줄 요약**만 전달 |
| "말로 한 주의"는 대화가 길어지면 금세 다시 깨짐 | 반복 실수를 **린트·경계 규칙·타입·구조로 승격**해 커밋 전에 기계적으로 차단([교정 승격 루프](#교정-승격-루프)) |
| 같은 모델의 자기 리뷰는 맹점이 있고, 리뷰를 기다리면 작업 흐름이 끊김 | 커밋 직후 **다른 벤더 CLI**가 격리된 읽기 전용 worktree에서 **비동기** 교차 리뷰 |
| 프로젝트 안 `.env`는 에이전트가 읽거나 커밋에 섞일 위험 | 비밀 값은 **저장소 밖 파일 하나**에만 두고 도구 차단·프로세스 주입·커밋 훅·점검으로 격리([보안](#보안)) |

---

## 어떤 프로젝트에 쓸 수 있나요?

**Git을 쓰는 모든 개발 프로젝트(언어·프레임워크 무관)**에서 쓸 수 있습니다. 하네스는 `harness.conf`에 적힌 명령을 대신 실행할 뿐이라 언어 제약이 없습니다. `install.sh`는 아래 스택을 **자동 감지**해 `harness.conf`를 채워 줍니다.

| 스택 | 감지 기준 | 자동으로 채우는 항목 |
|---|---|---|
| Java / Kotlin (Gradle · Maven) | `build.gradle(.kts)` · `pom.xml` | 테스트 · JUnit/Surefire 리포트 (+ Spring Boot면 빌드·기동) |
| Node / TypeScript | `package.json` (`npm`·`pnpm`·`yarn`·`bun`) | `test` · `lint` · `build` · `start` 스크립트 |
| Python | `pyproject.toml` · `requirements.txt` 등 (`uv`·`poetry`) | `pytest`(JUnit 리포트) · `ruff` |
| Go · Rust · Terraform | `go.mod` · `Cargo.toml` · `*.tf` | `go test`/`golangci-lint` · `cargo test`/`clippy` · `terraform validate`/`tflint` |
| 모노레포 (스택 2곳 이상) | 하위 폴더 2곳 이상에서 감지 | `.harness/stacks.conf` 제안 → 확인 시(또는 `--write-stacks`) 생성·연결 |
| 그 외 언어 / 빈 폴더 | 미감지 | 빈 `harness.conf` → 명령만 직접 적으면 동일하게 동작 |

---

## 설치

**필요 환경**: macOS(기본 Bash 3.2) · Linux · Windows(WSL) / `git`, `bash`, `curl`, `rsync` — 외부 오케스트레이터·API 키·`jq` 없이 코어 전체가 동작합니다.  
**교차 리뷰어 CLI 버전**(실측 검증): `claude` **2.1.332 이상**, `codex` **0.172.0 이상**. 리뷰가 `unknown option`으로 실패하면 해당 CLI를 최신 버전으로 업데이트하세요(`scripts/doctor.sh --cli`가 설치된 버전을 보여 줍니다).

```bash
# 키트는 프로젝트 밖 한 곳(~/.cache/harness-kit)에 받아 두고, 이후에는 최신으로 갱신만 합니다
git clone --depth 1 https://github.com/lepe99/harness-kit.git ~/.cache/harness-kit 2>/dev/null \
  || git -C ~/.cache/harness-kit pull --ff-only
cd <내_프로젝트> && ~/.cache/harness-kit/install.sh .
```

- **기존 파일과 Git 훅을 덮어쓰지 않습니다.** 이미 있는 `AGENTS.md`·`harness.conf`·`.env.example`·`.claude/settings.json`·기존 훅(`.husky`·`.git/hooks/`)은 보존하고 합칠 방법만 안내합니다.
- 설치가 끝나면 교차 리뷰 CLI를 자동 점검합니다. 기본 리뷰어 CLI가 없거나 `paseo`가 감지되면 **설정을 지금 맞출지 한 번만** 묻습니다(대화형일 때).
- **메인·리뷰어 벤더 설정**은 언제든 `scripts/configure.sh`로 바꿀 수 있습니다. 팀 설정(`.harness/models.env`)은 건드리지 않고 개인 파일(`.harness/models.local.env`, gitignore)만 안전하게 고칩니다.
  ```bash
  scripts/configure.sh                                              # 대화형: CLI 감지 → 번호 선택 (Enter = 추천값)
  scripts/configure.sh --main codex --review claude/default:medium  # 1줄 설정 (--dry-run으로 미리 보기)
  scripts/configure.sh --show                                       # 현재 실효 설정과 출처 확인
  ```
- **자주 쓰는 설치 옵션**:
  ```bash
  ~/.cache/harness-kit/install.sh . --dry-run        # 파일 변경 없이 예정 작업만 미리 보기
  ~/.cache/harness-kit/install.sh . --main codex --review claude/default:medium  # 설치 + 개인 설정
  ~/.cache/harness-kit/install.sh . --pack ui --pack cli  # 도메인 팩 추가 (ui | infra | cli)
  ~/.cache/harness-kit/install.sh . --write-stacks   # 모노레포 .harness/stacks.conf 자동 생성
  ~/.cache/harness-kit/install.sh . --update         # 키트 스크립트·문서만 안전 갱신 (v<이전> → v<새 버전>)
  ```
- `--update`는 바뀐 키트 파일을 **`.harness/.bak/<시각>/`** 한 곳에 원래 경로 그대로 백업합니다(gitignore 자동 반영). 설치된 버전은 `.harness/VERSION`에서 확인할 수 있습니다. 키트는 다른 경로에 클론해도 되며, 프로젝트 안에 클론했다면 설치 후 지우거나 `.gitignore`에 추가하세요.

### 설치 후 초기 세팅 — AI에게 맡기기

**기존 프로젝트에 붙일 때** — 평소 쓰는 에이전트를 열고 아래 프롬프트를 그대로 붙여 넣으세요.
```text
harness-kit 초기 세팅을 해 줘.
1) 빌드 파일과 폴더 구조를 보고 harness.conf 명령(모노레포면 .harness/stacks.conf)을 맞춘 뒤 scripts/check.sh로 확인해.
2) AGENTS.md의 <...>는 저장소에서 확인되는 것만 채우고, 확인할 수 없는 것(명세 경로·보안 정책 등)은 그대로 두고 나에게 질문 목록으로 줘.
3) AGENTS.md는 150줄 이내로 유지하고 .env·시크릿 파일은 열지 마.
4) 기존 AGENTS.md·CLAUDE.md가 있었다면 내용은 유지하고 ~/.cache/harness-kit/AGENTS.md 양식의 필요한 절과 하네스 연결만 합쳐.
5) 끝나면 scripts/doctor.sh 결과를 요약해 줘.
```

**새 빈 프로젝트에서 시작할 때** — 빈 폴더에도 먼저 설치할 수 있습니다(`harness.conf`가 비어 있어도 `check.sh`는 `PASS / 미설정`으로 통과합니다).
```bash
mkdir <새_프로젝트> && cd <새_프로젝트> && git init
~/.cache/harness-kit/install.sh . && git add -A && git commit -m "chore: harness-kit 설치"
```
```text
새 프로젝트를 시작할 거야. 만들고 싶은 것과 스택은 다음과 같아: <프로젝트 설명 · 언어/프레임워크>
1) 먼저 docs/design.md에 핵심 설계를 정리하고, AGENTS.md의 <...>(경로·명세 요약·구조·보안 규칙, 150줄 이내)와 .harness/NEXT.md(태스크 순서)를 채워 줘.
2) 프로젝트 초기 스캐폴딩과 최소 테스트 1개를 만든 뒤, harness.conf(모노레포면 .harness/stacks.conf)에 LINT_CMD·TEST_CMD·START_CMD를 연결해 줘.
3) scripts/doctor.sh와 scripts/check.sh가 모두 통과하는지 확인하고 결과를 요약해 줘.
```
외부 스킬(맷 포콕 `skills`·`pstack`)과 함께 시작하는 프롬프트는 [`guides/skills.md`](./guides/skills.md) 5절에 있습니다.

직접 채우고 싶다면 **`AGENTS.md`**(`<...>` 자리, 완성 예시는 [`examples/`](./examples/))와 **`harness.conf`**(실행 명령 확인) 두 파일만 손보면 됩니다. 끝나면 `scripts/doctor.sh` → `scripts/check.sh` → 커밋 순서로 마무리하세요.

---

## 매일 쓰는 흐름 (처음부터 PR까지)

**1. 준비** — `.harness/NEXT.md` 맨 위에 브랜치와 태스크 목록을 적습니다. 설계가 복잡하면 설계용 상위 모델(예: Opus)로 정리한 뒤 구현용 모델(예: Sonnet)로 전환합니다.

**2. 구현 → 0토큰 게이트 → 커밋** — *"NEXT.md 1번 태스크 구현해 줘"*라고 지시하면 에이전트가 커밋 전에 `scripts/check.sh`를 통과시킵니다.
```text
[LINT] PASS (2초)
[ARCH] PASS (3초)
[TEST] PASS (6초) 테스트 42 / 실패 0 / 오류 0 / 건너뜀 0
결과: PASS (11초)
```
커밋할 때는 `.githooks/pre-commit`이 `.env`·키 패턴·실제 시크릿 값 유출을 자동으로 차단합니다.

**3. 비동기 교차 리뷰** — 커밋 직후 리뷰를 띄우고 **기다리지 않은 채** 다음 태스크로 넘어갑니다. 다음 태스크가 끝난 뒤에만 요약을 확인합니다.
```bash
scripts/dispatch.sh review T01 HEAD~1..HEAD "AGENTS.md 4절"
scripts/review-status.sh
```
```text
== T01 — 판정: FIX_REQUIRED (승격 후보 1)
   - [BLOCKER] src/order/OrderController.java:18 — controller에서 repository 직접 호출 — ... [PROMOTE-TO-LINT] ...
.. T02: 진행 중 (1분)
```
- **`BLOCKER`**: 즉시 수정 커밋(`T01fix`) → 재리뷰 → `review-status.sh --done T01`으로 마감합니다.
- **`MAJOR`**: 다음 확인 전에 수정하거나 `.harness/NEXT.md` 보류에 적어 둡니다. **`MINOR`**는 최종 감사까지 모아 둡니다.
- **`(승격 후보 N)`**: 태스크 5개마다 `LESSON`으로 모아 린트·경계 규칙으로 승격합니다. 태스크 3~4개마다(또는 150k 토큰 초과 시) `NEXT.md` "현재 상태"를 갱신하고 `/compact`로 컨텍스트를 정리합니다.

**4. PR 마무리**
```bash
# 클린 상태 검사 · 런타임 검증 증거 · 시크릿 최종 점검
scripts/check.sh && scripts/verify.sh && scripts/env-check.sh
# 브랜치 전체 교차 리뷰 (+ 필요 시 scripts/dispatch.sh audit FINAL)
scripts/dispatch.sh review PR-order main..HEAD
```
`BLOCKER`·`MAJOR`를 처리한 뒤 `.harness/templates/pr.md` 순서(변경 요약 → `check.sh` → 검증 `summary.md` → 리뷰 판정)대로 PR 본문을 작성합니다.

---

## 명령어 한눈에 보기

| 명령 | 언제 쓰나요 | 하는 일 |
|---|---|---|
| **`scripts/check.sh`** | 커밋 전 | 린트 → 경계 → 테스트를 순서대로 돌리고 단계별 1줄 요약 (`--lint`, `--all`) |
| **`scripts/dispatch.sh`** | 커밋 직후 · 보조 작업 | `review <ID> <A..B> ["참고"]` 교차 리뷰(`--auto`), `task <ID> "<지시>"`(`--fast`), `audit FINAL` |
| **`scripts/review-status.sh`** | 태스크 사이 | 도착한 판정·BLOCKER/MAJOR·승격 후보 요약 (`--done <ID>`, `--drop <ID>`) |
| **`scripts/doctor.sh`** | 설치 후 · 이상할 때 | 키트 버전·빈칸·훅·시크릿·교차 리뷰 CLI(버전 포함)·외부 스킬 한 화면 진단 (`--cli`) |
| `scripts/configure.sh` | 벤더·리뷰어 변경 | 개인 설정 대화형·1줄 변경 (`--show`, `--dry-run`, `--reset`) |
| `scripts/verify.sh` | 기능 완료 · PR 전 | 런타임 검증 실행 + 증거(`summary.md`) 저장 |

<details>
<summary>보조 명령 · 내부 엔진 전체 목록</summary>

| 명령 | 용도 |
|---|---|
| `scripts/test.sh` | 테스트만 실행하고 요약 출력 (`--tests ...` 개별 재실행, `--live` 시크릿 주입 외부 테스트) |
| `scripts/init-secrets.sh` · `scripts/pull-secrets.sh` | 저장소 밖 시크릿 파일 양식 생성(`--home`) · AWS SSM에서 내려받기 |
| `scripts/env-check.sh` | 시크릿 권한(600/700)·git 유출·양식 대조·Claude 차단 규칙 점검 |
| `scripts/run-local.sh <명령>` | 시크릿을 해당 프로세스에만 주입해 로컬 실행 |
| `scripts/probe.sh <모델>` | 외부 API 실제 요청·응답 스펙 실측 → `AGENTS.md` 3절 |
| `scripts/metrics.sh` | 리뷰어 사용량·의사결정 레이어 관측 (`--share` 공유용 요약) |
| `scripts/lib.sh` · `scripts/orch.sh` · `scripts/orch.d/` | 공통 함수 · 외부 에이전트 실행 어댑터(`cli` 기본, `paseo` 선택) |
| `scripts/gate-commit.sh` · `scripts/decide.sh` · `scripts/gate-questions.json` | 커밋별 리뷰 강도 판단 · 선택 의사결정 레이어 |
| `scripts/smoke.sh` · `scripts/stack-run.sh` · `scripts/loop-guard.sh` | 웹 서버 스모크 · 모노레포 스택 디스패처 · 반복 실패 감지 |

</details>

---

## 문제가 생겼을 때

> 에이전트에게 **"`.harness/TROUBLESHOOTING.md`를 보고 해결해 줘"**라고 요청하세요.

증상별 진단·해결 절차와 에이전트가 하면 안 되는 위험한 우회(`--no-verify`·시크릿 열람·키트 파일 직접 수정)가 정리되어 있으며, `install.sh --update`로 함께 최신화됩니다.  
`doctor.sh`(WARN·FAIL)·`review-status.sh`(`!!`)·`dispatch.sh`(설정·실행 실패)도 문제가 있을 때만 이 경로를 자동으로 알려 줍니다.

---

# 참고 가이드

## 결정론적 게이트
`scripts/check.sh`는 `harness.conf`의 `LINT_CMD` → `ARCH_CHECK_CMD` → `scripts/test.sh`를 순서대로 돌리고 단계별 1줄만 출력합니다. 실패하면 핵심 오류 최대 15줄과 로그 경로(`.harness/check.log`, `.harness/test.log`)를 보여 주며, 비워 둔 단계는 `미설정`으로 통과합니다.
- **오류 우선 추출**(`check`·`test`·`verify`·`smoke` 공통): ① 오류 줄 → ② `파일:줄` 위치 줄 → ③ 경고 줄 순으로 15줄을 채워 원래 순서대로 보여 줍니다. 경고가 많아도 실제 오류가 밀려나지 않고, javac `symbol:`·Rust 패닉 메시지 같은 설명 줄은 오류 줄 아래에 붙입니다(예전 방식은 `CHECK_ERR_RE`·`FAIL_RE`로 지정).
- **반복 실패 루프 브레이커**(`loop-guard.sh`): 같은 원인의 실패가 **3회 연속**되면 `[loop-guard]` 한 줄이 붙습니다(2회는 TDD 정상 흐름이라 알리지 않음, `LOOP_GUARD_THRESHOLD`). 단계별로 집계하며 경로·줄 번호·숫자를 정규화한 서명만 저장합니다.
- **커밋 훅(`.githooks/pre-commit`)**: 비밀 파일·키 패턴·시크릿 실제 값을 fail-closed로 차단합니다. `MD_ALLOW_RE` 밖의 새 `.md`는 경고만 내고, `PRECOMMIT_LINT=1`이면 `check.sh --lint` 실패 시 커밋을 차단합니다. 커스텀 규칙을 추가할 때는 오류 메시지에 **금지 이유 + 대안**을 함께 적으세요.

## 런타임 검증
`scripts/verify.sh`가 진입점입니다.
- `VERIFY_CMD`가 설정되어 있으면 해당 명령을 실행하고 `.harness/verify/<시각>-<PID>/summary.md`에 증거를 남깁니다(시크릿 미주입).
- `VERIFY_CMD`가 없고 `START_CMD`가 있으면 `smoke.sh`가 앱을 전용 포트에 띄워 `scripts/smoke.d/*.sh`를 실행한 뒤 정리합니다.
- 둘 다 비어 있으면 `검증 미설정`(exit 2)으로 생략됩니다. 이 명령들은 보안상 `harness.conf` 값만 읽으며 환경변수로 덮어쓸 수 없습니다.

## 멀티 스택
모노레포에서는 `.harness/stacks.conf`에 스택별 명령을 적고 `harness.conf`에서 `scripts/stack-run.sh`를 연결합니다. **변경된 스택만** 실행하고 문서만 바뀌면 건너뜁니다(작업 트리가 깨끗하거나 공용 파일이 바뀌면 전체 실행). 완성 예시는 [`examples/monorepo/`](./examples/monorepo/)에 있습니다.
```text
# .harness/stacks.conf — <디렉터리>|<lint|arch|test>|<명령>
backend|test|./gradlew -p backend test --console=plain
web|test|npm --prefix web test -- --reporter=junit --outputFile=../reports/junit-web.xml
```
```bash
# harness.conf
TEST_CMD="scripts/stack-run.sh test"; LINT_CMD="scripts/stack-run.sh lint"; TEST_REPORTS="reports/junit-*.xml"
```

## 도메인 팩
코어만으로도 완전히 동작하며, 필요한 도메인 팩만 `--pack <이름>`으로 추가합니다.
| 팩 | 추가되는 파일 | 용도 |
|---|---|---|
| `ui` | `docs/design-system.md`, `scripts/smoke.d/10-ui-visual.sh`, `.harness/templates/ui-review.md` | 데스크톱·모바일 스크린샷 + 콘솔 오류·5xx 0건 단언(Playwright / `UI_DRIVER_CMD`) |
| `infra` | `docs/design-infra.md`, `.claude/settings.infra.example.json`, `harness.conf.infra.example` | 읽기 전용 검사 + `terraform plan`. 1차 경계는 **읽기 전용 자격증명** |
| `cli` | `scripts/verify-cli.sh`, `harness.conf.cli.example` | 사례별 종료 코드·stdout·stderr 스냅샷 검증 |

## 교정 승격 루프
Lauren Tan의 Poteto Pyramid를 참고해, 반복 실수는 문서 문장 대신 **구조(API·타입) → 정적 분석(린트·경계·테스트) → 런타임 검증 → 문서 → 사람 리뷰** 순으로 막습니다.
1. 리뷰어가 기계화 가능한 위반에 `[PROMOTE-TO-LINT]`를 붙이고, `review-status.sh`가 `(승격 후보 N)`을 표시합니다.
2. 태스크 5개마다 `NEXT.md`의 `LESSON`으로 모아 `LINT_CMD`·`ARCH_CHECK_CMD` 규칙이나 코드 구조로 승격하고, 기존 우회 코드도 함께 정리합니다.

## 모델 슬롯
`.harness/models.env`(팀 기본, 커밋) → `.harness/models.local.env`(개인, gitignore) → 환경변수 순으로 우선 적용합니다. 형식은 `"<provider>/<model>[:<thinking>]"`이며, `default`는 각 CLI의 기본(구독) 모델을 씁니다.
```bash
scripts/configure.sh --main codex --review claude/default:medium   # .harness/models.local.env에 기록
```
- `ROLE_REVIEW`가 `MAIN_VENDOR`와 같은 벤더이면 `ROLE_REVIEW_FALLBACK`으로 자동 전환됩니다(`configure.sh --show`에서 실제 슬롯 확인).
- 300줄·32KB를 넘는 diff는 핵심 파일만 선별해 첨부하고, 리뷰어 사용량은 `scripts/metrics.sh` 6절에서 비교할 수 있습니다.
- **조합별 프리셋 6종·FAQ·튜닝 변수·새 어댑터 만들기**: [`guides/custom-models-orch.md`](./guides/custom-models-orch.md) (스캐폴드 [`examples/custom-orch.sh`](./examples/custom-orch.sh))

## 외부 스킬과 함께 쓰기
키트는 외부 스킬 없이도 100% 동작합니다. 함께 쓴다면 **하네스는 운영 레일, 외부 스킬은 메인 세션에서 단계당 한 번 쓰는 플레이북**으로 역할을 나눕니다.
- 메인이 Claude라면 스킬은 **`~/.claude/skills`**에 두세요(어느 리뷰어도 읽지 않습니다). `~/.agents/skills`의 스킬은 codex·agy 리뷰어가 호출마다 읽어 토큰이 늘어납니다.
- 플러그인 통째 설치 대신 필요한 스킬만 골라 설치하고, 병렬 작업자·별도 세션을 띄우는 스킬(`swarm`·`arena`·`poteto-mode` 등)은 쓰지 않습니다. `scripts/doctor.sh`가 충돌·미연결·과다 스킬을 경고합니다.
- **설치 위치 실측표·선별 설치 명령·단계별 접점·1사이클 워크스루·복붙 프롬프트**: [`guides/skills.md`](./guides/skills.md)

## 보안
비밀 값은 **저장소 밖 파일 하나**(`../.secrets/<repo>.env`, 폴더 700 / 파일 600)에만 두고, 저장소에는 값이 빈 `.env.example`만 커밋합니다.
| 방어층 | 장치 | 막는 것 |
|---|---|---|
| 0. 위치 격리 | `../.secrets/`, `init-secrets.sh`, `pull-secrets.sh` | 워크스페이스·Git·리뷰 worktree 안에 시크릿 자체가 없음 |
| 1. 도구 차단 | `.claude/settings.json` `deny` | 시크릿 파일·`.env` Read/Edit, `--no-verify`·`git add -f` 우회 |
| 2. 프로세스 주입 | `run-local.sh`, `test.sh --live`, `smoke.sh`, `probe.sh` | 실행 프로세스에만 주입(에이전트 화면·메인 쉘 미노출) |
| 3. 커밋 훅 | `.githooks/pre-commit` | `.env`·`*.pem`, 키 패턴, 시크릿 실제 값 커밋 차단 |
| 4. 점검 | `scripts/env-check.sh` | 권한 위반, 과거 커밋 유출, 양식 불일치, 차단 규칙 누락(시크릿 폴더·`.env`) |

```bash
# 1) 이름만 등록 → 저장소 밖 시크릿 파일 생성(700/600), 실제 값은 편집기로 직접 입력
echo 'API_KEY=' >> .env.example && scripts/init-secrets.sh
# 2) 보안 점검 후 해당 프로세스에만 시크릿을 주입해 실행
scripts/env-check.sh && scripts/run-local.sh ./gradlew bootRun
```

<details>
<summary>보안 한계 · 업데이트 범위 · 커밋할 파일</summary>

- **보안 한계**: 1층은 실수 방지용(간접 읽기 미차단)이므로 0층 위치 격리가 기본입니다. 기존 `.claude/settings.json`이 있다면 `deny` 항목을 직접 합치세요. `smoke.d/`·`harness.conf` 변경은 `gate-commit.sh`가 `high`로 분류합니다.
- **업데이트(`install.sh . --update`)**: 키트 소유 파일(`scripts/` 중 `smoke.d/` 제외, `.githooks/`, `.harness/HARNESS.md`·`TROUBLESHOOTING.md`·`VERSION`, 기본 템플릿 4개)만 `.harness/.bak/<시각>/`에 백업 후 갱신합니다. 사용자 파일(`AGENTS.md`·`harness.conf`·`NEXT.md`·`models.env`·`models.local.env`·`.claude/settings.json`·`.env.example`·`smoke.d/`)은 건드리지 않습니다.
- **커밋할 파일**: `AGENTS.md`·`CLAUDE.md`·`harness.conf`·`.harness/models.env`·`.harness/templates/`·`.env.example`·`.githooks/`(리뷰어가 worktree에서 읽습니다). 상시 로드 문서(`AGENTS.md` + `HARNESS.md`)는 111줄 / 10,785B 이하를 유지합니다.

</details>

---

# 고급 옵션 (선택)

기본 설치에는 필요하지 않습니다. 팀·장기 프로젝트에서 필요할 때만 켜세요. 상세 설명은 [`guides/decider-and-metrics.md`](./guides/decider-and-metrics.md)에 있습니다.

## 의사결정 레이어
기본값(`DECIDER_PROVIDER="none"`)은 외부 호출이나 `jq` 없이 로컬 규칙으로만 동작합니다. `dispatch.sh review --auto`(또는 `AUTO_ROUTE=1`)를 쓰면 `gate-commit.sh`가 커밋별 리뷰 강도(`skip`·`low`·`medium`·`high`)를 자동으로 정합니다.
- **TypeSafe Jev 연동**: `scripts/configure.sh --decider jev --mode shadow` → 시크릿 파일에 `DECIDER_API_KEY` 입력 → `scripts/decide.sh --probe`로 연결을 확인합니다. 관찰 질문 6개만 묻고 최종 강도는 코드(진리표)가 결정하며, 레닥션된 diff 발췌가 외부로 전송되므로 팀 동의 후 켜세요.
- **모드**: `shadow`(기록만, 기본) → `escalate`(상향만 반영, **장기 권장**) → `enforce`(하향까지 반영, `scripts/metrics.sh`로 하향 안전성을 확인한 뒤에만 사용).
- **관측·공유**: `scripts/metrics.sh`로 하향 안전성·승격 효과·리뷰어 사용량을 확인하고, `scripts/metrics.sh --share`로 경로·SHA가 빠진 공유용 요약을 뽑아 이슈 템플릿 "실측 지표 공유"에 제보할 수 있습니다.

## 오케스트레이터 · 기타
- **`ORCH_BACKEND`**: 기본 `cli`는 외부 도구 없이 벤더 CLI를 **읽기 전용 백그라운드 프로세스**로 띄웁니다(전체 권한·bypass 금지, git 쓰기 옵션 차단 래퍼 적용). `paseo`로 바꾸면 권한 승인 대기 상태까지 보입니다(`scripts/configure.sh --orch paseo`).
- **OS 샌드박스 · TokenEconomizer**: 상세 설정은 [`guides/decider-and-metrics.md`](./guides/decider-and-metrics.md) 3절을 참고하세요.

---

## 참고 자료
- Lauren Tan (`@poteto`), [All Code Is Slop (Except Mine)](https://www.youtube.com/watch?v=O_zcc6Xl12g) ([AI Engineer Talk Page](https://ai.engineer/talks/O_zcc6Xl12g-all-code-is-slop-except-mine)) — Poteto Pyramid, 교정 승격 루프, 주석 정리
- [`cursor/plugins` `pstack`](https://github.com/cursor/plugins/tree/main/pstack) — 선택 외부 스킬(검증·교정 승격) — [`guides/skills.md`](./guides/skills.md)
- [`mattpocock/skills`](https://github.com/mattpocock/skills) — 선택 외부 스킬(설계·명세·태스크 분해)
- [TypeSafe AI (System One / Jev)](https://docs.typesafe.ai/) — 선택 의사결정 레이어 API 규격
