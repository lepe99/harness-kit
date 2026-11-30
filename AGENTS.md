# AGENTS.md — 프로젝트 규칙 (Claude·Codex·Gemini 공용)

> 프로젝트마다 이 파일만 채운다. `<...>`는 채울 자리다. 운영 규칙(세션·리뷰·한도)은 `.harness/HARNESS.md`에 있다.
> **AGENTS.md만 자동으로 읽는 도구(Codex 등)로 메인 세션을 돌리면, 작업 전에 `.harness/HARNESS.md`도 읽는다.**
> **150줄 이내**로 유지한다. 긴 명세·실측 로그는 `docs/`로, 날짜별 변경 이력은 NEXT.md 진행 기록으로 뺀다.
> 경로는 0절 표에만 적고, 다른 문서에서는 "AGENTS.md 0절"처럼 절 이름으로 참조한다.

## 0. 경로
| 이름 | 경로 |
|---|---|
| 명세 | `<docs/spec.pdf>` |
| 설계·계약 | `<docs/design.md>` (계약 변경은 이 문서의 "개정" 절에 이유와 함께 추가) |
| 진행 상태 | `.harness/NEXT.md` |
| 리뷰 결과 | `.harness/reviews/` |
| 스택별 명령 | `harness.conf` (검사·테스트·빌드·기동 명령) |
| 비밀값 | `../.secrets/<repo>.env` (양식 `.env.example`) — 저장소 밖. 규칙은 4절 |
| 용어집 (선택) | `<GLOSSARY.md>` |
| 설계 결정 (선택) | `<docs/adr/>` |
| Feature Map·검증 (선택) | `<.agents/skills/verify-<app>/ 또는 scripts/smoke.d/>` |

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

## 3. 외부 시스템 실측값
`scripts/probe.sh` 결과만 적는다. 실측하지 않은 값으로 구현하지 않는다.
| 항목 | 값 / 규칙 |
|---|---|
| | |

## 4. 보안 규칙 (위반은 BLOCKER)
- 비밀 값을 읽거나 출력하거나 로그·문서·커밋에 남기지 않는다. 시크릿 파일(0절, `~/.config/harness/secrets/`)과 `.env`·`.env.local`은 `cat`·`grep`·스크립트로도 열지 않는다. 양식 `.env.example`만 읽는다.
- 값이 필요한 실행은 `scripts/test.sh --live`·`smoke.sh`·`probe.sh`·`run-local.sh <명령>`이 그 프로세스에만 넣는다. 메인 쉘에 export하지 않는다.
- 코드·설정 파일에 비밀 값을 직접 쓰지 않는다(환경 변수 참조 `${DB_PASSWORD}`만). 새 비밀은 `.env.example`에 `KEY=`로 추가하고 값은 사용자에게 채워 달라고 한다.
- `--no-verify`·`git add -f`·훅·권한 설정 변경으로 우회하지 않는다(차단되면 원인을 고친다). 외부 에이전트를 전체 권한 모드로 띄우거나 실행 인자에 비밀 값을 넘기지 않는다.
- `<인증·권한: 예) 사용자 식별자는 서버가 세션에서 꺼낸다. LLM이 채우는 파라미터로 노출하지 않는다>`
- `<CSRF 등 기존 보안 정책 유지>`
- `<LLM·외부로 보내는 데이터에 개인정보를 넣지 않는다>`

## 5. 테스트 기준 (실행 명령은 HARNESS.md 1·2절)
- 기본 테스트(`harness.conf`의 `TEST_CMD`)는 DB·키 없이 통과해야 한다.
- 실제 외부 시스템을 부르는 테스트는 기본 실행에서 제외하고(`<@Tag("live")>`) `scripts/test.sh --live`로만 돌린다.
- 핵심 도메인 분기·JSON 직렬화·인증·권한·오류 응답(4xx/5xx)은 mock 호출 확인으로 끝내지 않고 실제 프레임워크 슬라이스로 검증한다(`<예: MockMvc·WebTestClient·TestClient>`).

## 6. 프로젝트 고유 리뷰 항목 (공통 체크리스트·등급은 `.harness/templates/review.md`)
- `<예: 외부 API 응답은 3절 실측 필드만 쓴다>`
- `<프로젝트 고유 항목>`

## 7. 문서
- 문서와 주석은 한국어, 코드 식별자는 영어.
- 유지할 문서: `<README.md, docs/...>` (코드와 함께 갱신한다)
