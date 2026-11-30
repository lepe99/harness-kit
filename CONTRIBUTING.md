# 기여 안내

harness-kit에 기여해 주셔서 고맙습니다. 이 키트는 다른 프로젝트에 복사돼 매 세션 에이전트가 읽는 파일과, 에이전트가 커밋 전에 매번 실행하는 스크립트로 이뤄져 있습니다. 그래서 **작게, 결정론적으로, 어디서나 같은 결과**를 내는 것을 가장 중요하게 봅니다.

## 시작
```bash
/bin/bash tests/smoke-kit.sh            # 전체 테스트 (macOS에서는 기본 Bash 3.2로 키트 전체를 검증)
/bin/bash tests/smoke-kit.sh install    # 이름에 install이 들어간 그룹만
KEEP=1 /bin/bash tests/smoke-kit.sh     # 실패 조사용: 임시 폴더를 남긴다
```
PR을 올리면 CI(`.github/workflows/ci.yml`)가 `ubuntu-latest`와 `macos-latest`(PATH를 바꿔 `/bin/bash` 3.2 강제)에서 같은 테스트를 돌립니다.

## 꼭 지킬 원칙

### 1. 상시 로드 문서 크기 가드 — 111줄 / 10,785바이트
- `AGENTS.md` + `.harness/HARNESS.md`는 모든 세션의 컨텍스트에 매번 들어갑니다. 합계 **111줄 / 10,785바이트 이하**를 넘기지 않습니다(`tests/smoke-kit.sh`가 검사).
- 새 기능의 설명은 README, 템플릿(`.harness/templates/`), 팩 문서(`docs/`), 스크립트 상단 주석에 둡니다. 상시 문서에 한 줄을 더하려면 다른 줄을 줄입니다.
- 에이전트 실수를 막고 싶다면 문장보다 스크립트·린트 규칙으로 막는 방법을 먼저 찾습니다(README "교정 승격 루프").

### 2. Bash 3.2 호환 · BSD/GNU 공통
macOS 기본 `/bin/bash`는 3.2입니다. 모든 `.sh`는 `/bin/bash -n`을 통과하고 3.2에서 동작해야 합니다.
- 쓰지 않는 것: `declare -A`(연관 배열), `mapfile`/`readarray`, `${var,,}`·`${var^^}`, `[[ -v name ]]`, `&>>`, `|&`, 음수 배열 인덱스, `$EPOCHSECONDS`, `coproc`.
- `set -u`에서 빈 배열은 `"${arr[@]}"`가 오류입니다 → `${arr[@]+"${arr[@]}"}`.
- 도구 차이: `sed -i` 대신 임시 파일 + `mv`(또는 `cat tmp > file`로 권한 유지), `grep -P` 금지, `stat`은 `stat -f %Lp … || stat -c %a …`, `date -d` 금지, `readlink -f` 대신 `cd … && pwd -P`.
- 탭 구분 `read`는 `IFS=$'\t'`를 쓰고, 탭이 IFS 공백 문자라 **빈 첫 칸이 사라진다**는 점을 기억합니다(빈 값이 올 수 있는 칸을 뒤에 둡니다).

### 3. Fail-closed · 비밀값
- 점검·게이트 스크립트는 판단할 수 없으면 실패합니다(통과로 처리하지 않음).
- 비밀 값은 변수에만 담고 출력·로그·명령 인자에 남기지 않습니다. 키 이름과 파일 경로만 출력합니다. `curl` 키는 `-K -`(표준 입력 설정)로 넘깁니다.
- 시크릿과 함께 도는 명령(`VERIFY_CMD`·`START_CMD`·`BUILD_CMD`·`LIVE_TEST_CMD`)은 `harness.conf` 값만 읽게 둡니다(환경변수 덮어쓰기 금지).

### 4. 설치·업데이트를 망가뜨리지 않기
- 사용자 프로젝트에 복사되면 안 되는 키트 메타 파일을 새로 만들면 `install.sh`의 `EXCL_TOP`에 추가합니다(현재: `README.md CHANGELOG.md LICENSE CONTRIBUTING.md install.sh .gitignore packs tests .github .git`).
- 키트 파일을 없애면 `install.sh`의 `REMOVED_FILES`에 경로를 넣어 `--update`가 정리하게 합니다.
- `--update`가 덮어쓰는 "키트 소유 파일"(`install.sh`의 `kit_owned`)은 사용자가 고치지 않는다고 약속한 파일뿐입니다. 사용자가 고치는 파일(`AGENTS.md`, `harness.conf`, `models.env`, `NEXT.md`, `smoke.d/`)을 여기에 넣지 않습니다.

## 확장 규약

### 새 오케스트레이터 어댑터 `scripts/orch.d/<name>.sh`
- 이름은 영문 소문자·숫자·`_-`만. `ORCH_BACKEND="<name>"`으로 고릅니다. 다른 스크립트는 고치지 않습니다.
- `scripts/orch.sh` 상단 주석의 계약대로 함수 6개를 구현합니다: `orch_available`, `orch_mode`, `orch_run`, `orch_state`, `orch_stop`, `orch_archive`. 파일은 `source`로 읽히므로 실행 권한을 주지 않습니다.
- **읽기 전용 모드만** 허용합니다. 전체 권한·bypass 모드는 `orch_run` 안에서 화이트리스트로 다시 거부합니다(`MODE_<provider>`로 우회되지 않게).
- 프롬프트(diff 포함)는 명령 인자가 아니라 권한 600 임시 파일 → 표준 입력으로 넘깁니다(`ps`에 보이지 않게).
- 슬롯 모델이 `default`면 모델 플래그를 넘기지 않습니다.
- `tests/smoke-kit.sh`의 `t_orch_cli`처럼 더미 CLI로 인자·결과 파일·`review-status.sh` 판정을 검사하는 테스트를 추가합니다.

### 새 도메인 팩 `packs/<name>/`
- 팩 파일은 프로젝트 루트 기준 경로 그대로 둡니다. 들어갈 수 있는 곳은 `docs/`, `.harness/templates/`, `scripts/`(예: `scripts/smoke.d/`), `harness.conf.<name>.example`, `.claude/settings.<name>.example.json`뿐입니다.
- **상시 로드 문서(`AGENTS.md`·`HARNESS.md`)를 바꾸지 않습니다.** 필요하면 사용자가 `AGENTS.md` 0절 경로표에 1행을 추가하도록 안내합니다.
- 코어 파일과 이름이 겹치지 않게 합니다(`--ignore-existing`이라 겹치면 조용히 빠집니다).
- 함께 고칠 곳: `install.sh`의 `add_pack` 허용 목록과 팩별 안내(`case $p in ...`), README "도메인 팩" 표, `tests/smoke-kit.sh`의 `t_install_packs`.

### 새 스택 감지 (`install.sh`의 `detect_dir`)
- **확실할 때만** 채웁니다. 명령이 실패할 가능성이 있으면(도구 미설치, 기본 스크립트 등) 비워 두고 `D_NOTE`로 알립니다. 빈 값은 `check.sh`에서 "미설정"으로 보일 뿐 실패하지 않습니다.
- `jq`·`node`·`python` 없이도 동작해야 합니다(있으면 써도 되지만 폴백이 필요합니다).
- `tests/smoke-kit.sh`의 `t_install_stacks`에 사례를 추가합니다.

## PR 체크리스트
- [ ] `/bin/bash tests/smoke-kit.sh` 통과 (새 동작에는 테스트 추가)
- [ ] 상시 로드 문서 111줄 / 10,785바이트 이하
- [ ] 문서·주석은 한국어, 코드 식별자는 영어. 사용법이 바뀌면 README와 스크립트 상단 주석을 함께 고친다
- [ ] `CHANGELOG.md`의 맨 위 항목에 한 줄 추가 (호환성이 깨지면 "업데이트" 방법과 함께)
- [ ] 개인 경로·사내 서비스 주소·실제 키·특정 모델 ID를 기본값으로 넣지 않는다(모델은 `<provider>/default`)
