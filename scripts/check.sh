#!/usr/bin/env bash
# 결정론적 게이트: LINT_CMD → ARCH_CHECK_CMD → scripts/test.sh 순서로 실행하고 단계별 한 줄 요약만 출력한다.
#   scripts/check.sh           세 단계 순차 실행. 하나라도 실패하면 거기서 멈춘다(fail-fast). 커밋 전 기본 명령
#   scripts/check.sh --lint    LINT·ARCH만 실행(테스트 없음)
#   scripts/check.sh --all     실패해도 세 단계를 끝까지 실행해 위반 목록 전체를 본다
# 명령은 harness.conf(LINT_CMD·ARCH_CHECK_CMD·TEST_CMD). 비운 단계는 건너뛰고 마지막 줄에 "미설정"으로 표시한다.
# 실패: 단계마다 오류 핵심 최대 15줄(lib.sh extract_errors: 오류 → 위치 → 경고 순) + 전체 로그 경로. LINT·ARCH 로그는 .harness/check.log, TEST 로그는 기존 .harness/test.log
#       같은 원인의 실패가 3회 연속이면 [loop-guard] 한 줄이 붙는다(scripts/loop-guard.sh, 단계별로 센다).
# 기본 모드·--all이 PASS면 작업 트리 지문을 .harness/.gate/pass에 적는다(검사 게이트 훅 scripts/stop-gate.sh가 비교).
# 개별 테스트만 다시 돌릴 때는 scripts/test.sh --tests ... 를 직접 쓴다.
set -uo pipefail
source "$(dirname "$0")/lib.sh"
# 오류 줄 추출은 lib.sh extract_errors. CHECK_ERR_RE를 지정하면 그 패턴(grep -E)만 쓴다(예전 동작)

MODE=default
case ${1:-} in
  "") ;;
  --lint) MODE=lint ;;
  --all)  MODE=all ;;
  *) sed -n '2,8p' "$0" >&2; exit 2 ;;
esac

LOG="$HARNESS/check.log"; mkdir -p "$HARNESS"
: >"$LOG"
T0=$(date +%s)
FAILED=""; SKIPPED=""
UNSET=""   # 비운 단계는 fail-fast로 멈춰도 마지막 줄에 보이도록 미리 센다
[[ -n ${LINT_CMD:-} ]] || UNSET="$UNSET LINT"
[[ -n ${ARCH_CHECK_CMD:-} ]] || UNSET="$UNSET ARCH"
[[ -n ${TEST_CMD:-} ]] || UNSET="$UNSET TEST"   # 빈 폴더·스택 미감지 설치 직후에도 PASS로 끝난다(test.sh 단독 실행은 여전히 실패)

# stage <이름> <명령>: 명령을 실행해 한 줄 요약. 실패하면 오류 핵심만 화면에, 전체는 check.log에 남긴다
stage() {
  local name=$1 cmd=$2 out code t0 sec lines lg
  [[ -n $cmd ]] || return 0
  out=$(mktemp) || { echo "[$name] FAIL (임시 파일 생성 실패)"; FAILED="$FAILED $name"; return 1; }
  t0=$(date +%s)
  bash -c "$cmd" >"$out" 2>&1; code=$?
  sec=$(( $(date +%s) - t0 ))
  { echo "== [$name] $cmd (exit $code, ${sec}초)"; cat "$out"; echo; } >>"$LOG"
  if (( code == 0 )) && head -1 "$out" | grep -q '^SKIP:'; then
    echo "[$name] PASS (스킵) $(sed -n '1s/^SKIP:[[:space:]]*//p' "$out")"   # packs/monorepo stack-run.sh: 실행한 스택 없음(문서만 변경 등)
  elif (( code == 0 )); then
    echo "[$name] PASS (${sec}초)"
    "$ROOT/scripts/loop-guard.sh" reset "$name" 2>/dev/null || true
  else
    echo "[$name] FAIL (exit $code, ${sec}초)"
    lines=$(extract_errors "$out" 15 "${CHECK_ERR_RE:-}")
    if [[ -n $lines ]]; then printf '%s\n' "$lines" | sed 's/^/  /'; else echo "  (출력 없음)"; fi
    echo "  전체 로그: .harness/check.log"
    lg=$(printf '%s\n' "$lines" | "$ROOT/scripts/loop-guard.sh" fail "$name" 2>/dev/null) || true
    [[ -z $lg ]] || echo "  $lg"
    FAILED="$FAILED $name"
  fi
  rm -f "$out"
  return $(( code != 0 ))
}

# test_stage: test.sh 출력을 그대로 쓰되 첫 줄 "결과: " 를 "[TEST] " 로 바꾼다(로그는 test.sh가 .harness/test.log에 남긴다)
test_stage() {
  local out code
  out=$("$ROOT/scripts/test.sh" 2>&1); code=$?
  printf '%s\n' "$out" | sed -e '1s/^결과: //' -e '1s/[[:space:]]*$//' -e '1s/^/[TEST] /' -e '2,$s/^/  /'
  (( code == 0 )) || FAILED="$FAILED TEST"
  return $(( code != 0 ))
}

# halt <남은 단계...>: fail-fast면 실행하지 않게 된 단계(미설정·--lint의 TEST 제외)를 적고 0을 돌려준다. --all이면 1(계속)
halt() {
  local s
  [[ $MODE == all ]] && return 1
  for s in "$@"; do
    [[ " $UNSET " == *" $s "* || ( $MODE == lint && $s == TEST ) ]] || SKIPPED="$SKIPPED $s"
  done
  return 0
}
dots() { echo $* | sed 's/ /·/g'; }   # "A B" → "A·B" (tr은 로케일에 따라 다중 바이트 문자를 깨뜨린다)

run_all() {
  stage LINT "${LINT_CMD:-}" || { halt ARCH TEST && return; }
  stage ARCH "${ARCH_CHECK_CMD:-}" || { halt TEST && return; }
  [[ $MODE == lint || -z ${TEST_CMD:-} ]] && return
  test_stage || true
}
run_all

if [[ -z $FAILED ]]; then sum="결과: PASS"; else sum="결과: FAIL"; fi
sum="$sum ($(( $(date +%s) - T0 ))초)"
[[ -n $FAILED ]] && sum="$sum / 실패: $(dots $FAILED)"
[[ -n $SKIPPED ]] && sum="$sum / 생략: $(dots $SKIPPED)"
[[ -n $UNSET ]] && sum="$sum / 미설정: $(dots $UNSET) (harness.conf)"
echo "$sum"
if [[ -z $FAILED && $MODE != lint ]] && fp=$(tree_fingerprint); then mkdir -p "$HARNESS/.gate" && echo "$fp" >"$HARNESS/.gate/pass"; fi
[[ -z $FAILED ]]
