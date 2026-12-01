# 커스텀 오케스트레이터 어댑터 스캐폴드 (bash 3.2 호환). 계약은 scripts/orch.sh 상단 주석과 CONTRIBUTING.md.
# 쓰는 법 (4단계):
#   1. 프로젝트의 scripts/orch.d/<이름>.sh 로 복사한다(이름: 영문 소문자·숫자·_- , _로 시작하지 않음). 실행 권한은 주지 않는다(source 전용).
#   2. 아래 TODO 6곳(필수 함수 6개)을 그 도구의 CLI에 맞게 채운다. orch_usage는 선택.
#   3. scripts/configure.sh --orch <이름>   (= .harness/models.local.env에 ORCH_BACKEND="<이름>")
#   4. DRY_RUN=1 scripts/dispatch.sh review T0 HEAD~1..HEAD 로 프롬프트·모드를 리허설한 뒤 실제 리뷰 1건으로 확인한다.
# 주의: scripts/orch.d/는 키트 소유 폴더라 install.sh --update가 키트 어댑터(cli·paseo)만 갱신한다. 내 어댑터 파일은 그대로 둔다.
#       읽기 전용 모드만 허용한다. 전체 권한·bypass 모드는 orch_run 안에서 화이트리스트로 다시 거부한다(MODE_<provider>로 우회되지 않게).
ORCH_NAME=mytool   # TODO: 메시지에 보일 이름

# 도구가 설치돼 있으면 0
orch_available() { command -v mytool >/dev/null; }   # TODO

# orch_mode <provider>: 그 프로바이더의 읽기 전용 권한 모드 ID 한 줄. 모르면 1(호출자가 MODE_<provider> 설정을 안내한다)
orch_mode() {
  case $1 in
    claude|codex|antigravity|agy) echo read-only ;;   # TODO: 도구가 쓰는 모드 이름
    *) return 1 ;;
  esac
}

# orch_run <title> <provider/model> <mode> <thinking|""> <cwd> <label> <prompt> <out_file>
#   백그라운드로 띄우고 기다리지 않는다. agent ID 한 줄을 출력하고, 실패하면 0이 아닌 값으로 끝낸다.
#   out_file: 결과 파일 경로. 에이전트가 직접 쓰지 못하는 도구면 최종 응답을 여기에 저장한다(완성된 뒤 한 번에 옮긴다).
orch_run() {
  local title=$1 slot=$2 mode=$3 think=$4 cwd=$5 label=$6 prompt=$7 out=${8:-}
  local provider=${slot%%/*} model=${slot#*/} tmp args=()
  [[ -n $out ]] || { echo "$ORCH_NAME: 결과 파일 경로(8번째 인자)가 없음" >&2; return 1; }
  # 읽기 전용 화이트리스트를 여기서 다시 검사한다(MODE_<provider> 환경변수로 orch_mode를 건너뛰어도 막히게)
  case $mode in read-only) ;; *) echo "$ORCH_NAME: 모드 '$mode'는 허용하지 않음 (read-only)" >&2; return 1 ;; esac
  args=(--title "$title" --provider "$provider" --mode "$mode" --cwd "$cwd" --label "$label")   # TODO: 도구의 실제 옵션
  # model이 default면 모델 옵션을 넘기지 않는다(각 CLI의 기본·구독 모델을 써서 모델 ID가 낡지 않게)
  [[ $model == default ]] || args+=(--model "$model")
  [[ -n $think ]] && args+=(--thinking "$think")
  # 프롬프트는 명령줄 인자로 넘기지 않는다(ps에 보이고 길이 제한이 있다) → 권한 600 임시 파일을 표준 입력으로
  tmp=$(umask 077 && mktemp "${TMPDIR:-/tmp}/harness-prompt.XXXXXX") || return 1
  printf '%s' "$prompt" >"$tmp"
  # TODO: 백그라운드 실행 후 agent ID 출력. 예) mytool run --detach "${args[@]}" <"$tmp"
  mytool run --detach "${args[@]}" <"$tmp" | tail -1
  local rc=${PIPESTATUS[0]}
  rm -f "$tmp"
  return "$rc"
}

# orch_state <agent ID>: running | perm(권한 승인 대기) | ended(끝남·오류) | gone(찾을 수 없음) | unknown
orch_state() {
  [[ -n $1 ]] && orch_available || { echo unknown; return 0; }
  local st
  st=$(mytool status "$1" 2>/dev/null) || { echo gone; return 0; }   # TODO
  case $st in
    running|working) echo running ;;
    waiting-permission) echo perm ;;
    done|failed|stopped) echo ended ;;
    *) echo unknown ;;
  esac
}

# orch_stop <agent ID>: 중지(실패해도 0)
orch_stop() { [[ -n $1 ]] && orch_available && mytool stop "$1" >/dev/null 2>&1; return 0; }   # TODO

# orch_archive <agent ID>: 끝난 에이전트를 목록에서 치운다(실패해도 0, 지원하지 않으면 아무것도 안 함)
orch_archive() { return 0; }   # TODO: 지원하면 mytool archive "$1"

# (선택) orch_usage <agent ID> <리뷰 ID>: 끝난 리뷰어의 사용량을 .harness/metrics/reviewer-usage.jsonl에 한 줄 남긴다(실패해도 0).
#   review-status.sh --done이 부른다. REVIEW_USAGE=0이면 남기지 않는다. 형식은 scripts/orch.d/paseo.sh의 orch_usage를 본다.
# orch_usage() { return 0; }
