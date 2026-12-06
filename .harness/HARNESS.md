# HARNESS.md — 운영 규칙 (메인 세션용, 벤더·프로젝트와 무관)

프로젝트·보안 규칙은 `AGENTS.md`(보안은 4절), 진행 상태는 `.harness/NEXT.md`, 역할 모델은 `.harness/models.env`(개인 `models.local.env`)에 있다. 이 파일은 프로젝트마다 고치지 않는다.

## 1. 구조
- **메인 세션 하나**가 NEXT.md 순서대로 구현하고 커밋한다. 병렬 구현 에이전트(태스크별 세션·worktree)는 쓰지 않는다.
- 교차 검수·보조 작업은 메인 한도 밖의 외부 에이전트가 맡는다: `scripts/dispatch.sh`(역할 슬롯 `ROLE_REVIEW`·`ROLE_AUDIT`·`ROLE_TASK`·`ROLE_FAST`). 급하지 않은 큰 조사도 `scripts/dispatch.sh task <ID> "<지시>"`로 넘긴다.
- 린트·경계 검사·테스트는 0토큰 쉘 래퍼 `scripts/check.sh`·`scripts/test.sh`를 메인이 직접 실행한다(요약만 출력). 서브에이전트를 띄우지 않는다.
- 런타임 검증은 `scripts/verify.sh`, 로컬 수동 실행은 `scripts/run-local.sh <명령>`으로만 한다(직접 띄우면 시크릿 주입 경로를 벗어난다).
- 티켓 구현은 `/tdd` 스킬이 있으면 그것으로 한다.

## 2. 진행
- 커밋 전 `scripts/check.sh`가 통과해야 한다(개별 테스트 재실행은 `scripts/test.sh`). 실패하면 커밋하지 않고 원인을 고친다.
- 태스크 하나를 끝내면 커밋한다(`feat(<ID>): ...`). 기본 브랜치(`main`·`master`)에는 직접 커밋하지 않고 첫 커밋 전에 작업 브랜치를 만든다. 브랜치 생성·태스크 커밋·직후 리뷰 요청은 미리 받은 승인이라 묻지 않는다(push·PR·병합만 사용자 요청 시).
- 코드 커밋 직후 `.githooks/post-commit`이 리뷰를 자동으로 띄운다(ID `R-<커밋>`, 문서만 바꾼 커밋은 생략). 훅이 없거나 브랜치 전체를 볼 때만 `scripts/dispatch.sh review <ID> <A..B> "<참고할 절>"`을 직접 실행한다.
- 여러 태스크를 이어 갈 때만 NEXT.md 체크박스와 진행 기록(한 줄)을 갱신한다. 태스크 하나로 끝나는 작업은 갱신하지 않는다.

## 3. 리뷰 처리 — 기다리지 않는다
- 리뷰를 띄운 뒤 **결과를 기다리지 않고** 바로 다음 태스크를 진행한다.
- 태스크와 태스크 사이에만 `scripts/review-status.sh`를 실행한다. 리뷰 원문은 열지 않는다(필요하면 해당 줄만 grep).
- 결과가 "진행 중"이거나 없으면 **그대로 다음 태스크로 진행한다.**
- BLOCKER → 확인한 즉시 수정. MAJOR → 다음 확인 시점까지 수정하거나 NEXT.md "보류"에 이유와 함께 적는다. MINOR → 최종 감사까지 보류.
- 수정 커밋도 자동으로 다시 리뷰된다. 처리가 끝나면 `scripts/review-status.sh --done <ID>`.
- `!!` 실패·미도착 작업은 `RETRY=1`로 한 번만 다시 띄우고, 또 실패하면 `--drop <ID>` 후 NEXT.md 보류에 적는다. `!!` 권한 승인 대기는 사용자에게 알린다(대신 승인하지 않는다).

## 4. 토큰·한도
- 단계가 바뀔 때(설계 → 구현 → 증거 → 문서)와 **구현 중 태스크 3~4개마다(또는 큰 기능 완료 후)** NEXT.md "현재 상태"를 갱신하고 `/compact`(또는 새 세션)한다. 컨텍스트가 150k 토큰을 넘으면 단계와 무관하게 바로 한다.
- 문서는 필요한 절만 `grep`·`sed -n`으로 읽는다. 테스트·린트 로그는 `check.sh`·`test.sh` 요약(통과 수 포함)만 본다.

## 5. 하네스를 고칠 때 — 교정은 구조로 승격한다
- 에이전트 실수나 같은 BLOCKER·MAJOR가 2회 이상 나오거나 `review-status.sh`에 "승격 후보"가 보이면, AGENTS.md에 문장을 더하기 전에 ① `harness.conf`의 `LINT_CMD`·`ARCH_CHECK_CMD`에 규칙을 추가하거나(오류 메시지에 금지 이유와 대안을 적는다) ② API·타입·디렉터리 구조를 바꿔 원천 차단한다. 기계적으로 막을 수 없는 판단만 AGENTS.md에 적는다.
- 새 린트·구조 제약을 넣으면 기존 코드의 같은 우회 코드도 그 커밋에서 청소하거나 NEXT.md에 청소 태스크로 바로 등록한다(남겨 두면 다음 에이전트가 복제한다).
- 사고가 나면 원인(누가, 어디서)부터 확인한다. 사람의 일회성 실수에는 장치를 추가하지 않고 사용자에게 알린다.
- 점검 스크립트는 오류가 나면 실패로 판정한다(fail-closed).
- 권한 설정(`.claude/settings*.json`)·`.githooks/`는 고치지 않는다. 필요하면 사용자에게 제안한다.

## 6. 마무리 (PR)
- 공통: `scripts/env-check.sh`가 FAIL 없이 끝나야 한다. 세션만 아는 실측값·설계 근거는 미루지 말고 문서로 옮긴다(NEXT.md "현재 상태").
- 브랜치 전체를 리뷰한다 `scripts/dispatch.sh review PR-<이름> main..HEAD`. 큰 브랜치·릴리스 전에는 저장소 전체 감사 `scripts/dispatch.sh audit FINAL`도 띄운다(진행 중인 개별 리뷰도 기다리지 않는다).
- 로컬 캐시·기존 DB 데이터에 기대지 않는 클린 상태에서 `scripts/check.sh`와 `scripts/verify.sh`(설정돼 있으면)가 통과해야 한다.
- BLOCKER·MAJOR를 처리한 뒤, 사용자가 요청하면 PR을 만든다. 본문은 `.harness/templates/pr.md` 순서로 쓴다.
