#!/usr/bin/env bash
# 외부 에이전트(dispatch.sh) 작업 결과를 요약한다. 메인 세션은 리뷰 원문 대신 이 출력만 읽는다. 결과가 없으면 기다리지 말고 진행한다.
#   scripts/review-status.sh               도착한 결과(판정 + BLOCKER·MAJOR 줄)와 미도착 작업의 상태
#   scripts/review-status.sh --done <ID>   처리 끝난 결과를 done/으로 옮기고 정리(에이전트 보관 처리 포함).
#                                          판정·지적 개수를 .harness/metrics/reviews.jsonl에 남긴다(experimental metrics.sh가 읽음)
#   scripts/review-status.sh --drop <ID>   결과 없이 포기(재시도도 실패한 작업). 에이전트 중지·worktree 정리
# 표시: ==(도착) ..(진행 중) !!(확인 필요: 실패·권한 대기·오래 미도착·형식 불일치)
set -euo pipefail
source "$(dirname "$0")/lib.sh"
source "$ROOT/scripts/orch.sh"   # orch_state·orch_stop·orch_archive (ORCH_BACKEND의 어댑터)
STALE_MIN=${STALE_MIN:-30}
ITEM_RE='^[[:space:]]*([-*]|[0-9]+\.)?[[:space:]]*[*_]*\[(BLOCKER|MAJOR)\]'   # 지적 항목은 줄 맨 앞의 [등급]만 센다
LEVEL_RE='^[[:space:]]*([-*]|[0-9]+\.)?[[:space:]]*[*_]*\['   # 지적 항목 줄 앞부분(등급 이름은 뒤에 붙인다)
PROMO_RE='^[[:space:]]*([-*]|[0-9]+\.)?[[:space:]]*[*_]*\[(BLOCKER|MAJOR|MINOR)\].*\[PROMOTE-TO-LINT\]'   # 지적 항목 줄 안의 승격 태그만 센다
VERDICT_RE='^[[:space:]>*_-]*판정[[:space:]*_]*:'
BANG=0   # !!(확인 필요)를 하나라도 출력했으면 끝에 문제 해결 가이드 경로를 덧붙인다
flag() { echo "!! $*"; BANG=1; }
# cause <ID>: 실패한 외부 에이전트 로그(.logs/<ID>.log, cli 백엔드)에서 원인으로 보이는 마지막 줄 하나를 보여 준다. 맞는 줄이 없으면 아무것도 출력하지 않는다
CAUSE_RE='429|RESOURCE_EXHAUSTED|[Qq]uota|[Rr]ate.?limit|[Uu]sage limit|[Nn]ot logged in|[Ll]ogin required|[Uu]nauthori[sz]ed|401|403|auto-denied|[Pp]ermission denied|conflicts with|[Uu]nknown (option|argument|flag)|unrecognized|[Ee]rror:'
cause() {
  local log="$REVIEWS/.logs/$1.log" line
  [[ -f $log ]] || return 0
  # RETRY는 같은 로그에 이어 쓰므로 마지막 실행 구간(마지막 "== <시각>" 머리줄 뒤)만 본다
  line=$(awk '/^== [0-9]/{n=0; delete b; next} {b[++n]=$0} END{for(i=1;i<=n;i++) print b[i]}' "$log" | grep -E "$CAUSE_RE" | tail -1 | tr -d '\r' | sed -E 's/^[[:space:]]+//' | cut -c1-160 || true)
  [[ -z $line ]] || echo "   원인(로그 .harness/reviews/.logs/$1.log): $line"
}

field() { [[ -f $PENDING ]] || return 0; awk -F'\t' -v id="$1" -v n="$2" '$1==id{v=$n} END{print v}' "$PENDING"; }
forget() { # forget <ID>: worktree 정리 + .pending에서 제거
  local wt; wt=$(field "$1" 3)
  if [[ -n $wt && -d $wt ]]; then git worktree remove --force "$wt" 2>/dev/null || { rm -rf "$wt"; git worktree prune; }; fi
  if [[ -f $PENDING ]]; then awk -F'\t' -v id="$1" '$1!=id' "$PENDING" >"$PENDING.tmp" && mv "$PENDING.tmp" "$PENDING"; fi
}
# 리뷰어가 OUT 대신 worktree 안에 썼으면 찾아서 옮긴다
rescue() { # rescue <ID> <worktree>
  local cand
  [[ -n $2 && -d $2 ]] || return 1
  cand=$(find "$2" -maxdepth 4 -name "$1.md" -not -path '*/.git/*' 2>/dev/null | head -1)
  [[ -n $cand ]] || return 1
  mv "$cand" "$REVIEWS/$1.md"; flag "$1: 결과가 worktree 안(${cand#$2/})에 있어 옮김 — 리허설이면 OUT 경로 쓰기 권한 확인"
}
# 판정 파싱 실패·불일치 때 의사결정 레이어로 보조 판정(DECIDER_PROVIDER가 none이 아닐 때만, 레닥션된 리뷰 발췌가 외부로 전송됨)
#   DECIDER_MODE가 escalate·enforce면 화면에 보이고, shadow(기본)면 .harness/metrics/decisions.jsonl에 기록만 한다
assist() { # assist <파일> <ID>
  load_models
  [[ $DECIDER_PROVIDER != none && -x $ROOT/scripts/decide.sh ]] && command -v jq >/dev/null || return 0   # experimental
  local r
  r=$(jq -n --arg text "$(grep -vE '^[[:space:]]*$' "$1" | tail -60 | cut -c1-300)" '{
      state: {kind: "review_verdict_normalize", review_excerpt: $text},
      questions: [
        {id: "verdict", type: "enum", question: "What final verdict does the reviewer give in `review_excerpt`?",
         criteria: {PASS: "The reviewer approves the change and asks for no fixes.",
                    FIX_REQUIRED: "The reviewer asks for at least one fix before the change is accepted.",
                    DONE: "The reviewer reports that a requested task is finished, without judging code quality.",
                    UNKNOWN: "The excerpt is cut off, is an error message, or states no verdict."},
         default: "UNKNOWN", min_top_p: 0.7},
        {id: "has_blocker", type: "bool", question: "Does `review_excerpt` list at least one BLOCKER or MAJOR issue?",
         criteria: {"true": "An item is marked BLOCKER or MAJOR, or is described as one that must be fixed before merging.",
                    "false": "Every listed item is MINOR, or no issue is listed."},
         default: true, true_min: 0.4, false_max: 0.15}]}' | "$ROOT/scripts/decide.sh" 2>/dev/null) || return 0
  mkdir -p "$HARNESS/metrics" 2>/dev/null && \
    jq -c --arg id "$2" --argjson ts "$(date +%s)" --arg mode "$DECIDER_MODE" \
      '{kind: "review_verdict", ts: $ts, id: $id, provider, mode: $mode, model, fallback, reason, answers, latency_ms, usage}' \
      <<<"$r" >>"$HARNESS/metrics/decisions.jsonl" 2>/dev/null || true
  [[ $DECIDER_MODE != shadow && $(jq -r '.fallback' <<<"$r") == false ]] || return 0
  echo "   보조 판정($(jq -r '.provider' <<<"$r")): $(jq -r '.answers.verdict' <<<"$r"), BLOCKER·MAJOR 있음=$(jq -r '.answers.has_blocker' <<<"$r") — 참고용, 원문 확인은 그대로"
}
# record_review <ID> <파일>: 판정 핵심어·지적 개수를 reviews.jsonl에 덧붙인다(jq 불필요, 실패해도 무시)
record_review() {
  local v n_b n_m n_n n_p
  v=$(grep -E "$VERDICT_RE" "$2" | tail -1 | grep -oE 'FIX_REQUIRED|PASS|DONE' | head -1 || true)
  n_b=$(grep -cE "${LEVEL_RE}BLOCKER\]" "$2" || true); n_m=$(grep -cE "${LEVEL_RE}MAJOR\]" "$2" || true)
  n_n=$(grep -cE "${LEVEL_RE}MINOR\]" "$2" || true); n_p=$(grep -cE "$PROMO_RE" "$2" || true)
  mkdir -p "$HARNESS/metrics" 2>/dev/null && \
    printf '{"ts":%s,"id":%s,"range_sha":%s,"verdict":"%s","blocker_n":%s,"major_n":%s,"minor_n":%s,"promo_n":%s}\n' \
      "$(date +%s)" "$(json_str "$1")" "$(json_str "$(field "$1" 5)")" "${v:-UNKNOWN}" "${n_b:-0}" "${n_m:-0}" "${n_n:-0}" "${n_p:-0}" \
      >>"$HARNESS/metrics/reviews.jsonl" 2>/dev/null || true
}

case ${1:-} in
  --done)
    ID=${2:-}; [[ -n $ID ]] || die "사용법: --done <ID>"
    [[ -f "$REVIEWS/$ID.md" ]] || rescue "$ID" "$(field "$ID" 3)" || die "$ID 결과 파일이 없음 (포기하려면 --drop)"
    record_review "$ID" "$REVIEWS/$ID.md"
    if declare -F orch_usage >/dev/null; then orch_usage "$(field "$ID" 4)" "$ID" || true; fi   # paseo 등: 리뷰어 사용량(선택 계약)
    mkdir -p "$REVIEWS/done"; mv "$REVIEWS/$ID.md" "$REVIEWS/done/"; orch_archive "$(field "$ID" 4)"; forget "$ID"
    echo "$ID → done/"; exit 0 ;;
  --drop)
    ID=${2:-}; [[ -n $ID ]] || die "사용법: --drop <ID>"
    [[ -n $(field "$ID" 1) ]] || die "$ID 는 진행 목록에 없음"
    orch_stop "$(field "$ID" 4)"; orch_archive "$(field "$ID" 4)"
    forget "$ID"; echo "$ID 포기 → NEXT.md 보류 목록에 이유를 적을 것"; exit 0 ;;
  "") ;;
  *) sed -n '2,7p' "$0" >&2; exit 2 ;;
esac

[[ -s $PENDING ]] || { echo "진행 중인 외부 에이전트 작업 없음"; exit 0; }
now=$(date +%s)
# 탭은 IFS 공백류라 빈 필드가 합쳐지므로 공백류가 아닌 구분자(\037)로 바꿔 읽는다
while IFS=$'\037' read -r id start wt agent _range_sha; do
  [[ -n $id ]] || continue
  f="$REVIEWS/$id.md"; min=$(( (now - start) / 60 ))
  [[ -f $f ]] || rescue "$id" "$wt" || true
  if [[ ! -f $f ]]; then
    st=$(orch_state "${agent:-}")
    case $st in
      perm)  flag "$id: 권한 승인 대기 중 — $ORCH_NAME 에서 확인(사용자에게 알린다)" ;;
      ended) flag "$id: 에이전트가 끝났는데 결과 파일 없음 — RETRY=1로 한 번만 재실행, 또 실패하면 --drop"; cause "$id" ;;
      gone)  flag "$id: 에이전트를 찾을 수 없음 — RETRY=1로 재실행하거나 --drop"; cause "$id" ;;
      *)     if (( min >= STALE_MIN )); then flag "$id: ${min}분째 미도착($st) — $ORCH_NAME 에서 확인 후 RETRY=1 또는 --drop"
             else echo ".. $id: 진행 중 (${min}분)"; fi ;;
    esac
    continue
  fi
  verdict=$(grep -E "$VERDICT_RE" "$f" | tail -1 | tr -d '*`' | sed -E 's/^[[:space:]>-]*//' || true)
  if [[ -z $verdict ]]; then
    # 결과 파일은 있는데 판정 줄이 없다: 아직 쓰는 중이거나(paseo), 에이전트가 오류·한도 초과 메시지만 남기고 끝났다
    st=$(orch_state "${agent:-}")
    head1=$(grep -m1 -vE '^[[:space:]]*$' "$f" | cut -c1-100 || true)
    case $st in
      ended|gone) flag "$id: 에이전트가 끝났는데 판정 줄이 없음(오류·한도 초과일 수 있음: \"$head1\") — 원인을 해결한 뒤 --drop $id, 새 ID로 다시 띄운다"; cause "$id" ;;
      *) if (( min >= STALE_MIN )); then flag "$id: ${min}분째 판정 줄 없음($st) — $ORCH_NAME 에서 확인 후 --drop $id, 새 ID로 다시 띄운다"
         else echo ".. $id: 작성 중 (${min}분)"; fi ;;
    esac
    continue
  fi
  items=$(grep -E "$ITEM_RE" "$f" | sed -E 's/^[[:space:]*-]*//' | cut -c1-200 || true)
  # 승격 후보: 항목 출력(BLOCKER·MAJOR, 200자 절단)과 별개로 원문의 지적 항목 줄에서 센다(MINOR 포함, 본문 설명 속 태그는 제외)
  promo=$(grep -cE "$PROMO_RE" "$f" || true)
  tag=""; if [[ ${promo:-0} -gt 0 ]]; then tag=" (승격 후보 $promo)"; fi
  echo "== $id — $verdict$tag"
  [[ -z $items ]] || echo "$items" | sed 's/^/   /'
  case $verdict in
    *FIX_REQUIRED*) [[ -n $items ]] || { flag "$id: FIX_REQUIRED인데 BLOCKER·MAJOR 줄을 못 찾음 — 원문의 지적 목록 확인"; assist "$f" "$id"; } ;;
    *PASS*|*DONE*)  [[ -z $items ]] || { flag "$id: 판정은 통과인데 BLOCKER·MAJOR 줄이 있음 — 원문 확인"; assist "$f" "$id"; } ;;
    *)              flag "$id: 알 수 없는 판정 형식 — 원문 확인"; assist "$f" "$id" ;;
  esac
done < <(tr '\t' '\037' <"$PENDING")
if (( BANG )); then echo "참고: .harness/TROUBLESHOOTING.md (!! 항목 해결 방법)"; fi
