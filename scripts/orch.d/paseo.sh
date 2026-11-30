# 오케스트레이터 어댑터: paseo (선택, ORCH_BACKEND="paseo"). scripts/orch.sh가 source한다. 계약은 scripts/orch.sh 상단 주석. (bash 3.2 호환)
# paseo 에이전트는 템플릿대로 결과 파일({{OUT}})을 직접 쓴다 → orch_run의 8번째 인자(out_file)는 쓰지 않는다.
ORCH_NAME=paseo

orch_available() { command -v paseo >/dev/null; }

orch_mode() {
  case $1 in
    claude|antigravity|agy) echo auto ;;   # agy = antigravity 별칭(cli 어댑터와 같은 슬롯을 쓸 수 있게)
    codex) echo auto-review ;;
    *) return 1 ;;
  esac
}

orch_run() {
  # <provider>/default → provider만 넘겨 그 프로바이더의 기본 모델을 쓴다
  local slot=$2; [[ $slot == agy/* ]] && slot="antigravity/${slot#agy/}"   # paseo의 provider 이름은 antigravity
  local args=(--no-wait -q --title "$1" --provider "${slot%/default}" --mode "$3" --cwd "$5" --label "$6")
  [[ -n $4 ]] && args+=(--thinking "$4")
  paseo run "${args[@]}" -- "$7" | tail -1   # --: 프롬프트가 -로 시작해도 옵션으로 읽지 않게
}

orch_state() {
  [[ -n $1 ]] && orch_available && command -v jq >/dev/null || { echo unknown; return 0; }
  local st
  st=$(paseo inspect "$1" --json 2>/dev/null \
       | jq -r 'if ((.PendingPermissions // []) | length) > 0 then "perm" else (.Status // "unknown") end' 2>/dev/null) \
    || { echo gone; return 0; }
  case $st in
    perm) echo perm ;;
    idle|closed|error|failed|stopped) echo ended ;;
    running|initializing|starting|working|busy) echo running ;;
    "") echo gone ;;
    *) echo unknown ;;
  esac
}

orch_stop() { [[ -n $1 ]] && orch_available && paseo stop "$1" >/dev/null 2>&1; return 0; }
orch_archive() { [[ -n $1 ]] && orch_available && paseo archive "$1" >/dev/null 2>&1; return 0; }

# orch_usage <agent ID> <리뷰 ID>: paseo logs --json의 도구 호출(tool_call, 명령)·응답(assistant_message) 수를 남긴다.
#   토큰은 paseo가 마지막 턴 값(inspect의 LastUsage)만 주므로 합계 칸(input_total)은 비우고 last_turn_usage에 참고용으로 둔다.
#   jq 필요, REVIEW_USAGE=0이면 남기지 않는다. 로그가 클 수 있어 명령줄 인자가 아니라 임시 파일로 jq에 넘긴다.
orch_usage() {
  [[ -n ${1:-} && ${REVIEW_USAGE:-1} != 0 ]] && orch_available && command -v jq >/dev/null || return 0
  local d row
  d=$(mktemp -d "${TMPDIR:-/tmp}/paseo-usage.XXXXXX") || return 0
  paseo logs "$1" --json >"$d/logs" 2>/dev/null || { rm -rf "$d"; return 0; }
  paseo inspect "$1" --json >"$d/inspect" 2>/dev/null || echo '{}' >"$d/inspect"
  row=$(jq -c -n --slurpfile l "$d/logs" --slurpfile i "$d/inspect" --arg id "$2" --argjson ts "$(date +%s)" '
    ([$l[0].items[]? | select(.type == "tool_call")]) as $tc
    | {kind: "reviewer_usage", ts: $ts, id: $id, provider: (($i[0].Provider // "paseo") | tostring), backend: "paseo", ok: true,
       duration_s: null, num_turns: ([$l[0].items[]? | select(.type == "assistant_message")] | length),
       tool_calls: ($tc | length),
       diff_calls: ($tc | map(select(((.detail.command // "") | tostring | test("git[[:space:]]+diff")))) | length),
       input_tokens: null, cache_creation_input_tokens: null, cache_read_input_tokens: null, output_tokens: null,
       input_total: null, cost_usd: null, last_turn_usage: ($i[0].LastUsage // null)}' 2>/dev/null) || row=""
  rm -rf "$d"
  [[ -n $row ]] && mkdir -p "$HARNESS/metrics" 2>/dev/null && printf '%s\n' "$row" >>"$HARNESS/metrics/reviewer-usage.jsonl" 2>/dev/null
  return 0
}
