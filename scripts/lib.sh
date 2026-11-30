# 공통 함수. 다른 스크립트에서 source한다. (bash 3.2 호환)
shopt -u patsub_replacement 2>/dev/null || true   # bash 5.2+: ${x//a/b}의 b 안 & 를 문자 그대로 둔다
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
cd "$ROOT" || exit 1
HARNESS="$ROOT/.harness"
REVIEWS="$HARNESS/reviews"
PENDING="$REVIEWS/.pending"   # 띄운 외부 에이전트 작업: ID<TAB>시작시각<TAB>worktree<TAB>agent ID<TAB>범위 SHA(review만, v4.1+)
ENV_SCHEMA="$ROOT/.env.example"
OPTIONAL_SECRET_KEYS="DECIDER_API_KEY"   # 스키마에 없어도 되는 선택 비밀 (없으면 기능이 폴백한다)

die() { echo "오류: $*" >&2; exit 1; }
# 프롬프트·외부 전송용 diff 본문에서 뺄 파일(lockfile·minified·source map). --stat에는 그대로 남긴다.
#   사용: git diff "$RANGE" -- . "${DIFF_NOISE[@]}"
DIFF_NOISE=(':!*-lock.*' ':!*.lock' ':!*.min.*' ':!*.map')
SECRET_RE='sk-[A-Za-z0-9_-]{20,}|AKIA[0-9A-Z]{16}|-----BEGIN [A-Z ]*PRIVATE KEY-----'   # 키 형태 문자열
SECRET_FILE_RE='(^|/)\.env(\.[^/]*)?$|\.pem$|\.key$|\.p12$|\.jks$|(^|/)cookies\.txt$|(^|/)\.secrets/'   # 비밀 파일 이름 (.env.example은 호출자가 제외)
SECRET_NAME_RE='KEY|SECRET|TOKEN|PASS|PWD|CREDENTIAL|AUTH|PRIVATE'                     # 이름으로 비밀을 추정할 때
# 외부 전송용 레닥션 패턴(decide.sh가 jq gsub로 파싱된 문자열에 적용). pre-commit의 SECRET_RE와 분리해 그 오탐률을 유지한다
REDACT_RE="$SECRET_RE"'|(ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|xox[abp]-[A-Za-z0-9-]{10,}'\
'|eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}|Bearer [A-Za-z0-9._-]{20,}'\
'|([Pp]assword|[Ss]ecret|[Tt]oken|[Aa]pi[_-]?[Kk]ey)[[:space:]]*[:=][[:space:]]*['"'"'"]?[^[:space:]'"'"'",}]{8,}'

# load_conf <파일> <키 목록>: bash 문법 설정 파일을 읽되, 같은 이름의 환경변수가 이미 있으면 그 값을 유지한다(빈 문자열 포함).
load_conf() {
  local _f=$1 _k _saved=""
  for _k in $2; do
    if [[ -n ${!_k+x} ]]; then _saved="$_saved$_k=$(printf '%q' "${!_k}");"; fi   # declare -p는 함수 안 eval에서 지역 변수가 되므로 대입문으로 저장
  done
  [[ -f $_f ]] && source "$_f"
  eval "$_saved"
}
# 키 목록에 없는 설정은 환경변수로 덮어쓸 수 없다(항상 harness.conf 값):
#   PRECOMMIT_LINT·MD_ALLOW_RE(훅을 끄지 못하게), VERIFY_CMD·START_CMD·BUILD_CMD·LIVE_TEST_CMD
#   (샌드박스 밖·시크릿 주입 경로에서 도는 명령이라 `START_CMD='...' scripts/smoke.sh` 같은 임의 명령 실행을 막는다.
#    harness.conf에 그 줄이 없어도 환경변수 값이 남지 않게 먼저 지운다. 빌드 생략은 smoke.sh --no-build)
unset VERIFY_CMD START_CMD BUILD_CMD LIVE_TEST_CMD
load_conf "$ROOT/harness.conf" "TEST_CMD TEST_REPORTS LINT_CMD ARCH_CHECK_CMD HEALTH_PATH SMOKE_PORT BOOT_TIMEOUT"

# load_models: 역할 슬롯·오케스트레이터. .harness/models.env(팀 기본, 커밋) → .harness/models.local.env(개인, gitignore) 순으로 덮어쓴다.
#   호출 시점의 환경변수가 둘보다 우선한다(예: ROLE_REVIEW=... scripts/dispatch.sh review ...). 여러 번 불러도 결과가 같다.
_MODEL_KEYS="MAIN_VENDOR ORCH_BACKEND ROLE_REVIEW ROLE_REVIEW_FALLBACK ROLE_AUDIT ROLE_TASK ROLE_FAST DECIDER_PROVIDER DECIDER_BASE_URL DECIDER_MODEL DECIDER_TIMEOUT_SEC DECIDER_MODE"
load_models() {
  local _k _saved=""
  for _k in $_MODEL_KEYS; do
    if [[ -n ${!_k+x} ]]; then _saved="$_saved$_k=$(printf '%q' "${!_k}");"; fi   # declare -p는 함수 안 eval에서 지역 변수가 되므로 대입문으로 저장
  done
  [[ -f $HARNESS/models.env ]] && source "$HARNESS/models.env"
  [[ -f $HARNESS/models.local.env ]] && source "$HARNESS/models.local.env"
  eval "$_saved"
  MAIN_VENDOR=${MAIN_VENDOR:-claude}
  ORCH_BACKEND=${ORCH_BACKEND:-cli}
  DECIDER_PROVIDER=${DECIDER_PROVIDER:-none}
  DECIDER_TIMEOUT_SEC=${DECIDER_TIMEOUT_SEC:-5}
  DECIDER_MODE=${DECIDER_MODE:-shadow}
  case $DECIDER_MODE in shadow|escalate|enforce) ;; *) echo "경고: 모르는 DECIDER_MODE '$DECIDER_MODE' → shadow" >&2; DECIDER_MODE=shadow ;; esac
}

# json_str <문자열>: JSON 문자열 리터럴(따옴표 포함)로 출력한다. jq 없이 쓴다.
json_str() {
  printf '%s' "$1" | awk 'BEGIN { ORS = "" } {
      gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); gsub(/\t/, "\\t"); gsub(/\r/, "\\r")
      if (NR > 1) printf "\\n"; printf "%s", $0 }' | { printf '"'; cat; printf '"'; }
}

# ── 비밀값 ────────────────────────────────────────────────────────
# 규칙: 값은 변수에만 담고 절대 출력하지 않는다. 출력은 변수 "이름"과 파일 경로만.
# 비밀은 저장소 밖 파일 하나에만 둔다(secret_file). 저장소 안에는 양식 .env.example(키 목록, 비밀 키는 빈 값)만 커밋한다.

repo_name() { basename "$ROOT"; }
# secret_file: 존재하는 시크릿 파일 경로(우선순위 순). 없으면 기본 위치(../.secrets/<repo>.env)를 돌려준다.
secret_file() {
  local c
  for c in "${HARNESS_SECRET_FILE:-}" "$(dirname "$ROOT")/.secrets/$(repo_name).env" \
           "${XDG_CONFIG_HOME:-$HOME/.config}/harness/secrets/$(repo_name).env" "$ROOT/.env"; do
    [[ -n $c && -f $c ]] && { echo "$c"; return 0; }
  done
  echo "${HARNESS_SECRET_FILE:-$(dirname "$ROOT")/.secrets/$(repo_name).env}"
}
# secret_target [--home]: 새로 쓸 시크릿 파일 위치(저장소 밖). 기존 외부 파일이 있으면 그 파일.
secret_target() {
  local home="${XDG_CONFIG_HOME:-$HOME/.config}/harness/secrets/$(repo_name).env"
  local sib; sib="$(dirname "$ROOT")/.secrets/$(repo_name).env"
  if [[ -n ${HARNESS_SECRET_FILE:-} ]]; then echo "$HARNESS_SECRET_FILE"
  elif [[ ${1:-} == --home ]]; then echo "$home"
  elif [[ -f $sib ]]; then echo "$sib"
  elif [[ -f $home ]]; then echo "$home"
  else echo "$sib"; fi
}
# secret_is_external: 시크릿 파일이 저장소 밖(외부 격리)인가
secret_is_external() { [[ $(secret_file) != "$ROOT/.env" ]]; }

# _file_get <키> <파일>: 값 하나. export 접두사·따옴표·\r·따옴표 밖 인라인 "# 주석"을 처리한다. 마지막 정의가 이긴다.
_file_get() {
  [[ -f $2 ]] || return 0
  awk -v k="$1" '
    { sub(/\r$/, "") }
    $0 ~ "^[[:space:]]*(export[[:space:]]+)?" k "[[:space:]]*=" {
      v = $0; sub(/^[^=]*=[[:space:]]*/, "", v)
      q = substr(v, 1, 1)
      if (q == "\"" || q == "\047") { r = substr(v, 2); i = index(r, q); v = (i ? substr(r, 1, i - 1) : r) }
      else { sub(/[[:space:]]+#.*$/, "", v); sub(/[[:space:]]+$/, "", v) }
      val = v; found = 1
    }
    END { if (found) printf "%s", val }' "$2"
}
# env_get <키> [파일]: 파일을 주면 그 파일에서만. 아니면 ① 이미 주입된 환경변수 ② secret_file 순.
env_get() {
  if [[ -n ${2:-} ]]; then _file_get "$1" "$2"; return 0; fi
  if [[ -n ${!1:-} ]]; then printf '%s' "${!1}"; return 0; fi
  _file_get "$1" "$(secret_file)"
}
# _keys_in <파일>: 파일의 변수 이름들
_keys_in() { [[ -f $1 ]] && sed -nE 's/^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)[[:space:]]*=.*/\2/p' "$1"; return 0; }
# env_keys: 양식의 변수 이름들 (양식이 없으면 시크릿 파일 기준)
env_keys() { if [[ -f $ENV_SCHEMA ]]; then _keys_in "$ENV_SCHEMA"; else _keys_in "$(secret_file)"; fi; }
# secret_keys: 비밀 변수 이름들 = 양식에서 값이 빈 키 + "# @secret" 표시 키. 양식이 없으면 이름으로 추정
secret_keys() {
  if [[ -f $ENV_SCHEMA ]]; then
    awk '{ sub(/\r$/, "") }
         /^[[:space:]]*#.*@secret/ { s = 1; next }
         /^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=/ {
           k = $0; sub(/^[[:space:]]*(export[[:space:]]+)?/, "", k); v = k; sub(/[[:space:]]*=.*/, "", k)
           sub(/^[^=]*=[[:space:]]*/, "", v); sub(/[[:space:]]*(#.*)?$/, "", v)
           if (s || v == "" || v == "\"\"" || v == "\047\047") print k; s = 0; next }
         /^[[:space:]]*$/ { s = 0 }' "$ENV_SCHEMA" | awk '!seen[$0]++'
  else
    env_keys | while read -r k; do echo "$k" | tr '[:lower:]' '[:upper:]' | grep -qE "$SECRET_NAME_RE" && echo "$k"; done
  fi
}
# check_required_secrets: 비밀 키 중 값이 없는 것의 "이름"과 시크릿 파일 경로만 stderr로 알리고 실패한다.
check_required_secrets() {
  local k miss=""
  for k in $(secret_keys); do [[ -n $(env_get "$k") ]] || miss="$miss $k"; done
  [[ -z $miss ]] && return 0
  echo "비밀값 누락:$miss" >&2
  echo "  → $(secret_file) 에 채운다 (scripts/init-secrets.sh 로 양식 생성, 팀은 scripts/pull-secrets.sh)" >&2
  return 1
}
# secret_values_to <파일>: 검사용 비밀 값(8자 이상, 양식의 자리표시값과 다른 것)을 "키<TAB>값"으로 쓴다.
#   화면에 출력하지 말고 파일로만 쓴다(호출자가 mktemp로 만들고 지운다).
#   ① 외부 시크릿 파일: 그 안의 값 전부 ② 저장소 안 .env: 비밀 키(양식 기준) + 이름이 비밀처럼 보이는 키만
secret_values_to() {
  local out=$1 f k v keys
  : >"$out" && chmod 600 "$out" || return 1
  f=$(secret_file)
  if secret_is_external; then keys=$(_keys_in "$f")
  else keys=$( { secret_keys; _keys_in "$f" | while read -r k; do
                   echo "$k" | tr '[:lower:]' '[:upper:]' | grep -qE "$SECRET_NAME_RE" && echo "$k"; done; } | awk '!seen[$0]++'); fi
  for k in $keys; do
    v=$(_file_get "$k" "$f"); [[ -n $v ]] || v=${!k:-}
    (( ${#v} >= 8 )) || continue
    [[ -f $ENV_SCHEMA && $v == "$(_file_get "$k" "$ENV_SCHEMA")" ]] && continue
    printf '%s\t%s\n' "$k" "$v" >>"$out"
  done
  return 0
}
# has_value <값> <파일>: 파일에 값이 들어 있는가. 값을 명령줄 인자로 넘기지 않는다(ps에 남지 않게)
has_value() { grep -qaF -f <(printf '%s\n' "$1") -- "$2"; }
# env_export_all: 양식의 키(기본값 포함) + 시크릿 파일의 키를 export. 이미 환경에 있으면 유지.
#   앱·live 테스트·run-local 프로세스 안에서만 쓴다(메인 에이전트 쉘에서 source한 뒤 부르지 않는다).
env_export_all() {
  local k v f; f=$(secret_file)
  for k in $( { env_keys; _keys_in "$f"; } | awk '!seen[$0]++'); do
    [[ -n ${!k+x} ]] && continue
    v=$(_file_get "$k" "$f"); [[ -n $v ]] || v=$(_file_get "$k" "$ENV_SCHEMA")
    [[ -n $v ]] && export "$k=$v"
  done
  return 0
}
