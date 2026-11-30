#!/usr/bin/env bash
# 하네스 상태 진단(읽기 전용, 0토큰): 설치·초기 세팅이 끝났는지 한 화면으로 본다. 값은 출력하지 않는다.
#   scripts/doctor.sh          전체 점검
#   scripts/doctor.sh --cli    교차 리뷰 CLI 점검만(install.sh가 설치 끝에 부른다)
# 항목: AGENTS.md 빈칸·크기 / harness.conf·stacks.conf 명령 / pre-commit 훅 / 시크릿(scripts/env-check.sh 요약)
#       / 역할 슬롯의 CLI 설치·교차 벤더 / 의사결정 레이어 설정
# 표시: [OK] [WARN] [FAIL] [INFO]. FAIL(env-check FAIL)이 있으면 exit 1, 그 외 0. jq·외부 CLI 없이 동작한다.
set -uo pipefail
source "$(dirname "$0")/lib.sh"
load_models

ONLY_CLI=0
case ${1:-} in
  "") ;;
  --cli) ONLY_CLI=1 ;;
  *) sed -n '2,4p' "$0" >&2; exit 2 ;;
esac
N_WARN=0; N_FAIL=0
ok()   { echo "[OK]   $*"; }
warn() { echo "[WARN] $*"; N_WARN=$((N_WARN + 1)); }
fail() { echo "[FAIL] $*"; N_FAIL=$((N_FAIL + 1)); }
info() { echo "[INFO] $*"; }

# slot_vendor(교차 검증 벤더)·slot_cli(실행 명령)는 lib.sh에 있다(dispatch.sh와 같은 규칙)

check_cli() {
  local installed="" c rv fb eff effv effc slot name missing="" dep=""
  for c in claude codex agy; do command -v "$c" >/dev/null && installed="$installed $c"; done   # agy = Antigravity CLI
  installed=${installed# }
  if [[ $ORCH_BACKEND == paseo ]]; then
    if command -v paseo >/dev/null; then ok "오케스트레이터: paseo 설치됨"; else warn "오케스트레이터 paseo가 없음 → 설치하거나 models.local.env에서 ORCH_BACKEND=\"cli\""; fi
    return
  fi
  info "설치된 에이전트 CLI: ${installed:-없음} (메인: $MAIN_VENDOR)"
  # 리뷰 슬롯: 메인과 같은 벤더면 대체 슬롯으로 바뀐다(dispatch.sh)
  rv=${ROLE_REVIEW:-}; fb=${ROLE_REVIEW_FALLBACK:-}; eff=$rv
  [[ $(slot_vendor "$rv") == "$MAIN_VENDOR" && -n $fb ]] && eff=$fb
  effv=$(slot_vendor "$eff"); effc=$(slot_cli "$eff")
  if [[ $effv == "$MAIN_VENDOR" ]]; then warn "리뷰어가 메인과 같은 벤더($effv) — 교차 검증이 아님"
  elif [[ $effc == gemini ]]; then warn "리뷰 슬롯 '$eff'는 지원 종료(Gemini CLI) — antigravity/<model>(agy)로 바꾼다"
  elif command -v "$effc" >/dev/null; then ok "교차 리뷰: $effv ($effc, 메인 ${MAIN_VENDOR}와 다른 벤더)"
  else warn "교차 리뷰 CLI '$effc'가 없음 — dispatch.sh review가 실패한다"; fi
  for slot in ROLE_AUDIT ROLE_TASK ROLE_FAST; do
    [[ -n ${!slot:-} ]] || continue
    name=$(slot_cli "${!slot}")
    if [[ $name == gemini ]]; then dep="$dep $slot"   # 예전 gemini 바이너리가 남아 있어도 지원 종료로 본다
    elif ! command -v "$name" >/dev/null; then missing="$missing $slot($name)"; fi
  done
  [[ -z $missing ]] || warn "CLI가 없는 슬롯:$missing"
  [[ -z $dep ]] || warn "지원 종료(Gemini CLI) 슬롯:$dep — antigravity/<model>(agy)로 바꾼다"
  # 고칠 방법: 설치된 CLI 중 메인과 다른 벤더로 슬롯을 바꾸는 예시
  if [[ -n $missing || -n $dep || $effc == gemini || ( $effv != "$MAIN_VENDOR" && -z "$(command -v "$effc" 2>/dev/null || true)" ) ]]; then
    local alt=""
    for c in $installed; do
      [[ $c == agy ]] && c=antigravity   # 슬롯 provider 이름
      [[ $(slot_vendor "$c/default") != "$MAIN_VENDOR" ]] && { alt=$c; break; }
    done
    if [[ -n $alt ]]; then
      echo "       → .harness/models.local.env 예시 (설치된 $alt 사용):"
      echo "         ROLE_REVIEW=\"$alt/default:medium\"  ROLE_AUDIT=\"$alt/default:high\"  ROLE_TASK=\"$alt/default:medium\"  ROLE_FAST=\"$alt/default:low\""
    else
      echo "       → 메인($MAIN_VENDOR)과 다른 벤더 CLI(claude·codex·agy 중 하나)를 설치해야 교차 리뷰를 쓸 수 있다. 쓰지 않으면 dispatch.sh만 생략한다"
    fi
  fi
}

if (( ONLY_CLI )); then echo "교차 리뷰 CLI:"; check_cli; exit 0; fi

echo "하네스 진단: $(repo_name)"
# 1. 상시 로드 문서
if [[ -f AGENTS.md ]]; then
  ph=$(grep -oE '<[^<>`]{2,}>' AGENTS.md | grep -vxF '<...>' | grep -c . || true)
  a_lines=$(wc -l <AGENTS.md | tr -d ' ')
  if (( ph > 0 )); then warn "AGENTS.md에 채우지 않은 자리 표시 약 ${ph}개 (<...>) — README \"설치 후 초기 세팅\""
  else ok "AGENTS.md 자리 표시 없음"; fi
  (( a_lines > 150 )) && warn "AGENTS.md ${a_lines}줄 — 150줄 이내 권장(긴 명세는 docs/로)"
else
  fail "AGENTS.md 없음 — install.sh를 다시 실행한다"
fi
if [[ -f .harness/HARNESS.md ]]; then
  lb=$(cat AGENTS.md .harness/HARNESS.md 2>/dev/null | wc -lc | awk '{ print $1 "줄 / " $2 "바이트" }')
  info "상시 로드 문서(AGENTS.md + HARNESS.md): $lb"
else
  fail ".harness/HARNESS.md 없음 — install.sh --update"
fi

# 2. 명령 설정
set_list=""; unset_list=""
for k in LINT_CMD ARCH_CHECK_CMD TEST_CMD; do
  if [[ -n ${!k:-} ]]; then set_list="$set_list ${k%_CMD}"; else unset_list="$unset_list ${k%_CMD}"; fi
done
VC=$(_file_get VERIFY_CMD "$ROOT/harness.conf"); SC=$(_file_get START_CMD "$ROOT/harness.conf")
if [[ -n $VC ]]; then set_list="$set_list VERIFY"; elif [[ -n $SC ]]; then set_list="$set_list START(스모크)"; else unset_list="$unset_list VERIFY/START"; fi
[[ -z $set_list ]] || ok "harness.conf 설정됨:$set_list"
[[ -z $unset_list ]] || warn "harness.conf 미설정:$unset_list (비워도 check.sh는 통과하지만 해당 검사는 돌지 않는다)"
if [[ -f $HARNESS/stacks.conf ]]; then
  n=$(grep -cvE '^[[:space:]]*(#|$)' "$HARNESS/stacks.conf" || true)
  if [[ ${TEST_CMD:-}${LINT_CMD:-} == *stack-run.sh* ]]; then ok ".harness/stacks.conf ${n}줄, harness.conf에 stack-run.sh 연결됨"
  else warn ".harness/stacks.conf가 있지만 harness.conf가 scripts/stack-run.sh를 부르지 않음 (README \"멀티 스택\")"; fi
fi

# 3. Git 훅
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  hp=$(git config --get core.hooksPath || true)
  if [[ $hp == .githooks ]]; then ok "pre-commit 훅 연결됨 (core.hooksPath=.githooks)"
  elif [[ -n $hp && -f $hp/pre-commit ]] && grep -q '\.githooks/pre-commit' "$hp/pre-commit"; then ok "pre-commit 훅: $hp/pre-commit에서 키트 검사를 호출"
  else
    gh=$(git rev-parse --git-path hooks/pre-commit 2>/dev/null || true)
    if [[ -n $gh && -f $gh ]] && grep -q '\.githooks/pre-commit' "$gh"; then ok "pre-commit 훅: 기존 훅에서 키트 검사를 호출"
    else warn "pre-commit 훅이 키트 검사(.githooks/pre-commit)를 부르지 않음 → git config core.hooksPath .githooks 또는 기존 훅 끝에 '.githooks/pre-commit || exit 1'"; fi
  fi
else
  warn "Git 저장소가 아님 — git init 후 git config core.hooksPath .githooks"
fi

# 4. 시크릿 (env-check.sh 요약. 이름·경로만 나온다)
if [[ -x $ROOT/scripts/env-check.sh ]] && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  ec=$("$ROOT/scripts/env-check.sh" 2>&1); ec_rc=$?
  ef=$(grep -c '^FAIL' <<<"$ec" || true); ew=$(grep -c '^WARN' <<<"$ec" || true)
  if (( ec_rc != 0 || ef > 0 )); then fail "시크릿 점검 FAIL ${ef}건 — scripts/env-check.sh로 자세히 본다"
  elif (( ew > 0 )); then warn "시크릿 점검 WARN ${ew}건 — scripts/env-check.sh로 확인한다"
  else ok "시크릿 점검 통과 (scripts/env-check.sh)"; fi
fi

# 5. 교차 리뷰 CLI
check_cli

# 6. 의사결정 레이어
if [[ $DECIDER_PROVIDER == none ]]; then
  info "의사결정 레이어: 꺼짐(none) — 규칙만 사용. 켜는 법은 README \"의사결정 레이어\""
else
  key=no; [[ -n $(env_get DECIDER_API_KEY) ]] && key=yes
  info "의사결정 레이어: $DECIDER_PROVIDER · mode=$DECIDER_MODE · model=${DECIDER_MODEL:-기본} · URL $([[ -n ${DECIDER_BASE_URL:-} ]] && echo 있음 || echo 없음) · 키 $([[ $key == yes ]] && echo 있음 || echo 없음)"
  [[ $key == yes && -n ${DECIDER_BASE_URL:-} ]] || warn "키나 URL이 없어 규칙으로 폴백한다"
  command -v jq >/dev/null || warn "jq 없음 — 의사결정 레이어가 규칙으로 폴백한다"
  info "연결 확인: scripts/decide.sh --probe / 기록 보기: scripts/metrics.sh"
fi

echo
if (( N_FAIL )); then echo "결과: FAIL ${N_FAIL}건 / WARN ${N_WARN}건"; exit 1; fi
echo "결과: OK (WARN ${N_WARN}건은 확인 후 판단)"
