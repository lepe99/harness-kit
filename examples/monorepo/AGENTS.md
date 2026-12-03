# AGENTS.md — 프로젝트 규칙 (Claude·Codex·agy 공용)

> 중고 거래 플랫폼 모노레포: `backend/`(Spring Boot, Gradle) · `web/`(React, Vite) · `batch/`(Go 정산 배치). 운영 규칙은 `.harness/HARNESS.md`.
> **AGENTS.md만 자동으로 읽는 도구(Codex·agy)로 메인 세션을 돌리면, 작업 전에 `.harness/HARNESS.md`도 읽는다.**
> **150줄 이내**로 유지한다. 스택별 상세 규칙은 각 폴더의 `README.md`에 두고 여기에는 경계만 적는다.

## 0. 경로
| 이름 | 경로 |
|---|---|
| 명세 | `docs/spec.md` |
| 설계·계약 | `docs/design.md` (서비스 간 계약 변경은 "개정" 절에) |
| API 계약 | `backend/src/main/resources/openapi.yaml` (web의 타입은 여기서 생성) |
| 진행 상태 | `.harness/NEXT.md` |
| 리뷰 결과 | `.harness/reviews/` |
| 스택별 명령 | `.harness/stacks.conf` (harness.conf는 `scripts/stack-run.sh`만 부른다 — `--pack monorepo`) |
| 비밀값 | `~/.config/harness/secrets/market.env` (양식 `.env.example`) — 저장소 밖 |
| 설계 결정 | `docs/adr/` |

## 1. 명세 요약
요구사항이 많아 표 대신 `docs/spec.md`를 본다. 우선순위가 높은 경계만 적는다.
- 결제 금액은 `backend`만 계산한다. `web`은 표시만 한다.
- 정산은 `batch`가 매일 04:00(KST)에 전날 거래를 집계한다. `backend`는 정산 테이블을 읽기만 한다.

## 2. 구조·계층 규칙
- 스택 사이는 HTTP API(`openapi.yaml`)와 DB 정산 테이블로만 만난다. 다른 스택의 코드를 import하지 않는다.
- `backend`: 기능별 패키지, `Controller → Service → Repository`. 경계는 ArchUnit(`backend|arch`)이 막는다.
- `web`: 서버 상태는 `@tanstack/react-query`로만 읽는다. 컴포넌트에서 `fetch` 직접 호출 금지(eslint `no-restricted-globals`).
- `web`의 API 타입은 `npm --prefix web run gen:api`로 생성한다. 손으로 고치지 않는다.
- `batch`: 한 실행은 한 트랜잭션. 재실행해도 결과가 같아야 한다(같은 날짜면 덮어쓰기).
- 금액은 모든 스택에서 정수(원)로 다룬다. 부동소수점 금지.

## 3. 외부 시스템 실측값
| 항목 | 값 / 규칙 |
|---|---|
| PG 결제 승인 응답 | `approvedAt`은 ISO-8601 +09:00, 금액은 문자열 (2026-10 실측) |
| PG 웹훅 재시도 | 실패 시 1·5·30분 3회. 같은 `eventId`가 다시 온다 → 멱등 처리 |

## 4. 보안 규칙 (위반은 BLOCKER)
- 비밀 값을 읽거나 출력하거나 로그·문서·커밋에 남기지 않는다. 시크릿 파일과 `.env`는 열지 않는다.
- 값이 필요한 실행은 `scripts/test.sh --live`·`smoke.sh`(packs/app)·`run-local.sh <명령>`이 그 프로세스에만 넣는다.
- `--no-verify`·`git add -f`·훅 변경으로 우회하지 않는다.
- 판매자·구매자 ID는 서버가 세션에서 꺼낸다. 웹훅은 서명 검증 뒤에만 처리한다.
- `web` 번들에 서버 키를 넣지 않는다(`VITE_` 접두 변수는 공개 값만).

## 5. 테스트 기준
- 기본 테스트는 스택별로 키 없이 통과한다: `backend`(Testcontainers), `web`(vitest), `batch`(go test + Docker MySQL).
- PG 실제 호출은 `@Tag("live")`로 빼고 `scripts/test.sh --live`로만.
- 금액 계산·권한·웹훅 멱등은 backend MockMvc 테스트로 검증한다.

## 6. 프로젝트 고유 리뷰 항목
- 계약(`openapi.yaml`)을 바꿨으면 `web` 생성 타입도 같은 커밋에 있는가.
- 금액이 정수로 흐르는가(`double`·`Number` 연산 없음).
- 정산 SQL이 재실행에 안전한가.

## 7. 문서
- 문서와 주석은 한국어, 코드 식별자는 영어.
- 유지할 문서: `README.md`, `docs/design.md`, 스택별 `*/README.md`
