# 기여 안내

harness-kit에 기여해 주셔서 고맙습니다. 이 키트는 다른 프로젝트에 복사돼 매 세션 에이전트가 읽는 파일과, 에이전트가 커밋 전에 매번 실행하는 스크립트로 이뤄져 있습니다. 그래서 **작게, 결정론적으로, 어디서나 같은 결과**를 내는 것을 가장 중요하게 봅니다.

## 시작
```bash
/bin/bash tests/all.sh                  # 코어·팩·experimental 전체 (macOS에서는 기본 Bash 3.2로 키트 전체를 검증)
/bin/bash tests/smoke-kit.sh            # 코어만 (팩: packs/tests/smoke-packs.sh · experimental: experimental/tests/smoke-experimental.sh)
/bin/bash tests/smoke-kit.sh install    # 이름에 install이 들어간 그룹만
KEEP=1 /bin/bash tests/smoke-kit.sh     # 실패 조사용: 임시 폴더를 남긴다
```
PR을 올리면 CI(`.github/workflows/ci.yml`)가 `ubuntu-latest`와 `macos-latest`(PATH를 바꿔 `/bin/bash` 3.2 강제)에서 같은 테스트를 돌립니다.

### 로컬 개발 환경
```bash
git config core.hooksPath .githooks     # 클론 후 한 번: 키트 자신의 pre-commit(키 형태·시크릿 파일 값 검사)으로 커밋을 지킨다
tests/linux.sh                          # Docker(ubuntu:24.04)에서 같은 테스트 — macOS만 돌리면 GNU 도구 차이를 놓친다
```
- pre-commit은 `~/.config/harness/secrets/harness-kit.env`(클론 폴더 이름 기준)의 값을 커밋 내용과 대조합니다. experimental 의사결정 레이어를 실측할 키도 여기에 둡니다(값은 어디에도 출력되지 않습니다).
- 키트 폴더 안에서 스크립트를 돌려 생긴 `.harness/models.local.env`·`.harness/metrics/` 등은 `.gitignore`와 `install.sh`의 `RUNTIME_EX`가 모두 막습니다(커밋·설치 복사 안 됨).
- experimental 의사결정 레이어(TypeSafe Jev)를 고쳤다면 실제 API로 다시 실측합니다:
  ```bash
  # .harness/models.local.env: DECIDER_PROVIDER="jev", DECIDER_BASE_URL="https://api.typesafe.ai/v1/systemone"
  experimental/scripts/decide.sh는 lib.sh 옆에서 돈다 → 프로젝트에 복사한 뒤(experimental/README.md):
  scripts/decide.sh --probe                                                # 스키마·지연·토큰 확인
  scripts/decide.sh --probe --record <키트>/experimental/tests/fixtures/decider/   # 응답 형태가 바뀌었으면 픽스처 갱신(키·계정 정보는 저장되지 않음)
  ```
  `experimental/tests/smoke-experimental.sh`의 mock 서버는 이 실측 픽스처를 틀로 응답합니다. 손으로 만든 응답으로 바꾸지 않습니다.

## 꼭 지킬 원칙

### 1. 상시 로드 문서 크기 가드 — 키트 템플릿 125줄 / 12,000바이트
- `AGENTS.md` + `.harness/HARNESS.md`는 모든 세션의 컨텍스트에 매번 들어갑니다. 키트 템플릿 합계 **125줄 / 12,000바이트 이하**(`tests/smoke-kit.sh`가 검사, v4.5.0 실측 91줄 / 8,885바이트). 사용자 프로젝트의 `AGENTS.md`는 따로 150줄 이내(`doctor.sh`)입니다.
- 새 줄을 넣기 전에 저빈도·중복 문장을 먼저 덜어냅니다(순증 ≤ 0). 행동·규율 문장을 실제로 늘리면 미니 벤치 짝 비교로 비용·성공률을 확인한 뒤 넣습니다.
- 외부 에이전트 템플릿(`.harness/templates/review.md`·`task.md`·`audit.md`)은 리뷰·태스크마다 매번 전송됩니다. v4.5.0 크기 + 약 10%(3,750 · 1,160 · 1,880바이트)를 상한으로 검사합니다. 올리려면 CHANGELOG에 사유를 적습니다.
- 새 기능의 설명은 README, 템플릿(`.harness/templates/`), 팩 문서(`docs/`), 스크립트 상단 주석에 둡니다. 상시 문서에 한 줄을 더하려면 다른 줄을 줄입니다.
- 에이전트 실수를 막고 싶다면 문장보다 스크립트·린트 규칙으로 막는 방법을 먼저 찾습니다(README "교정 승격 루프").

### 2. Bash 3.2 호환 · BSD/GNU 공통
macOS 기본 `/bin/bash`는 3.2입니다. 모든 `.sh`는 `/bin/bash -n`을 통과하고 3.2에서 동작해야 합니다.
- 쓰지 않는 것: `declare -A`(연관 배열), `mapfile`/`readarray`, `${var,,}`·`${var^^}`, `[[ -v name ]]`, `&>>`, `|&`, 음수 배열 인덱스, `$EPOCHSECONDS`, `coproc`.
- `set -u`에서 빈 배열은 `"${arr[@]}"`가 오류입니다 → `${arr[@]+"${arr[@]}"}`.
- 도구 차이: `sed -i` 대신 임시 파일 + `mv`(또는 `cat tmp > file`로 권한 유지), `grep -P` 금지, `date -d` 금지, `readlink -f` 대신 `cd … && pwd -P`.
- `stat`은 **GNU를 먼저**: `stat -c %a … 2>/dev/null || stat -f %Lp …`. GNU에서 `stat -f`는 "파일시스템 정보" 옵션이라, 실패하면서도 정보를 stdout에 찍어 값이 깨집니다(v4.1.1에서 env-check가 Linux에서 늘 FAIL이던 원인).
- `$변수` 바로 뒤에 한글·기호를 붙이지 않습니다(`"$CF에"` ✗ → `"${CF}에"`). UTF-8 로캘의 Bash 3.2는 그 글자까지 변수 이름으로 읽어 `unbound variable`로 끝납니다. `tests/smoke-kit.sh`의 `t_meta`가 검사합니다.
- `set -o pipefail`에서 파이프 뒤쪽이 먼저 끝나는 구조(`… | grep -q`, `… | head`)를 피합니다. 입력이 64KB(파이프 버퍼)를 넘으면 앞쪽이 SIGPIPE(141)로 죽어 판정이 뒤집히거나(`! … | grep -q`) `set -e`에서 스크립트가 멈춥니다. 입력은 here-string(`grep -q … <<<"$x"`)이나 파일로 주고, 자르기는 끝까지 읽는 `awk`로 합니다. 회귀 테스트는 100KB 이상 입력으로 만듭니다.
- `awk`는 BSD awk·gawk·mawk(Ubuntu 기본, 22.04는 구형) 모두에서 돌아야 합니다.
  - 정규식은 프로그램 안 `/.../` 리터럴로 씁니다. `awk -v re="$x"`는 이스케이프를 먼저 풀어 `a\.b`가 `a.b`(임의 문자)가 됩니다. 셸 값을 정규식으로 써야 하면 `ENVIRON`으로 넘기거나 `grep -E`를 씁니다.
  - 반복 횟수 표기(`{8}`, `{6,}`)를 쓰지 않습니다(구형 mawk). 문자열을 이어 붙여 만들거나 `sed -E`를 씁니다.
  - 여러 파일을 읽을 때 `FNR == NR`로 첫 파일을 구분하지 않습니다. 첫 파일이 비면 두 번째 파일까지 첫 파일로 처리됩니다 → `FILENAME == ARGV[1]`.
- 탭 구분 `read`는 `IFS=$'\t'`를 쓰고, 탭이 IFS 공백 문자라 **빈 첫 칸이 사라진다**는 점을 기억합니다(빈 값이 올 수 있는 칸을 뒤에 둡니다).

### 3. Fail-closed · 비밀값
- 점검·게이트 스크립트는 판단할 수 없으면 실패합니다(통과로 처리하지 않음).
- 비밀 값은 변수에만 담고 출력·로그·명령 인자에 남기지 않습니다. 키 이름과 파일 경로만 출력합니다. `curl` 키는 `-K -`(표준 입력 설정)로 넘깁니다.
- 시크릿과 함께 도는 명령(`VERIFY_CMD`·`START_CMD`·`BUILD_CMD`·`LIVE_TEST_CMD`)은 `harness.conf` 값만 읽게 둡니다(환경변수 덮어쓰기 금지).

### 4. 설치·업데이트를 망가뜨리지 않기
- 사용자 프로젝트에 복사되면 안 되는 키트 메타 파일을 새로 만들면 `install.sh`의 `EXCL_TOP`에 추가합니다(현재: `README.md CHANGELOG.md LICENSE CONTRIBUTING.md install.sh .gitignore packs experimental tests examples guides .github .git`). 키트 폴더 안 실행 산출물은 `RUNTIME_EX`에 둡니다.
- 키트 파일을 없애면 `install.sh`의 `REMOVED_FILES`에 경로를 넣어 `--update`가 정리하게 합니다.
- `--update`가 덮어쓰는 "키트 소유 파일"(`install.sh`의 `kit_owned`: `scripts/`(`smoke.d/` 제외)·`.githooks/`·`.harness/HARNESS.md`·`.harness/TROUBLESHOOTING.md`·`.harness/VERSION`·기본 템플릿 4개, 설치된 팩의 `scripts/`(`pack_owned`))은 사용자가 고치지 않는다고 약속한 파일뿐입니다. 갱신 전 내용은 `.harness/.bak/<시각>/`에 백업됩니다. 사용자가 고치는 파일(`AGENTS.md`, `harness.conf`, `models.env`, `NEXT.md`, `smoke.d/`)을 여기에 넣지 않습니다.

## 확장 규약

### 새 오케스트레이터 어댑터 `scripts/orch.d/<name>.sh`
- 이름은 영문 소문자·숫자·`_-`만. `ORCH_BACKEND="<name>"`으로 고릅니다. 다른 스크립트는 고치지 않습니다.
- 시작 템플릿은 [`experimental/examples/custom-orch.sh`](./experimental/examples/custom-orch.sh)입니다. `scripts/orch.sh` 상단 주석의 계약대로 함수 6개를 구현합니다: `orch_available`, `orch_mode`, `orch_run`, `orch_state`, `orch_stop`, `orch_archive`. 파일은 `source`로 읽히므로 실행 권한을 주지 않습니다.
- **읽기 전용 모드만** 허용합니다. 전체 권한·bypass 모드는 `orch_run` 안에서 화이트리스트로 다시 거부합니다(`MODE_<provider>`로 우회되지 않게).
- 프롬프트(diff 포함)는 명령 인자가 아니라 권한 600 임시 파일 → 표준 입력으로 넘깁니다(`ps`에 보이지 않게).
- 슬롯 모델이 `default`면 모델 플래그를 넘기지 않습니다.
- `tests/smoke-kit.sh`의 `t_orch_cli`처럼 더미 CLI로 인자·결과 파일·`review-status.sh` 판정을 검사하는 테스트를 추가합니다.

### 새 도메인 팩 `packs/<name>/`
- 팩 파일은 프로젝트 루트 기준 경로 그대로 둡니다. 들어갈 수 있는 곳은 `docs/`, `.harness/templates/`, `scripts/`(예: `scripts/smoke.d/`), `harness.conf.<name>.example`, `.claude/settings.<name>.example.json`뿐입니다.
- **상시 로드 문서(`AGENTS.md`·`HARNESS.md`)를 바꾸지 않습니다.** 필요하면 사용자가 `AGENTS.md` 0절 경로표에 1행을 추가하도록 안내합니다.
- 코어 파일과 이름이 겹치지 않게 합니다(`--ignore-existing`이라 겹치면 조용히 빠집니다).
- 함께 고칠 곳: `install.sh`의 `add_pack` 허용 목록과 팩별 안내(`case $p in ...`), README "도메인 팩" 표, `tests/smoke-kit.sh`의 `t_install_packs`, 팩 스크립트 동작은 `packs/tests/smoke-packs.sh`.

### 새 스택 감지 (`install.sh`의 `detect_dir`)
- **확실할 때만** 채웁니다. 명령이 실패할 가능성이 있으면(도구 미설치, 기본 스크립트 등) 비워 두고 `D_NOTE`로 알립니다. 빈 값은 `check.sh`에서 "미설정"으로 보일 뿐 실패하지 않습니다.
- `jq`·`node`·`python` 없이도 동작해야 합니다(있으면 써도 되지만 폴백이 필요합니다).
- `tests/smoke-kit.sh`의 `t_install_stacks`에 사례를 추가합니다.

## 실측 제보 (코드 기여 없이)
- **실측 지표 공유**(experimental): `experimental/README.md`대로 `metrics.sh`를 복사한 프로젝트에서 `scripts/metrics.sh --share`를 실행하고, 출력을 눈으로 확인한 뒤 이슈 템플릿 "실측 지표 공유"에 그대로 붙입니다. 리뷰 ID·경로·SHA는 빠지고 OS·bash·키트 버전·오케스트레이터·의사결정 레이어 설정 한 줄만 붙습니다. `.harness/metrics/*.jsonl` 원본은 파일 경로·커밋 SHA가 들어 있으니 첨부하지 않습니다.
- **실패 로그 추출 미적중**: `check.sh`·`test.sh`가 원인 줄을 15줄 안에 못 보여 줬다면, 비밀·사내 경로를 가린 최소 재현 로그(10~30줄)와 기대한 원인 줄을 이슈 템플릿 "실패 로그 추출 미적중"으로 보냅니다. `tests/fixtures/logs/` 회귀 테스트 재료가 됩니다.

## PR 체크리스트
- [ ] `/bin/bash tests/all.sh` 통과(코어·팩·experimental. 새 동작에는 테스트 추가). GNU 도구를 쓰는 곳을 바꿨다면 `tests/linux.sh`도
- [ ] 상시 로드 문서 125줄 / 12,000바이트 이하(순증 ≤ 0 권장)
- [ ] 문서·주석은 한국어, 코드 식별자는 영어. 사용법이 바뀌면 README와 스크립트 상단 주석을 함께 고친다
- [ ] `CHANGELOG.md`의 맨 위 항목에 한 줄 추가 (호환성이 깨지면 "업데이트" 방법과 함께)
- [ ] 개인 경로·사내 서비스 주소·실제 키·특정 모델 ID를 기본값으로 넣지 않는다(모델은 `<provider>/default`)

## 릴리스 (메인테이너)
1. `CHANGELOG.md` 맨 위 항목을 `## vX.Y.Z — YYYY-MM-DD · 요약`으로 확정하고, `.harness/VERSION`(`X.Y.Z` 한 줄)과 README 첫머리 버전 표기를 맞춘다(`t_meta`가 일치를 검사한다).
2. `/bin/bash tests/all.sh`와 `tests/linux.sh`를 통과시킨 뒤 커밋·푸시하고 CI(ubuntu·macOS) 통과를 확인한다.
3. 태그를 단다: `git tag -a vX.Y.Z -m "vX.Y.Z" && git push origin vX.Y.Z`.
