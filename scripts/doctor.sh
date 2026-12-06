#!/usr/bin/env bash
# 하네스 상태 진단(읽기 전용, 0토큰): 설치·초기 세팅이 끝났는지 한 화면으로 본다. 값은 출력하지 않는다.
#   scripts/doctor.sh          전체 점검
#   scripts/doctor.sh --cli    교차 리뷰 CLI 점검만(install.sh가 설치 끝에 부른다)
# 항목: AGENTS.md 빈칸·크기 / harness.conf·stacks.conf 명령 / pre-commit 훅 / 검사 게이트 훅 / 시크릿(scripts/env-check.sh 요약)
#       / 역할 슬롯의 CLI 설치·버전·교차 벤더 / (켰을 때만) experimental 의사결정 레이어 / 외부 스킬(충돌·검증 스킬 미연결·리뷰어 스킬 부담, 감지만)
# WARN·FAIL이 있으면 마지막에 문제 해결 가이드(.harness/TROUBLESHOOTING.md) 경로를 한 줄 덧붙인다.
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

# cli_version <명령>: --version 첫 줄(3초 제한, 표준 입력 없음). 실행 실패·빈 출력이면 version unknown
#   구버전 CLI는 키트가 쓰는 플래그(--disable-slash-commands·--ephemeral 등)를 몰라 리뷰가 실패한다 → 버전을 같이 보여 준다
cli_version() {
  local tmp pid i v=""
  tmp=$(mktemp "${TMPDIR:-/tmp}/harness-ver.XXXXXX") || { echo "version unknown"; return 0; }
  "$1" --version </dev/null >"$tmp" 2>&1 &
  pid=$!
  for ((i = 0; i < 30; i++)); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
  if kill -0 "$pid" 2>/dev/null; then kill "$pid" 2>/dev/null; wait "$pid" 2>/dev/null
  elif wait "$pid" 2>/dev/null; then v=$(awk 'NR == 1 { print }' "$tmp" | tr -d '\r' | cut -c1-60); fi
  rm -f "$tmp"
  echo "${v:-version unknown}"
}

check_cli() {
  local installed="" c rv fb eff effv effc slot name missing="" alt="" nocli=0
  for c in claude codex agy; do command -v "$c" >/dev/null && installed="$installed $c"; done   # agy = Antigravity CLI
  installed=${installed# }
  if [[ $ORCH_BACKEND != cli ]]; then   # paseo 등 experimental 어댑터(experimental/README.md)
    if [[ ! -f $ROOT/scripts/orch.d/$ORCH_BACKEND.sh ]]; then warn "오케스트레이터 어댑터 scripts/orch.d/$ORCH_BACKEND.sh 없음 → models.local.env에서 ORCH_BACKEND=\"cli\" (paseo는 experimental/README.md)"
    elif command -v "$ORCH_BACKEND" >/dev/null; then ok "오케스트레이터: $ORCH_BACKEND 설치됨 ($(cli_version "$ORCH_BACKEND"))"
    else warn "오케스트레이터 $ORCH_BACKEND CLI가 없음 → 설치하거나 models.local.env에서 ORCH_BACKEND=\"cli\""; fi
    return
  fi
  info "설치된 에이전트 CLI: ${installed:-없음} (메인: $MAIN_VENDOR)"
  [[ $MAIN_VENDOR == codex ]] && info "Codex 메인: 검사 게이트 훅(.codex/hooks.json)은 이 프로젝트를 신뢰하고 /hooks에서 한 번 승인해야 돈다"
  if [[ -n $installed ]]; then
    local vers=""
    for c in $installed; do vers="${vers:+$vers · }$c $(cli_version "$c")"; done
    info "CLI 버전: $vers"
  fi
  # 리뷰 슬롯: 메인과 같은 벤더면 대체 슬롯으로 바뀐다(대체 CLI가 없으면 같은 벤더 — lib.sh effective_review_slot)
  rv=${ROLE_REVIEW:-}; fb=${ROLE_REVIEW_FALLBACK:-}
  eff=$(effective_review_slot "$MAIN_VENDOR" "$rv" "$fb" cli); effv=$(slot_vendor "$eff"); effc=$(slot_cli "$eff")
  for c in $installed; do   # 설치된 CLI 중 메인과 다른 벤더(슬롯 provider 이름)
    [[ $c == agy ]] && c=antigravity
    [[ $(slot_vendor "$c/default") != "$MAIN_VENDOR" ]] && { alt=$c; break; }
  done
  if ! command -v "$effc" >/dev/null; then warn "교차 리뷰 CLI '$effc'가 없음 — dispatch.sh review가 실패한다"; nocli=1
  elif [[ $effv != "$MAIN_VENDOR" ]]; then ok "교차 리뷰: $effv ($effc, 메인 ${MAIN_VENDOR}와 다른 벤더)"
  elif [[ -n $alt ]]; then warn "리뷰어가 메인과 같은 벤더($effv) — 설치된 다른 벤더($alt)로 교차 리뷰 권장: scripts/configure.sh --review $alt/default:medium"
  else info "단일 벤더 비동기 리뷰: $effv ($effc, 교차 검증 아님·같은 구독 한도 공유 — 다른 벤더 CLI를 추가하면 교차 리뷰 가능)"; fi
  for slot in ROLE_AUDIT ROLE_TASK ROLE_FAST; do
    [[ -n ${!slot:-} ]] || continue
    name=$(slot_cli "${!slot}")
    command -v "$name" >/dev/null || missing="$missing $slot($name)"
  done
  [[ -z $missing ]] || warn "CLI가 없는 슬롯:$missing"
  # 고칠 방법: 설치된 CLI 중 메인과 다른 벤더로 슬롯을 바꾸는 예시
  if [[ -n $missing ]] || (( nocli )); then
    if [[ -n $alt ]]; then
      echo "       → .harness/models.local.env 예시 (설치된 $alt 사용):"
      echo "         ROLE_REVIEW=\"$alt/default:medium\"  ROLE_AUDIT=\"$alt/default:high\"  ROLE_TASK=\"$alt/default:medium\"  ROLE_FAST=\"$alt/default:low\""
    elif command -v "$(slot_cli "$MAIN_VENDOR/default")" >/dev/null; then
      echo "       → 단일 벤더 비동기 리뷰로 쓰려면(같은 구독 한도 공유): scripts/configure.sh --review $MAIN_VENDOR/default:medium --audit $MAIN_VENDOR/default:high --task $MAIN_VENDOR/default:medium --fast $MAIN_VENDOR/default:low"
      echo "         (메인과 다른 벤더 CLI를 설치하면 교차 리뷰가 된다)"
    else
      echo "       → 메인($MAIN_VENDOR)과 다른 벤더 CLI(claude·codex·agy 중 하나)를 설치해야 교차 리뷰를 쓸 수 있다"
    fi
  fi
}

if (( ONLY_CLI )); then echo "교차 리뷰 CLI:"; check_cli; exit 0; fi

KV=$(kit_version); [[ $KV == unknown ]] || KV="v$KV"
echo "하네스 진단: $(repo_name) · harness-kit $KV"
# 1. 상시 로드 문서
if [[ -f AGENTS.md ]]; then
  ph=$(grep -oE '<[^<>`]{2,}>' AGENTS.md | grep -vxF '<...>' | grep -c . || true)
  a_lines=$(wc -l <AGENTS.md | tr -d ' ')
  if (( ph > 0 )); then warn "AGENTS.md에 채우지 않은 자리 표시 약 ${ph}개 (<...>) — README \"설치 후 초기 세팅\""
  else ok "AGENTS.md 자리 표시 없음"; fi
  (( a_lines > 150 )) && warn "AGENTS.md ${a_lines}줄 — 프로젝트 AGENTS.md는 150줄 이내(긴 명세는 docs/로)"
else
  fail "AGENTS.md 없음 — install.sh를 다시 실행한다"
fi
if [[ -f .harness/HARNESS.md ]]; then
  lb=$(cat AGENTS.md .harness/HARNESS.md 2>/dev/null | wc -lc | awk '{ print $1 "줄 / " $2 "바이트" }')
  info "상시 로드 문서(AGENTS.md + HARNESS.md): $lb — 프로젝트 기준은 AGENTS.md 150줄(키트 템플릿 상한 125줄/12,000B와 다른 기준)"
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
[[ -n $SC && -z $VC && ! -x $ROOT/scripts/smoke.sh ]] && warn "START_CMD가 있지만 scripts/smoke.sh가 없음 → install.sh . --pack app (또는 VERIFY_CMD 지정)"
if [[ -f $HARNESS/stacks.conf ]]; then
  n=$(grep -cvE '^[[:space:]]*(#|$)' "$HARNESS/stacks.conf" || true)
  if [[ ! -x $ROOT/scripts/stack-run.sh ]]; then warn ".harness/stacks.conf가 있지만 scripts/stack-run.sh가 없음 → install.sh . --pack monorepo"
  elif [[ ${TEST_CMD:-}${LINT_CMD:-} == *stack-run.sh* ]]; then ok ".harness/stacks.conf ${n}줄, harness.conf에 stack-run.sh 연결됨"
  else warn ".harness/stacks.conf가 있지만 harness.conf가 scripts/stack-run.sh를 부르지 않음 (README \"멀티 스택\")"; fi
fi

# 3. Git 훅
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  hp=$(git config --get core.hooksPath || true)
  ar=on; [[ ${AUTO_REVIEW:-1} == 0 ]] && ar=off
  if [[ $hp == .githooks ]]; then ok "pre-commit 훅 연결됨 (core.hooksPath=.githooks) · post-commit 자동 리뷰=$ar"
  elif [[ -n $hp && -f $hp/pre-commit ]] && grep -q '\.githooks/pre-commit' "$hp/pre-commit"; then ok "pre-commit 훅: $hp/pre-commit에서 키트 검사를 호출"
  else
    gh=$(git rev-parse --git-path hooks/pre-commit 2>/dev/null || true)
    if [[ -n $gh && -f $gh ]] && grep -q '\.githooks/pre-commit' "$gh"; then ok "pre-commit 훅: 기존 훅에서 키트 검사를 호출"
    else warn "pre-commit 훅이 키트 검사(.githooks/pre-commit)를 부르지 않음 → git config core.hooksPath .githooks 또는 기존 훅 끝에 '.githooks/pre-commit || exit 1'"; fi
  fi
  if [[ $hp != .githooks && $ar == on ]]; then
    pc=$hp/post-commit; [[ -n $hp ]] || pc=$(git rev-parse --git-path hooks/post-commit 2>/dev/null || true)
    grep -qs '\.githooks/post-commit' "$pc" || info "자동 리뷰(post-commit) 미연결 — 기존 post-commit 훅에 '.githooks/post-commit || true'를 추가하면 코드 커밋마다 리뷰가 자동으로 돈다"
  fi
else
  warn "Git 저장소가 아님 — git init 후 git config core.hooksPath .githooks"
fi

# 3-1. 검사 게이트 훅 (scripts/stop-gate.sh — 벤더 프로젝트 훅이 부른다)
gate_off=""
for f in claude:.claude/settings.json codex:.codex/hooks.json agy:.agents/hooks.json; do
  grep -qsF "stop-gate.sh ${f%%:*} start" "${f#*:}" && grep -qsF "stop-gate.sh ${f%%:*} stop" "${f#*:}" || gate_off="$gate_off ${f%%:*}(${f#*:})"
done
if [[ ! -x $ROOT/scripts/stop-gate.sh ]]; then warn "scripts/stop-gate.sh 없음 — install.sh --update"
elif [[ -n $gate_off ]]; then warn "검사 게이트 미연결:$gate_off → 키트의 같은 파일에서 hooks(SessionStart·Stop)를 합친다"
else ok "검사 게이트 훅 연결됨 (claude·codex·agy)"; fi
if [[ -s $HARNESS/.gate/error.log ]]; then
  warn "검사 게이트 내부 오류 $(grep -c . "$HARNESS/.gate/error.log")건(오류 때는 막지 않고 통과시켰다) — 최근: $(tail -1 "$HARNESS/.gate/error.log" | cut -c1-160) (.harness/.gate/error.log)"
fi

# 4. 시크릿 (env-check.sh 요약. 이름·경로만 나온다)
if git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  for f in .claude/settings.json .codex/hooks.json .agents/hooks.json; do
    [[ -f $ROOT/$f ]] && git check-ignore -q --no-index "$f" \
      && warn "${f}이 .gitignore로 제외됨 — 시크릿 deny 규칙·검사 게이트 훅이 커밋되지 않아 팀·리뷰어와 공유되지 않는다 → .gitignore에 !$f 추가"
  done
fi
while IFS= read -r m; do [[ -n $m ]] && warn "$m"; done < <(secret_deny_warnings)
if [[ -x $ROOT/scripts/env-check.sh ]] && git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  ec=$("$ROOT/scripts/env-check.sh" 2>&1); ec_rc=$?
  ef=$(grep -c '^FAIL' <<<"$ec" || true); ew=$(grep -c '^WARN' <<<"$ec" || true)
  if (( ec_rc != 0 || ef > 0 )); then fail "시크릿 점검 FAIL ${ef}건 — scripts/env-check.sh로 자세히 본다"
  elif (( ew > 0 )); then warn "시크릿 점검 WARN ${ew}건 — scripts/env-check.sh로 확인한다"
  else ok "시크릿 점검 통과 (scripts/env-check.sh)"; fi
  # 건수는 위 한 줄로만 센다(중복 카운트 없음). 내용(이름·경로만)은 최대 5줄 덧붙인다
  grep -E '^(FAIL|WARN) ' <<<"$ec" | grep -v -e 'Claude Code deny' | head -5 | sed 's/^/       · /'   # deny 범위 경고는 위에서 따로 보였다
elif [[ -f $ROOT/.claude/settings.json ]]; then
  # Git 저장소가 아니면 env-check.sh가 돌지 않으므로 Claude 차단 규칙만 직접 본다
  while IFS= read -r m; do [[ -n $m ]] && warn "$m"; done < <(claude_deny_gaps)
fi

# 5. 교차 리뷰 CLI
check_cli

# 6. 의사결정 레이어 (experimental, 켰을 때만 표시 — experimental/README.md)
if [[ $DECIDER_PROVIDER != none ]]; then
  [[ -x $ROOT/scripts/decide.sh ]] || warn "DECIDER_PROVIDER=${DECIDER_PROVIDER}인데 scripts/decide.sh가 없음 → experimental/README.md"
  key=no; [[ -n $(env_get DECIDER_API_KEY) ]] && key=yes
  info "의사결정 레이어: $DECIDER_PROVIDER · mode=$DECIDER_MODE · model=${DECIDER_MODEL:-기본} · URL $([[ -n ${DECIDER_BASE_URL:-} ]] && echo 있음 || echo 없음) · 키 $([[ $key == yes ]] && echo 있음 || echo 없음)"
  [[ $key == yes && -n ${DECIDER_BASE_URL:-} ]] || warn "키나 URL이 없어 규칙으로 폴백한다"
  command -v jq >/dev/null || warn "jq 없음 — 의사결정 레이어가 규칙으로 폴백한다"
  info "연결 확인: scripts/decide.sh --probe / 기록 보기: scripts/metrics.sh"
fi

# 7. 외부 스킬 (선택 · 감지만 한다. 스킬을 지우거나 설정을 바꾸지 않는다) — README "외부 스킬과 함께 쓰기"
#    ① 하네스와 충돌하는 스킬 ② 검증 스킬(verify-*)이 있는데 harness.conf 미연결 ③ codex·agy 리뷰어가 읽는 전역 스킬이 많음
skill_count() { local d n=0; for d in "$1"/*/; do [[ -f ${d}SKILL.md ]] && n=$((n + 1)); done; echo "$n"; }
check_skills() {
  local roots=() r d name hits="" vhits="" rv fb eff effc n line many=0
  local codex_home=${CODEX_HOME:-$HOME/.codex}
  # 전역: ~/.gemini/config/skills는 agy(Antigravity CLI)의 스킬 경로다(Gemini CLI 지원이 아님)
  for r in "$HOME/.agents/skills" "$HOME/.claude/skills" "$codex_home/skills" "$HOME/.gemini/config/skills" \
           "$ROOT/.agents/skills" "$ROOT/.claude/skills" "$ROOT/.cursor/skills"; do
    [[ -d $r ]] && roots+=("$r")
  done
  # Claude Code 플러그인으로 설치한 스킬(캐시 구조가 바뀌면 못 찾을 수 있다 — README에 감지 한계로 적는다)
  if [[ -d $HOME/.claude/plugins/cache ]]; then
    while IFS= read -r line; do [[ -n $line ]] && roots+=("$line"); done \
      < <(find "$HOME/.claude/plugins/cache" -maxdepth 5 -type d -name skills 2>/dev/null)
  fi
  for r in ${roots[@]+"${roots[@]}"}; do   # bash 3.2 + set -u: 빈 배열 전개 방지
    # 메인 단독·한도 보호·상시 로드 원칙과 부딪히는 스킬(이름이 고유한 것만)
    for name in poteto-mode swarm arena setup-pstack implement-spec interrogate; do
      [[ -d $r/$name ]] && hits="$hits"$'\n'"       - $name ($r/$name)"
    done
    # code-review는 흔한 이름이라 맷 포콕 스킬(두 축 리뷰를 병렬 서브에이전트로 돌림)일 때만 본다
    d="$r/code-review/SKILL.md"
    if [[ -f $d ]] && grep -qF 'Two-axis review' "$d" && grep -qF 'parallel sub-agents' "$d"; then
      hits="$hits"$'\n'"       - code-review ($r/code-review)"
    fi
  done
  if [[ -n $hits ]]; then
    warn "하네스와 충돌하는 외부 스킬 — 메인 세션 하나·메인 한도 원칙과 겹친다(README \"외부 스킬과 함께 쓰기\"):$hits"
  fi
  # 검증 스킬: create-verification-skill 기본 위치(.cursor/skills) 포함. VERIFY_CMD·START_CMD가 둘 다 비면 verify.sh가 돌지 않는다
  for r in "$ROOT/.agents/skills" "$ROOT/.claude/skills" "$ROOT/.cursor/skills"; do
    for d in "$r"/verify-*/; do [[ -f ${d}SKILL.md ]] && vhits="$vhits ${d%/}"; done
  done
  if [[ -n $vhits && -z $VC && -z $SC ]]; then
    warn "검증 스킬이 있지만 harness.conf의 VERIFY_CMD·START_CMD가 비어 있음:$vhits → 스킬의 일괄 실행 스크립트를 VERIFY_CMD에 연결한다"
  fi
  # codex·agy 리뷰어는 ~/.agents/skills(codex는 $CODEX_HOME/skills도)의 스킬 설명을 매 호출 읽는다(v4.4.1 실측: 스킬당 약 64~76토큰)
  rv=${ROLE_REVIEW:-}; fb=${ROLE_REVIEW_FALLBACK:-}; eff=$rv
  [[ $(slot_vendor "$rv") == "$MAIN_VENDOR" && -n $fb ]] && eff=$fb
  effc=$(slot_cli "$eff")
  if [[ $effc == codex || $effc == agy ]]; then
    n=$(skill_count "$HOME/.agents/skills")
    [[ $effc == codex ]] && n=$((n + $(skill_count "$codex_home/skills")))
    if (( n >= 20 )); then
      many=1
      warn "리뷰어($effc)가 읽는 전역 스킬 ${n}개 — 리뷰 호출마다 입력이 늘어난다. 메인이 Claude면 외부 스킬은 ~/.claude/skills에 둔다(codex·agy는 읽지 않음)"
    fi
  fi
  [[ -n $hits || ( -n $vhits && -z $VC && -z $SC ) ]] || (( many )) || ok "외부 스킬: 충돌·미연결 없음"
}
check_skills

echo
GUIDE="문제 해결 가이드: .harness/TROUBLESHOOTING.md"
if (( N_FAIL )); then echo "결과: FAIL ${N_FAIL}건 / WARN ${N_WARN}건"; echo "$GUIDE"; exit 1; fi
echo "결과: OK (WARN ${N_WARN}건은 확인 후 판단)"
(( N_WARN == 0 )) || echo "$GUIDE"
