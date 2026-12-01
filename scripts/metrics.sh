#!/usr/bin/env bash
# 의사결정 레이어 관측 리포트(읽기 전용): 섀도 기록을 보고 enforce로 바꿔도 되는지 판단한다.
#   scripts/metrics.sh [--model <버전 ID>] [--share]   기본은 가장 최근에 답한 모델 버전
#     --share  공유용 요약: 환경 한 줄(OS·bash·키트 버전·오케스트레이터·의사결정 레이어) + 리뷰 ID를 뺀 리포트를 ```text 블록으로 감싼다.
#              저장소 이름·경로·커밋 SHA·리뷰 ID·시크릿은 나오지 않는다. 읽기 전용·네트워크 없음. 이슈 템플릿 "실측 지표 공유"에 붙인다
#   2~5절은 그 모델 + 그 모델 기록의 가장 최근 질문 버전(gate-questions.json의 version, 기록의 questions_version — 없으면 1) 데이터만 본다.
# 입력: .harness/metrics/decisions.jsonl(gate-commit.sh·review-status.sh) + reviews.jsonl(review-status.sh --done). 리뷰 ID로 연결한다.
# 출력: ① 호출 현황(폴백 사유·지연·토큰) ② 규칙과 Jev 판단 차이 ③ 하향 안전성(하향 제안 커밋의 BLOCKER·MAJOR)
#       ④ 승격 효과 ⑤ 질문별 애매(unsure) 비율. 리뷰어 쪽 절감 토큰은 추정하지 않는다(건수만).
#       ⑥ 슬롯·첨부 방식(full·selective·none)별 리뷰어 사용량: dispatch.jsonl(dispatch.sh) + reviewer-usage.jsonl(cli 어댑터·paseo, jq 있을 때)
#          — 턴·도구 호출·git diff 호출·토큰. 의사결정 레이어를 쓰지 않아도(DECIDER_PROVIDER=none) 나온다.
# jq가 필요하다. 기록이 없으면 안내만 하고 정상 종료한다.
set -uo pipefail
source "$(dirname "$0")/lib.sh"

WANT=""; SHARE=0
while (( $# )); do
  case $1 in
    --model) WANT=${2:-}; [[ -n $WANT ]] || die "--model <버전 ID>"; shift ;;
    --share) SHARE=1 ;;
    *) sed -n '2,5p' "$0" >&2; exit 2 ;;
  esac
  shift
done
command -v jq >/dev/null || die "jq 없음 — metrics.sh는 jq가 필요하다"
if (( SHARE )); then
  # 리포트 본문은 같은 스크립트를 --share 없이 다시 돌려 얻고, 3절 끝의 리뷰 ID 목록(" — <ID, ...>")만 지운다
  load_models
  bv=${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}
  echo '```text'
  echo "환경: $(uname -s) · bash $bv · kit=$(kit_version) · orch=$ORCH_BACKEND · decider=$DECIDER_PROVIDER/${DECIDER_MODE:-shadow}"
  if [[ -n $WANT ]]; then "$BASH" "$0" --model "$WANT"; else "$BASH" "$0"; fi | sed -E '/^3\. 하향 안전성/ s/ — .*$//'
  rc=${PIPESTATUS[0]}
  echo '```'
  exit "$rc"
fi
DEC="$HARNESS/metrics/decisions.jsonl"; REV="$HARNESS/metrics/reviews.jsonl"
DISP="$HARNESS/metrics/dispatch.jsonl"; USE="$HARNESS/metrics/reviewer-usage.jsonl"
[[ -s $DEC || -s $DISP ]] || { echo "기록 없음: .harness/metrics/ — dispatch.sh review가 기록을 남긴다(1~5절은 의사결정 레이어를 켰을 때)"; exit 0; }

lines() { [[ -f $1 ]] && jq -cR 'fromjson? | select(type == "object")' "$1" 2>/dev/null; return 0; }
if [[ ! -s $DEC ]]; then echo "의사결정 레이어 기록 없음(DECIDER_PROVIDER=none) — 1~5절 생략"
else
jq -rn --slurpfile d <(lines "$DEC") --slurpfile r <(lines "$REV") \
   --slurpfile q <(cat "$ROOT/scripts/gate-questions.json" 2>/dev/null || echo '{"questions":[]}') --arg want "$WANT" '
  def pct(a; b): if b == 0 then "-" else "\((a * 1000 / b | floor) / 10)%" end;
  def pick(xs; p): if (xs | length) == 0 then "-"   # nearest-rank 백분위
    else (xs | sort | .[([((length * p) | -(-. | floor)) - 1, 0] | max)] | tostring) + "ms" end;
  ($d | map(select((.kind // "commit_review_routing") == "commit_review_routing"))) as $rows
  | ($rows | map(select(.provider != null and .provider != "none"))) as $ext
  | ($ext | map(select(.model != null)) | sort_by(.ts)) as $withm
  | ($withm | map(.model) | reduce .[] as $m ([]; if index([$m]) then . else . + [$m] end)) as $models
  | (if $want != "" then $want elif ($withm | length) > 0 then $withm[-1].model else null end) as $cur
  | ($withm | map(select(.model == $cur))) as $wcur   # 질문 버전은 보고 있는 모델의 기록 안에서 고른다(--model로 옛 모델을 볼 때)
  | ($wcur | map(.questions_version // 1) | reduce .[] as $v ([]; if index([$v]) then . else . + [$v] end)) as $qvs
  | (if ($wcur | length) > 0 then ($wcur[-1].questions_version // 1) else 1 end) as $curq
  | (reduce $r[] as $x ({}; . + {($x.id): $x})) as $rev
  | ($ext | map(select(.model == $cur and .fallback == false and (.questions_version // 1) == $curq))) as $c
  | (reduce $c[] as $x ({}; if $x.id != null then . + {($x.id): $x} else . end) | [.[]]) as $byid
  | [ "의사결정 레이어 리포트 (모델: \($cur // "없음"), 질문 버전: \($curq))",
      (if ($models | length) > 1 then
         ($withm | map(select(.model == $models[-1]))[0].ts | todate[0:10]) as $since
         | "!! 모델 버전 변경 감지: \($models | join(" → ")) (\($since)부터 \($models[-1])) — enforce 판단은 현재 버전 데이터로"
       else empty end),
      (if ($qvs | length) > 1 then
         ($wcur | map(select((.questions_version // 1) == $curq))[0].ts | todate[0:10]) as $since
         | "!! 질문 버전 변경 감지: \($qvs | map(tostring) | join(" → ")) (\($since)부터 \($curq)) — 2~5절은 현재 질문 버전 데이터로"
       else empty end),
      "",
      "1. 호출 현황 (외부 판단을 시도한 기록 \($ext | length)건, 규칙만 \(($rows | length) - ($ext | length))건)",
      "   mode: " + ([$ext | group_by(.mode)[] | "\(.[0].mode)=\(length)"] | join(" ")),
      "   폴백: \($ext | map(select(.fallback == true)) | length)건 (\(pct($ext | map(select(.fallback == true)) | length; $ext | length)))"
        + (if ($ext | map(select(.fallback == true)) | length) > 0 then
             " — " + ([$ext | map(select(.fallback == true)) | group_by(.reason)[] | "\(.[0].reason)=\(length)"] | join(" "))
           else "" end),
      "   지연: p50 \(pick($ext | map(select(.fallback == false) | .latency_ms // empty); 0.5)) / p95 \(pick($ext | map(select(.fallback == false) | .latency_ms // empty); 0.95))",
      "   입력 토큰 누적: \([$ext[] | .usage.input_tokens? // 0] | add // 0)",
      "",
      "2. 규칙과 Jev 판단 차이 (\($cur // "-"), 성공 \($c | length)건)",
      "   불일치 \($c | map(select(.disagree == true)) | length)건: 상향 \($c | map(select(.tier_direction == "up")) | length) / 하향 \($c | map(select(.tier_direction == "down")) | length) / 스모크 생략 \($c | map(select(.smoke_skip == true)) | length)",
      "",
      ( ($byid | map(select(.tier_direction == "down"))) as $down
        | ($down | map(select($rev[.id] != null))) as $dr
        | ($dr | map(select(($rev[.id].blocker_n + $rev[.id].major_n) > 0))) as $miss
        | "3. 하향 안전성: 하향 제안 \($down | length)건 중 리뷰 완료 \($dr | length)건, BLOCKER·MAJOR 발생 \($miss | length)건"
          + (if ($miss | length) > 0 then " — " + ($miss | map(.id) | join(", ")) else "" end) ),
      ( ($byid | map(select($rev[.id] != null))) as $all
        | ($all | map(select(.tier_direction == "up"))) as $up
        | def hit: map(select(($rev[.id].blocker_n + $rev[.id].major_n) > 0)) | length;
        "4. 승격 효과: 상향 제안 커밋의 BLOCKER·MAJOR 비율 \(pct($up | hit; $up | length)) (\($up | length)건) / 리뷰 완료 전체 \(pct($all | hit; $all | length)) (\($all | length)건)" ),
      "",
      "5. 질문별 애매(unsure) 비율 — 높으면 질문을 쪼갤 후보",
      ( $q[0].questions[] | . as $qq
        | ($c | map(.signals[$qq.id]?)) as $ps
        | ($ps | map(select(. == null or (. > ($qq.false_max // 0.3) and . < ($qq.true_min // 0.7)))) | length) as $u
        | "   \($qq.id): \(pct($u; $ps | length)) (\($u)/\($ps | length))" ),
      "",
      "참고: 리뷰어 쪽 절감 토큰은 추정하지 않는다(하향·생략 건수만). enforce 전환 기준은 README \"의사결정 레이어\"."
    ] | .[]'
fi

# 6절: 슬롯(리뷰어)·첨부 방식별 리뷰어 사용량 (같은 ID는 마지막 기록, 사용량은 결과가 도착한(ok) 마지막 기록)
#   리뷰어마다 토큰 체계·시스템 프롬프트 크기가 달라 슬롯이 다른 리뷰끼리는 평균을 내지 않는다.
[[ -s $DISP ]] || exit 0
echo
jq -rn --slurpfile d <(lines "$DISP") --slurpfile u <(lines "$USE") --slurpfile r <(lines "$REV") '
  def pct(a; b): if b == 0 then "-" else "\((a * 1000 / b | floor) / 10)%" end;
  def avg(xs): if (xs | length) == 0 then "-" else ((xs | add) / (xs | length) * 10 | floor) / 10 | tostring end;
  (reduce $u[] as $x ({}; if $x.ok == true then . + {($x.id): $x} else . end)) as $use
  | (reduce $r[] as $x ({}; . + {($x.id): $x})) as $rev
  | (reduce $d[] as $x ({}; . + {($x.id): $x}) | [.[]]) as $disp
  | [ "6. 슬롯·첨부 방식별 리뷰어 사용량 (리뷰 \($disp | length)건, 사용량 기록 \([$disp[] | select($use[.id] != null)] | length)건, 리뷰 완료 \([$disp[] | select($rev[.id] != null)] | length)건)",
      "   예산: " + ([$disp | group_by(.budget)[] | "\(.[0].budget)B=\(length)건"] | join(" ")),
      ( $disp | group_by(.slot)[] | . as $sg
        | "   [\($sg[0].slot)]",
          ( $sg | group_by(.inline)[] | . as $g
            | ($g | map($use[.id] // empty)) as $us
            | ($g | map($rev[.id] // empty)) as $rs
            | "     \($g[0].inline): \($g | length)건 · 첨부 평균 \(avg($g | map(.attached_bytes)))B · 미첨부 평균 \(avg($g | map(.unlisted_n)))개"
              + " | 리뷰어(\($us | length)건): 턴 \(avg($us | map(.num_turns // empty))) · 도구 \(avg($us | map(.tool_calls // empty))) · git diff \(avg($us | map(.diff_calls // empty)))"
              + " · 입력 토큰 \(avg($us | map(.input_total // empty))) · 출력 \(avg($us | map(.output_tokens // empty)))"
              + " | BLOCKER·MAJOR 있는 리뷰 \(pct($rs | map(select((.blocker_n + .major_n) > 0)) | length; $rs | length))" ) ),
      ( [$disp | group_by(.slot)[] | select(all(.[]; $use[.id] == null)) | "\(.[0].slot)(\(length)건)"] as $none
        | if ($none | length) > 0 then "   사용량 기록 없음: \($none | join(", ")) — jq 없음·REVIEW_USAGE=0·결과 미도착이거나 기록을 지원하지 않는 리뷰어" else empty end ),
      "   참고: 입력 토큰 = 리뷰어가 처리한 입력 합계(캐시 포함). paseo 리뷰어는 토큰 합계를 주지 않아 \"-\"(도구·git diff 수만)."
    ] | .[]'
