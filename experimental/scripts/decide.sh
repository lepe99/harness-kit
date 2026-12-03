#!/usr/bin/env bash
# 의사결정 레이어 (옵션): 질문 묶음(state + questions)에 구조화된 답을 돌려준다. 외부 판단이 없거나 틀리면 호출자의 default를 쓴다.
#   scripts/decide.sh [--fail-closed] < 입력.json
#   scripts/decide.sh --probe [--record <폴더>]   실제 엔드포인트 실측(더미 state, 비밀 없음). 키트 메인테이너·도입 리허설용
# 입력: {"state": {...}, "questions": [
#          {"id": "q1", "type": "bool",  "question": "...", "criteria": {"true": "...", "false": "..."}, "default": null, "true_min": 0.7, "false_max": 0.3},
#          {"id": "q2", "type": "enum",  "question": "...", "criteria": {"a": "...", "b": "..."}, "default": "a", "min_top_p": 0.7},
#          {"id": "q3", "type": "score", "question": "...", "criteria": ["0단계 상황", "1단계 상황", ...], "default": 2}]}
#   enum은 options 배열도 받는다. score는 API처럼 0부터 센다(n단계면 0~n-1). bool 임계값 기본 0.7/0.3(threshold 하나만 주면 둘 다).
# 출력: {"provider","model","fallback","answers":{id: 값},"meta":{id: {probability|top_p|score, used_default, why}},"usage","latency_ms","reason"}
#   판정이 애매(uncertain)·형식 불일치(invalid)·누락(missing)이면 그 질문만 default를 쓰고 meta에 이유를 남긴다.
# 백엔드(DECIDER_PROVIDER, .harness/models.env): none(기본, 외부 호출 없음) | jev(TypeSafe System One API) | custom(같은 형식의 다른 엔드포인트, 관대한 파싱)
#   none 이외는 DECIDER_BASE_URL과 시크릿 파일의 DECIDER_API_KEY가 필요하다. 없으면 none으로 폴백.
# 전송 전 레닥션: 요청 본문의 모든 문자열에서 시크릿 파일 값·DECIDER_API_KEY·REDACT_RE(lib.sh)를 [REDACTED]로 바꾸고,
#   값이 남지 않았는지 다시 검사한다. 실패하면 전송하지 않는다.
# 장애(연결·타임아웃 DECIDER_TIMEOUT_SEC·HTTP 오류·형식 불일치·레닥션 실패): 규칙 결과(default)로 폴백하고 stderr에 경고. --fail-closed면 exit 1.
# 키는 curl 설정으로 stdin에 넘긴다(명령줄·로그에 남지 않음). none 외에는 jq가 필요하다(1.5 이상).
set -uo pipefail
source "$(dirname "$0")/lib.sh"
load_models

FAIL_CLOSED=0; PROBE=0; RECORD=""
while [[ $# -gt 0 ]]; do
  case $1 in
    --fail-closed) FAIL_CLOSED=1 ;;
    --probe) PROBE=1 ;;
    --record) shift; RECORD=${1:-}; [[ -n $RECORD ]] || die "--record <폴더>" ;;
    *) sed -n '2,4p' "$0" >&2; exit 2 ;;
  esac
  shift
done
[[ -z $RECORD || $PROBE == 1 ]] || die "--record는 --probe와 함께 쓴다"

TMPD=$(mktemp -d "${TMPDIR:-/tmp}/decide.XXXXXX") || die "임시 폴더를 만들지 못함"
trap 'rm -rf "$TMPD"' EXIT
chmod 700 "$TMPD"
IN="$TMPD/in.json"; BODY="$TMPD/body.json"; RESP="$TMPD/resp.json"; EXT="$TMPD/ext.json"

# ── 출력 ─────────────────────────────────────────────────────────
# none·jq 없음: 입력을 해석하지 않고 빈 답을 낸다(호출자는 none이면 이 스크립트를 부르지 않는다)
emit_bare() { printf '{"provider":"%s","model":null,"fallback":%s,"answers":{},"meta":{},"usage":null,"latency_ms":0,"reason":%s}\n' "$1" "$2" "$(json_str "$3")"; }

# 판정 규칙 (jq). $strict=true면 System One 응답 형식만 받는다(jev), false면 관대한 형식도 받는다(custom)
JQ_JUDGE='
def pick($a): if ($a | type) == "object" then
    (if ($a | has("value")) then $a.value elif ($a | has("answer")) then $a.answer
     elif ($a | has("choice")) then $a.choice else null end)
  else $a end;
def tmin($x): ($x.true_min // $x.threshold // 0.7);
def fmax($x): ($x.false_max // $x.threshold // 0.3);
def opts($x): ((($x.criteria // {}) | if type == "object" then keys else [] end) + ($x.options // []));
def gwfallback($a): ($a | type) == "object" and ($a.confidence == 0)
  and ((($a.probabilities // {}) | length) == 0);
def judge($x; $a; $strict):
  ($a | type) as $t |
  if $a == null then {ok: false, why: "missing", m: {}}
  elif gwfallback($a) then {ok: false, why: "fallback_model", m: {answered_by_fallback: true}}
  elif $x.type == "bool" then
    if $t == "object" and (($a.noul // null) | type) == "number" and (($strict | not) or $a.type == "noul") then
      $a.noul as $p
      | if $p >= tmin($x) then {ok: true, v: true, m: {probability: $p}}
        elif $p <= fmax($x) then {ok: true, v: false, m: {probability: $p}}
        else {ok: false, why: "uncertain", m: {probability: $p}} end
    elif $strict then {ok: false, why: "invalid", m: {}}
    elif (pick($a) | type) == "boolean" then {ok: true, v: pick($a), m: {}}
    else {ok: false, why: "invalid", m: {}} end
  elif $x.type == "enum" then
    if $strict and ($t != "object" or $a.type != "choice") then {ok: false, why: "invalid", m: {}}
    else
      pick($a) as $v
      | (if $t == "object" and (($a.probabilities // null) | type) == "object" then $a.probabilities else null end) as $pr
      | (if $pr != null and ($v | type) == "string" then $pr[$v] else null end) as $tp
      | ({top_p: $tp, confidence: (if $t == "object" then $a.confidence else null end)}
         + (if $pr != null then {probabilities: $pr} else {} end)) as $m
      | if ($v | type) != "string" or ((opts($x) | index([$v])) == null) then {ok: false, why: "invalid", m: $m}
        elif $strict and $pr == null then {ok: false, why: "invalid", m: $m}
        elif $x.min_top_p != null and $tp != null and $tp < $x.min_top_p then {ok: false, why: "uncertain", m: $m}
        else {ok: true, v: $v, m: $m} end
    end
  elif $x.type == "score" then
    if $strict and ($t != "object" or $a.type != "score") then {ok: false, why: "invalid", m: {}}
    else
      (if $t == "object" and $a.score != null then $a.score else pick($a) end) as $v
      | (if $t == "object" and (($a.probabilities // null) | type) == "object" then $a.probabilities else null end) as $pr
      | ({score: $v, confidence: (if $t == "object" then $a.confidence else null end)}
         + (if $pr != null then {probabilities: $pr} else {} end)) as $m
      | (($x.criteria // []) | length) as $n
      | if ($v | type) != "number" or $v < 0 or ($n > 0 and $v > $n - 1) then {ok: false, why: "invalid", m: $m}
        elif $strict and $pr == null then {ok: false, why: "invalid", m: $m}
        elif $x.min_top_p != null and $pr != null and ([$pr[]] | max) < $x.min_top_p then {ok: false, why: "uncertain", m: $m}
        else {ok: true, v: $v, m: $m} end
    end
  else {ok: false, why: "invalid", m: {}} end;
'

# emit <provider> <fallback true|false> <reason> [외부 답 JSON 파일] [응답 원본 파일] [latency_ms]
emit() {
  local ext=${4:-} raw=${5:-} lat=${6:-0} used=false strict=false
  [[ -n $ext && -s $ext ]] && used=true
  [[ $1 == jev ]] && strict=true
  jq -c -n --slurpfile q "$IN" --arg p "$1" --argjson fb "$2" --arg r "$3" --argjson used "$used" --argjson strict "$strict" \
     --argjson lat "${lat:-0}" \
     --slurpfile ext <(if [[ $used == true ]]; then cat "$ext"; else echo '{}'; fi) \
     --slurpfile raw <(if [[ -n $raw && -s $raw ]]; then cat "$raw"; else echo '{}'; fi) "$JQ_JUDGE"'
    ($q[0].questions) as $qs | ($ext[0] // {}) as $e | ($raw[0] // {}) as $rw |
    [ $qs[] | . as $x
      | (if $used then judge($x; $e[$x.id]; $strict) else {ok: false, why: "rules", m: {}} end) as $j
      | {id: $x.id, ok: $j.ok, v: (if $j.ok then $j.v else $x.default end),
         m: ($j.m + {used_default: ($j.ok | not)} + (if $j.ok then {} else {why: $j.why} end))} ] as $rs |
    ($rs | map(select(.ok | not)) | length) as $nd |
    { provider: $p,
      model: (if $used then ($rw.model // null) else null end),
      fallback: $fb,
      answers: (reduce $rs[] as $a ({}; . + {($a.id): $a.v})),
      meta: (if $used then (reduce $rs[] as $a ({}; . + {($a.id): $a.m})) else {} end),
      usage: (if $used then ($rw.usage // null) else null end),
      latency_ms: (if $used then $lat else 0 end),
      reason: (if $used and $nd > 0 then "\($r) (default 사용 \($nd)건)" else $r end) }'
}
# fallback <사유 코드> <설명>: 규칙 결과로 진행(--fail-closed면 exit 1)
fallback() {
  echo "경고: decide.sh 외부 판단 실패($2) — 규칙 결과로 진행" >&2
  (( FAIL_CLOSED )) && exit 1
  emit "$DECIDER_PROVIDER" true "$1"; exit 0
}

# ── 요청 변환 ────────────────────────────────────────────────────
# jev: System One 규격 {model, state, questions: {<id>: {type, instructions, criteria}}}. 내부 필드는 보내지 않는다
JQ_NATIVE='{model: $m, state: (.state // {}),
  questions: (reduce .questions[] as $x ({}; . + {($x.id): (
    if $x.type == "enum" then {type: "choice", instructions: $x.question,
         criteria: ($x.criteria // (($x.options // []) | map({(.): null}) | add // {}))}
    elif $x.type == "bool" then {type: "noul", instructions: $x.question}
         + (if ($x.criteria | type) == "object" then {criteria: $x.criteria} else {} end)
    else {type: "score", instructions: $x.question, criteria: $x.criteria} end
    | with_entries(select(.value != null)))}))}'
# custom: 기존 범용 형식(questions 배열) — 내부 전용 필드만 뺀다
JQ_CUSTOM='{model: $m, state: .state, questions: (.questions | map(del(.default, .true_min, .false_max, .min_top_p, .threshold))),
  response_format: "json"} | if .model == "" then del(.model) else . end'

build_body() {
  if [[ $DECIDER_PROVIDER == jev ]]; then jq -c --arg m "$MODEL" "$JQ_NATIVE" "$IN" >"$BODY"
  else jq -c --arg m "$MODEL" "$JQ_CUSTOM" "$IN" >"$BODY"; fi
}

# ── 레닥션 ───────────────────────────────────────────────────────
# redact_body: BODY의 모든 문자열 노드에서 시크릿 값(리터럴)과 REDACT_RE를 치환하고 사후 검사한다. 실패하면 1
JQ_REDACT='def walk(f): . as $in | if type == "object" then reduce keys_unsorted[] as $k ({}; . + {($k): ($in[$k] | walk(f))}) | f
  elif type == "array" then map(walk(f)) | f else f end;
($vals[0]) as $vs
| walk(if type == "string"
       then (reduce $vs[] as $v (.; split($v) | join("[REDACTED]"))) | gsub($re; "[REDACTED]")
       else . end)'
redact_body() {
  local sec="$TMPD/sec" vals="$TMPD/vals" valsj="$TMPD/vals.json" out="$TMPD/body.red"
  secret_values_to "$sec" || return 1
  { cut -f2- "$sec"; [[ ${#KEY} -ge 8 ]] && printf '%s\n' "$KEY"; } | grep -v '^$' >"$vals" || true
  chmod 600 "$vals" || return 1
  jq -Rs 'split("\n") | map(select(length >= 8))' "$vals" >"$valsj" || return 1
  jq -c --slurpfile vals "$valsj" --arg re "$REDACT_RE" "$JQ_REDACT" "$BODY" >"$out" || return 1
  jq empty "$out" 2>/dev/null || return 1
  if [[ -s $vals ]]; then
    grep -qF -f "$vals" "$out" && return 1
    jq -r '.. | (strings, (objects | keys[]))' "$out" >"$TMPD/strings" || return 1   # 파이프로 grep -q에 넘기면 큰 본문에서 SIGPIPE로 검사가 통과할 수 있다
    grep -qF -f "$vals" "$TMPD/strings" && return 1
  fi
  mv "$out" "$BODY"
}

# ── 전송 ─────────────────────────────────────────────────────────
# send <URL> [GET]: CODE·LAT(ms)·CURL_RC를 채운다. 응답은 RESP
CODE=""; LAT=0; CURL_RC=0
send() {
  local url=$1 method=${2:-POST} w
  local args=(-sS -m "$DECIDER_TIMEOUT_SEC" -K - -o "$RESP" -w '%{http_code} %{time_total}')
  if [[ $method == POST ]]; then args+=(-H 'Content-Type: application/json' --data-binary @"$BODY"); fi
  w=$(printf 'header = "Authorization: Bearer %s"\n' "$KEY" | LC_ALL=C curl "${args[@]}" "$url" 2>/dev/null); CURL_RC=$?
  CODE=${w%% *}
  LAT=$(printf '%s' "${w#* }" | awk '{ printf "%d", $1 * 1000 + 0.5 }')
  [[ -n $LAT ]] || LAT=0
}
# http_reason: 실패한 send의 사유 코드. 400·422는 detail 앞부분을 stderr로 알린다
http_reason() {
  if (( CURL_RC == 28 )); then echo timeout; return; fi
  if (( CURL_RC != 0 )); then echo connect_error; return; fi
  case $CODE in
    429) echo rate_limited ;;
    400|422) echo "  응답 detail: $(jq -r '.detail | if type == "string" then . else tojson end' "$RESP" 2>/dev/null | head -c 200)" >&2
             echo "http_$CODE" ;;
    *) echo "http_$CODE" ;;
  esac
}
# normalize_answers: 응답에서 답 객체를 EXT에 쓴다. 비어 있으면 형식 불일치
normalize_answers() {
  if [[ $DECIDER_PROVIDER == jev ]]; then
    jq -c 'select((.answers | type) == "object") | .answers' "$RESP" >"$EXT" 2>/dev/null || true
  else
    jq -c '(.answers // .decisions // .output // empty) | if type == "string" then fromjson else . end
      | if type == "array" then (map(select(type == "object" and has("id")) | {(.id | tostring): .}) | add // {}) else . end
      | select(type == "object")' "$RESP" >"$EXT" 2>/dev/null || true
  fi
  [[ -s $EXT ]]
}

# setup: 키·URL·모델 확인. 없으면 메시지와 함께 1
setup() {
  KEY=$(env_get DECIDER_API_KEY)
  case $DECIDER_PROVIDER in
    jev)    MODEL=${DECIDER_MODEL:-jev-latest} ;;
    custom) MODEL=${DECIDER_MODEL:-} ;;
    *) SETUP_ERR="unknown_provider"; SETUP_MSG="모르는 DECIDER_PROVIDER '$DECIDER_PROVIDER'"; return 1 ;;
  esac
  URL=${DECIDER_BASE_URL:-}
  [[ -n $KEY ]] || { SETUP_ERR="no_api_key"; SETUP_MSG="DECIDER_API_KEY 없음"; return 1; }
  [[ -n $URL ]] || { SETUP_ERR="no_base_url"; SETUP_MSG="DECIDER_BASE_URL 없음"; return 1; }
  [[ $URL == https://* || $URL == http://localhost* || $URL == http://127.0.0.1* ]] \
    || { SETUP_ERR="insecure_url"; SETUP_MSG="https가 아닌 원격 URL"; return 1; }
  return 0
}
KEY=""; MODEL=""; URL=""; SETUP_ERR=""; SETUP_MSG=""

# ── --probe ──────────────────────────────────────────────────────
probe() {
  [[ $DECIDER_PROVIDER != none ]] || { echo "의사결정 레이어 꺼짐(DECIDER_PROVIDER=none) — models.local.env에 jev·URL, 시크릿 파일에 DECIDER_API_KEY를 넣고 다시 실행" >&2; exit 1; }
  command -v jq >/dev/null || die "jq 없음 — --probe는 jq가 필요하다"
  setup || die "$SETUP_MSG — --probe를 실행할 수 없음"
  # 비밀 없는 고정 더미 state. 같은 판단을 영어·한국어 문구로 한 쌍 묻는다(문구 언어 비교용)
  cat >"$IN" <<'EOF'
{"state": {"files": ["src/cache/Store.java"],
  "diff_excerpt": "--- a/src/cache/Store.java\n+++ b/src/cache/Store.java\n@@ -10,3 +10,5 @@ public V get(K key) {\n-    return map.get(key);\n+    synchronized (lock) {\n+        return map.get(key);\n+    }\n }"},
 "questions": [
  {"id": "probe_choice", "type": "enum", "question": "What kind of change is in `diff_excerpt`?",
   "criteria": {"concurrency_control": "Locks, synchronization, or ordering between threads change.",
                "formatting_only": "Only whitespace, line breaks, or comments change.",
                "new_feature": "New user-visible behavior or a new API is added."}, "default": null},
  {"id": "probe_noul_en", "type": "bool", "question": "Does `diff_excerpt` change concurrency control or state shared between threads?",
   "criteria": {"true": "A lock, synchronized block, transaction boundary, or shared field access changes.",
                "false": "Only local values inside one call change."}, "default": null},
  {"id": "probe_noul_ko", "type": "bool", "question": "`diff_excerpt`가 동시성 제어나 스레드 간 공유 상태를 바꾸는가?",
   "criteria": {"true": "락, synchronized 블록, 트랜잭션 경계, 공유 필드 접근이 바뀐다.",
                "false": "한 호출 안의 지역 값만 바뀐다."}, "default": null},
  {"id": "probe_score", "type": "score", "question": "How likely is `diff_excerpt` to cause a regression?",
   "criteria": ["The change cannot affect behavior, such as a comment edit.",
                "A small local change whose effect is easy to see.",
                "A normal logic change with a few callers.",
                "A change to core logic or a boundary many callers rely on.",
                "A change that can corrupt data or break security when wrong."], "default": null}]}
EOF
  local murl mnames out base rec
  if [[ $URL == */v1/systemone ]]; then
    murl="${URL%/v1/systemone}/v1/models"
    send "$murl" GET
    if [[ $CURL_RC == 0 && $CODE == 2* ]]; then
      mnames=$(jq -r '[(.models // .data // [])[] | (.name // .id // empty)] | join(", ")' "$RESP" 2>/dev/null)
      echo "models: ${mnames:-(목록 비어 있음)}"
      if [[ -n $mnames && ", $mnames, " != *", $MODEL, "* && ! $MODEL =~ ^jev-[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "경고: DECIDER_MODEL '$MODEL'이 목록에 없음" >&2
      fi
    else
      echo "경고: 모델 목록 조회 실패($(http_reason)) — 실측은 계속한다" >&2
    fi
  fi
  build_body || die "요청 변환 실패"
  redact_body || die "레닥션 실패 — 전송하지 않음"
  send "$URL" POST
  mkdir -p "$HARNESS/metrics"
  jq -n --slurpfile req "$BODY" --slurpfile res <(jq -c . "$RESP" 2>/dev/null || echo 'null') \
     --arg code "$CODE" --argjson lat "$LAT" --argjson ts "$(date +%s)" \
     '{ts: $ts, http: $code, latency_ms: $lat, request: $req[0], response: $res[0]}' >"$HARNESS/metrics/probe-latest.json" 2>/dev/null || true
  if [[ $CURL_RC != 0 || $CODE != 2* ]]; then echo "실패: $(http_reason) — 원본: .harness/metrics/probe-latest.json" >&2; exit 1; fi
  normalize_answers || { echo "실패: 응답에 answers 객체 없음 — 원본: .harness/metrics/probe-latest.json" >&2; exit 1; }
  out=$(emit "$DECIDER_PROVIDER" false "probe" "$EXT" "$RESP" "$LAT")
  echo "model=$(jq -r '.model // "?"' <<<"$out") http=$CODE latency_ms=$LAT usage=$(jq -c '.usage' <<<"$out")"
  jq -r '.meta | to_entries[] | "  \(.key): " + (
      if .value.why == "invalid" or .value.why == "missing" then "실패(\(.value.why))"
      elif .value.probability != null then "p=\(.value.probability)"
      elif .value.top_p != null then "top_p=\(.value.top_p)"
      elif .value.score != null then "score=\(.value.score)" else "?" end)
      + (if .value.answered_by_fallback then " (게이트웨이 폴백 응답)" else "" end)' <<<"$out"
  jq -r '"  응답 필드: " + ([.answers | to_entries[] | "\(.value.type)=\(.value | keys | join("/"))"] | unique | join(", "))' "$RESP" 2>/dev/null || true
  if jq -e '[.meta[] | select(.why == "invalid" or .why == "missing")] | length == 0' <<<"$out" >/dev/null; then
    echo "결과: PASS — 원본: .harness/metrics/probe-latest.json"
  else
    echo "결과: FAIL — 파싱하지 못한 답이 있음 (원본: .harness/metrics/probe-latest.json)"; exit 1
  fi
  if [[ -n $RECORD ]]; then
    base=$(jq -r '.model // "unknown"' "$RESP" | tr -d '\n' | tr -c 'A-Za-z0-9._-' '_')
    mkdir -p "$RECORD" || die "폴더를 만들지 못함: $RECORD"
    jq '{model, answers, usage}' "$RESP" >"$TMPD/rec.json" && cp "$BODY" "$TMPD/req.json" || die "기록 실패"
    for rec in "$TMPD/rec.json" "$TMPD/req.json"; do
      has_value "$KEY" "$rec" && die "기록에 키 값이 들어 있어 저장하지 않음"
    done
    mv "$TMPD/rec.json" "$RECORD/systemone-$base.json"; mv "$TMPD/req.json" "$RECORD/systemone-request.json"
    local kind=gateway; [[ $URL == https://api.typesafe.ai/* ]] && kind=direct
    printf 'recorded: %s\nendpoint: %s\nmodel: %s\n' "$(date +%Y-%m-%d)" "$kind" "$(jq -r '.model // "unknown"' "$RESP")" >"$RECORD/RECORDED"
    echo "기록: $RECORD/systemone-$base.json (+ systemone-request.json, RECORDED)"
  fi
  exit 0
}

# ── 실행 ─────────────────────────────────────────────────────────
(( PROBE )) && probe
cat >"$IN"
if [[ $DECIDER_PROVIDER == none ]]; then
  if command -v jq >/dev/null; then emit none false "rules"; else emit_bare none false "rules"; fi
  exit 0
fi
command -v jq >/dev/null || { echo "경고: jq 없음 → 규칙 기반(none)으로 폴백" >&2; (( FAIL_CLOSED )) && exit 1; emit_bare none true "no_jq"; exit 0; }
jq -e '(.questions | type) == "array"' "$IN" >/dev/null 2>&1 || die "입력 JSON에 questions 배열이 없음"
bad=$(jq -r '.questions[] | select((.id | type) != "string" or (.id | test("^[A-Za-z0-9_.-]+$") | not)
        or ((.type == "enum" or .type == "bool" or .type == "score") | not)
        or (.type == "score" and (((.criteria | type) != "array") or (.criteria | length) < 1 or (.criteria | length) > 10))
        or (.type == "enum" and ((.criteria | type) != "object") and ((.options | type) != "array"))
        or (.type == "bool" and ((.false_max // .threshold // 0.3) > (.true_min // .threshold // 0.7))))
      | (.id | tostring)' "$IN" 2>/dev/null) || die "입력 JSON 해석 실패"
[[ -z $bad ]] || { echo "오류: 잘못된 질문 정의: $(echo $bad)" >&2; exit 2; }

if ! setup; then
  case $SETUP_ERR in
    insecure_url) fallback "$SETUP_ERR" "$SETUP_MSG" ;;
    *) echo "알림: $SETUP_MSG → 규칙 기반(none)으로 폴백" >&2; emit none true "$SETUP_ERR"; exit 0 ;;
  esac
fi
build_body || fallback invalid_input "요청 변환 실패"
redact_body || fallback redaction_failed "레닥션 실패 — 전송하지 않음"
send "$URL" POST
unset KEY
[[ $CURL_RC == 0 && $CODE == 2* ]] || { r=$(http_reason); fallback "$r" "$r"; }
normalize_answers || fallback invalid_response "응답 형식 불일치"
reason="decider"
[[ $DECIDER_PROVIDER == custom ]] && reason=$(jq -r '.reason // "decider"' "$RESP" 2>/dev/null | head -c 300)
emit "$DECIDER_PROVIDER" false "${reason:-decider}" "$EXT" "$RESP" "$LAT"
