# TROUBLESHOOTING.md — 하네스 문제 해결 (에이전트·사람 공용, 필요할 때만 읽는다)

> 상시 로드 문서가 아니다. `scripts/doctor.sh`·`review-status.sh`·`dispatch.sh`가 실패·경고 끝에 이 경로를 알려 줄 때 읽는다.
> 키트 소유 파일이라 `install.sh --update`가 최신으로 바꾼다(직접 고치지 않는다). 모든 벤더 CLI(claude·codex·agy) 공용.
> 키트 저장소(심화 설명): https://github.com/lepe99/harness-kit

## 1. 진단 순서
1. `scripts/doctor.sh` — 전체 상태를 한 화면으로 본다(읽기 전용·0토큰). 맨 위에 키트 버전(`harness-kit v…`)이 나온다.
2. 실패 지점의 로그만 연다(전체를 읽지 않는다. 필요한 줄만 `grep`·`tail`):
   | 증상 | 로그 |
   |---|---|
   | 리뷰·작업 실패 | `.harness/reviews/.logs/<ID>.log` |
   | `check.sh`·`test.sh` 실패 | `.harness/check.log` · `.harness/test.log` |
   | 스모크·검증 실패 | `.harness/smoke/latest/summary.md` · `app.log` · `.harness/verify/latest/summary.md` · `run.log` |
3. 아래 3절 표대로 **설정 파일**로 해결한다. 키트 코드를 고쳐 우회하지 않는다.
4. 표에 없거나 두 번 시도해도 같으면 멈추고 사용자에게 증상·로그 경로·시도한 것을 알린다.

## 2. 절대 하지 않는 것
- `~/.config/harness/secrets/`·`../.secrets/*.env`·`.env`·`.env.local`을 열거나 출력하지 않는다. 키 **이름과 경로만** 확인하고 점검은 `scripts/env-check.sh`로 한다.
- `git commit --no-verify`·`git commit -n`·`git add -f`·`git config core.hooksPath` 변경으로 우회하지 않는다.
- 키트 소유 파일을 직접 고치지 않는다: `scripts/`(단 `scripts/smoke.d/`는 프로젝트 파일), `.githooks/`, `.harness/HARNESS.md`, `.harness/TROUBLESHOOTING.md`, `.harness/VERSION`.
  설정은 `harness.conf` · `.harness/models.local.env` · `.harness/stacks.conf`와 `scripts/configure.sh`로만 바꾼다.
- 팀 공유 `.harness/models.env`는 고치지 않는다. 개인 환경 차이는 `.harness/models.local.env`(gitignore)에 적는다.
- `.claude/settings*.json`의 차단 규칙을 지우거나 외부 에이전트를 전체 권한 모드로 띄우지 않는다.

## 3. 증상별 해결

### 3-1. `scripts/doctor.sh` 경고·실패
| 표시 | 원인 | 해결 |
|---|---|---|
| `AGENTS.md에 채우지 않은 자리 표시` | `<...>` 빈칸 | 명세·코드를 보고 `AGENTS.md` 0~6절을 채운다(모르는 값은 사용자에게 묻는다) |
| `AGENTS.md N줄 — 150줄 이내 권장` | 상시 로드 문서 비대화 | 긴 명세·규칙 표는 `docs/`로 옮기고 `AGENTS.md` 0절 경로표에 한 줄만 남긴다 |
| `pre-commit 훅이 키트 검사를 부르지 않음` | 훅 미연결 | 사용자에게 `git config core.hooksPath .githooks`를 요청한다. husky 등 기존 훅이 있으면 그 pre-commit 끝에 `.githooks/pre-commit \|\| exit 1` 추가를 제안한다 |
| `시크릿 점검 FAIL·WARN` | 권한·유출·누락 | `scripts/env-check.sh`로 항목을 본다. 권한은 `chmod 600 <시크릿 파일>`(폴더 700), 누락 키는 사용자에게 값 입력을 요청한다 |
| `Claude deny 규칙에 … 없음` | 시크릿·`.env` 차단 누락 | 사용자에게 `.claude/settings.json`(또는 `.claude/settings.local.json`·`~/.claude/settings.json`) `permissions.deny`에 `"Read(**/.env)"`·`"Read(~/.config/harness/secrets/**)"` 추가를 제안한다(에이전트가 직접 고치지 않는다) |
| `교차 리뷰 CLI '<이름>'가 없음` | 기본 리뷰어 CLI 미설치 | `scripts/configure.sh --review <설치된 다른 벤더>/default:medium` (예: `antigravity/default:medium`) |
| `리뷰어가 메인과 같은 벤더` | 교차 검증 아님 | `scripts/configure.sh --main <메인> --review <다른 벤더 슬롯>`. 확인: `scripts/configure.sh --show` |
| `harness.conf 미설정` | 검사 명령 없음 | 스택에 맞는 `LINT_CMD`·`TEST_CMD`를 `harness.conf`에 적는다(비워 둬도 통과하지만 검사가 돌지 않는다) |
| `하네스와 충돌하는 외부 스킬` | 병렬 구현·별도 세션 스킬(`swarm`·`arena`·`poteto-mode` 등) | 그 스킬을 쓰지 않는다. 제거·비활성화는 사용자에게 제안한다(에이전트가 지우지 않는다) |
| `검증 스킬이 있지만 … 비어 있음` | `verify-*` 스킬 미연결 | 스킬의 일괄 실행 스크립트를 `harness.conf`의 `VERIFY_CMD`에 적는다 |
| `리뷰어(codex·agy)가 읽는 전역 스킬 N개` | 리뷰 호출마다 토큰 증가 | 메인이 Claude면 외부 스킬을 `~/.claude/skills`로 옮기도록 사용자에게 제안한다. 메인이 `codex`·`agy`면 리뷰어를 `claude`로 바꾼다(`scripts/configure.sh --review claude/default:medium`) |
| `검사 게이트 미연결: <벤더>(<파일>)` | 훅 파일에 `stop-gate.sh` SessionStart·Stop이 없음 | 키트의 같은 파일에서 `hooks`(SessionStart·Stop)를 합치도록 사용자에게 제안한다(에이전트가 훅·권한 파일을 직접 고치지 않는다) |
| `검사 게이트 내부 오류 N건` | `stop-gate.sh` 실행 오류(그동안 게이트는 막지 않고 통과시켰다) | `.harness/.gate/error.log`의 최근 줄을 사용자에게 알린다. 원인을 고친 뒤 그 파일을 지운다 |
| `CLI 버전: … version unknown` | 실행 실패·구버전 | 사용자에게 CLI 업데이트를 요청한다(구버전은 `--disable-slash-commands`·`--ephemeral` 등을 몰라 리뷰가 실패한다) |

### 3-2. `scripts/dispatch.sh` 실패
| 메시지 | 해결 |
|---|---|
| `cli: 지원하지 않는 프로바이더` | 슬롯을 `claude/…`·`codex/…`·`antigravity/<model>`로: `scripts/configure.sh --review antigravity/default:medium` |
| `antigravity(agy) 리뷰어는 jq가 필요함` | 사용자에게 `jq` 설치를 요청하거나 다른 벤더 리뷰어로 바꾼다(`scripts/configure.sh --review codex/default:medium` 등) |
| `리뷰 생략: 같은 범위(…)를 이미 리뷰 중이거나 끝냄 — ID <ID>` | 정상(자동 리뷰가 이미 띄움). 메시지의 ID로 `review-status.sh`·`--done <ID>`를 쓴다. 정말 다시 리뷰하려면 `RETRY=1` |
| `[harness] 자동 리뷰를 띄우지 못함` (커밋 직후) | 커밋은 끝났다. 원인(CLI 인증·설정)을 고친 뒤 `scripts/dispatch.sh review <ID> HEAD~1..HEAD`로 직접 띄운다 |
| `<ID> 는 이미 진행 중` | 결과가 안 오면 `RETRY=1 scripts/dispatch.sh …`로 한 번만 다시 띄운다 |
| `결과가 이미 있음` | 다른 ID(예: `T03b`)를 쓴다 |
| `범위에 변경이 없음`·`커밋을 찾을 수 없음` | 커밋한 뒤 실행한다. 단일 커밋은 `HEAD~1..HEAD`(또는 `<커밋>~1..<커밋>`) 형식으로 준다 |
| `역할 슬롯이 비어 있음`·`모드를 모름` | `scripts/configure.sh --show`로 값을 보고 `--review`·`--task` 등으로 채운다 |
| `오케스트레이터 어댑터 없음` | `scripts/configure.sh --orch cli`로 되돌린다(paseo 등은 키트 `experimental/README.md`) |
| 로그에 `unknown option`·`unexpected argument` | 벤더 CLI가 구버전. 사용자에게 `claude update`·`codex` 업데이트를 요청한다 |

### 3-3. `scripts/review-status.sh`의 `!!`
| 표시 | 해결 |
|---|---|
| `에이전트가 끝났는데 결과 파일 없음` | 바로 아래 `원인(로그 …)` 줄을 먼저 본다(할당량 429·미로그인·플래그 거절이면 재실행해도 같다 → 사용자에게 알린다). 원인 줄이 없으면 `.harness/reviews/.logs/<ID>.log` 끝부분 확인 → `RETRY=1`로 1회 재실행 → 또 실패하면 `--drop <ID>` 후 `NEXT.md` 보류에 적는다 |
| `판정 줄이 없음(오류·한도 초과일 수 있음)` | 한도 초과·인증 오류면 원인 해결(사용자에게 알림) 뒤 `--drop <ID>`, 새 ID로 다시 띄운다 |
| `권한 승인 대기 중` (paseo 등 experimental 어댑터) | 사용자에게 알린다. 에이전트가 대신 승인하지 않는다 |
| `N분째 미도착` | 오케스트레이터에서 상태 확인 → `RETRY=1` 또는 `--drop <ID>` |
| `판정 형식`·`BLOCKER·MAJOR 줄` 불일치 | 리뷰 원문에서 해당 줄만 `grep`으로 확인한다 |
| worktree가 남음 | `scripts/review-status.sh --drop <ID>` 또는 `git worktree prune` |

### 3-4. `pre-commit` 차단·경고
| 메시지 | 해결 |
|---|---|
| `.env`·키 패턴·실제 시크릿 값 차단 | 그 파일·줄을 스테이징에서 뺀다(`git restore --staged <파일>`). 값은 환경 변수 참조로 바꾸고 새 키는 `.env.example`에 `KEY=`로만 적는다 |
| `따옴표·역슬래시·탭·줄바꿈이 든 파일 이름` | 파일 이름을 바꾼다(한글 등 비ASCII 이름은 허용) |
| 허용 패턴 밖 `.md` 경고 | 요청받지 않은 보고서는 만들지 않는다. 설계는 `docs/design*.md`·`docs/spec*.md`·`docs/adr/`로 옮기거나 사용자 동의 후 `harness.conf`의 `MD_ALLOW_RE`를 넓힌다 |
| 린트 실패 차단(`PRECOMMIT_LINT=1`) | `scripts/check.sh --lint`로 원인을 보고 고친 뒤 다시 커밋한다(`--no-verify` 금지) |

### 3-5. `check.sh`·`test.sh`·`verify.sh`·`smoke.sh`(팩 app)
| 증상 | 해결 |
|---|---|
| `[loop-guard] 동일 원인 실패 N회 연속` | 같은 방향 재시도를 멈춘다. 오류 줄을 다시 읽고 원인을 재분석하거나 `scripts/dispatch.sh task`로 조사를 넘긴다 |
| `START_CMD='…' scripts/smoke.sh`가 무시됨 | 의도된 차단(환경변수로 명령을 덮어쓸 수 없다). `harness.conf`에서만 고친다 |
| `검증 미설정` (`verify.sh` exit 2) | `VERIFY_CMD`·`START_CMD`가 둘 다 비어 있어 생략된 것이다. 런타임 검증이 필요하면 `harness.conf`에 연결한다 |
| `포트 … 사용 중` | `SMOKE_PORT=<빈 포트> scripts/smoke.sh` |
| `앱이 기동 중 종료됨`·`N초 안에 응답하지 않음` | `.harness/smoke/latest/app.log` 끝부분을 확인한다. 헬스 경로·기동 시간이 다르면 `harness.conf`의 `HEALTH_PATH`·`BOOT_TIMEOUT`을 맞춘다 |
| 모노레포에서 하위 프로젝트 검사가 안 돎 | `.harness/stacks.conf`(`<디렉터리>\|<lint\|arch\|test>\|<명령>`)를 만들고 `harness.conf`의 `TEST_CMD`를 `scripts/stack-run.sh test`로 연결한다(`stack-run.sh`가 없으면 사용자에게 `install.sh . --pack monorepo`를 요청) |
| `START_CMD가 있지만 scripts/smoke.sh가 없음` | 사용자에게 `install.sh . --pack app`을 요청하거나 `VERIFY_CMD`를 쓴다 |
| 테스트 0개로 실패(pytest exit 5) | 테스트를 하나 추가하거나 사용자와 `TEST_CMD`를 조정한다 |

### 3-6. experimental 기능(`--auto`·Jev·`metrics.sh`·paseo)
| 증상 | 해결 |
|---|---|
| `--auto(AUTO_ROUTE)는 experimental 기능이다` | `--auto` 없이 리뷰한다. 쓰려면 사용자가 키트 `experimental/README.md`대로 켠다 |
| 그 밖의 증상 | 키트 `experimental/guides/decider-and-metrics.md` |

## 4. 설정 되돌리기·업데이트
- 개인 설정을 팀 기본값으로: `.harness/models.local.env`를 지운다(필요하면 먼저 복사해 둔다).
- 키트 업데이트: 사용자가 키트 폴더에서 `install.sh <프로젝트> --update`를 실행한다. 바뀐 키트 파일은 `.harness/.bak/<시각>/`에 백업된다(gitignore).
- 예전 버전 업데이트가 남긴 `*.bak` 파일은 내용 확인 후 지운다(커밋하지 않는다).
