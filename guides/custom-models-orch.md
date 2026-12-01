# 모델 슬롯 · 오케스트레이터 커스텀

> [README](../README.md)의 "모델 슬롯" 상세판입니다. 이 폴더(`guides/`)는 키트 저장소에만 있고 프로젝트에는 복사되지 않습니다.

## 1. 어디에 무엇을 적나

| 파일 | 누가 | 내용 |
|---|---|---|
| `.harness/models.env` | 팀 (커밋) | 팀 표준 슬롯. 개인 환경 때문에 고치지 않습니다 |
| `.harness/models.local.env` | 나 (gitignore) | 내 구독·설치 CLI에 맞춘 덮어쓰기. **`scripts/configure.sh`가 만들고 고칩니다** |
| 환경변수 | 일회성 | `ROLE_REVIEW=… scripts/dispatch.sh …` (가장 우선) |

적용 순서: 환경변수 > `models.local.env` > `models.env` > 기본값. 지금 실제로 쓰이는 값과 출처는 `scripts/configure.sh --show`로 봅니다.

**슬롯 형식** `"<provider>/<model>[:<thinking>]"`
- provider: `claude` · `codex` · `antigravity`(별칭 `agy`). `gemini/…`는 지원 종료(→ `antigravity/<model>`).
- model: `default`면 각 CLI의 기본(구독) 모델을 씁니다(모델 ID가 낡아 실패하는 일이 없습니다).
- thinking: `minimal|low|medium|high|xhigh|max`. 기본 `cli` 어댑터에서 claude·agy는 `low`~`max`, codex는 `minimal`~`xhigh`만 씁니다(`configure.sh`가 범위 밖이면 경고).

| 슬롯 | 쓰임 |
|---|---|
| `MAIN_VENDOR` | 메인 세션 벤더(교차 검증 기준) |
| `ROLE_REVIEW` / `ROLE_REVIEW_FALLBACK` | 커밋 리뷰 / 리뷰어가 메인과 같은 벤더일 때 대신 쓸 슬롯 |
| `ROLE_AUDIT` · `ROLE_TASK` · `ROLE_FAST` | 전체 감사 / 보조 작업 / `task --fast` |
| `ORCH_BACKEND` | 외부 에이전트 실행기(`cli` 기본 · `paseo`) |

## 2. 조합별 프리셋 6종

`scripts/configure.sh` 1줄 명령과 그 결과로 `.harness/models.local.env`에 들어가는 줄입니다. 저장 직후 `scripts/doctor.sh --cli`가 자동으로 확인합니다.

**① Claude 메인 + Codex 리뷰 (기본값)** — 아무것도 하지 않아도 됩니다. 되돌리기: `scripts/configure.sh --reset`

**② Claude 메인 + Antigravity(agy) 리뷰**
```bash
scripts/configure.sh --review antigravity/default:medium --audit antigravity/default:high --task antigravity/default:medium --fast antigravity/default:low
```
```bash
ROLE_REVIEW="antigravity/default:medium"
ROLE_AUDIT="antigravity/default:high"
ROLE_TASK="antigravity/default:medium"
ROLE_FAST="antigravity/default:low"
```
agy 리뷰어는 `jq`가 필요합니다.

**③ Codex 메인 + Claude 리뷰**
```bash
scripts/configure.sh --main codex --review claude/default:medium
```
```bash
MAIN_VENDOR="codex"
ROLE_REVIEW="claude/default:medium"
```
`ROLE_AUDIT`·`ROLE_TASK`도 Claude로 돌리려면 `--audit claude/default:high --task claude/default:medium`을 더합니다(대화형 `scripts/configure.sh`는 이것을 한 번에 묻습니다).

**④ Antigravity(agy) 메인 + Claude 리뷰**
```bash
scripts/configure.sh --main antigravity --review claude/default:medium --audit claude/default:high --task claude/default:medium --fast claude/default:low
```

**⑤ 특정 모델 ID·thinking 고정**
```bash
scripts/configure.sh --review claude/<모델 ID>:high      # <모델 ID>는 그 CLI의 --model(-m)에 넘기는 이름 그대로
```
```bash
ROLE_REVIEW="claude/<모델 ID>:high"
```
모델 ID는 구독 플랜·CLI 버전에 따라 바뀝니다. 고정이 꼭 필요할 때만 쓰고, 평소에는 `default`를 권합니다.

**⑥ paseo 오케스트레이터로 전환**
```bash
scripts/configure.sh --orch paseo
```
```bash
ORCH_BACKEND="paseo"
```
되돌리기는 `--orch cli`. paseo가 설치돼 있어야 합니다(`doctor.sh --cli`가 버전과 함께 확인).

## 3. 자주 묻는 커스텀 FAQ

**Q1. 구독(벤더 CLI)이 하나뿐이면?**
- 교차 리뷰는 **메인과 다른 회사의 CLI**가 있어야 합니다. 없으면 `dispatch.sh`만 쓰지 않으면 되고, 나머지(0토큰 게이트 `check.sh`·커밋 훅·시크릿 격리·`verify.sh`)는 그대로 동작합니다.
- 같은 벤더로 리뷰를 강제로 돌리면 `doctor.sh`·`configure.sh`가 "교차 검증이 아님"을 경고합니다. 같은 모델의 자기 리뷰는 방금 세운 가정을 그대로 통과시키기 쉬워 권하지 않습니다.
- 다른 벤더 CLI를 하나 더 쓸 수 있다면 리뷰 전용 보조로 두고 `scripts/configure.sh`로 그쪽을 `ROLE_REVIEW`에 둡니다.

**Q2. agy로 Claude·GPT 모델을 리뷰어로 쓰면 교차 판정은?**
교차 검증 기준은 CLI가 아니라 **모델의 회사**입니다(`lib.sh`의 `slot_vendor`). `antigravity/<model>`에서 모델 이름에 `claude`가 있으면 claude, `gpt`·`codex`가 있으면 codex, 그 밖은 antigravity로 봅니다.
예) 메인 claude + `ROLE_REVIEW="antigravity/<claude 계열 모델>"` → 같은 벤더로 판정 → `ROLE_REVIEW_FALLBACK`으로 전환됩니다. `configure.sh --show`가 실제로 쓰일 슬롯을 보여 줍니다.

**Q3. `cli`와 `paseo` 중 무엇을?**
| | `cli` (기본) | `paseo` |
|---|---|---|
| 설치 | 없음(벤더 CLI만) | paseo 필요 |
| 실행 | 벤더 CLI를 읽기 전용 백그라운드 프로세스로 | paseo 에이전트로 |
| 결과 파일 | 실행기가 최종 응답을 저장(판정 줄 있을 때만) | 에이전트가 직접 씀 |
| 권한 대기 표시 | 없음 | `!!` 권한 승인 대기(`perm`) |
| 기본 모드 | claude `dontAsk` · codex `read-only` · agy `plan` | claude·antigravity `auto` · codex `auto-review` |
| 사용량 기록 | 턴·도구·`git diff` 호출·토큰(jq 있을 때) | 도구·`git diff` 호출 수(토큰 합계 없음) |

처음에는 `cli`로 두고, 여러 에이전트를 한 화면에서 보고 싶거나 권한 대기를 확인해야 할 때 `paseo`로 바꿉니다.

**Q4. 리뷰 비용·속도 튜닝 변수**
| 변수 (`models.local.env` 또는 환경변수) | 기본 | 효과 |
|---|---|---|
| `DISPATCH_INLINE_BYTES` | 32768 (≈8~10K 토큰) | diff 인라인 첨부 예산. 넘으면 핵심 파일만 골라 첨부(5절) |
| `DISPATCH_INLINE_MAX` | 300줄 | 이 줄 수 이하 diff는 통째로 첨부 |
| `DISPATCH_THINKING` | (없음) | thinking 강제. 지정하면 작은 diff의 자동 `low` 조정도 끕니다 |
| `REVIEW_USAGE=0` | 1 | 리뷰어 사용량 기록(`reviewer-usage.jsonl`) 끄기 |
| `MODE_<provider>` | 어댑터 기본 | 권한 모드 지정(전체 권한·bypass는 어댑터가 다시 거부) |
| `STALE_MIN` | 30 | `review-status.sh`가 미도착을 `!!`로 표시하는 분 |

효과 확인은 `scripts/metrics.sh` 6절(슬롯·첨부 방식별 리뷰어 사용량)로 합니다.

**Q5. 새 오케스트레이터·벤더 CLI를 붙이려면? (4단계)**
1. 키트의 [`examples/custom-orch.sh`](../examples/custom-orch.sh)를 프로젝트의 `scripts/orch.d/<이름>.sh`로 복사합니다(실행 권한 없이, `_`로 시작하지 않는 이름).
2. TODO 표시된 필수 함수 6개를 구현합니다: `orch_available` · `orch_mode` · `orch_run` · `orch_state` · `orch_stop` · `orch_archive`(선택 `orch_usage`).
3. `scripts/configure.sh --orch <이름>`.
4. `DRY_RUN=1 scripts/dispatch.sh review T0 HEAD~1..HEAD`로 프롬프트·모드를 리허설한 뒤, 실제 리뷰 1건으로 `review-status.sh`까지 확인합니다.

`orch_run` 계약: 인자 8개(`<title> <provider/model> <mode> <thinking> <cwd> <label> <prompt> <out_file>`), 백그라운드로 띄우고 agent ID 한 줄 출력, 읽기 전용 모드 화이트리스트를 함수 안에서 다시 검사, 프롬프트는 권한 600 임시 파일로 표준 입력에. 키트에 기여할 때는 `CONTRIBUTING.md` "새 오케스트레이터 어댑터"를 따릅니다.

## 4. 기본 `cli` 어댑터가 실제로 하는 일

- `claude/<model>`: `claude -p --permission-mode dontAsk --tools Read,Grep,Glob,Bash` (Read·Grep·Glob·git 조회만 허용)
  - 리뷰어가 쓰지 않는 전역 스킬·슬래시 커맨드·MCP 서버를 싣지 않습니다(`--disable-slash-commands --strict-mcp-config --mcp-config '{"mcpServers":{}}' --no-session-persistence --no-chrome`). 프로젝트 `CLAUDE.md`·`.claude/settings.json`(deny)은 그대로 읽습니다.
  - 실측(v4.3, 리뷰 3건): 스킬 목록이 2번째 호출부터 매 턴 ~11.6만 토큰을 더하던 것이 빠져 입력 -80%, 비용 -76%, 판정·MAJOR 수 유지. 절감 폭은 사용자의 전역 스킬·MCP·플러그인 크기에 비례합니다.
- `codex/<model>`: `codex exec --ephemeral --sandbox read-only --output-last-message <ID>.md.tmp` (리뷰 대화를 `~/.codex/sessions`에 남기지 않음)
- `antigravity/<model>`(별칭 `agy/<model>`): `agy --mode plan --sandbox` + `--settings`로 읽기 명령(`git diff/log/show`·`grep`·`ls`·`cat`·`head`·`tail`·`wc`)만 허용. 프롬프트는 `--input-format stream-json`으로 표준 입력에(jq 필요). 거부 뒤 판정 없이 끝나면 같은 대화로 1회 재요청합니다.
- **git 보호막**: git 읽기 명령에도 쓰기·명령 실행 옵션이 있어(`diff/log/show --output=<경로>`, `grep -O<명령>`), 실행기가 리뷰어 PATH 맨 앞에 이를 거부하는 `git` 래퍼를 둡니다(긴 옵션 축약·짧은 옵션 묶음까지).
- 정상 종료 + `판정:` 줄이 있을 때만 `<ID>.md`로 저장합니다. 한도 초과·인증 오류 메시지만 남기고 끝나면 결과 없음(`!!`)으로 처리되어 `RETRY=1`로 다시 띄웁니다.

**필요 CLI 버전**(실측으로 검증): `claude` **2.1.332 이상**, `codex` **0.172.0 이상**. 리뷰가 `unknown option`으로 실패하면 CLI를 올립니다. `scripts/doctor.sh --cli`가 설치 버전을 함께 보여 줍니다.

## 5. 큰 diff 선별 첨부

300줄 또는 32KB(`DISPATCH_INLINE_MAX`·`DISPATCH_INLINE_BYTES`)를 넘는 diff는 **핵심 파일만 골라** 예산 안에 첨부합니다(리뷰어가 `git diff`를 여러 번 부르는 왕복을 줄입니다). 40줄 이하는 thinking을 `low`로 낮춥니다. `DRY_RUN=1`로 미리 볼 수 있습니다.
- 순서: ① 권한·보안·계약 파일(`PRIV_RE`·`CONTRACT_RE`) → ② 나머지 소스 → ③ 테스트(예산이 남을 때만). 문서·CI·스냅샷·바이너리는 첨부하지 않습니다. lockfile·minified·source map은 본문에서 뺍니다.
- 첨부하지 못한 파일은 `(+추가 / -삭제)`와 함께 나열하고 "직접 확인할 것"을 안내합니다(삭제가 많은 테스트 파일 → 소스 → 나머지 테스트 → 문서·CI 순, 최대 `DISPATCH_UNLISTED_MAX`(40)개).
- 실측(대형 커밋이 많은 프로젝트, 194커밋 중 91건이 16KB 초과): 프로덕션 변경 줄 커버리지 중앙값이 16KB에서 40.7%, 32KB에서 100%(평균 79.6%). 도구 호출마다 대화 전체가 다시 입력되므로 처음에 첨부하는 편이 대개 싸서 기본값을 32KB로 둡니다.
