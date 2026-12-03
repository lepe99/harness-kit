#!/usr/bin/env bash
# 스모크 테스트 (runner 전용): 앱을 전용 포트로 띄우고 시나리오를 순서대로 실행한 뒤 반드시 종료한다.
#   사용법: scripts/smoke.sh [--no-build] [시나리오 이름...]   (기본: scripts/smoke.d/*.sh 전부)
#   --no-build: 코드 변경 없이 시나리오만 다시 돌릴 때 빌드를 건너뛴다
# 결과: .harness/smoke/<시각>-<PID>/ — 시나리오별 로그·응답 JSON·앱 로그 + summary.md. 실행마다 새 폴더(이력 보존)
#       .harness/smoke/latest 는 직전 실행 폴더를 가리킨다. 빌드·기동 실패로 끝나도 summary.md와 latest는 갱신된다.
#       쿠키(cookies.txt)가 있으므로 폴더째 커밋 문서(docs/ 등)·PR에 옮기지 않는다. summary.md와 필요한 필드 발췌만 쓴다.
#       시나리오·외부 검증 CLI(verify-<app> 등)는 증거를 $SMOKE_OUT(= 이 폴더)에 쓴다.
# 실패: 빌드·기동 실패면 build.log·app.log의 오류 핵심 최대 15줄(lib.sh extract_errors, 시크릿 값은 가림)을 함께 출력한다.
#       같은 원인의 실패가 3회 연속이면 [loop-guard] 한 줄이 붙는다(SMOKE 단계, 중단(INTERRUPTED)은 세지 않음).
set -uo pipefail
unset START_CMD BUILD_CMD   # 환경변수 덮어쓰기 차단: 샌드박스 밖에서 시크릿과 함께 도는 명령이라 harness.conf 값만 쓴다 (lib.sh도 같은 일을 한다)
source "$(dirname "$0")/lib.sh"

# 설정은 harness.conf (BUILD_CMD·START_CMD는 파일 값만, HEALTH_PATH·SMOKE_PORT·BOOT_TIMEOUT은 환경변수 우선). 빈 BUILD_CMD면 빌드 생략
[[ -n ${START_CMD:-} ]] || die "harness.conf에 START_CMD가 없음 (웹 서버가 없는 프로젝트면 스모크 대신 scripts/verify.sh + VERIFY_CMD)"
export PORT=${SMOKE_PORT:-18080}
BASE="http://localhost:$PORT"
BUILD_CMD=${BUILD_CMD-}
HEALTH_PATH=${HEALTH_PATH:-/}
BOOT_TIMEOUT=${BOOT_TIMEOUT:-60}

# --no-build는 위치와 무관하게 뺀다
args=()
for a in "$@"; do if [[ $a == --no-build ]]; then BUILD_CMD=""; else args+=("$a"); fi; done
set -- ${args[@]+"${args[@]}"}

# 시나리오 목록을 먼저 확정한다 (없으면 빌드·기동 전에 실패)
shopt -s nullglob
if [[ $# -gt 0 ]]; then SCEN=(); for n in "$@"; do SCEN+=("scripts/smoke.d/$n.sh"); done
else SCEN=(scripts/smoke.d/*.sh); fi
shopt -u nullglob
(( ${#SCEN[@]} )) || { echo "시나리오 없음: scripts/smoke.d/*.sh" >&2; exit 2; }
for s in "${SCEN[@]}"; do [[ -f $s ]] || { echo "시나리오 파일 없음: $s" >&2; exit 2; }; done

lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1 && { echo "포트 $PORT 사용 중. SMOKE_PORT로 바꾸세요" >&2; exit 2; }

OUT="$HARNESS/smoke/$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$OUT"
export SMOKE_OUT="$OUT"
JAR_COOKIES="$OUT/cookies.txt"
STARTED_AT=$(date '+%Y-%m-%d %H:%M:%S'); T_START=$(date +%s)
STAGE=BUILD; RESULT=""; BUILD_SEC=""; BOOT_SEC=""; SCEN_ROWS=""; APP_PID=""; FAILED_SCEN=""

# 종료: 프로세스 그룹에 SIGTERM → 최대 STOP_GRACE초(기본 3) 대기 → SIGKILL. 그래도 포트를 쥔 프로세스가 있으면 정리한다
#   (기동 전에 포트가 비어 있음을 확인했으므로 지금 그 포트에서 LISTEN 중인 것은 이 스모크가 띄운 것이다)
cleanup() {
  local i pids
  [[ -n $APP_PID ]] || return 0
  if kill -TERM -- "-$APP_PID" 2>/dev/null || kill -TERM "$APP_PID" 2>/dev/null; then
    for ((i = 0; i < ${STOP_GRACE:-3} * 5; i++)); do kill -0 -- "-$APP_PID" 2>/dev/null || break; sleep 0.2; done
    kill -KILL -- "-$APP_PID" 2>/dev/null
  fi
  pids=$(lsof -t -nP -iTCP:"$PORT" -sTCP:LISTEN 2>/dev/null || true)
  if [[ -n $pids ]]; then kill -TERM $pids 2>/dev/null; sleep 1; kill -KILL $pids 2>/dev/null; fi
  wait "$APP_PID" 2>/dev/null
  return 0
}
secs() { if [[ -n $1 ]]; then echo "$1초"; else echo "-"; fi; }
# summary.md: PR·리뷰에 붙이는 증거 요약. 비밀 값은 쓰지 않는다(파일 이름·상태·시간만)
write_summary() {
  local sha state f
  if sha=$(git rev-parse --short HEAD 2>/dev/null); then
    # 스테이징·미스테이징·추적 안 된 파일 모두 본다(.harness/smoke/는 gitignore라 제외된다)
    if [[ -n $(git status --porcelain 2>/dev/null) ]]; then state="dirty — 커밋 안 된 변경 포함. PR 증거로 쓰려면 커밋 후 다시 실행"
    else state="clean"; fi
    sha="$sha ($state)"
  else sha="(git 커밋 없음)"; fi
  {
    echo "# 스모크 결과"
    echo
    echo "- 시각: $STARTED_AT"
    echo "- 커밋: $sha"
    echo "- 결과: $RESULT"
    echo "- 소요: 빌드 $(secs "$BUILD_SEC") / 기동 $(secs "$BOOT_SEC") / 전체 $(( $(date +%s) - T_START ))초"
    echo
    echo "## 시나리오"
    if [[ -n $SCEN_ROWS ]]; then
      echo "| 시나리오 | 결과 | 시간 |"; echo "|---|---|---|"; printf '%s' "$SCEN_ROWS"
    else echo "(시나리오 실행 전 종료 — build.log·app.log 확인)"; fi
    echo
    echo "## 증거 파일 (이 폴더 기준. cookies.txt는 목록에서 빼며 첨부하지 않는다)"
    for f in "$OUT"/*; do
      f=$(basename "$f"); [[ $f == summary.md || $f == cookies.txt || $f == '*' ]] || echo "- $f"
    done
  } >"$OUT/summary.md"
}
on_exit() {
  local rc=$?
  cleanup
  if [[ -z $RESULT ]]; then
    if (( rc == 130 )); then RESULT="INTERRUPTED"
    else case $STAGE in BUILD) RESULT="BUILD FAIL" ;; BOOT) RESULT="BOOT FAIL" ;; *) RESULT="FAIL" ;; esac; fi
  fi
  write_summary || echo "summary.md 작성 실패: $OUT" >&2
  ln -sfn "$(basename "$OUT")" "$HARNESS/smoke/latest" 2>/dev/null || true   # 상대 경로 링크(저장소를 옮겨도 유지)
  report_failure
  exit $rc
}
# report_failure: 빌드·기동 실패면 로그의 오류 핵심을 보여 주고, 실패 서명을 loop-guard에 넘긴다(통과면 기록을 지운다)
report_failure() {
  local src="" lines="" lg n
  case $RESULT in
    PASS) "$ROOT/scripts/loop-guard.sh" reset SMOKE 2>/dev/null || true; return 0 ;;
    INTERRUPTED) return 0 ;;
    "BUILD FAIL") src="$OUT/build.log" ;;
    "BOOT FAIL") src="$OUT/app.log" ;;
  esac
  if [[ -n $src ]]; then
    lines=$(extract_errors "$src" 15 | mask_secrets)   # 앱은 시크릿이 주입된 채로 돈다
    [[ -z $lines ]] || printf '%s\n' "$lines" | sed 's/^/  /' >&2
  else
    for n in $FAILED_SCEN; do
      lines="${lines}SCENARIO $n"$'\n'"$(extract_errors "$OUT/$n.log" 15)"$'\n'
    done
  fi
  lg=$(printf '%s\n' "$lines" | "$ROOT/scripts/loop-guard.sh" fail SMOKE 2>/dev/null) || true
  [[ -z $lg ]] || echo "$lg"
  return 0
}
trap on_exit EXIT
trap 'exit 130' INT TERM

if [[ -n $BUILD_CMD ]]; then
  echo "[build] $BUILD_CMD"
  t0=$(date +%s)
  bash -c "$BUILD_CMD" >"$OUT/build.log" 2>&1 || { echo "빌드 실패: $OUT/build.log" >&2; exit 1; }
  BUILD_SEC=$(( $(date +%s) - t0 ))
fi
STAGE=BOOT; t0=$(date +%s)

# 시크릿 파일(양식의 변수 전부)은 앱 프로세스 환경에만 올린다. 시나리오·runner에는 보이지 않는다(출력하지 않음).
# set -m: 앱을 별도 프로세스 그룹으로 띄워, gradlew bootRun·npm처럼 자식을 만드는 START_CMD도 그룹째 종료한다.
set -m
(
  env_export_all
  exec bash -c "$START_CMD"   # 안쪽에 exec를 붙이지 않는다(PORT=... npm start 같은 대입 접두사가 깨짐). 종료는 프로세스 그룹 단위
) >"$OUT/app.log" 2>&1 &
APP_PID=$!
set +m

up=0
for _ in $(seq 1 "$BOOT_TIMEOUT"); do
  code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE$HEALTH_PATH")
  [[ $code != 000 && $code -lt 500 ]] && { up=1; break; }   # 5xx는 아직 기동 안 된 것으로 본다
  kill -0 "$APP_PID" 2>/dev/null || { echo "앱이 기동 중 종료됨: $OUT/app.log" >&2; exit 1; }
  sleep 1
done
(( up )) || { echo "앱이 ${BOOT_TIMEOUT}초 안에 응답하지 않음: $OUT/app.log" >&2; exit 1; }
BOOT_SEC=$(( $(date +%s) - t0 )); STAGE=SCENARIOS

# ── 시나리오용 헬퍼 ──
# api <METHOD> <경로> [JSON 본문]: 쿠키 세션 유지. 본문 다음 줄에 상태코드를 출력한다.
#   CSRF가 필요하면 csrf_token 함수를 정의해 두면 헤더(CSRF_HEADER, 기본 X-CSRF-TOKEN)로 붙는다.
CSRF_HEADER=${CSRF_HEADER:-X-CSRF-TOKEN}
api() {
  local h=()
  if declare -F csrf_token >/dev/null; then h=(-H "$CSRF_HEADER: $(csrf_token)"); fi
  curl -s -w '\n%{http_code}\n' -c "$JAR_COOKIES" -b "$JAR_COOKIES" -X "$1" \
    -H 'Content-Type: application/json' ${h[@]+"${h[@]}"} ${3:+--data "$3"} "$BASE$2"
}
# check <이름> <METHOD> <경로> <JSON|""> <jq 판정식|""> [기대 상태코드=200]
#   응답은 $OUT/<이름>.json 에 저장. 실패하면 FAILS를 올린다(시나리오는 끝까지 돈다).
FAILS=0
check() {
  local res code body
  res=$(api "$2" "$3" "$4"); code=$(printf '%s\n' "$res" | tail -1); body=$(printf '%s\n' "$res" | sed '$d')
  printf '%s\n' "$body" | jq . >"$OUT/$1.json" 2>/dev/null || printf '%s\n' "$body" >"$OUT/$1.json"
  if [[ $code == "${6:-200}" ]] && { [[ -z $5 ]] || printf '%s\n' "$body" | jq -e "$5" >/dev/null 2>&1; }; then
    echo "PASS $1 -> $code"
  else
    echo "FAIL $1 -> $code $(printf '%s' "$body" | head -c 300)"; FAILS=$((FAILS + 1)); return 1
  fi
}

# 예) Spring Security 세션 로그인 + CSRF (레이아웃에 data-csrf-token이 있는 경우). 필요하면 주석을 푼다.
#   로그인 뒤 로그인 페이지는 리다이렉트되므로 토큰은 / 같은 공통 페이지에서 읽는다.
#   토큰은 변수에 캐시해 api() 호출마다 GET / 를 다시 치지 않는다. 세션이 바뀌는 login()에서만 비운다.
#   주의: api()는 $(csrf_token) 서브쉘에서 부르므로 캐시는 서브쉘 밖에서 채워야 한다 → login() 끝에서 csrf_refresh를 부른다.
# CSRF_CACHE=""
# csrf_refresh() { CSRF_CACHE=$(curl -s -c "$JAR_COOKIES" -b "$JAR_COOKIES" "$BASE/" | grep -oE 'data-csrf-token="[^"]+"' | head -1 | cut -d'"' -f2); }
# csrf_token() { [[ -n $CSRF_CACHE ]] || csrf_refresh; printf '%s' "$CSRF_CACHE"; }
# login() {  # login <아이디> <비밀번호> → ok | fail(...)
#   : >"$JAR_COOKIES"; CSRF_CACHE=""; csrf_refresh; local r
#   r=$(curl -s -o /dev/null -w '%{http_code} %{redirect_url}' -c "$JAR_COOKIES" -b "$JAR_COOKIES" \
#     --data-urlencode "username=$1" --data-urlencode "password=$2" --data-urlencode "_csrf=$CSRF_CACHE" "$BASE/login")
#   CSRF_CACHE=""; csrf_refresh   # 로그인으로 세션·토큰이 바뀐다
#   [[ $r == 302* && $r != */login* ]] && echo ok || echo "fail($r)"
# }

FAIL=0
for s in "${SCEN[@]}"; do
  name=$(basename "$s" .sh); t0=$(date +%s)
  if ( source "$s"; exit $(( FAILS > 0 )) ) >"$OUT/$name.log" 2>&1; then echo "PASS $name"; r=PASS
  else echo "FAIL $name ($OUT/$name.log)"; FAIL=1; r=FAIL; FAILED_SCEN="$FAILED_SCEN $name"; fi
  SCEN_ROWS="${SCEN_ROWS}| $name | $r | $(( $(date +%s) - t0 ))초 |"$'\n'
done
if (( FAIL )); then RESULT=FAIL; else RESULT=PASS; fi
echo "결과: $OUT (요약: .harness/smoke/latest/summary.md)"
exit $FAIL
