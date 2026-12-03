#!/usr/bin/env bash
# 테스트를 돌리고 요약만 출력한다. 메인 세션이 Bash로 직접 부른다(서브에이전트를 띄우지 않는다).
#   scripts/test.sh [인자...]          기본 테스트 (TEST_CMD, 키·DB 없이). 예) scripts/test.sh --tests "*PlanParserTest"
#   scripts/test.sh --live [인자...]   실제 외부 시스템 테스트 (LIVE_TEST_CMD, 시크릿 파일을 이 프로세스에만 주입.
#                                      LIVE_TEST_CMD는 harness.conf 값만 — 환경변수로 덮어쓸 수 없다)
# 명령·리포트 위치는 harness.conf. 요약 숫자와 실패 목록은 JUnit XML(TEST_REPORTS)에서 읽는다(Gradle·pytest·vitest 공통).
# 통과: 한 줄(XML이 없으면 러너 요약 줄의 통과 수). 실패: 실패한 테스트·메시지 최대 15줄(XML이 없으면 lib.sh extract_errors로 로그에서 오류 줄) + 전체 로그 경로(.harness/test.log)
#   FAIL_RE를 지정하면 XML이 없을 때 그 패턴(grep -E)만 쓴다. --live 출력은 시크릿 값을 가린다(mask_secrets).
#   같은 원인의 실패가 3회 연속이면 [loop-guard] 한 줄이 붙는다(TEST·TEST_LIVE 단계를 따로 센다).
set -uo pipefail
unset LIVE_TEST_CMD   # 시크릿과 함께 도는 명령이라 harness.conf 값만 쓴다 (lib.sh도 같은 일을 한다)
source "$(dirname "$0")/lib.sh"
# FAIL_RE: 사용자가 지정했을 때만 쓴다(기본값을 넣으면 extract_errors가 늘 커스텀 경로로 빠진다)

CMD=${TEST_CMD:-}; STAGE=TEST
if [[ ${1:-} == --live ]]; then
  shift; CMD=${LIVE_TEST_CMD:-}; STAGE=TEST_LIVE; [[ -n $CMD ]] || die "harness.conf에 LIVE_TEST_CMD가 없음"
  check_required_secrets || exit 1
  env_export_all
fi
[[ -n $CMD ]] || die "harness.conf에 TEST_CMD가 없음"

LOG="$HARNESS/test.log"; mkdir -p "$HARNESS"
[[ -n ${TEST_REPORTS:-} ]] && rm -f $TEST_REPORTS 2>/dev/null   # 직전 리포트가 합산되지 않게 (glob 의도)
t0=$(date +%s)
bash -c "$CMD \"\$@\"" -- "$@" >"$LOG" 2>&1; code=$?   # 인자는 경계 그대로 넘긴다(공백·와일드카드 보존)
sec=$(( $(date +%s) - t0 ))

sum=""; fails=""
if [[ -n ${TEST_REPORTS:-} ]] && ls $TEST_REPORTS >/dev/null 2>&1; then
  # 실패 목록: <testcase classname name> 다음의 <failure|error message> → "클래스.메서드 — 메시지"
  fails=$(cat $TEST_REPORTS | awk '
    function attr(n,   r) { if (match($0, " " n "=\"[^\"]*\"")) { r = substr($0, RSTART + length(n) + 3, RLENGTH - length(n) - 4); return r } return "" }
    function un(s) { gsub(/&lt;/, "<", s); gsub(/&gt;/, ">", s); gsub(/&quot;/, "\"", s); gsub(/&#10;/, " ", s); gsub(/&amp;/, "\\&", s); return s }
    /<testcase / { c = attr("classname"); n = un(attr("name")); sub(/.*\./, "", c) }
    /<(failure|error)[ >]/ { print c "." n " — " substr(un(attr("message")), 1, 150) }' | head -15)
  sum=$(cat $TEST_REPORTS | grep -oE '<testsuite [^>]*>' | awk '
    function a(n) { if (match($0, " " n "=\"[0-9]+\"")) return substr($0, RSTART + length(n) + 3, RLENGTH - length(n) - 4) + 0; return 0 }
    { t += a("tests"); f += a("failures"); e += a("errors"); s += a("skipped") }
    END { printf "테스트 %d / 실패 %d / 오류 %d / 건너뜀 %d", t, f, e, s }')
fi

if (( code == 0 )) && head -1 "$LOG" | grep -q '^SKIP:'; then
  echo "결과: PASS (스킵) $(sed -n '1s/^SKIP:[[:space:]]*//p' "$LOG")"   # packs/monorepo stack-run.sh: 실행한 스택 없음
elif (( code == 0 )); then
  [[ -n $sum ]] || { n=$(log_pass_count "$LOG"); [[ -z $n ]] || sum="통과 $n"; }   # XML이 없으면 러너 요약 줄에서
  echo "결과: PASS (${sec}초) ${sum}"
  "$ROOT/scripts/loop-guard.sh" reset "$STAGE" 2>/dev/null || true
else
  echo "결과: FAIL (exit $code, ${sec}초) ${sum}"
  if [[ -n $fails ]]; then lines=$fails
  else lines=$(extract_errors "$LOG" 15 "${FAIL_RE:-}"); fi
  [[ $STAGE == TEST_LIVE && -n $lines ]] && lines=$(printf '%s\n' "$lines" | mask_secrets)   # 시크릿이 주입된 실행의 출력
  [[ -z $lines ]] || printf '%s\n' "$lines"
  echo "전체 로그: .harness/test.log"
  lg=$(printf '%s\n' "$lines" | "$ROOT/scripts/loop-guard.sh" fail "$STAGE" 2>/dev/null) || true
  [[ -z $lg ]] || echo "$lg"
fi
exit $code
