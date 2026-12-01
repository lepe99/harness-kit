# examples — 채운 뒤의 모습

`install.sh`가 프로젝트에 복사하지 않는 참고 자료다. 가상의 프로젝트 두 개로, `AGENTS.md`·`harness.conf`를 **어느 정도 밀도로** 채우는지 보여 준다.

| 폴더 | 프로젝트 | 볼 파일 |
|---|---|---|
| [`single-app/`](./single-app/) | Spring Boot 단일 API 서버(예약 서비스) | `AGENTS.md`, `harness.conf` |
| [`monorepo/`](./monorepo/) | 백엔드(Gradle)·프론트(Node)·배치(Go) 모노레포 | `AGENTS.md`, `harness.conf`, `.harness/stacks.conf` |
| [`custom-orch.sh`](./custom-orch.sh) | 커스텀 오케스트레이터 어댑터 스캐폴드(필수 함수 6개) | 복사 → `scripts/orch.d/<이름>.sh` |

쓰는 법
- 그대로 복사하지 않는다. 절의 구성과 문장 길이만 참고하고, 내용은 내 프로젝트에서 확인한 것만 적는다.
- `AGENTS.md`는 150줄 이내로 둔다. 긴 명세·실측 로그는 `docs/`로 빼고 경로만 0절에 적는다.
- 규칙 문장보다 `harness.conf`의 `LINT_CMD`·`ARCH_CHECK_CMD`로 기계적으로 막는 쪽을 먼저 고른다(README "교정 승격 루프").
