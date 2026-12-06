#!/usr/bin/env bash
# 역할 슬롯(.harness/models.env)의 외부 에이전트를 백그라운드로 띄운다. 메인 세션은 기다리지 않는다.
#   scripts/dispatch.sh review <ID> <A..B 범위> ["참고 절"]          커밋 범위 diff 리뷰 (ROLE_REVIEW)
#   scripts/dispatch.sh audit  <ID> [커밋]                           저장소 전체 감사 (ROLE_AUDIT)
#   scripts/dispatch.sh task   <ID> "<지시>" [--fast]                시나리오 생성·명세 감사표·문서 대조 (ROLE_TASK, --fast면 ROLE_FAST)
# 예) scripts/dispatch.sh review T03 HEAD~1..HEAD "AGENTS.md 4절, design.md 3.2"
# 결과: .harness/reviews/<ID>.md  → 확인은 scripts/review-status.sh
# 에이전트는 대상 커밋을 체크아웃한 별도 worktree에서 돈다. 메인의 미커밋 변경이 보이지 않고, 메인 작업 트리를 건드릴 수 없다.
# 슬롯 형식: "<provider>/<model>:<thinking>". 메인과 같은 벤더의 리뷰 슬롯은 ROLE_REVIEW_FALLBACK으로 바꾼다(교차 모델 검증).
# 환경변수: DRY_RUN=1(프롬프트만 출력), RETRY=1(미도착 작업 재실행),
#          DISPATCH_INLINE_MAX(diff 인라인 상한, 기본 300줄),
#          DISPATCH_INLINE_BYTES(인라인 바이트 상한, 기본 32768 ≈ 8~10K 토큰. 넘는 diff는 핵심 파일만 이 안에 골라 넣는다. lockfile·minified는 본문에서 뺌),
#          MODE_<provider>(권한 모드. 기본값은 scripts/orch.d/<ORCH_BACKEND>.sh 의 orch_mode).
# experimental(키트 experimental/README.md): --auto·AUTO_ROUTE=1(gate-commit.sh로 리뷰 강도 결정), 의사결정 레이어 섀도 기록.
#   scripts/gate-commit.sh를 프로젝트에 복사했을 때만 동작한다.
# .pending: ID<TAB>시작시각<TAB>worktree<TAB>agent ID<TAB>범위 SHA(review만)
# 계측(v4.2.1): review를 띄우면 첨부 방식(full·selective·none·noise)·첨부 파일 수·바이트·미첨부 수·프롬프트 크기를
#   .harness/metrics/dispatch.jsonl에 한 줄 남긴다(DRY_RUN 제외, jq 불필요). 리뷰어 사용량(orch.d/_cli-run.sh)과 함께 experimental metrics.sh가 본다.
# 오케스트레이터: ORCH_BACKEND(models.env, 기본 cli) — scripts/orch.sh 참고.
set -euo pipefail
shopt -u patsub_replacement 2>/dev/null || true   # bash 5.2+: 치환 값의 & 를 문자 그대로 둔다
source "$(dirname "$0")/lib.sh"
source "$ROOT/scripts/orch.sh"   # 오케스트레이터 디스패처: ORCH_BACKEND에 맞는 scripts/orch.d/<이름>.sh 를 읽는다
load_models

usage() { sed -n '2,5p' "$0" >&2; exit 2; }
# die_guide: 설정·실행 환경 문제로 띄우지 못할 때(입력 형식 오류가 아님) 문제 해결 가이드 경로를 함께 알린다
die_guide() { echo "오류: $*" >&2; echo "  문제 해결 가이드: .harness/TROUBLESHOOTING.md" >&2; exit 1; }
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

# slot_vendor는 lib.sh에 있다(doctor.sh와 같은 규칙)

# select_inline: 첨부 상한을 넘는 review diff에서 핵심 파일 diff만 골라 DISPATCH_INLINE_BYTES 안에 넣은 문단을 출력한다.
#   분류(테스트·문서를 PRIV_RE보다 먼저 판정 — TokenServiceTest가 1순위로 끼지 않게):
#     제외 = 문서·CI·스냅샷·바이너리 / 1순위 = PRIV_RE·CONTRACT_RE / 2순위 = 나머지 소스 / 3순위 = 테스트(예산이 남을 때만)
#   같은 순위 안에서는 경로순, 예산에 안 맞는 파일은 건너뛰고 다음 파일을 넣는다(first-fit).
#   미첨부 파일은 (+추가 / -삭제)와 함께 나열한다: 삭제가 많은 테스트 → 소스 → 나머지 테스트 → 제외 파일, 최대 DISPATCH_UNLISTED_MAX(40)개.
#   diff는 이름 변경 감지를 끄고(--no-renames) 한 번만 만든 뒤 파일별로 나눈다. 한 파일도 못 넣으면 아무것도 출력하지 않는다.
#   lockfile·minified(DIFF_NOISE)는 여기서 다루지 않는다(호출자의 note가 알린다).
select_inline() {
  local d budget=${DISPATCH_INLINE_BYTES:-32768} lmax=${DISPATCH_UNLISTED_MAX:-40} tab=$'\t' meta total m used k body list
  [[ $budget =~ ^[0-9]+$ && $lmax =~ ^[0-9]+$ ]] || return 1
  d=$(mktemp -d "${TMPDIR:-/tmp}/dispatch.XXXXXX") || return 1
  if ! git -c core.quotePath=false diff --no-renames --numstat "$RANGE" -- . "${DIFF_NOISE[@]}" >"$d/num" \
     || ! git -c core.quotePath=false diff --no-renames "$RANGE" -- . "${DIFF_NOISE[@]}" >"$d/diff"; then
    rm -rf "$d"; return 1
  fi
  cut -f3- "$d/num" >"$d/paths"
  grep -E "$DOC_RE|$CI_PATH_RE|\\.snap\$" "$d/paths" >"$d/x" || true
  grep -E "$TEST_PATH_RE" "$d/paths" >"$d/t" || true
  grep -E "$PRIV_RE|$CONTRACT_RE" "$d/paths" >"$d/p" || true
  # 파일별 diff 조각 크기(바이트). "diff --git a/X b/X"에서 X를 길이로 잘라 낸다(공백이 든 경로 포함, 따옴표로 감싼 경로는 건너뜀)
  LC_ALL=C awk '
    /^diff --git / {   # 파일 경계마다 상태를 먼저 비운다(따옴표로 감싼 경로 "a/..."는 이름을 못 읽어도 앞 파일에 붙지 않게)
      cur = ""; r = ""
      if (substr($0, 1, 13) == "diff --git a/") r = substr($0, 14)
      n = length(r)
      if (n % 2 == 1) { l = (n - 3) / 2; p = substr(r, 1, l); if (substr(r, l + 1, 3) == " b/" && substr(r, l + 4) == p) cur = p }
    }
    cur != "" { sz[cur] += length($0) + 1 }
    END { for (p in sz) printf "%s\t%d\n", p, sz[p] }' "$d/diff" >"$d/sizes"
  # 분류·선택 계획: M(전체·첨부 수·사용 바이트) / S(첨부 경로) / U(그룹·정렬 키·순번·추가·삭제·경로)
  LC_ALL=C awk -v budget="$budget" '
    FILENAME == ARGV[1] { X[$0] = 1; next }
    FILENAME == ARGV[2] { T[$0] = 1; next }
    FILENAME == ARGV[3] { P[$0] = 1; next }
    FILENAME == ARGV[4] { i = index($0, "\t"); S[substr($0, 1, i - 1)] = substr($0, i + 1) + 0; next }
    {
      i = index($0, "\t"); a = substr($0, 1, i - 1); rest = substr($0, i + 1)
      j = index(rest, "\t"); dl = substr(rest, 1, j - 1); path = substr(rest, j + 1)
      N++
      if (a == "-" || (path in X)) c = 4; else if (path in T) c = 3; else if (path in P) c = 1; else c = 2
      cnt[c]++; L[c, cnt[c]] = path; A[path] = a; D[path] = dl
    }
    END {
      for (c = 1; c <= 3; c++) for (i = 1; i <= cnt[c]; i++) {
        p = L[c, i]
        if ((p in S) && S[p] > 0 && used + S[p] <= budget) { used += S[p]; sel[p] = 1; m++ }
      }
      printf "M\t%d\t%d\t%d\n", N, m, used
      for (c = 1; c <= 4; c++) for (i = 1; i <= cnt[c]; i++) {
        p = L[c, i]
        if (p in sel) { printf "S\t%s\n", p; continue }
        if (c == 3) g = (D[p] + 0 > A[p] + 0) ? 1 : 3; else if (c == 4) g = 4; else g = 2
        printf "U\t%d\t%d\t%d\t%s\t%s\t%s\n", g, (g == 1 ? D[p] : 0), ++k, A[p], D[p], p
      }
    }' "$d/x" "$d/t" "$d/p" "$d/sizes" "$d/num" >"$d/plan"   # 빈 파일도 순서가 밀리지 않게 FILENAME으로 구분한다
  meta=$(awk -F'\t' '$1 == "M" { print $2, $3, $4 }' "$d/plan")
  read -r total m used <<<"$meta"
  if [[ -z ${m:-} || $m -eq 0 ]]; then rm -rf "$d"; return 0; fi
  awk -F'\t' '$1 == "S" { print substr($0, 3) }' "$d/plan" >"$d/sel"
  body=$(LC_ALL=C awk '
    FILENAME == ARGV[1] { want[$0] = 1; next }
    /^diff --git / {   # 파일 경계마다 상태를 먼저 비운다(따옴표로 감싼 경로 "a/..."는 이름을 못 읽어도 앞 파일에 붙지 않게)
      cur = ""; r = ""
      if (substr($0, 1, 13) == "diff --git a/") r = substr($0, 14)
      n = length(r)
      if (n % 2 == 1) { l = (n - 3) / 2; p = substr(r, 1, l); if (substr(r, l + 1, 3) == " b/" && substr(r, l + 4) == p) cur = p }
      on = (cur != "" && (cur in want))
    }
    on' "$d/sel" "$d/diff")
  awk -F'\t' '$1 == "U"' "$d/plan" | LC_ALL=C sort -t "$tab" -k2,2n -k3,3nr -k4,4n >"$d/unlisted"
  k=$(awk 'END { print NR }' "$d/unlisted")
  [[ -z ${SEL_META:-} ]] || printf '%s %s %s %s\n' "$total" "$m" "$used" "$k" >"$SEL_META"   # 계측용: 전체·첨부 파일 수·바이트·미첨부 수
  list=$(awk -F'\t' -v max="$lmax" '
    NR <= max { if ($5 == "-") printf "- `%s` (바이너리)\n", $7; else printf "- `%s` (+%s / -%s)\n", $7, $5, $6 }
    END { if (NR > max) printf "- … 외 %d개 (위 --stat 참고)\n", NR - max }' "$d/unlisted")
  rm -rf "$d"
  printf '핵심 파일 선별 diff (전체 %s개 파일 중 %s개 첨부, %sB / 상한 %sB. 첨부한 파일은 다시 실행하지 않아도 된다):\n```diff\n%s\n```' \
    "$total" "$m" "$used" "$budget" "$body"
  if (( k > 0 )); then
    printf '\n\n아래 미첨부 파일(%s개)은 본문에 없다. **직접 `git diff %s -- <파일>`로 확인할 것** (특히 테스트 삭제·약화 여부):\n%s' "$k" "$RANGE" "$list"
  fi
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
[[ -n $SLOT ]] || die_guide "역할 슬롯이 비어 있음 (.harness/models.env 확인)"

# 교차 모델 검증: 리뷰어가 메인과 같은 벤더면 대체 슬롯으로(대체 CLI가 없으면 같은 벤더로 — lib.sh effective_review_slot)
if [[ $MODE == review ]]; then
  eff=$(effective_review_slot "$MAIN_VENDOR" "$SLOT" "${ROLE_REVIEW_FALLBACK:-}" "$ORCH_BACKEND")
  if [[ $eff != "$SLOT" ]]; then echo "알림: 메인($MAIN_VENDOR)과 같은 벤더라 리뷰어를 ROLE_REVIEW_FALLBACK으로 바꿈" >&2; SLOT=$eff
  elif [[ $(slot_vendor "$SLOT") == "$MAIN_VENDOR" ]]; then
    echo "알림: 단일 벤더 비동기 리뷰($SLOT, 메인 ${MAIN_VENDOR}와 같은 벤더·한도 공유 — 다른 벤더 CLI를 설치하면 교차 검증)" >&2
  fi
fi

# 슬롯 분해: provider/model[:thinking]. thinking은 마지막 / 뒤의 : 에서만 자른다
PROVIDER_MODEL=$SLOT; THINK=""
tail_part=${SLOT##*/}
if [[ $tail_part == *:* ]]; then THINK=${SLOT##*:}; PROVIDER_MODEL=${SLOT%:*}; fi
PROVIDER=${PROVIDER_MODEL%%/*}

SHA=$(git rev-parse --short "$COMMIT^{commit}") || die "커밋을 찾을 수 없음: $COMMIT"
if [[ $MODE == review ]]; then
  base=${RANGE%%..*}; base=${base%.}
  git rev-parse -q --verify "${base:-HEAD}^{commit}" >/dev/null || die "범위 시작 커밋을 찾을 수 없음: $RANGE"
  stat=$(git diff --stat "$RANGE")
  [[ -n $stat ]] || die "범위에 변경이 없음: $RANGE"

  # 자동 라우팅(옵션): 생략·강도·계약 참고 절
  if [[ $AUTO == 1 ]]; then
    [[ -x $ROOT/scripts/gate-commit.sh ]] || die "--auto(AUTO_ROUTE)는 experimental 기능이다 — scripts/gate-commit.sh 없음 (키트 experimental/README.md)"
    if [[ ${DRY_RUN:-} == 1 ]]; then   # 미리보기: 외부 호출·기록 없이 규칙 결과만
      route=$(DECIDER_PROVIDER=none GATE_NO_LOG=1 "$ROOT/scripts/gate-commit.sh" "$RANGE") || die "gate-commit.sh 실패"
    else
      route=$(HARNESS_REVIEW_ID=$ID "$ROOT/scripts/gate-commit.sh" "$RANGE") || die "gate-commit.sh 실패"
    fi
    tier=$(printf '%s' "$route" | sed -nE 's/.*"review_tier"[[:space:]]*:[[:space:]]*"([a-z]+)".*/\1/p')
    reason=$(printf '%s' "$route" | sed -nE 's/.*"reason"[[:space:]]*:[[:space:]]*"(([^"\\]|\\.)*)".*/\1/p')
    case $tier in
      skip) echo "리뷰 생략($ID): $reason"; exit 0 ;;
      low|medium|high) THINK=$tier ;;
      *) echo "경고: gate-commit 결과를 해석하지 못함 — 슬롯 기본값으로 리뷰" >&2 ;;
    esac
    if printf '%s' "$route" | grep -qE '"touches_contract"[[:space:]]*:[[:space:]]*true' && [[ $REFS != *"AGENTS.md 0절"* ]]; then
      if [[ $REFS == 없음 ]]; then REFS="AGENTS.md 0절"; else REFS="$REFS, AGENTS.md 0절"; fi
    fi
  elif [[ ${DRY_RUN:-} != 1 && $DECIDER_PROVIDER != none && -x $ROOT/scripts/gate-commit.sh ]]; then
    # 섀도 기록용: 의사결정 레이어가 켜져 있으면 --auto가 아니어도 판단을 기록만 한다(결과는 쓰지 않고, 실패해도 계속)
    HARNESS_REVIEW_ID=$ID "$ROOT/scripts/gate-commit.sh" "$RANGE" >/dev/null 2>&1 || true
  fi
  RANGE_SHA="$(git rev-parse --short "${base:-HEAD}^{commit}")..$(git rev-parse --short "$COMMIT^{commit}")"
  # 같은 범위를 이미 리뷰 중이거나 끝냈으면 다시 띄우지 않는다(post-commit 자동 리뷰 뒤 수동 요청 등). RETRY=1이면 띄운다
  if [[ ${RETRY:-} != 1 && ${DRY_RUN:-} != 1 ]]; then
    prev=$(awk -F'\t' -v r="$RANGE_SHA" '$5 == r { print $1; exit }' "$PENDING" 2>/dev/null || true)
    [[ -n $prev ]] || prev=$({ grep -F "\"range_sha\":\"$RANGE_SHA\"" "$HARNESS/metrics/reviews.jsonl" 2>/dev/null || true; } | tail -1 | sed -nE 's/.*"id":"([^"]*)".*/\1/p')
    if [[ -n $prev ]]; then echo "리뷰 생략: 같은 범위($RANGE_SHA)를 이미 리뷰 중이거나 끝냄 — ID $prev → scripts/review-status.sh(처리 뒤 --done $prev)"; exit 0; fi
  fi

  changed=$(git diff --numstat "$RANGE" | awk '{ if ($1 != "-") a += $1; if ($2 != "-") d += $2 } END { print a + d + 0 }')
  # 작은 diff는 thinking을 낮춘다(명시 지정·자동 라우팅 결과가 없을 때만)
  if (( changed <= 40 )) && [[ $AUTO != 1 ]]; then THINK=low; fi
  # 인라인 판단은 lockfile·minified를 뺀 본문 기준(줄 수 + 바이트). 뺀 파일은 stat에 남고 이름을 따로 알린다
  noise=$(comm -23 <(git diff --name-only "$RANGE" | sort) <(git diff --name-only "$RANGE" -- . "${DIFF_NOISE[@]}" | sort) | tr '\n' ' ')
  inl=$(git diff --numstat "$RANGE" -- . "${DIFF_NOISE[@]}" | awk '{ if ($1 != "-") a += $1; if ($2 != "-") d += $2 } END { print a + d + 0 }')
  note=""; [[ -z $noise ]] || note=$(printf '\n\n본문에서 뺀 파일(lockfile·minified, 필요하면 직접 본다): %s' "${noise% }")
  body=""
  (( inl <= ${DISPATCH_INLINE_MAX:-300} )) && body=$(git diff "$RANGE" -- . "${DIFF_NOISE[@]}")
  # 계측: 첨부 방식·전체 파일 수(lockfile·minified 제외)·첨부 파일 수·첨부 바이트·미첨부 수
  INL_FILES=$(git diff --numstat "$RANGE" -- . "${DIFF_NOISE[@]}" | awk 'END { print NR }'); INL_ATT=0; INL_BYTES=0; INL_UNLISTED=0
  INL_MODE=none; bbytes=$(printf '%s' "$body" | wc -c | tr -d ' ')
  if [[ -n $body ]] && (( bbytes <= ${DISPATCH_INLINE_BYTES:-32768} )); then
    INL_MODE=full; INL_ATT=$INL_FILES; INL_BYTES=$bbytes
    DIFF=$(printf '```\n%s\n```\n\n전체 diff (변경 %s줄, 이미 첨부했으므로 다시 실행하지 않아도 된다):\n```diff\n%s\n```%s' "$stat" "$inl" "$body" "$note")
  elif [[ -z $body && $inl -eq 0 ]]; then
    INL_MODE=noise
    DIFF=$(printf '```\n%s\n```\n\n변경이 lockfile·minified 파일뿐이라 diff를 첨부하지 않았다.%s' "$stat" "$note")
  elif SEL_META=$(mktemp "${TMPDIR:-/tmp}/dispatch-meta.XXXXXX") && sel=$(SEL_META=$SEL_META select_inline) && [[ -n $sel ]]; then
    INL_MODE=selective
    read -r INL_FILES INL_ATT INL_BYTES INL_UNLISTED <"$SEL_META" || true   # select_inline과 같은 기준(--no-renames: 이름 변경 = 삭제+추가)
    rm -f "$SEL_META"
    DIFF=$(printf '```\n%s\n```\n\n%s%s' "$stat" "$sel" "$note")
  else
    INL_UNLISTED=$INL_FILES; rm -f "${SEL_META:-}"
    DIFF=$(printf '```\n%s\n```\n\n변경이 커서(%s줄, 첨부 상한 %s줄·%sB) diff를 첨부하지 않았다. `git diff %s -- <파일>`로 파일별로 본다.%s' "$stat" "$inl" "${DISPATCH_INLINE_MAX:-300}" "${DISPATCH_INLINE_BYTES:-32768}" "$RANGE" "$note")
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
[[ -n $AGENT_MODE || ${DRY_RUN:-} == 1 ]] || die_guide "$PROVIDER 의 $ORCH_NAME 모드를 모름 → models.local.env에 $mode_var=<모드> (전체 권한 모드 금지)"
case $AGENT_MODE in *[Ff]ull*|*[Bb]ypass*) die_guide "$PROVIDER 모드 '$AGENT_MODE' 는 전체 권한 — 쓰지 않는다" ;; esac

if [[ ${DRY_RUN:-} == 1 ]]; then
  echo "# slot=$PROVIDER_MODEL thinking=${THINK:-기본} mode=${AGENT_MODE:-?} main=$MAIN_VENDOR" >&2
  printf '%s\n' "$PROMPT"; exit 0
fi
orch_available || die_guide "$ORCH_NAME 없음 — 외부 에이전트를 띄울 수 없다"

WT="${TMPDIR:-/tmp}/harness-wt/$(repo_name)/$ID"
if [[ -d $WT ]]; then git worktree remove --force "$WT" 2>/dev/null || { rm -rf "$WT"; git worktree prune; }; fi
mkdir -p "$(dirname "$WT")" "$REVIEWS/done"
git worktree add --detach -q "$WT" "$SHA"
# 완료 리뷰는 gitignore 대상이라 worktree에 없다. task(LESSON 등)가 읽을 수 있게 복사한다(무시 대상이라 변경으로 잡히지 않는다)
if [[ $MODE == task ]]; then
  mkdir -p "$WT/.harness/reviews" && cp -R "$REVIEWS/done" "$WT/.harness/reviews/" \
    || { git worktree remove --force "$WT"; die_guide "완료 리뷰를 worktree로 복사하지 못함"; }
fi

# 검사 게이트 훅(scripts/stop-gate.sh)은 HARNESS_ROLE이 있으면 바로 허용한다 — 리뷰어 worktree에서도 커밋된 훅이 돈다(v4.6 실측)
if [[ $MODE == task ]]; then export HARNESS_ROLE=worker; else export HARNESS_ROLE=reviewer; fi
AGENT=$(orch_run "$ID $MODE ($PROVIDER_MODEL)" "$PROVIDER_MODEL" "$AGENT_MODE" "$THINK" "$WT" "harness=$ID" "$PROMPT" "$OUT") \
  || { git worktree remove --force "$WT"; die_guide "$ORCH_NAME 실행 실패"; }
[[ -n $AGENT ]] || { git worktree remove --force "$WT"; die_guide "$ORCH_NAME 가 agent ID를 돌려주지 않음"; }

if [[ -f $PENDING ]]; then awk -F'\t' -v id="$ID" '$1!=id' "$PENDING" >"$PENDING.tmp" && mv "$PENDING.tmp" "$PENDING"; fi
printf '%s\t%s\t%s\t%s\t%s\n' "$ID" "$(date +%s)" "$WT" "$AGENT" "$RANGE_SHA" >>"$PENDING"
a_disp=$AGENT; [[ $a_disp == *:* ]] || a_disp=${a_disp:0:7}   # paseo UUID만 줄인다. cli:<ID>:<PID>는 그대로
# 계측 기록(review만, 실패해도 무시): experimental metrics.sh가 리뷰어 사용량(reviewer-usage.jsonl)과 ID로 연결한다
if [[ $MODE == review ]]; then
  mkdir -p "$HARNESS/metrics" 2>/dev/null && printf '{"kind":"review_dispatch","ts":%s,"id":%s,"range_sha":%s,"slot":%s,"thinking":%s,"inline":"%s","changed_lines":%s,"files":%s,"attached_files":%s,"attached_bytes":%s,"budget":%s,"unlisted_n":%s,"prompt_bytes":%s}\n' \
    "$(date +%s)" "$(json_str "$ID")" "$(json_str "$RANGE_SHA")" "$(json_str "$PROVIDER_MODEL")" "$(json_str "${THINK:-}")" "$INL_MODE" \
    "${inl:-0}" "${INL_FILES:-0}" "${INL_ATT:-0}" "${INL_BYTES:-0}" "${DISPATCH_INLINE_BYTES:-32768}" "${INL_UNLISTED:-0}" \
    "$(printf '%s' "$PROMPT" | wc -c | tr -d ' ')" >>"$HARNESS/metrics/dispatch.jsonl" 2>/dev/null || true
fi
echo "$MODE 시작: $ID ($RANGE, $PROVIDER_MODEL, thinking=${THINK:-기본}, agent $a_disp) → .harness/reviews/$ID.md"
