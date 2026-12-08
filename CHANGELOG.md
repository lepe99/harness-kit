# CHANGELOG

harness-kit의 변경 이력. 최신이 위. 현재 사용법은 [`README.md`](./README.md)에 있다.
이 파일은 키트 안내문이라 프로젝트에 복사하지 않는다(`install.sh`의 제외 목록).

## v4.6.0 — 2026-12-08 · 검사 게이트 훅 · 커밋 직후 자동 리뷰 · 단일 벤더 리뷰
상시 로드 문서 91줄 / 8,983B → **90줄 / 8,983B**(순증 0). 코어 `scripts/`+`install.sh`+`.githooks/post-commit`은 v4.5.2 대비 약 +80줄(쓰이지 않은 경로를 빼서 일부 상쇄).

**새 기능**
- **검사 게이트 훅**(`scripts/stop-gate.sh`): `check.sh`가 통과한 뒤 코드가 바뀐 채 세션을 끝내려 하면 한 번 막고 `check.sh` 실행을 요구한다(커밋은 요구하지 않는다). Claude Code·Codex·Antigravity(agy) 프로젝트 훅(`.claude/settings.json`의 `hooks`, `.codex/hooks.json`, `.agents/hooks.json`)이 세션 시작·종료 때 부른다.
  - 작업 트리 지문(`.harness/`·`*.md` 제외)으로 판단하므로 문서만 바꾸거나 커밋만 해서는 막히지 않는다. 같은 지문으로는 세션당 한 번만 막는다. `check.sh`는 통과할 때 지문을 `.harness/.gate/pass`에 적는다.
  - `dispatch.sh`가 띄운 리뷰어·작업자(`HARNESS_ROLE`)는 막지 않고 아무것도 쓰지 않는다. 리뷰어 입력 토큰은 늘지 않았다.
  - 내부 오류 때는 막지 않고 `.harness/.gate/error.log`에 남기며 `doctor.sh`가 경고한다.
  - agy 메인은 세션 시작 때 `.harness/HARNESS.md`를 시스템 메시지로 넣어 준다(agy는 `AGENTS.md`만 자동으로 읽는다).
- **커밋 직후 자동 비동기 리뷰**(`.githooks/post-commit`): 코드 커밋마다 `dispatch.sh review R-<커밋> HEAD~1..HEAD`를 백그라운드로 띄운다. 메인 에이전트가 리뷰 요청을 잊어도 리뷰가 돈다.
  - 문서·`.harness/`만 바꾼 커밋, 첫 커밋·머지 커밋, rebase·cherry-pick 진행 중, 리뷰어 CLI가 없을 때는 생략한다. 실패해도 커밋은 그대로다.
  - 끄기: `harness.conf`의 `AUTO_REVIEW=0`. 한 번만 끄기: `HARNESS_NO_AUTO_REVIEW=1 git commit …`.
  - `dispatch.sh`는 같은 범위가 이미 리뷰 중이거나 끝났으면 다시 띄우지 않고 그 ID를 알려 준다(`RETRY=1`이면 띄운다).
  - `HARNESS.md` 2·3절을 자동 리뷰 기준으로 고쳤다(수동 `dispatch.sh review`는 훅이 없을 때·브랜치 전체를 볼 때만).
- **단일 벤더 비동기 리뷰**: 리뷰어가 메인과 같은 벤더이고 대체 슬롯(`ROLE_REVIEW_FALLBACK`)의 CLI가 설치돼 있지 않으면 대체 슬롯으로 바꾸지 않고 같은 벤더로 리뷰한다(전에는 설치되지 않은 CLI를 불러 실패했다). 교차 검증은 아니고 같은 구독 한도를 쓴다.
  - `configure.sh`: 메인과 같은 벤더를 리뷰어로 고르면 `ROLE_REVIEW_FALLBACK`을 비우고 한도 공유를 알린다. `doctor.sh`: CLI가 하나뿐이면 `[INFO]`로 보여 주고 설정 명령을 안내한다. 가이드에 프리셋 ⑦을 더했다.

**업데이트(`install.sh . --update`)**
- 새 파일 `scripts/stop-gate.sh`·`.githooks/post-commit`·`.codex/hooks.json`·`.agents/hooks.json`이 들어온다(이미 있는 훅 파일은 건드리지 않고 합칠 내용을 안내한다). `.gitignore`에 `.harness/.gate/`가 추가된다.
- **업데이트하면 코드 커밋마다 리뷰가 자동으로 돈다**(`core.hooksPath=.githooks`인 경우). 원하지 않으면 `harness.conf`에 `AUTO_REVIEW=0`을 둔다. 기존 훅 폴더를 쓰면 `post-commit`에 `.githooks/post-commit || true`를 더한다.
- `.claude/settings.json`은 사용자 파일이라 덮어쓰지 않는다. 키트 `.claude/settings.json`의 `hooks`(SessionStart·Stop)와 `deny` 2줄(`Edit(.codex/hooks.json)`·`Edit(.agents/hooks.json)`)을 직접 합친다(`doctor.sh`가 "검사 게이트 미연결"로 알린다).
- **옛 시크릿 위치 `../.secrets/<repo>.env`는 더 읽지 않는다.** 아직 거기 있으면 옮긴다: `mkdir -p ~/.config/harness/secrets && chmod 700 ~/.config/harness/secrets && mv ../.secrets/<repo>.env ~/.config/harness/secrets/`.

**빼기**
- `configure.sh`의 대화형 모드(인자 없이 실행하면 현재 설정과 사용법만 보여 준다)와 `--reset`(되돌리기는 `.harness/models.local.env` 삭제), `DISPATCH_THINKING`(thinking은 슬롯 `…:high`로 정한다), Gemini CLI 지원 종료 안내(예전 `gemini/…` 슬롯은 "지원하지 않는 프로바이더"로 실패), 옛 시크릿 위치 탐색. 모두 실사용·벤치 기록에서 쓰이지 않았다.

**고친 것**
- 지문 계산이 커밋 직후 같은 초에 바뀐 같은 크기 파일을 놓치던 문제(인덱스 사본의 수정 시각 보존), 대문자 `.MD` 문서도 지문에서 뺀다.

**검증**
- 기존 저장소 과제 2개에서 Claude 메인 10회: 절차(브랜치·커밋 전 검사·커밋·리뷰) 10/10, 세션 종료 시점 지문 == 통과 지문 10/10, 커밋당 자동 리뷰 1회·중복 0. 숨긴 테스트·안정성은 키트 없는 기준과 비교해 나빠지지 않았고 구현 비용 비율 중앙값은 1.13·1.06(목표 ≤1.25). 메인이 `check.sh`를 건너뛰고 끝내려던 2회는 게이트가 막아 `check.sh`를 통과시켰다.
- agy 메인(리뷰어 Claude): 커밋한 회차에서 자동 리뷰가 시작·도착했다. Claude만 설치한 환경에서 단일 벤더 자동 리뷰가 호스트·컨테이너 모두 동작했다.

**알려진 한계**
- Codex 메인은 이 프로젝트를 신뢰하고 `/hooks`에서 검사 게이트 훅을 한 번 승인해야 게이트가 돈다(`doctor.sh`가 안내). Codex 메인 동작은 훅 프로브로만 확인했다.

## v4.5.2 — 2026-12-06 · 브랜치·커밋·리뷰 요청을 묻지 않음
상시 로드 문서 91줄 / 8,885B → 91줄 / 8,983B(+98B).

**고친 것**
- 메인 에이전트가 구현 뒤 커밋·리뷰 단계를 건너뛰고 "커밋할까요?"·"브랜치를 만들까요?"라고 되묻던 문제(v4.5.0·v4.5.1 알려진 한계)를 해소했다. `HARNESS.md` 2절이 이제 "기본 브랜치(`main`·`master`)에는 직접 커밋하지 않고 첫 커밋 전에 작업 브랜치를 만든다. 브랜치 생성·태스크 커밋·직후 리뷰 요청은 미리 받은 승인"이라고 적는다. push·PR·병합은 이전처럼 사용자가 요청할 때만 한다. 1절의 브랜치 문장은 이 문장에 합쳐 뺐다.
- 검증: 기존 저장소 과제 2개에서 6회 실행해 6회 모두 브랜치 생성 → `check.sh` 통과 → 커밋 → 리뷰 요청을 되묻지 않고 마쳤다(변경 전에는 같은 과제에서 2회 중 2회 되물음). 숨긴 테스트·안정성은 키트 없는 기준과 비교해 나빠지지 않았다.

**알려진 한계**
- 첫 커밋 전에 작업 브랜치를 항상 만든다. 기본 브랜치에 바로 커밋하는 방식으로 일하거나 기본 브랜치 이름이 다르면(`develop` 등) 에이전트에게 그렇게 지시한다.
- 동작 확인은 Claude 메인으로만 했다(Codex·agy 메인은 측정하지 않음).

## v4.5.1 — 2026-12-04 · 리뷰 실패 원인 표시
상시 로드 문서는 그대로다(91줄 / 8,885B).

**고친 것**
- `review-status.sh`: 외부 에이전트가 결과 없이 끝나거나 판정 줄 없이 끝나 `!!`를 낼 때, `.harness/reviews/.logs/<ID>.log`의 마지막 실행 구간에서 원인으로 보이는 줄(할당량·429, 미로그인, 권한 거부, CLI 플래그 거절, `Error:`)을 바로 아래 한 줄로 보여 준다. 지금까지는 "결과 파일 없음"만 보여 로그를 따로 열어야 했다. 맞는 줄이 없으면 이전과 같다. `TROUBLESHOOTING.md`도 이 줄을 먼저 보도록 고쳤다(할당량·로그인 문제는 재실행해도 같으므로 사용자에게 알린다).

**테스트**
- 리뷰·태스크마다 전송되는 템플릿(`review.md`·`task.md`·`audit.md`)에 바이트 상한 검사를 넣었다(v4.5.0 크기 + 약 10%).

**알려진 한계 (v4.5.0과 같음 — v4.5.2에서 해소)**
- 메인 에이전트가 커밋·리뷰 단계를 건너뛰고 확인을 요청할 수 있다. `HARNESS.md`에 "커밋·리뷰는 미리 해 둔 명시적 요청"이라는 문장을 넣어 시험했지만 2회 중 1회는 "`main`이라 브랜치가 먼저 필요하다"는 다른 이유로 다시 물어서 넣지 않았다. 커밋과 브랜치 허락을 함께 다루는 방법을 다음 버전에서 검토한다.

## v4.5.0 — 2026-12-04 · 빼기 정리 · 시크릿 기본 위치 변경 · experimental 분리
실사용·벤치 기록으로 각 구성 요소가 실제로 쓰였는지 감사하고, 쓰이지 않은 것은 코어에서 빼냈다. 상시 로드 문서는 111줄 / 10,779B → **91줄 / 8,885B**, 코어 `scripts/`(+`install.sh`)는 약 3,700줄 → 약 2,500줄.

**보안 (업데이트 필요)**
- **기본 시크릿 위치를 `../.secrets/<repo>.env` → `~/.config/harness/secrets/<repo>.env`로 바꿨다.** Claude Code(2.1.332 실측)는 `deny`의 `../` 상대 경로를 적용하지 않아, 키트의 `Read(../.secrets/**)`·`Edit(../.secrets/**)`가 옛 기본 위치를 전혀 막지 못했다(`Read` 도구·`cat`·`python3` 모두 읽힘). `~/`·절대 경로(`//`) 표기는 막힌다.
  - 옛 위치 파일은 읽기 대체 경로로 계속 쓰인다(값을 잃지 않음). `env-check.sh`·`doctor.sh`가 경고와 함께 옮기는 `mv` 명령을 보여 주고, `init-secrets.sh`는 옛 파일만 있으면 빈 새 파일을 만들지 않고 같은 안내로 멈춘다.
  - **업데이트**: `mkdir -p ~/.config/harness/secrets && chmod 700 ~/.config/harness/secrets && mv ../.secrets/<repo>.env ~/.config/harness/secrets/`. `.claude/settings.json`의 `../.secrets` 항목은 효과가 없으므로 지워도 된다.
  - `.env` 차단 범위를 README에 실측대로 적었다: `Read`·`cat`·`grep`·`cp`는 막히고, `python3 -c open(...)`·`source`·`< .env` 같은 간접 읽기는 막히지 않는다.
- `env-check.sh`: 시크릿 파일이 `deny` 범위(`~/.config/harness/secrets/`) 밖에 있으면 경고한다. `doctor.sh`·`install.sh`: `.gitignore`가 `.claude/settings.json`을 제외하면 경고한다(차단 규칙이 팀·리뷰어와 공유되지 않음).

**빼기 — 코어에서 옮기거나 뺀 것**
- `experimental/`로 이동(설치·`--update`가 복사하지 않음, [`experimental/README.md`](./experimental/README.md)대로 직접 켬): Jev 의사결정 레이어(`decide.sh`·`gate-questions.json`), 리뷰 자동 라우팅(`gate-commit.sh`, `dispatch.sh --auto`·`AUTO_ROUTE`), 계측 집계(`metrics.sh`), 팀 시크릿 배포(`pull-secrets.sh`), paseo 어댑터, 커스텀 어댑터 예시, `guides/decider-and-metrics.md`. `configure.sh`의 `--decider`·`--mode`와 paseo 질문은 없어졌다. 계측 원자료(`.harness/metrics/*.jsonl`)는 계속 남는다.
- 팩으로 이동: `smoke.sh`·`smoke.d/` → `packs/app`(설치 때 `START_CMD`를 감지하면 자동 설치, `ui` 팩이 함께 설치), `stack-run.sh` → `packs/monorepo`(`--write-stacks`면 자동 설치). `--update`는 설치된 두 팩의 스크립트도 갱신한다.
- 제거: `probe.sh`, 서브에이전트 정의 `.claude/agents/{runner,researcher}.md`(`--update`가 `.harness/.bak/`으로 옮김).
- `AGENTS.md`: 3절(빈 실측표) 한 줄로, 7절 "유지할 문서는 코드와 함께 갱신" 삭제(요청 없는 문서 갱신을 유도했다), 자리 표시 줄 정리. `HARNESS.md`: 서브에이전트·모델 티어·`/usage`·`--auto` 문장 삭제, NEXT.md 갱신은 여러 태스크를 이어 갈 때만. `NEXT.md` 템플릿: 쓰이지 않은 SCEN·SPEC·DOCS·타임박스·사용량 절 삭제.

**고친 것**
- `test.sh`(→ `check.sh`): JUnit XML이 없어도 러너 요약 줄(cargo·pytest·unittest·jest·vitest)에서 통과 수를 한 줄 요약에 붙인다(로그를 다시 여는 턴을 줄인다).
- 리뷰 템플릿: 과제 명세 밖 제안(추가 방어·설계 변경)은 MINOR, 명세와 충돌하는 제안은 적지 않는다. "함께 바뀌어야 할 파일"에서 문서를 뺐다.
- Rust 자동 감지 `LINT_CMD`에서 `-D warnings`를 뺐다(저장소 CI보다 엄격해 설치 직후 첫 검사가 실패할 수 있었다).
- `HARNESS.md`: 여러 커밋이 될 기능 작업은 브랜치에서, 티켓 구현은 `/tdd` 스킬이 있으면 그것으로(삭제한 줄 안에서 추가).
- `doctor.sh`: 상시 로드 표시에 프로젝트 기준(`AGENTS.md` 150줄)과 키트 템플릿 상한(125줄 / 12,000B)을 구분해 적는다. `install.sh`: 기존 `.env.example`에 비밀로 보이는 키가 값과 함께 있을 때만 "빈 값으로 적는다" 안내를 낸다.
- 테스트를 코어(`tests/smoke-kit.sh`)·팩(`packs/tests/`)·experimental(`experimental/tests/`)로 나눴다. 공통 틀은 `tests/lib.sh`, 한 번에 돌리기는 `tests/all.sh`. CI도 세 묶음을 돈다.

**버그 수정 (v4.4.2 이후)**
- agy 리뷰어에 모델을 고정하면 리뷰가 실패하던 문제: agy 모델 ID는 effort를 접미사로 가진다(`…-low`·`-medium`·`-high`·`-xhigh`). 접미사와 다른 `--effort`를 함께 주면 agy가 실행을 거절해 결과 파일이 생기지 않았다(40줄 이하 커밋의 자동 `low`, `--auto`의 `low`·`high`, `DISPATCH_THINKING`). 이제 접미사가 있으면 `--effort` 대신 같은 계열의 `low`·`medium`·`high` 변형으로 바꾼다. 변형이 없을 수 있는 `xhigh`·`max`는 고정 모델 그대로 두고 thinking을 무시한다(리뷰 로그에 남는다). `default` 모델은 이전과 같다.
- 키트 저장소에서 `scripts/check.sh` 뒤 `tests/smoke-kit.sh`의 "개인·사내 흔적" 검사가 실패하던 문제: gitignore된 실행 산출물(`.harness/test.log`)의 절대 경로를 잡았다. 이제 git 저장소에서는 추적 파일과 커밋될 수 있는 미추적 파일만 본다.
- `dispatch.sh task LESSON`이 리뷰 원문을 읽지 못해 교정 승격이 빈 결과로 끝나던 문제: task 에이전트는 커밋을 체크아웃한 worktree에서 도는데 `.harness/reviews/`는 gitignore 대상이라 worktree에 `reviews/done/`이 없었다. 메인 저장소 경로를 읽으려 하면 헤드리스 권한에서 거부됐다. 이제 `task`는 worktree를 만든 직후 `reviews/done/`을 복사한다(무시 대상이라 worktree 변경으로 잡히지 않는다). `review`·`audit`는 이전과 같다.

**문서 수정 (v4.4.2 이후)**
- 검증 스킬 경로 통일: `AGENTS.md` 0절 예시를 `.agents/skills/verify-<app>/` → `.claude/skills/verify-<app>/`로 바꿔 `guides/skills.md`(메인이 Claude일 때의 권장 위치)와 맞췄다. 메인이 codex·agy면 `.agents/skills/verify-<app>/`를 쓴다고 가이드에 적었다.

**알려진 한계**
- 메인 에이전트가 Claude Code 기본 규칙("사용자가 요청할 때만 커밋")을 우선해, 구현 뒤 `check.sh`·커밋·`dispatch.sh review` 단계를 건너뛰고 커밋할지 되물을 수 있다(벤치 B군 6회 중 2회). 이때는 교차 리뷰가 돌지 않으므로 커밋과 리뷰를 지시하면 된다. 수정은 다음 버전에서 검토한다. (v4.5.2에서 해소)

## v4.4.2 — 2026-12-01 · 설정 도우미 · 문제 해결 가이드 · 버전 표시 · 백업 통합 · README 개편
처음 쓰는 사람이 설치·구조 이해·모델/오케스트레이터 설정을 짧게 끝내고, 운영 중 문제를 에이전트가 안전하게 스스로 풀 수 있게 했다. 상시 로드 문서(111줄)는 그대로다.

**새 기능**
- `scripts/configure.sh`: 개인 설정 도우미(0토큰·jq 불필요). 팀 `models.env`는 건드리지 않고 `.harness/models.local.env`만 키 단위로 고친다(사용자 주석·다른 변수 보존, `export`·중복 정의는 한 줄로 정리).
  - 대화형(설치된 CLI 감지 → 번호 선택, Enter = 추천값) · 1줄 플래그(`--main`·`--review`·`--audit`·`--task`·`--fast`·`--orch`·`--decider`·`--mode`) · `--show`(실효 값·출처·실제 교차 리뷰 슬롯) · `--dry-run` · `--reset`(`.harness/.bak/<시각>/`에 백업 후 삭제).
  - 입력 검증: `agy` → `antigravity` 정규화, `gemini`·`google` 슬롯 차단, 셸 특수문자 차단(exit 2). 같은 벤더 리뷰·cli 어댑터가 무시하는 thinking(`codex:max`, `claude`·`agy:minimal`) 경고.
  - `--decider jev`는 비어 있으면 직접 API 주소를 함께 기록하고, 키는 `.env.example`이 아니라 저장소 밖 시크릿 파일에 넣도록 안내한다. 저장 뒤 `doctor.sh --cli`로 바로 확인한다.
- `.harness/TROUBLESHOOTING.md`: 에이전트용 문제 해결 가이드(상시 로드 0바이트, 프로젝트에 복사·`--update`로 갱신). 진단 순서·하지 말아야 할 우회·증상별 해결 표. `doctor.sh`(WARN·FAIL)·`review-status.sh`(`!!`)·`dispatch.sh`(설정·실행 실패)가 문제가 있을 때만 이 경로를 알린다.
- `.harness/VERSION`: 설치된 키트 버전. `doctor.sh` 첫 줄(`harness-kit v4.4.2`), `metrics.sh --share` 환경 줄(`kit=4.4.2`), `install.sh --update`의 `v<이전> → v<새 버전>`(없으면 `unknown`)에 쓰인다.
- `install.sh --main <벤더> --review <슬롯> --orch <이름>`: 설치와 함께 개인 설정을 만든다(`--dry-run`이면 대상 기준 미리 보기만, 키트 폴더의 개인 설정은 읽지 않는다). 확인 출력은 마지막에 한 번만. `--update`와 함께 쓰면 exit 2.
- `install.sh` 대화형: 설치 끝 교차 리뷰 CLI 점검에 `[WARN]`이 있거나 `paseo`가 있으면 설정을 지금 맞출지 한 번만 묻는다(이미 `models.local.env`가 있으면 묻지 않음). paseo 안내는 아직 `ORCH_BACKEND=paseo`가 아닐 때만 낸다.

**변경**
- **업데이트 백업 위치**: `--update`가 `<파일>.bak` 대신 **`.harness/.bak/<YYYYMMDD-HHMMSS>/<원래 경로>`** 한 곳에 모아 백업한다(같은 초면 `-1`·`-2`). `.gitignore` 필수 줄에 `.harness/.bak/` 추가(11 → 12줄). **이전 버전 업데이트가 남긴 `*.bak` 파일은 옮기지 않으니 확인 후 직접 지운다.**
- `kit_owned`에 `.harness/TROUBLESHOOTING.md`·`.harness/VERSION` 추가. `guides/`는 키트 저장소 전용(`EXCL_TOP`).
- `scripts/doctor.sh`: 설치된 `claude`·`codex`·`agy`(paseo 사용 시 `paseo`) 버전 첫 줄 표시(3초 제한, 실패·빈 출력은 `version unknown`). 시크릿 점검 WARN·FAIL 내용을 최대 5줄 연계 출력(건수는 한 번만). 리뷰어 전역 스킬 20개+ 경고 때 `[OK] 외부 스킬`을 함께 내지 않는다.
- `scripts/env-check.sh` 5절: 시크릿 폴더에 더해 `.env` 읽기 차단(`Read(…/.env)`·`Read(…/.env*)`)을 확인한다. `.env.example`·`.env.local`만 있는 규칙은 빠진 것으로 본다. 프로젝트·로컬·전역 설정 중 한 곳에 있으면 된다.
- 이슈 템플릿 "실측 지표 공유": `render: text`를 빼 `--share` 출력의 코드블록이 이중으로 감싸지지 않게 했다.

**문서**
- README를 508줄에서 313줄로 줄이고 "어떻게 돌아가나요?"(역할 표·흐름도·파일 지도)를 맨 앞에 두었다. 스크립트가 가리키는 README 절 제목은 그대로 유지한다.
- `guides/skills.md`(설치 위치 실측표·선별 설치 명령·단계별 접점·1사이클 워크스루·복붙 프롬프트 3종·`doctor.sh` 경고 해결), `guides/custom-models-orch.md`(프리셋 6종·FAQ 5종·튜닝 변수·어댑터 4단계), `guides/decider-and-metrics.md`(의사결정 레이어·metrics·고급 옵션)로 상세를 옮겼다.
- `examples/custom-orch.sh`: 커스텀 오케스트레이터 어댑터 스캐폴드(필수 함수 6개, source 전용).

**테스트**
- `t_configure` 추가, 설치·업데이트(백업 위치·버전 전환·산재 `*.bak` 0건)·doctor(버전·차단 규칙·가이드 안내)·`t_meta`(`VERSION` == README 버전, 문서 상대 링크, README 절 참조 유효성) 확장. 호스트 `CODEX_HOME`과 격리.

## v4.4.1 — 2026-12-01 · codex 리뷰 세션 미저장 · 외부 스킬 연계 · 실측 제보
codex·agy 리뷰어의 컨텍스트를 claude(v4.3)처럼 줄일 수 있는지 실측했다. 검출 유지를 입증한 것만 넣었고, 외부 스킬(맷 포콕 skills · pstack)은 실제 `SKILL.md` 본문을 확인해 하네스와 맞물리는 지점만 안내한다.

**변경**
- `codex` 리뷰어: `codex exec --ephemeral` — 리뷰 대화(diff·읽은 소스 원문, 리뷰 1건에 수백 KB)를 `~/.codex/sessions`에 남기지 않는다. 모델 입력은 바뀌지 않는다(켜고 끈 실행의 입력 토큰 동일). `codex-cli` 0.172.0에서 검증했고, 플래그를 모르는 구버전은 `unknown option`으로 실패한다 → `codex update`.
- `scripts/doctor.sh` 7절 "외부 스킬"(감지만, 지우거나 설정을 바꾸지 않음):
  - 하네스와 충돌하는 스킬(`poteto-mode`·`swarm`·`arena`·`setup-pstack`·`implement-spec`·`interrogate`, 본문으로 판별한 맷 포콕 `code-review`)을 경로와 함께 `[WARN]`.
  - 검증 스킬(`.agents`·`.claude`·`.cursor/skills/verify-*`)이 있는데 `VERIFY_CMD`·`START_CMD`가 둘 다 비면 `[WARN]`.
  - 리뷰어가 `codex`·`agy`이고 그 리뷰어가 읽는 전역 스킬이 20개 이상이면 `[WARN]`.
  - 탐색: `~/.agents`·`~/.claude`·`$CODEX_HOME`·`~/.gemini/config`(agy 경로)의 `skills`, Claude 플러그인 캐시, 프로젝트 `.agents`·`.claude`·`.cursor/skills`.
- `scripts/metrics.sh --share`: 리뷰 ID를 뺀 리포트 + 환경 한 줄(OS·bash·오케스트레이터·의사결정 레이어)을 ```` ```text ```` 블록으로 출력한다. 읽기 전용·네트워크 없음. `--model`과 함께 쓸 수 있다.

**시험했으나 넣지 않음** (실제 프로젝트 저장소의 커밋 리뷰로 대조군과 같은 날 비교)
- `--disable plugins/apps/browser_use/computer_use/hooks`: 짧은 프로브 입력 -14%였지만 실제 리뷰 입력은 줄지 않았고, 같은 커밋에서 대조군이 2/2 찾은 MAJOR를 0/3 놓쳤다. 표본이 작아 단정할 수는 없지만 검출 유지를 입증하지 못했다.
- `-c 'mcp_servers={}'`: `-c`로 넣은 서버는 막지만 **`config.toml`에 등록된 MCP 서버는 막지 못한다**(설정 병합). 서버별 `-c mcp_servers.<이름>.enabled=false`는 동작하지만 전역 MCP 서버가 없는 환경에서 효과를 잴 수 없어 후보로 남긴다.
- `--disable skill_search`·`--enable skip_host_skill_discovery`: 스킬 설명 주입에 효과 없음. `omit_skill_descriptions`는 효과가 있지만 개발 중 기능이라 넣지 않는다.
- `agy`: `--disable-slash-commands`로는 스킬 목록(플러그인 포함)이 빠지지 않고, 스킬을 끄는 옵션이 없다. 설치 위치 안내로 대응한다.

**문서**
- README 레시피 "D. 외부 스킬과 함께 쓰기": 리뷰어별 스킬 설치 위치 실측표(더미 스킬 50개 기준 호출당 codex +3,221 · agy +3,806 토큰, `~/.claude/skills`는 둘 다 읽지 않음), 단계별 접점(설계 `grill-with-docs` → 명세 `to-spec` → 티켓 `to-tickets` → `tdd`, 검증 `create-verification-skill`, 교정 `correct`), 쓰지 않는 스킬과 이유, `MD_ALLOW_RE` 안내. 고급 옵션에 있던 외부 스킬 한 줄은 이 절로 옮겼다.
- README "새 빈 프로젝트에서 시작할 때": 스킬을 함께 쓰는 시작 프롬프트.
- README "설치": `codex` 리뷰어 검증 버전(0.172.0).
- CONTRIBUTING "실측 제보": `metrics.sh --share` 공유와 실패 로그 추출 미적중 제보 방법.

**키트 저장소**
- `.github/ISSUE_TEMPLATE/`: "실측 지표 공유"·"실패 로그 추출 미적중" 이슈 템플릿(`.github`는 설치 시 복사하지 않음).
- 테스트: `t_orch_cli`에 `--ephemeral` 1개, `t_doctor`에 외부 스킬 감지 14개(격리 `HOME`), `t_decider_jev`·`t_review_metrics`에 `--share` 13개.

## v4.4.0 — 2026-12-01 · Rust 실패 로그 추출 · 외부 코퍼스로 검증한 후보 정리
공개 레포 4곳(TypeScript 2 · Python 1 · Rust 1, AI 공동 작성 커밋이 많은 프로젝트)과 그 CI 실패 로그로 v4.4 후보를 먼저 검증했다.
채택 기준을 넘은 것만 넣었고, 두 후보는 시험 결과 넣지 않았다.

**변경**
- `extract_errors`: Rust 패닉 줄(`thread '…' panicked at 위치:`)을 1순위 오류로 인정하고, 바로 다음 줄(패닉 메시지)을 그 아래에 붙인다.
- `extract_errors`: cargo 진행 줄(`Compiling`·`Checking`·`Downloaded`·`Documenting`·`Fresh` + 크레이트 + `v버전`)은 크레이트 이름에 `error`가 들어 있어도(`quick-error` 등) 오류로 보지 않는다 — 예산을 먼저 써서 실제 패닉이 밀려나던 오탐.
- 실측(공개 Rust 레포의 CI 실패 로그 3건, 규칙을 만들 때 본 표본이라 참고치): 근본 원인 줄 포함 0/3 → 3/3.

**시험했으나 넣지 않음**
- Jev 실패 로그 선별(`triage.sh`): 공개 레포 CI 실패 로그 23건(TS 8 · Python 8 · Rust 7, 근본 원인 라벨을 먼저 고정)에서 `extract_errors` 52.2% vs Jev 선별 50.0%(2회 평균), 오선택 42~45%. 병목은 판단이 아니라 후보 선정(앞쪽 잡음이 예산을 다 씀)이었다. 구현하지 않는다.
- 질문 분할(`changes_input_validation`·`changes_external_contract`를 외부 경계 / 코드 안쪽으로 분리): 사전 등록한 기준으로 외부 레포 259커밋 v1·v2 각 2회 비교 — 애매 비율이 오히려 올랐고(`external_contract` 19.7% → 32.0%) 라우팅이 바뀐 커밋은 1건뿐이었다. 질문은 v4.3 그대로(버전 1).
- 남은 개선 후보: 실패 로그가 길 때 끝 쪽(테스트 러너 요약)을 우선하는 규칙. 컴파일러는 첫 오류가 원인인 경우가 많아, 실제 로컬 실패 로그를 모아 별도 평가셋으로 확인한 뒤 결정한다.

**문서**
- CHANGELOG의 실측 출처 표기를 프로젝트 이름 대신 "공개 모노레포"로 정리했다.

**키트 저장소**
- `tests/fixtures/logs/cargo-test.log`(합성): 경고·진행 줄 뒤의 cargo test 패닉. `t_extract_errors`에 패닉 줄·메시지·진행 줄·예산 3줄 검증 8개.

## v4.3.0 — 2026-12-01 · claude 리뷰어 컨텍스트 축소 · 질문 버전 · enforce 기준 현실화 · javac 설명 줄
claude 리뷰어 1회 입력이 85만~130만 토큰이던 원인은 diff가 아니라 기본 컨텍스트였다. 실측(`claude 2.1.332`, `stream-json`)에서
리뷰어가 쓰지 않는 사용자 전역 스킬·슬래시 커맨드 목록이 첫 호출 직후 비동기로 붙어(`commands_changed`) **2번째 호출부터 매 턴 ~11.6만 토큰**을 더했다.

**변경**
- `cli` 어댑터 claude 리뷰어: `--disable-slash-commands --strict-mcp-config --mcp-config '{"mcpServers":{}}' --no-session-persistence --no-chrome`.
  프로젝트 `CLAUDE.md`·`.claude/settings.json`(deny)은 그대로 읽는다(카나리 문구 출력·`.env` Read 거부로 확인).
- 실측(공개 모노레포 리뷰 3건, v4.2.1 32KB 기준선 대비): 입력 합계 3,760,615 → 736,891(**-80%**), 비용 $5.18 → $1.23(**-76%**), 턴당 입력 -66~-81%, 판정 `FIX_REQUIRED` 3/3·MAJOR 9 → 9, 모델 불변.
  **절감 폭은 사용자의 전역 스킬·MCP·플러그인 설정 크기에 비례한다.**
- 검토 후 제외: `--setting-sources project`(추가 절감 ~1%, 사용자 `model`·`env`·`apiKeyHelper`까지 건너뜀), `--safe-mode`(프로젝트 `CLAUDE.md`를 읽지 않음), `--bare`(OAuth 미사용 → 구독 환경 실행 불가).

**질문 버전 추적**
- `gate-questions.json`에 최상위 `"version": 1`. `gate-commit.sh`가 `decisions.jsonl`에 `questions_version`을 남긴다(jq 없이 읽음, 없으면 1).
- `metrics.sh`: 모델 버전과 나란히 질문 버전 변경을 감지해 `!! 질문 버전 변경 감지`를 출력하고, 2~5절은 현재 모델 + 현재 질문 버전 기록만 집계한다. `questions_version`이 없는 옛 기록은 1로 본다(jq 1.5 호환).
- 질문 문구는 바꾸지 않았다(버전 1 유지 → 기존 누적치 그대로). 정제안(v2: `changes_input_validation`·`changes_shared_state` false 기준에 적용 경계 한 문장)을
  공개 모노레포 194커밋 홀수(분석)/짝수(평가) 분할로 실측했으나 평가용 2회 평균이 합격 기준에 못 미쳐 보류했다:
  `input_validation` 17.9% → 15.5%(-2.4%p, 실행 간 잡음 수준), `shared_state` 26.6% → 20.7%(-5.9%p, 목표 15% 미만 미달). 부작용 가드는 모두 통과.

**`enforce` 전환 기준 현실화 (README "의사결정 레이어")**
- 194커밋 실측에서 하향 제안은 약 1~1.5%라 예전 기준(하향 15건)은 1,000커밋 이상이 필요해 사실상 도달할 수 없었다.
- `escalate`를 장기 권장 운영 모드로 명시. `enforce`는 현재 모델·질문 버전에서 하향 제안 5건 이상 리뷰 완료·BLOCKER·MAJOR 0건 + 표본 수동 확인 + 폴백률 5% 미만 + 지연 p95 ≤ `DECIDER_TIMEOUT_SEC / 2`일 때만. 5건에 약 330~500커밋이 필요하다고 함께 적었다.

**`extract_errors`: javac 설명 줄**
- 1순위 오류 줄 다음 4줄(빈 줄 제외) 안의 들여쓴 진단 설명 줄(`symbol:`·`location:`·`required:`·`found:`·`reason:`·`where:`·`note:`)을 최대 2줄까지 그 오류에 붙이고, 오류 줄을 채택한 직후 2·3순위보다 먼저 예산을 잡는다. 출력은 원래 줄 순서.
- javac는 오류 → 소스 줄 → 캐럿 줄 → `symbol:` 순이라 "바로 다음 줄"만 보면 붙지 않는다. 소스·캐럿 줄은 예산 절약을 위해 뽑지 않는다. 실전 검증(Gradle/Java)에서 `cannot find symbol`의 `symbol: method …` 줄이 빠지던 문제.

**호환**
- `claude` CLI 2.1.332 이상(실측 검증 버전). 2.1.274 미만은 빈 `--mcp-config` + `--strict-mcp-config`에서 첫 턴이 `MCP_TIMEOUT`까지 지연되고, 2.1.274~2.1.331은 플래그 지원을 확인하지 않았다. 플래그를 모르는 구버전은 리뷰가 `unknown option`으로 실패한다 → `claude update`. 버전 감지·폴백은 넣지 않았다.

**키트 저장소**
- `tests/smoke-kit.sh` `t_orch_cli`: 컨텍스트 축소 플래그 5종과 `--mcp-config` 값 순서.
- `tests/smoke-kit.sh` `t_decider_jev`: `questions_version` 기록, 필드 없는 옛 기록 = 1, 버전 변경 감지·현재 버전만 집계.
- `tests/smoke-kit.sh` `t_extract_errors`: javac `symbol:`·`location:`이 오류 줄 바로 아래, 예산 4줄에서도 경고보다 우선, 탐색 창 밖은 붙이지 않음.

## v4.2.2 — 2026-12-01 · agy 리뷰어 완주율
실전 검증(공개 모노레포)에서 agy 리뷰가 허용 목록 밖 `find`를 쓰다 거부되어 빈 응답으로 끝났다(`grep`을 허용한 뒤에도 다른 명령으로 재발).
모델이 고를 읽기 명령을 모두 허용 목록에 넣을 수는 없어 두 겹으로 막는다.

**변경**
- agy 프롬프트 끝에 쓸 수 있는 수단을 적는다: 허용된 터미널 명령 목록과 내장 읽기 도구(`find_by_name`·`grep_search`·`list_dir`·`view_file`). 실측: 같은 커밋 리뷰가 거부 없이 완료(도구 23회).
- 실행기: 명령 거부(`denied_actions`) 뒤 판정 줄 없이 끝나면 같은 대화(`--conversation <id>`)로 "허용된 수단으로 끝까지 마쳐라"를 1회 다시 보낸다. 실측: 일부러 거부를 유도한 작업이 재요청 1회로 완료.
- 사용량 기록: agy는 재요청까지 합산(턴·토큰)하고 `retries`를 남긴다(result 이벤트가 없으면 0). 도구 호출은 단계 번호+명령으로 중복을 가린다(재요청 턴의 번호 겹침 대비).
- 실측(공개 모노레포 검증): 패치 후 실제 agy 리뷰 13건 전부 완주(`retries=0`), 거부를 일부러 유도한 작업은 재요청 1회로 완주.

**키트 저장소**
- `tests/smoke-kit.sh` `t_antigravity`: 거부 뒤 빈 응답 → `--conversation`으로 1회 재요청·합산 기록, 프롬프트 안내문.

## v4.2.1 — 2026-11-30 · 리뷰 첨부·리뷰어 사용량 계측 · Gemini CLI → Antigravity(agy)
v4.2.0에서 올린 첨부 예산(32KB)의 효과를 실제 리뷰로 확인할 수 있게, 리뷰마다 첨부 방식과 리뷰어 사용량을 기록한다.
deprecated된 Gemini CLI 대신 Antigravity CLI(`agy`)를 지원한다. 상시 로드 문서는 줄었다(111줄 / 10,779바이트).

**추가**
- `dispatch.sh review`: 첨부 방식(`full`·`selective`·`none`·`noise`)·전체/첨부 파일 수·첨부 바이트·예산·미첨부 수·프롬프트 크기를 `.harness/metrics/dispatch.jsonl`에 남긴다(`DRY_RUN` 제외, jq 불필요).
- 리뷰어 사용량 `.harness/metrics/reviewer-usage.jsonl`(jq가 있을 때, `REVIEW_USAGE=0`이면 끔): 턴·도구 호출·`git diff` 호출·토큰·비용.
  - `cli` 어댑터: claude `--output-format stream-json --verbose`, codex `--json`, agy `stream-json`의 이벤트를 실행기(`orch.d/_cli-run.sh`)가 센다.
  - `input_total` = 리뷰어가 처리한 입력 합계(캐시 포함)로 의미를 맞췄다: claude 입력+캐시 생성+캐시 읽기, codex `input_tokens`(캐시 포함 값), agy 입력+캐시 읽기.
  - paseo: 어댑터 선택 함수 `orch_usage`를 `review-status.sh --done`이 부른다. `paseo logs --json`으로 도구·`git diff` 호출·응답 수를 남기고, 토큰은 paseo가 마지막 턴 값만 주므로 `last_turn_usage`에 참고용으로 둔다(`input_total`은 비움).
  - claude·agy 형식은 실제 CLI(claude 2.1.332·agy 1.5.20)로 확인했다. codex 이벤트는 실사용 미검증이라 관대하게 읽고, 최종 메시지 파일이 비면 이벤트의 마지막 `agent_message`를 응답으로 쓴다.
  - claude는 `result` 이벤트의 응답을 쓰고 `is_error`면 결과로 저장하지 않는다. `result` 이벤트가 없으면 표준 출력을 그대로 응답으로 쓴다. jq가 없으면 claude·codex는 예전처럼 텍스트 모드로 띄운다.
- `scripts/metrics.sh` 6절: **슬롯(리뷰어)별로 나눠** 첨부 방식별 리뷰 수·첨부 바이트·미첨부 수와 리뷰어 턴·도구·`git diff`·입력 합계·출력 평균, BLOCKER·MAJOR가 나온 리뷰 비율을 보여 준다. 사용량 기록이 없는 슬롯은 따로 적는다. 의사결정 레이어 없이도(`DECIDER_PROVIDER=none`) 나온다.
- **Antigravity(agy) 리뷰어** `antigravity/<model>`(별칭 `agy/<model>`): `agy --mode plan --sandbox --settings <허용 목록>`(허용 목록은 아래).
  - 실측: plan 모드는 작업 폴더 쓰기·허용 목록 밖 명령을 비대화형에서 거부했다. 기본 모드는 `touch`·파일 쓰기가 실행되어 쓰지 않는다(plan 외 모드는 어댑터가 막는다).
  - `-p` 텍스트 모드는 표준 입력을 읽지 않아, 프롬프트는 `--input-format stream-json`으로 `{"event":"user","message":{"role":"user","content":…}}` 한 줄을 표준 입력에 넘긴다(인자에 diff가 보이지 않게). jq 필요.
  - 교차 검증 벤더는 `antigravity`. agy가 claude·gpt 모델을 띄우면 그 벤더로 본다(`slot_vendor`, `lib.sh`로 옮겨 `doctor.sh`와 공유).
  - 허용 목록: `git diff/log/show`·`grep`·`ls`·`cat`·`head`·`tail`·`wc`. agy는 비대화형에서 거부를 당하면 빈 응답으로 끝나 리뷰가 실패하므로(실측: 리뷰 템플릿의 `grep -rn`이 거부됨) 읽기 명령을 함께 허용한다. 복합 명령(`&&`·`;`)은 부분마다 검사된다(실측). `rg`(`--pre`)·`find`(`-exec`)·`sed`(`-i`)·`git grep`(`-O`)은 명령을 실행할 수 있어 넣지 않는다.

**보안**
- **git 보호막**(`orch.d/_cli-run.sh`): 리뷰어에게 허용한 `git diff/log/show`의 `--output=<경로>`로 작업 폴더 밖에도 파일을 쓸 수 있었다(agy `--sandbox`로도 막히지 않음 — 실측). `git grep -O<명령>`·`--open-files-in-pager=<명령>`은 명령을 실행한다(검수에서 발견, 축약 `--op=`·묶음 `-nO…`도 실행됨 — 실측). 실행기가 리뷰어 CLI의 PATH 맨 앞에 이 옵션들을 거부하는 `git` 래퍼를 둔다. 허용 목록은 `git …`으로 시작하는 명령만 통과시키므로 `/usr/bin/git` 직접 호출은 허용 목록에서 막힌다. claude는 CLI가 스스로 `--output`을 거부했고(실측), codex는 OS 읽기 전용 샌드박스를 쓴다.

**변경**
- Gemini CLI 지원 종료: `gemini/<model>` 슬롯은 `antigravity/<model>`로 바꾸라는 안내와 함께 실패한다. `MAIN_VENDOR="gemini"`는 `antigravity`로 간주한다.
- `GEMINI.md`를 키트에서 뺐다(agy는 `AGENTS.md`를 자동으로 읽는다 — 실측). 이미 설치된 프로젝트의 `GEMINI.md`는 `--update`가 지우지 않는다.
- `doctor.sh --cli`: 설치 CLI 점검을 claude·codex·agy로 바꾸고, 벤더(교차 검증)와 실행 명령(`agy`)을 구분해 판정한다. gemini 슬롯이면 예전 `gemini` 바이너리가 남아 있어도 지원 종료를 알리고(보조 슬롯 포함) 바꿀 예시를 보여 준다.
- `orch.d/paseo.sh`: `agy/<model>` 별칭도 받는다(모드 `auto`, `--provider antigravity`로 넘김).

**키트 저장소**
- `tests/smoke-kit.sh` `t_review_metrics`(codex `--json`·claude `stream-json` 더미, `is_error`, `DRY_RUN` 미기록, 슬롯별 6절, jq 없는 경로), `t_antigravity`(읽기 전용 플래그·허용 목록·표준 입력 NDJSON·프롬프트 비노출·`status` 오류·gemini 안내·plan 외 모드 차단·`REVIEW_USAGE=0`·벤더 판정·paseo `orch_usage`).

## v4.2.0 — 2026-11-30 · 0토큰 메인 컨텍스트 보호 · 대형 diff 선별 인라인
메인 세션이 실패 로그를 통째로 열거나 같은 실패를 반복하는 비용과, 큰 diff에서 리뷰어가 `git diff`를 여러 번 부르는 비용을 줄였다.
전부 0토큰 규칙이라 `DECIDER_PROVIDER="none"`에서도 동작한다. 상시 로드 문서는 그대로다(111줄 / 10,781바이트).

**추가**
- `scripts/lib.sh` `extract_errors`: `check.sh`·`test.sh`(JUnit XML이 없을 때)·`verify.sh`·`smoke.sh`가 같은 방식으로 실패 로그의 핵심 15줄을 뽑는다.
  - ① 오류 줄 → ② `파일:줄` 위치 줄 → ③ 경고 줄 순으로 채우고 원래 순서대로 출력한다. 위치가 있어도 경고 줄은 ③이고, 본문에 `error` 단어가 있어도(`Missing error handling`) 명시적 오류 표지가 없으면 ③이다.
  - 줄은 200바이트로 자르되 끝의 불완전한 UTF-8 조각은 지운다(한글이 깨지지 않게).
  - 소문자 `error`(ESLint·tsc·javac·rustc)와 이름 끝 `Error:`(`AssertionError`·`TypeError`)를 잡는다. 단독 `expected`는 잡음이라 `expected … but was`만 본다.
  - 들여쓴 오류 줄을 뽑으면 바로 위 경로 헤더 줄(ESLint stylish의 파일 경로)도 함께 뽑는다.
- `scripts/loop-guard.sh`: 같은 원인의 실패가 3회 연속이면 `[loop-guard]` 한 줄로 알린다(LINT·ARCH·TEST·TEST_LIVE·VERIFY·SMOKE 단계별, 통과하면 초기화).
  - 서명: 요약 줄(`FAILURE: Build failed`·`✖ N problems` 등)을 빼고 경로·줄 번호·숫자·UUID·16진수를 정규화해 정렬한 뒤 해시한다. `클래스.메서드 — 메시지`는 테스트 이름을 그대로 둔다.
  - `.harness/metrics/loop-<단계>`에 `<해시> <횟수>`만 저장한다. `LOOP_GUARD_THRESHOLD`(기본 3).
- `scripts/dispatch.sh review`: 300줄·32KB를 넘는 diff를 통째로 포기하지 않고 핵심 파일 diff를 32KB 안에 골라 첨부한다.
  - 테스트·문서·CI·스냅샷·바이너리를 먼저 분리한 뒤 ① `PRIV_RE`·`CONTRACT_RE` → ② 나머지 소스 → ③ 테스트(예산이 남을 때) 순, 같은 순위 안에서는 경로순 first-fit.
  - 미첨부 파일은 `(+추가 / -삭제)`와 "직접 확인할 것" 안내로 나열한다. 삭제가 많은 테스트 → 소스 → 나머지 테스트 → 문서·CI 순, 최대 `DISPATCH_UNLISTED_MAX`(40)개.
  - 파일 경계(`diff --git`)마다 상태를 비워, 따옴표로 감싸지는 경로(`"a/..."`)의 diff가 앞 파일에 붙지 않는다.
  - 이름 변경은 `--no-renames`로 "삭제 + 추가"로 다룬다. diff는 한 번만 만들어 파일별로 나눈다.
  - 오프라인 실측(194커밋 중 16KB 상한 초과 91건, `DRY_RUN` 재생): 프로덕션 변경 줄 커버리지 중앙값 16KB 40.7% → 24KB 72.0% → 32KB 100%(평균 48.8% → 68.8% → 79.6%), 1개 이상 첨부 97.8% → 97.8% → 100%.
- `smoke.sh`: 빌드·기동 실패 때 경로만이 아니라 `build.log`·`app.log`의 오류 줄을 함께 출력한다.
- `scripts/lib.sh` `mask_secrets`: 시크릿이 주입된 실행의 출력(`smoke.sh` 기동 로그, `test.sh --live`)에서 시크릿 파일 값과 키 패턴을 `[REDACTED]`로 가린다. 바이트 단위(`LC_ALL=C`)로 처리해 비 UTF-8 바이트가 섞여도 출력이 사라지지 않는다.

**변경**
- `DISPATCH_INLINE_BYTES` 기본값 16384 → **32768**(≈ 8~10K 토큰). 300줄 이하이면서 16~32KB인 diff도 이제 통째로 첨부한다. 미첨부 파일은 리뷰어가 결국 따로 읽고, 도구 호출마다 대화 전체가 다시 입력되므로 처음에 첨부하는 쪽이 대개 싸다. 예전 값이 필요하면 `DISPATCH_INLINE_BYTES=16384`.
- `PRIV_RE`·`CONTRACT_RE`·`DOC_RE`·`TEST_PATH_RE`·`CI_PATH_RE`를 `gate-commit.sh`에서 `lib.sh`로 옮겼다(`dispatch.sh`와 공유, `GATE_*_RE` 덮어쓰기 그대로).
- `test.sh`: `FAIL_RE` 기본값을 없앴다. 지정하지 않으면 `extract_errors` 기본 추출을 쓰고, 지정하면 예전처럼 그 패턴(`grep -E`)만 쓴다. `CHECK_ERR_RE`도 같다.

**키트 저장소**
- `tests/fixtures/logs/`: ESLint stylish·tsc·Gradle javac·pytest·vitest·ruff 실패 로그.
- `tests/smoke-kit.sh`: `t_extract_errors`(도구별 추출·순서·커스텀 패턴·100KB 로그·smoke 출력·시크릿 가림), `t_loop_guard`(2회/3회·요약 줄 오탐·순서 흔들림·단계별 초기화·저장 형식), `t_dispatch_inline`(분류·first-fit·numstat 목록·이름 변경·목록 상한·테스트만 변경·작은 diff 불변).
- `CONTRIBUTING.md`: awk 이식성 규칙(`-v` 정규식 금지, `{n}` 금지, `FNR == NR` 금지).

## v4.1.1 — 2026-11-30 · 첫 공개 릴리스 · 온보딩
공개 저장소의 첫 버전이다. 아래 v4.1과 "공개 릴리스 준비" 항목을 모두 포함한다.

처음 쓰는 사람이 설치·초기 세팅·첫 실행까지 막힘없이 가도록 했다. 상시 로드 문서는 그대로다(111줄 / 10,781바이트).

**추가**
- `scripts/doctor.sh`: 설치·세팅 상태를 한 화면에 보여 준다(읽기 전용, 값 출력 없음, jq·외부 CLI 없이 동작).
  - 보는 항목: `AGENTS.md` 빈칸·크기, `harness.conf`·`stacks.conf` 명령, pre-commit 훅, 교차 리뷰 CLI 설치와 교차 벤더 여부, 의사결정 레이어 설정
  - 시크릿은 `env-check.sh`를 불러 요약한다. env-check에 FAIL이 있으면 exit 1이다.
  - 슬롯의 CLI가 없으면, 설치된 다른 벤더 CLI로 바꾸는 `models.local.env` 예시를 출력한다.
- `install.sh`
  - 설치 끝에 `doctor.sh --cli`로 교차 리뷰 CLI를 점검한다.
  - Rust(`Cargo.toml`)를 감지한다.
  - 모노레포는 `.harness/stacks.conf` 내용을 만들어 보여 준다. 대화형으로 확인하거나 `--write-stacks`를 주면 파일을 만들고 `harness.conf`에 `stack-run.sh`를 연결한다(스택별 JUnit 경로 포함).
  - `--non-interactive`는 지금처럼 안내만 한다.
- `examples/`(프로젝트로 복사하지 않음): `single-app`·`monorepo`의 채운 `AGENTS.md`·`harness.conf`·`stacks.conf`.
- README 설치 절
  - 키트를 `~/.cache/harness-kit`에 받아 두는 설치·업데이트 공용 명령을 넣었다. 프로젝트 안에 키트 폴더가 남지 않고, 기존 파일과 합칠 때 양식 경로가 그대로 남는다.
  - 에이전트에게 붙여 넣는 초기 세팅 프롬프트를 넣었다(확인되는 것만 채우고 나머지는 질문 목록으로).

**버그 수정**
- `env-check.sh`(v4.0부터): Linux에서 시크릿 파일이 있으면 권한을 항상 FAIL로 판정했다.
  - 원인: 권한을 macOS 방식(`stat -f %Lp`)으로 먼저 읽었다. GNU `stat -f`는 파일시스템 정보 옵션이라 실패하면서도 그 정보를 출력해 값이 깨졌다.
  - 수정: GNU 방식(`stat -c %a`)을 먼저 쓴다. ubuntu CI의 `t_doctor`가 잡았다.
- `stack-run.sh`: 등록된 스택이 없을 때 안내 대신 Bash 3.2에서 `unbound variable`로 끝나던 문제(`$CF에` → `${CF}에`).

**키트 저장소**
- `tests/smoke-kit.sh`: `t_examples`(예시 150줄·문법·형식), `t_doctor`(FAIL 판정·값 비노출·CLI 없음 안내·jq 없는 PATH), Rust·`--write-stacks`·examples 미복사.

## v4.1 — 2026-11-30 · 의사결정 레이어 네이티브 코어 · 레닥션 · 섀도 검증 (v4.1.1에 포함되어 공개)
Jev(TypeSafe System One)를 실제 API 규격으로 연결하고, 판단을 섀도로 기록해 검증한 뒤 켜는 구조를 만들었다.
`DECIDER_PROVIDER="none"`(기본)에서는 v4와 동작이 같다. 상시 로드 문서는 그대로다(111줄 / 10,781바이트).

**추가**
- `scripts/decide.sh`
  - System One 규격으로 요청을 보낸다: `questions`는 ID 키 객체, `choice`·`noul`·`score`.
  - 응답은 엄격하게 파싱하고 질문별 확률 임계값으로 판정한다.
    - `noul`: 비대칭 `true_min`·`false_max`
    - `choice`·`score`: `min_top_p`
  - 출력에 `model`(실제 응답 버전)·`meta`·`usage`·`latency_ms`가 붙는다.
  - 오류 사유를 코드로 남긴다(`timeout`·`rate_limited`·`http_400` 등, 400·422는 `detail` 표시).
- **전송 전 레닥션**
  - 대상: 시크릿 파일 값, `DECIDER_API_KEY`, `REDACT_RE`(lib.sh, pre-commit의 `SECRET_RE`와 분리).
  - 파싱된 문자열 단위로 치환한 뒤, 값이 남지 않았는지 다시 검사한다. 실패하면 전송하지 않는다. jq 1.5 호환.
- `scripts/decide.sh --probe [--record <폴더>]`: 실제 엔드포인트를 실측하고, 정제한 응답을 픽스처로 저장한다.
- `scripts/gate-questions.json`: `gate-commit.sh`가 묻는 판단 질문 6개·기준·임계값.
  - 오류 처리는 예외 처리·입력 검증 두 질문으로 나눴다. 한 질문에 "또는"으로 묶었을 때 애매 비율이 가장 높았고(18.9%), UI 좌표 계산 같은 수치 비교까지 오류 처리로 잡았다.
- `scripts/gate-commit.sh`
  - 진리표(`apply_signals`, `--table`로 단독 계산)를 추가했다.
  - `DECIDER_MODE="shadow|escalate|enforce"`를 추가했다.
    - `shadow`(기본): 기록만 한다.
    - `escalate`: 리뷰 강도 상향·계약만 반영한다.
    - `enforce`: 하향·스모크 생략까지 반영한다.
  - 테스트·CI가 아닌 코드 변경이 없으면 외부에 묻지 않는다. 발췌에서도 테스트·CI 파일은 빼고 경로만 알린다.
    - 공개 저장소 커밋 12개로 실측한 결과, 테스트 코드의 동시성 코드가 "공유 상태" 오탐을 일으켰다(테스트만 바꾼 커밋이 `high`로 승격).
- 규칙: 테스트·CI 파일만 바뀐 커밋(privileged 제외)은 스모크를 생략한다. 리뷰 강도는 크기 규칙 그대로다.
- `decisions.jsonl` 기록 확장: `kind`·`id`(리뷰 ID)·`range_sha`·`model`·`signals`·`rule`/`candidate`/`final`·`tier_direction`·`smoke_skip`·`latency_ms`·`usage`.
- `scripts/review-status.sh --done`: 판정·지적 개수를 `.harness/metrics/reviews.jsonl`에 남긴다.
- `scripts/metrics.sh`: 섀도 리포트. 모델 버전별로 구분하고 버전 변경을 경고한다. 보여주는 항목은 다음과 같다.
  - 폴백 사유, 지연 p50/p95
  - 규칙과 Jev 판단 차이
  - 하향 안전성, 승격 효과
  - 질문별 애매 비율

**버그 수정 (v4.0부터 있던 것 포함)**
- `gate-commit.sh`: diff가 64KB를 넘으면 파이프 뒤쪽(`grep -q`·`head`)이 먼저 끝나면서 앞쪽이 SIGPIPE로 죽는 문제를 고쳤다.
  - **v4.0부터:** `pipefail` 아래에서 주석 판정이 뒤집혀, 큰 코드 커밋이 "주석·빈 줄만 변경 → `low`"로 분류됐다.
  - **v4.1:** 발췌 자르기에서 `exit 141`로 중단됐다.
  - 입력은 here-string, 자르기는 끝까지 읽는 awk로 바꿨다.
- `decide.sh`: 레닥션 사후 검사도 같은 구조였다. 검사 대상이 64KB를 넘고 앞부분에서 시크릿이 발견되면, 검사가 통과해 전송될 수 있었다. 이제 파일에 쓴 뒤 검사한다.

**동작 변경**
- `gate-commit.sh` 규칙:
  - `docs/` 아래 이미지·PDF는 문서로 본다.
  - 발췌가 비면(lockfile만 등) 외부에 묻지 않는다.
  - 테스트 경로에 `e2e`·`loadtest`·`perf-test` 폴더를 더하고 `GATE_TEST_RE`로 바꿀 수 있게 했다.
- `gate-commit.sh`: 외부 판단 뒤에도 하한을 다시 적용한다.
  - 이전에는 계약 파일 변경이 외부 판단으로 `low`까지 내려갈 수 있었다(버그 수정).
  - 외부 질문은 "리뷰 강도는?" 같은 결정 질문에서 관찰 가능한 판단 질문으로 바뀌었다.
- `dispatch.sh`
  - 의사결정 레이어가 켜져 있으면 `--auto`가 아닌 review도 판단을 기록만 한다.
  - `DRY_RUN=1`이면 외부 호출·기록을 하지 않는다(`--auto` 미리보기는 규칙만).
  - 중복 ID 검사를 자동 라우팅 전으로 옮겼다.
  - `.pending`에 5번째 컬럼(범위 SHA)을 추가했다. 4컬럼 파일도 그대로 읽는다.
- `decide.sh`: `none`에서는 jq가 없어도 동작한다. `review-status.sh`의 보조 판정은 `enforce`에서만 화면에 보이고, shadow에서는 기록만 한다.
- `.harness/models.env`(신규 프로젝트 기본값): `DECIDER_MODE="shadow"`, 직접 API URL 안내.

**키트 저장소**
- `tests/smoke-kit.sh`
  - `t_decider_off`(항상 실행): curl 호출 0회, jq 없이 동작, 키 없음 폴백, 테스트·CI만 변경 시 스모크 생략, 약 240KB 대형 diff, docs 이미지·loadtest·`GATE_TEST_RE`, 진리표 14행.
  - `t_decider_jev`(python3·jq 필요): mock 서버로 요청 규격·레닥션·판정·섀도/enforce·DRY_RUN·리뷰 ID 연결·장애·`--probe`를 검사한다.
- `tests/decider-mock.py`, `tests/fixtures/decider/`
  - 픽스처는 TypeSafe 직접 API 실측 응답이다(`jev-1.14.0`, 2026-11-30, `--probe --record`). mock은 이 응답을 틀로 쓴다.
- `install.sh`: 키트 폴더의 실행 산출물·개인 파일을 프로젝트로 복사하지 않는다.
  - 대상: `.env*`(`.env.example` 제외), `.harness/models.local.env`, `.harness/metrics/`, 리뷰 결과, `*.bak` 등 키트 `.gitignore`와 같은 목록
  - 이전에는 키트 폴더에서 스크립트를 실행한 뒤 로컬 클론으로 설치하면 이 파일들이 복사됐다(버그 수정).

## 공개 릴리스 준비 — 2026-11-29 (v4.1.1에 포함되어 공개)
공개 저장소에서 누구나 바로 쓰도록 설치·기본값·문서를 정리했다. 상시 로드 문서는 그대로(111줄 / 10,781바이트).

**추가**
- `install.sh`: 원커맨드 설치기. `--pack ui|infra|cli`, `--update`(키트 소유 파일만 갱신, `.bak` 백업, 제거된 파일 정리), `--non-interactive`, `--dry-run`. 스택 자동 감지(Gradle·Maven·Node·Python·Go·Terraform, 모노레포는 안내만), `.gitignore` 멱등 병합, 기존 Git 훅(`core.hooksPath`·`.git/hooks/`) 보호, 저장소 밖 시크릿 파일은 확인 후에만 생성.
- 슬롯의 모델 자리에 `default`를 쓰면 각 CLI의 기본(구독) 모델을 쓴다(`--model`/`-m` 생략, paseo는 `--provider <provider>`).

**바뀐 기본값 (기존 프로젝트의 `harness.conf`·`models.env`는 바뀌지 않는다)**
- `harness.conf`: 모든 명령을 비운 중립 템플릿. 스택별 예시는 주석으로.
- `models.env`: `ORCH_BACKEND="cli"`, 역할 슬롯 `codex/default`·`claude/default`. `paseo`는 선택(README "고급 옵션").
- `.env.example`: 특정 서비스 항목을 빼고 주석 예시만 둔다.
- `DECIDER_PROVIDER`: `none | jev | custom`. 그 밖의 값은 경고 후 `none`으로 폴백.

**동작 변경**
- `check.sh`: `TEST_CMD`가 비어 있으면 실패하지 않고 "미설정"으로 표시한다(`test.sh` 단독 실행은 여전히 실패). `test.sh`의 `./mvnw` 자동 폴백 제거.
- `probe.sh`: `PROBE_BASE_URL`·`KEY_NAME`·모델명을 반드시 받는다(기본 엔드포인트 없음).
- `orch.d/_cli-run.sh`: CLI가 0으로 끝나도 응답에 `판정:` 줄이 없으면 결과로 저장하지 않는다(실제 리허설에서 사용량 한도 메시지가 결과로 저장될 수 있음을 확인). `review-status.sh`는 에이전트가 끝났는데 판정 줄이 없는 결과를 `!!`로 표시한다(이전에는 "작성 중"으로 보였다).
- `env-check.sh`: 필수 시크릿이 없으면 "시크릿 파일 없음" 경고를 내지 않는다.
- `decide.sh`: 객체(`{"value": …, "probability": …}`)·배열 형태의 답을 받는다. 형식이 맞지 않은 답은 default를 쓰고 `reason`에 개수를 남긴다. enum 검사가 부분 문자열(`"lo"` → `"low"`)을 통과시키던 문제를 고쳤다.
- README를 30초 요약 → 설치 → Level 1~3 Quickstart → 핵심 4명령 → 참고 → 고급 옵션 순으로 재구성했다.

**키트 저장소**
- `tests/smoke-kit.sh`: 0의존 통합 테스트. 문법·실행 권한·상시 문서 크기·흔적 검사, `install.sh` 전 시나리오(dry-run·멱등성·스택 감지·팩·`--update`·훅 보호·저장소 밖 쓰기 금지), `check.sh`·`verify.sh`·`smoke.sh`·`stack-run.sh`·`pre-commit`·`review-status.sh`·`orch.d/cli.sh`(더미 CLI).
- CI(`.github/workflows/ci.yml`): `ubuntu-latest`·`macos-latest`에서 테스트. macOS는 키트 전체를 기본 Bash 3.2로 실행한다.
- `CONTRIBUTING.md`(크기 가드·Bash 3.2·어댑터·팩 추가 규약), 키트용 `.gitignore`.

## v4 — 2026-11-29
코어(단독 메인 세션·0토큰 결정론적 게이트·교정 승격 루프·시크릿 외부 격리)는 그대로 두고, 웹 밖의 프로젝트를 다루는 장치를 **선택 팩·스크립트로만** 더했다. 키트 상시 로드 문서는 111줄 / 10,781바이트(v3 10,785바이트 이하). 명세를 두 차례 외부 검토한 뒤 구현했다.

**호환성이 깨지는 변경** (업그레이드 절차는 README "v3 → v4 업그레이드")
- `scripts/neon.sh` 삭제, `dispatch.sh`의 `NEON_PROVIDER`·`NEON_THINKING`·`NEON_INLINE_MAX` 폴백 제거 → `dispatch.sh`·`DISPATCH_THINKING`·`DISPATCH_INLINE_MAX`
- `START_CMD`·`BUILD_CMD`·`LIVE_TEST_CMD`(+ 새 `VERIFY_CMD`)는 환경변수로 덮어쓸 수 없다(`lib.sh`가 지운 뒤 `harness.conf` 값만 읽는다). 샌드박스 밖·시크릿 주입 경로에서 도는 명령이라 `START_CMD='...' scripts/smoke.sh` 같은 임의 명령 실행을 막는다. 빌드 생략은 `smoke.sh --no-build`
- 오케스트레이터 계약: `orch_run`에 8번째 인자 `<out_file>` 추가(직접 만든 어댑터는 무시해도 된다)

**추가**
- `scripts/verify.sh`: 범용 런타임 검증 입구. `VERIFY_CMD`가 있으면 실행하고 `.harness/verify/<시각>-<PID>/`(run.log·`$VERIFY_OUT` 증거·summary.md)와 `latest` 링크를 실패·중단 때도 남긴다. 없고 `START_CMD`가 있으면 `smoke.sh`로 넘기고, 둘 다 없으면 "미설정"(exit 2). 시크릿을 주입하지 않는다
- `scripts/stack-run.sh` + `.harness/stacks.conf`: 모노레포에서 변경된 스택만 lint·arch·test. 애매하면 전체 실행(클린 트리·스택 밖 비문서 변경·커밋 없음·`--all`), 문서만 바뀌면 스킵. `--no-renames`, `TEST_REPORTS` 산출물 제외, 앞의 두 `|`만 구분자, 없는 디렉터리·추가 인자는 실패
- `check.sh`·`test.sh`: 실행한 스택이 없으면 `[LINT] PASS (스킵)`·`[TEST] PASS (스킵)`
- 오케스트레이터 디스패처: `scripts/orch.sh`가 `ORCH_BACKEND`(models.env, 기본 `paseo`)를 직접 읽어 `scripts/orch.d/<이름>.sh`를 source(이름 검증, 없으면 실패)
  - `orch.d/paseo.sh`: v3 `orch.sh` 구현 이동
  - `orch.d/cli.sh` + `_cli-run.sh`: 외부 오케스트레이터 없이 `claude -p`·`codex exec`·`gemini -p`(실험적)를 읽기 전용으로 백그라운드 실행. 최종 응답을 `<ID>.md.tmp` → 정상 종료 + 내용 있음일 때만 `<ID>.md`로 원자적 이동. 표준 입출력 분리(`dispatch.sh` 즉시 반환), 실행기 PID 기준 상태(종료 = 이동 완료), 프로세스 그룹 종료, PID 재사용 검사, 프로바이더·모드 화이트리스트를 `orch_run`에서 재검사, 리뷰어에게 git 조회 명령만 허용
- `packs/` 선택 팩(기본 설치에서 제외, 필요한 것만 복사)
  - `ui`: `docs/design-system.md`(토큰·프리미티브·안티-슬롭 금지 목록·ESLint 예시), `scripts/smoke.d/10-ui-visual.sh`(데스크톱·모바일 스크린샷, 콘솔 오류·5xx 0건 단언, 드라이버 없으면 실패), `.harness/templates/ui-review.md`
  - `infra`: `docs/design-infra.md`(1차 경계 = 읽기 전용 자격증명, 검사 vs 적용), `.claude/settings.infra.example.json`(보조 deny), `harness.conf.infra.example`(`terraform plan -lock=false`, IaC `GATE_PRIV_RE`)
  - `cli`: `scripts/verify-cli.sh`(임시 디렉터리 사례 실행·종료 코드·스냅샷), `harness.conf.cli.example`(속성 기반 테스트 예시)

**변경**
- `HARNESS.md` 6절: `(웹 서버가 있으면) scripts/smoke.sh` → `scripts/verify.sh`(설정돼 있으면)
- `pr.md`: 런타임 검증 아티팩트에 `.harness/verify/latest/summary.md` 병기
- `harness.conf`: `VERIFY_CMD` 슬롯, 파일 값만 쓰는 키 목록·모노레포 예시 주석
- `models.env`: `ORCH_BACKEND` 슬롯
- `test.sh`: 리포트·오류 패턴이 없을 때 로그 끝부분을 보여 준다(원인 메시지가 사라지지 않게). `[stack:<디렉터리>] FAIL` 줄을 오류로 인식
- README: 설치(`--exclude packs`, 팩 설치, `.gitignore`에 `.harness/verify/`), v3 → v4 업그레이드, 런타임 검증, 멀티 스택, 도메인 팩, 오케스트레이터 어댑터, 샌드박스 `excludedCommands`에 `verify.sh`와 `harness.conf` 변경 경고

**버그 수정 (v4 1단계 검수 + 같은 원인 1건)**
- `orch.d/cli.sh`: `orch_state`가 `set -e` 호출자에서 ended·gone 반환 시 죽던 문제, 실행기가 곧바로 끝났을 때 `ps` 파이프가 `pipefail`에 걸리던 문제
- `orch.d/cli.sh`: `orch_stop`이 생존 확인 직후 프로세스가 끝나면 `kill` 실패로 죽던 문제 — `review-status.sh --drop`(set -e, 직접 호출)이 중간에 멈춰 worktree·`.pending` 정리가 남을 수 있었다
- `stack-run.sh`: `TEST_REPORTS` 패턴이 파일시스템 glob으로 먼저 확장돼, 삭제된 리포트를 "스택 밖 변경"으로 보고 전체 실행하던 문제(`set -f`)
- `dispatch.sh`: agent ID 7자 축약을 paseo UUID에만 적용(`cli:<ID>:<PID>`는 그대로)

**명세와 다르게 구현한 것**
- `cli` 어댑터의 claude 기본 모드를 `plan` 대신 `dontAsk`로 했다. `plan`은 계획 작성용이라 `-p`의 최종 응답이 리뷰 본문이 아닐 수 있고, `dontAsk`는 미리 허용한 도구(Read·Grep·Glob·git diff/log/show) 외에는 묻지 않고 거부해 읽기 전용이 된다. `MODE_claude=plan`으로 바꿀 수 있다
- 환경변수 차단(`unset`)을 `verify.sh`·`smoke.sh`뿐 아니라 `lib.sh`에서도 한다(모든 스크립트에 같은 규칙. `LIVE_TEST_CMD` 포함)

## v3.1 — 2026-11-29
v3 검수에서 나온 보완 3건과, 검수 중 발견한 비ASCII 파일명 문제를 고쳤다.

**보안 수정**
- `.githooks/pre-commit`: 한글 등 비ASCII 파일명이면 비밀 검사(키 형태 문자열·시크릿 파일 실제 값)가 건너뛰어지던 문제(v2부터). git이 경로를 `"\354…"`로 인용해 파일별 diff가 비어 있었다. `core.quotePath=false`로 읽고, 그래도 인용되는 이름(따옴표·역슬래시·탭·줄바꿈 포함)은 검사할 수 없으므로 커밋을 차단한다(fail-closed)

**변경**
- `MD_ALLOW_RE` 기본값에 `.claude/`·`.agents/` 추가 — 설치 직후 첫 커밋(`.claude/agents/*.md`)과 검증 스킬(`.agents/skills/verify-<app>/SKILL.md`)의 새 `.md` 오탐 경고 제거 (`harness.conf`·`pre-commit`·README)
- `review-status.sh`: `[PROMOTE-TO-LINT]`는 지적 항목 줄(`[BLOCKER|MAJOR|MINOR]`로 시작) 안의 것만 센다 — 리뷰 본문 설명 속 태그 오탐 제거

**버그 수정**
- `pre-commit` 새 `.md` 경고: 파일 목록을 따옴표 없이 펼치던 부분을 `paste`로 바꿔 공백·글롭 문자 파일명이 깨지지 않게
- `gate-commit.sh`: 비ASCII 파일의 코드 변경이 "주석만 변경" 판정에서 빠져 리뷰 강도가 낮아질 수 있던 문제(`core.quotePath=false`)

## v3 — 2026-11-29
Lauren Tan의 "Poteto Pyramid"(구조 → 정적 분석 → 런타임 검증 → 문서 → 사람 리뷰 순으로 투자)를 반영해, 반복되는 실수를 문서 문장 대신 결정론적 장치로 승격하는 순환을 넣었다. v2의 단독 메인 세션·시크릿 외부 격리·0토큰 실행 래퍼·비동기 교차 모델 리뷰는 그대로다.

**추가**
- `scripts/check.sh`: `LINT_CMD` → `ARCH_CHECK_CMD` → `scripts/test.sh`를 단계별 한 줄로 실행하는 0토큰 게이트(`--lint`, `--all`, fail-fast). 비운 단계는 "미설정"으로 표시. LINT·ARCH 로그는 `.harness/check.log`
- `harness.conf`: `LINT_CMD`·`ARCH_CHECK_CMD`(환경변수로 덮어쓰기 가능), `PRECOMMIT_LINT`·`MD_ALLOW_RE`(파일 값만 사용)
- `.githooks/pre-commit`: 허용 패턴 밖 새 `.md` 경고(차단 안 함), `PRECOMMIT_LINT=1`이면 `check.sh --lint` 실패 시 차단. 훅 안에서는 관련 설정을 환경변수로 끌 수 없게 `unset` 후 `harness.conf`만 읽음
- `scripts/smoke.sh`: 실행마다 `summary.md`(커밋 SHA·`clean`/`dirty`, 단계 결과 `PASS`/`FAIL`/`BUILD FAIL`/`BOOT FAIL`/`INTERRUPTED`, 시간, 시나리오 표, 증거 파일 목록)와 `.harness/smoke/latest` 링크. EXIT trap에서 만들어 실패·중단 때도 남는다. 증거 경로 `$SMOKE_OUT` 노출
- `.harness/templates/pr.md`: 검증 아티팩트 중심 PR 본문 템플릿(PR 만들 때만 읽음)
- `review.md` 승격 태그 `[PROMOTE-TO-LINT]`, `review-status.sh`의 `(승격 후보 N)` 집계(MINOR 포함, 원문 전체 기준)
- `audit.md` 감사 항목 "코드베이스 가드닝"
- `NEXT.md`: `NOCOMMENT` 보조 작업(외부는 목록만, 적용은 메인), `0.5` 검증 CLI 구축 단계(앱·API이고 시간이 있을 때), 품질 지표 2줄(수정·되돌림 커밋 수, 체감 응답 시간)
- `README.md`: 파일 구성, 결정론적 게이트, 런타임 검증 아티팩트, 교정 승격 루프, 외부 스킬·플러그인(선별 설치·설치 금지 목록·`TokenEconomizer` 기준) 절. 변경 이력은 이 파일로 분리

**변경**
- `HARNESS.md` 5절 → "교정은 구조로 승격한다": 같은 BLOCKER·MAJOR 2회 이상이나 승격 후보가 보이면 AGENTS.md 문장보다 린트·경계 규칙(오류 메시지에 금지 이유와 대안) 또는 API·타입·구조 변경을 먼저. 기존 우회 코드는 함께 청소하거나 청소 태스크로 등록
- 커밋 전·마무리 검증을 `scripts/test.sh` → `scripts/check.sh`로(HARNESS.md 2절·6절). PR 본문은 `pr.md` 순서
- `NEXT.md` `LESSON` 프롬프트: "AGENTS.md 6절 한 줄 규칙 제안" → 승격 후보·반복 패턴을 린트·API 제약안과 청소 위치로 제안. 판단 항목만 AGENTS.md 후보
- 공통 리뷰 체크리스트·등급(BLOCKER·MAJOR·MINOR)을 `AGENTS.md` 6절에서 `review.md`로 이동. `AGENTS.md` 6절은 프로젝트 고유 항목만. `audit.md`·`task.md`·`GEMINI.md`는 `review.md`의 등급 절을 참조
- 주석 등급 분리: 문제를 숨기는 변명 주석은 MAJOR, 자명·강제력 없는 경고 주석은 MINOR
- 보안 규칙을 `AGENTS.md` 4절 한 곳으로 통합(SSOT). 앱 기동은 `smoke.sh`, 로컬 실행은 `run-local.sh`로만 한다는 규칙은 `HARNESS.md` 1절로
- `AGENTS.md`: 0절에 선택 경로(용어집·ADR·Feature Map) 추가, 1절 `구현 위치` 컬럼 제거와 10건 초과 시 명세 경로만 두는 가드, 2절에 금지 API·패턴 자리와 `ARCH_CHECK_CMD` 강제 문장, 5절은 테스트 기준만
- 상시 로드 문서(`AGENTS.md` + `HARNESS.md`) 118줄 / 10,881바이트 → 111줄 / 10,785바이트 (중복 제거·부연 축약, 규칙은 유지)
- `smoke.sh` 포트 사용 중 검사를 결과 폴더 생성 전으로

**제거**
- `HARNESS.md` 7절(비밀값) — `AGENTS.md` 4절로 통합

## v2
**추가·변경**
- **시크릿 외부 격리**: 루트 `.env` → `../.secrets/<repo>.env`. `init-secrets.sh`(수동)·`pull-secrets.sh`(AWS SSM)·`run-local.sh`(프로세스 격리 실행) 추가. 비밀 키 판단은 양식의 빈 값(+ 기존 `# @secret`)
- **멀티 메인 모델**: 문서 벤더 중립화(설계·구현·경량 티어), `models.env`/`models.local.env` 역할 슬롯, `dispatch.sh`(교차 벤더 자동 전환, 작은 diff 인라인·thinking 하향, 알려진 자리표시자만 검사)
- **의사결정 레이어(옵션)**: `decide.sh`(Jev 호환, 무의존 폴백) + `gate-commit.sh`(커밋 라우터, 관측 로그)
- **오케스트레이터 어댑터**: paseo 호출을 `scripts/orch.sh` 한 파일(함수 5개)로 모았다

**제거**
- 과제 제출 기능: `make-dist.sh`(zip)와 과제 모드. 마무리는 PR 하나다

**버그 수정**
- `review-status.sh` 에이전트 종료 상태(`error`/`closed`) 즉시 감지·보조 판정
- `smoke.sh` 종료 시 3초 유예 후 SIGKILL·포트 점유 정리·CSRF 캐시 예시

## v1
2026-11-27 첫 하네스를 실제 프로젝트에 쓴 뒤 회고해서, **실제로 효과가 있었던 것만** 남겨 키트로 만들었다.

**뺀 것**: 역할 9개 프로필, 태스크 카드·보고서, 태스크별 구현 에이전트, 별도 지휘 세션(토큰 누수의 주원인), `timebox.md`(NEXT.md로 합침), 프로젝트 고유 스크립트

**고친 것**
- 경로는 AGENTS.md 0절 한 곳에만 둔다. 운영 규칙은 `.harness/HARNESS.md`, 스택 명령은 `harness.conf`, 이력은 NEXT.md로 나눴다
- 리뷰어는 대상 커밋의 별도 worktree에서 `auto` 모드로 돈다. agent ID로 실패·권한 대기를 바로 감지한다
- 리뷰 결과 파싱은 줄 맨 앞의 `[등급]`만 세고, 판정과 항목이 어긋나면 `!!` 경고(fail-closed)
- 테스트 요약은 JUnit XML에서 읽는다(Gradle·pytest·vitest 공통). 실패 목록도 XML에서 읽어 `-q` 없이도 화면이 짧다
- 키가 curl 명령줄 인자나 `docs/` 아래 스모크 로그에 남지 않는다
