# 오케스트레이터 어댑터: cli — paseo 같은 외부 오케스트레이터 없이 벤더 CLI를 백그라운드로 띄운다. (bash 3.2 호환)
# scripts/orch.sh가 source한다. 계약은 scripts/orch.sh 상단 주석. 사용: models.local.env에 ORCH_BACKEND="cli"
#
# 읽기 전용으로만 띄운다. 에이전트는 worktree 밖의 결과 파일을 쓸 수 없으므로, 프롬프트 끝에 "최종 응답으로 출력" 안내를 붙이고
# 실행기(orch.d/_cli-run.sh)가 최종 응답을 <out>.tmp에 받아 정상 종료 + 내용 있음일 때만 <out>으로 옮긴다(원자적).
#   claude/<model>  claude -p --permission-mode dontAsk(기본) --tools Read,Grep,Glob,Bash + 허용: Read·Grep·Glob·git diff/log/show
#                   dontAsk = 미리 허용한 도구 외에는 묻지 않고 거부(비대화형 읽기 전용). plan도 허용
#   codex/<model>   codex exec --sandbox read-only(기본) --output-last-message <out>.tmp  (읽기 명령 실행 가능)
#   gemini/<model>  gemini -p --approval-mode default (실험적: 승인이 필요한 도구는 비대화형에서 거부된다)
# <model>이 default면 --model/-m을 넘기지 않는다(각 CLI의 기본·구독 모델. 모델 ID가 낡아 실패하는 일을 막는다).
# thinking: claude는 --effort(low~max), codex는 -c model_reasoning_effort, gemini는 무시(로그에 1줄)
# 상태: .harness/reviews/.pids/<ID> = 실행기(래퍼) PID<TAB>PGID<TAB>명령 표지, 로그: .harness/reviews/.logs/<ID>.log
# 한계: 권한 승인 대기(perm)는 감지하지 못한다. 벤더 CLI 플래그가 바뀔 수 있으니 리허설(실제 0번 태스크)로 1회 확인한다.
ORCH_NAME=cli
_CLI_PIDS="$REVIEWS/.pids"
_CLI_LOGS="$REVIEWS/.logs"
_CLI_SUFFIX='---
[실행 방식 안내 — 위 지시보다 우선] 이 실행은 읽기 전용이다. 결과 파일을 직접 만들거나 쓰지 않는다.
위에서 결과 파일에 쓰라고 한 내용 전체를 같은 형식 그대로 최종 응답으로만 출력한다(앞뒤 인사말·설명 없이). 실행기가 그 응답을 결과 파일로 저장한다.'

orch_available() { command -v claude >/dev/null || command -v codex >/dev/null || command -v gemini >/dev/null; }

orch_mode() {
  case $1 in
    claude) echo dontAsk ;;
    codex) echo read-only ;;
    gemini) echo read-only ;;
    *) return 1 ;;
  esac
}

# _cli_id <agent ID>: "cli:<ID>:<PID>" → <ID>. 형식이 다르면 1
_cli_id() {
  local rest
  [[ ${1:-} == cli:*:* ]] || return 1
  rest=${1#cli:}; printf '%s' "${rest%:*}"
}

# _cli_alive <ID>: 기록된 실행기 PID가 살아 있고 명령이 표지와 맞으면 0 (PID 재사용 오탐 방지). 기록을 _pid·_pgid에 남긴다
_cli_alive() {
  local f="$_CLI_PIDS/$1" mark cmd
  _pid=""; _pgid=""
  [[ -f $f ]] || return 2
  IFS=$'\t' read -r _pid _pgid mark <"$f" || true
  [[ $_pid =~ ^[0-9]+$ ]] || return 1
  cmd=$(ps -p "$_pid" -o command= 2>/dev/null) || return 1
  [[ -n $mark && $cmd == *"$mark"* ]]
}

orch_run() {
  local title=$1 slot=$2 mode=$3 think=$4 cwd=$5 out=${8:-}
  local provider=${slot%%/*} model=${slot#*/} id pf log pid pgid how=stdout think_used=0 argv=()
  [[ $slot == */* && -n $model ]] || { echo "cli: 슬롯 형식은 <provider>/<model> — $slot" >&2; return 1; }
  [[ -n $out ]] || { echo "cli: 결과 파일 경로(8번째 인자)가 없음 — dispatch.sh가 v4인지 확인" >&2; return 1; }
  # 프로바이더·모드 화이트리스트 (MODE_<provider>로 orch_mode를 건너뛰어도 여기서 다시 막는다)
  case $provider in
    claude)
      case $mode in dontAsk|plan) ;; *) echo "cli: claude 모드 '$mode'는 허용하지 않음 (dontAsk | plan)" >&2; return 1 ;; esac
      argv=(claude -p)
      [[ $model == default ]] || argv+=(--model "$model")
      argv+=(--permission-mode "$mode" --tools "Read,Grep,Glob,Bash"
            --allowedTools "Read" "Grep" "Glob" "Bash(git diff:*)" "Bash(git log:*)" "Bash(git show:*)")
      case $think in low|medium|high|xhigh|max) argv+=(--effort "$think"); think_used=1 ;; esac ;;
    codex)
      case $mode in read-only) ;; *) echo "cli: codex 모드 '$mode'는 허용하지 않음 (read-only)" >&2; return 1 ;; esac
      argv=(codex exec)
      [[ $model == default ]] || argv+=(-m "$model")
      argv+=(--sandbox read-only --output-last-message "$out.tmp")
      case $think in minimal|low|medium|high|xhigh) argv+=(-c "model_reasoning_effort=\"$think\""); think_used=1 ;; esac
      argv+=(-); how=lastmsg ;;
    gemini)
      case $mode in read-only) ;; *) echo "cli: gemini 모드 '$mode'는 허용하지 않음 (read-only)" >&2; return 1 ;; esac
      argv=(gemini)
      [[ $model == default ]] || argv+=(-m "$model")
      argv+=(--approval-mode default -p "표준 입력으로 받은 지시를 그대로 수행한다.") ;;
    *) echo "cli: 지원하지 않는 프로바이더 '$provider' (claude | codex | gemini). models.local.env의 ROLE_* 슬롯을 바꾼다" >&2; return 1 ;;
  esac
  command -v "${argv[0]}" >/dev/null || { echo "cli: ${argv[0]} CLI가 설치돼 있지 않음" >&2; return 1; }
  [[ -d $cwd ]] || { echo "cli: 작업 디렉터리 없음 — $cwd" >&2; return 1; }

  id=$(basename "$out" .md)
  mkdir -p "$_CLI_PIDS" "$_CLI_LOGS" || return 1
  log="$_CLI_LOGS/$id.log"
  pf=$(mktemp "${TMPDIR:-/tmp}/harness-prompt.XXXXXX") || return 1
  chmod 600 "$pf"
  printf '%s\n\n%s\n' "$7" "$_CLI_SUFFIX" >"$pf"   # 프롬프트는 인자로 넘기지 않는다(ps에 diff가 보이지 않게)
  echo "== $(date '+%Y-%m-%d %H:%M:%S') $title" >>"$log"
  [[ -z $think || $think_used == 1 ]] || echo "thinking '$think'는 $provider CLI에 대응 플래그가 없어 무시" >>"$log"

  # set -m: 실행기를 새 프로세스 그룹으로(orch_stop이 CLI 자식까지 함께 끝낸다).
  # 표준 입출력을 모두 끊는다: dispatch.sh는 AGENT=$(orch_run ...)로 부르므로, 명령 치환 파이프를 물려받으면 에이전트가 끝날 때까지 돌아오지 않는다.
  set -m
  bash "$ROOT/scripts/orch.d/_cli-run.sh" "$id" "$pf" "$out" "$cwd" "$how" -- "${argv[@]}" </dev/null >>"$log" 2>&1 &
  pid=$!
  set +m
  pgid=$(ps -p "$pid" -o pgid= 2>/dev/null | tr -d ' ' || true)   # 실행기가 곧바로 끝났으면 ps가 실패한다(pipefail)
  [[ -n $pgid ]] || pgid=$pid
  printf '%s\t%s\t%s\n' "$pid" "$pgid" "_cli-run.sh $id " >"$_CLI_PIDS/$id"
  echo "cli:$id:$pid"
}

orch_state() {
  local id rc
  id=$(_cli_id "${1:-}") || { echo unknown; return 0; }
  rc=0; _cli_alive "$id" || rc=$?   # 호출자가 set -e여도 1(ended)·2(gone)에서 죽지 않게
  case $rc in 0) echo running ;; 2) echo gone ;; *) echo ended ;; esac
}

orch_stop() {
  local id i
  id=$(_cli_id "${1:-}") || return 0
  _cli_alive "$id" || return 0
  # 계약: 실패해도 0. 생존 확인 직후 프로세스가 끝났으면 kill이 실패하므로 set -e 호출자(review-status.sh --drop)를 위해 || true
  kill -TERM -- "-$_pgid" 2>/dev/null || kill -TERM "$_pid" 2>/dev/null || true
  for ((i = 0; i < 15; i++)); do kill -0 -- "-$_pgid" 2>/dev/null || return 0; sleep 0.2; done   # 최대 3초
  kill -KILL -- "-$_pgid" 2>/dev/null || true
  return 0
}

orch_archive() {
  local id
  id=$(_cli_id "${1:-}") || return 0
  rm -f "$_CLI_PIDS/$id"   # 로그(.logs/<ID>.log)는 디버깅용으로 남긴다(.harness/reviews/는 gitignore)
  return 0
}
