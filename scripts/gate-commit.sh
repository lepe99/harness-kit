#!/usr/bin/env bash
# 커밋 라우터: 커밋 범위를 보고 리뷰 강도·스모크 여부를 JSON 한 줄로 정한다. dispatch.sh review --auto 가 쓴다.
#   scripts/gate-commit.sh <A..B 범위>
#   scripts/gate-commit.sh --table <tier> <smoke> <priv> <contract> <has_code> <runtime> <auth> <shared> <contract_sig> <errh> <smoke_skip_ok>
#       진리표만 계산해 "tier smoke contract"를 출력한다(테스트용). 신호는 y|n|u, 나머지는 true|false
# 출력: {"review_tier":"skip|low|medium|high","run_smoke":true,"touches_privileged":false,"touches_contract":false,"reason":"..."}
# 규칙(외부 호출 없음, jq 불필요):
#   scripts/·.harness/·.githooks/·.claude/·harness.conf·인증·보안 파일 → privileged, high, 스모크
#   문서(.md 등, docs/ 아래 이미지·PDF 포함)만 변경 → skip, 스모크 없음 / 코드 파일은 주석만 바뀌어도 최소 low / 총 변경 40줄 이하 → low / 그 외 medium
#   (주석 판정은 줄 앞 기호만 보므로 CSS #id·C #include 등을 주석으로 오인할 수 있다 → skip하지 않는다)
#   계약 파일(openapi·proto·schema·dto·설계 문서) 변경 → touches_contract (low면 medium으로 올림)
#   테스트·CI 파일만 변경(privileged 제외) → 스모크 생략(앱 동작이 바뀌지 않음). 리뷰 강도는 크기 규칙 그대로
#   테스트 경로는 GATE_TEST_RE로 바꿀 수 있다(기본: test·tests·__tests__·spec·e2e·loadtest·perf-test 폴더, *.test.*·*.spec.*)
# 의사결정 레이어(DECIDER_PROVIDER가 none이 아니고 코드 변경이 있을 때): scripts/gate-questions.json의 판단 질문을 decide.sh로 묻고
#   진리표(apply_signals)로 후보 결과를 만든다. 레닥션된 diff 발췌가 외부로 전송된다(lockfile·minified 제외, 최대 200줄·12KB).
#   테스트·CI 파일은 판단을 흐리므로 발췌에서 빼고 경로만 알린다. 테스트·CI만 바뀌었거나 발췌가 비면(lockfile만 등) 묻지 않는다.
#   DECIDER_MODE: shadow(기본) = 출력은 규칙 결과, 후보는 기록만 / escalate = 승격(강도 상향·계약)만 반영, 하향·스모크 생략은 기록만
#                 / enforce = 후보 전체(하향·스모크 생략 포함)를 반영
#   어느 쪽이든 privileged → high, 계약 → 최소 medium, 코드 변경 → 최소 low 하한은 마지막에 다시 적용한다.
# 매 호출 결과를 .harness/metrics/decisions.jsonl에 덧붙인다(gitignore). GATE_NO_LOG=1이면 기록하지 않는다.
#   HARNESS_REVIEW_ID(dispatch.sh가 넘김)는 기록의 id가 되어 리뷰 결과(reviews.jsonl)와 연결된다.
set -euo pipefail
source "$(dirname "$0")/lib.sh"
load_models

tier_rank() { case $1 in skip) echo 0 ;; low) echo 1 ;; medium) echo 2 ;; high) echo 3 ;; *) echo 2 ;; esac; }

# apply_signals <tier> <smoke> <priv> <contract> <has_code> <runtime> <auth> <shared> <contract_sig> <errh> <smoke_skip_ok>
#   신호 y(yes)|n(no)|u(unsure·폴백). errh = 예외 처리·입력 검증 중 하나라도 y면 y. 출력: "<tier> <smoke> <contract>"
apply_signals() {
  local t=$1 s=$2 p=$3 c=$4 code=$5 rt=$6 au=$7 sh=$8 ct=$9 eh=${10} skip=${11} up=0
  if [[ $au == y || $sh == y ]]; then t=high; up=1; fi                                   # 2. 승격
  if [[ $ct == y ]]; then c=true; up=1; fi                                               # 3. 계약
  if [[ $eh == y ]]; then (( $(tier_rank "$t") >= 2 )) || t=medium; up=1; fi             # 4. 오류 처리
  if [[ $t == medium && $rt == n && $up == 0 && $p == false && $c == false ]]; then t=low; fi   # 5. 하향
  if [[ $s == true && $skip == y && $p == false ]]; then s=false; fi                     # 6. 스모크 생략
  if [[ $p == true ]]; then t=high; s=true; fi                                           # 7. 하한
  if [[ $c == true ]] && (( $(tier_rank "$t") < 2 )); then t=medium; fi
  if [[ $code == true && $t == skip ]]; then t=low; fi
  echo "$t $s $c"
}

if [[ ${1:-} == --table ]]; then
  shift; [[ $# -eq 11 ]] || die "--table 인자 11개가 필요함"
  apply_signals "$@"; exit 0
fi

RANGE=${1:-}
[[ $RANGE == *..* ]] || die "사용법: scripts/gate-commit.sh <A..B 범위>"
PRIV_RE=${GATE_PRIV_RE:-'(^|/)(scripts|\.harness|\.githooks|\.claude)/|(^|/)harness\.conf$|(^|/)\.env\.example$|[Aa]uth|[Ss]ecur|[Ll]ogin|[Pp]assword|[Cc]redential|[Pp]ermission|[Jj]wt|[Oo][Aa]uth|[Cc]rypt|[Ss]ession|[Tt]oken'}
CONTRACT_RE=${GATE_CONTRACT_RE:-'openapi|swagger|\.proto$|\.graphql$|[Ss]chema|[Cc]ontract|/dto/|Dto\.|(Request|Response)\.(java|kt|ts|py)$|(^|/)docs/design|(^|/)AGENTS\.md$'}
DOC_RE='\.(md|markdown|txt|rst|adoc)$|(^|/)(LICENSE|CHANGELOG)[^/]*$|(^|/)docs/.*\.(png|jpe?g|gif|webp|svg|pdf)$'
TEST_PATH_RE=${GATE_TEST_RE:-'(^|/)(test|tests|__tests__|spec|e2e|loadtest|load-tests?|perf-tests?)/|[._-](test|spec)\.'}
CI_PATH_RE='(^|/)\.github/|(^|/)\.gitlab-ci\.ya?ml$|(^|/)\.circleci/|(^|/)Jenkinsfile$|(^|/)\.buildkite/'
COMMENT_RE='^[[:space:]]*($|//|#|/\*|\*|\*/|<!--|-->|--[[:space:]]|;|"""|'"'''"')'

files=$(git -c core.quotePath=false diff --name-only "$RANGE") || die "git diff 실패: $RANGE"
[[ -n $files ]] || die "범위에 변경이 없음: $RANGE"
total=$(git diff --numstat "$RANGE" | awk '{ if ($1 != "-") a += $1; if ($2 != "-") d += $2 } END { print a + d + 0 }')
nfiles=$(printf '%s\n' "$files" | wc -l | tr -d ' ')

priv_all=$(printf '%s\n' "$files" | grep -E "$PRIV_RE" || true)
contract_all=$(printf '%s\n' "$files" | grep -E "$CONTRACT_RE" || true)
# 파이프 뒤쪽이 먼저 끝나면(head·grep -q) 앞쪽이 SIGPIPE로 죽어 pipefail에서 판정이 뒤집힌다 → 입력은 here-string, 자르기는 awk가 끝까지 읽는다
priv_files=$(awk 'NF { if (++n <= 3) print }' <<<"$priv_all" | tr '\n' ' ')
contract_files=$(awk 'NF { if (++n <= 3) print }' <<<"$contract_all" | tr '\n' ' ')
code_files=$(printf '%s\n' "$files" | grep -vE "$DOC_RE" || true)
# 주석·빈 줄만 바뀌었는가 (문서가 아닌 파일의 +/- 줄 전부가 주석 형태)
comment_only=0
if [[ -n $code_files ]]; then
  changed_code=$(printf '%s\n' "$code_files" | while IFS= read -r f; do git diff -U0 --no-color "$RANGE" -- "$f"; done \
                 | grep -E '^[+-]' | grep -vE '^(\+\+\+|---) ' | cut -c2- || true)
  if [[ -n $changed_code ]] && ! grep -qvE "$COMMENT_RE" <<<"$changed_code"; then comment_only=1; fi
fi
test_all=$(printf '%s\n' "$code_files" | grep -E "$TEST_PATH_RE" || true)
ci_all=$(printf '%s\n' "$code_files" | grep -E "$CI_PATH_RE" || true)
# 판단 대상 코드: 문서·테스트·CI를 뺀 파일 (비면 테스트·CI만 바뀐 커밋)
prod_files=$(printf '%s\n' "$code_files" | grep -vE "$TEST_PATH_RE|$CI_PATH_RE" || true)

PRIV=false; CONTRACT=false; SMOKE=true
[[ -n $priv_files ]] && PRIV=true
[[ -n $contract_files ]] && CONTRACT=true
if [[ $PRIV == true ]]; then TIER=high; REASON="권한·보안 관련 변경: ${priv_files% }"
elif [[ -z $code_files ]]; then TIER=skip; SMOKE=false; REASON="문서만 변경 (${nfiles}개 파일)"
elif (( comment_only )); then TIER=low; REASON="주석·빈 줄만 변경(추정)"
elif (( total <= 40 )); then TIER=low; REASON="작은 변경 (${total}줄)"
else TIER=medium; REASON="일반 변경 (${total}줄, ${nfiles}개 파일)"; fi
if [[ $CONTRACT == true && $TIER == low ]]; then TIER=medium; REASON="$REASON, 계약 파일 변경: ${contract_files% }"
elif [[ $CONTRACT == true ]]; then REASON="$REASON, 계약 파일: ${contract_files% }"; fi
if [[ -n $code_files && -z $prod_files && $PRIV == false ]]; then SMOKE=false; REASON="$REASON, 테스트·CI만 변경 → 스모크 생략"; fi

R_TIER=$TIER; R_SMOKE=$SMOKE; R_CONTRACT=$CONTRACT; R_REASON=$REASON
C_TIER=$TIER; C_SMOKE=$SMOKE; C_CONTRACT=$CONTRACT
HAS_CODE=false; [[ -n $code_files ]] && HAS_CODE=true

PROVIDER=none; FALLBACK=false; dec=""; D_REASON="rules"
QFILE="$ROOT/scripts/gate-questions.json"
# 의사결정 레이어 (옵션): 테스트·CI가 아닌 코드 변경이 있을 때만 묻는다(문서·테스트·CI만이면 규칙대로)
if [[ $DECIDER_PROVIDER != none && -n $prod_files ]] && command -v jq >/dev/null; then
  if [[ ! -f $QFILE ]]; then
    echo "경고: $QFILE 없음 — 의사결정 레이어를 건너뜀" >&2
  else
    # 발췌는 판단 대상 코드 파일만 (경로는 :(literal)로 넘겨 특수 문자를 패턴으로 읽지 않게 한다)
    pspec=()
    while IFS= read -r f; do [[ -n $f ]] && pspec+=(":(literal)$f"); done <<<"$prod_files"
    full=$(git diff --no-color "$RANGE" -- "${pspec[@]}" "${DIFF_NOISE[@]}")
    excerpt=$(LC_ALL=C awk -v m="${GATE_EXCERPT_BYTES:-12288}" 'done { next } NR > 200 { done = 1; next }
                { l = $0 "\n"; if (n + length(l) > m) { printf "%s", substr(l, 1, m - n); done = 1; next } printf "%s", l; n += length(l) }' <<<"$full")
    truncated=false
    if (( $(printf '%s\n' "$full" | wc -l) > 200 || $(printf '%s' "$full" | wc -c) > ${GATE_EXCERPT_BYTES:-12288} )); then truncated=true; fi
    if [[ -z $excerpt ]]; then D_REASON="empty_excerpt"   # lockfile·minified만 바뀐 경우 등: 판단할 본문이 없다
    else
    dec=$(jq -n --slurpfile qf "$QFILE" --arg files "$files" --arg stat "$(git diff --stat "$RANGE")" --arg diff "$excerpt" \
            --argjson trunc "$truncated" --argjson total "$total" --arg priv "$priv_all" --arg con "$contract_all" \
            --arg tests "$test_all" --arg ci "$ci_all" --argjson co "$( (( comment_only )) && echo true || echo false)" '
        def lines: split("\n") | map(select(length > 0)) | .[:50];
        { state: {kind: "commit_review_routing", files: ($files | lines), diff_stat: $stat,
                  diff_excerpt_scope: "Only non-test, non-CI source files. Changed test and CI files are listed in known_facts, not shown.",
                  diff_excerpt: $diff, diff_truncated: $trunc, total_changed_lines: $total,
                  known_facts: {privileged_paths: ($priv | lines), contract_paths: ($con | lines),
                                test_paths: ($tests | lines), ci_paths: ($ci | lines), comment_only: $co}},
          questions: ($qf[0].questions | map(. + {default: null})) }' \
          | "$ROOT/scripts/decide.sh" || true)
    fi
  fi
fi

SIG_JSON="null"; MODEL_JSON="null"; USAGE_JSON="null"; LAT=0
if [[ -n $dec ]] && jq -e . >/dev/null 2>&1 <<<"$dec"; then
  PROVIDER=$(jq -r '.provider' <<<"$dec"); FALLBACK=$(jq -r '.fallback' <<<"$dec")
  D_REASON=$(jq -r '.reason // "decider" | .[:200]' <<<"$dec")
  if [[ $FALLBACK == false && $PROVIDER != none ]]; then
    MODEL_JSON=$(jq -c '.model' <<<"$dec"); USAGE_JSON=$(jq -c '.usage' <<<"$dec"); LAT=$(jq -r '.latency_ms // 0' <<<"$dec")
    SIG_JSON=$(jq -c --slurpfile qf "$QFILE" '. as $d | reduce $qf[0].questions[].id as $i ({}; . + {($i): ($d.meta[$i].probability // null)})' <<<"$dec")
    band() { case $(jq -r --arg i "$1" '.answers[$i] | tostring' <<<"$dec") in true) echo y ;; false) echo n ;; *) echo u ;; esac; }
    # 오류 처리 = 예외 처리 또는 입력 검증 (하나라도 y면 y, 둘 다 n이면 n, 그 외 u)
    errh() { local a b; a=$(band changes_exception_handling); b=$(band changes_input_validation)
             if [[ $a == y || $b == y ]]; then echo y; elif [[ $a == n && $b == n ]]; then echo n; else echo u; fi; }
    skip_max=$(jq -r '.smoke_skip_max // 0.1' "$QFILE")
    skip_ok=$(jq -r --argjson m "$skip_max" 'if (.meta.changes_runtime_behavior.probability // null) != null
                and .meta.changes_runtime_behavior.probability <= $m then "y" else "n" end' <<<"$dec")
    read -r C_TIER C_SMOKE C_CONTRACT <<<"$(apply_signals "$R_TIER" "$R_SMOKE" "$PRIV" "$R_CONTRACT" "$HAS_CODE" \
      "$(band changes_runtime_behavior)" "$(band touches_auth_or_permissions)" "$(band changes_shared_state)" \
      "$(band changes_external_contract)" "$(errh)" "$skip_ok")"
  fi
fi

if [[ $DECIDER_MODE != shadow && $FALLBACK == false && $PROVIDER != none ]]; then
  if [[ $DECIDER_MODE == enforce ]]; then
    TIER=$C_TIER; SMOKE=$C_SMOKE; CONTRACT=$C_CONTRACT
  else   # escalate: 강도 상향·계약만 반영하고 하향·스모크 생략은 반영하지 않는다
    (( $(tier_rank "$C_TIER") > $(tier_rank "$R_TIER") )) && TIER=$C_TIER
    [[ $C_CONTRACT == true ]] && CONTRACT=true
    if [[ $CONTRACT == true ]] && (( $(tier_rank "$TIER") < 2 )); then TIER=medium; fi
  fi
  if [[ $TIER != "$R_TIER" || $SMOKE != "$R_SMOKE" ]]; then
    REASON="$R_REASON / decider($PROVIDER, $DECIDER_MODE): 규칙 ${R_TIER}·smoke=${R_SMOKE} → ${TIER}·smoke=${SMOKE}"
  fi
fi

RESULT=$(printf '{"review_tier":"%s","run_smoke":%s,"touches_privileged":%s,"touches_contract":%s,"reason":%s}' \
  "$TIER" "$SMOKE" "$PRIV" "$CONTRACT" "$(json_str "$REASON")")
echo "$RESULT"

# 관측 로그 (실패해도 결과에는 영향 없음)
[[ ${GATE_NO_LOG:-} == 1 ]] && exit 0
sha_of() { git rev-parse --short "${1:-HEAD}^{commit}" 2>/dev/null || true; }
base=${RANGE%%..*}; base=${base%.}; head=${RANGE##*..}
range_sha="$(sha_of "${base:-HEAD}")..$(sha_of "${head:-HEAD}")"
dir=same
if (( $(tier_rank "$C_TIER") > $(tier_rank "$R_TIER") )); then dir=up
elif (( $(tier_rank "$C_TIER") < $(tier_rank "$R_TIER") )); then dir=down; else dir=none; fi
smoke_skip=false; [[ $R_SMOKE == true && $C_SMOKE == false ]] && smoke_skip=true
disagree=false; [[ $dir != none || $smoke_skip == true ]] && disagree=true
id_json=null; [[ -n ${HARNESS_REVIEW_ID:-} ]] && id_json=$(json_str "$HARNESS_REVIEW_ID")
mkdir -p "$HARNESS/metrics" 2>/dev/null && \
  printf '{"kind":"commit_review_routing","ts":%s,"id":%s,"range":%s,"range_sha":%s,"lines":%s,"files":%s,"provider":"%s","mode":"%s","model":%s,"fallback":%s,"reason":%s,"signals":%s,"rule":{"review_tier":"%s","run_smoke":%s},"candidate":{"review_tier":"%s","run_smoke":%s},"final":{"review_tier":"%s","run_smoke":%s},"disagree":%s,"tier_direction":"%s","smoke_skip":%s,"latency_ms":%s,"usage":%s,"result":%s}\n' \
    "$(date +%s)" "$id_json" "$(json_str "$RANGE")" "$(json_str "$range_sha")" "$total" "$nfiles" "$PROVIDER" "$DECIDER_MODE" \
    "$MODEL_JSON" "$FALLBACK" "$(json_str "$D_REASON")" "$SIG_JSON" "$R_TIER" "$R_SMOKE" "$C_TIER" "$C_SMOKE" "$TIER" "$SMOKE" \
    "$disagree" "$dir" "$smoke_skip" "${LAT:-0}" "$USAGE_JSON" "$RESULT" \
    >>"$HARNESS/metrics/decisions.jsonl" 2>/dev/null || true
