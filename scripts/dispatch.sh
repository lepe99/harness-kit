#!/usr/bin/env bash
# 역할 슬롯(.harness/models.env)의 외부 에이전트를 백그라운드로 띄운다. 메인 세션은 기다리지 않는다.
#   scripts/dispatch.sh review <ID> <A..B 범위> ["참고 절"] [--auto]  커밋 범위 diff 리뷰 (ROLE_REVIEW)
#   scripts/dispatch.sh audit  <ID> [커밋]                           저장소 전체 감사 (ROLE_AUDIT)
#   scripts/dispatch.sh task   <ID> "<지시>" [--fast]                시나리오 생성·명세 감사표·문서 대조 (ROLE_TASK, --fast면 ROLE_FAST)
# 예) scripts/dispatch.sh review T03 HEAD~1..HEAD "AGENTS.md 4절, design.md 3.2"
# 결과: .harness/reviews/<ID>.md  → 확인은 scripts/review-status.sh
# 에이전트는 대상 커밋을 체크아웃한 별도 worktree에서 돈다. 메인의 미커밋 변경이 보이지 않고, 메인 작업 트리를 건드릴 수 없다.
# 슬롯 형식: "<provider>/<model>:<thinking>". 메인과 같은 벤더의 리뷰 슬롯은 ROLE_REVIEW_FALLBACK으로 바꾼다(교차 모델 검증).
# 환경변수: DRY_RUN=1(프롬프트만 출력), RETRY=1(미도착 작업 재실행), AUTO_ROUTE=1(=--auto, gate-commit.sh로 리뷰 강도 결정),
#          DISPATCH_THINKING(thinking 강제, 자동 조정 끔), DISPATCH_INLINE_MAX(diff 인라인 상한, 기본 300줄),
#          DISPATCH_INLINE_BYTES(인라인 바이트 상한, 기본 16384. lockfile·minified는 본문에서 뺌),
#          MODE_<provider>(권한 모드. 기본값은 scripts/orch.d/<ORCH_BACKEND>.sh 의 orch_mode).
# 의사결정 레이어(DECIDER_PROVIDER != none)가 켜져 있으면 review는 --auto가 아니어도 gate-commit.sh 판단을 기록만 한다(DRY_RUN 제외).
# .pending: ID<TAB>시작시각<TAB>worktree<TAB>agent ID<TAB>범위 SHA(review만)
# 오케스트레이터: ORCH_BACKEND(models.env, 기본 cli | paseo) — scripts/orch.sh 참고.
set -euo pipefail
shopt -u patsub_replacement 2>/dev/null || true   # bash 5.2+: 치환 값의 & 를 문자 그대로 둔다
source "$(dirname "$0")/lib.sh"
source "$ROOT/scripts/orch.sh"   # 오케스트레이터 디스패처: ORCH_BACKEND에 맞는 scripts/orch.d/<이름>.sh 를 읽는다
load_models

usage() { sed -n '2,5p' "$0" >&2; exit 2; }
# 플래그는 위치와 무관하게 뺀다
FAST=0; AUTO=${AUTO_ROUTE:-0}; args=()
for a in "$@"; do
  case $a in --fast) FAST=1 ;; --auto) AUTO=1 ;; *) args+=("$a") ;; esac
done
set -- ${args[@]+"${args[@]}"}
MODE=${1:-}; ID=${2:-}
[[ -n $MODE && -n $ID ]] || usage
[[ $ID =~ ^[A-Za-z0-9._-]+$ ]] || die "ID는 영문·숫자·._- 만: $ID"
OUT="$REVIEWS/$ID.md"
[[ -e $OUT || -e "$REVIEWS/done/$ID.md" ]] && die "$ID 결과가 이미 있음. 다른 ID(예: ${ID}2)를 쓴다"
if [[ -f $PENDING ]] && awk -F'\t' -v id="$ID" '$1==id{f=1} END{exit !f}' "$PENDING"; then
  [[ ${RETRY:-} == 1 ]] || die "$ID 는 이미 진행 중. 미도착이라 다시 띄우려면 RETRY=1"
fi

# slot_vendor <슬롯>: claude | codex | gemini | <provider>
slot_vendor() {
  local p=${1%%/*} m=${1#*/}
  case "$p" in claude|anthropic) echo claude; return ;; codex|openai) echo codex; return ;; gemini|google) echo gemini; return ;; esac
  case "$m" in *claude*) echo claude ;; *gpt*|*codex*) echo codex ;; *gemini*) echo gemini ;; *) echo "$p" ;; esac
}

RANGE=""; REFS="없음"; TASK=""; DIFF=""; RANGE_SHA=""
case $MODE in
  review) RANGE=${3:-}; [[ $RANGE == *..* ]] || die "review 범위는 A..B 형식 (예: HEAD~1..HEAD). 단일 커밋은 <커밋>~1..<커밋>"
          REFS=${4:-없음}; COMMIT=${RANGE##*..}; SLOT=${ROLE_REVIEW:-} ;;
  audit)  COMMIT=${3:-HEAD}; SLOT=${ROLE_AUDIT:-} ;;
  task)   TASK=${3:-}; [[ -n $TASK ]] || usage; COMMIT=HEAD; SLOT=${ROLE_TASK:-}
          (( FAST )) && SLOT=${ROLE_FAST:-$SLOT} ;;
  *) usage ;;
esac
[[ -n $COMMIT ]] || COMMIT=HEAD
[[ -n $SLOT ]] || die "역할 슬롯이 비어 있음 (.harness/models.env 확인)"

# 교차 모델 검증: 리뷰어가 메인과 같은 벤더면 대체 슬롯으로
if [[ $MODE == review && $(slot_vendor "$SLOT") == "$MAIN_VENDOR" ]]; then
  fb=${ROLE_REVIEW_FALLBACK:-}
  if [[ -n $fb && $(slot_vendor "$fb") != "$MAIN_VENDOR" ]]; then
    echo "알림: 메인($MAIN_VENDOR)과 같은 벤더라 리뷰어를 ROLE_REVIEW_FALLBACK으로 바꿈" >&2; SLOT=$fb
  else
    echo "경고: 리뷰어가 메인($MAIN_VENDOR)과 같은 벤더 — 교차 검증이 아님. models.local.env의 ROLE_REVIEW(_FALLBACK)를 바꿀 것" >&2
  fi
fi

# 슬롯 분해: provider/model[:thinking]. thinking은 마지막 / 뒤의 : 에서만 자른다
PROVIDER_MODEL=$SLOT; THINK=""
tail_part=${SLOT##*/}
if [[ $tail_part == *:* ]]; then THINK=${SLOT##*:}; PROVIDER_MODEL=${SLOT%:*}; fi
EXPLICIT_THINK=${DISPATCH_THINKING:-}
[[ -n $EXPLICIT_THINK ]] && THINK=$EXPLICIT_THINK
PROVIDER=${PROVIDER_MODEL%%/*}

SHA=$(git rev-parse --short "$COMMIT^{commit}") || die "커밋을 찾을 수 없음: $COMMIT"
if [[ $MODE == review ]]; then
  base=${RANGE%%..*}; base=${base%.}
  git rev-parse -q --verify "${base:-HEAD}^{commit}" >/dev/null || die "범위 시작 커밋을 찾을 수 없음: $RANGE"
  stat=$(git diff --stat "$RANGE")
  [[ -n $stat ]] || die "범위에 변경이 없음: $RANGE"

  # 자동 라우팅(옵션): 생략·강도·계약 참고 절
  if [[ $AUTO == 1 ]]; then
    if [[ ${DRY_RUN:-} == 1 ]]; then   # 미리보기: 외부 호출·기록 없이 규칙 결과만
      route=$(DECIDER_PROVIDER=none GATE_NO_LOG=1 "$ROOT/scripts/gate-commit.sh" "$RANGE") || die "gate-commit.sh 실패"
    else
      route=$(HARNESS_REVIEW_ID=$ID "$ROOT/scripts/gate-commit.sh" "$RANGE") || die "gate-commit.sh 실패"
    fi
    tier=$(printf '%s' "$route" | sed -nE 's/.*"review_tier"[[:space:]]*:[[:space:]]*"([a-z]+)".*/\1/p')
    reason=$(printf '%s' "$route" | sed -nE 's/.*"reason"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)".*/\1/p')
    case $tier in
      skip) echo "리뷰 생략($ID): $reason"; exit 0 ;;
      low|medium|high) [[ -n $EXPLICIT_THINK ]] || THINK=$tier ;;
      *) echo "경고: gate-commit 결과를 해석하지 못함 — 슬롯 기본값으로 리뷰" >&2 ;;
    esac
    if printf '%s' "$route" | grep -qE '"touches_contract"[[:space:]]*:[[:space:]]*true' && [[ $REFS != *"AGENTS.md 0절"* ]]; then
      if [[ $REFS == 없음 ]]; then REFS="AGENTS.md 0절"; else REFS="$REFS, AGENTS.md 0절"; fi
    fi
  elif [[ ${DRY_RUN:-} != 1 && $DECIDER_PROVIDER != none ]]; then
    # 섀도 기록용: 의사결정 레이어가 켜져 있으면 --auto가 아니어도 판단을 기록만 한다(결과는 쓰지 않고, 실패해도 계속)
    HARNESS_REVIEW_ID=$ID "$ROOT/scripts/gate-commit.sh" "$RANGE" >/dev/null 2>&1 || true
  fi
  RANGE_SHA="$(git rev-parse --short "${base:-HEAD}^{commit}")..$(git rev-parse --short "$COMMIT^{commit}")"

  changed=$(git diff --numstat "$RANGE" | awk '{ if ($1 != "-") a += $1; if ($2 != "-") d += $2 } END { print a + d + 0 }')
  # 작은 diff는 thinking을 낮춘다(명시 지정·자동 라우팅 결과가 없을 때만)
  if (( changed <= 40 )) && [[ -z $EXPLICIT_THINK && $AUTO != 1 ]]; then THINK=low; fi
  # 인라인 판단은 lockfile·minified를 뺀 본문 기준(줄 수 + 바이트). 뺀 파일은 stat에 남고 이름을 따로 알린다
  noise=$(comm -23 <(git diff --name-only "$RANGE" | sort) <(git diff --name-only "$RANGE" -- . "${DIFF_NOISE[@]}" | sort) | tr '\n' ' ')
  inl=$(git diff --numstat "$RANGE" -- . "${DIFF_NOISE[@]}" | awk '{ if ($1 != "-") a += $1; if ($2 != "-") d += $2 } END { print a + d + 0 }')
  note=""; [[ -z $noise ]] || note=$(printf '\n\n본문에서 뺀 파일(lockfile·minified, 필요하면 직접 본다): %s' "${noise% }")
  body=""
  (( inl <= ${DISPATCH_INLINE_MAX:-300} )) && body=$(git diff "$RANGE" -- . "${DIFF_NOISE[@]}")
  if [[ -n $body ]] && (( $(printf '%s' "$body" | wc -c) <= ${DISPATCH_INLINE_BYTES:-16384} )); then
    DIFF=$(printf '```\n%s\n```\n\n전체 diff (변경 %s줄, 이미 첨부했으므로 다시 실행하지 않아도 된다):\n```diff\n%s\n```%s' "$stat" "$inl" "$body" "$note")
  elif [[ -z $body && $inl -eq 0 ]]; then
    DIFF=$(printf '```\n%s\n```\n\n변경이 lockfile·minified 파일뿐이라 diff를 첨부하지 않았다.%s' "$stat" "$note")
  else
    DIFF=$(printf '```\n%s\n```\n\n변경이 커서(%s줄, 첨부 상한 %s줄·%sB) diff를 첨부하지 않았다. `git diff %s -- <파일>`로 파일별로 본다.%s' "$stat" "$inl" "${DISPATCH_INLINE_MAX:-300}" "${DISPATCH_INLINE_BYTES:-16384}" "$RANGE" "$note")
  fi
else
  RANGE=$SHA
fi


# 템플릿 치환. 자리표시자 검사는 알려진 토큰만 본다(지시문·diff에 {{foo}}가 있어도 된다)
TPL="$HARNESS/templates/$MODE.md"
[[ -f $TPL ]] || die "템플릿 없음: $TPL"
unknown=$(grep -oE '\{\{[A-Z_]+\}\}' "$TPL" | sort -u | grep -vxE '\{\{(ID|SHA|RANGE|OUT|REFS|TASK|DIFF)\}\}' || true)
[[ -z $unknown ]] || die "템플릿에 모르는 자리표시자: $unknown"
PROMPT=$(cat "$TPL")
PROMPT=${PROMPT//'{{ID}}'/$ID}
PROMPT=${PROMPT//'{{SHA}}'/$SHA}
PROMPT=${PROMPT//'{{RANGE}}'/$RANGE}
PROMPT=${PROMPT//'{{OUT}}'/$OUT}
PROMPT=${PROMPT//'{{REFS}}'/$REFS}   # 사용자 입력·diff는 마지막에 넣는다(그 안의 {{..}}가 다시 치환되지 않게)
PROMPT=${PROMPT//'{{TASK}}'/$TASK}
PROMPT=${PROMPT//'{{DIFF}}'/$DIFF}
# 안전망: 사용자 입력 넣기 전 단계의 자리표시자가 남았는지 (TASK·DIFF·REFS 안의 텍스트는 검사하지 않는다)
for t in ID SHA RANGE OUT; do
  [[ $TASK$DIFF$REFS == *"{{$t}}"* ]] && continue
  [[ $PROMPT != *"{{$t}}"* ]] || die "자리표시자 치환 실패: {{$t}}"
done

# 권한 모드: MODE_<provider> → 어댑터 기본값. 전체 권한(full-access·bypass)으로는 띄우지 않는다
mode_var="MODE_$(printf '%s' "$PROVIDER" | tr -c 'A-Za-z0-9_' '_')"
AGENT_MODE=${!mode_var:-$(orch_mode "$PROVIDER" || true)}
[[ -n $AGENT_MODE || ${DRY_RUN:-} == 1 ]] || die "$PROVIDER 의 $ORCH_NAME 모드를 모름 → models.local.env에 $mode_var=<모드> (전체 권한 모드 금지)"
case $AGENT_MODE in *[Ff]ull*|*[Bb]ypass*) die "$PROVIDER 모드 '$AGENT_MODE' 는 전체 권한 — 쓰지 않는다" ;; esac

if [[ ${DRY_RUN:-} == 1 ]]; then
  echo "# slot=$PROVIDER_MODEL thinking=${THINK:-기본} mode=${AGENT_MODE:-?} main=$MAIN_VENDOR" >&2
  printf '%s\n' "$PROMPT"; exit 0
fi
orch_available || die "$ORCH_NAME 없음 — 외부 에이전트를 띄울 수 없다"

WT="${TMPDIR:-/tmp}/harness-wt/$(repo_name)/$ID"
if [[ -d $WT ]]; then git worktree remove --force "$WT" 2>/dev/null || { rm -rf "$WT"; git worktree prune; }; fi
mkdir -p "$(dirname "$WT")" "$REVIEWS/done"
git worktree add --detach -q "$WT" "$SHA"

AGENT=$(orch_run "$ID $MODE ($PROVIDER_MODEL)" "$PROVIDER_MODEL" "$AGENT_MODE" "$THINK" "$WT" "harness=$ID" "$PROMPT" "$OUT") \
  || { git worktree remove --force "$WT"; die "$ORCH_NAME 실행 실패"; }
[[ -n $AGENT ]] || { git worktree remove --force "$WT"; die "$ORCH_NAME 가 agent ID를 돌려주지 않음"; }

if [[ -f $PENDING ]]; then awk -F'\t' -v id="$ID" '$1!=id' "$PENDING" >"$PENDING.tmp" && mv "$PENDING.tmp" "$PENDING"; fi
printf '%s\t%s\t%s\t%s\t%s\n' "$ID" "$(date +%s)" "$WT" "$AGENT" "$RANGE_SHA" >>"$PENDING"
a_disp=$AGENT; [[ $a_disp == *:* ]] || a_disp=${a_disp:0:7}   # paseo UUID만 줄인다. cli:<ID>:<PID>는 그대로
echo "$MODE 시작: $ID ($RANGE, $PROVIDER_MODEL, thinking=${THINK:-기본}, agent $a_disp) → .harness/reviews/$ID.md"
