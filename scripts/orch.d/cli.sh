# 오케스트레이터 어댑터: cli — paseo 같은 외부 오케스트레이터 없이 벤더 CLI를 백그라운드로 띄운다. (bash 3.2 호환)
# scripts/orch.sh가 source한다. 계약은 scripts/orch.sh 상단 주석. 사용: models.local.env에 ORCH_BACKEND="cli"
#
# 읽기 전용으로만 띄운다. 에이전트는 worktree 밖의 결과 파일을 쓸 수 없으므로, 프롬프트 끝에 "최종 응답으로 출력" 안내를 붙이고
# 실행기(orch.d/_cli-run.sh)가 최종 응답을 <out>.tmp에 받아 정상 종료 + 내용 있음일 때만 <out>으로 옮긴다(원자적).
#   claude/<model>  claude -p --permission-mode dontAsk(기본) --tools Read,Grep,Glob,Bash + 허용: Read·Grep·Glob·git diff/log/show
#                   dontAsk = 미리 허용한 도구 외에는 묻지 않고 거부(비대화형 읽기 전용). plan도 허용
#   codex/<model>   codex exec --ephemeral --sandbox read-only(기본) --output-last-message <out>.tmp  (읽기 명령 실행 가능, 세션 미저장)
#   antigravity/<model>  agy(Antigravity CLI, 별칭 슬롯 agy/<model>) --mode plan --sandbox + 설정으로 읽기 명령만 허용(_AGY_SETTINGS)
#                   plan 모드 = 작업 폴더 쓰기·허용 목록 밖 명령을 비대화형에서 거부(기본 모드는 쓰기·명령이 실행되므로 쓰지 않는다).
#                   프롬프트는 --input-format stream-json으로 표준 입력에 넘긴다(-p 텍스트 모드는 표준 입력을 읽지 않는다). jq 필요
#   gemini/<model>  지원 종료(Gemini CLI deprecated) → antigravity/<model>로 바꾼다
# <model>이 default면 --model/-m을 넘기지 않는다(각 CLI의 기본·구독 모델. 모델 ID가 낡아 실패하는 일을 막는다).
# thinking: claude·agy는 --effort(low~max), codex는 -c model_reasoning_effort
# 상태: .harness/reviews/.pids/<ID> = 실행기(래퍼) PID<TAB>PGID<TAB>명령 표지, 로그: .harness/reviews/.logs/<ID>.log
# 사용량 기록(v4.2.1, jq가 있을 때만): claude는 --output-format stream-json --verbose, codex는 --json, agy는 stream-json으로 띄우고
#   실행기가 최종 응답을 꺼낸 뒤 도구 호출 수·git diff 호출 수·턴 수·토큰을 .harness/metrics/reviewer-usage.jsonl에 남긴다.
#   (experimental metrics.sh 6절이 슬롯·첨부 방식별로 비교한다. codex 이벤트 형식은 실사용 미검증.) REVIEW_USAGE=0이면 끈다(agy는 형식만 유지).
# 한계: 권한 승인 대기(perm)는 감지하지 못한다. 벤더 CLI 플래그가 바뀔 수 있으니 리허설(실제 0번 태스크)로 1회 확인한다.
ORCH_NAME=cli
_CLI_PIDS="$REVIEWS/.pids"
_CLI_LOGS="$REVIEWS/.logs"
# agy는 허용 목록 밖 명령이 거부되면 빈 응답으로 끝난다 → 쓸 수 있는 수단을 프롬프트에 적는다(실행기는 그래도 실패하면 1회 재요청)
_AGY_SUFFIX='[agy 실행 안내] 터미널 명령은 git diff·git log·git show·grep·ls·cat·head·tail·wc만 허용된다(그 밖의 명령은 거부되고 리뷰가 실패한다).
파일 찾기·검색·읽기는 내장 도구(find_by_name·grep_search·list_dir·view_file)를 쓴다. 명령이 거부돼도 멈추지 말고 허용된 수단으로 끝까지 마친다.'
_CLI_SUFFIX='---
[실행 방식 안내 — 위 지시보다 우선] 이 실행은 읽기 전용이다. 결과 파일을 직접 만들거나 쓰지 않는다.
위에서 결과 파일에 쓰라고 한 내용 전체를 같은 형식 그대로 최종 응답으로만 출력한다(앞뒤 인사말·설명 없이). 실행기가 그 응답을 결과 파일로 저장한다.'

orch_available() { command -v claude >/dev/null || command -v codex >/dev/null || command -v agy >/dev/null; }
# agy 읽기 전용 허용 목록(접두어 일치, 복합 명령은 부분마다 검사 — 실측). 이 밖의 명령은 비대화형 plan 모드에서 거부되고,
#   agy는 거부를 당하면 빈 응답으로 끝나므로 리뷰 템플릿이 쓰는 읽기 명령(grep -rn 등)을 함께 허용한다.
#   rg(--pre로 명령 실행)·find(-exec)·sed(-i)·git grep(-O로 명령 실행)은 넣지 않는다.
#   git diff/log/show의 --output(파일 쓰기)과 git grep -O는 실행기의 git 보호막이 한 번 더 막는다.
_AGY_SETTINGS='{"permissions":{"allow":["command(git diff)","command(git log)","command(git show)","command(grep)","command(ls)","command(cat)","command(head)","command(tail)","command(wc)"]}}'

orch_mode() {
  case $1 in
    claude) echo dontAsk ;;
    codex) echo read-only ;;
    antigravity|agy) echo plan ;;
    gemini) echo "cli: gemini 슬롯은 지원 종료(Gemini CLI deprecated) — models.local.env의 ROLE_* 를 antigravity/<model>(agy)로 바꾼다" >&2; return 1 ;;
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
  local provider=${slot%%/*} model=${slot#*/} id pf log pid pgid how=stdout think_used=0 argv=() usage_on=0
  [[ ${REVIEW_USAGE:-1} != 0 ]] && command -v jq >/dev/null && usage_on=1   # 사용량 기록(JSON 출력 모드)
  [[ $slot == */* && -n $model ]] || { echo "cli: 슬롯 형식은 <provider>/<model> — $slot" >&2; return 1; }
  [[ -n $out ]] || { echo "cli: 결과 파일 경로(8번째 인자)가 없음 — dispatch.sh가 v4인지 확인" >&2; return 1; }
  # 프로바이더·모드 화이트리스트 (MODE_<provider>로 orch_mode를 건너뛰어도 여기서 다시 막는다)
  case $provider in
    claude)
      case $mode in dontAsk|plan) ;; *) echo "cli: claude 모드 '$mode'는 허용하지 않음 (dontAsk | plan)" >&2; return 1 ;; esac
      # 리뷰어가 쓰지 않는 사용자 전역 스킬·슬래시 커맨드·MCP 서버를 싣지 않는다(v4.3 실측: 스킬 목록이 2번째 호출부터
      # 매 턴 ~11.6만 토큰 → 리뷰 3건 입력 -80%, 비용 -76%). 프로젝트 CLAUDE.md·.claude/settings.json(deny)은 그대로 읽는다.
      # 이 플래그를 모르는 구버전 claude CLI는 리뷰가 실패한다 — 필요 버전은 README "설치".
      argv=(claude -p --disable-slash-commands --strict-mcp-config --mcp-config '{"mcpServers":{}}'
            --no-session-persistence --no-chrome)
      [[ $model == default ]] || argv+=(--model "$model")
      argv+=(--permission-mode "$mode" --tools "Read,Grep,Glob,Bash"
            --allowedTools "Read" "Grep" "Glob" "Bash(git diff:*)" "Bash(git log:*)" "Bash(git show:*)")
      case $think in low|medium|high|xhigh|max) argv+=(--effort "$think"); think_used=1 ;; esac
      if (( usage_on )); then argv+=(--output-format stream-json --verbose); how=claude-json; fi ;;
    codex)
      case $mode in read-only) ;; *) echo "cli: codex 모드 '$mode'는 허용하지 않음 (read-only)" >&2; return 1 ;; esac
      # --ephemeral: 리뷰 대화(diff·읽은 소스 원문)를 ~/.codex/sessions에 남기지 않는다(claude의 --no-session-persistence 대응).
      # 모델 입력은 바뀌지 않는다(v4.4.1 실측). --disable plugins 등·-c 'mcp_servers={}'는 검출 유지를 입증하지 못했거나
      # config.toml의 MCP 서버를 막지 못해 넣지 않았다. 이 플래그를 모르는 구버전 codex CLI는 리뷰가 실패한다 — 필요 버전은 README "설치".
      argv=(codex exec --ephemeral)
      [[ $model == default ]] || argv+=(-m "$model")
      argv+=(--sandbox read-only --output-last-message "$out.tmp")
      case $think in minimal|low|medium|high|xhigh) argv+=(-c "model_reasoning_effort=\"$think\""); think_used=1 ;; esac
      how=lastmsg
      if (( usage_on )); then argv+=(--json); how=lastmsg-json; fi
      argv+=(-) ;;
    antigravity|agy)
      case $mode in plan) ;; *) echo "cli: antigravity 모드 '$mode'는 허용하지 않음 (plan — 기본 모드는 쓰기·명령이 실행된다)" >&2; return 1 ;; esac
      command -v jq >/dev/null || { echo "cli: antigravity(agy) 리뷰어는 jq가 필요함(표준 입력·응답이 JSON)" >&2; return 1; }
      argv=(agy --mode plan --sandbox --disable-slash-commands --settings "$_AGY_SETTINGS"
            --input-format stream-json --output-format stream-json)
      # agy 모델 ID는 effort를 접미사로 가진다(gemini-…-low|medium|high|xhigh). 접미사와 다른 --effort를 함께 주면
      # agy가 실행을 거절한다 → 접미사가 있으면 --effort 대신 같은 계열의 low·medium·high 변형으로 바꾼다(모든 계열에 있음).
      # xhigh·max 등 변형이 없을 수 있는 값은 고정 모델 그대로 두고 thinking을 무시한다(로그에 남는다).
      if [[ $model != default && $model =~ ^(.+)-(low|medium|high|xhigh|max)$ ]]; then
        case $think in low|medium|high) model="${BASH_REMATCH[1]}-$think"; think_used=1 ;; esac
        argv+=(--model "$model")
      else
        [[ $model == default ]] || argv+=(--model "$model")
        case $think in low|medium|high|xhigh|max) argv+=(--effort "$think"); think_used=1 ;; esac
      fi
      argv+=(-p ""); how=agy-json ;;   # -p는 값을 받는 옵션이라 빈 값을 준다(프롬프트는 표준 입력)
    gemini) echo "cli: gemini 슬롯은 지원 종료(Gemini CLI deprecated) — models.local.env의 ROLE_* 를 antigravity/<model>(agy)로 바꾼다" >&2; return 1 ;;
    *) echo "cli: 지원하지 않는 프로바이더 '$provider' (claude | codex | antigravity). models.local.env의 ROLE_* 슬롯을 바꾼다" >&2; return 1 ;;
  esac
  command -v "${argv[0]}" >/dev/null || { echo "cli: ${argv[0]} CLI가 설치돼 있지 않음" >&2; return 1; }
  [[ -d $cwd ]] || { echo "cli: 작업 디렉터리 없음 — $cwd" >&2; return 1; }

  id=$(basename "$out" .md)
  mkdir -p "$_CLI_PIDS" "$_CLI_LOGS" || return 1
  log="$_CLI_LOGS/$id.log"
  pf=$(mktemp "${TMPDIR:-/tmp}/harness-prompt.XXXXXX") || return 1
  chmod 600 "$pf"
  printf '%s\n\n%s\n' "$7" "$_CLI_SUFFIX" >"$pf"   # 프롬프트는 인자로 넘기지 않는다(ps에 diff가 보이지 않게)
  [[ $how == agy-json ]] && printf '%s\n' "$_AGY_SUFFIX" >>"$pf"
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
