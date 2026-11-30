<!-- PR 본문 템플릿. 메인 세션이 PR을 만들 때만 읽는다(HARNESS.md 6절). 해당 없는 절은 지운다. 비밀 값은 쓰지 않는다(AGENTS.md 4절). -->

## 변경 요약
- 무엇을, 왜 바꿨는가 (요구사항 번호: AGENTS.md 1절)
- (큰 기능일 때) 핵심 흐름: 진입점 → 처리 → 저장·응답 3~5줄(또는 간단한 Mermaid 1개)

## 결정론적 검증
- `scripts/check.sh` 마지막 줄을 그대로 붙인다. 예) `결과: PASS (42초)`
- "미설정" 단계가 표시되면 지우지 말고 그대로 둔다(검사 공백을 리뷰어가 볼 수 있게).

## 런타임 검증 아티팩트
- `scripts/verify.sh` 결과 요약: 웹 서버는 `.harness/smoke/latest/summary.md`(결과·커밋·시나리오 표), 그 외(`VERIFY_CMD`)는 `.harness/verify/latest/summary.md`
  - 커밋이 `clean`이고 이 브랜치 HEAD와 같아야 한다. `dirty`거나 다르면 커밋 후 `scripts/verify.sh`를 다시 실행한다.
  - 검증이 미설정(`VERIFY_CMD`·`START_CMD` 모두 없음)이면 그렇게 적는다.
- 핵심 응답 발췌: 시나리오 응답(`<이름>.json`)에서 필요한 필드만 `jq`로 뽑는다.
- (UI 변경 시) 스크린샷·녹화 영상 (`verify-<app>` 등으로 `$SMOKE_OUT`에 저장한 시각 증거)
- (복잡한 상태 흐름이 있을 때만) 상태도(statechart 등)
- 붙이지 않는다: `cookies.txt`, 스모크 폴더 전체, `app.log` 원문, 요청 헤더·토큰

## 교차 리뷰
- 판정: `PR-<이름>` 브랜치 리뷰(+ 최종 감사를 띄웠다면 그 결과)의 `scripts/review-status.sh` 요약
- 보류한 MAJOR와 이유 (NEXT.md "보류")

## 추가·강화한 규칙과 청소한 안티패턴 (있을 때만)
- 새 `LINT_CMD`·`ARCH_CHECK_CMD` 규칙이나 API·타입 제약: 무엇을 막고, 오류 메시지가 어떤 대안을 안내하는가
- 함께 청소한 기존 우회 코드 (남긴 것은 NEXT.md 청소 태스크 위치)
