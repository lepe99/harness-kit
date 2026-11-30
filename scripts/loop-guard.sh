#!/usr/bin/env bash
# 반복 실패 루프 브레이커 (0토큰): 같은 원인의 실패가 연속되면 한 줄로 알린다. check·test·verify·smoke가 부른다.
#   scripts/loop-guard.sh reset <STAGE>                     통과: 그 단계의 연속 실패 기록을 지운다
#   scripts/loop-guard.sh fail  <STAGE> [<서명 입력 파일> | -]  실패: 오류 줄(기본 표준 입력)로 서명을 만들어 센다
# STAGE: LINT·ARCH(check.sh), TEST·TEST_LIVE(test.sh), VERIFY(verify.sh), SMOKE(smoke.sh). 영문 대문자·숫자·_ 만.
# 서명: 일반 요약 줄(FAILURE: Build failed, ✖ N problems 등)을 빼고, "클래스.메서드 — 메시지"면 " — " 앞은 그대로 두고
#       경로·줄 번호·UUID·16진수·숫자를 정규화한 뒤 정렬(중복 제거) → 앞 10줄 → cksum. 남는 줄이 없으면 세지 않는다.
# 상태: .harness/metrics/loop-<STAGE> 에 "<해시> <횟수>" 한 줄만 둔다(로그 원문·경로·메시지는 저장하지 않는다).
# 출력: 같은 해시가 LOOP_GUARD_THRESHOLD(기본 3)회 이상 연속이면 [loop-guard] 한 줄. 기록 실패는 무시한다(호출자 종료 코드 불변).
set -uo pipefail
export LC_ALL=C
ROOT=$(cd "$(dirname "$0")/.." && pwd) || exit 0
CMD=${1:-}; STAGE=${2:-}
[[ $CMD == reset || $CMD == fail ]] && [[ $STAGE =~ ^[A-Z0-9_]+$ ]] || { sed -n '2,4p' "$0" >&2; exit 2; }
DIR="$ROOT/.harness/metrics"; STATE="$DIR/loop-$STAGE"

if [[ $CMD == reset ]]; then rm -f "$STATE"; exit 0; fi

SRC=${3:--}
[[ $SRC == - || -f $SRC ]] || exit 0
TH=${LOOP_GUARD_THRESHOLD:-3}; [[ $TH =~ ^[0-9]+$ ]] && (( TH >= 2 )) || TH=3

# 요약 줄 제거 + 정규화(awk, 반복 횟수 표기 없이) → 정렬·중복 제거 → 앞 10줄 → cksum
sig=$(cat -- "$SRC" | awk '
  BEGIN { h = "[0-9a-fA-F]"; h4 = h h h h; uuid = h4 h4 "-" h4 "-" h4 "-" h4 "-" h4 h4 h4; hex6 = h h h h h h h "*" }
  { sub(/\r$/, ""); sub(/^[[:space:]]+/, ""); sub(/[[:space:]]+$/, "") }
  $0 == "" { next }
  /^(FAILURE: Build failed|BUILD FAILED|> Task .* FAILED|\* What went wrong:|What went wrong:|Execution failed for task|> Compilation failed|Tests failed|FAILURES!!!|결과: FAIL|전체 로그:|\[stack:[^]]*\] FAIL)/ { next }
  /^(✖|✗)[[:space:]]+[0-9]+ problems?/ { next }
  /^[0-9]+ (errors?|warnings?)$/ { next }
  /^\[loop-guard\]/ { next }
  {
    head = ""; msg = $0
    i = index($0, " — ")
    if (i > 0) { head = substr($0, 1, i - 1); msg = substr($0, i) }   # 클래스.메서드는 그대로 둔다(test1·test2 구분)
    gsub(uuid, "<UUID>", msg)
    gsub(/0x[0-9a-fA-F]+/, "0x#", msg)
    gsub("@" hex6, "@#", msg)
    gsub(/\/[^[:space:]:"'"'"']+\//, "/", msg)
    gsub(/\([0-9]+,[0-9]+\)/, "(#,#)", msg)
    gsub(/[0-9]+/, "#", msg)
    gsub(/[[:space:]]+/, " ", msg)
    print head msg
  }' | sort -u | awk 'NR <= 10' | cksum | awk '{ print $1 }')
[[ -n $sig ]] || exit 0
# 빈 입력의 cksum(정규화 후 남은 줄 없음)은 세지 않는다
[[ $sig != "$(printf '' | cksum | awk '{ print $1 }')" ]] || exit 0

prev=""; n=0
if [[ -f $STATE ]]; then read -r prev n <"$STATE" 2>/dev/null || true; fi
[[ $n =~ ^[0-9]+$ ]] || n=0
if [[ $prev == "$sig" ]]; then n=$((n + 1)); else n=1; fi
mkdir -p "$DIR" 2>/dev/null && printf '%s %s\n' "$sig" "$n" >"$STATE.tmp.$$" 2>/dev/null && mv -f "$STATE.tmp.$$" "$STATE" 2>/dev/null \
  || rm -f "$STATE.tmp.$$" 2>/dev/null
if (( n >= TH )); then
  echo "[loop-guard] ⚠ 동일 원인 실패 ${n}회 연속(${STAGE}) — 같은 방향 재시도를 멈추고 원인 재분석 또는 researcher 조사를 권장"
fi
exit 0
