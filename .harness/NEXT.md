# NEXT — 진행 상태 (인수인계 문서)

> 새 세션은 이 파일만 읽고 시작한다(AGENTS.md·HARNESS.md는 CLAUDE.md·GEMINI.md로 자동 로드, Codex는 AGENTS.md 안내대로 HARNESS.md를 읽는다). 설계 문서는 필요한 절만 읽는다.
> 태스크를 끝낼 때마다 체크박스와 진행 기록을 갱신한다.

- 브랜치: `<feature/...>`  ← 마무리는 PR(HARNESS.md 6절)

## 현재 상태
- 기준 커밋: `<sha>` / 테스트: `<N/N 통과>`
- 충족한 요구사항: `<F0001, ...>`
- 최근 수정 핵심 파일: `<최대 5개>` ← /compact·새 세션 직후 다시 찾지 않도록
- 미해결 BLOCKER·MAJOR: `<없음 | ID: 요약>`
- 이 세션이 알게 된 실측값·설계 근거 중 아직 문서(docs/·README)에 없는 것: `<없음 | 목록>` ← 있으면 다음 태스크 전에 문서로 옮긴다

## 진행 순서
- [ ] 0. 리허설: 가장 작은 태스크 하나로 커밋 → `dispatch.sh review` → `review-status.sh` → `--done` 한 바퀴. 끝나면 사용량 기록
- [ ] 0.5. (앱·API 프로젝트이고 시간이 있을 때) `/create-verification-skill`로 Feature Map + `verify-<app>` 검증 CLI 구축, 또는 `scripts/smoke.d/` 초안. 이후에는 생성된 CLI만 반복 호출한다
- [ ] 1. `<가장 작은 핵심 기능 1개>` — **수직 슬라이스**: 진입점(API·화면) → 도메인 로직 → 저장소·외부 연동 → 오류 응답 → `scripts/smoke.d/01-<기능>.sh`까지 한 번에 관통한다(계층별로 가로로 나눠 만들지 않는다)
- [ ] 2. `<태스크>` — 완료 조건: `<...>` + (웹 API면) `scripts/smoke.d/0N-<기능>.sh`에 정상 1건·권한/검증 실패 1건 추가
- [ ] N-1. 주석 정리(아래 `NOCOMMENT` 목록 → 메인이 적용·커밋) → `scripts/check.sh` 통과 → `scripts/env-check.sh` FAIL 없음 확인
- [ ] N. 마무리 — `dispatch.sh review PR-<이름> main..HEAD` (+ 필요하면 `dispatch.sh audit FINAL`) → 처리 → (요청 시) PR

## 외부 에이전트 병행 작업 (메인 한도 밖, 메인은 기다리지 않음)
- `scripts/dispatch.sh task SCEN "<공격·경계 시나리오 10개를 JSON 배열로>"` — 구현 초반
- `scripts/dispatch.sh task SPEC "<요구사항별 충족 근거 파일:줄 표>"` — 증거 단계
- `scripts/dispatch.sh task DOCS "<README·docs와 코드 대조>"` — 문서 단계
- `scripts/dispatch.sh task LESSON ".harness/reviews/done/에서 [PROMOTE-TO-LINT] 태그 항목(반복 횟수 무관 우선 포함)과 2회 이상 반복된 BLOCKER·MAJOR 패턴 상위 3개를 찾아, 각각 ① LINT_CMD/ARCH_CHECK_CMD 린트 규칙(원인 해결 안내 메시지 포함) 또는 API·타입 제약 승격안 ② 기존 코드에서 함께 청소할 안티패턴 위치를 제안. 결정론적 강제가 불가능한 판단 항목만 예외적으로 AGENTS.md 6절 후보로 분리."` — 태스크 5개마다(메인은 리뷰 원문을 읽지 않고 제안만 반영. 승격은 HARNESS.md 5절 순서대로)
- `scripts/dispatch.sh task NOCOMMENT "main..HEAD에서 추가된 주석 중 삭제 대상(변명·자명·강제력 없는 경고)을 '파일:줄 — 이유' 목록으로. 코드는 수정하지 않는다"` — PR 직전 1회(외부 에이전트는 목록만, 적용·커밋은 메인)

## 타임박스 (마감이 있을 때. 시간과 한도 둘 다 본다)
| 체크포인트 | 시각 | 한도 사용률 | 미달·초과 시 |
|---|---|---|---|
| 리허설 완료 | `<T+0:30>` | `<기록만>` | 리허설을 첫 태스크로 대신한다 |
| 필수 완료 | `<T+4:00>` | `<60%>` 초과 | 설계 티어 사용 중지, 심화 범위 축소 |
| 기능 동결 | `<마감-0:30>` | — | 문서·PR 정리만 |

## 사용량
| 시점 | 사용률 | 메모 |
|---|---|---|

- 수정 커밋(`*fix`) / 되돌림(`revert`) 수: `<0 / 0>`
- 사용자 체감 지표(기동 시간 / 핵심 응답 시간): `<측정 시 기록>`

## 보류 (MAJOR를 미룰 때 이유와 함께)
-

## 진행 기록 (한 줄씩)
-
