# experimental — 기본 설치에서 뺀 기능

v4.5.0 빼기 감사에서 **기본 흐름에서 쓰이지 않았거나 효과가 확인되지 않은 기능**을 여기로 옮겼습니다. 지워진 것은 아닙니다. `install.sh`(신규·`--update`)는 이 폴더를 복사하지 않고, 코어 문서·`configure.sh`도 이 기능들을 안내하지 않습니다. 필요하면 아래처럼 직접 켭니다. 키트가 동작을 보장하는 범위는 `experimental/tests/smoke-experimental.sh`가 검사하는 데까지입니다.

| 기능 | 파일 | 옮긴 이유 |
|---|---|---|
| 의사결정 레이어(TypeSafe Jev) | `scripts/decide.sh` · `scripts/gate-questions.json` | 리뷰어 단독 비교에서 검출 향상 기준을 넘지 못함. 실험은 계속 가능 |
| 리뷰 자동 라우팅 `--auto`·`AUTO_ROUTE=1` | `scripts/gate-commit.sh` | 기본 흐름에서 쓰이지 않음(작은 diff의 `low` 조정은 코어 `dispatch.sh`에 그대로 있음) |
| 계측 집계 | `scripts/metrics.sh` | 원자료(`.harness/metrics/*.jsonl`)는 코어가 계속 남긴다. 집계만 여기에 |
| 팀 시크릿 배포(AWS SSM) | `scripts/pull-secrets.sh` | 관찰된 수요 없음 |
| paseo 오케스트레이터 어댑터 | `scripts/orch.d/paseo.sh` | 기본 흐름에서 쓰이지 않음 |
| 커스텀 오케스트레이터 예시 | `examples/custom-orch.sh` | 어댑터를 새로 만들 때만 필요 |
| 가이드 | [`guides/decider-and-metrics.md`](./guides/decider-and-metrics.md) | 위 기능의 설명 |

## 켜는 법

```bash
# 키트 폴더에서: 필요한 스크립트만 프로젝트 scripts/로 복사한다(여기서는 전부)
rsync -a experimental/scripts/ <프로젝트>/scripts/
```

- **의사결정 레이어**: `.harness/models.local.env`에 `DECIDER_PROVIDER="jev"`·`DECIDER_MODE="shadow"`·`DECIDER_BASE_URL="https://api.typesafe.ai/v1/systemone"`를 적고, 키는 시크릿 파일(`~/.config/harness/secrets/<repo>.env`)에 `DECIDER_API_KEY=`로 넣습니다. 레닥션된 diff 발췌가 외부로 전송되므로 팀 동의 후 켭니다. 확인: `scripts/decide.sh --probe`.
- **`--auto`**: `scripts/gate-commit.sh`가 있으면 `scripts/dispatch.sh review <ID> <범위> --auto`가 동작합니다(없으면 이 문서를 가리키며 실패합니다).
- **paseo**: `.harness/models.local.env`에 `ORCH_BACKEND="paseo"`(또는 `scripts/configure.sh --orch paseo`). `scripts/doctor.sh --cli`가 설치를 확인합니다.
- **커스텀 어댑터**: `examples/custom-orch.sh`를 프로젝트의 `scripts/orch.d/<이름>.sh`로 복사해 함수 6개를 구현합니다([`guides/custom-models-orch.md`](../guides/custom-models-orch.md) Q4).

복사한 파일은 `install.sh --update`가 갱신하지 않습니다. 키트를 올린 뒤에는 같은 `rsync`를 다시 실행합니다.

## 테스트

```bash
/bin/bash experimental/tests/smoke-experimental.sh      # 이 폴더만
/bin/bash tests/all.sh                                  # 코어 · 팩 · experimental
```
