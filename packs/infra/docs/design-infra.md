# 인프라 설계·운영 규칙 (packs/infra)

> 프로젝트마다 `<...>`를 채운다. 인프라 작업 때만 읽는다(상시 로드하지 않는다). 보안 규칙의 원칙은 AGENTS.md 4절이 우선한다.

## 1. 1차 보안 경계는 자격증명이다
- 에이전트가 쓰는 환경(메인 세션 쉘·외부 리뷰어·CI의 검증 단계)에는 **읽기 전용 / plan 전용 자격증명만** 둔다.
  - 클라우드: `<IAM ReadOnlyAccess 등 읽기 역할 / 프로파일 이름>`
  - Kubernetes: `<view ClusterRole에 묶인 kubeconfig 컨텍스트>`
  - 레지스트리: 푸시 권한이 없는 토큰(또는 없음)
- **쓰기 가능한 자격증명은 사람 쉘에만** 둔다(별도 프로파일·별도 터미널). 에이전트 세션에서 그 프로파일로 전환하지 않는다.
- `.claude/settings.infra.example.json`의 deny 목록은 **실수 방지용 보조 장치**다. Claude Code에만 적용되고(Codex·agy 메인 세션에는 효과 없음), `bash -c "..."`·`make deploy`·스크립트 안의 호출처럼 명령 이름을 직접 쓰지 않는 경로는 막지 못한다. 경계는 자격증명으로 만든다.

## 2. 읽기 전용 검사 vs 파괴적 적용
| 구분 | 명령 | 누가 |
|---|---|---|
| 검증(부작용 없음) | `terraform fmt -check`, `terraform validate`, `tflint`, `checkov`/`tfsec`, `hadolint`, `kubeconform`, `helm lint`, `helm template` | 에이전트 — `LINT_CMD`·`ARCH_CHECK_CMD`·`TEST_CMD` |
| 계획(읽기, 상태 조회) | `terraform plan -lock=false -input=false -no-color` | 에이전트 — `VERIFY_CMD` (읽기 전용 자격증명) |
| 적용(상태 변경) | `terraform apply`·`destroy`, `kubectl apply`·`delete`·`patch`·`scale`·`rollout`, `helm install`·`upgrade`·`uninstall`, `docker push` | **사람만**, plan 결과를 확인한 뒤 |

- `terraform plan`도 완전히 부작용이 없지는 않다: state refresh, provider API 호출을 한다. `-lock=false`로 state 잠금을 잡지 않게 하고, `-input=false`로 대화형 입력에서 멈추지 않게 한다.
- plan 출력에는 민감한 값(출력 변수, 리소스 속성)이 섞일 수 있다. `scripts/verify.sh`는 실패 시 오류 15줄을 화면에 내고 전체를 `.harness/verify/<실행>/run.log`(gitignore)에 남긴다. `run.log`를 PR·문서에 그대로 옮기지 않고, `sensitive = true`를 변수·출력에 붙인다.
- `scripts/verify.sh`는 시크릿을 주입하지 않는다. 원격 state·클라우드 API에 자격증명이 필요하면 읽기 전용 프로파일을 환경(예: `AWS_PROFILE=<읽기 프로파일>`)으로 쓰거나, 사람이 `scripts/run-local.sh terraform plan ...`으로 실행한다.

## 3. 디렉터리·모듈 구조
| 경로 | 내용 |
|---|---|
| `<infra/modules/>` | 재사용 모듈. 환경별 값은 넣지 않는다 |
| `<infra/envs/{dev,prod}/>` | 환경별 루트 모듈·backend 설정 |
| `<k8s/ 또는 charts/>` | 매니페스트·Helm 차트 |
| `<Dockerfile·.github/workflows/>` | 이미지·CI |

- (키트 experimental `--auto`를 쓸 때만) 리뷰 강도: `harness.conf`에 `GATE_PRIV_RE`(packs/infra의 `harness.conf.infra.example` 참고)를 넣어 IaC 변경이 `gate-commit.sh`에서 `high`로 분류되게 한다.

## 4. 프로젝트 고유 규칙
- `<예: 모든 리소스에 owner·env 태그 필수 — checkov 커스텀 정책으로 강제>`
- `<예: prod 변경은 PR 본문에 plan 요약(추가·변경·삭제 수)을 붙인다>`
