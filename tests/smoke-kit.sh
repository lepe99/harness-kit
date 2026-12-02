#!/usr/bin/env bash
# harness-kit 자체 통합 테스트. 의존: bash·git·rsync·curl (+ 스모크·mock 서버용 python3와 jq, 없으면 그 항목만 건너뜀). bash 3.2 호환, BSD/GNU 공통.
#   /bin/bash tests/smoke-kit.sh            전체 실행
#   /bin/bash tests/smoke-kit.sh install    이름에 "install"이 들어간 그룹만
#   KEEP=1 /bin/bash tests/smoke-kit.sh     실행 뒤 임시 폴더를 남긴다(실패 조사용)
# 키트 스크립트(#!/usr/bin/env bash)는 이 테스트를 실행한 bash로 돈다(PATH 맨 앞에 bash 링크를 둔다).
# 그래서 macOS에서 /bin/bash로 실행하면 키트 전체가 macOS 기본 Bash 3.2로 검증된다. 실패가 하나라도 있으면 exit 1.
set -uo pipefail

KIT=$(cd "$(dirname "$0")/.." && pwd -P) || exit 1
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
         HARNESS_SECRET_FILE SSM_PATH DRY_RUN RETRY AUTO_ROUTE DISPATCH_THINKING ALL KEY_NAME PROBE_BASE_URL CODEX_HOME; do
  unset "$v"
done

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

# ── 테스트 그룹 ────────────────────────────────────────────────
t_meta() {
  local f out rel lines bytes
  out=""
  while IFS= read -r f; do /bin/bash -n "$f" 2>/dev/null || out="$out$f$NL"; done \
    < <(find "$KIT" -path "$KIT/.git" -prune -o \( -name '*.sh' -o -path "$KIT/.githooks/pre-commit" \) -type f -print)
  eq "모든 .sh가 /bin/bash -n 통과" "$out" ""

  out=""
  while IFS= read -r f; do
    rel=${f#"$KIT"/}
    case $rel in */smoke.d/*|scripts/orch.d/[!_]*|examples/custom-orch.sh) continue ;; esac   # source로만 읽는 파일은 실행 권한이 없어도 된다
    [[ -x $f ]] || out="$out$rel$NL"
  done < <(find "$KIT" -path "$KIT/.git" -prune -o -name '*.sh' -type f -print; echo "$KIT/.githooks/pre-commit")
  eq "실행하는 스크립트는 모두 실행 권한" "$out" ""
  check_not "examples/custom-orch.sh는 source 전용(실행 권한 없음)" test -x "$KIT/examples/custom-orch.sh"

  # 키트 버전: .harness/VERSION == README 상단 버전 표기
  local kv rv
  kv=$(head -1 "$KIT/.harness/VERSION" 2>/dev/null | tr -d '[:space:]')
  rv=$(grep -m1 -oE '버전 \*\*v[0-9][0-9.]*' "$KIT/README.md" | sed 's/.*\*\*v//')
  check ".harness/VERSION 형식 (x.y.z: $kv)" bash -c '[[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]' _ "$kv"
  eq ".harness/VERSION == README 버전" "$rv" "$kv"

  # 문서 상대 링크: README.md·guides/*.md의 ](경로) 가 그 파일 폴더 기준으로 실재한다(#앵커·외부 URL 제외)
  out=""
  local doc dir l tgt
  for doc in "$KIT/README.md" "$KIT"/guides/*.md "$KIT/examples/README.md"; do
    [[ -f $doc ]] || continue
    dir=$(dirname "$doc")
    while IFS= read -r l; do
      tgt=${l#](}; tgt=${tgt%)}; tgt=${tgt%%#*}; tgt=${tgt%% *}
      case $tgt in ""|http://*|https://*|mailto:*) continue ;; esac
      [[ -e $dir/$tgt ]] || out="$out${doc#"$KIT"/} → $tgt$NL"
    done < <(grep -oE '\]\([^)]+\)' "$doc")
  done
  eq "문서 상대 링크 모두 실재" "$out" ""

  # 스크립트·문서가 가리키는 README 절(README "…" · README \"…\" · README '…')이 README 제목에 있다
  out=""
  local ref
  while IFS= read -r ref; do
    [[ -n $ref ]] || continue
    grep -qE "^#+ .*$(printf '%s' "$ref" | sed 's/[][\.*^$(){}?+|/]/\\&/g')" "$KIT/README.md" || out="$out$ref$NL"
  done < <(grep -rhoE "README (\\\\?\"[^\"\\\\]+|'[^']+')" "$KIT/scripts" "$KIT/install.sh" "$KIT/.harness" "$KIT/.githooks" "$KIT/CONTRIBUTING.md" "$KIT/harness.conf" 2>/dev/null \
             | sed -E "s/^README //; s/^\\\\?[\"']//; s/'$//" | LC_ALL=C sort -u)
  eq "README 절 참조 모두 유효" "$out" ""

  lines=$(cat "$KIT/AGENTS.md" "$KIT/.harness/HARNESS.md" | wc -l | tr -d ' ')
  bytes=$(cat "$KIT/AGENTS.md" "$KIT/.harness/HARNESS.md" | wc -c | tr -d ' ')
  check "상시 로드 문서 ≤ 111줄 (현재 $lines)" test "$lines" -le 111
  check "상시 로드 문서 ≤ 10,785바이트 (현재 $bytes)" test "$bytes" -le 10785

  # 개인·사내 흔적 (패턴을 조각으로 만들어 이 파일 자신이 걸리지 않게 하고, tests/는 검색에서 뺀다)
  local pat="(^|[^[:alnum:]_])G""MS|ss""afy|gemini-4-n""eon|gemini-3\\.8|harness-kit-[a-z0-9-]+\\.md|하네스""백업|RETRO""SPECTIVE|/Us""ers/"
  # 배포되는 것은 추적 파일(+ 앞으로 커밋될 수 있는 미추적 파일)뿐이다. gitignore된 실행 산출물(.harness/test.log 등은 절대 경로를 담는다)은 보지 않는다
  if git -C "$KIT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    out=$(cd "$KIT" && git ls-files -z --cached --others --exclude-standard -- . ':!tests' | xargs -0 grep -niE "$pat" -- 2>/dev/null || true)
  else
    out=$(grep -rniE "$pat" "$KIT" --exclude-dir=.git --exclude-dir=tests 2>/dev/null || true)
  fi
  eq "개인·사내 흔적 0건" "$out" ""

  # Bash 3.2(UTF-8 로캘)는 $변수 바로 뒤의 한글·기호를 변수 이름의 일부로 읽어 unbound variable로 끝난다 → ${변수}로 쓴다
  out=$(grep -nE '\$[A-Za-z_][A-Za-z0-9_]*[가-힣·→—…]' "$KIT"/install.sh "$KIT"/.githooks/pre-commit "$KIT"/scripts/*.sh "$KIT"/scripts/orch.d/*.sh "$KIT"/scripts/smoke.d/*.sh 2>/dev/null || true)
  eq "\$변수 바로 뒤에 한글·기호 없음(\${변수}로 쓴다)" "$out" ""
}

t_install_empty() {
  local p out s1 s2 parent_before
  p=$(new_proj empty)
  parent_before=$(ls -A "$TMP/ws")
  s1=$(snap "$p")
  out=$("$KIT/install.sh" "$p" --dry-run 2>&1)
  eq "--dry-run: 대상 폴더 변경 0건" "$(snap "$p")" "$s1"
  eq "--dry-run: 부모 폴더 변경 0건" "$(ls -A "$TMP/ws")" "$parent_before"
  eq "--dry-run: core.hooksPath 미설정" "$(git -C "$p" config --get core.hooksPath || true)" ""
  has "--dry-run: 예정 작업 출력" "$out" "설정 예정: git config core.hooksPath .githooks"

  out=$(install_kit "$p" 2>&1); check "신규 설치 exit 0" test $? -eq 0
  for f in README.md CHANGELOG.md LICENSE CONTRIBUTING.md install.sh packs tests examples guides .github; do
    [[ -e $p/$f ]] && bad "키트 안내문·메타 미복사: $f"
  done
  ok "키트 안내문·메타 미복사 (README·LICENSE·install.sh·packs·tests·examples·guides·.github)"
  check ".harness/VERSION·TROUBLESHOOTING.md 복사" test -f "$p/.harness/VERSION" -a -f "$p/.harness/TROUBLESHOOTING.md"
  check "scripts/configure.sh 복사(실행 권한)" test -x "$p/scripts/configure.sh"
  lacks "키트 자체 .gitignore 미복사" "$(cat "$p/.gitignore")" "*.bak"
  eq ".gitignore 12줄" "$(grep -c . "$p/.gitignore")" "12"
  has_line ".gitignore: .harness/.bak/" "$p/.gitignore" ".harness/.bak/"
  eq "core.hooksPath=.githooks" "$(git -C "$p" config --get core.hooksPath)" ".githooks"
  eq "스택 미감지 → TEST_CMD 빈 값" "$(conf_get "$p" TEST_CMD)" ""
  out=$(cd "$p" && scripts/check.sh 2>&1); check "빈 폴더 check.sh exit 0" test $? -eq 0
  has "check.sh: PASS / 미설정: LINT·ARCH·TEST" "$out" "결과: PASS"
  has "check.sh: 미설정 표시" "$out" "미설정: LINT·ARCH·TEST"
  check_not "test.sh 단독 실행은 TEST_CMD 없으면 실패" bash -c "cd '$p' && scripts/test.sh"
  out=$(cd "$p" && scripts/env-check.sh 2>&1); check "env-check.sh exit 0" test $? -eq 0
  lacks "env-check.sh: 비밀값 누락 경고 없음" "$out" "비밀값 누락"
  eq "--non-interactive: 부모에 .secrets 없음" "$(ls -A "$TMP/ws" | grep -c '^\.secrets$')" "0"

  s1=$(snap "$p"); install_kit "$p" >/dev/null 2>&1
  eq "2회 실행: 파일 변경 0건" "$(snap "$p")" "$s1"
  eq "2회 실행: .gitignore 중복 0건" "$(sort "$p/.gitignore" | uniq -d)" ""
}

t_install_stacks() {
  local p out
  # Gradle + Spring Boot
  p=$(new_proj spring); printf "plugins { id 'org.springframework.boot' version '3.4.0' }\n" >"$p/build.gradle"; touch "$p/gradlew"
  install_kit "$p" >/dev/null 2>&1
  eq "Gradle/Spring: TEST_CMD" "$(conf_get "$p" TEST_CMD)" "./gradlew test --console=plain"
  eq "Gradle/Spring: BUILD_CMD" "$(conf_get "$p" BUILD_CMD)" "./gradlew -q bootJar"
  has "Gradle/Spring: START_CMD" "$(conf_get "$p" START_CMD)" "java -jar"
  [[ -e $p/README.md || -e $p/install.sh ]] && bad "Gradle/Spring: 안내문 미복사" || ok "Gradle/Spring: 안내문 미복사"
  # Gradle 라이브러리 (Spring 아님)
  p=$(new_proj gradlelib); printf "plugins { id 'java-library' }\n" >"$p/build.gradle.kts"
  install_kit "$p" >/dev/null 2>&1
  eq "Gradle(비Spring): TEST_CMD" "$(conf_get "$p" TEST_CMD)" "gradle test --console=plain"
  eq "Gradle(비Spring): START_CMD 빈 값" "$(conf_get "$p" START_CMD)" ""
  # Node: start 있음
  p=$(new_proj nodestart); printf '{"name":"a","scripts":{"test":"vitest run","lint":"eslint .","start":"node s.js"}}\n' >"$p/package.json"
  install_kit "$p" >/dev/null 2>&1
  eq "Node(start 있음): TEST_CMD" "$(conf_get "$p" TEST_CMD)" "npm test"
  eq "Node(start 있음): LINT_CMD" "$(conf_get "$p" LINT_CMD)" "npm run lint"
  eq "Node(start 있음): START_CMD" "$(conf_get "$p" START_CMD)" 'PORT=$PORT npm run start'
  # Node: start 없음 + npm init 기본 test
  p=$(new_proj nodeinit); printf '{\n  "name": "b",\n  "scripts": {\n    "test": "echo \\"Error: no test specified\\" && exit 1"\n  }\n}\n' >"$p/package.json"
  out=$(install_kit "$p" 2>&1)
  eq "Node(npm init 기본): TEST_CMD 빈 값" "$(conf_get "$p" TEST_CMD)" ""
  eq "Node(start 없음): START_CMD 빈 값" "$(conf_get "$p" START_CMD)" ""
  out=$(cd "$p" && scripts/check.sh 2>&1); has "Node(npm init 기본): check.sh PASS" "$out" "결과: PASS"
  # Python + pytest
  p=$(new_proj python); printf 'pytest\nruff\n' >"$p/requirements.txt"
  install_kit "$p" >/dev/null 2>&1
  eq "Python: TEST_CMD" "$(conf_get "$p" TEST_CMD)" "pytest --junitxml=reports/junit.xml"
  eq "Python: LINT_CMD" "$(conf_get "$p" LINT_CMD)" "ruff check ."
  check "Python: .gitignore에 reports/" grep -qxF 'reports/' "$p/.gitignore"
  # Python, pytest 없음
  p=$(new_proj pynotest); printf 'requests\n' >"$p/requirements.txt"
  install_kit "$p" >/dev/null 2>&1
  eq "Python(pytest 없음): TEST_CMD 빈 값" "$(conf_get "$p" TEST_CMD)" ""
  # Go
  p=$(new_proj golang); printf 'module x\n' >"$p/go.mod"
  install_kit "$p" >/dev/null 2>&1
  eq "Go: TEST_CMD" "$(conf_get "$p" TEST_CMD)" "go test ./..."
  # 모노레포
  p=$(new_proj mono); mkdir -p "$p/api" "$p/web"; printf 'pytest\n' >"$p/api/requirements.txt"; printf '{"scripts":{"test":"jest"}}' >"$p/web/package.json"
  out=$(install_kit "$p" 2>&1)
  has "모노레포: stacks.conf 안내" "$out" ".harness/stacks.conf"
  eq "모노레포: harness.conf 자동 채우지 않음" "$(conf_get "$p" TEST_CMD)" ""
  check_not "모노레포(--non-interactive): stacks.conf 만들지 않음" test -e "$p/.harness/stacks.conf"
  # 모노레포 + --write-stacks: stacks.conf 생성, harness.conf에 stack-run.sh 연결
  p=$(new_proj monows); mkdir -p "$p/api" "$p/web"; printf 'pytest\nruff\n' >"$p/api/requirements.txt"; printf '{"scripts":{"test":"jest"}}' >"$p/web/package.json"
  install_kit "$p" --write-stacks >/dev/null 2>&1
  has_line "--write-stacks: api test 줄" "$p/.harness/stacks.conf" "api|test|cd api && pytest --junitxml=../reports/junit-api.xml"
  has_line "--write-stacks: api lint 줄" "$p/.harness/stacks.conf" "api|lint|cd api && ruff check ."
  has_line "--write-stacks: web test 줄" "$p/.harness/stacks.conf" "web|test|cd web && npm test"
  eq "--write-stacks: TEST_CMD 연결" "$(conf_get "$p" TEST_CMD)" "scripts/stack-run.sh test"
  eq "--write-stacks: LINT_CMD 연결" "$(conf_get "$p" LINT_CMD)" "scripts/stack-run.sh lint"
  eq "--write-stacks: TEST_REPORTS" "$(conf_get "$p" TEST_REPORTS)" "reports/junit-api.xml"
  # Rust
  p=$(new_proj rust); printf '[package]\nname = "a"\n' >"$p/Cargo.toml"
  install_kit "$p" >/dev/null 2>&1
  eq "Rust: TEST_CMD" "$(conf_get "$p" TEST_CMD)" "cargo test"
  # 기존 harness.conf는 감지로 덮어쓰지 않는다
  p=$(new_proj hadconf); printf 'module x\n' >"$p/go.mod"; printf 'TEST_CMD="mine"\n' >"$p/harness.conf"
  install_kit "$p" >/dev/null 2>&1
  eq "기존 harness.conf 보존" "$(cat "$p/harness.conf")" 'TEST_CMD="mine"'
}

t_install_packs() {
  local p out
  p=$(new_proj packs)
  out=$(install_kit "$p" --pack ui --pack infra --pack=cli 2>&1); check "--pack ui·infra·cli exit 0" test $? -eq 0
  for f in docs/design-system.md scripts/smoke.d/10-ui-visual.sh .harness/templates/ui-review.md \
           docs/design-infra.md .claude/settings.infra.example.json harness.conf.infra.example \
           scripts/verify-cli.sh harness.conf.cli.example; do
    [[ -f $p/$f ]] || bad "팩 파일 복사: $f"
  done
  ok "팩 파일 복사 (ui·infra·cli)"
  has "팩 안내 출력" "$out" "팩 infra:"
  p=$(new_proj badpack)
  "$KIT/install.sh" "$p" --pack gui >/dev/null 2>&1; eq "잘못된 팩 → exit 2" "$?" "2"
  eq "잘못된 팩 → 아무것도 쓰지 않음" "$(ls -A "$p" | grep -v '^\.git$')" ""
}

t_install_update() {
  local p before out
  p=$(new_proj update); install_kit "$p" >/dev/null 2>&1
  # 예전 버전을 흉내: 키트 소유 파일을 바꾸고, 제거된 파일과 프로젝트 고유 파일을 둔다
  echo "# old" >>"$p/scripts/check.sh"; echo "old" >>"$p/.harness/HARNESS.md"; echo "old" >>"$p/.harness/templates/pr.md"
  echo 'echo neon' >"$p/scripts/neon.sh"; echo 'check 50-mine GET / "" ""' >"$p/scripts/smoke.d/50-mine.sh"
  echo "# custom" >>"$p/scripts/smoke.d/00-boot.sh"; echo "MY RULES" >>"$p/AGENTS.md"; conf_add "$p" 'TEST_CMD="mine"'
  echo 'ROLE_REVIEW="claude/default"' >>"$p/.harness/models.env"; echo "- [ ] mine" >>"$p/.harness/NEXT.md"
  echo "4.4.1" >"$p/.harness/VERSION"
  before=$(cd "$p" && cksum AGENTS.md harness.conf .harness/models.env .harness/NEXT.md .env.example .claude/settings.json scripts/smoke.d/*)
  local s1; s1=$(snap "$p")
  "$KIT/install.sh" "$p" --update --dry-run >/dev/null 2>&1
  eq "--update --dry-run: 변경 0건" "$(snap "$p")" "$s1"
  out=$(install_kit "$p" --update 2>&1); check "--update exit 0" test $? -eq 0
  check "--update: scripts/check.sh 갱신" cmp -s "$KIT/scripts/check.sh" "$p/scripts/check.sh"
  check "--update: HARNESS.md 갱신" cmp -s "$KIT/.harness/HARNESS.md" "$p/.harness/HARNESS.md"
  check "--update: templates/pr.md 갱신" cmp -s "$KIT/.harness/templates/pr.md" "$p/.harness/templates/pr.md"
  local kv bd; kv=$(head -1 "$KIT/.harness/VERSION")
  has "--update: 버전 전환 출력" "$out" "버전: v4.4.1 → v$kv"
  has "--update: 완료 요약에 버전 전환" "$out" "업데이트 완료: v4.4.1 → v$kv"
  check "--update: .harness/VERSION 갱신" cmp -s "$KIT/.harness/VERSION" "$p/.harness/VERSION"
  bd=$(ls -d "$p"/.harness/.bak/*/ 2>/dev/null | head -1); bd=${bd%/}
  check "--update: 백업 폴더 .harness/.bak/<시각>/ 하나" test "$(ls -d "$p"/.harness/.bak/*/ 2>/dev/null | grep -c .)" -eq 1
  has "--update: 백업 위치 안내" "$out" "백업 위치: .harness/.bak/"
  check "--update: 경로 보존 백업 (check.sh·HARNESS.md·pr.md·VERSION)" test -f "$bd/scripts/check.sh" -a -f "$bd/.harness/HARNESS.md" -a -f "$bd/.harness/templates/pr.md" -a -f "$bd/.harness/VERSION"
  check "--update: 백업은 이전 내용" grep -qxF "# old" "$bd/scripts/check.sh"
  check_not "--update: scripts/neon.sh 제거" test -e "$p/scripts/neon.sh"
  check "--update: neon.sh는 .harness/.bak/<시각>/scripts/로 보관" test -f "$bd/scripts/neon.sh"
  eq "--update: 산재 *.bak 파일 0건" "$(cd "$p" && find . -path ./.git -prune -o -type f -name '*.bak' -print)" ""
  check "--update: .harness/.bak/는 gitignore" git -C "$p" check-ignore -q .harness/.bak/x
  eq "--update: 사용자 파일·smoke.d 보존" "$(cd "$p" && cksum AGENTS.md harness.conf .harness/models.env .harness/NEXT.md .env.example .claude/settings.json scripts/smoke.d/*)" "$before"
  out=$(install_kit "$p" --update 2>&1)
  lacks "--update 2회째: 갱신할 파일 없음" "$out" "키트 소유 파일 갱신"
  # VERSION이 없던 예전 설치 → unknown → v<새 버전>
  rm -f "$p/.harness/VERSION"
  out=$(install_kit "$p" --update 2>&1)
  has "--update: VERSION 없음 → unknown → v<새 버전>" "$out" "버전: unknown → v$kv"
  check "--update: 없던 VERSION 새로 복사" test -f "$p/.harness/VERSION"
}

t_install_hooks() {
  local p out
  p=$(new_proj husky); git -C "$p" config core.hooksPath .husky
  out=$(install_kit "$p" 2>&1)
  eq ".husky: core.hooksPath 유지" "$(git -C "$p" config --get core.hooksPath)" ".husky"
  has ".husky: 통합 안내" "$out" ".githooks/pre-commit || exit 1"
  p=$(new_proj gitHooks); printf '#!/bin/sh\nexit 0\n' >"$p/.git/hooks/pre-commit"; chmod +x "$p/.git/hooks/pre-commit"
  out=$(install_kit "$p" 2>&1)
  eq ".git/hooks/pre-commit: core.hooksPath 미설정" "$(git -C "$p" config --get core.hooksPath || true)" ""
  eq ".git/hooks/pre-commit: 기존 훅 유지" "$(cat "$p/.git/hooks/pre-commit")" "$(printf '#!/bin/sh\nexit 0')"
}

t_install_guard() {
  local p out
  check_not "대상이 키트 자신이면 실패" "$KIT/install.sh" "$KIT" --dry-run
  check_not "대상이 키트 하위면 실패" "$KIT/install.sh" "$KIT/scripts" --dry-run
  check_not "대상이 없으면 실패" "$KIT/install.sh" "$TMP/ws/does-not-exist"
  # 비밀 키가 있는 기존 .env.example + 비대화형 → 저장소 밖에 쓰지 않는다
  p=$(new_proj secrets); printf 'API_KEY=\n' >"$p/.env.example"
  out=$(install_kit "$p" 2>&1)
  has "비밀 키 있음 + --non-interactive: 명령만 안내" "$out" "scripts/init-secrets.sh"
  eq "비밀 키 있음 + --non-interactive: 부모 .secrets 미생성" "$(ls -A "$TMP/ws" | grep -c '^\.secrets$')" "0"
  # 키트 폴더의 실행 산출물·개인 파일(메인테이너가 키트 안에서 실측한 흔적)은 복사하지 않는다
  local kc="$TMP/kitcopy"; rsync -a --exclude .git "$KIT/" "$kc/"
  mkdir -p "$kc/.harness/metrics" "$kc/.harness/reviews/.logs"
  echo 'DECIDER_PROVIDER="jev"' >"$kc/.harness/models.local.env"; echo 'X=1' >"$kc/.env"; echo 'X=1' >"$kc/.env.local"
  echo '{}' >"$kc/.harness/metrics/probe-latest.json"; echo 'T1' >"$kc/.harness/reviews/.pending"; echo 'r' >"$kc/.harness/reviews/T1.md"
  echo 'b' >"$kc/scripts/check.sh.bak"
  mkdir -p "$kc/.harness/.bak/20260101-000000"; echo 'd' >"$kc/.harness/.bak/20260101-000000/dummy"
  p=$(new_proj artifacts); "$kc/install.sh" "$p" --non-interactive >/dev/null 2>&1
  for f in .harness/models.local.env .env .env.local .harness/metrics .harness/reviews/.pending .harness/reviews/T1.md scripts/check.sh.bak .harness/.bak; do
    [[ -e $p/$f ]] && bad "키트 실행 산출물 미복사: $f"
  done
  ok "키트 실행 산출물·개인 파일 미복사 (models.local.env·.env*·metrics·리뷰 결과·.bak·.harness/.bak/)"
  eq "키트 .harness/.bak/ 제외: dry-run 목록에도 없음" "$("$kc/install.sh" "$(new_proj artifacts-dry)" --dry-run 2>&1 | grep -c '\.harness/\.bak/2026')" "0"
  # 개인 설정 옵션(--main·--review·--orch): 키트 폴더의 개인 설정(jev)이 섞이지 않는다
  local s1 rc
  p=$(new_proj cfgdry); s1=$(snap "$p")
  out=$("$kc/install.sh" "$p" --dry-run --main antigravity 2>&1); eq "install --dry-run --main: exit 0" "$?" "0"
  eq "install --dry-run --main: 대상 변경 0건" "$(snap "$p")" "$s1"
  has "install --dry-run --main: 예정 내용 출력" "$out" 'MAIN_VENDOR="antigravity"'
  lacks "install --dry-run --main: 키트 폴더 models.local.env 미노출" "$out" "DECIDER_PROVIDER"
  out=$("$kc/install.sh" "$p" --non-interactive --main gemini 2>&1); rc=$?
  eq "install --main gemini: exit 2" "$rc" "2"
  eq "install --main gemini: 대상 변경 0건" "$(snap "$p")" "$s1"
  p=$(new_proj cfgset)
  out=$("$kc/install.sh" "$p" --non-interactive --main codex --review claude/default:medium 2>&1); eq "install --main --review: exit 0" "$?" "0"
  has_line "install --main: models.local.env 생성" "$p/.harness/models.local.env" 'MAIN_VENDOR="codex"'
  has_line "install --review: models.local.env 생성" "$p/.harness/models.local.env" 'ROLE_REVIEW="claude/default:medium"'
  lacks "install --main: 키트 폴더 개인 설정 미복사" "$(cat "$p/.harness/models.local.env")" "DECIDER_PROVIDER"
  eq "install --main: doctor.sh --cli 출력 1회" "$(grep -c '교차 리뷰 CLI:' <<<"$out")" "1"
  out=$("$KIT/install.sh" "$p" --update --main codex 2>&1); rc=$?
  eq "install --update --main: exit 2" "$rc" "2"
  has "install --update --main: 안내" "$out" "--update와 설정 옵션(--main·--review·--orch)은 함께 쓸 수 없음"
  check "키트 실행 산출물 제외해도 .env.example은 복사" test -f "$p/.env.example"
  check "키트 실행 산출물 제외해도 reviews/done/.gitkeep 유지" test -e "$p/.harness/reviews/done/.gitkeep"
  # 키트를 프로젝트 안에 클론한 경우
  p=$(new_proj inside); rsync -a --exclude .git "$KIT/" "$p/harness-kit/"
  out=$(cd "$p" && ./harness-kit/install.sh . --non-interactive 2>&1)
  has "키트가 프로젝트 안: 정리 안내" "$out" "키트가 프로젝트 안"
  check_not "키트가 프로젝트 안: 루트에 README 미복사" test -e "$p/README.md"
}

t_gates() {
  local p out
  p=$(new_proj gates); install_kit "$p" >/dev/null 2>&1; commit_all "$p"
  # check.sh
  cp "$p/harness.conf" "$TMP/conf.orig"
  conf_add "$p" 'LINT_CMD="true"'; conf_add "$p" 'TEST_CMD="echo boom-xyz; exit 3"'
  out=$(cd "$p" && scripts/check.sh 2>&1); eq "check.sh: 실패 TEST → exit 1" "$?" "1"
  has "check.sh: 실패 요약" "$out" "실패: TEST"
  has "check.sh: 오류 줄 표시" "$out" "boom-xyz"
  out=$(cd "$p" && scripts/check.sh --lint 2>&1); check "check.sh --lint: 테스트 생략 PASS" test $? -eq 0
  cp "$TMP/conf.orig" "$p/harness.conf"
  # verify.sh
  (cd "$p" && scripts/verify.sh >/dev/null 2>&1); eq "verify.sh: 미설정 → exit 2" "$?" "2"
  conf_add "$p" "VERIFY_CMD='echo evidence > \"\$VERIFY_OUT/e.txt\"'"
  out=$(cd "$p" && scripts/verify.sh 2>&1); check "verify.sh: VERIFY_CMD 실행 exit 0" test $? -eq 0
  check "verify.sh: summary.md·증거 파일" test -f "$p/.harness/verify/latest/summary.md" -a -f "$p/.harness/verify/latest/e.txt"
  cp "$TMP/conf.orig" "$p/harness.conf"
  # smoke.sh (python3 http.server를 웹 서버로)
  if command -v python3 >/dev/null; then
    local port=$(( 20000 + $$ % 20000 ))
    conf_add "$p" "START_CMD='python3 -m http.server \$PORT --bind 127.0.0.1'"
    conf_add "$p" "SMOKE_PORT=$port"; conf_add "$p" "BOOT_TIMEOUT=20"
    out=$(cd "$p" && scripts/smoke.sh 2>&1); check "smoke.sh: python3 http.server 기동·시나리오 PASS" test $? -eq 0
    check "smoke.sh: summary.md" test -f "$p/.harness/smoke/latest/summary.md"
    out=$(cd "$p" && scripts/verify.sh 2>&1); check "verify.sh: START_CMD만 있으면 smoke.sh로 넘김" test $? -eq 0
    cp "$TMP/conf.orig" "$p/harness.conf"
  else
    echo "  skip smoke.sh (python3 없음)"
  fi
  # stack-run.sh
  mkdir -p "$p/a" "$p/b"; touch "$p/a/x.txt" "$p/b/y.txt"
  printf 'a|test|echo stack-a-ok\nb|test|exit 3\n' >"$p/.harness/stacks.conf"
  commit_all "$p" stacks
  out=$(cd "$p" && scripts/stack-run.sh test --all 2>&1); eq "stack-run.sh: 한 스택 실패 → exit 1" "$?" "1"
  has "stack-run.sh: 성공 스택 표시" "$out" "[stack:a] PASS"
  has "stack-run.sh: 실패 스택 표시" "$out" "[stack:b] FAIL"
  echo "doc" >>"$p/README.md"
  out=$(cd "$p" && scripts/stack-run.sh test 2>&1); check "stack-run.sh: 문서만 변경 → exit 0" test $? -eq 0
  has "stack-run.sh: 문서만 변경 → SKIP" "$out" "SKIP:"
  rm -f "$p/README.md" "$p/.harness/stacks.conf"; rm -rf "$p/a" "$p/b"; commit_all "$p" cleanup
  # pre-commit 훅
  printf 'SECRET=1\n' >"$p/.env"; git -C "$p" add -f .env
  check_not "pre-commit: .env 커밋 차단" git -C "$p" commit -q -m "env"
  git -C "$p" rm -q --cached .env; rm -f "$p/.env"
  printf 'token = "sk-%s"\n' "abcdefghijklmnopqrstuvwxyz0123" >"$p/leak.txt"; git -C "$p" add leak.txt
  check_not "pre-commit: 키 형태 문자열 차단" git -C "$p" commit -q -m "leak"
  git -C "$p" rm -q --cached leak.txt; rm -f "$p/leak.txt"
  echo "ok" >"$p/hello.txt"; git -C "$p" add hello.txt
  check "pre-commit: 일반 파일 커밋 통과" git -C "$p" commit -q -m "hello"
}

t_orch_cli() {
  local p out argv="$TMP/argv"
  p=$(new_proj orch); install_kit "$p" >/dev/null 2>&1; commit_all "$p"
  # 더미 벤더 CLI: 받은 인자를 기록하고 판정이 든 최종 응답을 낸다
  mkdir -p "$TMP/fakecli"
  cat >"$TMP/fakecli/codex" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$HK_ARGV"; out=""; prev=""
for a in "$@"; do [[ $prev == --output-last-message ]] && out=$a; prev=$a; done
cat >/dev/null; printf '# 결과\n판정: PASS\n' >"$out"
EOF
  cat >"$TMP/fakecli/claude" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$HK_ARGV"; cat >/dev/null; printf '# 결과\n판정: PASS\n'
EOF
  chmod +x "$TMP/fakecli/codex" "$TMP/fakecli/claude"
  local P2="$TMP/fakecli:$PATH"
  out=$(cd "$p" && PATH="$P2" HK_ARGV="$argv" scripts/dispatch.sh task T1 "요약" 2>&1); check "dispatch.sh task (codex/default) exit 0" test $? -eq 0
  check "cli: 결과 파일 생성" wait_file "$p/.harness/reviews/T1.md"
  lacks_line "cli: codex/default → -m 생략" "$argv" "-m"
  has "cli: codex read-only 샌드박스" "$(cat "$argv" 2>/dev/null)" "read-only"
  check "cli: codex 세션 미저장 --ephemeral" grep -qxF -- "--ephemeral" "$argv"
  out=$(cd "$p" && PATH="$P2" scripts/review-status.sh 2>&1)
  has "review-status.sh: 판정 읽기" "$out" "판정: PASS"
  lacks "review-status.sh: !! 없으면 가이드 안내 없음" "$out" "TROUBLESHOOTING"
  out=$(cd "$p" && PATH="$P2" scripts/review-status.sh --done T1 2>&1)
  check "review-status.sh --done: done/으로 이동" test -f "$p/.harness/reviews/done/T1.md"
  rm -f "$argv"
  (cd "$p" && PATH="$P2" HK_ARGV="$argv" ROLE_TASK="codex/my-model:low" scripts/dispatch.sh task T2 "요약" >/dev/null 2>&1)
  wait_file "$argv"; has "cli: 지정 모델 → -m my-model" "$(tr '\n' ' ' <"$argv" 2>/dev/null)" " -m my-model "
  # task(LESSON 등)는 worktree에서 완료 리뷰를 읽는다. reviews/는 gitignore라 복사해 줘야 보인다
  local wt; wt=$(awk -F'\t' '$1=="T2"{print $3}' "$p/.harness/reviews/.pending" 2>/dev/null)
  check "task: worktree에 완료 리뷰 복사" test -f "$wt/.harness/reviews/done/T1.md"
  eq "task: 복사한 리뷰는 worktree 변경으로 안 잡힘" "$(git -C "$wt" status --porcelain 2>&1)" ""
  rm -f "$argv"
  (cd "$p" && PATH="$P2" HK_ARGV="$argv" ROLE_TASK="claude/default:high" scripts/dispatch.sh task T3 "요약" >/dev/null 2>&1)
  wait_file "$argv"; lacks_line "cli: claude/default → --model 생략" "$argv" "--model"
  has "cli: claude dontAsk 모드" "$(cat "$argv" 2>/dev/null)" "dontAsk"
  # v4.3: 전역 스킬·MCP를 싣지 않는 컨텍스트 축소 플래그 (MCP 설정은 인라인 빈 JSON 한 인자로)
  local f; for f in --disable-slash-commands --strict-mcp-config --no-session-persistence --no-chrome '{"mcpServers":{}}'; do
    check "cli: claude 컨텍스트 축소 플래그 $f" grep -qxF -- "$f" "$argv"
  done
  has "cli: claude --mcp-config 값 순서" "$(tr '\n' ' ' <"$argv" 2>/dev/null)" ' --mcp-config {"mcpServers":{}} '
  check "cli: claude 결과 파일 생성" wait_file "$p/.harness/reviews/T3.md"

  # 실패 모드: CLI가 0으로 끝나지만 판정 줄 없이 오류·한도 메시지만 낸다 → 결과로 저장하지 않고 !!로 알린다
  mkdir -p "$TMP/fakelimit"
  printf '#!/usr/bin/env bash\ncat >/dev/null; echo "usage limit reached"; exit 0\n' >"$TMP/fakelimit/claude"
  chmod +x "$TMP/fakelimit/claude"
  (cd "$p" && PATH="$TMP/fakelimit:$PATH" ROLE_TASK="claude/default" scripts/dispatch.sh task T4 "요약" >/dev/null 2>&1)
  local i; for ((i = 0; i < 50; i++)); do grep -q '실패' "$p/.harness/reviews/.logs/T4.log" 2>/dev/null && break; sleep 0.2; done
  check_not "cli: 판정 줄 없는 응답은 결과 파일로 저장하지 않음" test -e "$p/.harness/reviews/T4.md"
  out=$(cd "$p" && PATH="$P2" scripts/review-status.sh 2>&1)
  has "review-status.sh: 결과 없음 → !! 재시도 안내" "$out" "!! T4: 에이전트가 끝났는데 결과 파일 없음"
  # 다른 백엔드에서 판정 줄 없는 파일이 남은 경우를 흉내: 끝난 작업(T4)에 판정 없는 결과 파일을 둔다
  echo "usage limit reached" >"$p/.harness/reviews/T4.md"
  out=$(cd "$p" && PATH="$P2" scripts/review-status.sh 2>&1)
  has "review-status.sh: 끝났는데 판정 줄 없음 → !!" "$out" "!! T4: 에이전트가 끝났는데 판정 줄이 없음"
  has "review-status.sh: !! 있으면 문제 해결 가이드 안내" "$out" "참고: .harness/TROUBLESHOOTING.md"
  out=$(cd "$p" && PATH="$P2" ROLE_TASK="gemini/default" scripts/dispatch.sh task T5 "요약" 2>&1)
  has "dispatch.sh: 실패 시 문제 해결 가이드 안내" "$out" "문제 해결 가이드: .harness/TROUBLESHOOTING.md"
  out=$(cd "$p" && PATH="$P2" DRY_RUN=1 scripts/dispatch.sh task T6 "요약" 2>&1)
  lacks "dispatch.sh DRY_RUN: 가이드 안내 없음" "$out" "TROUBLESHOOTING"
  out=$(cd "$p" && PATH="$P2" scripts/dispatch.sh review T7 "bad-range" 2>&1)
  lacks "dispatch.sh: 입력 형식 오류는 가이드 안내 없음" "$out" "TROUBLESHOOTING"
}

# ── 개인 설정 도우미 (scripts/configure.sh) ─────────────────────
t_configure() {
  local p q out rc m0 s1 kc lf
  p=$(new_proj configure); install_kit "$p" >/dev/null 2>&1
  lf="$p/.harness/models.local.env"; m0=$(cksum <"$p/.harness/models.env")
  out=$(cd "$p" && scripts/configure.sh --show 2>&1); eq "configure --show: exit 0" "$?" "0"
  has "configure --show: models.env 기본값과 출처" "$out" "codex/default:medium"
  has "configure --show: 실효 교차 리뷰 슬롯" "$out" "실제 교차 리뷰 슬롯: codex/default:medium"
  out=$(cd "$p" && MAIN_VENDOR=codex scripts/configure.sh --show 2>&1)
  has "configure --show: 같은 벤더면 FALLBACK 사용 표시" "$out" "실제 교차 리뷰 슬롯: claude/default:medium (ROLE_REVIEW가 메인"
  has "configure --show: 환경변수 출처" "$out" "(환경변수)"
  # dry-run: 0변경
  out=$(cd "$p" && scripts/configure.sh --dry-run --main codex --review claude/default:medium 2>&1); eq "configure --dry-run: exit 0" "$?" "0"
  has "configure --dry-run: 예정 내용" "$out" 'ROLE_REVIEW="claude/default:medium"'
  check_not "configure --dry-run: models.local.env 미생성" test -e "$lf"
  # 저장: agy → antigravity 정규화, models.env 무변경, --no-doctor면 확인 생략
  out=$(cd "$p" && scripts/configure.sh --main agy --review claude/default:medium --orch paseo --no-doctor 2>&1); eq "configure 저장: exit 0" "$?" "0"
  has_line "configure: agy → antigravity" "$lf" 'MAIN_VENDOR="antigravity"'
  has_line "configure: ORCH_BACKEND" "$lf" 'ORCH_BACKEND="paseo"'
  eq "configure: models.env 무변경" "$(cksum <"$p/.harness/models.env")" "$m0"
  lacks "configure --no-doctor: doctor.sh 미실행" "$out" "교차 리뷰 CLI:"
  eq "configure: load_models 값 일치" "$(cd "$p" && bash -c 'source scripts/lib.sh; load_models; echo "$MAIN_VENDOR $ROLE_REVIEW $ORCH_BACKEND"')" "antigravity claude/default:medium paseo"
  out=$(cd "$p" && scripts/configure.sh --orch cli 2>&1)
  has "configure 저장 뒤 doctor.sh --cli 실행" "$out" "교차 리뷰 CLI:"
  # 업서트: 사용자 주석·다른 변수 보존, export·중복 정의 정리
  printf '# 내 메모\nexport ROLE_REVIEW=codex/old\nDISPATCH_INLINE_BYTES=16384\nROLE_REVIEW="dup"\n' >"$lf"
  (cd "$p" && scripts/configure.sh --review codex/default:high --no-doctor >/dev/null 2>&1)
  has_line "configure 업서트: 주석 보존" "$lf" "# 내 메모"
  has_line "configure 업서트: 다른 변수 보존" "$lf" "DISPATCH_INLINE_BYTES=16384"
  eq "configure 업서트: export·중복 → 큰따옴표 한 줄" "$(grep -c 'ROLE_REVIEW' "$lf")·$(grep -c '^ROLE_REVIEW="codex/default:high"$' "$lf")" "1·1"
  # 잘못된 입력·상호 배타 옵션 → exit 2, 파일 무변경
  s1=$(cksum <"$lf")
  for args in "--main gemini" "--review google/default" "--review claude/a;id" "--orch nonexistent" "--show --main codex" "--review claude" "--mode loud" "--bogus"; do
    (cd "$p" && scripts/configure.sh $args --no-doctor >/dev/null 2>&1); rc=$?
    eq "configure $args → exit 2" "$rc" "2"
  done
  eq "configure 잘못된 입력: 파일 무변경" "$(cksum <"$lf")" "$s1"
  # thinking 호환성 경고(cli 어댑터 기준, 저장은 한다)
  out=$(cd "$p" && scripts/configure.sh --review codex/default:max --no-doctor 2>&1); eq "configure codex:max: exit 0" "$?" "0"
  has "configure: codex max thinking 경고" "$out" "codex는 max thinking 미지원"
  out=$(cd "$p" && scripts/configure.sh --review claude/default:minimal --no-doctor 2>&1)
  has "configure: claude minimal thinking 경고" "$out" "minimal thinking 미지원"
  out=$(cd "$p" && scripts/configure.sh --main claude --review claude/default:medium --no-doctor 2>&1)
  has "configure: 같은 벤더 리뷰 경고" "$out" "교차 검증이 아님"
  # 환경변수 우선 경고는 ORCH_BACKEND=paseo에서도 출력되어야 한다(cli 조기 반환 회귀)
  out=$(cd "$p" && ROLE_REVIEW="codex/default" scripts/configure.sh --orch paseo --review codex/default:high --no-doctor 2>&1)
  has "configure: paseo에서도 환경변수 우선 경고" "$out" "환경변수 ROLE_REVIEW 가 설정돼 있어"
  # 빈 리뷰 슬롯일 때 --show 포맷
  out=$(cd "$p" && ROLE_REVIEW="" ROLE_REVIEW_FALLBACK="" scripts/configure.sh --show 2>&1)
  has "configure --show: 빈 슬롯 깔끔한 표기" "$out" "실제 교차 리뷰 슬롯: 없음 (메인 "
  lacks "configure --show: 빈 슬롯 쉼표 오표기 없음" "$out" "(, 메인"
  # 의사결정 레이어: jev → URL 자동, 키 안내는 시크릿 파일(.env.example 무변경)
  s1=$(cksum <"$p/.env.example")
  out=$(cd "$p" && scripts/configure.sh --decider jev --mode escalate --no-doctor 2>&1)
  has_line "configure --decider jev: URL 자동" "$lf" 'DECIDER_BASE_URL="https://api.typesafe.ai/v1/systemone"'
  has "configure --decider jev: 시크릿 파일 경로 안내" "$out" "$TMP/ws/.secrets/configure.env"
  eq "configure --decider jev: .env.example 무변경" "$(cksum <"$p/.env.example")" "$s1"
  # --root: 키트 폴더의 개인 설정을 읽지 않고, 시크릿 안내도 대상 기준
  kc="$TMP/kitcopy-cfg"; rsync -a --exclude .git "$KIT/" "$kc/"
  printf 'DECIDER_PROVIDER="jev"\nROLE_REVIEW="kit/leak"\n' >"$kc/.harness/models.local.env"
  q="$TMP/ws/cfgroot"; rm -rf "$q"; mkdir -p "$q"; s1=$(snap "$q")
  out=$("$kc/scripts/configure.sh" --root "$q" --dry-run --no-doctor --main codex --decider jev 2>&1); eq "configure --root --dry-run: exit 0" "$?" "0"
  lacks "configure --root: 키트 local 값 미노출" "$out" "kit/leak"
  has "configure --root: 시크릿 안내는 대상 기준" "$out" "$TMP/ws/.secrets/cfgroot.env"
  eq "configure --root --dry-run: 대상 변경 0건" "$(snap "$q")" "$s1"
  out=$("$kc/scripts/configure.sh" --root "$q" --show 2>&1)
  has "configure --root --show: 대상에 models.env 없으면 키트 기본값" "$out" "models.env(키트 기본)"
  lacks "configure --root --show: 키트 local 값 미노출" "$out" "kit/leak"
  # --reset
  out=$(cd "$p" && scripts/configure.sh --reset --dry-run 2>&1)
  check "configure --reset --dry-run: 파일 유지" test -f "$lf"
  check_not "configure --reset --dry-run: 백업 폴더 미생성" test -e "$p/.harness/.bak"
  out=$(cd "$p" && scripts/configure.sh --reset --no-doctor 2>&1); eq "configure --reset: exit 0" "$?" "0"
  check_not "configure --reset: models.local.env 제거" test -e "$lf"
  check "configure --reset: .harness/.bak/<시각>/.harness/models.local.env 백업" bash -c 'ls "$1"/.harness/.bak/*/.harness/models.local.env >/dev/null 2>&1' _ "$p"
  rm -rf "$p/.harness/.bak"
  out=$(cd "$p" && scripts/configure.sh --reset 2>&1)
  has "configure --reset: 없으면 이미 기본값" "$out" "이미 기본값"
  check_not "configure --reset: 없으면 백업 폴더 미생성" test -e "$p/.harness/.bak"
  # jq 없는 PATH · 대화형(파이프 입력, paseo·벤더 CLI 없는 PATH에서 질문 순서 고정)
  path_without "$TMP/cfg-nocli" jq claude codex agy paseo gemini
  out=$(cd "$p" && PATH="$TMP/cfg-nocli" scripts/configure.sh --main codex --review claude/default:low --no-doctor 2>&1); eq "configure: jq 없는 PATH exit 0" "$?" "0"
  rm -f "$lf"
  out=$(cd "$p" && printf '2\nclaude\n\n\n' | PATH="$TMP/cfg-nocli" scripts/configure.sh --no-doctor 2>&1); eq "configure 대화형: exit 0" "$?" "0"
  has_line "configure 대화형: 메인 codex" "$lf" 'MAIN_VENDOR="codex"'
  has_line "configure 대화형: 리뷰어 claude" "$lf" 'ROLE_REVIEW="claude/default:medium"'
  has_line "configure 대화형: 보조 슬롯도 맞춤" "$lf" 'ROLE_AUDIT="claude/default:high"'
  lacks "configure 대화형: paseo 없으면 오케스트레이터 질문 생략" "$out" "1) cli 2) paseo"
}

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

t_examples() {
  local f n out
  f="$KIT/examples/custom-orch.sh"
  check "examples/custom-orch.sh: bash 문법" /bin/bash -n "$f"
  out=$(bash -c 'source "$1" >/dev/null 2>&1; for fn in orch_available orch_mode orch_run orch_state orch_stop orch_archive; do declare -F "$fn" >/dev/null || echo "$fn"; done' _ "$f")
  eq "examples/custom-orch.sh: 필수 함수 6개 정의" "$out" ""
  for f in "$KIT"/examples/*/AGENTS.md; do
    n=$(wc -l <"$f" | tr -d ' '); check "예시 ${f#"$KIT"/}: 150줄 이하 ($n)" test "$n" -le 150
  done
  for f in "$KIT"/examples/*/harness.conf; do check "예시 ${f#"$KIT"/}: bash 문법" /bin/bash -n "$f"; done
  for f in "$KIT"/examples/*/.harness/stacks.conf; do
    eq "예시 ${f#"$KIT"/}: 모든 줄이 <디렉터리>|<종류>|<명령>" "$(grep -vE '^[[:space:]]*(#|$)' "$f" | grep -vE '^[^|]+\|(lint|arch|test)\|.+' || true)" ""
  done
}

t_doctor() {
  local p out sec="$TMP/doctor-secrets.env"
  p=$(new_proj doctor); printf 'API_KEY=\n' >"$p/.env.example"
  printf 'API_KEY=doctor-secret-value-123456\n' >"$sec"; chmod 644 "$sec"
  out=$(install_kit "$p" 2>&1)
  has "install.sh: 끝에 교차 리뷰 CLI 점검" "$out" "교차 리뷰 CLI:"
  commit_all "$p"
  out=$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/doctor.sh 2>&1); eq "doctor.sh: 시크릿 파일 권한 644 → exit 1" "$?" "1"
  has "doctor.sh: env-check FAIL을 FAIL로 요약" "$out" "[FAIL] 시크릿 점검 FAIL"
  chmod 600 "$sec"
  out=$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/doctor.sh 2>&1); check "doctor.sh: exit 0" test $? -eq 0
  has "doctor.sh: AGENTS.md 자리 표시 경고" "$out" "AGENTS.md에 채우지 않은 자리 표시"
  has "doctor.sh: 훅 연결 확인" "$out" "pre-commit 훅 연결됨"
  has "doctor.sh: 시크릿 점검 요약" "$out" "시크릿 점검"
  has "doctor.sh: 의사결정 레이어 상태" "$out" "의사결정 레이어: 꺼짐"
  has "doctor.sh: 키트 버전 헤더" "$(head -1 <<<"$out")" "harness-kit v$(head -1 "$KIT/.harness/VERSION")"
  has "doctor.sh: WARN 있으면 문제 해결 가이드 안내" "$out" "문제 해결 가이드: .harness/TROUBLESHOOTING.md"
  # Claude 차단 규칙: 빠지면 env-check WARN, doctor는 시크릿 WARN 한 건으로만 센다(내용은 들여 쓴 줄로)
  cp "$p/.claude/settings.json" "$TMP/doctor-settings.json"
  printf '{"permissions":{"deny":["Read(**/.env.example)"]}}\n' >"$p/.claude/settings.json"
  out=$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/env-check.sh 2>&1)
  has "env-check.sh: 시크릿 폴더 deny 없음 경고" "$out" "WARN Claude deny 규칙에 시크릿 폴더 없음"
  has "env-check.sh: .env.example만 있으면 .env deny 없음 경고" "$out" "WARN Claude deny 규칙에 .env 읽기 차단 없음"
  out=$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/doctor.sh 2>&1)
  eq "doctor.sh: 시크릿 WARN 한 줄로만 집계" "$(grep -c '^\[WARN\] .*Claude deny' <<<"$out")" "0"
  has "doctor.sh: env-check 경고 내용 연계" "$out" "· WARN Claude deny 규칙에 .env 읽기 차단 없음"
  printf '{"permissions":{"deny":["Read(.env)","Read(../.secrets/**)"]}}\n' >"$p/.claude/settings.json"
  lacks "env-check.sh: Read(.env) 인정" "$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/env-check.sh 2>&1)" "Claude deny"
  printf '{"permissions":{"deny":["Read(**/.env*)","Read(../.secrets/**)"]}}\n' >"$p/.claude/settings.json"
  lacks "env-check.sh: Read(**/.env*) 인정" "$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/env-check.sh 2>&1)" "Claude deny"
  printf '{}\n' >"$p/.claude/settings.json"; mkdir -p "$HOME/.claude"; cp "$TMP/doctor-settings.json" "$HOME/.claude/settings.json"
  lacks "env-check.sh: 전역 설정에 있으면 경고 없음" "$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/env-check.sh 2>&1)" "Claude deny"
  rm -f "$HOME/.claude/settings.json"; cp "$TMP/doctor-settings.json" "$p/.claude/settings.json"
  lacks "doctor.sh: 시크릿 값 미노출" "$out" "doctor-secret-value-123456"
  # CLI: codex가 없고 agy(Antigravity)만 있으면 → antigravity 슬롯으로 바꾸는 models.local.env 예시
  path_without "$TMP/nocli" claude codex agy gemini
  mkdir -p "$TMP/onlyagy"; printf '#!/bin/sh\nexit 0\n' >"$TMP/onlyagy/agy"; chmod +x "$TMP/onlyagy/agy"
  out=$(cd "$p" && PATH="$TMP/onlyagy:$TMP/nocli" scripts/doctor.sh --cli 2>&1)
  has "doctor.sh --cli: 교차 리뷰 CLI 없음 경고" "$out" "교차 리뷰 CLI 'codex'가 없음"
  has "doctor.sh --cli: 빈 출력 CLI는 version unknown" "$out" "agy version unknown"
  lacks "doctor.sh --cli: 문제 해결 가이드 줄 없음" "$out" "문제 해결 가이드"
  has "doctor.sh --cli: 설치된 agy로 antigravity 슬롯 예시" "$out" 'ROLE_REVIEW="antigravity/default:medium"'
  mkdir -p "$TMP/vercli"; printf '#!/bin/sh\necho "codex-cli 9.9.9"\necho "second line"\n' >"$TMP/vercli/codex"; chmod +x "$TMP/vercli/codex"
  out=$(cd "$p" && PATH="$TMP/vercli:$TMP/onlyagy:$TMP/nocli" scripts/doctor.sh --cli 2>&1)
  has "doctor.sh --cli: 설치 CLI 버전 첫 줄" "$out" "codex codex-cli 9.9.9"
  lacks "doctor.sh --cli: 버전 둘째 줄은 생략" "$out" "second line"
  out=$(cd "$p" && PATH="$TMP/onlyagy:$TMP/nocli" ROLE_REVIEW="gemini/default" scripts/doctor.sh --cli 2>&1)
  has "doctor.sh --cli: gemini 슬롯 지원 종료 안내" "$out" "지원 종료(Gemini CLI)"
  # 예전 gemini 바이너리가 남아 있어도 지원 종료로 보고, 바꿀 예시를 보여 준다(보조 슬롯 포함)
  printf '#!/bin/sh\nexit 0\n' >"$TMP/onlyagy/gemini"; chmod +x "$TMP/onlyagy/gemini"
  out=$(cd "$p" && PATH="$TMP/onlyagy:$TMP/nocli" ROLE_REVIEW="gemini/default" ROLE_AUDIT="gemini/default:high" scripts/doctor.sh --cli 2>&1)
  has "doctor.sh --cli: gemini 바이너리 있어도 리뷰 슬롯 지원 종료" "$out" "리뷰 슬롯 'gemini/default'는 지원 종료"
  has "doctor.sh --cli: gemini 바이너리 있어도 보조 슬롯 지원 종료" "$out" "지원 종료(Gemini CLI) 슬롯: ROLE_AUDIT"
  has "doctor.sh --cli: gemini 바이너리 있어도 바꿀 예시" "$out" 'ROLE_REVIEW="antigravity/default:medium"'
  rm -f "$TMP/onlyagy/gemini"
  out=$(cd "$p" && PATH="$TMP/nocli" scripts/doctor.sh --cli 2>&1)
  has "doctor.sh --cli: 다른 벤더 CLI 없음 안내" "$out" "다른 벤더 CLI"
  out=$(cd "$p" && PATH="$TMP/nocli" scripts/doctor.sh 2>&1); check "doctor.sh: jq·CLI 없는 PATH에서도 exit 0" test $? -eq 0

  # v4.4.1 외부 스킬 감지: 호스트 전역 스킬과 격리한 HOME에서 본다
  local fh="$TMP/fakehome" i
  mkskill() { mkdir -p "$1"; printf -- '---\nname: %s\ndescription: test\n---\n%s\n' "${1##*/}" "${2:-body}" >"$1/SKILL.md"; }
  dr() { (cd "$p" && HOME="$fh" CODEX_HOME="$fh/.codex" HARNESS_SECRET_FILE="$sec" "$@" scripts/doctor.sh 2>&1); }
  mkdir -p "$fh"
  out=$(dr env); has "doctor.sh 스킬: 없음 → 충돌·미연결 없음" "$out" "외부 스킬: 충돌·미연결 없음"
  mkskill "$fh/.agents/skills/poteto-mode"
  out=$(dr env); check "doctor.sh 스킬: 충돌 스킬은 WARN이라 exit 0" test $? -eq 0
  has "doctor.sh 스킬: 충돌 스킬 경고" "$out" "하네스와 충돌하는 외부 스킬"
  has "doctor.sh 스킬: 충돌 스킬 경로 표시" "$out" "poteto-mode ($fh/.agents/skills/poteto-mode)"
  rm -rf "$fh/.agents"
  mkskill "$fh/.codex/skills/swarm"
  out=$(dr env); has "doctor.sh 스킬: \$CODEX_HOME/skills도 탐색" "$out" "swarm ($fh/.codex/skills/swarm)"
  rm -rf "$fh/.codex"
  mkskill "$fh/.claude/plugins/cache/mk/pstack/1.0/skills/poteto-mode"
  out=$(dr env); has "doctor.sh 스킬: Claude 플러그인 캐시도 탐색" "$out" "poteto-mode ($fh/.claude/plugins/cache/mk/pstack/1.0/skills/poteto-mode)"
  rm -rf "$fh/.claude"
  mkskill "$fh/.claude/skills/code-review" "Generic review checklist."
  out=$(dr env); lacks "doctor.sh 스킬: 흔한 이름 code-review는 이름만으로 경고하지 않음" "$out" "하네스와 충돌하는 외부 스킬"
  mkskill "$fh/.claude/skills/code-review" "Two-axis review of the diff. Runs both reviews in parallel sub-agents."
  out=$(dr env); has "doctor.sh 스킬: 맷 포콕 code-review는 판별 문자열로 경고" "$out" "code-review ($fh/.claude/skills/code-review)"
  rm -rf "$fh/.claude"
  mkskill "$p/.cursor/skills/verify-app"
  out=$(dr env); has "doctor.sh 스킬: verify-* 있는데 VERIFY_CMD·START_CMD 비어 있음 → 경고" "$out" "검증 스킬이 있지만 harness.conf"
  cp "$p/harness.conf" "$TMP/doctor-harness.conf"
  sed 's|^VERIFY_CMD=.*|VERIFY_CMD="true"|' "$TMP/doctor-harness.conf" >"$p/harness.conf"
  out=$(dr env); lacks "doctor.sh 스킬: VERIFY_CMD 설정 → 검증 스킬 경고 없음" "$out" "검증 스킬이 있지만"
  cp "$TMP/doctor-harness.conf" "$p/harness.conf"; rm -rf "$p/.cursor"
  for ((i = 1; i <= 20; i++)); do mkskill "$fh/.agents/skills/s$i"; done
  out=$(dr env ROLE_REVIEW="codex/default"); has "doctor.sh 스킬: codex 리뷰어 + 전역 스킬 20개 → 경고" "$out" "리뷰어(codex)가 읽는 전역 스킬 20개"
  lacks "doctor.sh 스킬: 20개+ 경고 때 [OK] 함께 출력 안 함" "$out" "외부 스킬: 충돌·미연결 없음"
  mkskill "$fh/.codex/skills/c1"
  out=$(dr env ROLE_REVIEW="codex/default"); has "doctor.sh 스킬: CODEX_HOME 격리 (\$fh/.codex/skills 합산)" "$out" "리뷰어(codex)가 읽는 전역 스킬 21개"
  rm -rf "$fh/.codex"
  out=$(dr env ROLE_REVIEW="antigravity/default"); has "doctor.sh 스킬: agy 리뷰어도 경고" "$out" "리뷰어(agy)가 읽는 전역 스킬 20개"
  out=$(dr env MAIN_VENDOR="codex" ROLE_REVIEW="codex/default" ROLE_REVIEW_FALLBACK="claude/default"); lacks "doctor.sh 스킬: claude 리뷰어면 경고 없음" "$out" "가 읽는 전역 스킬"
  rm -rf "$fh/.agents/skills/s20"
  out=$(dr env ROLE_REVIEW="codex/default"); lacks "doctor.sh 스킬: 19개면 경고 없음" "$out" "가 읽는 전역 스킬"
  rm -rf "$fh"
}

# ── 의사결정 레이어 ─────────────────────────────────────────────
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

t_decider_off() {
  local p out g row
  p=$(new_proj decoff); install_kit "$p" >/dev/null 2>&1; commit_all "$p"
  code_commit "$p" src/a.js 1
  # 1. none: v4.0 규칙 결과 그대로, curl 호출 0회
  mkdir -p "$TMP/stubcurl"; printf '#!/usr/bin/env bash\necho "$@" >>"%s/curl.log"; exit 7\n' "$TMP" >"$TMP/stubcurl/curl"
  chmod +x "$TMP/stubcurl/curl"
  out=$(cd "$p" && PATH="$TMP/stubcurl:$PATH" scripts/gate-commit.sh HEAD~1..HEAD 2>&1)
  eq "none: gate-commit 규칙 결과(v4.0과 같음)" "$out" '{"review_tier":"low","run_smoke":true,"touches_privileged":false,"touches_contract":false,"reason":"작은 변경 (1줄)"}'
  check_not "none: curl 호출 0회" test -e "$TMP/curl.log"
  has "none: decisions.jsonl provider=none" "$(tail -1 "$p/.harness/metrics/decisions.jsonl")" '"provider":"none"'
  # 테스트·CI만 바뀐 커밋 → 스모크 생략(리뷰 강도는 크기 규칙), 섞인 커밋은 스모크 유지
  code_commit "$p" src/test/OrderTest.java 3
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1)
  has "테스트만 변경 → 스모크 생략" "$out" '"review_tier":"low","run_smoke":false'
  has "테스트만 변경 → 이유 표시" "$out" "테스트·CI만 변경"
  mkdir -p "$p/.github/workflows"; echo 'on: push' >"$p/.github/workflows/ci.yml"; commit_all "$p" ci
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1); has "CI만 변경 → 스모크 생략" "$out" '"run_smoke":false'
  echo 'export const m = 1;' >>"$p/src/a.js"; echo 'x' >>"$p/src/test/OrderTest.java"; commit_all "$p" mixed
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1); has "코드+테스트 변경 → 스모크 유지" "$out" '"run_smoke":true'
  # 대형 diff(64KB 초과): 파이프 SIGPIPE로 "주석만 변경" 오판·중단이 없어야 한다
  big_commit "$p" src/big.js 4000
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1); check "대형 diff(none): exit 0" test $? -eq 0
  has "대형 diff(none): medium" "$out" '"review_tier":"medium"'
  lacks "대형 diff(none): 주석만 변경으로 오판하지 않음" "$out" "주석"
  # docs 아래 이미지만 → 문서로 본다 / loadtest만 → 테스트로 본다 / GATE_TEST_RE로 테스트 경로를 바꿀 수 있다
  mkdir -p "$p/docs/img"; printf 'PNG' >"$p/docs/img/a.png"; commit_all "$p" docimg
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1); has "docs 이미지만 → skip" "$out" '"review_tier":"skip"'
  code_commit "$p" loadtest/k6/s1.js 3
  out=$(cd "$p" && scripts/gate-commit.sh HEAD~1..HEAD 2>&1); has "loadtest만 → 스모크 생략" "$out" '"run_smoke":false'
  code_commit "$p" qa/check.js 3
  out=$(cd "$p" && GATE_TEST_RE='(^|/)qa/' scripts/gate-commit.sh HEAD~1..HEAD 2>&1); has "GATE_TEST_RE 덮어쓰기" "$out" '"run_smoke":false'
  code_commit "$p" src/a2.js 1
  # 2. jq 없이: PATH에서 jq만 뺀 bin
  mkdir -p "$TMP/nojq"
  local d f
  local IFS_OLD=$IFS; IFS=:
  for d in $PATH; do
    [[ -d $d ]] || continue
    for f in "$d"/*; do
      [[ -x $f && ! -d $f && ${f##*/} != jq && ! -e "$TMP/nojq/${f##*/}" ]] && ln -s "$f" "$TMP/nojq/${f##*/}"
    done
  done
  IFS=$IFS_OLD
  out=$(cd "$p" && PATH="$TMP/nojq" scripts/gate-commit.sh HEAD~1..HEAD 2>&1); check "jq 없음: gate-commit.sh 성공" test $? -eq 0
  out=$(cd "$p" && echo '{"questions":[]}' | PATH="$TMP/nojq" scripts/decide.sh 2>&1); check "jq 없음: decide.sh(none) 성공" test $? -eq 0
  has "jq 없음: decide.sh(none) provider=none" "$out" '"provider":"none"'
  out=$(cd "$p" && PATH="$TMP/nojq" DRY_RUN=1 scripts/dispatch.sh review D0 HEAD~1..HEAD --auto 2>&1); check "jq 없음: dispatch.sh review --auto(DRY_RUN) 성공" test $? -eq 0
  out=$(cd "$p" && PATH="$TMP/nojq" scripts/review-status.sh 2>&1); check "jq 없음: review-status.sh 성공" test $? -eq 0
  # 3. jev인데 키·URL 없음 → 규칙 폴백, 디스패치는 그대로
  out=$(cd "$p" && echo '{"questions":[{"id":"a","type":"bool","default":true}]}' | DECIDER_PROVIDER=jev scripts/decide.sh 2>/dev/null)
  has "키 없음: none 폴백" "$out" '"provider":"none","model":null,"fallback":true'
  has "키 없음: default 사용" "$out" '"answers":{"a":true}'
  out=$(cd "$p" && DECIDER_PROVIDER=jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "키 없음: gate-commit 규칙 결과" "$out" '"review_tier":"low"'
  fake_codex
  out=$(cd "$p" && PATH="$TMP/fakecodex:$PATH" DECIDER_PROVIDER=jev scripts/dispatch.sh review K1 HEAD~1..HEAD 2>&1)
  check "키 없음: dispatch.sh review(기록용 호출 포함) exit 0" test $? -eq 0
  check "키 없음: 리뷰 결과 도착" wait_file "$p/.harness/reviews/K1.md"
  has "키 없음: 기록용 호출에 리뷰 ID" "$(grep '"id":"K1"' "$p/.harness/metrics/decisions.jsonl" | tail -1)" '"reason":"no_api_key"'
  # 4. env-check: DECIDER_API_KEY 없음은 실패가 아니다
  out=$(cd "$p" && scripts/env-check.sh 2>&1); check "env-check.sh: DECIDER_API_KEY 없어도 exit 0" test $? -eq 0
  # 5. none에서 --probe → 안내 후 exit 1
  out=$(cd "$p" && scripts/decide.sh --probe 2>&1); eq "none에서 --probe → exit 1" "$?" "1"
  has "none에서 --probe → 꺼짐 안내" "$out" "의사결정 레이어 꺼짐"
  # 6. 진리표 (apply_signals) — 인자: tier smoke priv contract has_code runtime auth shared contract_sig errh smoke_skip_ok
  g="$p/scripts/gate-commit.sh"
  while IFS='|' read -r row want; do
    eq "진리표: $row → $want" "$("$g" --table $row)" "$want"
  done <<'EOF'
low true false false true u y u u u n|high true false
medium true false false true u u y u u n|high true false
low true false false true u u u y u n|medium true true
low true false false true u u u u y n|medium true false
medium true false false true n n n n n n|low true false
medium true false false true n n n n y n|medium true false
medium true false false true u n n n n n|medium true false
low true false false true n n n n n n|low true false
medium true false false true n n n n n y|low false false
medium true false false true u u u u u y|medium false false
low true true false true n n n n n y|high true false
medium true false true true n n n n n y|medium false true
low true false false true u u u u u u|low true false
skip false false false true n n n n n n|low false false
EOF
}

t_decider_jev() {
  if ! command -v python3 >/dev/null || ! command -v jq >/dev/null; then echo "  skip decider_jev (python3·jq 필요)"; return; fi
  local p out n n0 fx port=$(( 41000 + $$ % 20000 )) mock="$TMP/mock" sec="$TMP/dec-secrets.env" i
  fx=$(ls "$KIT"/tests/fixtures/decider/systemone-*.json | grep -v 'systemone-request' | head -1)
  [[ -n $fx ]] || { bad "픽스처 없음: tests/fixtures/decider/systemone-*.json"; return; }
  mkdir -p "$mock"
  python3 -I "$KIT/tests/decider-mock.py" "$port" "$mock" >/dev/null 2>&1 & MOCK_PID=$!
  for ((i = 0; i < 50; i++)); do curl -sf "http://127.0.0.1:$port/v1/models" >/dev/null 2>&1 && break; sleep 0.1; done
  printf '%s\n' 'DB_PASSWORD=a+b[1]*$secret!' 'WEIRD=p"q\r\s-0123' >"$sec"
  p=$(new_proj decjev); install_kit "$p" >/dev/null 2>&1; commit_all "$p"
  # jev <명령...>: mock·더미 시크릿으로 실행 (키는 환경변수로만 준다)
  jev() { (cd "$p" && DECIDER_PROVIDER=jev DECIDER_BASE_URL="http://127.0.0.1:$port/v1/systemone" DECIDER_API_KEY=envkey-0123456789abc \
            HARNESS_SECRET_FILE="$sec" DECIDER_MODE=${MODE:-shadow} "$@"); }
  # resp "<id>=<p> ...": 픽스처의 noul 답을 틀로 응답을 만든다(실측 픽스처로 바꾸면 그 형태를 그대로 따른다)
  resp() { jq --arg spec "$1" 'first(.answers[] | select(.type == "noul")) as $t
             | {model, usage, answers: ($spec | split(" ") | map(split("=")) | map({(.[0]): ($t + {noul: (.[1] | tonumber)})}) | add)}' "$fx" >"$mock/response.json"; }
  last_req() { cat "$mock/req-$(cat "$mock/count")".json; }
  last_dec() { tail -1 "$p/.harness/metrics/decisions.jsonl"; }
  local LOW="changes_runtime_behavior=0.05 touches_auth_or_permissions=0.02 changes_shared_state=0.03 changes_external_contract=0.02 changes_exception_handling=0.1 changes_input_validation=0.1"

  # 1. 요청 스키마
  code_commit "$p" src/a.js 3; resp "$LOW"
  out=$(jev scripts/gate-commit.sh HEAD~1..HEAD 2>&1); check "jev: gate-commit exit 0" test $? -eq 0
  check "요청: 최상위 키는 model·state·questions뿐" jq -e 'keys == ["model","questions","state"]' "$mock/req-1.json"
  check "요청: questions는 ID 키 객체, type·instructions 규격" jq -e '(.questions | type == "object") and ([.questions[] | (.type == "noul" or .type == "choice" or .type == "score") and (.instructions | type == "string")] | all)' "$mock/req-1.json"
  check "요청: 내부 전용 필드·response_format 없음" jq -e '[.. | objects | has("default") or has("true_min") or has("false_max") or has("min_top_p") or has("response_format") or has("id")] | any | not' "$mock/req-1.json"
  check "요청: state에 range 없음, known_facts 있음" jq -e '(.state | has("range") | not) and (.state.known_facts | type == "object")' "$mock/req-1.json"
  lacks "요청: TypeSafe-Danger-Zone 헤더 없음" "$(cat "$mock/hdr-1.txt")" "TypeSafe-Danger-Zone"
  has "jev: decisions.jsonl에 model 기록" "$(last_dec)" '"model":"'
  has "jev: decisions.jsonl에 질문 버전 기록(gate-questions.json version)" "$(last_dec)" '"questions_version":1,'
  # 테스트 파일은 발췌에서 빼고 경로만 알린다. 테스트만 바뀌면 묻지 않는다
  echo 'export const keep = 1;' >>"$p/src/a.js"; mkdir -p "$p/src/test"; echo 'const TESTONLYMARK = 1;' >"$p/src/test/a.test.js"; commit_all "$p" mixed
  jev scripts/gate-commit.sh HEAD~1..HEAD >/dev/null 2>&1
  lacks "섞인 커밋: 테스트 파일 내용은 발췌에 없음" "$(last_req | jq -r '.state.diff_excerpt')" "TESTONLYMARK"
  has "섞인 커밋: 코드 파일 내용은 발췌에 있음" "$(last_req | jq -r '.state.diff_excerpt')" "keep"
  has "섞인 커밋: 테스트 경로는 known_facts에" "$(last_req | jq -c '.state.known_facts.test_paths')" "src/test/a.test.js"
  n0=$(cat "$mock/count"); echo 'const t2 = 2;' >>"$p/src/test/a.test.js"; commit_all "$p" testonly
  out=$(jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null)
  eq "테스트만 변경: Jev에 묻지 않음" "$(cat "$mock/count")" "$n0"
  has "테스트만 변경: 스모크 생략" "$out" '"run_smoke":false'
  # 대형 diff: 발췌 단계에서 중단되지 않고 12KB로 잘린다
  big_commit "$p" src/big.js 4000
  out=$(jev scripts/gate-commit.sh HEAD~1..HEAD 2>&1); check "대형 diff(jev): exit 0" test $? -eq 0
  check "대형 diff(jev): 발췌 ≤ 12KB, diff_truncated" jq -e '(.state.diff_excerpt | utf8bytelength) <= 12288 and .state.diff_truncated == true' <<<"$(last_req)"
  # lockfile만 → 발췌가 비므로 묻지 않는다
  n0=$(cat "$mock/count"); echo '{"lockfileVersion": 3}' >"$p/package-lock.json"; commit_all "$p" lock
  jev scripts/gate-commit.sh HEAD~1..HEAD >/dev/null 2>&1
  eq "lockfile만: Jev에 묻지 않음" "$(cat "$mock/count")" "$n0"
  has "lockfile만: 사유 기록" "$(last_dec)" '"reason":"empty_excerpt"'

  # 2. 레닥션
  mkdir -p "$p/src"; cat >"$p/src/leak.js" <<'EOF'
const a = 'a+b[1]*$secret!';
const w = 'p"q\r\s-0123';
const k = 'envkey-0123456789abc';
const g = 'ghp_abcdefghijklmnopqrstuvwxyz012345';
const h = 'Bearer abcdefghijklmnopqrstuvwxyz0123';
const cfg = { password: "abcd1234zz" };
EOF
  commit_all "$p" leak
  jev scripts/gate-commit.sh HEAD~1..HEAD >/dev/null 2>&1
  out=$(last_req | jq -r '.. | strings')
  for i in 'a+b[1]*$secret!' 'p"q\r\s-0123' 'envkey-0123456789abc' 'ghp_abcdefghijklmnopqrstuvwxyz012345' 'abcdefghijklmnopqrstuvwxyz0123' 'abcd1234zz'; do
    lacks "레닥션: 본문에 없음 — $i" "$out" "$i"
  done
  has "레닥션: [REDACTED]로 치환" "$out" "[REDACTED]"
  has "레닥션: 폴백 없이 전송" "$(last_dec)" '"fallback":false'
  n0=$(cat "$mock/count")
  out=$(jq -n '{state: {"a+b[1]*$secret!": 1}, questions: [{id: "q", type: "bool", default: true}]}' | jev scripts/decide.sh 2>&1)
  has "레닥션: 객체 키에 남은 시크릿 → 전송 중단" "$out" '"reason":"redaction_failed"'
  eq "레닥션 실패: mock 요청 0건" "$(cat "$mock/count")" "$n0"
  # 사후 검사 대상이 커도(64KB 초과) 파싱된 형태로만 보이는 시크릿을 놓치지 않는다
  out=$(awk 'BEGIN { for (i = 0; i < 2000; i++) printf "padding-padding-padding-padding-padding-padding-padding-%d ", i }' \
        | jq -Rn --arg k 'p"q\r\s-0123' '{state: {($k): 1, z: input}, questions: [{id: "q", type: "bool", default: true}]}' | jev scripts/decide.sh 2>&1)
  has "레닥션: 큰 본문에서도 키에 남은 시크릿 → 전송 중단" "$out" '"reason":"redaction_failed"'

  # 3. 파싱·판정 (decide.sh 직접)
  local want why QB='{"state":{},"questions":[{"id":"b","type":"bool","default":"D","true_min":0.7,"false_max":0.3}]}'
  for i in "0.75|true|" "0.25|false|" "0.5|\"D\"|uncertain"; do
    IFS='|' read -r n want why <<<"$i"
    resp "b=$n"; out=$(jev scripts/decide.sh <<<"$QB" 2>/dev/null)
    eq "noul p=$n → $want" "$(jq -c '.answers.b' <<<"$out")" "$want"
    [[ -z $why ]] || eq "noul p=$n → why=$why" "$(jq -r '.meta.b.why' <<<"$out")" "$why"
  done
  local QC='{"state":{},"questions":[{"id":"c","type":"enum","criteria":{"x":"X","y":"Y"},"default":"y","min_top_p":0.7}]}'
  jq 'first(.answers[] | select(.type == "choice")) as $t | {model, usage, answers: {c: ($t + {choice: "x", probabilities: {x: 0.8, y: 0.2}})}}' "$fx" >"$mock/response.json"
  eq "choice top_p 0.8 ≥ 0.7 → 채택" "$(jev scripts/decide.sh <<<"$QC" 2>/dev/null | jq -r '.answers.c')" "x"
  jq 'first(.answers[] | select(.type == "choice")) as $t | {model, usage, answers: {c: ($t + {choice: "x", probabilities: {x: 0.6, y: 0.4}})}}' "$fx" >"$mock/response.json"
  eq "choice top_p 0.6 < 0.7 → default" "$(jev scripts/decide.sh <<<"$QC" 2>/dev/null | jq -r '.answers.c')" "y"
  local QS='{"state":{},"questions":[{"id":"s","type":"score","criteria":["a","b","c","d","e"],"default":2}]}'
  jq 'first(.answers[] | select(.type == "score")) as $t | {model, usage, answers: {s: ($t + {score: 3.4})}}' "$fx" >"$mock/response.json"
  out=$(jev scripts/decide.sh <<<"$QS" 2>/dev/null)
  eq "score 3.4(0 기준) → 채택" "$(jq -c '.answers.s' <<<"$out")" "3.4"
  check "출력: model·usage·latency_ms" jq -e '.model != null and .usage != null and (.latency_ms | type == "number")' <<<"$out"
  jq 'first(.answers[] | select(.type == "score")) as $t | {model, usage, answers: {s: ($t + {score: 7})}}' "$fx" >"$mock/response.json"
  eq "score 범위 밖(7) → invalid·default" "$(jev scripts/decide.sh <<<"$QS" 2>/dev/null | jq -c '[.answers.s, .meta.s.why]')" '[2,"invalid"]'
  jq 'first(.answers[] | select(.type == "choice")) as $t | {model, usage, answers: {b: $t}}' "$fx" >"$mock/response.json"
  eq "응답 type 불일치 → invalid" "$(jev scripts/decide.sh <<<"$QB" 2>/dev/null | jq -r '.meta.b.why')" "invalid"

  # 4·5. 진리표 연동 · 섀도/enforce
  printf 'openapi: 3.0.0\n' >"$p/openapi.yaml"; commit_all "$p" contract; resp "$LOW"
  out=$(MODE=enforce jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "enforce: 계약 파일 + 신호 전부 no → medium 유지" "$out" '"review_tier":"medium"'
  mkdir -p "$p/scripts"; echo 'echo x' >"$p/scripts/x.sh"; commit_all "$p" priv
  out=$(MODE=enforce jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "enforce: privileged → high" "$out" '"review_tier":"high"'
  code_commit "$p" src/big.js 50
  out=$(jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "shadow: 출력은 규칙(medium)" "$out" '"review_tier":"medium","run_smoke":true'
  out=$(last_dec)
  has "shadow: 하향 기록" "$out" '"tier_direction":"down"'
  has "shadow: 스모크 생략 동시 기록" "$out" '"smoke_skip":true'
  has "shadow: candidate low" "$out" '"candidate":{"review_tier":"low","run_smoke":false}'
  has "shadow: kind·range_sha" "$out" '"kind":"commit_review_routing"'
  out=$(MODE=enforce jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "enforce: 하향·스모크 생략 반영" "$out" '"review_tier":"low","run_smoke":false'
  out=$(MODE=escalate jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "escalate: 하향·스모크 생략은 반영하지 않음" "$out" '"review_tier":"medium","run_smoke":true'
  resp "changes_runtime_behavior=0.9 touches_auth_or_permissions=0.02 changes_shared_state=0.9 changes_external_contract=0.02 changes_exception_handling=0.1 changes_input_validation=0.1"
  out=$(MODE=escalate jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "escalate: 공유 상태 → high 반영" "$out" '"review_tier":"high"'
  has "escalate: 이유에 모드 표시" "$out" "escalate"
  code_commit "$p" src/small.js 3
  resp "changes_runtime_behavior=0.9 touches_auth_or_permissions=0.02 changes_shared_state=0.1 changes_external_contract=0.02 changes_exception_handling=0.9 changes_input_validation=0.1"
  out=$(MODE=escalate jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "escalate: 예외 처리만 yes → low에서 medium" "$out" '"review_tier":"medium"'
  resp "changes_runtime_behavior=0.9 touches_auth_or_permissions=0.02 changes_shared_state=0.1 changes_external_contract=0.02 changes_exception_handling=0.1 changes_input_validation=0.9"
  out=$(MODE=escalate jev scripts/gate-commit.sh HEAD~1..HEAD 2>/dev/null); has "escalate: 입력 검증만 yes → medium" "$out" '"review_tier":"medium"'
  resp "$LOW"; code_commit "$p" src/big2.js 50
  n0=$(cat "$mock/count"); n=$(wc -l <"$p/.harness/metrics/decisions.jsonl")
  DRY_RUN=1 jev scripts/dispatch.sh review DR1 HEAD~1..HEAD >/dev/null 2>&1
  DRY_RUN=1 jev scripts/dispatch.sh review DR2 HEAD~1..HEAD --auto >/dev/null 2>&1
  eq "DRY_RUN: mock 요청 0건" "$(cat "$mock/count")" "$n0"
  eq "DRY_RUN: decisions.jsonl 그대로" "$(wc -l <"$p/.harness/metrics/decisions.jsonl")" "$n"

  # 6. 조인 키: 같은 HEAD~1..HEAD 문자열이라도 리뷰 ID·SHA로 구분된다
  fake_codex
  code_commit "$p" src/j1.js 2
  PATH="$TMP/fakecodex:$PATH" jev scripts/dispatch.sh review J1 HEAD~1..HEAD >/dev/null 2>&1
  code_commit "$p" src/j2.js 2
  PATH="$TMP/fakecodex:$PATH" jev scripts/dispatch.sh review J2 HEAD~1..HEAD >/dev/null 2>&1
  check "조인: J1·J2 결과 도착" wait_file "$p/.harness/reviews/J2.md"
  wait_file "$p/.harness/reviews/J1.md"
  eq ".pending 5컬럼" "$(awk -F'\t' '$1=="J1"{print NF}' "$p/.harness/reviews/.pending")" "5"
  local s1 s2
  s1=$(grep '"id":"J1"' "$p/.harness/metrics/decisions.jsonl" | tail -1 | jq -r '.range_sha')
  s2=$(grep '"id":"J2"' "$p/.harness/metrics/decisions.jsonl" | tail -1 | jq -r '.range_sha')
  check "조인: 같은 범위 문자열이라도 range_sha가 다름" test -n "$s1" -a "$s1" != "$s2"
  (cd "$p" && scripts/review-status.sh --done J1 >/dev/null 2>&1 && scripts/review-status.sh --done J2 >/dev/null 2>&1)
  eq "reviews.jsonl 2건" "$(grep -c '"id":"J' "$p/.harness/metrics/reviews.jsonl")" "2"
  has "reviews.jsonl: range_sha 기록" "$(grep '"id":"J1"' "$p/.harness/metrics/reviews.jsonl")" "\"range_sha\":\"$s1\""
  out=$(cd "$p" && scripts/metrics.sh 2>&1); check "metrics.sh exit 0" test $? -eq 0
  has "metrics.sh: 리뷰 완료 2건 집계" "$out" "리뷰 완료 전체 0% (2건)"
  has "metrics.sh: 질문 버전 표시" "$out" "질문 버전: 1)"
  # 질문 버전(v4.3): 필드가 없는 옛 기록은 1로 본다. 버전이 바뀌면 알리고 2~5절은 최신 버전 기록만 집계한다
  local d="$p/.harness/metrics/decisions.jsonl"
  grep '"kind":"commit_review_routing"' "$d" | tail -1 | jq -c 'del(.questions_version) | .ts = 1 | .id = null' >>"$d"
  out=$(cd "$p" && scripts/metrics.sh 2>&1)
  lacks "metrics.sh: questions_version 없는 옛 기록은 1 → 변경 감지 없음" "$out" "질문 버전 변경 감지"
  sed 's/"version": 1,/"version": 2,/' "$p/scripts/gate-questions.json" >"$TMP/q2.json" && cp "$TMP/q2.json" "$p/scripts/gate-questions.json"
  code_commit "$p" src/qv.js 2; resp "$LOW"; jev scripts/gate-commit.sh HEAD~1..HEAD >/dev/null 2>&1
  has "gate-commit: 질문 버전 2 기록" "$(last_dec)" '"questions_version":2,'
  out=$(cd "$p" && scripts/metrics.sh 2>&1)
  has "metrics.sh: 질문 버전 변경 감지" "$out" "!! 질문 버전 변경 감지: 1 → 2"
  has "metrics.sh: 2~5절은 현재 질문 버전 기록만(1건)" "$out" ", 성공 1건)"
  has "metrics.sh: 헤더에 현재 질문 버전" "$out" "질문 버전: 2)"
  sed 's/"version": 2,/"version": 1,/' "$TMP/q2.json" >"$p/scripts/gate-questions.json"   # 이후 검사는 원래 질문 파일로
  # --share (v4.4.1): 3절의 리뷰 ID 목록을 지우고, 환경 한 줄 + ```text 블록으로 감싼다
  grep '"kind":"commit_review_routing"' "$d" | tail -1 | jq -c '.id = "JSHARE1" | .tier_direction = "down" | .disagree = true | .fallback = false' >>"$d"
  printf '{"ts":%s,"id":"JSHARE1","range_sha":null,"verdict":"FIX_REQUIRED","blocker_n":0,"major_n":1,"minor_n":0,"promo_n":0}\n' "$(date +%s)" >>"$p/.harness/metrics/reviews.jsonl"
  out=$(cd "$p" && scripts/metrics.sh 2>&1)
  has "metrics.sh: (전제) 3절에 하향 누락 리뷰 ID" "$out" "BLOCKER·MAJOR 발생 1건 — JSHARE1"
  out=$(cd "$p" && jev scripts/metrics.sh --share 2>&1); check "metrics.sh --share: exit 0" test $? -eq 0
  lacks "metrics.sh --share: 리뷰 ID 제거" "$out" "JSHARE1"
  has "metrics.sh --share: 3절 집계는 유지" "$out" "BLOCKER·MAJOR 발생 1건"
  has "metrics.sh --share: 코드블록 시작" "$(head -1 <<<"$out")" '```text'
  has "metrics.sh --share: 키트 버전" "$out" "kit=$(head -1 "$KIT/.harness/VERSION")"
  eq "metrics.sh --share: 코드블록 끝" "$(tail -1 <<<"$out")" '```'
  has "metrics.sh --share: 환경 한 줄" "$(sed -n 2p <<<"$out")" "환경: $(uname -s) · bash "
  has "metrics.sh --share: 의사결정 레이어 표시" "$out" "decider=jev/"
  lacks "metrics.sh --share: 프로젝트 경로 미노출" "$out" "$p"
  out=$(cd "$p" && scripts/metrics.sh --share --model no-such-model 2>&1); check "metrics.sh --share --model 조합: exit 0" test $? -eq 0

  # 7. 장애 폴백
  echo '{"detail":"questions.q: unknown type"}' >"$mock/response.json"; echo 400 >"$mock/status"
  out=$(jev scripts/decide.sh <<<"$QB" 2>&1); has "HTTP 400: detail 표시" "$out" "unknown type"; has "HTTP 400: 폴백" "$out" '"reason":"http_400"'
  echo 429 >"$mock/status"; out=$(jev scripts/decide.sh <<<"$QB" 2>/dev/null); has "HTTP 429 → rate_limited" "$out" '"reason":"rate_limited"'
  echo 500 >"$mock/status"; out=$(jev scripts/decide.sh <<<"$QB" 2>/dev/null); has "HTTP 500 → 규칙 폴백" "$out" '"fallback":true'
  jev scripts/decide.sh --fail-closed <<<"$QB" >/dev/null 2>&1; eq "--fail-closed → exit 1" "$?" "1"
  echo 200 >"$mock/status"; echo 2 >"$mock/delay"
  out=$(DECIDER_TIMEOUT_SEC=1 jev scripts/decide.sh <<<"$QB" 2>/dev/null); has "타임아웃 → timeout" "$out" '"reason":"timeout"'
  rm -f "$mock/delay"

  # 8. --probe · --record
  cp "$fx" "$mock/response.json"
  out=$(jev scripts/decide.sh --probe --record "$TMP/rec" 2>&1); check "--probe: exit 0" test $? -eq 0
  has "--probe: PASS" "$out" "결과: PASS"
  check "--record: 응답·요청·RECORDED" test -f "$TMP/rec/RECORDED" -a -f "$TMP/rec/systemone-request.json"
  check_not "--record: 키 값 없음" grep -rqF 'envkey-0123456789abc' "$TMP/rec"
  echo 404 >"$mock/models_status"
  out=$(jev scripts/decide.sh --probe 2>&1); check "--probe: 모델 목록 실패해도 계속" test $? -eq 0
  rm -f "$mock/models_status"

  { kill "$MOCK_PID" && wait "$MOCK_PID"; } 2>/dev/null; MOCK_PID=""
}

# ── 실패 로그 추출 · 반복 실패 루프 브레이커 · 대형 diff 선별 인라인 (v4.2) ──
# nlines <문자열>: 줄 수
nlines() { if [[ -z $1 ]]; then echo 0; else printf '%s\n' "$1" | awk 'END { print NR }'; fi; }
# line_of <문자열> <고정 문자열>: 처음 나오는 줄 번호(없으면 0)
line_of() { printf '%s\n' "$1" | awk -v s="$2" 'index($0, s) { print NR; f = 1; exit } END { if (!f) print 0 }'; }

t_extract_errors() {
  local p out L="$KIT/tests/fixtures/logs" a b
  p=$(new_proj extract); install_kit "$p" >/dev/null 2>&1; commit_all "$p"
  ee() { (cd "$p" && bash -c 'source scripts/lib.sh; extract_errors "$1" 15 "${2:-}"' _ "$1" "${2:-}"); }

  out=$(ee "$L/eslint-stylish.log")
  has "ESLint: error 줄 (12:5)" "$out" "12:5   error  'total' is assigned"
  has "ESLint: error 줄 (41:3)" "$out" "41:3   error  Unreachable code"
  has "ESLint: 위반 파일 경로(헤더 줄) 포함" "$out" "/home/user/app/src/order.js"
  lacks "ESLint: 위치 있는 경고가 오류보다 먼저 뽑히지 않음(20번째 경고 미포함)" "$out" "20:1  warning"
  check "ESLint: 15줄 이하 ($(nlines "$out"))" test "$(nlines "$out")" -le 15
  a=$(line_of "$out" "/home/user/app/src/order.js"); b=$(line_of "$out" "12:5   error")
  check "ESLint: 원문 줄 순서 유지(헤더 → 오류)" test "$a" -gt 0 -a "$a" -lt "$b"

  out=$(ee "$L/gradle-javac.log")
  has "Gradle: javac 오류 줄 (:42)" "$out" "OrderService.java:42: error: cannot find symbol"
  has "Gradle: javac 오류 줄 (:57)" "$out" "OrderService.java:57: error: incompatible types"
  a=$(line_of "$out" "OrderService.java:42"); b=$(line_of "$out" "FAILURE: Build failed")
  check "Gradle: 원문 줄 순서 유지(:42 → FAILURE)" test "$a" -gt 0 -a "$a" -lt "$b"
  check "Gradle: 15줄 이하 ($(nlines "$out"))" test "$(nlines "$out")" -le 15
  # v4.3: javac 설명 줄(소스·캐럿 줄 뒤의 symbol:·location:)을 오류 줄 바로 아래에 붙인다
  has "Gradle: javac symbol: 설명 줄" "$out" "  symbol:   method findAllByStatus(Status)"
  has "Gradle: javac location: 설명 줄" "$out" "  location: variable repository of type OrderRepository"
  a=$(line_of "$out" "OrderService.java:42"); b=$(line_of "$out" "  symbol:"); local c; c=$(line_of "$out" "  location:")
  check "Gradle: 설명 줄이 오류 줄 바로 아래 순서대로" test "$b" -eq $((a + 1)) -a "$c" -eq $((a + 2))
  lacks "Gradle: 소스·캐럿 줄은 뽑지 않음" "$out" "return repository.findAllByStatus"
  out=$(cd "$p" && bash -c 'source scripts/lib.sh; extract_errors "$1" 4' _ "$L/gradle-javac.log")
  has "예산 4줄: 설명 줄이 다른 1순위·경고 줄보다 먼저(symbol:)" "$out" "  symbol:"
  has "예산 4줄: 설명 줄이 다른 1순위·경고 줄보다 먼저(location:)" "$out" "  location:"
  lacks "예산 4줄: 경고 줄은 밀려남" "$out" "warning: [deprecation]"
  printf '%s\n' 'A.java:1: error: far' '  src a' '  src b' '  src c' '  src d' '  symbol:   too far' >"$TMP/far.log"
  out=$(ee "$TMP/far.log"); lacks "탐색 창(4줄) 밖 설명 줄은 붙이지 않음" "$out" "too far"
  printf '%s\n' 'A.java:1: error: one' 'B.java:2: error: two' '  symbol:   belongs to two' >"$TMP/two.log"
  out=$(ee "$TMP/two.log"); a=$(line_of "$out" "B.java:2"); b=$(line_of "$out" "belongs to two")
  check "다음 오류 줄이 나오면 그 오류에 붙음" test "$b" -eq $((a + 1))
  # v4.4: Rust 패닉 줄은 1순위, 바로 다음 줄(패닉 메시지)을 붙인다
  out=$(ee "$L/cargo-test.log")
  has "cargo: 패닉 줄" "$out" "thread 'report::tests::totals_by_day' (4121) panicked at src/report.rs:88:9:"
  a=$(line_of "$out" "panicked at src/report.rs"); b=$(line_of "$out" "assertion \`left == right\` failed: totals must include")
  check "cargo: 패닉 메시지가 패닉 줄 바로 아래" test "$a" -gt 0 -a "$b" -eq $((a + 1))
  lacks "cargo: 메시지 다음 줄(left:)은 붙이지 않음" "$out" "  left: 6"
  lacks "cargo: 진행 줄(크레이트 이름의 error)은 오류가 아님" "$out" "quick-error v2.0.1"
  lacks "cargo: 진행 줄(Checking …-error)은 오류가 아님" "$out" "proc-macro-error"
  out=$(cd "$p" && bash -c 'source scripts/lib.sh; extract_errors "$1" 3' _ "$L/cargo-test.log")
  has "예산 3줄: 패닉 줄 유지" "$out" "panicked at src/report.rs:88:9:"
  has "예산 3줄: 패닉 메시지 유지" "$out" "totals must include the last day"
  lacks "예산 3줄: 경고 줄은 밀려남" "$out" "unused variable"

  out=$(ee "$L/tsc.log")
  has "tsc: TS2322" "$out" "error TS2322"; has "tsc: TS7006" "$out" "error TS7006"
  out=$(ee "$L/pytest.log")
  has "pytest: AssertionError 줄(E 접두사)" "$out" "E       AssertionError: assert 100 == 90"
  has "pytest: FAILED 요약 줄" "$out" "FAILED tests/test_orders.py::test_total_with_discount"
  out=$(ee "$L/vitest.log")
  has "vitest: FAIL 줄" "$out" "FAIL  src/cart.test.ts > Cart > applies coupon"
  has "vitest: AssertionError 줄" "$out" "AssertionError: expected 90 to be 100"
  lacks "vitest: 구분선을 경로 헤더로 오인하지 않음" "$out" "[1/1]"
  out=$(ee "$L/ruff.log")
  has "ruff: F401" "$out" "models.py:3:8: F401"; has "ruff: E501" "$out" "views.py:42:89: E501"

  # 런타임 오류(이름 끝 Error) · 단독 expected 잡음
  { for i in $(seq 1 20); do echo "note: expected behaviour $i"; done; echo "TypeError: cart.total is not a function"; } >"$TMP/rt.log"
  out=$(ee "$TMP/rt.log"); has "TypeError 줄 포착(단독 expected 20줄에 밀리지 않음)" "$out" "TypeError: cart.total is not a function"
  # 경고 본문의 "error" 단어로 경고가 1순위로 올라가 실제 오류를 밀어내지 않는다
  { for i in $(seq 1 20); do echo "  $i:5  warning  Missing error handling in block $i"; done; echo "  99:1  error  Actual syntax failure"; } >"$TMP/we.log"
  out=$(ee "$TMP/we.log"); has "경고 본문의 error 단어: 실제 오류 줄 포함" "$out" "99:1  error  Actual syntax failure"
  # 200바이트 절단이 한글(UTF-8)을 깨뜨리지 않는다
  printf '%s error: 끝\n' "$(for i in $(seq 1 100); do printf '가'; done)" >"$TMP/ko.log"
  out=$(ee "$TMP/ko.log")
  if command -v iconv >/dev/null; then
    check "200바이트 절단: 유효한 UTF-8" bash -c 'printf "%s\n" "$1" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1' _ "$out"
  else echo "  skip UTF-8 검사 (iconv 없음)"; fi
  check "200바이트 절단: 200바이트 이하" test "$(printf '%s' "$out" | wc -c | tr -d ' ')" -le 200
  # 커스텀 정규식은 grep -E 그대로 (백슬래시 해석이 바뀌지 않는다)
  printf 'a.b-hit\naxb-miss\n' >"$TMP/cr.log"
  out=$(ee "$TMP/cr.log" 'a\.b'); has "커스텀 정규식: a\\.b 일치" "$out" "a.b-hit"; lacks "커스텀 정규식: axb 불일치" "$out" "axb-miss"
  # 대용량 로그(100KB+)
  { awk 'BEGIN { for (i = 1; i <= 4000; i++) printf "src/legacy.js:%d:1 warning  something deprecated here\n", i }'; echo "src/main.js:9:1 error final-boom-xyz"; } >"$TMP/big.log"
  out=$(ee "$TMP/big.log"); check "대용량 로그: 종료 코드 0" test $? -eq 0
  has "대용량 로그: 끝의 오류 줄 포착" "$out" "final-boom-xyz"

  # test.sh: FAIL_RE 미지정이면 기본 3단계 추출, 지정하면 그 패턴만
  cp "$p/harness.conf" "$TMP/conf.orig"
  conf_add "$p" "TEST_CMD='cat \"$TMP/rt.log\"; echo CUSTOMHIT-line; exit 1'"
  out=$(cd "$p" && scripts/test.sh 2>&1); has "test.sh: FAIL_RE 미지정 → 기본 추출(TypeError)" "$out" "TypeError: cart.total"
  out=$(cd "$p" && FAIL_RE='CUSTOMHIT' scripts/test.sh 2>&1); has "test.sh: FAIL_RE 지정 → 그 패턴" "$out" "CUSTOMHIT-line"
  lacks "test.sh: FAIL_RE 지정 → 다른 줄 없음" "$out" "TypeError"
  cp "$TMP/conf.orig" "$p/harness.conf"
  conf_add "$p" "LINT_CMD='cat \"$L/eslint-stylish.log\"; exit 1'"
  out=$(cd "$p" && scripts/check.sh --lint 2>&1); has "check.sh: ESLint 오류 줄 표시" "$out" "41:3   error  Unreachable code"
  out=$(cd "$p" && CHECK_ERR_RE='Unreachable' scripts/check.sh --lint 2>&1); lacks "check.sh: CHECK_ERR_RE 지정 → 그 패턴만" "$out" "12:5"
  cp "$TMP/conf.orig" "$p/harness.conf"

  # mask_secrets: 비 UTF-8 바이트가 섞여도 출력이 사라지지 않고 키 패턴을 가린다
  out=$(cd "$p" && printf 'ok sk-%s \377 end-mark\n' "1234567890123456789012345" | bash -c 'source scripts/lib.sh; mask_secrets' 2>&1)
  has "mask_secrets: 비 UTF-8 바이트 + 키 패턴 → [REDACTED]" "$out" "[REDACTED]"
  has "mask_secrets: 비 UTF-8 바이트가 있어도 나머지 출력 유지" "$out" "end-mark"
  lacks "mask_secrets: sed 오류 없음" "$out" "illegal byte sequence"
  # mask_secrets: 시크릿 값이 하나도 없어도 줄을 그대로 통과시킨다(빈 값 목록 파일 회귀)
  out=$(cd "$p" && printf 'keep-me-line\n' | bash -c 'source scripts/lib.sh; mask_secrets'); eq "mask_secrets: 시크릿 없음 → 그대로 출력" "$out" "keep-me-line"
  # smoke.sh: 빌드 실패면 build.log 오류 줄, 기동 실패면 app.log 오류 줄(시크릿 값은 가림)
  local port=$(( 21000 + $$ % 20000 )) sec="$TMP/extract-secret.env"
  printf 'DB_PASS=\n' >"$p/.env.example"; printf 'DB_PASS=sup3rSecretValue42\n' >"$sec"; chmod 600 "$sec"
  conf_add "$p" "SMOKE_PORT=$port"; conf_add "$p" "BOOT_TIMEOUT=5"
  conf_add "$p" "BUILD_CMD='echo src/x.js:3: error: build-broke-xyz; exit 1'"; conf_add "$p" "START_CMD='true'"
  out=$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/smoke.sh 2>&1); has "smoke.sh: BUILD FAIL → build.log 오류 줄 출력" "$out" "build-broke-xyz"
  conf_add "$p" "BUILD_CMD=''"; conf_add "$p" "START_CMD='echo \"Error: cannot connect with password \$DB_PASS\"; exit 1'"
  out=$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/smoke.sh 2>&1); has "smoke.sh: BOOT FAIL → app.log 오류 줄 출력" "$out" "Error: cannot connect"
  check "smoke.sh: (전제) 원본 app.log에는 시크릿 값이 찍혔다" grep -q "sup3rSecretValue42" "$p/.harness/smoke/latest/app.log"
  lacks "smoke.sh: app.log 출력에서 시크릿 값 가림" "$out" "sup3rSecretValue42"
  has "smoke.sh: 가린 자리 표시" "$out" "[REDACTED]"
  cp "$TMP/conf.orig" "$p/harness.conf"
}

t_loop_guard() {
  local p out i st
  p=$(new_proj loopguard); install_kit "$p" >/dev/null 2>&1; commit_all "$p"
  cp "$p/harness.conf" "$TMP/conf.orig"
  # 같은 원인 2회 → 경고 없음, 3회 → 경고
  conf_add "$p" "LINT_CMD='echo \"src/a.js:1: error: same-cause-xyz\"; exit 1'"
  for i in 1 2; do out=$(cd "$p" && scripts/check.sh --lint 2>&1); done
  lacks "같은 실패 2회: 경고 없음" "$out" "[loop-guard]"
  out=$(cd "$p" && scripts/check.sh --lint 2>&1); has "같은 실패 3회 연속: [loop-guard]" "$out" "[loop-guard]"
  has "경고에 단계 이름" "$out" "3회 연속(LINT)"
  st=$(cat "$p/.harness/metrics/loop-LINT" 2>/dev/null)
  check "상태 파일은 '<해시> <횟수>' 한 줄뿐" bash -c '[[ $(awk "END { print NR }" "$1") == 1 ]] && grep -qE "^[0-9]+ [0-9]+$" "$1"' _ "$p/.harness/metrics/loop-LINT"
  lacks "상태 파일에 로그 원문 없음" "$st" "same-cause-xyz"
  # Gradle 요약 줄만 같고 실제 오류가 다른 3회 → 경고 없음
  cat >"$p/lint.sh" <<'EOF'
n=$(cat .lint-count 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" >.lint-count
case $n in 1) w=alpha ;; 2) w=beta ;; *) w=gamma ;; esac
echo "FAILURE: Build failed with an exception."; echo "BUILD FAILED in 3s"; echo "Foo.java:1: error: symbol-$w"; exit 1
EOF
  cp "$TMP/conf.orig" "$p/harness.conf"; conf_add "$p" "LINT_CMD='bash lint.sh'"
  for i in 1 2 3; do out=$(cd "$p" && scripts/check.sh --lint 2>&1); done
  lacks "요약 줄만 같은 서로 다른 실패 3회: 경고 없음" "$out" "[loop-guard]"
  # 병렬 실행으로 순서가 바뀐 같은 실패(12개) 3회 → 경고
  for i in 1 2 3; do
    out=$(cd "$p" && for k in $(seq 1 12); do echo "OrderTest.case$k — expected 1 but was $((i + k))"; done \
          | { if (( i == 2 )); then sort -r; else cat; fi; } | scripts/loop-guard.sh fail TEST 2>&1)
  done
  has "순서만 바뀐 같은 실패 12개 3회: 경고" "$out" "[loop-guard]"
  # check.sh --lint PASS는 TEST 기록을 지우지 않는다 / test.sh PASS는 지운다
  cp "$TMP/conf.orig" "$p/harness.conf"; conf_add "$p" "LINT_CMD='true'"; conf_add "$p" "TEST_CMD='true'"
  (cd "$p" && scripts/check.sh --lint >/dev/null 2>&1)
  check "check.sh --lint PASS: loop-LINT 삭제" test ! -e "$p/.harness/metrics/loop-LINT"
  check "check.sh --lint PASS: loop-TEST 유지" test -e "$p/.harness/metrics/loop-TEST"
  (cd "$p" && scripts/test.sh >/dev/null 2>&1)
  check "test.sh PASS: loop-TEST 삭제" test ! -e "$p/.harness/metrics/loop-TEST"
  # 서명을 만들 수 없는 입력(요약 줄뿐)은 세지 않는다
  out=$(cd "$p" && printf 'FAILURE: Build failed with an exception.\n' | scripts/loop-guard.sh fail ARCH 2>&1)
  check "요약 줄뿐인 실패: 기록하지 않음" test ! -e "$p/.harness/metrics/loop-ARCH"
  # smoke.sh 빌드 실패 3회 → 경고
  cp "$TMP/conf.orig" "$p/harness.conf"
  conf_add "$p" "SMOKE_PORT=$(( 22000 + $$ % 20000 ))"; conf_add "$p" "START_CMD='true'"
  conf_add "$p" "BUILD_CMD='echo src/x.js:3: error: build-broke-xyz; exit 1'"
  for i in 1 2 3; do out=$(cd "$p" && scripts/smoke.sh 2>&1); done
  has "smoke.sh: 같은 빌드 실패 3회 → [loop-guard]" "$out" "3회 연속(SMOKE)"
  cp "$TMP/conf.orig" "$p/harness.conf"
}

t_dispatch_inline() {
  local p out i a b
  p=$(new_proj inline); install_kit "$p" >/dev/null 2>&1
  mkdir -p "$p/src/main" "$p/tests" "$p/docs"
  for i in $(seq 1 40); do echo "assertEquals($i, svc.calc($i));"; done >"$p/tests/TokenServiceTest.java"
  echo "class Old {}" >"$p/src/main/OldName.java"
  commit_all "$p"
  # 400줄 혼합 diff: 테스트 삭제 30줄 + 소스 60줄 + 대형 테스트 320줄
  head -10 "$p/tests/TokenServiceTest.java" >"$TMP/t10" && mv "$TMP/t10" "$p/tests/TokenServiceTest.java"
  for i in $(seq 1 60); do echo "  int order$i() { return $i; }"; done >"$p/src/main/OrderService.java"
  for i in $(seq 1 320); do echo "  @Test void big$i() { assertTrue(true); }"; done >"$p/tests/BigTest.java"
  commit_all "$p" mixed
  out=$(cd "$p" && DRY_RUN=1 DISPATCH_INLINE_BYTES=2500 scripts/dispatch.sh review DI1 HEAD~1..HEAD 2>&1)
  has "선별 인라인: 안내 문구" "$out" "핵심 파일 선별 diff"
  has "선별 인라인: 소스(OrderService) 첨부" "$out" "diff --git a/src/main/OrderService.java"
  lacks "선별 인라인: TokenServiceTest를 1순위로 오분류하지 않음" "$out" "diff --git a/tests/TokenServiceTest.java"
  has "미첨부 목록: 삭제 numstat 표시" "$out" '`tests/TokenServiceTest.java` (+0 / -30)'
  has "미첨부 목록: 직접 확인 안내" "$out" "직접 \`git diff HEAD~1..HEAD -- <파일>\`로 확인할 것"
  a=$(line_of "$out" "tests/TokenServiceTest.java\` (+0"); b=$(line_of "$out" "tests/BigTest.java\` (+320")
  check "미첨부 목록: 삭제가 많은 테스트가 맨 앞" test "$a" -gt 0 -a "$a" -lt "$b"
  # 기본 예산: 남은 예산으로 테스트를 3순위 첨부
  out=$(cd "$p" && DRY_RUN=1 scripts/dispatch.sh review DI2 HEAD~1..HEAD 2>&1)
  has "기본 예산: 테스트 diff 3순위 첨부" "$out" "diff --git a/tests/TokenServiceTest.java"
  # 단일 파일이 예산을 넘으면 기존 폴백
  out=$(cd "$p" && DRY_RUN=1 DISPATCH_INLINE_BYTES=300 scripts/dispatch.sh review DI3 HEAD~1..HEAD 2>&1)
  has "한 파일도 못 넣으면 기존 '첨부 안 함' 문구" "$out" "diff를 첨부하지 않았다"
  lacks "한 파일도 못 넣으면 선별 문구 없음" "$out" "핵심 파일 선별 diff"
  # 작은 diff는 예전과 같다
  echo "// small" >>"$p/src/main/OrderService.java"; commit_all "$p" small
  out=$(cd "$p" && DRY_RUN=1 scripts/dispatch.sh review DI4 HEAD~1..HEAD 2>&1)
  has "작은 diff: 전체 diff 첨부(기존 형식)" "$out" "전체 diff (변경 1줄, 이미 첨부했으므로 다시 실행하지 않아도 된다)"
  # 기본 예산 32KB: 300줄 이하·약 22KB diff는 통째로 첨부
  awk 'BEGIN { for (i = 1; i <= 280; i++) printf "export const mediumValue%d = computeSomethingLonger(%d) + anotherCall(%d) + more(%d);\n", i, i, i, i }' >"$p/src/main/Medium.js"
  commit_all "$p" medium
  check "(전제) 중간 diff가 16KB 초과·32KB 이하" bash -c 'b=$(git -C "$1" diff HEAD~1..HEAD | wc -c); [ "$b" -gt 16384 ] && [ "$b" -le 32768 ]' _ "$p"
  out=$(cd "$p" && DRY_RUN=1 scripts/dispatch.sh review DI7 HEAD~1..HEAD 2>&1)
  has "기본 예산 32KB: 16~32KB diff 전체 첨부" "$out" "전체 diff (변경 280줄"
  # 이름 변경 + 문서 60개(미첨부 목록 상한 40)
  git -C "$p" mv src/main/OldName.java src/main/NewName.java; echo "// renamed" >>"$p/src/main/NewName.java"
  for i in $(seq 1 60); do printf 'line1\nline2\nline3\nline4\nline5\nline6\n' >"$p/docs/page$i.md"; done
  commit_all "$p" rename-docs
  out=$(cd "$p" && DRY_RUN=1 scripts/dispatch.sh review DI5 HEAD~1..HEAD 2>&1)
  has "이름 변경: 새 파일 diff 첨부(--no-renames)" "$out" "diff --git a/src/main/NewName.java"
  has "이름 변경: 옛 파일 삭제 diff 첨부" "$out" "diff --git a/src/main/OldName.java"
  has "미첨부 목록 상한: 40개 + 외 20개" "$out" "… 외 20개 (위 --stat 참고)"
  # 미첨부 목록 순서: 소스가 새 테스트보다 앞(삭제 없는 테스트가 많아도 소스가 "외 N개" 뒤로 밀리지 않게)
  for i in $(seq 1 100); do echo "export const bigTwo$i = computeSomething($i) + another($i);"; done >"$p/src/main/Big2.js"
  for i in $(seq 1 5); do echo "export const s$i = $i;"; done >"$p/src/main/Small.js"
  for i in $(seq 1 100); do echo "  @Test void newCase$i() { assertTrue(check($i)); }"; done >"$p/tests/NewTest.java"
  commit_all "$p" order
  out=$(cd "$p" && DRY_RUN=1 DISPATCH_INLINE_BYTES=2000 scripts/dispatch.sh review DI8 HEAD~1..HEAD 2>&1)
  a=$(line_of "$out" "\`src/main/Big2.js\` (+100"); b=$(line_of "$out" "\`tests/NewTest.java\` (+100")
  check "미첨부 목록: 소스가 삭제 없는 테스트보다 앞" test "$a" -gt 0 -a "$a" -lt "$b"
  # 따옴표로 감싸지는 경로(")가 앞 파일에 붙지 않는다: 본문 유출·크기 부풀림 없음
  for i in $(seq 1 200); do echo "const q$i = $i;"; done >"$p/src/main/Qa.js"
  for i in $(seq 1 200); do echo "weird line LEAK$i"; done >"$p/src/main/weird\"quote.txt"
  commit_all "$p" quoted
  out=$(cd "$p" && DRY_RUN=1 DISPATCH_INLINE_BYTES=12000 scripts/dispatch.sh review DI9 HEAD~1..HEAD 2>&1)
  lacks "따옴표 경로: 다른 파일 diff로 본문에 새지 않음" "$out" "LEAK1"
  out=$(cd "$p" && DRY_RUN=1 DISPATCH_INLINE_BYTES=4000 scripts/dispatch.sh review DI10 HEAD~1..HEAD 2>&1)
  has "따옴표 경로: 앞 파일 크기를 부풀리지 않음(Qa.js 첨부)" "$out" "diff --git a/src/main/Qa.js"
  # 테스트만 바뀐 대형 diff
  for i in $(seq 1 350); do echo "  @Test void only$i() {}"; done >"$p/tests/OnlyTest.java"; commit_all "$p" tests-only
  out=$(cd "$p" && DRY_RUN=1 scripts/dispatch.sh review DI6 HEAD~1..HEAD 2>&1)
  has "테스트만 바뀐 대형 diff: 테스트 diff 첨부" "$out" "diff --git a/tests/OnlyTest.java"
}

# ── 리뷰 계측 (v4.2.1): 첨부 방식 기록 · 리뷰어 사용량 · metrics.sh 6절 ──
t_review_metrics() {
  local p out i u d="$TMP/fakemetrics"
  if ! command -v jq >/dev/null; then echo "  skip review_metrics (jq 없음)"; return 0; fi
  mkdir -p "$d"
  # 더미 codex: --json이면 이벤트(JSONL, 중간에 JSON이 아닌 경고 줄 포함)를 내고 최종 메시지를 파일에 쓴다
  cat >"$d/codex" <<'EOF'
#!/usr/bin/env bash
out=""; prev=""; json=0
for a in "$@"; do [[ $prev == --output-last-message ]] && out=$a; [[ $a == --json ]] && json=1; prev=$a; done
cat >/dev/null
if (( json )); then
  echo '{"type":"thread.started"}'
  echo 'WARN not a json line'
  echo '{"type":"item.completed","item":{"type":"command_execution","command":"git diff HEAD~1..HEAD -- src/a.js","exit_code":0}}'
  echo '{"type":"item.completed","item":{"type":"command_execution","command":"rg foo","exit_code":0}}'
  echo '{"type":"item.completed","item":{"type":"agent_message","text":"done"}}'
  echo '{"type":"turn.completed","usage":{"input_tokens":200,"cached_input_tokens":50,"output_tokens":30}}'
fi
printf '# 결과\n판정: PASS\n' >"$out"
EOF
  # 더미 claude: stream-json이면 실제 형식(assistant tool_use · result)대로, HK_FAKE_ERR=1이면 is_error 결과
  cat >"$d/claude" <<'EOF'
#!/usr/bin/env bash
cat >/dev/null
case " $* " in
  *" stream-json "*)
    echo '{"type":"system","subtype":"init"}'
    echo '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git diff HEAD~1..HEAD -- src/b.js"}}]}}'
    echo '{"type":"assistant","message":{"content":[{"type":"text","text":"..."},{"type":"tool_use","name":"Read","input":{"file_path":"src/b.js"}}]}}'
    err=false; [[ ${HK_FAKE_ERR:-} == 1 ]] && err=true
    printf '{"type":"result","result":"# 결과\\n판정: PASS","num_turns":3,"is_error":%s,"usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000,"output_tokens":50},"total_cost_usd":0.01}\n' "$err" ;;
  *) printf '# 결과\n판정: PASS\n' ;;
esac
EOF
  chmod +x "$d/codex" "$d/claude"
  p=$(new_proj metrics); install_kit "$p" >/dev/null 2>&1
  mkdir -p "$p/src"; echo "a" >"$p/src/a.js"; commit_all "$p"
  for i in $(seq 1 400); do echo "export const a$i = compute($i);"; done >"$p/src/a.js"
  echo "export const s = 1;" >"$p/src/s.js"; commit_all "$p" big   # 작은 파일은 예산 2KB에 들어간다 → selective
  # codex 리뷰어 · 선별 첨부
  (cd "$p" && PATH="$d:$PATH" DISPATCH_INLINE_BYTES=2000 scripts/dispatch.sh review M1 HEAD~1..HEAD >/dev/null 2>&1)
  check "codex: 결과 파일 생성(--json 모드)" wait_file "$p/.harness/reviews/M1.md"
  for i in $(seq 1 25); do grep -q '"id":"M1"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null && break; sleep 0.2; done
  u=$(grep '"id":"M1"' "$p/.harness/metrics/dispatch.jsonl" 2>/dev/null)
  has "dispatch.jsonl: 첨부 방식 selective" "$u" '"inline":"selective"'
  has "dispatch.jsonl: 예산 기록" "$u" '"budget":2000'
  u=$(grep '"id":"M1"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null)
  eq "codex 사용량: 도구 2 · git diff 1 · 턴 1 · 입력 200" "$(jq -r '"\(.tool_calls) \(.diff_calls) \(.num_turns) \(.input_tokens) \(.ok)"' <<<"$u" 2>/dev/null)" "2 1 1 200 true"
  # claude 리뷰어 · 전체 첨부
  echo "export const b = 1;" >"$p/src/b.js"; commit_all "$p" small
  (cd "$p" && PATH="$d:$PATH" MAIN_VENDOR=codex ROLE_REVIEW="claude/default" scripts/dispatch.sh review M2 HEAD~1..HEAD >/dev/null 2>&1)
  check "claude: 결과 파일 생성(stream-json 모드)" wait_file "$p/.harness/reviews/M2.md"
  has "claude: result 이벤트의 응답을 결과로 저장" "$(cat "$p/.harness/reviews/M2.md" 2>/dev/null)" "판정: PASS"
  for i in $(seq 1 25); do grep -q '"id":"M2"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null && break; sleep 0.2; done
  u=$(grep '"id":"M2"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null)
  eq "claude 사용량: 턴 3 · 도구 2 · git diff 1 · 캐시 읽기 1000" "$(jq -r '"\(.num_turns) \(.tool_calls) \(.diff_calls) \(.cache_read_input_tokens)"' <<<"$u" 2>/dev/null)" "3 2 1 1000"
  has "dispatch.jsonl: 첨부 방식 full" "$(grep '"id":"M2"' "$p/.harness/metrics/dispatch.jsonl" 2>/dev/null)" '"inline":"full"'
  # is_error 결과는 판정 줄이 있어도 결과로 저장하지 않는다(사용량은 ok=false로 남긴다)
  (cd "$p" && PATH="$d:$PATH" HK_FAKE_ERR=1 MAIN_VENDOR=codex ROLE_REVIEW="claude/default" scripts/dispatch.sh review M3 HEAD~1..HEAD >/dev/null 2>&1)
  for i in $(seq 1 25); do grep -q '"id":"M3"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null && break; sleep 0.2; done
  check_not "claude is_error: 결과 파일 없음" test -e "$p/.harness/reviews/M3.md"
  has "claude is_error: 사용량 ok=false" "$(grep '"id":"M3"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null)" '"ok":false'
  # 이름 변경이 든 선별 첨부: files = 첨부 + 미첨부 (select_inline과 같은 --no-renames 기준)
  git -C "$p" mv src/s.js src/s-renamed.js; for i in $(seq 1 400); do echo "export const r$i = again($i);"; done >"$p/src/r.js"; commit_all "$p" rename
  (cd "$p" && PATH="$d:$PATH" DISPATCH_INLINE_BYTES=2000 scripts/dispatch.sh review M6 HEAD~1..HEAD >/dev/null 2>&1)
  u=$(grep '"id":"M6"' "$p/.harness/metrics/dispatch.jsonl" 2>/dev/null)
  eq "dispatch.jsonl: 이름 변경 포함 files = attached + unlisted" "$(jq -r 'if .files == (.attached_files + .unlisted_n) then "ok" else "\(.files) != \(.attached_files)+\(.unlisted_n)" end' <<<"$u" 2>/dev/null)" "ok"
  # DRY_RUN은 기록하지 않는다
  (cd "$p" && PATH="$d:$PATH" DRY_RUN=1 scripts/dispatch.sh review M9 HEAD~1..HEAD >/dev/null 2>&1)
  lacks "DRY_RUN: dispatch.jsonl에 기록하지 않음" "$(cat "$p/.harness/metrics/dispatch.jsonl" 2>/dev/null)" '"id":"M9"'
  # metrics.sh 6절: 의사결정 레이어 없이도 첨부 방식별로 보인다
  (cd "$p" && PATH="$d:$PATH" scripts/review-status.sh --done M1 >/dev/null 2>&1; PATH="$d:$PATH" scripts/review-status.sh --done M2 >/dev/null 2>&1)
  out=$(cd "$p" && scripts/metrics.sh 2>&1); check "metrics.sh: exit 0 (decisions.jsonl 없음)" test $? -eq 0
  has "metrics.sh: 1~5절 생략 안내" "$out" "1~5절 생략"
  has "metrics.sh: 6절(M1·M2·M3·M6, 사용량은 결과가 온 3건)" "$out" "6. 슬롯·첨부 방식별 리뷰어 사용량 (리뷰 4건, 사용량 기록 3건, 리뷰 완료 2건)"
  has "metrics.sh: 슬롯별로 나눔(codex)" "$out" "[codex/default]"
  has "metrics.sh: 슬롯별로 나눔(claude)" "$out" "[claude/default]"
  has "metrics.sh: selective 줄(M1·M6)" "$out" "selective: 2건"
  has "metrics.sh: full 줄(M2·M3)" "$out" "full: 2건"
  has "metrics.sh: 리뷰어 git diff 평균" "$out" "git diff 1"
  out=$(cd "$p" && scripts/metrics.sh --share 2>&1); check "metrics.sh --share: none에서도 exit 0" test $? -eq 0
  has "metrics.sh --share(none): 6절 포함" "$out" "6. 슬롯·첨부 방식별 리뷰어 사용량"
  has "metrics.sh --share(none): decider=none" "$out" "decider=none/"
  # jq가 없으면 예전처럼 텍스트 모드로 띄우고 사용량은 남기지 않는다
  mkdir -p "$TMP/nojq-m"; path_without "$TMP/nojq-m" jq codex claude; ln -sf "$d/claude" "$TMP/nojq-m/claude"
  echo "export const c = 1;" >"$p/src/c.js"; commit_all "$p" nojq
  (cd "$p" && PATH="$TMP/nojq-m" MAIN_VENDOR=codex ROLE_REVIEW="claude/default" scripts/dispatch.sh review M4 HEAD~1..HEAD >/dev/null 2>&1)
  check "jq 없음: claude 텍스트 모드로 결과 파일 생성" wait_file "$p/.harness/reviews/M4.md"
  lacks "jq 없음: 사용량 기록 없음" "$(cat "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null)" '"id":"M4"'
}

# ── Antigravity(agy) 리뷰어 · paseo 사용량 (v4.2.1) ──
t_antigravity() {
  local p out i u d="$TMP/fakeagy" argv="$TMP/agy-argv" stdin_copy="$TMP/agy-stdin"
  if ! command -v jq >/dev/null; then echo "  skip antigravity (jq 없음)"; return 0; fi
  mkdir -p "$d"
  # 더미 agy: 인자·표준 입력을 기록하고, 입력이 {"event":"user"} NDJSON이면 실제 형식대로 이벤트를 낸다(HK_FAKE_ERR=1이면 status ERROR)
  cat >"$d/agy" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$HK_AGY_ARGV"; cat >"$HK_AGY_STDIN"
jq -e -s 'length == 1 and .[0].event == "user" and (.[0].message.content | type) == "string"' "$HK_AGY_STDIN" >/dev/null 2>&1 \
  || { echo 'error: stream input message is missing the "event" field' >&2; exit 1; }
echo '{"event":"init","conversation_id":"c1","init":{"cwd":"x"}}'
# 리뷰어가 git diff --output으로 바깥에 쓰려는 상황을 흉내(실행기의 git 보호막이 막아야 한다)
[[ -n ${HK_AGY_OUTPUT:-} ]] && { git diff --output="$HK_AGY_OUTPUT" HEAD~1 2>"$HK_AGY_OUTPUT.err"; echo $? >"$HK_AGY_OUTPUT.rc"; }
# git grep의 명령 실행 옵션(전체·축약·짧은 옵션·묶음)과 정상 명령
if [[ -n ${HK_AGY_GREP:-} ]]; then
  : >"$HK_AGY_GREP.rc"
  for o in "--open-files-in-pager=touch $HK_AGY_GREP.pwn1" "--op=touch $HK_AGY_GREP.pwn2" "-Otouch $HK_AGY_GREP.pwn3" "-nOtouch $HK_AGY_GREP.pwn4"; do
    git grep "$o" a -- . </dev/null >/dev/null 2>&1; echo $? >>"$HK_AGY_GREP.rc"
  done
  git diff --stat HEAD~1 >/dev/null 2>&1; echo "ok-diff $?" >>"$HK_AGY_GREP.rc"
  git log -1 --oneline >/dev/null 2>&1; echo "ok-log $?" >>"$HK_AGY_GREP.rc"
fi
echo '{"event":"step_update","step_update":{"step_index":1,"state":"ACTIVE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"git diff HEAD~1..HEAD"}}}}'
echo '{"event":"step_update","step_update":{"step_index":1,"state":"DONE","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"git diff HEAD~1..HEAD"}}}}'
echo '{"event":"step_update","step_update":{"step_index":2,"state":"ERROR","step_type":"tool","tool_name":"run_command","tool_info":{"name":"run_command","parameters":{"CommandLine":"ls -la"},"error":{"type":"TOOL_ERROR"}}}}'
st=SUCCESS; [[ ${HK_FAKE_ERR:-} == 1 ]] && st=ERROR
# HK_FAKE_DENY=1: 첫 호출은 명령 거부 뒤 빈 응답, --conversation으로 이어 부르면 판정을 낸다(실제 agy 동작)
if [[ ${HK_FAKE_DENY:-} == 1 ]] && ! printf '%s\n' "$@" | grep -qx -- --conversation; then
  echo '{"event":"result","result":{"conversation_id":"conv-1","status":"SUCCESS","response":"","num_turns":1,"usage":{"input_tokens":100,"output_tokens":5,"thinking_tokens":0,"cache_read_tokens":0},"denied_actions":[{"action":"command","display_name":"Bash"}]}}'
  exit 0
fi
printf '{"event":"result","result":{"conversation_id":"conv-1","status":"%s","response":"# 결과\\n판정: PASS","num_turns":2,"usage":{"input_tokens":300,"output_tokens":20,"thinking_tokens":5,"cache_read_tokens":700,"total_tokens":325}}}\n' "$st"
EOF
  chmod +x "$d/agy"
  p=$(new_proj agy); install_kit "$p" >/dev/null 2>&1
  mkdir -p "$p/src"; echo "a" >"$p/src/a.js"; commit_all "$p"; echo "b" >>"$p/src/a.js"; commit_all "$p" change
  export HK_AGY_ARGV="$argv" HK_AGY_STDIN="$stdin_copy"
  # 벤더 판정: antigravity 기본 → antigravity, 모델이 claude면 claude. 예전 MAIN_VENDOR=gemini는 antigravity
  eq "slot_vendor: antigravity/default → antigravity" "$(cd "$p" && bash -c 'source scripts/lib.sh; slot_vendor antigravity/default')" "antigravity"
  eq "slot_vendor: agy/claude-sonnet → claude" "$(cd "$p" && bash -c 'source scripts/lib.sh; slot_vendor agy/claude-sonnet-4:high')" "claude"
  eq "MAIN_VENDOR=gemini → antigravity" "$(cd "$p" && MAIN_VENDOR=gemini bash -c 'source scripts/lib.sh; load_models; echo $MAIN_VENDOR')" "antigravity"
  # 리뷰: 읽기 전용 플래그·허용 목록·표준 입력 NDJSON
  (cd "$p" && PATH="$d:$PATH" ROLE_REVIEW="antigravity/default" scripts/dispatch.sh review A1 HEAD~1..HEAD >/dev/null 2>&1)
  check "agy: 결과 파일 생성" wait_file "$p/.harness/reviews/A1.md"
  has "agy: result.response를 결과로 저장" "$(cat "$p/.harness/reviews/A1.md" 2>/dev/null)" "판정: PASS"
  u=$(tr '\n' ' ' <"$argv" 2>/dev/null)
  has "agy: plan 모드(읽기 전용)" "$u" "--mode plan "
  has "agy: 샌드박스" "$u" "--sandbox "
  has "agy: git diff 허용 목록" "$u" 'command(git diff)'
  has "agy: 읽기 명령 grep 허용(거부되면 agy가 빈 응답으로 끝남)" "$u" 'command(grep)'
  lacks "agy: 명령 실행 기능이 있는 rg는 허용하지 않음" "$u" 'command(rg)'
  has "agy: 표준 입력 stream-json" "$u" "--input-format stream-json "
  has "agy: thinking → --effort (40줄 이하 diff라 low로 낮춤)" "$u" "--effort low "
  # 모델 ID에 effort 접미사가 있으면 --effort 대신 같은 계열 변형으로 바꾼다(접미사와 다른 --effort는 agy가 거절)
  (cd "$p" && PATH="$d:$PATH" ROLE_REVIEW="antigravity/gem-x-medium:medium" scripts/dispatch.sh review A1m HEAD~1..HEAD >/dev/null 2>&1)
  check "agy 고정 모델: 결과 파일 생성" wait_file "$p/.harness/reviews/A1m.md"
  u=$(tr '\n' ' ' <"$argv" 2>/dev/null)
  has "agy 고정 모델: 40줄 이하 low → 같은 계열 low 변형" "$u" "--model gem-x-low "
  lacks "agy 고정 모델: --effort를 함께 넘기지 않음" "$u" "--effort"
  (cd "$p" && PATH="$d:$PATH" ROLE_REVIEW="antigravity/gem-x-high:high" DISPATCH_THINKING=xhigh scripts/dispatch.sh review A1x HEAD~1..HEAD >/dev/null 2>&1)
  check "agy 고정 모델(xhigh): 결과 파일 생성" wait_file "$p/.harness/reviews/A1x.md"
  u=$(tr '\n' ' ' <"$argv" 2>/dev/null)
  has "agy 고정 모델: 변형이 없을 수 있는 xhigh는 고정 모델 유지" "$u" "--model gem-x-high "
  lacks "agy 고정 모델(xhigh): --effort 없음" "$u" "--effort"
  lacks "agy: 전체 권한 플래그 없음" "$u" "dangerously"
  lacks "agy: 프롬프트를 인자로 넘기지 않음" "$u" "판정"
  has "agy: 프롬프트는 표준 입력" "$(cat "$stdin_copy" 2>/dev/null)" "판정"
  for i in $(seq 1 25); do grep -q '"id":"A1"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null && break; sleep 0.2; done
  u=$(grep '"id":"A1"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null)
  eq "agy 사용량: 턴 2 · 도구 2 · git diff 1 · 입력 합계 1000 · 출력 25" \
    "$(jq -r '"\(.num_turns) \(.tool_calls) \(.diff_calls) \(.input_total) \(.output_tokens)"' <<<"$u" 2>/dev/null)" "2 2 1 1000 25"
  # git 보호막: 리뷰어 프로세스의 git은 --output(파일 쓰기)을 거부한다
  echo "d" >>"$p/src/a.js"; commit_all "$p" d
  (cd "$p" && PATH="$d:$PATH" HK_AGY_OUTPUT="$TMP/agy-outside.txt" ROLE_REVIEW="antigravity/default" scripts/dispatch.sh review A6 HEAD~1..HEAD >/dev/null 2>&1)
  check "git 보호막: (전제) 리뷰 끝남" wait_file "$p/.harness/reviews/A6.md"
  check_not "git 보호막: git diff --output으로 파일을 쓰지 못함" test -e "$TMP/agy-outside.txt"
  eq "git 보호막: 종료 코드 2" "$(cat "$TMP/agy-outside.txt.rc" 2>/dev/null)" "2"
  has "git 보호막: 안내 메시지" "$(cat "$TMP/agy-outside.txt.err" 2>/dev/null)" "git --output"
  # git 보호막: git grep -O·--open-files-in-pager(명령 실행)를 전체·축약(--op=)·짧은 옵션·묶음(-nO) 모두 거부, 정상 명령은 통과
  echo "e" >>"$p/src/a.js"; commit_all "$p" e
  (cd "$p" && PATH="$d:$PATH" HK_AGY_GREP="$TMP/agy-grep" ROLE_REVIEW="antigravity/default" scripts/dispatch.sh review A7 HEAD~1..HEAD >/dev/null 2>&1)
  check "git 보호막(grep): (전제) 리뷰 끝남" wait_file "$p/.harness/reviews/A7.md"
  eq "git 보호막(grep): 4가지 변형 모두 종료 코드 2" "$(head -4 "$TMP/agy-grep.rc" 2>/dev/null | tr '\n' ' ')" "2 2 2 2 "
  check_not "git 보호막(grep): 명령이 실행되지 않음" bash -c 'ls "$1".pwn* >/dev/null 2>&1' _ "$TMP/agy-grep"
  has "git 보호막: 정상 git diff 통과" "$(cat "$TMP/agy-grep.rc" 2>/dev/null)" "ok-diff 0"
  has "git 보호막: 정상 git log 통과" "$(cat "$TMP/agy-grep.rc" 2>/dev/null)" "ok-log 0"
  lacks "agy: git grep은 허용 목록에 없음" "$(tr '\n' ' ' <"$argv" 2>/dev/null)" 'command(git grep)'
  # 명령 거부 뒤 빈 응답이면 같은 대화로 1회 재요청해 결과를 받는다
  echo "f" >>"$p/src/a.js"; commit_all "$p" f
  (cd "$p" && PATH="$d:$PATH" HK_FAKE_DENY=1 ROLE_REVIEW="antigravity/default" scripts/dispatch.sh review A8 HEAD~1..HEAD >/dev/null 2>&1)
  check "agy 거부 후 재요청: 결과 파일 생성" wait_file "$p/.harness/reviews/A8.md"
  has "agy 거부 후 재요청: --conversation으로 이어 부름" "$(tr '\n' ' ' <"$argv" 2>/dev/null)" "--conversation conv-1"
  has "agy 거부 후 재요청: 로그 안내" "$(cat "$p/.harness/reviews/.logs/A8.log" 2>/dev/null)" "1회 재요청"
  for i in $(seq 1 25); do grep -q '"id":"A8"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null && break; sleep 0.2; done
  eq "agy 거부 후 재요청: 재요청 1 · 턴 합계 3 · 입력 합계 1100" "$(grep '"id":"A8"' "$p/.harness/metrics/reviewer-usage.jsonl" | jq -r '"\(.retries) \(.num_turns) \(.input_total)"' 2>/dev/null)" "1 3 1100"
  has "agy 프롬프트: 허용 수단 안내" "$(cat "$stdin_copy" 2>/dev/null)" "내장 도구(find_by_name"
  # status가 SUCCESS가 아니면 판정 줄이 있어도 결과로 저장하지 않는다
  (cd "$p" && PATH="$d:$PATH" HK_FAKE_ERR=1 ROLE_REVIEW="antigravity/default" scripts/dispatch.sh review A2 HEAD~1..HEAD >/dev/null 2>&1)
  for i in $(seq 1 50); do grep -q '실패' "$p/.harness/reviews/.logs/A2.log" 2>/dev/null && break; sleep 0.2; done
  check_not "agy status ERROR: 결과 파일 없음" test -e "$p/.harness/reviews/A2.md"
  # 지원 종료한 gemini 슬롯은 안내와 함께 실패한다
  out=$(cd "$p" && PATH="$d:$PATH" ROLE_REVIEW="gemini/default" scripts/dispatch.sh review A3 HEAD~1..HEAD 2>&1)
  has "gemini 슬롯: 지원 종료 안내" "$out" "antigravity/<model>"
  # agy plan 모드가 아니면 막는다(MODE_antigravity로 기본 모드를 강제해도)
  out=$(cd "$p" && PATH="$d:$PATH" ROLE_REVIEW="antigravity/default" MODE_antigravity=auto scripts/dispatch.sh review A4 HEAD~1..HEAD 2>&1)
  has "agy: plan 외 모드 차단" "$out" "허용하지 않음 (plan"
  # REVIEW_USAGE=0: 사용량을 남기지 않는다
  echo "c" >>"$p/src/a.js"; commit_all "$p" c2
  (cd "$p" && PATH="$d:$PATH" REVIEW_USAGE=0 ROLE_REVIEW="antigravity/default" scripts/dispatch.sh review A5 HEAD~1..HEAD >/dev/null 2>&1)
  check "REVIEW_USAGE=0: 리뷰는 그대로" wait_file "$p/.harness/reviews/A5.md"
  lacks "REVIEW_USAGE=0: 사용량 기록 없음" "$(cat "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null)" '"id":"A5"'
  unset HK_AGY_ARGV HK_AGY_STDIN

  # paseo: review-status.sh --done이 paseo logs·inspect로 도구·git diff 호출 수를 남긴다(토큰 합계는 비움)
  mkdir -p "$TMP/fakepaseo"
  cat >"$TMP/fakepaseo/paseo" <<'EOF'
#!/usr/bin/env bash
case $1 in
  logs) echo '{"agentId":"ag-1","items":[{"type":"user_message","text":"x"},{"type":"tool_call","name":"run_command","detail":{"type":"shell","command":"git diff main..HEAD"}},{"type":"tool_call","name":"read_file","detail":{"type":"read","filePath":"a.js"}},{"type":"assistant_message","text":"y"},{"type":"tool_call","name":"run_command","detail":{"type":"shell","command":"git log -3"}},{"type":"assistant_message","text":"z"}]}' ;;
  inspect) echo '{"Id":"ag-1","Provider":"antigravity","Status":"idle","LastUsage":{"InputTokens":100,"OutputTokens":10,"CachedTokens":900,"CostUsd":0}}' ;;
  run) printf '%s\n' "$@" >"$HK_PASEO_ARGV"; echo ag-run-1 ;;
  *) exit 0 ;;
esac
EOF
  chmod +x "$TMP/fakepaseo/paseo"
  printf '# 결과\n판정: PASS\n' >"$p/.harness/reviews/P1.md"
  printf 'P1\t%s\t%s\tag-1\tabc..def\n' "$(date +%s)" "$TMP/none" >>"$p/.harness/reviews/.pending"
  out=$(cd "$p" && PATH="$TMP/fakepaseo:$PATH" ORCH_BACKEND=paseo scripts/review-status.sh --done P1 2>&1)
  has "paseo --done: done/으로 이동" "$out" "P1 → done/"
  u=$(grep '"id":"P1"' "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null)
  # paseo에서도 agy/<model> 별칭: 모드는 auto, provider는 antigravity로 넘긴다
  eq "paseo: orch_mode agy → auto" "$(cd "$p" && PATH="$TMP/fakepaseo:$PATH" ORCH_BACKEND=paseo bash -c 'source scripts/lib.sh; source scripts/orch.sh; orch_mode agy')" "auto"
  (cd "$p" && PATH="$TMP/fakepaseo:$PATH" HK_PASEO_ARGV="$TMP/paseo-argv" ORCH_BACKEND=paseo ROLE_REVIEW="agy/default" scripts/dispatch.sh review P2 HEAD~1..HEAD >/dev/null 2>&1)
  has "paseo: agy/default → --provider antigravity" "$(tr '\n' ' ' <"$TMP/paseo-argv" 2>/dev/null)" "--provider antigravity "
  eq "paseo 사용량: 도구 3 · git diff 1 · 응답 2 · 입력 합계 비움" \
    "$(jq -r '"\(.tool_calls) \(.diff_calls) \(.num_turns) \(.input_total) \(.provider) \(.last_turn_usage.CachedTokens)"' <<<"$u" 2>/dev/null)" "3 1 2 null antigravity 900"
}

# ── 실행 ───────────────────────────────────────────────────────
for t in t_meta t_install_empty t_install_stacks t_install_packs t_install_update t_install_hooks t_install_guard t_configure t_gates t_orch_cli t_examples t_doctor t_decider_off t_decider_jev t_extract_errors t_loop_guard t_dispatch_inline t_review_metrics t_antigravity; do
  [[ -z $FILTER || $t == *"$FILTER"* ]] || continue
  echo; echo "## ${t#t_}"
  $t
done

echo
echo "결과: 통과 $N_OK / 실패 $N_FAIL"
if (( N_FAIL > 0 )); then printf '실패 목록:\n%s' "$FAILED"; exit 1; fi
