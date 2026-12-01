# 외부 스킬과 함께 쓰기 — 맷 포콕 `skills` · `pstack`

> [README](../README.md)의 "외부 스킬과 함께 쓰기" 상세판입니다. 키트는 외부 스킬 없이 100% 동작하고, 이 문서는 **함께 쓸 때만** 필요합니다.
> 이 폴더(`guides/`)는 키트 저장소에만 있고 프로젝트에는 복사되지 않습니다.

## 1. 30초 멘탈 모델

| | 하네스 | 외부 스킬 |
|---|---|---|
| 역할 | 운영 레일: 실행·검증·리뷰·시크릿 | 메인 세션에서 **단계당 한 번** 쓰는 플레이북 |
| 언제 도나 | 매 커밋(`check.sh`·훅)·커밋 직후(`dispatch.sh`) | 사람이 슬래시 명령으로 부를 때만 |
| 결과물 | 요약 몇 줄·리뷰 판정 | 설계 문서·명세·티켓 파일 |

스킬이 만든 파일이 하네스의 정해진 자리(`AGENTS.md` 0절 경로·`.harness/NEXT.md`·`harness.conf`)에 떨어지면, 그다음은 하네스 명령이 이어받습니다.

### 설치 위치가 리뷰어 토큰을 바꿉니다
리뷰어 CLI는 메인 세션의 전역 스킬 목록을 매 호출 읽을 수 있습니다(v4.4.1 실측, 더미 스킬 50개 기준 호출당 입력 증가).

| 스킬 위치 | `claude` 리뷰어 | `codex` 리뷰어 | `agy` 리뷰어 |
|---|---|---|---|
| `~/.claude/skills` | 읽지 않음 | 읽지 않음 | 읽지 않음 |
| `~/.agents/skills` | 읽지 않음 | **+3,221 토큰** | **+3,806 토큰** |
| `~/.codex/skills` (`$CODEX_HOME/skills`) | 읽지 않음 | **+3,241 토큰** | (미측정) |

- **메인이 Claude면 외부 스킬은 `~/.claude/skills`에 둡니다.** 어느 리뷰어도 읽지 않습니다(`claude` 리뷰어는 `--disable-slash-commands`로 끕니다).
- 메인이 `codex`·`agy`라 `~/.agents/skills`가 필요하면 리뷰어를 `claude`로 두는 쪽이 가장 쌉니다: `scripts/configure.sh --main codex --review claude/default:medium`.
  `agy`는 스킬을 끄는 옵션이 없고 `--disable-slash-commands`로도 스킬 목록이 빠지지 않습니다.

## 2. 필요한 스킬만 골라 설치하기

플러그인 통째 설치(`claude plugin install …`·`codex plugin add …`)는 아래 6절의 "쓰지 않는 스킬"까지 함께 깔려 `doctor.sh`가 충돌 경고를 냅니다. 필요한 폴더만 복사합니다.
두 저장소 모두 스킬 하나 = 폴더 하나(`SKILL.md` + 부속 파일)라 폴더째 옮기면 됩니다.

```bash
# 맷 포콕 skills — 저장소 구조: skills/<분류>/<스킬>/
git clone --depth 1 https://github.com/mattpocock/skills.git /tmp/mp-skills
mkdir -p ~/.claude/skills
cp -R /tmp/mp-skills/skills/engineering/{setup-matt-pocock-skills,grill-with-docs,domain-modeling,to-spec,to-tickets,tdd} ~/.claude/skills/
cp -R /tmp/mp-skills/skills/productivity/grilling ~/.claude/skills/     # grill-with-docs가 grilling·domain-modeling을 함께 쓴다

# pstack — 저장소 구조: pstack/skills/<스킬>/ (cursor/plugins 저장소의 일부만 받는다)
git clone --depth 1 --filter=blob:none --sparse https://github.com/cursor/plugins.git /tmp/cursor-plugins
git -C /tmp/cursor-plugins sparse-checkout set pstack/skills
cp -R /tmp/cursor-plugins/pstack/skills/{blast-radius,correct,create-verification-skill} ~/.claude/skills/
```

- `tdd`는 맷 포콕·pstack 둘 다 있습니다. **하나만** 설치합니다(위 예시는 맷 포콕).
- 메인이 `codex`·`agy`면 대상 폴더를 `~/.agents/skills`로 바꿉니다(1절 표의 토큰 비용 확인).
- 갱신은 같은 명령을 다시 실행합니다(복사본이라 자동 갱신되지 않습니다). 설치 뒤 `scripts/doctor.sh` 7절이 경고 없이 끝나는지 봅니다.

## 3. 단계별 접점

| 단계 | 스킬 (출처) | 결과물이 떨어지는 곳 | 다음 하네스 동작 |
|---|---|---|---|
| 준비 (1회) | `setup-matt-pocock-skills` (맷 포콕) | `CLAUDE.md`의 `## Agent skills` 블록, `docs/agents/` | 트래커는 **Local markdown**(`.scratch/`)을 고릅니다 |
| 설계 | `grill-with-docs` (맷 포콕) | `GLOSSARY.md`, `docs/adr/` | `AGENTS.md` 0절 용어집·설계 결정 칸에 경로, 2절 구조 규칙 |
| 명세 | `to-spec` (맷 포콕) | `.scratch/<기능>/spec.md` | `AGENTS.md` 0절 명세 경로, 1절 요약 |
| 태스크 분해 | `to-tickets` (맷 포콕) | `.scratch/<기능>/issues/NN-*.md` (티켓당 1파일, 수직 슬라이스) | `.harness/NEXT.md` 진행 순서에 티켓 파일 경로를 한 줄씩 |
| 구현 | `tdd` (맷 포콕 또는 pstack 중 **하나만**) | 태스크 안 | `scripts/check.sh` → 커밋 → `dispatch.sh review`. `loop-guard`는 2회 실패를 TDD 정상 흐름으로 봅니다 |
| 위험한 변경 전 | `blast-radius` (pstack) | 커밋 전 1회 영향 점검 | 큰 변경에 권하는 `arena`(여러 모델 병렬) 단계는 건너뜁니다 |
| 검증 구축 | `create-verification-skill` (pstack) | 기본 `.cursor/skills/verify-<app>/` → **`.claude/skills/verify-<app>/`에 만들라고 지시** (메인이 codex·agy면 `.agents/skills/verify-<app>/`) | 스킬이 만든 일괄 실행 스크립트(Launch→Drive→Evidence→Cleanup)를 `VERIFY_CMD`에 연결하고 증거는 `$VERIFY_OUT`에 쓰게 합니다. 일괄 스크립트가 없으면 `scripts/smoke.d/`로 옮깁니다 |
| 교정 승격 | `correct` (pstack) | 반복 실수 → 구조·타입·린트 | 규칙 표는 `AGENTS.md`가 아닌 `docs/`에 두라고 지시합니다(150줄 원칙). 외부 위임은 `dispatch.sh task LESSON` |
| PR 직전 | (외부 스킬 없음) | — | `dispatch.sh task NOCOMMENT` 목록 → 메인이 적용 |

**필수 설정 1줄**: `.scratch/`·`docs/agents/`의 새 마크다운은 커밋 훅의 "요청받지 않은 문서" 경고에 걸립니다. `harness.conf`의 `MD_ALLOW_RE` 끝에 `|^\.scratch/|^docs/agents/`를 더합니다.

## 4. 실전 1사이클 — "주문 취소 API 추가"

가상의 기능 하나를 처음부터 PR까지 따라갑니다. 사람이 입력하는 것은 `>` 줄, 나머지는 에이전트가 실행합니다.

| # | 사람 입력 / 실행 | 생기는 것 | 확인 |
|---|---|---|---|
| 0 | `> /setup-matt-pocock-skills` (저장소당 1회, 트래커 Local markdown) | `docs/agents/`, `CLAUDE.md` 블록 | `MD_ALLOW_RE` 반영 |
| 1 | `> /grill-with-docs 주문 취소 API를 설계해 줘. 용어는 GLOSSARY.md, 결정은 docs/adr/에` | `GLOSSARY.md`(취소 가능 상태·환불), `docs/adr/0003-order-cancel.md` | `AGENTS.md` 0절 경로 |
| 2 | `> /to-spec` | `.scratch/order-cancel/spec.md` | `AGENTS.md` 1절 한 줄 요약 |
| 3 | `> /to-tickets` | `.scratch/order-cancel/issues/01-cancel-endpoint.md` … `03-refund-event.md` | `NEXT.md`에 세 경로를 순서대로 |
| 4 | `> NEXT.md 1번 티켓을 /tdd로 구현해 줘` | 테스트 → 구현 반복 | `scripts/check.sh` PASS |
| 5 | (결제·권한을 건드리면) `> /blast-radius` | 영향 범위 메모 | `arena`는 건너뜀 |
| 6 | 커밋 → `scripts/dispatch.sh review T01 HEAD~1..HEAD "AGENTS.md 4절"` | 백그라운드 교차 리뷰 | 기다리지 않고 2번 티켓 |
| 7 | 티켓 사이 `scripts/review-status.sh` | `== T01 — 판정: …` 요약 | BLOCKER면 `T01fix` |
| 8 | 브랜치 끝: `scripts/dispatch.sh task NOCOMMENT "main..HEAD에서 지울 주석 목록"` | `.harness/reviews/NOCOMMENT.md` | 메인이 목록대로 정리 |
| 9 | `scripts/verify.sh` → `scripts/dispatch.sh review PR-cancel main..HEAD` | 검증 증거·브랜치 리뷰 | `.harness/templates/pr.md` 순서로 PR |

## 5. 복붙 프롬프트 3종

**① 새 빈 프로젝트 시작 (스킬 연계 버전)** — 스킬을 `~/.claude/skills`에 설치한 뒤, 단계마다 슬래시 명령을 입력합니다.
```text
1) /setup-matt-pocock-skills — 이슈 트래커는 Local markdown(.scratch/)으로 해 줘.
2) /grill-with-docs — <프로젝트 설명>을 설계해 줘. 용어는 GLOSSARY.md, 결정은 docs/adr/에 남겨.
3) /to-spec — 지금까지 합의한 내용으로 명세를 써 줘.
4) /to-tickets — 명세를 수직 슬라이스 티켓으로 나눠 줘.
5) AGENTS.md 0절에 GLOSSARY.md·docs/adr/·명세 경로를 적고 1·2절을 채워 줘(150줄 이내).
   .harness/NEXT.md 진행 순서에는 .scratch/<기능>/issues/의 티켓 파일 경로를 순서대로 한 줄씩 넣어 줘.
   harness.conf의 MD_ALLOW_RE 끝에 |^\.scratch/|^docs/agents/ 를 더해 줘.
6) 프로젝트 초기 스캐폴딩과 최소 테스트 1개를 만들고 harness.conf에 LINT_CMD·TEST_CMD·START_CMD를 연결한 뒤
   scripts/doctor.sh와 scripts/check.sh가 통과하는지 확인해 줘.
```

**② 검증 스킬 만들고 하네스에 연결**
```text
/create-verification-skill — 스킬은 .cursor/skills가 아니라 .claude/skills/verify-<앱 이름>/에 만들어 줘.
만든 뒤 Helpers의 일괄 실행 스크립트(Launch→Drive→Evidence→Cleanup)를 harness.conf의 VERIFY_CMD에 연결하고,
증거 파일은 $VERIFY_OUT 아래에 쓰게 해 줘. 일괄 스크립트가 없으면 시나리오를 scripts/smoke.d/로 옮겨 줘.
끝나면 scripts/verify.sh를 실행하고 .harness/verify/latest/summary.md를 요약해 줘.
```

**③ PR 직전 마무리**
```text
scripts/dispatch.sh task NOCOMMENT "main..HEAD 변경에서 코드가 이미 말하는 주석·지워야 할 디버그 주석 목록을 파일:줄로 적어 줘"를 띄우고,
결과가 오면 목록대로 정리해 커밋해 줘. 그다음 scripts/check.sh와 scripts/verify.sh를 통과시키고
scripts/dispatch.sh review PR-<이름> main..HEAD를 띄운 뒤 BLOCKER·MAJOR만 처리해 줘.
```

## 6. 쓰지 않는 스킬

메인 세션 하나·메인 한도·상시 로드 원칙과 겹칩니다.

| 스킬 | 이유 | 하네스에서는 |
|---|---|---|
| `poteto-mode` (pstack) | 자체 라우팅이 진행 순서를 덮어씁니다 | `.harness/NEXT.md` |
| `swarm` · `arena` (pstack), `implement-spec` (맷 포콕) | 병렬 작업자·서브에이전트를 메인 한도로 띄웁니다 | 메인 단독 구현 + `dispatch.sh task` |
| `code-review` (맷 포콕), `interrogate` (pstack) | 병렬·다중 모델 리뷰를 메인 한도로 돌립니다 | `dispatch.sh review`(다른 벤더, 비동기) |
| `implement` (맷 포콕) | 끝에 `code-review`를 반드시 부릅니다 | `tdd` 직접 사용 + `dispatch.sh review` |
| `setup-pstack` | `~/.claude/rules`에 항상 읽히는 규칙을 씁니다 | `.harness/models.env` |
| `handoff` · `retro` (맷 포콕) | 인수인계·회고 문서가 따로 생깁니다 | `NEXT.md` "현재 상태" · LESSON |
| `no-comments` (pstack) | 단독 설치로는 동작하지 않습니다(`comment-sicko` 에이전트·`poteto-mode`에 의존) | `dispatch.sh task NOCOMMENT` |

- 조건부: `maintain-verification-skill`(pstack)은 기능별 병렬 서브에이전트를 띄우고 PR을 만듭니다. 기능 동결 뒤 한 번 정도만 쓰고, PR은 요청할 때만 만듭니다.

## 7. `scripts/doctor.sh` 7절 경고 해결

`doctor.sh`는 감지만 하고 스킬을 지우거나 설정을 바꾸지 않습니다.

| 경고 | 해결 |
|---|---|
| `하네스와 충돌하는 외부 스킬 — …` | 표시된 경로의 스킬 폴더를 지우거나 다른 곳으로 옮깁니다. 플러그인으로 설치했다면 플러그인을 지우고 2절 방식으로 필요한 스킬만 다시 설치합니다 |
| `검증 스킬이 있지만 harness.conf의 VERIFY_CMD·START_CMD가 비어 있음` | 5절 ②로 `VERIFY_CMD`에 연결하거나 시나리오를 `scripts/smoke.d/`로 옮깁니다 |
| `리뷰어(codex·agy)가 읽는 전역 스킬 N개` | 메인이 Claude면 `~/.agents/skills`(·`$CODEX_HOME/skills`)의 스킬을 `~/.claude/skills`로 옮깁니다. 메인이 codex·agy면 리뷰어를 `claude`로 바꿉니다 |

- 감지 범위: `~/.agents/skills`, `~/.claude/skills`, `$CODEX_HOME/skills`(기본 `~/.codex/skills`), `~/.gemini/config/skills`(agy 경로), 프로젝트의 `.agents/`·`.claude/`·`.cursor/skills`, Claude 플러그인 캐시(`~/.claude/plugins/cache`, 캐시 구조가 바뀌면 놓칠 수 있음).
- `code-review`는 흔한 이름이라 맷 포콕 스킬(두 축 리뷰를 병렬 서브에이전트로 돌림)일 때만 경고합니다.
