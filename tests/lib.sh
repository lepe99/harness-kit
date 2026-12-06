# harness-kit 테스트 공통 틀(격리 환경·검사 함수·도우미). 각 묶음이 source한다. bash 3.2 호환, BSD/GNU 공통.
#   코어 tests/smoke-kit.sh · 팩 packs/tests/smoke-packs.sh · experimental experimental/tests/smoke-experimental.sh — 한 번에: tests/all.sh
# 묶음 공통 사용법: <묶음> [그룹 이름 필터] · KEEP=1(임시 폴더 유지). 키트 스크립트는 이 테스트를 실행한 bash로 돈다
# (PATH 맨 앞에 bash 링크) → macOS에서 /bin/bash로 실행하면 키트 전체가 Bash 3.2로 검증된다.
set -uo pipefail

KIT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P) || exit 1
FILTER=${1:-}
NL='
'
TMP=$(mktemp -d "${TMPDIR:-/tmp}/harness-kit-test.XXXXXX") || exit 1
TMP=$(cd "$TMP" && pwd -P)
MOCK_PID=""
cleanup() { [[ -z $MOCK_PID ]] || { kill "$MOCK_PID" && wait "$MOCK_PID"; } 2>/dev/null; if [[ ${KEEP:-0} == 1 ]]; then echo "임시 폴더 유지: $TMP"; else rm -rf "$TMP"; fi; }
trap cleanup EXIT

# ── 격리: bash 고정 · 사용자 git 설정/전역 훅/시크릿 위치 차단 · 하네스 환경변수 제거 ──
mkdir -p "$TMP/bin" "$TMP/home" "$TMP/ws" "$TMP/tmp"
ln -s "$BASH" "$TMP/bin/bash"
export PATH="$TMP/bin:$PATH"
export HOME="$TMP/home" XDG_CONFIG_HOME="$TMP/home/.config" GIT_CONFIG_NOSYSTEM=1
export TMPDIR="$TMP/tmp"   # dispatch.sh의 리뷰 worktree(\$TMPDIR/harness-wt/) 등 임시 파일이 실제 TMPDIR에 남지 않게
git config --global user.name "harness-test"
git config --global user.email "harness-test@example.invalid"
git config --global init.defaultBranch main
git config --global advice.detachedHead false
for v in TEST_CMD TEST_REPORTS LINT_CMD ARCH_CHECK_CMD VERIFY_CMD START_CMD BUILD_CMD LIVE_TEST_CMD HEALTH_PATH SMOKE_PORT BOOT_TIMEOUT \
         MAIN_VENDOR ORCH_BACKEND ROLE_REVIEW ROLE_REVIEW_FALLBACK ROLE_AUDIT ROLE_TASK ROLE_FAST \
         DECIDER_PROVIDER DECIDER_BASE_URL DECIDER_MODEL DECIDER_TIMEOUT_SEC DECIDER_API_KEY DECIDER_MODE HARNESS_REVIEW_ID GATE_NO_LOG \
         HARNESS_SECRET_FILE SSM_PATH DRY_RUN RETRY AUTO_ROUTE ALL KEY_NAME PROBE_BASE_URL CODEX_HOME; do
  unset "$v"
done

export HARNESS_NO_AUTO_REVIEW=1   # 커밋마다 post-commit 자동 리뷰가 실제 CLI를 띄우지 않게(post-commit 테스트만 끈다)
echo "bash: $(bash --version | head -1)"
echo "kit:  $KIT"

# ── 작은 테스트 프레임워크 ──────────────────────────────────────
N_OK=0; N_FAIL=0; FAILED=""
ok()  { N_OK=$((N_OK + 1)); echo "  ok   $1"; }
bad() { N_FAIL=$((N_FAIL + 1)); FAILED="$FAILED  - $1$NL"; echo "  FAIL $1"; [[ -z ${2:-} ]] || printf '%s\n' "$2" | head -20 | sed 's/^/         /'; }
check() { # check <설명> <명령...>: 명령이 성공하면 ok
  local d=$1 out; shift
  if out=$("$@" 2>&1); then ok "$d"; else bad "$d" "$out"; fi
}
check_not() { # check_not <설명> <명령...>: 명령이 실패하면 ok
  local d=$1 out; shift
  if out=$("$@" 2>&1); then bad "$d" "성공하면 안 되는데 성공함${NL}$out"; else ok "$d"; fi
}
has() { # has <설명> <문자열> <고정 문자열>
  case $2 in *"$3"*) ok "$1" ;; *) bad "$1" "기대한 문자열: $3${NL}실제 출력:${NL}$2" ;; esac
}
lacks() { # lacks <설명> <문자열> <고정 문자열>
  case $2 in *"$3"*) bad "$1" "없어야 할 문자열: $3${NL}실제 출력:${NL}$2" ;; *) ok "$1" ;; esac
}
has_line() { # has_line <설명> <파일> <줄>: 파일에 그 줄이 정확히 있으면 ok
  if grep -qxF -- "$3" "$2" 2>/dev/null; then ok "$1"; else bad "$1" "기대한 줄: $3${NL}파일:${NL}$(cat "$2" 2>/dev/null)"; fi
}
lacks_line() { # lacks_line <설명> <파일> <줄>
  if grep -qxF -- "$3" "$2" 2>/dev/null; then bad "$1" "없어야 할 줄: $3${NL}파일:${NL}$(cat "$2")"; else ok "$1"; fi
}
eq() { # eq <설명> <실제> <기대>
  if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1" "기대: [$3]${NL}실제: [$2]"; fi
}

# 새 Git 프로젝트(빈 커밋 없음). 경로를 출력한다
new_proj() { local d="$TMP/ws/$1"; rm -rf "$d"; mkdir -p "$d" && git -C "$d" init -q && echo "$d"; }
install_kit() { local d=$1; shift; "$KIT/install.sh" "$d" --non-interactive "$@"; }
# 폴더 상태 지문(.git 제외 파일 내용) — dry-run·멱등성 비교용
snap() { ( cd "$1" && find . -path ./.git -prune -o -type f -print | LC_ALL=C sort | while IFS= read -r f; do cksum "$f"; done ) }
# harness.conf 값 읽기(깨끗한 bash에서 source)
conf_get() { env -i PATH="$PATH" HOME="$HOME" bash -c 'source "$1/harness.conf" >/dev/null 2>&1; printf "%s" "${!2:-}"' _ "$1" "$2"; }
# harness.conf 끝에 줄 추가(나중 대입이 이긴다). sed -i를 쓰지 않는다
conf_add() { printf '%s\n' "$2" >>"$1/harness.conf"; }
wait_file() { local i; for ((i = 0; i < 50; i++)); do [[ -s $1 ]] && return 0; sleep 0.2; done; return 1; }
commit_all() { git -C "$1" add -A && git -C "$1" commit -q --no-verify -m "${2:-init}"; }


# ── 공통 도우미 ──────────────────────────────────────────────
# path_without <폴더> <제외할 명령...>: PATH의 실행 파일 중 지정한 것만 뺀 bin 폴더를 만든다
path_without() {
  local dst=$1 d f x skip IFS_OLD=$IFS; shift
  mkdir -p "$dst"; IFS=:
  for d in $PATH; do
    [[ -d $d ]] || continue
    for f in "$d"/*; do
      [[ -x $f && ! -d $f && ! -e "$dst/${f##*/}" ]] || continue
      skip=0; for x in "$@"; do [[ ${f##*/} == "$x" ]] && skip=1; done
      (( skip )) || ln -s "$f" "$dst/${f##*/}"
    done
  done
  IFS=$IFS_OLD
}
# 더미 벤더 CLI(codex): 판정 PASS 결과를 낸다 (dispatch.sh 실제 디스패치용)
fake_codex() {
  mkdir -p "$TMP/fakecodex"
  cat >"$TMP/fakecodex/codex" <<'EOF'
#!/usr/bin/env bash
out=""; prev=""
for a in "$@"; do [[ $prev == --output-last-message ]] && out=$a; prev=$a; done
cat >/dev/null; printf '# 결과\n판정: PASS\n' >"$out"
EOF
  chmod +x "$TMP/fakecodex/codex"
}
# 큰 코드 커밋(줄마다 약 60바이트): big_commit <프로젝트> <파일> <줄 수>
big_commit() {
  mkdir -p "$(dirname "$1/$2")"
  awk -v n="$3" 'BEGIN { for (i = 1; i <= n; i++) printf "export const value%d = computeSomething(%d) + anotherCall(%d);\n", i, i, i }' >"$1/$2"
  commit_all "$1" "big $2"
}
# 코드 커밋 하나: code_commit <프로젝트> <파일> <줄 수>
code_commit() {
  local i; mkdir -p "$(dirname "$1/$2")"
  for ((i = 0; i < $3; i++)); do echo "export const v$RANDOM$i = $i;"; done >>"$1/$2"
  commit_all "$1" "code $2"
}

nlines() { if [[ -z $1 ]]; then echo 0; else printf '%s\n' "$1" | awk 'END { print NR }'; fi; }
# line_of <문자열> <고정 문자열>: 처음 나오는 줄 번호(없으면 0)
line_of() { printf '%s\n' "$1" | awk -v s="$2" 'index($0, s) { print NR; f = 1; exit } END { if (!f) print 0 }'; }

# experimental 기능을 쓰는 프로젝트처럼 만든다(experimental/README.md의 "켜는 법"과 같은 복사)
install_experimental() { rsync -a "$KIT/experimental/scripts/" "$1/scripts/"; }

# run_groups <그룹...>: FILTER에 맞는 그룹을 차례로 돌리고 결과를 요약한다(실패가 있으면 exit 1)
run_groups() {
  local t
  for t in "$@"; do
    [[ -z $FILTER || $t == *"$FILTER"* ]] || continue
    echo; echo "## ${t#t_}"
    $t
  done
  echo
  echo "결과: 통과 $N_OK / 실패 $N_FAIL"
  if (( N_FAIL > 0 )); then printf '실패 목록:\n%s' "$FAILED"; exit 1; fi
}
