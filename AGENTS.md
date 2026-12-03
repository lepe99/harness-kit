# AGENTS.md — 프로젝트 규칙 (Claude·Codex·agy 공용)

> 프로젝트마다 이 파일만 채운다. `<...>`는 채울 자리다. 운영 규칙(세션·리뷰·한도)은 `.harness/HARNESS.md`에 있다.
> **AGENTS.md만 자동으로 읽는 도구(Codex·agy)로 메인 세션을 돌리면, 작업 전에 `.harness/HARNESS.md`도 읽는다.**
> 이 파일은 **150줄 이내**(`doctor.sh` 기준). 긴 명세·실측 로그는 `docs/`로, 날짜별 변경 이력은 NEXT.md 진행 기록으로 뺀다.

## 0. 경로
| 이름 | 경로 |
|---|---|
| 명세 | `<docs/spec.pdf>` |
| 설계·계약 | `<docs/design.md>` (계약 변경은 이 문서의 "개정" 절에 이유와 함께 추가) |
| 진행 상태 | `.harness/NEXT.md` |
| 리뷰 결과 | `.harness/reviews/` |
| 스택별 명령 | `harness.conf` (검사·테스트·빌드·기동 명령) |
| 비밀값 | `~/.config/harness/secrets/<repo>.env` (양식 `.env.example`) — 저장소 밖. 규칙은 4절 |
| (선택) 용어집·설계 결정·검증 스킬 | `<GLOSSARY.md · docs/adr/ · .claude/skills/verify-<app>/>` |

## 1. 명세 요약
구현 파일 위치는 적지 않는다. 요구사항이 10건을 넘으면 표를 늘리지 않고 0절 명세 경로만 둔다.
| 번호 | 우선 | 요구사항 | 핵심 |
|---|---|---|---|
| `<F0001>` | 필수 | | |

## 2. 구조·계층 규칙
- `<호출 방향: controller → service → repository 한 방향>`
- `<기존 코드 재사용·변경 금지 범위>`
- `<예외·오류 응답 형식>`
- `<금지 API·패턴과 대안: 예) 프로덕트 코드에서 useEffect·임의 setTimeout 금지 → <대안 API>>`
- 경계·금지 규칙은 가능하면 `harness.conf`의 `LINT_CMD`·`ARCH_CHECK_CMD`로 기계적으로 강제한다.

## 3. 외부 시스템 실측값 — 필요할 때만 `docs/`에 실측 결과를 두고 0절에 경로를 적는다. 추측한 값으로 구현하지 않는다.

## 4. 보안 규칙 (위반은 BLOCKER)
- 비밀 값을 읽거나 출력하거나 로그·문서·커밋에 남기지 않는다. 시크릿 파일(0절)과 `.env`·`.env.local`은 `cat`·`grep`·스크립트로도 열지 않는다. 양식 `.env.example`만 읽는다.
- 값이 필요한 실행은 `scripts/test.sh --live`·`run-local.sh <명령>`이 그 프로세스에만 넣는다. 메인 쉘에 export하지 않는다.
- 코드·설정 파일에 비밀 값을 직접 쓰지 않는다(환경 변수 참조 `${DB_PASSWORD}`만). 새 비밀은 `.env.example`에 `KEY=`로 추가하고 값은 사용자에게 채워 달라고 한다.
- `--no-verify`·`git add -f`·훅·권한 설정 변경으로 우회하지 않는다(차단되면 원인을 고친다). 외부 에이전트를 전체 권한 모드로 띄우거나 실행 인자에 비밀 값을 넘기지 않는다.
- `<프로젝트 보안 정책: 예) 사용자 식별자는 서버가 세션에서 꺼낸다 · CSRF 유지 · 외부 전송에 개인정보 금지>`

## 5. 테스트 기준 (실행 명령은 HARNESS.md 1·2절)
- 기본 테스트(`harness.conf`의 `TEST_CMD`)는 DB·키 없이 통과해야 한다.
- 실제 외부 시스템을 부르는 테스트는 기본 실행에서 제외하고(`<@Tag("live")>`) `scripts/test.sh --live`로만 돌린다.
- 핵심 분기·직렬화·인증·오류 응답은 mock 호출 확인으로 끝내지 않고 실제 프레임워크로 검증한다(`<예: MockMvc·TestClient>`).

## 6. 프로젝트 고유 리뷰 항목 (공통 체크리스트·등급은 `.harness/templates/review.md`)
- `<프로젝트 고유 항목: 예) 외부 API 응답은 3절 실측 필드만 쓴다>`

## 7. 문서
- 문서와 주석은 한국어, 코드 식별자는 영어.
