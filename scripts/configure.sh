#!/usr/bin/env bash
# 개인 모델·오케스트레이터 설정 도우미(0토큰, jq 불필요). 팀 공유 .harness/models.env는 건드리지 않고
# 개인 파일 .harness/models.local.env(gitignore)만 만들거나 키 단위로 고친다(다른 줄·주석은 그대로 둔다).
#   scripts/configure.sh                대화형: 설치된 CLI를 감지해 번호로 고른다(Enter = 추천값)
#   scripts/configure.sh --show         실효 설정과 출처(models.env · models.local.env · 환경변수 · 기본값), 실제 교차 리뷰 슬롯
#   scripts/configure.sh [--main <claude|codex|antigravity>] [--review <슬롯>] [--audit <슬롯>] [--task <슬롯>] [--fast <슬롯>]
#                        [--orch <cli|paseo|...>] [--decider <none|jev|custom>] [--mode <shadow|escalate|enforce>] [--dry-run]
#   scripts/configure.sh --reset [--dry-run]   models.local.env를 .harness/.bak/<시각>/에 백업하고 지운다(팀 기본값으로 돌아간다)
# 슬롯: <provider>/<model>[:<thinking>]  예) claude/default:medium · codex/default:high · antigravity/default:medium (agy/… 허용)
# 저장 뒤 scripts/doctor.sh --cli로 바로 확인한다. 내부용: --root <dir>(대상 프로젝트 지정, install.sh) · --no-doctor(확인 생략)
set -uo pipefail

KEYS="MAIN_VENDOR ROLE_REVIEW ROLE_REVIEW_FALLBACK ROLE_AUDIT ROLE_TASK ROLE_FAST ORCH_BACKEND DECIDER_PROVIDER DECIDER_MODE DECIDER_BASE_URL"
# 환경변수는 load_models에서 파일보다 우선한다 → lib.sh를 읽기 전에 무엇이 환경에서 왔는지 적어 둔다
ENV_SET=" "
for k in $KEYS; do [[ -n ${!k+x} ]] && ENV_SET="$ENV_SET$k "; done

source "$(dirname "$0")/lib.sh"
SELF_ROOT=$ROOT
usage_err() { echo "오류: $*" >&2; sed -n '4,8p' "$0" >&2; exit 2; }
val_err() { echo "오류: $*" >&2; exit 2; }   # 값 오류: 사용법 전체 대신 이유만

# ── 인자 ──────────────────────────────────────────────────────────
ACTION=set; DRY=0; DOCTOR=1; ROOT_ARG=""; CHANGES=""; N_SET=0; ORCH_GIVEN=0
TAB=$'\t'; NL=$'\n'
add_change() { CHANGES="$CHANGES$1$TAB$2$NL"; }
need_val() { [[ $2 -ge 2 && -n $3 ]] || usage_err "$1 값이 필요하다"; }
while (( $# )); do
  case $1 in
    --show)  [[ $ACTION == set ]] || usage_err "--show·--reset은 함께 쓰지 않는다"; ACTION=show ;;
    --reset) [[ $ACTION == set ]] || usage_err "--show·--reset은 함께 쓰지 않는다"; ACTION=reset ;;
    --dry-run) DRY=1 ;;
    --no-doctor) DOCTOR=0 ;;
    --root) need_val "$1" $# "${2:-}"; ROOT_ARG=$2; shift ;;
    --main|--review|--audit|--task|--fast|--orch|--decider|--mode)
      need_val "$1" $# "${2:-}"
      case $1 in
        --main) add_change MAIN_VENDOR "$2" ;;     --review) add_change ROLE_REVIEW "$2" ;;
        --audit) add_change ROLE_AUDIT "$2" ;;     --task) add_change ROLE_TASK "$2" ;;
        --fast) add_change ROLE_FAST "$2" ;;       --orch) add_change ORCH_BACKEND "$2"; ORCH_GIVEN=1 ;;
        --decider) add_change DECIDER_PROVIDER "$2" ;; --mode) add_change DECIDER_MODE "$2" ;;
      esac
      N_SET=$((N_SET + 1)); shift ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) usage_err "모르는 옵션 '$1'" ;;
  esac
  shift
done
(( N_SET > 0 )) && [[ $ACTION != set ]] && usage_err "--show·--reset은 설정 옵션(--main 등)과 함께 쓰지 않는다"
[[ $ACTION == show && $DRY == 1 ]] && usage_err "--show는 --dry-run과 함께 쓰지 않는다"

# --root: 대상 프로젝트 기준으로 다시 맞춘다. 키트 폴더의 개인 설정(models.local.env)은 읽지 않는다
if [[ -n $ROOT_ARG ]]; then
  [[ -d $ROOT_ARG ]] || usage_err "--root 디렉터리가 없음: $ROOT_ARG"
  ROOT=$(cd "$ROOT_ARG" && pwd -P) || exit 2
  cd "$ROOT" || exit 2
  HARNESS="$ROOT/.harness"; REVIEWS="$HARNESS/reviews"; PENDING="$REVIEWS/.pending"; ENV_SCHEMA="$ROOT/.env.example"
fi
LOCAL="$HARNESS/models.local.env"
TEAM="$HARNESS/models.env"; TEAM_LABEL="models.env"
if [[ ! -f $TEAM && -f $SELF_ROOT/.harness/models.env ]]; then TEAM="$SELF_ROOT/.harness/models.env"; TEAM_LABEL="models.env(키트 기본)"; fi

# ── 실효 값: 환경변수 > models.local.env > models.env > 기본값 (load_models와 같은 순서) ──
has_key() { [[ -f $2 ]] && _keys_in "$2" | grep -qxF "$1"; }
default_of() { case $1 in MAIN_VENDOR) echo claude ;; ORCH_BACKEND) echo cli ;; DECIDER_PROVIDER) echo none ;; DECIDER_MODE) echo shadow ;; esac; }
src_of() { # src_of <키>: 값의 출처
  if [[ $ENV_SET == *" $1 "* ]]; then echo 환경변수
  elif has_key "$1" "$LOCAL"; then echo models.local.env
  elif has_key "$1" "$TEAM"; then echo "$TEAM_LABEL"
  else echo 기본값; fi
}
cur_of() { # cur_of <키>: 지금 실효 값
  local v
  case $(src_of "$1") in
    환경변수) v=${!1} ;;
    models.local.env) v=$(_file_get "$1" "$LOCAL") ;;
    기본값) v="" ;;
    *) v=$(_file_get "$1" "$TEAM") ;;
  esac
  [[ -n $v ]] || v=$(default_of "$1")
  [[ $1 == MAIN_VENDOR && $v == gemini ]] && v=antigravity
  printf '%s' "$v"
}
# eff_of <키>: 이번 변경을 반영한 값
eff_of() {
  local v; v=$(printf '%s' "$CHANGES" | awk -F'\t' -v k="$1" '$1 == k { v = $2; f = 1 } END { if (f) print v }')
  if [[ -n $v ]]; then printf '%s' "$v"; else cur_of "$1"; fi
}
review_effective() { # review_effective <메인> <리뷰> <대체>: 실제로 쓰일 리뷰 슬롯(dispatch.sh와 같은 규칙)
  if [[ $(slot_vendor "$2") == "$1" && -n $3 ]]; then echo "$3"; else echo "$2"; fi
}
installed_clis() { local c out=""; for c in claude codex agy; do command -v "$c" >/dev/null && out="$out $c"; done; echo "${out# }"; }

# ── 검증·정규화 ───────────────────────────────────────────────────
SLOT_RE='^[a-z0-9_-]+/[A-Za-z0-9._-]+(:(minimal|low|medium|high|xhigh|max))?$'
ORCH_RE='^[a-z0-9][a-z0-9_-]*$'
norm_value() { # norm_value <키> <값>: 정규화한 값 출력, 잘못되면 exit 2
  local k=$1 v=$2
  case $v in *$'\n'*|*\'*|*\"*|*\`*|*\$*|*\;*|*\|*|*\&*|*\\*|*' '*) val_err "$k 값에 쓸 수 없는 문자가 있다: $v" ;; esac
  case $k in
    MAIN_VENDOR)
      case $v in
        claude|codex|antigravity) ;;
        agy) v=antigravity ;;
        gemini|google) val_err "Gemini CLI는 지원 종료 — --main antigravity(agy)를 쓴다" ;;
        *) val_err "--main은 claude | codex | antigravity(agy): $v" ;;
      esac ;;
    ROLE_*)
      [[ $v =~ $SLOT_RE ]] || val_err "슬롯 형식이 아니다(<provider>/<model>[:<thinking>]): $v"
      case ${v%%/*} in
        gemini|google) val_err "gemini·google 슬롯은 지원 종료(Gemini CLI) — antigravity/<model>(agy)로 쓴다: $v" ;;
        agy) v="antigravity/${v#agy/}" ;;
      esac ;;
    ORCH_BACKEND)
      [[ $v =~ $ORCH_RE ]] || val_err "--orch 이름은 영문 소문자·숫자·_- 만: $v"
      [[ -f $ROOT/scripts/orch.d/$v.sh || -f $SELF_ROOT/scripts/orch.d/$v.sh ]] || val_err "오케스트레이터 어댑터 없음: scripts/orch.d/$v.sh"
      ;;
    DECIDER_PROVIDER) case $v in none|jev|custom) ;; *) val_err "--decider는 none | jev | custom: $v" ;; esac ;;
    DECIDER_MODE) case $v in shadow|escalate|enforce) ;; *) val_err "--mode는 shadow | escalate | enforce: $v" ;; esac ;;
  esac
  printf '%s' "$v"
}
normalize_changes() {
  local out="" k v
  while IFS=$TAB read -r k v; do
    [[ -n $k ]] || continue
    v=$(norm_value "$k" "$v") || exit 2
    out="$out$k$TAB$v$NL"
  done <<<"$CHANGES"
  CHANGES=$out
}

# ── 파일 쓰기: 키 단위 업서트(첫 정의를 KEY="값"으로 바꾸고 뒤쪽 중복 정의는 지운다) ──
HEADER="# 개인 설정 (gitignore — 커밋하지 않는다). .harness/models.env(팀 기본)의 같은 이름 값을 덮어쓴다.
# scripts/configure.sh가 키 단위로 고친다(다른 줄·주석은 그대로 둔다). 확인: scripts/configure.sh --show"
upsert() { # upsert <파일> <키> <값>
  local f=$1 tmp
  tmp=$(mktemp "${TMPDIR:-/tmp}/harness-models.XXXXXX") || return 1
  K=$2 V=$3 awk 'BEGIN { k = ENVIRON["K"]; line = k "=\"" ENVIRON["V"] "\""; re = "^[[:space:]]*(export[[:space:]]+)?" k "[[:space:]]*=" }
    $0 ~ re { if (!done) { print line; done = 1 }; next }
    { print }
    END { if (!done) print line }' "$f" >"$tmp" && cat "$tmp" >"$f"
  local rc=$?; rm -f "$tmp"; return $rc
}
apply_to() { # apply_to <파일>: CHANGES 전부 반영
  local k v
  while IFS=$TAB read -r k v; do [[ -n $k ]] && { upsert "$1" "$k" "$v" || return 1; }; done <<<"$CHANGES"
  return 0
}
bak_dir() { # 이번 실행의 백업 폴더(루트 기준 상대 경로). 같은 초에 이미 있으면 -1, -2 …
  local base n=0 d
  base=".harness/.bak/$(date +%Y%m%d-%H%M%S)"; d=$base
  while [[ -e $ROOT/$d ]]; do n=$((n + 1)); d="$base-$n"; done
  echo "$d"
}
run_doctor() {
  (( DOCTOR )) || return 0
  [[ -x $ROOT/scripts/doctor.sh ]] || return 0
  echo; ( cd "$ROOT" && scripts/doctor.sh --cli ) || true
}

# ── 경고(차단하지 않음) ──────────────────────────────────────────
warn_slots() {
  local main orch k v rv fb think cli
  main=$(eff_of MAIN_VENDOR); orch=$(eff_of ORCH_BACKEND)
  rv=$(eff_of ROLE_REVIEW); fb=$(eff_of ROLE_REVIEW_FALLBACK)
  if [[ -n $rv && $(slot_vendor "$rv") == "$main" ]]; then
    if [[ -n $fb && $(slot_vendor "$fb") != "$main" ]]; then
      echo "경고: ROLE_REVIEW($rv)가 메인($main)과 같은 벤더 — 리뷰는 ROLE_REVIEW_FALLBACK($fb)으로 돈다. 교차 검증이 아님 — 다른 벤더 슬롯 권장"
    else
      echo "경고: ROLE_REVIEW($rv)가 메인($main)과 같은 벤더 — 교차 검증이 아님 — 다른 벤더 슬롯 권장"
    fi
  fi
  if [[ $orch == cli ]]; then   # thinking 지원 범위는 cli 어댑터(scripts/orch.d/cli.sh) 기준
    for k in ROLE_REVIEW ROLE_REVIEW_FALLBACK ROLE_AUDIT ROLE_TASK ROLE_FAST; do
      v=$(eff_of "$k"); [[ ${v##*/} == *:* ]] || continue
      think=${v##*:}; cli=$(slot_cli "$v")
      if [[ $cli == codex && $think == max ]]; then echo "경고: $k($v) — codex는 max thinking 미지원 — xhigh 권장"
      elif [[ ( $cli == claude || $cli == agy ) && $think == minimal ]]; then echo "경고: $k($v) — minimal thinking 미지원 — low 권장"; fi
    done
  fi
  for k in $KEYS; do
    [[ $ENV_SET == *" $k "* ]] && printf '%s' "$CHANGES" | grep -q "^$k$TAB" \
      && echo "경고: 환경변수 $k 가 설정돼 있어 파일 값보다 우선한다(unset $k 후 확인)"
  done
  return 0
}
decider_notes() {
  local p url
  p=$(eff_of DECIDER_PROVIDER); url=$(eff_of DECIDER_BASE_URL)
  case $p in
    jev)
      if [[ -z $url ]]; then add_change DECIDER_BASE_URL "https://api.typesafe.ai/v1/systemone"; fi ;;
    custom)
      [[ -n $url ]] || NOTE_AFTER="${NOTE_AFTER}안내: custom 프로바이더는 .harness/models.local.env에 DECIDER_BASE_URL을 직접 지정한다$NL" ;;
  esac
  if [[ $p != none && -z $(env_get DECIDER_API_KEY) ]]; then
    NOTE_AFTER="${NOTE_AFTER}안내: 키는 저장소 밖 시크릿 파일 $(secret_file) 에 DECIDER_API_KEY= 로 넣는다(.env.example에는 추가하지 않는다). 키가 없으면 규칙으로 폴백한다$NL"
  fi
  return 0
}

# ── --show ────────────────────────────────────────────────────────
do_show() {
  local k main rv fb eff
  echo "실효 설정 (우선순위: 환경변수 > .harness/models.local.env > .harness/models.env > 기본값)"
  for k in MAIN_VENDOR ROLE_REVIEW ROLE_REVIEW_FALLBACK ROLE_AUDIT ROLE_TASK ROLE_FAST ORCH_BACKEND DECIDER_PROVIDER DECIDER_MODE; do
    printf '  %-21s %-28s (%s)\n' "$k" "$(cur_of "$k")" "$(src_of "$k")"
  done
  main=$(cur_of MAIN_VENDOR); rv=$(cur_of ROLE_REVIEW); fb=$(cur_of ROLE_REVIEW_FALLBACK)
  eff=$(review_effective "$main" "$rv" "$fb")
  if [[ -z $eff ]]; then
    echo "  → 실제 교차 리뷰 슬롯: 없음 (메인 ${main})"
  elif [[ $eff != "$rv" ]]; then
    echo "  → 실제 교차 리뷰 슬롯: $eff (ROLE_REVIEW가 메인 ${main}과 같은 벤더라 ROLE_REVIEW_FALLBACK 사용)"
  else
    echo "  → 실제 교차 리뷰 슬롯: $eff ($(slot_vendor "$eff"), 메인 ${main})"
  fi
  [[ -n $eff && $(slot_vendor "$eff") == "$main" ]] && echo "  경고: 리뷰어가 메인과 같은 벤더 — 교차 검증이 아님"
  echo "  설치된 CLI: $(installed_clis)$(command -v paseo >/dev/null && echo ' · paseo 있음')"
  return 0
}

# ── --reset ───────────────────────────────────────────────────────
do_reset() {
  local d
  if [[ ! -f $LOCAL ]]; then echo "이미 기본값(.harness/models.local.env 없음) — 바꿀 것 없음"; return 0; fi
  if (( DRY )); then
    echo "dry-run: .harness/models.local.env를 .harness/.bak/<시각>/.harness/models.local.env로 옮길 예정(기록하지 않음)"; return 0
  fi
  d=$(bak_dir)
  mkdir -p "$ROOT/$d/.harness" && mv "$LOCAL" "$ROOT/$d/.harness/models.local.env" || die "백업 실패: $d"
  echo "초기화: .harness/models.local.env → $d/.harness/models.local.env (팀 기본값으로)"
  run_doctor
}

# ── 설정 반영(플래그·대화형 공통) ─────────────────────────────────
NOTE_AFTER=""
do_apply() {
  local tmp
  normalize_changes
  decider_notes
  warn_slots
  tmp=$(mktemp "${TMPDIR:-/tmp}/harness-models.XXXXXX") || die "임시 파일 생성 실패"
  if [[ -f $LOCAL ]]; then cat "$LOCAL" >"$tmp"; else printf '%s\n' "$HEADER" >"$tmp"; fi
  apply_to "$tmp" || { rm -f "$tmp"; die "설정 반영 실패"; }
  if (( DRY )); then
    echo "dry-run: .harness/models.local.env 예정 내용 (기록하지 않음)$([[ -n $ROOT_ARG ]] && echo " — 대상: $ROOT")"
    sed 's/^/  | /' "$tmp"
    rm -f "$tmp"
    [[ -z $NOTE_AFTER ]] || printf '%s' "$NOTE_AFTER"
    return 0
  fi
  mkdir -p "$HARNESS" || { rm -f "$tmp"; die ".harness 폴더를 만들 수 없음"; }
  if [[ -f $LOCAL ]]; then cat "$tmp" >"$LOCAL"; else cp "$tmp" "$LOCAL"; fi || { rm -f "$tmp"; die "쓰기 실패: $LOCAL"; }
  rm -f "$tmp"
  echo "저장: .harness/models.local.env ($(printf '%s' "$CHANGES" | awk -F'\t' 'NF { printf "%s%s=%s", (n++ ? " · " : ""), $1, $2 }'))"
  [[ -z $NOTE_AFTER ]] || printf '%s' "$NOTE_AFTER"
  run_doctor
}

# ── 대화형 ────────────────────────────────────────────────────────
ask() { # ask <질문> → ANS (입력이 끝나면 빈 값)
  printf '%s ' "$1"; ANS=""; IFS= read -r ANS || ANS=""
  ANS=$(printf '%s' "$ANS" | tr -d '[:space:]')
}
interactive() {
  local inst main rv fb audit orch dec mode rec c v prov changed=0
  inst=$(installed_clis)
  echo "설치된 CLI: ${inst:-없음}$(command -v paseo >/dev/null && echo ' · paseo 있음')"
  main=$(cur_of MAIN_VENDOR); rv=$(cur_of ROLE_REVIEW); fb=$(cur_of ROLE_REVIEW_FALLBACK)
  echo "현재: 메인 $main · 리뷰 $(review_effective "$main" "$rv" "$fb") · 오케스트레이터 $(cur_of ORCH_BACKEND) · 의사결정 $(cur_of DECIDER_PROVIDER)"
  echo "(Enter = 괄호 안 기본값)"

  ask "1) 메인 에이전트 벤더 — 1) claude 2) codex 3) antigravity(agy) [$main]:"
  case $ANS in 1|claude) main=claude ;; 2|codex) main=codex ;; 3|antigravity|agy) main=antigravity ;; "") ;; *) val_err "1~3 중에서 고른다: $ANS" ;; esac
  [[ $main != "$(cur_of MAIN_VENDOR)" ]] && add_change MAIN_VENDOR "$main"

  # 추천 리뷰어: 지금 리뷰 슬롯이 다른 벤더이고 CLI가 있으면 유지, 아니면 설치된 다른 벤더 CLI
  rec=""
  v=$(review_effective "$main" "$rv" "$fb")
  if [[ $(slot_vendor "$v") != "$main" ]] && command -v "$(slot_cli "$v")" >/dev/null; then rec=$v
  else
    for c in $inst; do
      [[ $c == agy ]] && c=antigravity
      [[ $(slot_vendor "$c/default") != "$main" ]] && { rec="$c/default:medium"; break; }
    done
  fi
  [[ -n $rec ]] || { rec=$v; echo "  (메인과 다른 벤더 CLI가 없다 — 교차 리뷰를 쓰려면 claude·codex·agy 중 하나를 설치한다)"; }
  ask "2) 교차 리뷰어 슬롯 — claude | codex | antigravity 또는 <provider>/<model>[:<thinking>] [$rec]:"
  case $ANS in "") v=$rec ;; claude|codex|antigravity|agy) v="$ANS/default:medium" ;; *) v=$ANS ;; esac
  v=$(norm_value ROLE_REVIEW "$v") || exit 2
  [[ $v != "$rv" ]] && add_change ROLE_REVIEW "$v"
  prov=${v%%/*}
  audit=$(cur_of ROLE_AUDIT)
  if [[ ${audit%%/*} != "$prov" ]]; then
    ask "   ROLE_AUDIT·ROLE_TASK·ROLE_FAST도 $prov 로 맞출까요? [Y/n]:"
    case $ANS in n|N|no|NO) ;; *) add_change ROLE_AUDIT "$prov/default:high"; add_change ROLE_TASK "$prov/default:medium"; add_change ROLE_FAST "$prov/default:low" ;; esac
  fi

  orch=$(cur_of ORCH_BACKEND)
  if command -v paseo >/dev/null; then
    ask "3) 오케스트레이터 — 1) cli 2) paseo [$orch]:"
    case $ANS in 1|cli) v=cli ;; 2|paseo) v=paseo ;; "") v=$orch ;; *) val_err "1~2 중에서 고른다: $ANS" ;; esac
    [[ $v != "$orch" ]] && { add_change ORCH_BACKEND "$v"; ORCH_GIVEN=1; }
  else
    echo "3) 오케스트레이터: $orch (paseo가 없어 cli 그대로)"
  fi

  dec=$(cur_of DECIDER_PROVIDER); mode=$(cur_of DECIDER_MODE)
  ask "4) 의사결정 레이어(Jev, 외부 전송 — 팀 동의 후) — 1) none 2) jev [$dec]:"
  case $ANS in 1|none) v=none ;; 2|jev) v=jev ;; "") v=$dec ;; *) val_err "1~2 중에서 고른다: $ANS" ;; esac
  [[ $v != "$dec" ]] && add_change DECIDER_PROVIDER "$v"
  if [[ $v == jev ]]; then
    ask "   모드 — 1) shadow(기록만) 2) escalate(리뷰 강도 상향만) [$mode]:"
    case $ANS in 1|shadow) v=shadow ;; 2|escalate) v=escalate ;; "") v=$mode ;; *) val_err "1~2 중에서 고른다: $ANS" ;; esac
    [[ $v != "$mode" ]] && add_change DECIDER_MODE "$v"
  fi

  [[ -n $CHANGES ]] || { echo; echo "바꿀 것 없음 — 지금 설정을 그대로 쓴다"; run_doctor; return 0; }
  echo; do_apply
}

case $ACTION in
  show)  do_show ;;
  reset) do_reset ;;
  set)   if (( N_SET > 0 )); then do_apply
         elif (( DRY )); then usage_err "--dry-run은 설정 옵션(--main 등)이나 --reset과 함께 쓴다"
         else interactive; fi ;;
esac
