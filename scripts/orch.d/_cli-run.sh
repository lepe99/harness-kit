#!/usr/bin/env bash
# cli 어댑터 실행기 — orch.d/cli.sh의 orch_run이 백그라운드로 띄운다. 직접 부르지 않는다. (bash 3.2 호환)
#   _cli-run.sh <ID> <프롬프트 파일> <결과 파일> <작업 디렉터리> <stdout|lastmsg> -- <CLI 명령...>
# 프롬프트는 표준 입력으로 넘긴다. 최종 응답(stdout 또는 CLI가 쓴 last-message 파일)은 <결과 파일>.tmp에 받고,
# CLI가 0으로 끝나고 내용이 있고 "판정:" 줄이 있을 때만 <결과 파일>로 옮긴다
# (한도 초과·인증 오류 메시지를 0으로 내는 CLI가 있어도 결과로 오인하지 않게 — 그때는 "결과 없음"으로 끝나 RETRY=1로 재시도한다). 이 프로세스가 끝났다 = 옮기기까지 끝났다(orch_state 기준).
set -u
id=$1 pf=$2 out=$3 cwd=$4 how=$5
shift 5; [[ ${1:-} == -- ]] && shift
tmp="$out.tmp"
trap 'rm -f "$pf"' EXIT
trap 'echo "중지 신호 — 결과 없이 끝냄"; rm -f "$tmp"; exit 143' TERM INT
t0=$(date +%s)
echo "실행: $1 (cwd=$cwd, $how)"
rm -f "$tmp"
cd "$cwd" || { echo "작업 디렉터리로 이동 실패"; exit 1; }
if [[ $how == lastmsg ]]; then "$@" <"$pf"; rc=$?           # CLI가 ${tmp}에 최종 메시지를 쓴다. 진행 출력은 이 로그로
else "$@" <"$pf" >"$tmp"; rc=$?; fi
sec=$(( $(date +%s) - t0 ))
VERDICT_RE='^[[:space:]>*_-]*판정[[:space:]*_]*:'   # review-status.sh와 같은 판정 줄 패턴
has_verdict=0; [[ -s $tmp ]] && grep -qE "$VERDICT_RE" "$tmp" && has_verdict=1
if (( rc == 0 && has_verdict )); then
  mv "$tmp" "$out" && echo "완료: $out (${sec}초)"
else
  echo "실패: exit $rc, 응답 $( [[ -s $tmp ]] && echo 있음 || echo 없음 ), 판정 줄 $( (( has_verdict )) && echo 있음 || echo 없음 ) (${sec}초) — 결과 파일을 만들지 않음"
  if [[ -s $tmp ]]; then echo "--- 응답(디버깅용) ---"; cat "$tmp"; fi
  rm -f "$tmp"
fi
exit 0
