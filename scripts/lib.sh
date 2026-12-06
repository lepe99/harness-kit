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
# 외부 전송·로그 가림용 레닥션 패턴(mask_secrets, experimental decide.sh). pre-commit의 SECRET_RE와 분리해 그 오탐률을 유지한다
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
#   (샌드박스 밖·시크릿 주입 경로에서 도는 명령이라 `START_CMD='...' scripts/verify.sh` 같은 임의 명령 실행을 막는다.
#    harness.conf에 그 줄이 없어도 환경변수 값이 남지 않게 먼저 지운다)
unset VERIFY_CMD START_CMD BUILD_CMD LIVE_TEST_CMD
load_conf "$ROOT/harness.conf" "TEST_CMD TEST_REPORTS LINT_CMD ARCH_CHECK_CMD HEALTH_PATH SMOKE_PORT BOOT_TIMEOUT"

# 경로 분류 (grep -E). dispatch.sh(대형 diff 선별 인라인)와 experimental gate-commit.sh(리뷰 강도)가 쓴다.
#   harness.conf를 읽은 뒤에 정의해야 harness.conf의 GATE_*_RE가 기본값을 덮어쓴다.
PRIV_RE=${GATE_PRIV_RE:-'(^|/)(scripts|\.harness|\.githooks|\.claude)/|(^|/)harness\.conf$|(^|/)\.env\.example$|[Aa]uth|[Ss]ecur|[Ll]ogin|[Pp]assword|[Cc]redential|[Pp]ermission|[Jj]wt|[Oo][Aa]uth|[Cc]rypt|[Ss]ession|[Tt]oken'}
CONTRACT_RE=${GATE_CONTRACT_RE:-'openapi|swagger|\.proto$|\.graphql$|[Ss]chema|[Cc]ontract|/dto/|Dto\.|(Request|Response)\.(java|kt|ts|py)$|(^|/)docs/design|(^|/)AGENTS\.md$'}
DOC_RE='\.(md|markdown|txt|rst|adoc)$|(^|/)(LICENSE|CHANGELOG)[^/]*$|(^|/)docs/.*\.(png|jpe?g|gif|webp|svg|pdf)$'
TEST_PATH_RE=${GATE_TEST_RE:-'(^|/)(test|tests|__tests__|spec|e2e|loadtest|load-tests?|perf-tests?)/|[._-](test|spec)\.'}
CI_PATH_RE='(^|/)\.github/|(^|/)\.gitlab-ci\.ya?ml$|(^|/)\.circleci/|(^|/)Jenkinsfile$|(^|/)\.buildkite/'

# extract_errors <로그> [최대 줄=15] [커스텀 정규식]: 실패 로그에서 메인에게 보여 줄 핵심 줄(각 200자 이하)을 뽑는다.
#   커스텀 정규식(CHECK_ERR_RE·FAIL_RE를 사용자가 지정한 경우): 예전과 같은 grep -E로 거른다(엔진이 바뀌면 \b·\. 해석이 달라진다).
#   기본: 1순위 오류 줄 → 2순위 "파일:줄" 위치 줄 → 3순위 경고 줄 순으로 채우고, 출력은 원래 줄 순서를 지킨다.
#     위치가 있어도 경고 줄은 3순위다. 경고 줄은 본문에 "error"가 있어도(예: Missing error handling) 명시적 오류 표지
#     (Error:·error:·error[·ESLint 열의 "  error  "·FAIL 등)가 없으면 3순위다.
#     들여쓴 줄을 뽑으면 바로 위 경로 헤더 줄(ESLint stylish의 파일 경로)도 함께 뽑는다.
#     1순위 오류 줄 다음 4줄(빈 줄 제외) 안의 들여쓴 진단 설명 줄(symbol:·location:·required:·found:·reason:·where:·note:)은
#     최대 2줄까지 그 오류 줄에 붙여, 오류 줄을 채택한 직후 2·3순위보다 먼저 예산을 잡는다(javac는 오류 → 소스 → 캐럿 → symbol: 순).
#     그 사이에 다른 1순위 오류 줄이 나오면 앞 오류의 설명 줄 찾기를 멈춘다.
#     Rust 패닉(`thread '…' panicked at 위치:`)은 1순위이고, 바로 다음 줄(패닉 메시지, Rust 1.73+ 형식)을 같은 방식으로 붙인다.
#     cargo 진행 줄(`Compiling quick-error v2.0.1` 등)은 크레이트 이름에 error가 들어 있어도 오류로 보지 않는다.
#     줄은 200바이트로 자르되 끝에 남은 불완전한 UTF-8 조각은 지운다(한글이 깨지지 않게).
#     아무것도 안 걸리면 로그 끝(빈 줄 제외). 파일을 awk가 끝까지 읽으므로 SIGPIPE가 없다.
#   정규식은 awk 리터럴로만 쓴다(-v로 넘기면 이스케이프가 먼저 풀린다). mawk 호환을 위해 {n} 반복 표기를 쓰지 않는다.
extract_errors() {
  local log=$1 max=${2:-15} re=${3:-} out
  [[ -f $log && $max =~ ^[0-9]+$ ]] && (( max > 0 )) || return 0
  if [[ -n $re ]]; then
    out=$(grep -E -- "$re" "$log" | grep -vE '^[[:space:]]+at ' | cut -c1-200 | head -n "$max")
    [[ -n $out ]] || out=$(grep -vE '^[[:space:]]*$' "$log" | tail -n "$max" | cut -c1-200)   # 패턴에 안 걸리면 끝부분
    [[ -z $out ]] || printf '%s\n' "$out"
    return 0
  fi
  LC_ALL=C awk -v max="$max" '
    function cut(s) {   # 200바이트로 자르고, 잘린 다중 바이트 문자의 앞 조각을 지운다
      if (length(s) <= 200) return s
      s = substr(s, 1, 200)
      if (s ~ /[\300-\367]$/) sub(/.$/, "", s)
      else if (s ~ /[\340-\367][\200-\277]$/) sub(/..$/, "", s)
      else if (s ~ /[\360-\367][\200-\277][\200-\277]$/) sub(/...$/, "", s)
      return s
    }
    function take(r,   h) {
      if ((r in picked) || used >= max) return
      h = hdr[r]
      if (h && !(h in picked) && used + 2 <= max) { picked[h] = 1; used++ }
      picked[r] = 1; used++
    }
    { sub(/\r$/, "") }
    /^[[:space:]]*$/ { next }
    {
      nb++; ring[nb % max] = $0; since++
      if ($0 !~ /^[[:space:]]/) {   # 들여쓰지 않은 줄: 경로 문자로만 된 경로면 헤더, 아니면 헤더 묶음이 끝난다
        if ($0 ~ /^[A-Za-z0-9_.@~:\/\\-]+$/ && $0 ~ /[\/\\]/) { cur = NR; curtext = $0 } else cur = 0
      }
    }
    /^[[:space:]]+at / { next }
    /^[[:space:]]*(Compiling|Checking|Downloaded|Documenting|Fresh) [A-Za-z0-9_-]+ v[0-9]/ { next }   # cargo 진행 줄
    /^[[:space:]]+(symbol|location|required|found|reason|where|note):/ {   # 진단 설명 줄: 바로 앞 1순위 오류에 붙인다
      if (lastk1 && since <= 4 && nxl[lastk1] < 2) { nxl[lastk1]++; xl[lastk1, nxl[lastk1]] = NR; text[NR] = $0; next }
    }
    lastk1 && lastk1 == panic && since == 1 && $0 !~ /panicked at / {   # Rust 패닉 메시지: 패닉 줄 바로 다음 줄
      nxl[lastk1]++; xl[lastk1, nxl[lastk1]] = NR; text[NR] = $0; next
    }
    {
      if ($0 ~ /[Ww]arning|WARN/) {   # 경고 줄: 명시적 오류 표지가 있을 때만 1순위
        if ($0 ~ /(^|[^[:alnum:]_])ERROR(:|\[|[[:space:]]|$)|[A-Za-z0-9_]*Error:|(^|[^[:alnum:]_])error(:|\[)|[[:space:]]error[[:space:]][[:space:]]|FAIL|FATAL|Exception|Violation|panic:|panicked at |fatal:|✖|✗/) k = 1
        else k = 3
      }
      else if ($0 ~ /(ERROR|Error)(:|\[|[[:space:]]|$)|(^|[^[:alnum:]_])error(:|\[|[[:space:]]|$)|FAIL|FATAL|Exception|Violation|panic:|panicked at |fatal:|✖|✗|expected .* but was/) k = 1
      else if ($0 ~ /[^[:space:]]+:[0-9]+/) k = 2
      else next
      if (k == 1) lastk1 = 0   # 새 오류 줄: 앞 오류의 설명 줄 찾기는 여기서 끝
      if (cnt[k] >= max) next
      cnt[k]++; idx[k, cnt[k]] = NR; text[NR] = $0
      if (k == 1) { lastk1 = NR; since = 0; if ($0 ~ /panicked at /) panic = NR }
      if (cur && $0 ~ /^[[:space:]]/) { hdr[NR] = cur; text[cur] = curtext }
    }
    END {
      for (k = 1; k <= 3; k++) for (i = 1; i <= cnt[k]; i++) {
        r = idx[k, i]; take(r)
        if (k == 1) for (j = 1; j <= nxl[r]; j++) take(xl[r, j])   # 오류 줄의 설명 줄은 2·3순위보다 먼저
      }
      if (used == 0) {
        s = nb - max + 1; if (s < 1) s = 1
        for (i = s; i <= nb; i++) print cut(ring[i % max])
        exit
      }
      for (r = 1; r <= NR; r++) if (r in picked) print cut(text[r])
    }' "$log"
  return 0
}

# mask_secrets: 표준 입력의 줄에서 시크릿 파일 값(8자 이상)과 REDACT_RE 패턴을 [REDACTED]로 바꿔 출력한다.
#   시크릿이 주입된 프로세스의 로그(앱·live 테스트)를 메인에게 보여 줄 때 쓴다. 준비에 실패하면 아무것도 출력하지 않는다.
mask_secrets() {
  local vals
  vals=$(mktemp "${TMPDIR:-/tmp}/mask.XXXXXX") || { cat >/dev/null; return 1; }
  if ! secret_values_to "$vals"; then rm -f "$vals"; cat >/dev/null; return 1; fi
  LC_ALL=C awk 'FILENAME == ARGV[1] { i = index($0, "\t"); if (i) v[++n] = substr($0, i + 1); next }   # FNR == NR은 첫 파일이 비면 틀린다
    { for (k = 1; k <= n; k++) while ((p = index($0, v[k])) > 0) $0 = substr($0, 1, p - 1) "[REDACTED]" substr($0, p + length(v[k])); print }' \
    "$vals" - | LC_ALL=C sed -E "s/$REDACT_RE/[REDACTED]/g"   # 바이트 단위(비 UTF-8 바이트가 섞여도 sed가 멈추지 않게)
  rm -f "$vals"
}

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
  [[ $MAIN_VENDOR == gemini ]] && MAIN_VENDOR=antigravity   # Gemini CLI는 지원 종료 → Antigravity(agy)
  ORCH_BACKEND=${ORCH_BACKEND:-cli}
  DECIDER_PROVIDER=${DECIDER_PROVIDER:-none}
  DECIDER_TIMEOUT_SEC=${DECIDER_TIMEOUT_SEC:-5}
  DECIDER_MODE=${DECIDER_MODE:-shadow}
  case $DECIDER_MODE in shadow|escalate|enforce) ;; *) echo "경고: 모르는 DECIDER_MODE '$DECIDER_MODE' → shadow" >&2; DECIDER_MODE=shadow ;; esac
}

# slot_vendor <슬롯>: 교차 검증 기준 벤더(claude | codex | antigravity | <provider>). "<provider>/<model>[:<thinking>]"
#   antigravity(agy)는 다른 회사 모델도 띄우므로 모델 이름으로 claude·gpt를 가린다. 예전 gemini·google 슬롯은 antigravity로 본다.
slot_vendor() {
  local p=${1%%/*} m=${1#*/}
  case $p in
    claude|anthropic) echo claude; return ;;
    codex|openai) echo codex; return ;;
    antigravity|agy|gemini|google)
      case $m in *claude*) echo claude ;; *gpt*|*codex*) echo codex ;; *) echo antigravity ;; esac; return ;;
  esac
  case $m in *claude*) echo claude ;; *gpt*|*codex*) echo codex ;; *gemini*) echo antigravity ;; *) echo "$p" ;; esac
}
# slot_cli <슬롯>: 그 슬롯을 띄우는 cli 어댑터 명령 이름(claude | codex | agy | <provider>)
slot_cli() { case ${1%%/*} in claude|anthropic) echo claude ;; codex|openai) echo codex ;; antigravity|agy) echo agy ;; *) echo "${1%%/*}" ;; esac; }

# kit_version: 설치된 키트 버전(.harness/VERSION 첫 줄). 없으면 unknown
kit_version() { local v=""; [[ -f $HARNESS/VERSION ]] && v=$(head -1 "$HARNESS/VERSION" | tr -d '[:space:]'); echo "${v:-unknown}"; }
# tree_fingerprint: 작업 트리 지문(git 트리 해시). 커밋과 무관하게 파일 내용만 본다. .harness/·*.md는 뺀다(문서만 바꾸면 그대로).
#   실제 인덱스는 건드리지 않는다: 인덱스 사본(없으면 빈 인덱스)에 git add -A → 제외 대상 rm --cached → write-tree. check.sh·stop-gate.sh 공용
tree_fingerprint() {
  local idx tmp fp rc
  idx=$(cd "$ROOT" && git rev-parse --git-path index 2>/dev/null) || return 1
  [[ $idx == /* ]] || idx="$ROOT/$idx"
  tmp=$(mktemp "${TMPDIR:-/tmp}/harness-idx.XXXXXX") || return 1
  if [[ -f $idx ]]; then cp -p "$idx" "$tmp" || { rm -f "$tmp"; return 1; }; else rm -f "$tmp"; fi   # -p: 인덱스 mtime을 지켜야 git이 같은 초에 바뀐 파일을 다시 해시한다(racy-git). 빈 파일은 git이 거부한다
  fp=$(cd "$ROOT" && export GIT_INDEX_FILE=$tmp && git add -A -- . >/dev/null 2>&1 \
       && git rm --cached -r -q --ignore-unmatch -- .harness ':(glob)**/*.md' >/dev/null 2>&1 && git write-tree 2>/dev/null); rc=$?
  rm -f "$tmp"
  (( rc == 0 )) && [[ -n $fp ]] && echo "$fp"
}
# claude_deny_gaps: Claude Code 차단 규칙(.claude/settings*.json·~/.claude/settings.json)에 빠진 시크릿 보호를 한 줄씩 출력한다(jq 불필요).
#   .env는 Read(...) 규칙에서 .env로 끝나거나 .env* 인 것만 인정한다(.env.example·.env.local만 있는 경우는 빠진 것으로 본다)
claude_deny_gaps() {
  local files=("$ROOT/.claude/settings.json" "$ROOT/.claude/settings.local.json" "$HOME/.claude/settings.json")
  grep -qsF 'harness/secrets/' "${files[@]}" || echo "Claude deny 규칙에 시크릿 폴더(~/.config/harness/secrets/) 없음 → README '보안' 절의 .claude/settings.json"
  grep -qsE 'Read\([^)]*\.env(\*|\))' "${files[@]}" || echo "Claude deny 규칙에 .env 읽기 차단 없음 → .claude/settings.json permissions.deny에 \"Read(**/.env)\" 추가"
  return 0
}

# log_pass_count <로그>: 흔한 러너의 요약 줄에서 통과 테스트 수를 센다(cargo 합계 · jest/vitest · pytest · unittest). 못 찾으면 빈 출력
#   JUnit XML이 없을 때 test.sh 한 줄 요약에 쓴다(통과 수를 보려고 로그를 다시 여는 턴을 없앤다).
log_pass_count() {
  LC_ALL=C awk '
    /test result: / { if (match($0, /[0-9]+ passed/)) { c += substr($0, RSTART, RLENGTH) + 0; hc = 1 }; next }
    match($0, /Tests:?[ \t]+[0-9]+ passed/) { t = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", t); j = t + 0; hj = 1; next }
    (/=/ || / in [0-9.]+s/) && match($0, /[0-9]+ passed/) { p = substr($0, RSTART, RLENGTH) + 0; hp = 1; next }
    /^Ran [0-9]+ tests? / { u = substr($0, 5) + 0; hu = 1 }
    END { if (hc) print c; else if (hj) print j; else if (hp) print p; else if (hu) print u }' "$1" 2>/dev/null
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
# 기본 위치는 ~/.config/harness/secrets/<repo>.env — Claude Code deny(`~/` 표기)가 실제로 막는 위치다.
# 옛 기본 위치 ../.secrets/<repo>.env는 읽기 대체 경로로만 남는다(Claude Code가 deny의 `../` 상대 표기를 적용하지 않음, v4.5.0 실측).
secret_home_file()   { echo "${XDG_CONFIG_HOME:-$HOME/.config}/harness/secrets/$(repo_name).env"; }
secret_legacy_file() { echo "$(dirname "$ROOT")/.secrets/$(repo_name).env"; }
# secret_file: 존재하는 시크릿 파일 경로(우선순위 순). 없으면 기본 위치를 돌려준다.
secret_file() {
  local c
  for c in "${HARNESS_SECRET_FILE:-}" "$(secret_home_file)" "$(secret_legacy_file)" "$ROOT/.env"; do
    [[ -n $c && -f $c ]] && { echo "$c"; return 0; }
  done
  echo "${HARNESS_SECRET_FILE:-$(secret_home_file)}"
}
# secret_target: 새로 쓸 시크릿 파일 위치(저장소 밖). 옛 위치(../.secrets/)에는 새로 만들지 않는다.
secret_target() { echo "${HARNESS_SECRET_FILE:-$(secret_home_file)}"; }
# secret_deny_warnings: 시크릿 파일이 Claude Code deny 범위(~/.config/harness/secrets/) 밖에 있으면 이유와 옮기는 명령을 한 줄씩 출력한다.
secret_deny_warnings() {
  local leg home f; leg=$(secret_legacy_file); home=$(secret_home_file); f=$(secret_file)
  if [[ -f $leg && $f == "$leg" ]]; then
    echo "시크릿 파일이 ../.secrets/에 있음 — Claude Code deny는 \`../\` 경로를 막지 못한다 → ~/.config/harness/secrets/로 옮긴다: mkdir -p \"$(dirname "$home")\" && chmod 700 \"$(dirname "$home")\" && mv \"$leg\" \"$home\""
  elif [[ -f $leg ]]; then
    echo "옛 시크릿 파일 $leg 이 남아 있음(쓰이지 않음, deny도 못 막음) → 값을 옮겼는지 확인하고 지운다"
  fi
  case $f in
    "$ROOT/.env"|"$leg") ;;
    "$HOME/.config/harness/secrets/"*) ;;
    *) [[ -f $f ]] && echo "시크릿 파일($f)이 Claude Code deny 범위(~/.config/harness/secrets/) 밖 — 에이전트 Read를 막지 못한다. 기본 위치를 쓰거나 개인 설정(~/.claude/settings.json)에 Read(//<절대 경로>) deny를 추가한다" ;;
  esac
  return 0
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
  echo "  → $(secret_file) 에 채운다 (scripts/init-secrets.sh 로 양식 생성)" >&2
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
