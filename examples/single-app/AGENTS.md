# AGENTS.md — 프로젝트 규칙 (Claude·Codex·agy 공용)

> 예약 서비스 API(Spring Boot 3, Java 21, MySQL 8). 운영 규칙은 `.harness/HARNESS.md`에 있다.
> **AGENTS.md만 자동으로 읽는 도구(Codex·agy)로 메인 세션을 돌리면, 작업 전에 `.harness/HARNESS.md`도 읽는다.**
> **150줄 이내**로 유지한다. 긴 명세·실측 로그는 `docs/`로, 날짜별 변경 이력은 NEXT.md 진행 기록으로 뺀다.

## 0. 경로
| 이름 | 경로 |
|---|---|
| 명세 | `docs/spec.md` |
| 설계·계약 | `docs/design.md` (API 계약 변경은 "개정" 절에 이유와 함께 추가) |
| API 계약 | `docs/openapi.yaml` (컨트롤러와 함께 갱신) |
| 진행 상태 | `.harness/NEXT.md` |
| 리뷰 결과 | `.harness/reviews/` |
| 스택별 명령 | `harness.conf` |
| 비밀값 | `~/.config/harness/secrets/booking-api.env` (양식 `.env.example`) — 저장소 밖 |
| 설계 결정 | `docs/adr/` |

## 1. 명세 요약
| 번호 | 우선 | 요구사항 | 핵심 |
|---|---|---|---|
| F01 | 필수 | 예약 생성 | 같은 좌석·시간대 중복 예약 불가(DB 유니크 + 409) |
| F02 | 필수 | 예약 취소 | 시작 24시간 전까지만. 이후는 422 |
| F03 | 필수 | 내 예약 목록 | 본인 것만. 최신순 페이지(20개) |
| F04 | 선택 | 대기열 알림 | 취소 발생 시 대기 1순위에게 메일(비동기) |

## 2. 구조·계층 규칙
- 패키지는 기능별(`reservation/`, `member/`, `notification/`). 기능 사이 호출은 `*Service` 공개 메서드로만 한다.
- 호출 방향: `Controller → Service → Repository` 한 방향. Controller는 Repository를 직접 쓰지 않는다(ArchUnit `LayerTest`가 막는다).
- 트랜잭션은 Service 메서드에만 건다. 좌석 잠금은 `SeatLockRepository.lockForUpdate`만 쓴다(직접 `SELECT … FOR UPDATE` 금지).
- 오류 응답은 `ProblemDetail`(RFC 9457) 하나로 통일한다. `ErrorCode`에 없는 오류는 먼저 코드를 추가한다.
- 시간은 `Clock` 빈으로 읽는다(`LocalDateTime.now()` 금지 — 테스트에서 시각을 고정할 수 없다).

## 3. 외부 시스템 실측값
| 항목 | 값 / 규칙 |
|---|---|
| 메일 API 응답 | 202 + `{"id": "..."}`. 실패는 4xx 본문 `{"message"}` (2026-11 실측) |
| 메일 API 한도 | 초당 10건. 초과 시 429 + `Retry-After` |

## 4. 보안 규칙 (위반은 BLOCKER)
- 비밀 값을 읽거나 출력하거나 로그·문서·커밋에 남기지 않는다. 시크릿 파일과 `.env`는 열지 않는다. 양식 `.env.example`만 읽는다.
- 값이 필요한 실행은 `scripts/test.sh --live`·`smoke.sh`(packs/app)·`run-local.sh <명령>`이 그 프로세스에만 넣는다.
- `--no-verify`·`git add -f`·훅 변경으로 우회하지 않는다.
- 회원 ID는 서버가 인증 정보에서 꺼낸다. 요청 본문·쿼리의 `memberId`를 믿지 않는다.
- 다른 회원의 예약은 존재 여부도 알리지 않는다(404로 통일).
- 메일 본문·로그에 전화번호·이메일 전체를 남기지 않는다(마스킹 유틸 `Masking` 사용).

## 5. 테스트 기준
- 기본 테스트(`./gradlew test`)는 Testcontainers MySQL로 돌고 키 없이 통과해야 한다.
- 실제 메일 API 테스트는 `@Tag("live")`로 빼고 `scripts/test.sh --live`로만 돌린다.
- 예약 중복·취소 기한·권한(본인 아님)·오류 응답은 MockMvc로 검증한다. mock 호출 확인으로 끝내지 않는다.
- 동시 예약은 `ReservationConcurrencyTest`(스레드 20개)로 유니크 제약이 지켜지는지 본다.

## 6. 프로젝트 고유 리뷰 항목
- 예약·취소 경로에서 좌석 잠금과 트랜잭션 경계가 같은 메서드에 있는가.
- 새 API가 `docs/openapi.yaml`과 같은가.
- 시간 비교에 `Clock`을 쓰는가.

## 7. 문서
- 문서와 주석은 한국어, 코드 식별자는 영어.
- 유지할 문서: `README.md`, `docs/design.md`, `docs/openapi.yaml`
