# 오케스트레이터 어댑터: paseo (선택, ORCH_BACKEND="paseo"). scripts/orch.sh가 source한다. 계약은 scripts/orch.sh 상단 주석. (bash 3.2 호환)
# paseo 에이전트는 템플릿대로 결과 파일({{OUT}})을 직접 쓴다 → orch_run의 8번째 인자(out_file)는 쓰지 않는다.
ORCH_NAME=paseo

orch_available() { command -v paseo >/dev/null; }

orch_mode() {
  case $1 in
    claude|antigravity) echo auto ;;
    codex) echo auto-review ;;
    *) return 1 ;;
  esac
}

orch_run() {
  # <provider>/default → provider만 넘겨 그 프로바이더의 기본 모델을 쓴다
  local args=(--no-wait -q --title "$1" --provider "${2%/default}" --mode "$3" --cwd "$5" --label "$6")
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
