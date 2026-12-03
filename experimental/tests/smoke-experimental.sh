#!/usr/bin/env bash
# experimental 테스트: Jev 의사결정 레이어(decide·gate-commit·--auto) · metrics.sh · paseo 어댑터 · 커스텀 어댑터 예시.
# 프로젝트에 experimental/scripts/를 복사해(experimental/README.md "켜는 법") 검사한다. 틀은 tests/lib.sh.
source "$(dirname "$0")/../../tests/lib.sh"

t_exp_examples() {
  local f out
  f="$KIT/experimental/examples/custom-orch.sh"
  check "experimental/examples/custom-orch.sh: bash 문법" /bin/bash -n "$f"
  out=$(bash -c 'source "$1" >/dev/null 2>&1; for fn in orch_available orch_mode orch_run orch_state orch_stop orch_archive; do declare -F "$fn" >/dev/null || echo "$fn"; done' _ "$f")
  eq "experimental/examples/custom-orch.sh: 필수 함수 6개 정의" "$out" ""
}

t_decider_off() {
  local p out g row
  p=$(new_proj decoff); install_kit "$p" >/dev/null 2>&1; install_experimental "$p"; commit_all "$p"
  code_commit "$p" src/a.js 1
  # 1. none: v4.0 규칙 결과 그대로, curl 호출 0회
  mkdir -p "$TMP/stubcurl"; printf '#!/usr/bin/env bash\necho "$@" >>"%s/curl.log"; exit 7\n' "$TMP" >"$TMP/stubcurl/curl"
  chmod +x "$TMP/stubcurl/curl"
  out=$(cd "$p" && PATH="$TMP/stubcurl:$PATH" scripts/gate-commit.sh HEAD~1..HEAD 2>&1)
  eq "none: gate-commit 규칙 결과(v4.0과 같음)" "$out" '{"review_tier":"low","run_smoke":true,"touches_privileged":false,"touches_contract":false,"reason":"작은 변경 (1줄)"}'
  check_not "none: curl 호출 0회" test -e "$TMP/curl.log"
  has "none: decisions.jsonl provider=none" "$(tail -1 "$p/.harness/metrics/decisions.jsonl")" '"provider":"none"'
  # 테스트·CI만 바뀐 커밋 → 스모크 생략(리뷰 강도는 크기 규칙), 섞인 커밋은 스모크 유지
  code_commit "$p" src/test/OrderTest.java 3
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1)
  has "테스트만 변경 → 스모크 생략" "$out" '"review_tier":"low","run_smoke":false'
  has "테스트만 변경 → 이유 표시" "$out" "테스트·CI만 변경"
  mkdir -p "$p/.github/workflows"; echo 'on: push' >"$p/.github/workflows/ci.yml"; commit_all "$p" ci
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1); has "CI만 변경 → 스모크 생략" "$out" '"run_smoke":false'
  echo 'export const m = 1;' >>"$p/src/a.js"; echo 'x' >>"$p/src/test/OrderTest.java"; commit_all "$p" mixed
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1); has "코드+테스트 변경 → 스모크 유지" "$out" '"run_smoke":true'
  # 대형 diff(64KB 초과): 파이프 SIGPIPE로 "주석만 변경" 오판·중단이 없어야 한다
  big_commit "$p" src/big.js 4000
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1); check "대형 diff(none): exit 0" test $? -eq 0
  has "대형 diff(none): medium" "$out" '"review_tier":"medium"'
  lacks "대형 diff(none): 주석만 변경으로 오판하지 않음" "$out" "주석"
  # docs 아래 이미지만 → 문서로 본다 / loadtest만 → 테스트로 본다 / GATE_TEST_RE로 테스트 경로를 바꿀 수 있다
  mkdir -p "$p/docs/img"; printf 'PNG' >"$p/docs/img/a.png"; commit_all "$p" docimg
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1); has "docs 이미지만 → skip" "$out" '"review_tier":"skip"'
  code_commit "$p" loadtest/k6/s1.js 3
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1); has "loadtest만 → 스모크 생략" "$out" '"run_smoke":false'
  code_commit "$p" qa/check.js 3
  out=$(cd "$p" && GATE_TEST_RE='(^|/)qa/' scripts/gate-commit.sh HEAD~1..HEAD 2>&1); has "GATE_TEST_RE 덮어쓰기" "$out" '"run_smoke":false'
  code_commit "$p" src/a2.js 1
  # 2. jq 없이: PATH에서 jq만 뺀 bin
  mkdir -p "$TMP/nojq"
  local d f
  local IFS_OLD=$IFS; IFS=:
  for d in $PATH; do
    [[ -d $d ]] || continue
    for f in "$d"/*; do
      [[ -x $f && ! -d $f && ${f##*/} != jq && ! -e "$TMP/nojq/${f##*/}" ]] && ln -s "$f" "$TMP/nojq/${f##*/}"
    done
  done
  IFS=$IFS_OLD
  out=$(cd "$p" && PATH="$TMP/nojq" scripts/gate-commit.sh HEAD~1..HEAD 2>&1); check "jq 없음: gate-commit.sh 성공" test $? -eq 0
  out=$(cd "$p" && echo '{"questions":[]}' | PATH="$TMP/nojq" scripts/decide.sh 2>&1); check "jq 없음: decide.sh(none) 성공" test $? -eq 0
  has "jq 없음: decide.sh(none) provider=none" "$out" '"provider":"none"'
  out=$(cd "$p" && PATH="$TMP/nojq" DRY_RUN=1 scripts/dispatch.sh review D0 HEAD~1..HEAD --auto 2>&1); check "jq 없음: dispatch.sh review --auto(DRY_RUN) 성공" test $? -eq 0
  out=$(cd "$p" && PATH="$TMP/nojq" scripts/review-status.sh 2>&1); check "jq 없음: review-status.sh 성공" test $? -eq 0
  # 3. jev인데 키·URL 없음 → 규칙 폴백, 디스패치는 그대로
  out=$(cd "$p" && echo '{"questions":[{"id":"a","type":"bool","default":true}]}' | DECIDER_PROVIDER=jev scripts/decide.sh 2>/dev/null)
  has "키 없음: none 폴백" "$out" '"provider":"none","model":null,"fallback":true'
  has "키 없음: default 사용" "$out" '"answers":{"a":true}'
  out=$(cd "$p" && DECIDER_PROVIDER=jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "키 없음: gate-commit 규칙 결과" "$out" '"review_tier":"low"'
  fake_codex
  out=$(cd "$p" && PATH="$TMP/fakecodex:$PATH" DECIDER_PROVIDER=jev scripts/dispatch.sh review K1 HEAD~1..HEAD 2>&1)
  check "키 없음: dispatch.sh review(기록용 호출 포함) exit 0" test $? -eq 0
  check "키 없음: 리뷰 결과 도착" wait_file "$p/.harness/reviews/K1.md"
  has "키 없음: 기록용 호출에 리뷰 ID" "$(grep '"id":"K1"' "$p/.harness/metrics/decisions.jsonl" | tail -1)" '"reason":"no_api_key"'
  # 4. env-check: DECIDER_API_KEY 없음은 실패가 아니다
  out=$(cd "$p" && scripts/env-check.sh 2>&1); check "env-check.sh: DECIDER_API_KEY 없어도 exit 0" test $? -eq 0
  # 5. none에서 --probe → 안내 후 exit 1
  out=$(cd "$p" && scripts/decide.sh --probe 2>&1); eq "none에서 --probe → exit 1" "$?" "1"
  has "none에서 --probe → 꺼짐 안내" "$out" "의사결정 레이어 꺼짐"
  # 6. 진리표 (apply_signals) — 인자: tier smoke priv contract has_code runtime auth shared contract_sig errh smoke_skip_ok
  g="$p/scripts/gate-commit.sh"
  while IFS='|' read -r row want; do
    eq "진리표: $row → $want" "$("$g" --table $row)" "$want"
  done <<'EOF'
low true false false true u y u u u n|high true false
medium true false false true u u y u u n|high true false
low true false false true u u u y u n|medium true true
low true false false true u u u u y n|medium true false
medium true false false true n n n n n n|low true false
medium true false false true n n n n y n|medium true false
medium true false false true u n n n n n|medium true false
low true false false true n n n n n n|low true false
medium true false false true n n n n n y|low false false
medium true false false true u u u u u y|medium false false
low true true false true n n n n n y|high true false
medium true false true true n n n n n y|medium false true
low true false false true u u u u u u|low true false
skip false false false true n n n n n n|low false false
EOF
}

t_decider_jev() {
  if ! command -v python3 >/dev/null || ! command -v jq >/dev/null; then echo "  skip decider_jev (python3·jq 필요)"; return; fi
  local p out n n0 fx port=$(( 41000 + $$ % 20000 )) mock="$TMP/mock" sec="$TMP/dec-secrets.env" i
  fx=$(ls "$KIT"/experimental/tests/fixtures/decider/systemone-*.json | grep -v 'systemone-request' | head -1)
  [[ -n $fx ]] || { bad "픽스처 없음: experimental/tests/fixtures/decider/systemone-*.json"; return; }
  mkdir -p "$mock"
  python3 -I "$KIT/experimental/tests/decider-mock.py" "$port" "$mock" >/dev/null 2>&1 & MOCK_PID=$!
  for ((i = 0; i < 50; i++)); do curl -sf "http://127.0.0.1:$port/v1/models" >/dev/null 2>&1 && break; sleep 0.1; done
  printf '%s\n' 'DB_PASSWORD=a+b[1]*$secret!' 'WEIRD=p"q\r\s-0123' >"$sec"
  p=$(new_proj decjev); install_kit "$p" >/dev/null 2>&1; install_experimental "$p"; commit_all "$p"
  # jev <명령...>: mock·더미 시크릿으로 실행 (키는 환경변수로만 준다)
  jev() { (cd "$p" && DECIDER_PROVIDER=jev DECIDER_BASE_URL="http://127.0.0.1:$port/v1/systemone" DECIDER_API_KEY=envkey-0123456789abc \
            HARNESS_SECRET_FILE="$sec" DECIDER_MODE=${MODE:-shadow} "$@"); }
  # resp "<id>=<p> ...": 픽스처의 noul 답을 틀로 응답을 만든다(실측 픽스처로 바꾸면 그 형태를 그대로 따른다)
  resp() { jq --arg spec "$1" 'first(.answers[] | select(.type == "noul")) as $t
             | {model, usage, answers: ($spec | split(" ") | map(split("=")) | map({(.[0]): ($t + {noul: (.[1] | tonumber)})}) | add)}' "$fx" >"$mock/response.json"; }
  last_req() { cat "$mock/req-$(cat "$mock/count")".json; }
  last_dec() { tail -1 "$p/.harness/metrics/decisions.jsonl"; }
  local LOW="changes_runtime_behavior=0.05 touches_auth_or_permissions=0.02 changes_shared_state=0.03 changes_external_contract=0.02 changes_exception_handling=0.1 changes_input_validation=0.1"

  # 1. 요청 스키마
  code_commit "$p" src/a.js 3; resp "$LOW"
  out=$(jev scripts/gate-commit.sh HEAD~1..HEAD 2>&1); check "jev: gate-commit exit 0" test $? -eq 0
  check "요청: 최상위 키는 model·state·questions뿐" jq -e 'keys == ["model","questions","state"]' "$mock/req-1.json"
  check "요청: questions는 ID 키 객체, type·instructions 규격" jq -e '(.questions | type == "object") and ([.questions[] | (.type == "noul" or .type == "choice" or .type == "score") and (.instructions | type == "string")] | all)' "$mock/req-1.json"
  check "요청: 내부 전용 필드·response_format 없음" jq -e '[.. | objects | has("default") or has("true_min") or has("false_max") or has("min_top_p") or has("response_format") or has("id")] | any | not' "$mock/req-1.json"
  check "요청: state에 range 없음, known_facts 있음" jq -e '(.state | has("range") | not) and (.state.known_facts | type == "object")' "$mock/req-1.json"
  lacks "요청: TypeSafe-Danger-Zone 헤더 없음" "$(cat "$mock/hdr-1.txt")" "TypeSafe-Danger-Zone"
  has "jev: decisions.jsonl에 model 기록" "$(last_dec)" '"model":"'
  has "jev: decisions.jsonl에 질문 버전 기록(gate-questions.json version)" "$(last_dec)" '"questions_version":1,'
  # 테스트 파일은 발췌에서 빼고 경로만 알린다. 테스트만 바뀌면 묻지 않는다
  echo 'export const keep = 1;' >>"$p/src/a.js"; mkdir -p "$p/src/test"; echo 'const TESTONLYMARK = 1;' >"$p/src/test/a.test.js"; commit_all "$p" mixed
  jev scripts/gate-commit.sh HEAD~1..HEAD >/dev/null 2>&1
  lacks "섞인 커밋: 테스트 파일 내용은 발췌에 없음" "$(last_req | jq -r '.state.diff_excerpt')" "TESTONLYMARK"
  has "섞인 커밋: 코드 파일 내용은 발췌에 있음" "$(last_req | jq -r '.state.diff_excerpt')" "keep"
  has "섞인 커밋: 테스트 경로는 known_facts에" "$(last_req | jq -c '.state.known_facts.test_paths')" "src/test/a.test.js"
  n0=$(cat "$mock/count"); echo 'const t2 = 2;' >>"$p/src/test/a.test.js"; commit_all "$p" testonly
  out=$(jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null)
  eq "테스트만 변경: Jev에 묻지 않음" "$(cat "$mock/count")" "$n0"
  has "테스트만 변경: 스모크 생략" "$out" '"run_smoke":false'
  # 대형 diff: 발췌 단계에서 중단되지 않고 12KB로 잘린다
  big_commit "$p" src/big.js 4000
  out=$(jev scripts/gate-commit.sh HEAD~1..HEAD 2>&1); check "대형 diff(jev): exit 0" test $? -eq 0
  check "대형 diff(jev): 발췌 ≤ 12KB, diff_truncated" jq -e '(.state.diff_excerpt | utf8bytelength) <= 12288 and .state.diff_truncated == true' <<<"$(last_req)"
  # lockfile만 → 발췌가 비므로 묻지 않는다
  n0=$(cat "$mock/count"); echo '{"lockfileVersion": 3}' >"$p/package-lock.json"; commit_all "$p" lock
  jev scripts/gate-commit.sh HEAD~1..HEAD >/dev/null 2>&1
  eq "lockfile만: Jev에 묻지 않음" "$(cat "$mock/count")" "$n0"
  has "lockfile만: 사유 기록" "$(last_dec)" '"reason":"empty_excerpt"'

  # 2. 레닥션
  mkdir -p "$p/src"; cat >"$p/src/leak.js" <<'EOF'
const a = 'a+b[1]*$secret!';
const w = 'p"q\r\s-0123';
const k = 'envkey-0123456789abc';
const g = 'ghp_abcdefghijklmnopqrstuvwxyz012345';
const h = 'Bearer abcdefghijklmnopqrstuvwxyz0123';
const cfg = { password: "abcd1234zz" };
EOF
  commit_all "$p" leak
  jev scripts/gate-commit.sh HEAD~1..HEAD >/dev/null 2>&1
  out=$(last_req | jq -r '.. | strings')
  for i in 'a+b[1]*$secret!' 'p"q\r\s-0123' 'envkey-0123456789abc' 'ghp_abcdefghijklmnopqrstuvwxyz012345' 'abcdefghijklmnopqrstuvwxyz0123' 'abcd1234zz'; do
    lacks "레닥션: 본문에 없음 — $i" "$out" "$i"
  done
  has "레닥션: [REDACTED]로 치환" "$out" "[REDACTED]"
  has "레닥션: 폴백 없이 전송" "$(last_dec)" '"fallback":false'
  n0=$(cat "$mock/count")
  out=$(jq -n '{state: {"a+b[1]*$secret!": 1}, questions: [{id: "q", type: "bool", default: true}]}' | jev scripts/decide.sh 2>&1)
  has "레닥션: 객체 키에 남은 시크릿 → 전송 중단" "$out" '"reason":"redaction_failed"'
  eq "레닥션 실패: mock 요청 0건" "$(cat "$mock/count")" "$n0"
  # 사후 검사 대상이 커도(64KB 초과) 파싱된 형태로만 보이는 시크릿을 놓치지 않는다
  out=$(awk 'BEGIN { for (i = 0; i < 2000; i++) printf "padding-padding-padding-padding-padding-padding-padding-%d ", i }' \
        | jq -Rn --arg k 'p"q\r\s-0123' '{state: {($k): 1, z: input}, questions: [{id: "q", type: "bool", default: true}]}' | jev scripts/decide.sh 2>&1)
  has "레닥션: 큰 본문에서도 키에 남은 시크릿 → 전송 중단" "$out" '"reason":"redaction_failed"'

  # 3. 파싱·판정 (decide.sh 직접)
  local want why QB='{"state":{},"questions":[{"id":"b","type":"bool","default":"D","true_min":0.7,"false_max":0.3}]}'
  for i in "0.75|true|" "0.25|false|" "0.5|\"D\"|uncertain"; do
    IFS='|' read -r n want why <<<"$i"
    resp "b=$n"; out=$(jev scripts/decide.sh <<<"$QB" 2>/dev/null)
    eq "noul p=$n → $want" "$(jq -c '.answers.b' <<<"$out")" "$want"
    [[ -z $why ]] || eq "noul p=$n → why=$why" "$(jq -r '.meta.b.why' <<<"$out")" "$why"
  done
  local QC='{"state":{},"questions":[{"id":"c","type":"enum","criteria":{"x":"X","y":"Y"},"default":"y","min_top_p":0.7}]}'
  jq 'first(.answers[] | select(.type == "choice")) as $t | {model, usage, answers: {c: ($t + {choice: "x", probabilities: {x: 0.8, y: 0.2}})}}' "$fx" >"$mock/response.json"
  eq "choice top_p 0.8 ≥ 0.7 → 채택" "$(jev scripts/decide.sh <<<"$QC" 2>/dev/null | jq -r '.answers.c')" "x"
  jq 'first(.answers[] | select(.type == "choice")) as $t | {model, usage, answers: {c: ($t + {choice: "x", probabilities: {x: 0.6, y: 0.4}})}}' "$fx" >"$mock/response.json"
  eq "choice top_p 0.6 < 0.7 → default" "$(jev scripts/decide.sh <<<"$QC" 2>/dev/null | jq -r '.answers.c')" "y"
  local QS='{"state":{},"questions":[{"id":"s","type":"score","criteria":["a","b","c","d","e"],"default":2}]}'
  jq 'first(.answers[] | select(.type == "score")) as $t | {model, usage, answers: {s: ($t + {score: 3.4})}}' "$fx" >"$mock/response.json"
  out=$(jev scripts/decide.sh <<<"$QS" 2>/dev/null)
  eq "score 3.4(0 기준) → 채택" "$(jq -c '.answers.s' <<<"$out")" "3.4"
  check "출력: model·usage·latency_ms" jq -e '.model != null and .usage != null and (.latency_ms | type == "number")' <<<"$out"
  jq 'first(.answers[] | select(.type == "score")) as $t | {model, usage, answers: {s: ($t + {score: 7})}}' "$fx" >"$mock/response.json"
  eq "score 범위 밖(7) → invalid·default" "$(jev scripts/decide.sh <<<"$QS" 2>/dev/null | jq -c '[.answers.s, .meta.s.why]')" '[2,"invalid"]'
  jq 'first(.answers[] | select(.type == "choice")) as $t | {model, usage, answers: {b: $t}}' "$fx" >"$mock/response.json"
  eq "응답 type 불일치 → invalid" "$(jev scripts/decide.sh <<<"$QB" 2>/dev/null | jq -r '.meta.b.why')" "invalid"

  # 4·5. 진리표 연동 · 섀도/enforce
  printf 'openapi: 3.0.0\n' >"$p/openapi.yaml"; commit_all "$p" contract; resp "$LOW"
  out=$(MODE=enforce jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "enforce: 계약 파일 + 신호 전부 no → medium 유지" "$out" '"review_tier":"medium"'
  mkdir -p "$p/scripts"; echo 'echo x' >"$p/scripts/x.sh"; commit_all "$p" priv
  out=$(MODE=enforce jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "enforce: privileged → high" "$out" '"review_tier":"high"'
  code_commit "$p" src/big.js 50
  out=$(jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "shadow: 출력은 규칙(medium)" "$out" '"review_tier":"medium","run_smoke":true'
  out=$(last_dec)
  has "shadow: 하향 기록" "$out" '"tier_direction":"down"'
  has "shadow: 스모크 생략 동시 기록" "$out" '"smoke_skip":true'
  has "shadow: candidate low" "$out" '"candidate":{"review_tier":"low","run_smoke":false}'
  has "shadow: kind·range_sha" "$out" '"kind":"commit_review_routing"'
  out=$(MODE=enforce jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "enforce: 하향·스모크 생략 반영" "$out" '"review_tier":"low","run_smoke":false'
  out=$(MODE=escalate jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "escalate: 하향·스모크 생략은 반영하지 않음" "$out" '"review_tier":"medium","run_smoke":true'
  resp "changes_runtime_behavior=0.9 touches_auth_or_permissions=0.02 changes_shared_state=0.9 changes_external_contract=0.02 changes_exception_handling=0.1 changes_input_validation=0.1"
  out=$(MODE=escalate jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "escalate: 공유 상태 → high 반영" "$out" '"review_tier":"high"'
  has "escalate: 이유에 모드 표시" "$out" "escalate"
  code_commit "$p" src/small.js 3
  resp "changes_runtime_behavior=0.9 touches_auth_or_permissions=0.02 changes_shared_state=0.1 changes_external_contract=0.02 changes_exception_handling=0.9 changes_input_validation=0.1"
  out=$(MODE=escalate jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "escalate: 예외 처리만 yes → low에서 medium" "$out" '"review_tier":"medium"'
  resp "changes_runtime_behavior=0.9 touches_auth_or_permissions=0.02 changes_shared_state=0.1 changes_external_contract=0.02 changes_exception_handling=0.1 changes_input_validation=0.9"
  out=$(MODE=escalate jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "escalate: 입력 검증만 yes → medium" "$out" '"review_tier":"medium"'
  resp "$LOW"; code_commit "$p" src/big2.js 50
  n0=$(cat "$mock/count"); n=$(wc -l <"$p/.harness/metrics/decisions.jsonl")
  DRY_RUN=1 jev scripts/dispatch.sh review DR1 HEAD~1..HEAD >/dev/null 2>&1
  DRY_RUN=1 jev scripts/dispatch.sh review DR2 HEAD~1..HEAD --auto >/dev/null 2>&1
  eq "DRY_RUN: mock 요청 0건" "$(cat "$mock/count")" "$n0"
  eq "DRY_RUN: decisions.jsonl 그대로" "$(wc -l <"$p/.harness/metrics/decisions.jsonl")" "$n"

  # 6. 조인 키: 같은 HEAD~1..HEAD 문자열이라도 리뷰 ID·SHA로 구분된다
  fake_codex
  code_commit "$p" src/j1.js 2
  PATH="$TMP/fakecodex:$PATH" jev scripts/dispatch.sh review J1 HEAD~1..HEAD >/dev/null 2>&1
  code_commit "$p" src/j2.js 2
  PATH="$TMP/fakecodex:$PATH" jev scripts/dispatch.sh review J2 HEAD~1..HEAD >/dev/null 2>&1
  check "조인: J1·J2 결과 도착" wait_file "$p/.harness/reviews/J2.md"
  wait_file "$p/.harness/reviews/J1.md"
  eq ".pending 5컬럼" "$(awk -F'\t' '$1=="J1"{print NF}' "$p/.harness/reviews/.pending")" "5"
  local s1 s2
  s1=$(grep '"id":"J1"' "$p/.harness/metrics/decisions.jsonl" | tail -1 | jq -r '.range_sha')
  s2=$(grep '"id":"J2"' "$p/.harness/metrics/decisions.jsonl" | tail -1 | jq -r '.range_sha')
  check "조인: 같은 범위 문자열이라도 range_sha가 다름" test -n "$s1" -a "$s1" != "$s2"
  (cd "$p" && scripts/review-status.sh --done J1 >/dev/null 2>&1 && scripts/review-status.sh --done J2 >/dev/null 2>&1)
  eq "reviews.jsonl 2건" "$(grep -c '"id":"J' "$p/.harness/metrics/reviews.jsonl")" "2"
  has "reviews.jsonl: range_sha 기록" "$(grep '"id":"J1"' "$p/.harness/metrics/reviews.jsonl")" "\"range_sha\":\"$s1\""
  out=$(cd "$p" && scripts/metrics.sh 2>&1); check "metrics.sh exit 0" test $? -eq 0
  has "metrics.sh: 리뷰 완료 2건 집계" "$out" "리뷰 완료 전체 0% (2건)"
  has "metrics.sh: 질문 버전 표시" "$out" "질문 버전: 1)"
  # 질문 버전(v4.3): 필드가 없는 옛 기록은 1로 본다. 버전이 바뀌면 알리고 2~5절은 최신 버전 기록만 집계한다
  local d="$p/.harness/metrics/decisions.jsonl"
  grep '"kind":"commit_review_routing"' "$d" | tail -1 | jq -c 'del(.questions_version) | .ts = 1 | .id = null' >>"$d"
  out=$(cd "$p" && scripts/metrics.sh 2>&1)
  lacks "metrics.sh: questions_version 없는 옛 기록은 1 → 변경 감지 없음" "$out" "질문 버전 변경 감지"
  sed 's/"version": 1,/"version": 2,/' "$p/scripts/gate-questions.json" >"$TMP/q2.json" && cp "$TMP/q2.json" "$p/scripts/gate-questions.json"
  code_commit "$p" src/qv.js 2; resp "$LOW"; jev scripts/gate-commit.sh HEAD~1..HEAD >/dev/null 2>&1
  has "gate-commit: 질문 버전 2 기록" "$(last_dec)" '"questions_version":2,'
  out=$(cd "$p" && scripts/metrics.sh 2>&1)
  has "metrics.sh: 질문 버전 변경 감지" "$out" "!! 질문 버전 변경 감지: 1 → 2"
  has "metrics.sh: 2~5절은 현재 질문 버전 기록만(1건)" "$out" ", 성공 1건)"
  has "metrics.sh: 헤더에 현재 질문 버전" "$out" "질문 버전: 2)"
  sed 's/"version": 2,/"version": 1,/' "$TMP/q2.json" >"$p/scripts/gate-questions.json"   # 이후 검사는 원래 질문 파일로
  # --share (v4.4.1): 3절의 리뷰 ID 목록을 지우고, 환경 한 줄 + ```text 블록으로 감싼다
  grep '"kind":"commit_review_routing"' "$d" | tail -1 | jq -c '.id = "JSHARE1" | .tier_direction = "down" | .disagree = true | .fallback = false' >>"$d"
  printf '{"ts":%s,"id":"JSHARE1","range_sha":null,"verdict":"FIX_REQUIRED","blocker_n":0,"major_n":1,"minor_n":0,"promo_n":0}\n' "$(date +%s)" >>"$p/.harness/metrics/reviews.jsonl"
  out=$(cd "$p" && scripts/metrics.sh 2>&1)
  has "metrics.sh: (전제) 3절에 하향 누락 리뷰 ID" "$out" "BLOCKER·MAJOR 발생 1건 — JSHARE1"
  out=$(cd "$p" && jev scripts/metrics.sh --share 2>&1); check "metrics.sh --share: exit 0" test $? -eq 0
  lacks "metrics.sh --share: 리뷰 ID 제거" "$out" "JSHARE1"
  has "metrics.sh --share: 3절 집계는 유지" "$out" "BLOCKER·MAJOR 발생 1건"
  has "metrics.sh --share: 코드블록 시작" "$(head -1 <<<"$out")" '```text'
  has "metrics.sh --share: 키트 버전" "$out" "kit=$(head -1 "$KIT/.harness/VERSION")"
  eq "metrics.sh --share: 코드블록 끝" "$(tail -1 <<<"$out")" '```'
  has "metrics.sh --share: 환경 한 줄" "$(sed -n 2p <<<"$out")" "환경: $(uname -s) · bash "
  has "metrics.sh --share: 의사결정 레이어 표시" "$out" "decider=jev/"
  lacks "metrics.sh --share: 프로젝트 경로 미노출" "$out" "$p"
  out=$(cd "$p" && scripts/metrics.sh --share --model no-such-model 2>&1); check "metrics.sh --share --model 조합: exit 0" test $? -eq 0

  # 7. 장애 폴백
  echo '{"detail":"questions.q: unknown type"}' >"$mock/response.json"; echo 400 >"$mock/status"
  out=$(jev scripts/decide.sh <<<"$QB" 2>&1); has "HTTP 400: detail 표시" "$out" "unknown type"; has "HTTP 400: 폴백" "$out" '"reason":"http_400"'
  echo 429 >"$mock/status"; out=$(jev scripts/decide.sh <<<"$QB" 2>/dev/null); has "HTTP 429 → rate_limited" "$out" '"reason":"rate_limited"'
  echo 500 >"$mock/status"; out=$(jev scripts/decide.sh <<<"$QB" 2>/dev/null); has "HTTP 500 → 규칙 폴백" "$out" '"fallback":true'
  jev scripts/decide.sh --fail-closed <<<"$QB" >/dev/null 2>&1; eq "--fail-closed → exit 1" "$?" "1"
  echo 200 >"$mock/status"; echo 2 >"$mock/delay"
  out=$(DECIDER_TIMEOUT_SEC=1 jev scripts/decide.sh <<<"$QB" 2>/dev/null); has "타임아웃 → timeout" "$out" '"reason":"timeout"'
  rm -f "$mock/delay"

  # 8. --probe · --record
  cp "$fx" "$mock/response.json"
  out=$(jev scripts/decide.sh --probe --record "$TMP/rec" 2>&1); check "--probe: exit 0" test $? -eq 0
  has "--probe: PASS" "$out" "결과: PASS"
  check "--record: 응답·요청·RECORDED" test -f "$TMP/rec/RECORDED" -a -f "$TMP/rec/systemone-request.json"
  check_not "--record: 키 값 없음" grep -rqF 'envkey-0123456789abc' "$TMP/rec"
  echo 404 >"$mock/models_status"
  out=$(jev scripts/decide.sh --probe 2>&1); check "--probe: 모델 목록 실패해도 계속" test $? -eq 0
  rm -f "$mock/models_status"

  { kill "$MOCK_PID" && wait "$MOCK_PID"; } 2>/dev/null; MOCK_PID=""
}

t_exp_metrics() {
  local p out
  p=$(new_proj expmetrics); install_kit "$p" >/dev/null 2>&1; install_experimental "$p"
  mkdir -p "$p/.harness/metrics"; cp "$KIT"/experimental/tests/fixtures/metrics/*.jsonl "$p/.harness/metrics/"
  # 고정 자료: 코어 t_review_metrics 흐름(M1·M2·M3·M6, 사용량 3건, --done 2건)이 남긴 기록
  out=$(cd "$p" && scripts/metrics.sh 2>&1); check "metrics.sh: exit 0 (decisions.jsonl 없음)" test $? -eq 0
  has "metrics.sh: 1~5절 생략 안내" "$out" "1~5절 생략"
  has "metrics.sh: 6절(M1·M2·M3·M6, 사용량은 결과가 온 3건)" "$out" "6. 슬롯·첨부 방식별 리뷰어 사용량 (리뷰 4건, 사용량 기록 3건, 리뷰 완료 2건)"
  has "metrics.sh: 슬롯별로 나눔(codex)" "$out" "[codex/default]"
  has "metrics.sh: 슬롯별로 나눔(claude)" "$out" "[claude/default]"
  has "metrics.sh: selective 줄(M1·M6)" "$out" "selective: 2건"
  has "metrics.sh: full 줄(M2·M3)" "$out" "full: 2건"
  has "metrics.sh: 리뷰어 git diff 평균" "$out" "git diff 1"
  out=$(cd "$p" && scripts/metrics.sh --share 2>&1); check "metrics.sh --share: none에서도 exit 0" test $? -eq 0
  has "metrics.sh --share(none): 6절 포함" "$out" "6. 슬롯·첨부 방식별 리뷰어 사용량"
  has "metrics.sh --share(none): decider=none" "$out" "decider=none/"
}

t_exp_paseo() {
  local p out u
  if ! command -v jq >/dev/null; then echo "  skip paseo (jq 없음)"; return 0; fi
  p=$(new_proj exppaseo); install_kit "$p" >/dev/null 2>&1; install_experimental "$p"
  mkdir -p "$p/src"; echo "a" >"$p/src/a.js"; commit_all "$p"; echo "b" >>"$p/src/a.js"; commit_all "$p" change
  # paseo: review-status.sh --done이 paseo logs·inspect로 도구·git diff 호출 수를 남긴다(토큰 합계는 비움)
  mkdir -p "$TMP/fakepaseo"
  cat >"$TMP/fakepaseo/paseo" <<'EOF'
#!/usr/bin/env bash
case $1 in
  logs) echo '{"agentId":"ag-1","items":[{"type":"user_message","text":"x"},{"type":"tool_call","name":"run_command","detail":{"type":"shell","command":"git diff main..HEAD"}},{"type":"tool_call","name":"read_file","detail":{"type":"read","filePath":"a.js"}},{"type":"assistant_message","text":"y"},{"type":"tool_call","name":"run_command","detail":{"type":"shell","command":"git log -3"}},{"type":"assistant_message","text":"z"}]}' ;;
  inspect) echo '{"Id":"ag-1","Provider":"antigravity","Status":"idle","LastUsage":{"InputTokens":100,"OutputTokens":10,"CachedTokens":900,"CostUsd":0}}' ;;
  run) printf '%s\n' "$@" >"$HK_PASEO_ARGV"; echo ag-run-1 ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$TMP/fakepaseo/paseo"
  printf '# 결과\n판정: PASS\n' >"$p/.harness/reviews/P1.md"
  printf 'P1\t%s\t%s\tag-1\tabc..def\n' "$(date +%s)" "$TMP/none" >>"$p/.harness/reviews/.pending"
  out=$(cd "$p" && PATH="$TMP/fakepaseo:$PATH" ORCH_BACKEND=paseo scripts/review-status.sh --done P1 2>&1)
  has "paseo --done: done/으로 이동" "$out" "P1 → done/"
  u=$(grep '"id":"P1"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null)
  # paseo에서도 agy/<model> 별칭: 모드는 auto, provider는 antigravity로 넘긴다
  eq "paseo: orch_mode agy → auto" "$(cd "$p" && PATH="$TMP/fakepaseo:$PATH" ORCH_BACKEND=paseo bash -c 'source scripts/lib.sh; source scripts/orch.sh; orch_mode agy')" "auto"
  (cd "$p" && PATH="$TMP/fakepaseo:$PATH" HK_PASEO_ARGV="$TMP/paseo-argv" ORCH_BACKEND=paseo ROLE_REVIEW="agy/default" scripts/dispatch.sh review P2 HEAD~1..HEAD >/dev/null 2>&1)
  has "paseo: agy/default → --provider antigravity" "$(tr '\n' ' ' <"$TMP/paseo-argv" 2>/dev/null)" "--provider antigravity "
  eq "paseo 사용량: 도구 3 · git diff 1 · 응답 2 · 입력 합계 비움" \
    "$(jq -r '"\(.tool_calls) \(.diff_calls) \(.num_turns) \(.input_total) \(.provider) \(.last_turn_usage.CachedTokens)"' <<<"$u" 2>/dev/null)" "3 1 2 null antigravity 900"
}

run_groups t_exp_examples t_decider_off t_decider_jev t_exp_metrics t_exp_paseo
