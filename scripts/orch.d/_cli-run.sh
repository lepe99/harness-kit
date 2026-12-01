#!/usr/bin/env bash
# cli 어댑터 실행기 — orch.d/cli.sh의 orch_run이 백그라운드로 띄운다. 직접 부르지 않는다. (bash 3.2 호환)
#   _cli-run.sh <ID> <프롬프트 파일> <결과 파일> <작업 디렉터리> <stdout|lastmsg|claude-json|lastmsg-json|agy-json> -- <CLI 명령...>
# 프롬프트는 표준 입력으로 넘긴다. 최종 응답(stdout 또는 CLI가 쓴 last-message 파일)은 <결과 파일>.tmp에 받고,
# CLI가 0으로 끝나고 내용이 있고 "판정:" 줄이 있을 때만 <결과 파일>로 옮긴다
# (한도 초과·인증 오류 메시지를 0으로 내는 CLI가 있어도 결과로 오인하지 않게 — 그때는 "결과 없음"으로 끝나 RETRY=1로 재시도한다). 이 프로세스가 끝났다 = 옮기기까지 끝났다(orch_state 기준).
# agy-json: 프롬프트를 {"event":"user","message":{...}} 한 줄(NDJSON)로 감싸 표준 입력에 넘기고, result 이벤트의 response를 응답으로 쓴다
#   (status가 SUCCESS가 아니면 실패). agy는 허용 목록 밖 명령이 거부되면 빈 응답으로 끝나므로, 거부(denied_actions) 뒤 판정 줄이 없으면
#   같은 대화(--conversation <id>)로 "허용된 수단으로 끝까지 마쳐라"를 1회 다시 보낸다(실측: 재요청으로 완료).
# 사용량(v4.2.1, jq 필요): claude-json·lastmsg-json(codex --json)·agy-json이면 이벤트에서 턴 수·도구 호출 수·git diff 호출 수·토큰을 세어
#   .harness/metrics/reviewer-usage.jsonl에 한 줄 남긴다(실패해도 결과 처리에는 영향 없음, REVIEW_USAGE=0이면 남기지 않음).
#   input_total = 리뷰어가 처리한 입력 토큰 합계(캐시 포함)로 의미를 맞춘다: claude 입력+캐시 생성+캐시 읽기 / codex input_tokens(캐시 포함 값) / agy 입력+캐시 읽기.
#   claude-json에 result 이벤트가 없으면(CLI 출력 형식이 바뀐 경우) 표준 출력을 그대로 응답으로 쓴다.
#   lastmsg-json에서 최종 메시지 파일이 비면 이벤트의 마지막 agent_message를 응답으로 쓴다(--json이 그 파일을 막아도 리뷰는 돈다).
set -u
id=$1 pf=$2 out=$3 cwd=$4 how=$5
shift 5; [[ ${1:-} == -- ]] && shift
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
tmp="$out.tmp"; ev="$out.events"; evj="$out.events.json"; pin="$pf.ndjson"
# git 보호막: 리뷰어가 부를 수 있는 git 읽기 명령에도 쓰기·명령 실행 옵션이 있다.
#   --output=<경로>(diff·log·show: 아무 곳에나 파일 쓰기), grep의 -O<명령>·--open-files-in-pager=<명령>(명령 실행).
#   git은 긴 옵션의 고유 접두어(--op=…)와 짧은 옵션 묶음(-nO…)도 받으므로 접두어·묶음 단위로 막는다.
#   PATH 맨 앞에 이 래퍼를 둔다(리뷰어 CLI가 띄우는 셸은 PATH를 물려받는다 — 실측).
#   허용 목록은 "git …"으로 시작하는 명령만 통과시키므로 /usr/bin/git 직접 호출은 허용 목록에서 막힌다.
shim=""; real_git=$(command -v git || true)
if [[ -n $real_git ]] && shim=$(mktemp -d "${TMPDIR:-/tmp}/harness-gitshim.XXXXXX"); then
  { cat <<'SHIM'
#!/bin/sh
# harness git 보호막(읽기 전용 리뷰). orch.d/_cli-run.sh가 만든다
deny() { echo "harness: 리뷰어는 git $1을 쓸 수 없다(읽기 전용 리뷰)" >&2; exit 2; }
g=0; for a in "$@"; do [ "$a" = grep ] && g=1; done
for a in "$@"; do
  case $a in --out*) deny "--output(파일 쓰기)" ;; esac
  if [ $g = 1 ]; then
    case $a in
      --op*) deny "grep --open-files-in-pager(명령 실행)" ;;
      --*) ;;
      -*O*) deny "grep -O(명령 실행)" ;;
    esac
  fi
done
SHIM
    printf 'exec %s "$@"\n' "'$real_git'"; } >"$shim/git" && chmod 755 "$shim/git" && PATH="$shim:$PATH" && export PATH
fi
trap 'rm -f "$pf" "$pin" "$ev" "$evj"; [[ -z $shim ]] || rm -rf "$shim"' EXIT
trap 'echo "중지 신호 — 결과 없이 끝냄"; rm -f "$tmp"; exit 143' TERM INT
t0=$(date +%s)
provider=$(basename "$1")
echo "실행: $1 (cwd=$cwd, $how)"
rm -f "$tmp" "$ev" "$evj"
# events_json: 이벤트 파일에서 JSON 객체 줄만 남긴다(CLI가 경고 문구를 섞어도 jq -s가 통째로 실패하지 않게)
events_json() { jq -cR 'fromjson? | select(type == "object")' "$ev" >"$evj" 2>/dev/null || : >"$evj"; }
cd "$cwd" || { echo "작업 디렉터리로 이동 실패"; exit 1; }
case $how in
  lastmsg)      "$@" <"$pf"; rc=$? ;;                 # CLI가 ${tmp}에 최종 메시지를 쓴다. 진행 출력은 이 로그로
  lastmsg-json) "$@" <"$pf" >"$ev"; rc=$?             # 최종 메시지는 ${tmp}, 이벤트(JSONL)는 ${ev}
                if [[ ! -s $tmp ]]; then
                  events_json
                  jq -r -s '[.[] | select(.type == "item.completed" and .item.type? == "agent_message") | .item.text // empty] | last // empty' "$evj" >"$tmp" 2>/dev/null || : >"$tmp"
                fi ;;
  agy-json)     ( umask 077; jq -c -Rs '{event: "user", message: {role: "user", content: .}}' "$pf" >"$pin" ) || { echo "프롬프트 변환 실패"; exit 0; }
                "$@" <"$pin" >"$ev"; rc=$?
                events_json
                jq -r -s '[.[] | select(.event == "result")] | last | .result.response // empty' "$evj" >"$tmp" 2>/dev/null || : >"$tmp"
                # 명령 거부 뒤 판정 없이 끝났으면(agy는 거부되면 빈 응답으로 끝난다) 같은 대화로 1회만 다시 요청한다
                cid=$(jq -r -s '[.[] | select(.event == "result")] | last | .result.conversation_id // empty' "$evj" 2>/dev/null)
                denied=$(jq -r -s '[.[] | select(.event == "result")] | last | (.result.denied_actions // []) | length' "$evj" 2>/dev/null)
                if [[ -n $cid && ${denied:-0} -gt 0 ]] && ! grep -qE '^[[:space:]>*_-]*판정[[:space:]*_]*:' "$tmp" 2>/dev/null; then
                  echo "거부된 명령 ${denied}건 뒤 판정 없이 끝남 → 같은 대화($cid)로 1회 재요청"
                  ( umask 077; jq -c -n --arg t '직전 턴에서 허용되지 않은 명령이 거부됐다. 허용된 터미널 명령(git diff·git log·git show·grep·ls·cat·head·tail·wc)과 내장 도구(find_by_name·grep_search·list_dir·view_file)만 써서 작업을 끝까지 마치고, 처음 지시한 형식 그대로 결과 전체를 최종 응답으로 출력한다.' \
                      '{event: "user", message: {role: "user", content: $t}}' >"$pin" )
                  "$@" --conversation "$cid" <"$pin" >>"$ev"; rc=$?
                  events_json
                  jq -r -s '[.[] | select(.event == "result")] | last | .result.response // empty' "$evj" >"$tmp" 2>/dev/null || : >"$tmp"
                fi
                [[ $(jq -r -s '[.[] | select(.event == "result")] | last | .result.status // "NONE"' "$evj" 2>/dev/null) == SUCCESS ]] || rc=1 ;;
  claude-json)  "$@" <"$pf" >"$ev"; rc=$?             # 이벤트(JSONL)에서 result 이벤트의 응답을 꺼낸다
                events_json
                if jq -e -s 'any(.[]; .type == "result")' "$evj" >/dev/null 2>&1; then
                  jq -r -s '[.[] | select(.type == "result")] | last | .result // empty' "$evj" >"$tmp" 2>/dev/null || : >"$tmp"
                  [[ $(jq -r -s '[.[] | select(.type == "result")] | last | .is_error // false' "$evj" 2>/dev/null) == true ]] && rc=1
                else cp "$ev" "$tmp" 2>/dev/null; fi ;;   # 이벤트 형식이 아니면 일반 텍스트 응답으로 본다
  *)            "$@" <"$pf" >"$tmp"; rc=$? ;;
esac
sec=$(( $(date +%s) - t0 ))
VERDICT_RE='^[[:space:]>*_-]*판정[[:space:]*_]*:'   # review-status.sh와 같은 판정 줄 패턴
has_verdict=0; [[ -s $tmp ]] && grep -qE "$VERDICT_RE" "$tmp" && has_verdict=1
ok=false; (( rc == 0 && has_verdict )) && ok=true

# 사용량 기록: 이벤트 파일이 있을 때만(jq가 없거나 REVIEW_USAGE=0이면 cli.sh가 json 모드를 켜지 않는다. agy는 형식상 늘 json)
if [[ -s $ev && ${REVIEW_USAGE:-1} != 0 ]] && command -v jq >/dev/null; then
  [[ -f $evj ]] || events_json
  usage=$(jq -c -s --arg id "$id" --arg provider "$provider" --argjson ts "$(date +%s)" --argjson ok "$ok" --argjson sec "$sec" '
    def n: if type == "number" then . else 0 end;
    . as $e
    | if $provider == "claude" then
        ([$e[] | select(.type == "assistant") | (.message.content // [])[]? | select(.type? == "tool_use")]) as $tu
        | ([$e[] | select(.type == "result")] | last) as $r
        | {num_turns: ($r.num_turns // null), tool_calls: ($tu | length),
           diff_calls: ($tu | map(select(.name == "Bash" and ((.input.command // "") | test("git[[:space:]]+diff")))) | length),
           input_tokens: ($r.usage.input_tokens // null),
           cache_creation_input_tokens: ($r.usage.cache_creation_input_tokens // null),
           cache_read_input_tokens: ($r.usage.cache_read_input_tokens // null),
           output_tokens: ($r.usage.output_tokens // null), cost_usd: ($r.total_cost_usd // null)}
        | .input_total = (if $r.usage == null then null
                          else (.input_tokens | n) + (.cache_creation_input_tokens | n) + (.cache_read_input_tokens | n) end)
      elif $provider == "agy" then   # step_update(tool, 끝난 상태) · result.usage
        ([$e[] | select(.event == "step_update") | .step_update | select(.step_type == "tool" and .state != "ACTIVE")]
         | unique_by([.step_index, (.tool_info.parameters | tostring)])) as $tu   # 재요청 턴은 단계 번호가 겹칠 수 있다
        | ([$e[] | select(.event == "result") | .result]) as $rs
        | ($rs | last) as $r
        | {num_turns: (if ($rs | length) > 0 then ([$rs[] | .num_turns | n] | add) else null end), tool_calls: ($tu | length),
           diff_calls: ($tu | map(select(((.tool_info.parameters.CommandLine // "") | tostring | test("git[[:space:]]+diff")))) | length),
           input_tokens: (if $r.usage == null then null else ([$rs[] | .usage.input_tokens | n] | add) end), cache_creation_input_tokens: null,
           cache_read_input_tokens: (if $r.usage == null then null else ([$rs[] | .usage.cache_read_tokens | n] | add) end),
           output_tokens: (if $r.usage == null then null else ([$rs[] | (.usage.output_tokens | n) + (.usage.thinking_tokens | n)] | add) end),
           retries: ([($rs | length) - 1, 0] | max), cost_usd: null}   # result 이벤트가 없으면 0(음수 방지)
        | .input_total = (if $r.usage == null then null else (.input_tokens | n) + (.cache_read_input_tokens | n) end)
      else   # codex --json: item.completed(command_execution) · turn.completed.usage (input_tokens는 캐시 포함 값)
        ([$e[] | select(.type == "item.completed" and .item.type? == "command_execution") | .item]) as $cmd
        | ([$e[] | select(.type == "turn.completed")]) as $turns
        | {num_turns: (if ($turns | length) > 0 then ($turns | length) else null end), tool_calls: ($cmd | length),
           diff_calls: ($cmd | map(select(((.command // "") | tostring | test("git[[:space:]]+diff")))) | length),
           input_tokens: (if ($turns | length) > 0 then ([$turns[] | .usage.input_tokens | n] | add) else null end),
           cache_creation_input_tokens: null,
           cache_read_input_tokens: (if ($turns | length) > 0 then ([$turns[] | .usage.cached_input_tokens | n] | add) else null end),
           output_tokens: (if ($turns | length) > 0 then ([$turns[] | .usage.output_tokens | n] | add) else null end),
           cost_usd: null}
        | .input_total = .input_tokens
      end
    | {kind: "reviewer_usage", ts: $ts, id: $id, provider: $provider, ok: $ok, duration_s: $sec} + .' "$evj" 2>/dev/null) || usage=""
  if [[ -n $usage ]]; then
    mkdir -p "$ROOT/.harness/metrics" 2>/dev/null && printf '%s\n' "$usage" >>"$ROOT/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null
    echo "사용량: $usage"
  fi
  [[ $how == lastmsg-json ]] && { echo "--- 이벤트 ---"; cat "$ev"; }   # 예전처럼 진행 출력을 로그에 남긴다(디버깅용)
fi

if [[ $ok == true ]]; then
  mv "$tmp" "$out" && echo "완료: $out (${sec}초)"
else
  echo "실패: exit $rc, 응답 $( [[ -s $tmp ]] && echo 있음 || echo 없음 ), 판정 줄 $( (( has_verdict )) && echo 있음 || echo 없음 ) (${sec}초) — 결과 파일을 만들지 않음"
  if [[ -s $tmp ]]; then echo "--- 응답(디버깅용) ---"; cat "$tmp"; fi
  if [[ $how == agy-json && -s $ev ]]; then echo "--- 마지막 이벤트(디버깅용) ---"; tail -5 "$ev"; fi   # 거부된 도구·오류 상태 확인용
  rm -f "$tmp"
fi
exit 0
