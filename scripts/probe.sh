#!/usr/bin/env bash
# 외부 시스템 실측: 구현 전에 "라이브러리가 실제로 보낼 요청 형태"가 통하는지 조합별로 확인한다.
# 결과는 AGENTS.md 3절 표에 옮긴다. 아래는 OpenAI 호환 Chat Completions 엔드포인트 예시이며, 대상에 맞게 probe 줄만 바꾼다.
#   사용법: PROBE_BASE_URL=https://<게이트웨이> KEY_NAME=<시크릿 키 이름> scripts/probe.sh <모델명>
#   예)     PROBE_BASE_URL=https://api.example.com KEY_NAME=API_KEY scripts/probe.sh my-model
# 키는 시크릿 파일(scripts/lib.sh secret_file)에서 읽어 curl 설정으로 stdin에 넘긴다(명령줄 인자에 남지 않음). 키를 출력하지 않는다.
set -uo pipefail
source "$(dirname "$0")/lib.sh"
usage() { sed -n '4,5p' "$0" >&2; exit 2; }
KEY_NAME=${KEY_NAME:-}; BASE=${PROBE_BASE_URL:-}; MODEL=${1:-}
[[ -n $KEY_NAME && -n $BASE && -n $MODEL ]] || { echo "PROBE_BASE_URL·KEY_NAME 환경변수와 모델명 인자가 필요하다" >&2; usage; }
[[ $KEY_NAME =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || die "KEY_NAME 형식이 잘못됨: $KEY_NAME"
BASE=${BASE%/}
KEY=${!KEY_NAME:-$(env_get "$KEY_NAME")}
[[ -n $KEY ]] || die "시크릿 파일에 $KEY_NAME 이 없습니다 ($(secret_file))"
URL="$BASE/v1/chat/completions"

probe() { # probe <이름> <JSON 본문>
  local out code body
  out=$(printf 'header = "Authorization: Bearer %s"\n' "$KEY" \
    | curl -s -m 60 -K - -w '\n%{http_code}' "$URL" -H 'Content-Type: application/json' -d "$2")
  code=$(tail -1 <<<"$out"); body=$(sed '$d' <<<"$out")
  echo "== $1 -> HTTP $code"
  if [[ $code == 200 ]]; then
    jq -c '{model, finish: .choices[0].finish_reason, content: (.choices[0].message.content // "" | .[0:120]),
            tool_calls: [.choices[0].message.tool_calls[]? | {name: .function.name, args: .function.arguments}],
            usage: .usage | {prompt_tokens, completion_tokens}}' <<<"$body" 2>/dev/null || head -c 300 <<<"$body"
  else
    head -c 400 <<<"$body"; echo
  fi
}

TOOL='{"type":"function","function":{"name":"getWeather","description":"좌표의 날씨를 조회한다","parameters":{"type":"object","properties":{"latitude":{"type":"number"},"longitude":{"type":"number"}},"required":["latitude","longitude"]}}}'
MSG='[{"role":"user","content":"안녕? 한 문장으로 인사해줘."}]'
WMSG='[{"role":"user","content":"부산 해운대(위도 35.1587, 경도 129.1604) 날씨 알려줘"}]'

# 게이트웨이·추론 모델에서 흔한 함정 예: temperature≠1 거부, max_tokens 거부(max_completion_tokens만 허용), tools와 reasoning_effort 조합 제한
probe "기본"                          "{\"model\":\"$MODEL\",\"messages\":$MSG}"
probe "temperature=0.7 (라이브러리 기본값)" "{\"model\":\"$MODEL\",\"messages\":$MSG,\"temperature\":0.7}"
probe "max_tokens"                    "{\"model\":\"$MODEL\",\"messages\":$MSG,\"max_tokens\":200}"
probe "max_completion_tokens"         "{\"model\":\"$MODEL\",\"messages\":$MSG,\"max_completion_tokens\":200}"
probe "tools"                         "{\"model\":\"$MODEL\",\"messages\":$WMSG,\"tools\":[$TOOL]}"
probe "tools + reasoning_effort=none" "{\"model\":\"$MODEL\",\"messages\":$WMSG,\"tools\":[$TOOL],\"reasoning_effort\":\"none\"}"
probe "tools + reasoning_effort=low"  "{\"model\":\"$MODEL\",\"messages\":$WMSG,\"tools\":[$TOOL],\"reasoning_effort\":\"low\"}"
probe "response_format json_object"   "{\"model\":\"$MODEL\",\"messages\":[{\"role\":\"user\",\"content\":\"{\\\"ok\\\":true} 형태의 JSON만 출력\"}],\"response_format\":{\"type\":\"json_object\"}}"
# tool 결과를 돌려준 뒤 최종 답변 (라이브러리 tool-calling 두 번째 왕복과 같은 형태)
probe "tool 결과 왕복" "{\"model\":\"$MODEL\",\"reasoning_effort\":\"none\",\"tools\":[$TOOL],\"messages\":[{\"role\":\"user\",\"content\":\"해운대 날씨\"},{\"role\":\"assistant\",\"content\":null,\"tool_calls\":[{\"id\":\"call_1\",\"type\":\"function\",\"function\":{\"name\":\"getWeather\",\"arguments\":\"{\\\"latitude\\\":35.1587,\\\"longitude\\\":129.1604}\"}}]},{\"role\":\"tool\",\"tool_call_id\":\"call_1\",\"content\":\"{\\\"weather\\\":\\\"맑음\\\",\\\"max\\\":14}\"}]}"
