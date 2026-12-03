# 의사결정 레이어 · 관측(metrics) · 고급 옵션

> **experimental** — 기본 설치에 들어 있지 않습니다. 켜는 법은 [experimental/README.md](../README.md). 이 문서는 그 기능들의 상세판입니다.
> 이 폴더(`guides/`)는 키트 저장소에만 있고 프로젝트에는 복사되지 않습니다.

## 1. 의사결정 레이어 — 커밋별 리뷰 강도 자동 결정

기본값(`DECIDER_PROVIDER="none"`)에서는 외부 호출·`jq` 없이 로컬 규칙으로만 동작합니다.
`scripts/gate-commit.sh <A..B>` + `dispatch.sh review --auto`(또는 `AUTO_ROUTE=1`)로 커밋별 리뷰 강도·참고 절(`AGENTS.md 0절`)을 정합니다.

### 1-1. 로컬 규칙 (`none`)
| 변경 | 리뷰 강도 |
|---|---|
| `scripts/`·`.harness/`·`.githooks/`·`harness.conf`·인증/보안 | `high` |
| 문서만(`docs/` 이미지·PDF 포함) | `skip` |
| 주석만·40줄 이하 | `low` |
| 계약 파일 | 최소 `medium` |
| 그 외 | `medium` |

테스트·CI만 바뀌면 스모크를 생략합니다(`GATE_TEST_RE`로 조정).

### 1-2. TypeSafe Jev 연동 (`jev`)
"판단은 Jev, 결정은 코드" — `scripts/gate-questions.json`의 관찰 질문 6개(실행 동작·인증/권한·공유 상태·외부 계약·예외 처리·입력 검증)만 묻고, `gate-commit.sh` 진리표가 강도를 정합니다. 테스트·CI 파일은 발췌에서 빼고, 테스트·CI만 바뀌었거나 발췌가 비면 묻지 않습니다.

먼저 [experimental/README.md](../README.md)대로 `experimental/scripts/`를 프로젝트 `scripts/`로 복사한 뒤, `.harness/models.local.env`에 직접 적습니다(`configure.sh`는 v4.5.0부터 `--decider`·`--mode`를 받지 않습니다).
```bash
# .harness/models.local.env
DECIDER_PROVIDER="jev"
DECIDER_MODE="shadow"
DECIDER_BASE_URL="https://api.typesafe.ai/v1/systemone"   # 직접 API (검증됨: 2026-11-30 · jev-1.14.0 · ~0.2초)
```
- 키는 **저장소 밖 시크릿 파일**(`~/.config/harness/secrets/<repo>.env`)에 `DECIDER_API_KEY=<TypeSafe API 키>`로 넣습니다. `.env.example`에는 추가하지 않습니다(선택 비밀이라 없으면 규칙으로 폴백).
- 연결 확인: `scripts/decide.sh --probe`. 모델 고정은 `DECIDER_MODEL`(비우면 jev-latest).
- Vercel·ngrok·OpenRouter 게이트웨이는 해당 URL을 쓰면 되지만 미검증입니다. `custom`은 범용 엔드포인트용으로, `DECIDER_BASE_URL`을 직접 적습니다.
- **외부 전송**: 켜면 레닥션된 커밋 diff 발췌·리뷰 판정 발췌가 그 서비스로 전송됩니다. 팀 동의 후 켭니다.

### 1-3. 모드 (`DECIDER_MODE`)
| 모드 | 반영 범위 | 권장 |
|---|---|---|
| `shadow` (기본) | 기록만, 실제 실행은 규칙대로 | 처음 켤 때 |
| `escalate` | 상향·계약만 반영, 하향·스모크 생략은 기록만 | **장기 운영 권장**(작은 고위험 커밋 포착, 리뷰어 토큰 소폭 증가) |
| `enforce` | 하향·스모크 생략까지 반영 | 아래 조건을 **모두** 확인한 뒤에만 |

`enforce` 전환 조건(`scripts/metrics.sh`로 확인):
- 현재 모델·질문 버전에서 하향 제안 **5건 이상**이 리뷰 완료되었고 그중 BLOCKER·MAJOR **0건**(3절) + 하향 커밋 표본을 사람이 직접 확인
- 폴백률 **5% 미만**(1절), 지연 p95 ≤ `DECIDER_TIMEOUT_SEC / 2`(1절)
- 하향 제안은 드뭅니다(공개 저장소 194커밋 실측 약 1~1.5%). 5건이 모이려면 약 330~500커밋이 필요하고, 모델·질문 버전이 바뀌면 처음부터 다시 셉니다. 그 전까지는 `escalate`로 운영합니다.

### 1-4. 레닥션·보존·폴백
- 전송 전 모든 문자열에서 시크릿 값(8자 이상)·`DECIDER_API_KEY`·`REDACT_RE` 패턴을 `[REDACTED]`로 치환하고 사후 검사합니다. 실패하면 전송하지 않고 규칙으로 폴백합니다(`redaction_failed`).
- 폴백 사유: `no_api_key` · `no_base_url` · `timeout` · `rate_limited` · `http_<코드>` · `redaction_failed`. 폴백해도 작업은 규칙대로 계속됩니다(`--fail-closed`면 exit 1).
- TypeSafe는 고객 요청으로 학습하지 않지만 ZDR은 엔터프라이즈 전용입니다([Legal](https://docs.typesafe.ai/legal.md)). 비용은 입력 `$0.042/Mtok`·출력 무료(2026-11 기준).
- 끄기: `.harness/models.local.env`에서 `DECIDER_PROVIDER="none"`(또는 그 줄 삭제).

## 2. 관측 — `scripts/metrics.sh`

`review-status.sh --done`이 `reviews.jsonl`에 결과를 남기고, `metrics.sh`가 리뷰 ID로 대조합니다(읽기 전용, jq 필요).

| 절 | 내용 |
|---|---|
| 1 | 호출 현황(폴백 사유·지연·토큰) |
| 2 | 규칙과 Jev 판단 차이 |
| 3 | 하향 안전성(하향 제안 커밋의 BLOCKER·MAJOR) |
| 4 | 승격 효과 |
| 5 | 질문별 애매(unsure) 비율 |
| 6 | 슬롯·첨부 방식(`full`·`selective`·`none`)별 리뷰어 사용량 — 의사결정 레이어 없이도 나옵니다 |

- **질문 버전**: `gate-questions.json`의 `version`이 기록마다 `questions_version`으로 남습니다(없던 옛 기록은 1). 바뀌면 `!! 질문 버전 변경 감지`로 알리고 2~5절은 **현재 모델 + 현재 질문 버전** 기록만 집계합니다. 질문 문구를 고치면 `version`을 올리세요.
- **리뷰어 사용량 계측**: 리뷰를 띄울 때마다 첨부 방식·첨부 바이트·미첨부 수를 `.harness/metrics/dispatch.jsonl`에, 기본 `cli` 어댑터는 jq가 있으면 리뷰어의 턴·도구 호출·`git diff` 호출·토큰을 `reviewer-usage.jsonl`에 남깁니다(paseo는 `--done` 때 도구·`git diff` 호출 수만). `REVIEW_USAGE=0`이면 남기지 않습니다. 예산(`DISPATCH_INLINE_BYTES`)을 바꿔 가며 6절로 효과를 비교할 수 있습니다.
- 실측(공개 저장소 194커밋): 승격 약 20%, 하향 약 1%.

### 2-1. 실측 공유 (`--share`)
```bash
scripts/metrics.sh --share
```
리뷰 ID를 뺀 리포트에 환경 한 줄(`OS · bash · kit=<키트 버전> · orch · decider`)을 붙여 ```` ```text ```` 블록으로 출력합니다. 저장소 이름·경로·커밋 SHA·시크릿은 나오지 않고 네트워크도 쓰지 않습니다. 출력을 눈으로 확인한 뒤 GitHub 이슈 템플릿 "실측 지표 공유"에 그대로 붙입니다(`CONTRIBUTING.md` "실측 제보"). `.jsonl` 원본은 경로·SHA가 들어 있어 올리지 않습니다.

## 3. 그 밖의 고급 옵션

- **`paseo` 오케스트레이터**: `scripts/configure.sh --orch paseo`. 에이전트가 결과 파일을 직접 쓰고 권한 대기(`perm`) 상태가 `review-status.sh`에 `!!`로 보입니다. 기본 모드: `claude`·`antigravity`=`auto`, `codex`=`auto-review`. 커스텀 어댑터 작성은 [custom-models-orch.md](../../guides/custom-models-orch.md) Q4.
- **OS 샌드박스 (Claude Code, macOS)**: `.claude/settings.json`에 `sandbox.enabled: true`, `filesystem.denyRead: ["~/.config/harness/secrets", "./.env"]`, `excludedCommands`에 `scripts/test.sh --live`·`smoke.sh`·`verify.sh`·`run-local.sh` 등록(`allowUnsandboxedCommands: false`).
- **TokenEconomizer**: 같은 저장소에서 5세션 이상 반복하는 장기 프로젝트에서만 `Tool pruning`·`Failure-loop guard` 위주로 사용하세요.
