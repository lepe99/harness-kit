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
         HARNESS_SECRET_FILE SSM_PATH DRY_RUN RETRY AUTO_ROUTE DISPATCH_THINKING ALL KEY_NAME PROBE_BASE_URL; do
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
    case $rel in */smoke.d/*|scripts/orch.d/[!_]*) continue ;; esac   # source로만 읽는 파일은 실행 권한이 없어도 된다
    [[ -x $f ]] || out="$out$rel$NL"
  done < <(find "$KIT" -path "$KIT/.git" -prune -o -name '*.sh' -type f -print; echo "$KIT/.githooks/pre-commit")
  eq "실행하는 스크립트는 모두 실행 권한" "$out" ""

  lines=$(cat "$KIT/AGENTS.md" "$KIT/.harness/HARNESS.md" | wc -l | tr -d ' ')
  bytes=$(cat "$KIT/AGENTS.md" "$KIT/.harness/HARNESS.md" | wc -c | tr -d ' ')
  check "상시 로드 문서 ≤ 111줄 (현재 $lines)" test "$lines" -le 111
  check "상시 로드 문서 ≤ 10,785바이트 (현재 $bytes)" test "$bytes" -le 10785

  # 개인·사내 흔적 (패턴을 조각으로 만들어 이 파일 자신이 걸리지 않게 하고, tests/는 검색에서 뺀다)
  local pat="(^|[^[:alnum:]_])G""MS|ss""afy|gemini-4-n""eon|gemini-3\\.8|harness-kit-[a-z0-9-]+\\.md|하네스""백업|RETRO""SPECTIVE|/Us""ers/"
  out=$(grep -rniE "$pat" "$KIT" --exclude-dir=.git --exclude-dir=tests 2>/dev/null || true)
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
  for f in README.md CHANGELOG.md LICENSE CONTRIBUTING.md install.sh packs tests examples .github; do
    [[ -e $p/$f ]] && bad "키트 안내문·메타 미복사: $f"
  done
  ok "키트 안내문·메타 미복사 (README·LICENSE·install.sh·packs·tests·examples·.github)"
  lacks "키트 자체 .gitignore 미복사" "$(cat "$p/.gitignore")" "*.bak"
  eq ".gitignore 11줄" "$(grep -c . "$p/.gitignore")" "11"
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
  before=$(cd "$p" && cksum AGENTS.md harness.conf .harness/models.env .harness/NEXT.md .env.example .claude/settings.json scripts/smoke.d/*)
  local s1; s1=$(snap "$p")
  "$KIT/install.sh" "$p" --update --dry-run >/dev/null 2>&1
  eq "--update --dry-run: 변경 0건" "$(snap "$p")" "$s1"
  out=$(install_kit "$p" --update 2>&1); check "--update exit 0" test $? -eq 0
  check "--update: scripts/check.sh 갱신" cmp -s "$KIT/scripts/check.sh" "$p/scripts/check.sh"
  check "--update: HARNESS.md 갱신" cmp -s "$KIT/.harness/HARNESS.md" "$p/.harness/HARNESS.md"
  check "--update: templates/pr.md 갱신" cmp -s "$KIT/.harness/templates/pr.md" "$p/.harness/templates/pr.md"
  check "--update: .bak 백업 (check.sh·HARNESS.md·pr.md)" test -f "$p/scripts/check.sh.bak" -a -f "$p/.harness/HARNESS.md.bak" -a -f "$p/.harness/templates/pr.md.bak"
  check_not "--update: scripts/neon.sh 제거" test -e "$p/scripts/neon.sh"
  check "--update: neon.sh는 .bak으로 보관" test -f "$p/scripts/neon.sh.bak"
  eq "--update: 사용자 파일·smoke.d 보존" "$(cd "$p" && cksum AGENTS.md harness.conf .harness/models.env .harness/NEXT.md .env.example .claude/settings.json scripts/smoke.d/*)" "$before"
  out=$(install_kit "$p" --update 2>&1)
  lacks "--update 2회째: 갱신할 파일 없음" "$out" "키트 소유 파일 갱신"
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
  p=$(new_proj artifacts); "$kc/install.sh" "$p" --non-interactive >/dev/null 2>&1
  for f in .harness/models.local.env .env .env.local .harness/metrics .harness/reviews/.pending .harness/reviews/T1.md scripts/check.sh.bak; do
    [[ -e $p/$f ]] && bad "키트 실행 산출물 미복사: $f"
  done
  ok "키트 실행 산출물·개인 파일 미복사 (models.local.env·.env*·metrics·리뷰 결과·.bak)"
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
  out=$(cd "$p" && PATH="$P2" scripts/review-status.sh 2>&1)
  has "review-status.sh: 판정 읽기" "$out" "판정: PASS"
  out=$(cd "$p" && PATH="$P2" scripts/review-status.sh --done T1 2>&1)
  check "review-status.sh --done: done/으로 이동" test -f "$p/.harness/reviews/done/T1.md"
  rm -f "$argv"
  (cd "$p" && PATH="$P2" HK_ARGV="$argv" ROLE_TASK="codex/my-model:low" scripts/dispatch.sh task T2 "요약" >/dev/null 2>&1)
  wait_file "$argv"; has "cli: 지정 모델 → -m my-model" "$(tr '\n' ' ' <"$argv" 2>/dev/null)" " -m my-model "
  rm -f "$argv"
  (cd "$p" && PATH="$P2" HK_ARGV="$argv" ROLE_TASK="claude/default:high" scripts/dispatch.sh task T3 "요약" >/dev/null 2>&1)
  wait_file "$argv"; lacks_line "cli: claude/default → --model 생략" "$argv" "--model"
  has "cli: claude dontAsk 모드" "$(cat "$argv" 2>/dev/null)" "dontAsk"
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
  local f n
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
  lacks "doctor.sh: 시크릿 값 미노출" "$out" "doctor-secret-value-123456"
  # CLI: codex가 없고 gemini만 있으면 → 설치된 gemini로 바꾸는 models.local.env 예시
  path_without "$TMP/nocli" claude codex gemini
  mkdir -p "$TMP/onlygemini"; printf '#!/bin/sh\nexit 0\n' >"$TMP/onlygemini/gemini"; chmod +x "$TMP/onlygemini/gemini"
  out=$(cd "$p" && PATH="$TMP/onlygemini:$TMP/nocli" scripts/doctor.sh --cli 2>&1)
  has "doctor.sh --cli: 교차 리뷰 CLI 없음 경고" "$out" "교차 리뷰 CLI 'codex'가 없음"
  has "doctor.sh --cli: 설치된 CLI로 슬롯 예시" "$out" 'ROLE_REVIEW="gemini/default:medium"'
  out=$(cd "$p" && PATH="$TMP/nocli" scripts/doctor.sh --cli 2>&1)
  has "doctor.sh --cli: 다른 벤더 CLI 없음 안내" "$out" "다른 벤더 CLI"
  out=$(cd "$p" && PATH="$TMP/nocli" scripts/doctor.sh 2>&1); check "doctor.sh: jq·CLI 없는 PATH에서도 exit 0" test $? -eq 0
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

# ── 실행 ───────────────────────────────────────────────────────
for t in t_meta t_install_empty t_install_stacks t_install_packs t_install_update t_install_hooks t_install_guard t_gates t_orch_cli t_examples t_doctor t_decider_off t_decider_jev; do
  [[ -z $FILTER || $t == *"$FILTER"* ]] || continue
  echo; echo "## ${t#t_}"
  $t
done

echo
echo "결과: 통과 $N_OK / 실패 $N_FAIL"
if (( N_FAIL > 0 )); then printf '실패 목록:\n%s' "$FAILED"; exit 1; fi
