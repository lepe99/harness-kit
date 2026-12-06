#!/usr/bin/env bash
# 검사 게이트 훅 (0토큰): check.sh 통과 뒤 코드가 바뀐 채 세션을 끝내려 하면 한 번 막는다. 벤더 프로젝트 훅이 부른다.
#   scripts/stop-gate.sh <claude|codex|agy> <start|stop>   (표준 입력: 벤더 훅 JSON)
#   start: 세션 시작 지문을 적는다(이미 있으면 유지 — 재개 세션). agy는 .harness/HARNESS.md를 시스템 메시지로 주입한다
#          (agy는 AGENTS.md만 상시 로드한다 — Claude의 CLAUDE.md @import와 대칭, F-30). 그 밖에는 출력 없음
#   stop : 허용 = 지문이 시작 때와 같음 · check.sh 통과 지문과 같음 · 이 세션이 같은 지문으로 이미 한 번 막음 · 재진입 · agy fullyIdle=false
#          그 외에는 벤더 형식으로 한 번 막는다. 커밋은 요구하지 않는다
# 지문: lib.sh tree_fingerprint(.harness/·*.md 제외). 상태: .harness/.gate/(gitignore) pass(check.sh가 씀)·s-<세션 해시>
# 즉시 허용: HARNESS_ROLE(dispatch.sh가 띄운 리뷰어·작업자) · .harness/.gate/disabled · Git 저장소 아님 · .harness/ 없음
# 내부 오류는 허용하고 .harness/.gate/error.log에 남긴다(doctor.sh가 경고). jq 없이 동작한다(bash 3.2).
V=${1:-} E=${2:-}
allow() { [[ $E == stop && ( $V == codex || $V == agy ) ]] && echo '{}'; exit 0; }   # codex Stop은 exit 0이면 JSON 필수
case $V in claude|codex|agy) ;; *) allow ;; esac
case $E in start|stop) ;; *) allow ;; esac
[[ -z ${HARNESS_ROLE:-} ]] || allow
IN=$(cat 2>/dev/null)
DIR=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd) || allow
[[ -d $DIR/.harness ]] && git -C "$DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 || allow
G="$DIR/.harness/.gate"
[[ -e $G/disabled ]] && allow

jfield() { # jfield <키>: 입력 JSON의 문자열·숫자·불 값(첫 번째)
  printf '%s' "$IN" | tr -d '\n' | grep -oE "\"$1\"[[:space:]]*:[[:space:]]*(\"[^\"]*\"|[A-Za-z0-9_.-]+)" | head -1 \
    | sed -E 's/^"[^"]*"[[:space:]]*:[[:space:]]*//; s/^"//; s/"$//'
}

gate() { # 결과를 한 줄로 출력: ALLOW | BLOCK <파일 수 또는 빈 값>. 실패하면 비 0
  source "$DIR/scripts/lib.sh" || return 1
  local sid key sf fp base="" blocked="" pass="" ref n=""
  mkdir -p "$G" || return 1
  sid=$(jfield session_id); [[ -n $sid ]] || sid=$(jfield conversationId)
  key=$(printf '%s' "${sid:-default}" | cksum | awk '{ print $1 }')
  sf="$G/s-$key"
  if [[ $E == start ]]; then
    find "$G" -name 's-*' -type f -mtime +7 -exec rm -f {} + 2>/dev/null
    [[ -f $sf ]] || { fp=$(tree_fingerprint) || return 1; printf 'base=%s\n' "$fp" >"$sf" || return 1; }
    echo ALLOW; return 0
  fi
  # 재진입(차단 뒤 이어진 턴): claude·codex stop_hook_active, agy executionNum > 0(continuationActive는 실측에서 늘 false)
  [[ $(jfield stop_hook_active) == true || $(jfield continuationActive) == true ]] && { echo ALLOW; return 0; }
  n=$(jfield executionNum); [[ -n $n && $n != 0 ]] && { echo ALLOW; return 0; }
  [[ $(jfield fullyIdle) == false ]] && { echo ALLOW; return 0; }   # agy: 백그라운드 작업(긴 check.sh 등)을 기다리며 멈춘 것 — 아직 끝이 아니다
  fp=$(tree_fingerprint) || return 1
  [[ -f $sf ]] && { base=$(sed -n 's/^base=//p' "$sf"); blocked=$(sed -n 's/^blocked=//p' "$sf"); }
  [[ -f $G/pass ]] && pass=$(head -1 "$G/pass")
  if [[ $fp == "$base" || $fp == "$pass" || $fp == "$blocked" ]]; then echo ALLOW; return 0; fi
  { [[ -n $base ]] && printf 'base=%s\n' "$base"; printf 'blocked=%s\n' "$fp"; } >"$sf.tmp" && mv "$sf.tmp" "$sf" || return 1
  ref=${pass:-$base}; n=""
  if [[ -n $ref ]] && git cat-file -e "$ref^{tree}" 2>/dev/null; then
    n=$(git diff --name-only "$ref" "$fp" 2>/dev/null | grep -c . || true)
  fi
  echo "BLOCK $n"
}

R=$(gate 2>"${TMPDIR:-/tmp}/harness-gate.$$")
rc=$?
if (( rc != 0 )) || [[ -z $R ]]; then
  mkdir -p "$G" 2>/dev/null && printf '%s %s %s exit=%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$V" "$E" "$rc" \
    "$(tr '\n' ' ' <"${TMPDIR:-/tmp}/harness-gate.$$" 2>/dev/null | cut -c1-300)" >>"$G/error.log" 2>/dev/null
  rm -f "${TMPDIR:-/tmp}/harness-gate.$$"; allow
fi
rm -f "${TMPDIR:-/tmp}/harness-gate.$$"
if [[ $V == agy && $E == start && -f $DIR/.harness/HARNESS.md ]]; then   # 리뷰어·작업자(HARNESS_ROLE)는 맨 앞에서 끝나 주입하지 않는다
  J=$(source "$DIR/scripts/lib.sh" >/dev/null 2>&1 && json_str "$(cat "$DIR/.harness/HARNESS.md")") && [[ -n $J ]] \
    && printf '{"injectSteps":[{"systemMessage":{"systemMessage":%s}}]}\n' "$J"
  exit 0
fi
[[ $R == BLOCK* ]] || allow
n=${R#BLOCK}; n=${n# }
MSG="마지막 check.sh 통과 이후 코드가 바뀌었다${n:+(${n}개 파일)} → scripts/check.sh를 실행한다. 실패를 고칠 수 없으면 그 내용을 사용자에게 알리고 끝낸다."
case $V in
  agy) printf '{"decision":"continue","reason":"%s"}\n' "$MSG" ;;
  *)   printf '{"decision":"block","reason":"%s"}\n' "$MSG" ;;
esac
exit 0
