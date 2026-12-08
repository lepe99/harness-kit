#!/usr/bin/env bash
# harness-kit 코어 통합 테스트. 의존: bash·git·rsync·curl (+ python3·jq, 없으면 그 항목만 건너뜀). 틀은 tests/lib.sh.
#   /bin/bash tests/smoke-kit.sh            코어 전체 (팩·experimental까지: tests/all.sh)
#   /bin/bash tests/smoke-kit.sh install    이름에 "install"이 들어간 그룹만
#   KEEP=1 /bin/bash tests/smoke-kit.sh     실행 뒤 임시 폴더를 남긴다(실패 조사용)
source "$(dirname "$0")/lib.sh"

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
    case $rel in tests/lib.sh|*/smoke.d/*|scripts/orch.d/[!_]*|experimental/scripts/orch.d/[!_]*|experimental/examples/custom-orch.sh) continue ;; esac   # source로만 읽는 파일은 실행 권한이 없어도 된다
    [[ -x $f ]] || out="$out$rel$NL"
  done < <(find "$KIT" -path "$KIT/.git" -prune -o -name '*.sh' -type f -print; echo "$KIT/.githooks/pre-commit")
  eq "실행하는 스크립트는 모두 실행 권한" "$out" ""
  check_not "experimental/examples/custom-orch.sh는 source 전용(실행 권한 없음)" test -x "$KIT/experimental/examples/custom-orch.sh"

  # 키트 버전: .harness/VERSION == README 상단 버전 표기
  local kv rv
  kv=$(head -1 "$KIT/.harness/VERSION" 2>/dev/null | tr -d '[:space:]')
  rv=$(grep -m1 -oE '버전 \*\*v[0-9][0-9.]*' "$KIT/README.md" | sed 's/.*\*\*v//')
  check ".harness/VERSION 형식 (x.y.z: $kv)" bash -c '[[ $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]' _ "$kv"
  eq ".harness/VERSION == README 버전" "$rv" "$kv"

  # 문서 상대 링크: README.md·guides/*.md의 ](경로) 가 그 파일 폴더 기준으로 실재한다(#앵커·외부 URL 제외)
  out=""
  local doc dir l tgt
  for doc in "$KIT/README.md" "$KIT"/guides/*.md "$KIT/examples/README.md" "$KIT/experimental/README.md" "$KIT"/experimental/guides/*.md; do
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
  check "상시 로드 문서 ≤ 125줄 — 키트 템플릿 상한 (현재 $lines)" test "$lines" -le 125
  check "상시 로드 문서 ≤ 12,000바이트 — 키트 템플릿 상한 (현재 $bytes)" test "$bytes" -le 12000
  # 외부 에이전트 템플릿은 리뷰·태스크마다 매번 전송된다: v4.5.0 크기 + 약 10%. 올리려면 CHANGELOG에 사유를 적는다(CONTRIBUTING 1절)
  local t cap
  for t in review:3750 task:1160 audit:1880; do
    cap=${t#*:}; t=${t%%:*}; bytes=$(wc -c <"$KIT/.harness/templates/$t.md" | tr -d ' ')
    check "templates/$t.md ≤ ${cap}바이트 (현재 ${bytes})" test "$bytes" -le "$cap"
  done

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
  out=$(grep -nE '\$[A-Za-z_][A-Za-z0-9_]*[가-힣·→—…]' "$KIT"/install.sh "$KIT"/.githooks/pre-commit "$KIT"/scripts/*.sh "$KIT"/scripts/orch.d/*.sh "$KIT"/packs/*/scripts/*.sh "$KIT"/packs/*/scripts/smoke.d/*.sh "$KIT"/experimental/scripts/*.sh "$KIT"/experimental/scripts/orch.d/*.sh 2>/dev/null || true)
  eq "\$변수 바로 뒤에 한글·기호 없음(\${변수}로 쓴다)" "$out" ""
  # 코어 scripts/에는 옮긴·뺀 파일이 없다 (v4.5.0 빼기)
  out=""; for f in decide.sh gate-commit.sh gate-questions.json metrics.sh pull-secrets.sh probe.sh smoke.sh stack-run.sh orch.d/paseo.sh; do [[ -e $KIT/scripts/$f ]] && out="$out $f"; done
  eq "코어 scripts/에 experimental·팩·제거 파일 없음" "$out" ""
  # 문서가 없어진 옵션·스크립트를 안내하지 않고, 옛 시크릿 위치(../.secrets)는 새 위치·"옛" 안내와 같은 줄에서만 말한다 (v4.5.0 교차 리뷰 승격)
  local docs; docs=$(find "$KIT" -path "$KIT/.git" -prune -o -path "$KIT/.harness/reviews" -prune -o -name '*.md' -type f ! -name CHANGELOG.md -print)
  out=$(printf '%s\n' "$docs" | while IFS= read -r f; do grep -nE 'configure\.sh --(decider|mode)|probe\.sh' "$f" | sed "s|^|${f#"$KIT"/}:|"; done)
  eq "문서: 없어진 --decider·--mode·probe.sh 안내 없음" "$out" ""
  out=$(printf '%s\n' "$docs" | while IFS= read -r f; do grep -n '\.\./\.secrets' "$f" | grep -vE 'harness/secrets|옛' | sed "s|^|${f#"$KIT"/}:|"; done)
  eq "문서: ../.secrets는 옛 위치 안내로만" "$out" ""
  check_not "서브에이전트 정의 없음(.claude/agents/)" test -e "$KIT/.claude/agents/runner.md"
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
  for f in README.md CHANGELOG.md LICENSE CONTRIBUTING.md install.sh packs experimental tests examples guides .github; do
    [[ -e $p/$f ]] && bad "키트 안내문·메타 미복사: $f"
  done
  ok "키트 안내문·메타 미복사 (README·LICENSE·install.sh·packs·experimental·tests·examples·guides·.github)"
  local f; for f in scripts/smoke.sh scripts/stack-run.sh scripts/decide.sh scripts/gate-commit.sh scripts/metrics.sh scripts/probe.sh .claude/agents; do
    [[ -e $p/$f ]] && bad "코어 설치에 팩·experimental 파일 없음: $f"
  done
  ok "코어 설치: smoke·stack-run·Jev·metrics·probe·서브에이전트 없음"
  check ".harness/VERSION·TROUBLESHOOTING.md 복사" test -f "$p/.harness/VERSION" -a -f "$p/.harness/TROUBLESHOOTING.md"
  check "scripts/configure.sh 복사(실행 권한)" test -x "$p/scripts/configure.sh"
  lacks "키트 자체 .gitignore 미복사" "$(cat "$p/.gitignore")" "*.bak"
  eq ".gitignore 13줄" "$(grep -c . "$p/.gitignore")" "13"
  has_line ".gitignore: .harness/.gate/" "$p/.gitignore" ".harness/.gate/"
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
  check_not "--non-interactive: ~/.config/harness 미생성" test -e "$HOME/.config/harness"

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
  check "Gradle/Spring: START_CMD 감지 → 팩 app(smoke.sh) 자동 설치" test -x "$p/scripts/smoke.sh"
  [[ -e $p/README.md || -e $p/install.sh ]] && bad "Gradle/Spring: 안내문 미복사" || ok "Gradle/Spring: 안내문 미복사"
  # Gradle 라이브러리 (Spring 아님)
  p=$(new_proj gradlelib); printf "plugins { id 'java-library' }\n" >"$p/build.gradle.kts"
  install_kit "$p" >/dev/null 2>&1
  eq "Gradle(비Spring): TEST_CMD" "$(conf_get "$p" TEST_CMD)" "gradle test --console=plain"
  eq "Gradle(비Spring): START_CMD 빈 값" "$(conf_get "$p" START_CMD)" ""
  check_not "Gradle(비Spring): START_CMD 없으면 smoke.sh 없음" test -e "$p/scripts/smoke.sh"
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
  check_not "모노레포(--non-interactive): stack-run.sh도 복사하지 않음" test -e "$p/scripts/stack-run.sh"
  # 모노레포 + --write-stacks: stacks.conf 생성, harness.conf에 stack-run.sh 연결
  p=$(new_proj monows); mkdir -p "$p/api" "$p/web"; printf 'pytest\nruff\n' >"$p/api/requirements.txt"; printf '{"scripts":{"test":"jest"}}' >"$p/web/package.json"
  install_kit "$p" --write-stacks >/dev/null 2>&1
  has_line "--write-stacks: api test 줄" "$p/.harness/stacks.conf" "api|test|cd api && pytest --junitxml=../reports/junit-api.xml"
  has_line "--write-stacks: api lint 줄" "$p/.harness/stacks.conf" "api|lint|cd api && ruff check ."
  has_line "--write-stacks: web test 줄" "$p/.harness/stacks.conf" "web|test|cd web && npm test"
  eq "--write-stacks: TEST_CMD 연결" "$(conf_get "$p" TEST_CMD)" "scripts/stack-run.sh test"
  eq "--write-stacks: LINT_CMD 연결" "$(conf_get "$p" LINT_CMD)" "scripts/stack-run.sh lint"
  eq "--write-stacks: TEST_REPORTS" "$(conf_get "$p" TEST_REPORTS)" "reports/junit-api.xml"
  check "--write-stacks: 팩 monorepo(stack-run.sh) 자동 설치" test -x "$p/scripts/stack-run.sh"
  # Rust
  p=$(new_proj rust); printf '[package]\nname = "a"\n' >"$p/Cargo.toml"
  install_kit "$p" >/dev/null 2>&1
  eq "Rust: TEST_CMD" "$(conf_get "$p" TEST_CMD)" "cargo test"
  lacks "Rust: LINT_CMD에 -D warnings 없음(저장소 CI보다 엄격하지 않게)" "$(conf_get "$p" LINT_CMD)" "-D warnings"
  # 기존 harness.conf는 감지로 덮어쓰지 않는다
  p=$(new_proj hadconf); printf 'module x\n' >"$p/go.mod"; printf 'TEST_CMD="mine"\n' >"$p/harness.conf"
  install_kit "$p" >/dev/null 2>&1
  eq "기존 harness.conf 보존" "$(cat "$p/harness.conf")" 'TEST_CMD="mine"'
}

t_install_packs() {
  local p out
  p=$(new_proj packs)
  out=$(install_kit "$p" --pack ui --pack infra --pack=cli 2>&1); check "--pack ui·infra·cli exit 0" test $? -eq 0
  for f in docs/design-system.md scripts/smoke.d/10-ui-visual.sh .harness/templates/ui-review.md scripts/smoke.sh scripts/smoke.d/00-boot.sh \
           docs/design-infra.md .claude/settings.infra.example.json harness.conf.infra.example \
           scripts/verify-cli.sh harness.conf.cli.example; do
    [[ -f $p/$f ]] || bad "팩 파일 복사: $f"
  done
  ok "팩 파일 복사 (ui·infra·cli, ui는 app 포함)"
  has "팩 안내 출력" "$out" "팩 infra:"
  p=$(new_proj packmono)
  out=$(install_kit "$p" --pack monorepo 2>&1); check "--pack monorepo exit 0" test $? -eq 0
  check "--pack monorepo: stack-run.sh(실행 권한)" test -x "$p/scripts/stack-run.sh"
  p=$(new_proj badpack)
  "$KIT/install.sh" "$p" --pack gui >/dev/null 2>&1; eq "잘못된 팩 → exit 2" "$?" "2"
  eq "잘못된 팩 → 아무것도 쓰지 않음" "$(ls -A "$p" | grep -v '^\.git$')" ""
}

t_install_update() {
  local p before out
  p=$(new_proj update); install_kit "$p" --pack app >/dev/null 2>&1
  # 예전 버전을 흉내: 키트 소유 파일을 바꾸고, 제거된 파일과 프로젝트 고유 파일을 둔다
  echo "# old" >>"$p/scripts/check.sh"; echo "old" >>"$p/.harness/HARNESS.md"; echo "old" >>"$p/.harness/templates/pr.md"
  echo 'echo neon' >"$p/scripts/neon.sh"; echo 'check 50-mine GET / "" ""' >"$p/scripts/smoke.d/50-mine.sh"
  echo "# custom" >>"$p/scripts/smoke.d/00-boot.sh"; echo "MY RULES" >>"$p/AGENTS.md"; conf_add "$p" 'TEST_CMD="mine"'
  echo 'ROLE_REVIEW="claude/default"' >>"$p/.harness/models.env"; echo "- [ ] mine" >>"$p/.harness/NEXT.md"
  echo "4.4.1" >"$p/.harness/VERSION"
  echo "# old" >>"$p/scripts/smoke.sh"; echo 'echo probe' >"$p/scripts/probe.sh"
  mkdir -p "$p/.claude/agents"; echo "r" >"$p/.claude/agents/runner.md"; echo 'echo jev' >"$p/scripts/decide.sh"
  # ≤ v4.5.2: 검사 게이트 훅이 없던 설치(사용자 소유 .claude/settings.json은 덮어쓰지 않는다)
  printf '{"permissions":{"deny":["Read(**/.env)"]}}\n' >"$p/.claude/settings.json"; rm -rf "$p/.codex" "$p/.agents" "$p/scripts/stop-gate.sh"
  has "--update --dry-run: 새 훅 파일 예정" "$("$KIT/install.sh" "$p" --update --dry-run 2>&1)" "+ .codex/hooks.json"
  before=$(cd "$p" && cksum AGENTS.md harness.conf .harness/models.env .harness/NEXT.md .env.example .claude/settings.json scripts/smoke.d/*)
  local s1; s1=$(snap "$p")
  "$KIT/install.sh" "$p" --update --dry-run >/dev/null 2>&1
  eq "--update --dry-run: 변경 0건" "$(snap "$p")" "$s1"
  out=$(install_kit "$p" --update 2>&1); check "--update exit 0" test $? -eq 0
  check "--update: scripts/check.sh 갱신" cmp -s "$KIT/scripts/check.sh" "$p/scripts/check.sh"
  check "--update: HARNESS.md 갱신" cmp -s "$KIT/.harness/HARNESS.md" "$p/.harness/HARNESS.md"
  check "--update: templates/pr.md 갱신" cmp -s "$KIT/.harness/templates/pr.md" "$p/.harness/templates/pr.md"
  check "--update: 설치된 팩 app의 smoke.sh도 갱신" cmp -s "$KIT/packs/app/scripts/smoke.sh" "$p/scripts/smoke.sh"
  check_not "--update: 제거된 probe.sh 정리" test -e "$p/scripts/probe.sh"
  check_not "--update: 제거된 서브에이전트 정의 정리" test -e "$p/.claude/agents/runner.md"
  check "--update: 새 훅 파일(.codex·.agents)·stop-gate.sh 복사" test -f "$p/.codex/hooks.json" -a -f "$p/.agents/hooks.json" -a -x "$p/scripts/stop-gate.sh"
  has "--update: Claude 게이트 훅 합치기 안내" "$out" "검사 게이트 훅(Claude)이 연결되지 않았다"
  has "--update 뒤 doctor: Claude 게이트 미연결" "$(cd "$p" && scripts/doctor.sh 2>&1)" "검사 게이트 미연결: claude(.claude/settings.json)"
  check "--update: experimental로 옮긴 파일은 지우지 않음" test -e "$p/scripts/decide.sh"
  has "--update: experimental로 옮긴 파일 안내" "$out" "v4.5.0부터 코어가 아닌 파일"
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
  has "비밀 키 있음: 기본 위치는 ~/.config/harness/secrets/" "$out" "$HOME/.config/harness/secrets/secrets.env"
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

t_configure() {
  local p q out rc m0 s1 kc lf
  p=$(new_proj configure); install_kit "$p" >/dev/null 2>&1
  cp "$KIT/experimental/examples/custom-orch.sh" "$p/scripts/orch.d/myorch.sh"   # 사용자 어댑터(--orch 검증용)
  lf="$p/.harness/models.local.env"; m0=$(cksum <"$p/.harness/models.env")
  out=$(cd "$p" && scripts/configure.sh --show 2>&1); eq "configure --show: exit 0" "$?" "0"
  has "configure --show: models.env 기본값과 출처" "$out" "codex/default:medium"
  has "configure --show: 실효 교차 리뷰 슬롯" "$out" "실제 교차 리뷰 슬롯: codex/default:medium"
  mkdir -p "$TMP/cfg-fc"; printf '#!/bin/sh\nexit 0\n' >"$TMP/cfg-fc/claude"; chmod +x "$TMP/cfg-fc/claude"; path_without "$TMP/cfg-nc" claude
  out=$(cd "$p" && PATH="$TMP/cfg-fc:$TMP/cfg-nc" MAIN_VENDOR=codex scripts/configure.sh --show 2>&1)
  has "configure --show: 같은 벤더 + 대체 CLI 있음 → FALLBACK 사용 표시" "$out" "실제 교차 리뷰 슬롯: claude/default:medium (ROLE_REVIEW가 메인"
  out=$(cd "$p" && PATH="$TMP/cfg-nc" MAIN_VENDOR=codex scripts/configure.sh --show 2>&1)
  has "configure --show: 대체 CLI(claude) 없음 → 같은 벤더 유지" "$out" "실제 교차 리뷰 슬롯: codex/default:medium (codex, 메인 codex)"
  has "configure --show: 환경변수 출처" "$out" "(환경변수)"
  # dry-run: 0변경
  out=$(cd "$p" && scripts/configure.sh --dry-run --main codex --review claude/default:medium 2>&1); eq "configure --dry-run: exit 0" "$?" "0"
  has "configure --dry-run: 예정 내용" "$out" 'ROLE_REVIEW="claude/default:medium"'
  check_not "configure --dry-run: models.local.env 미생성" test -e "$lf"
  # 저장: agy → antigravity 정규화, models.env 무변경, --no-doctor면 확인 생략
  out=$(cd "$p" && scripts/configure.sh --main agy --review claude/default:medium --orch myorch --no-doctor 2>&1); eq "configure 저장: exit 0" "$?" "0"
  has_line "configure: agy → antigravity" "$lf" 'MAIN_VENDOR="antigravity"'
  has_line "configure: ORCH_BACKEND" "$lf" 'ORCH_BACKEND="myorch"'
  eq "configure: models.env 무변경" "$(cksum <"$p/.harness/models.env")" "$m0"
  lacks "configure --no-doctor: doctor.sh 미실행" "$out" "교차 리뷰 CLI:"
  eq "configure: load_models 값 일치" "$(cd "$p" && bash -c 'source scripts/lib.sh; load_models; echo "$MAIN_VENDOR $ROLE_REVIEW $ORCH_BACKEND"')" "antigravity claude/default:medium myorch"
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
  for args in "--main gemini" "--review claude/a;id" "--orch nonexistent" "--show --main codex" "--review claude" "--mode loud" "--bogus"; do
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
  has "configure: 같은 벤더 리뷰 안내" "$out" "교차 검증은 아니며 같은 구독 한도를 공유"
  # 환경변수 우선 경고는 cli가 아닌 어댑터에서도 출력되어야 한다(cli 조기 반환 회귀)
  out=$(cd "$p" && ROLE_REVIEW="codex/default" scripts/configure.sh --orch myorch --review codex/default:high --no-doctor 2>&1)
  has "configure: 사용자 어댑터에서도 환경변수 우선 경고" "$out" "환경변수 ROLE_REVIEW 가 설정돼 있어"
  # 빈 리뷰 슬롯일 때 --show 포맷
  out=$(cd "$p" && ROLE_REVIEW="" ROLE_REVIEW_FALLBACK="" scripts/configure.sh --show 2>&1)
  has "configure --show: 빈 슬롯 깔끔한 표기" "$out" "실제 교차 리뷰 슬롯: 없음 (메인 "
  lacks "configure --show: 빈 슬롯 쉼표 오표기 없음" "$out" "(, 메인"
  # 의사결정 레이어는 experimental — --decider·--mode는 안내와 함께 exit 2
  out=$(cd "$p" && scripts/configure.sh --decider jev --no-doctor 2>&1); eq "configure --decider → exit 2" "$?" "2"
  has "configure --decider: experimental 안내" "$out" "experimental/README.md"
  # --root: 키트 폴더의 개인 설정을 읽지 않고, 시크릿 안내도 대상 기준
  kc="$TMP/kitcopy-cfg"; rsync -a --exclude .git "$KIT/" "$kc/"
  printf 'DECIDER_PROVIDER="jev"\nROLE_REVIEW="kit/leak"\n' >"$kc/.harness/models.local.env"
  q="$TMP/ws/cfgroot"; rm -rf "$q"; mkdir -p "$q"; s1=$(snap "$q")
  out=$("$kc/scripts/configure.sh" --root "$q" --dry-run --no-doctor --main codex 2>&1); eq "configure --root --dry-run: exit 0" "$?" "0"
  lacks "configure --root: 키트 local 값 미노출" "$out" "kit/leak"
  eq "configure --root --dry-run: 대상 변경 0건" "$(snap "$q")" "$s1"
  out=$("$kc/scripts/configure.sh" --root "$q" --show 2>&1)
  has "configure --root --show: 대상에 models.env 없으면 키트 기본값" "$out" "models.env(키트 기본)"
  lacks "configure --root --show: 키트 local 값 미노출" "$out" "kit/leak"
  # --reset은 v4.6.0에 제거(개인 설정 되돌리기 = models.local.env 삭제)
  (cd "$p" && scripts/configure.sh --reset >/dev/null 2>&1); eq "configure --reset: 없는 옵션 → exit 2" "$?" "2"
  rm -f "$lf"
  # jq 없는 PATH · 인자 없음(대화형 없음: 실효 설정 + 사용법, 파일은 그대로)
  path_without "$TMP/cfg-nocli" jq claude codex agy paseo gemini
  out=$(cd "$p" && PATH="$TMP/cfg-nocli" scripts/configure.sh --main codex --review claude/default:low --no-doctor 2>&1); eq "configure: jq 없는 PATH exit 0" "$?" "0"
  rm -f "$lf"
  out=$(cd "$p" && printf '2\nclaude\n' | PATH="$TMP/cfg-nocli" scripts/configure.sh 2>&1); eq "configure 인자 없음: exit 0" "$?" "0"
  has "configure 인자 없음: 실효 설정" "$out" "실효 설정"
  has "configure 인자 없음: 사용법" "$out" "--main <claude|codex|antigravity>"
  check_not "configure 인자 없음: 입력을 읽어 저장하지 않음" test -e "$lf"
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
  # START_CMD만 있고 smoke.sh(팩 app)가 없으면 안내와 함께 exit 2
  conf_add "$p" "START_CMD='true'"
  out=$(cd "$p" && scripts/verify.sh 2>&1); eq "verify.sh: START_CMD만 있고 smoke.sh 없음 → exit 2" "$?" "2"
  has "verify.sh: 팩 app 안내" "$out" "--pack app"
  cp "$TMP/conf.orig" "$p/harness.conf"
  # --auto는 experimental(gate-commit.sh가 없으면 안내와 함께 실패)
  echo "x" >"$p/x.txt"; commit_all "$p" x
  out=$(cd "$p" && DRY_RUN=1 scripts/dispatch.sh review G1 HEAD~1..HEAD --auto 2>&1); check_not "dispatch --auto: gate-commit.sh 없으면 실패" test $? -eq 0
  has "dispatch --auto: experimental 안내" "$out" "experimental"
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
  local RETRY=1; export RETRY   # 같은 범위(HEAD~1..HEAD)를 ID만 바꿔 여러 번 리뷰한다(같은 범위 중복 생략 우회)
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
  has "review-status.sh: !! 줄에 로그의 실패 원인 1줄" "$out" "원인(로그 .harness/reviews/.logs/T4.log): usage limit reached"
  # 마찰 로그에 기록된 실패 유형(할당량 429 · 미로그인 · agy effort 충돌)과 RETRY 뒤 구간 한정
  local l="$p/.harness/reviews/.logs/T4.log" c
  for c in "RESOURCE_EXHAUSTED 429 Individual quota reached" "Not logged in · Please run /login" "--model gemini-x-medium conflicts with --effort=low"; do
    printf '== 2026-12-04 10:00:00 retry\n%s\n' "$c" >>"$l"
    out=$(cd "$p" && PATH="$P2" scripts/review-status.sh 2>&1)
    has "review-status.sh: 실패 원인 표시 — ${c:0:20}" "$out" "$c"
  done
  printf '== 2026-12-04 10:05:00 retry\n그냥 출력\n' >>"$l"
  out=$(cd "$p" && PATH="$P2" scripts/review-status.sh 2>&1)
  lacks "review-status.sh: 마지막 실행 구간에 원인 줄 없으면 표시 안 함(이전 실행 오류 제외)" "$out" "원인(로그"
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

t_examples() {
  local f n out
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
  lacks "doctor.sh: 의사결정 레이어(experimental)는 꺼져 있으면 표시 안 함" "$out" "의사결정 레이어"
  has "doctor.sh: 키트 버전 헤더" "$(head -1 <<<"$out")" "harness-kit v$(head -1 "$KIT/.harness/VERSION")"
  has "doctor.sh: WARN 있으면 문제 해결 가이드 안내" "$out" "문제 해결 가이드: .harness/TROUBLESHOOTING.md"
  # Claude 차단 규칙: 빠지면 env-check WARN, doctor는 시크릿 WARN 한 건으로만 센다(내용은 들여 쓴 줄로)
  cp "$p/.claude/settings.json" "$TMP/doctor-settings.json"
  printf '{"permissions":{"deny":["Read(**/.env.example)"]}}\n' >"$p/.claude/settings.json"
  out=$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/env-check.sh 2>&1)
  has "env-check.sh: 시크릿 폴더 deny 없음 경고" "$out" "WARN Claude deny 규칙에 시크릿 폴더(~/.config/harness/secrets/) 없음"
  has "env-check.sh: .env.example만 있으면 .env deny 없음 경고" "$out" "WARN Claude deny 규칙에 .env 읽기 차단 없음"
  out=$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/doctor.sh 2>&1)
  eq "doctor.sh: 시크릿 WARN 한 줄로만 집계" "$(grep -c '^\[WARN\] .*Claude deny' <<<"$out")" "0"
  has "doctor.sh: env-check 경고 내용 연계" "$out" "· WARN Claude deny 규칙에 .env 읽기 차단 없음"
  printf '{"permissions":{"deny":["Read(.env)","Read(~/.config/harness/secrets/**)"]}}\n' >"$p/.claude/settings.json"
  lacks "env-check.sh: Read(.env) 인정" "$(cd "$p" && HARNESS_SECRET_FILE="$sec" scripts/env-check.sh 2>&1)" "Claude deny"
  printf '{"permissions":{"deny":["Read(**/.env*)","Read(~/.config/harness/secrets/**)"]}}\n' >"$p/.claude/settings.json"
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
  mkdir -p "$TMP/sk-fc"; printf '#!/bin/sh\nexit 0\n' >"$TMP/sk-fc/claude"; chmod +x "$TMP/sk-fc/claude"   # 대체 슬롯 CLI가 있어야 전환된다(effective_review_slot)
  out=$(dr env PATH="$TMP/sk-fc:$PATH" MAIN_VENDOR="codex" ROLE_REVIEW="codex/default" ROLE_REVIEW_FALLBACK="claude/default"); lacks "doctor.sh 스킬: claude 리뷰어면 경고 없음" "$out" "가 읽는 전역 스킬"
  rm -rf "$fh/.agents/skills/s20"
  out=$(dr env ROLE_REVIEW="codex/default"); lacks "doctor.sh 스킬: 19개면 경고 없음" "$out" "가 읽는 전역 스킬"
  rm -rf "$fh"
}

t_secrets_location() {
  local p out home leg
  p=$(new_proj secloc); printf 'API_KEY=\n' >"$p/.env.example"; install_kit "$p" >/dev/null 2>&1; commit_all "$p"
  home="$HOME/.config/harness/secrets/secloc.env"; leg="$TMP/ws/.secrets/secloc.env"
  eq "기본 위치 = ~/.config/harness/secrets/<repo>.env" "$(cd "$p" && bash -c 'source scripts/lib.sh; secret_file')" "$home"
  out=$(cd "$p" && scripts/init-secrets.sh 2>&1); check "init-secrets.sh: 기본 위치에 생성" test -f "$home"
  eq "init-secrets.sh: 파일 600" "$(stat -c %a "$home" 2>/dev/null || stat -f %Lp "$home")" "600"
  check_not "init-secrets.sh: ../.secrets/ 미생성" test -e "$TMP/ws/.secrets"
  rm -rf "$HOME/.config/harness"
  # 옛 위치(../.secrets/, v4.4 이하)는 v4.6.0부터 읽지 않는다
  mkdir -p "$TMP/ws/.secrets"; printf 'API_KEY=legacy-value-123456\n' >"$TMP/ws/.secrets/secloc.env"
  eq "옛 위치(../.secrets/)는 읽지 않음" "$(cd "$p" && bash -c 'source scripts/lib.sh; secret_file')" "$home"
  lacks "env-check.sh: 값 미노출" "$(cd "$p" && scripts/env-check.sh 2>&1)" "legacy-value-123456"
  rm -rf "$TMP/ws/.secrets" "$HOME/.config/harness"
  # .claude/settings.json을 gitignore하면 doctor가 경고
  printf '.claude/\n' >>"$p/.gitignore"
  has "doctor.sh: .claude/ gitignore 경고" "$(cd "$p" && scripts/doctor.sh 2>&1)" ".claude/settings.json이 .gitignore로 제외됨"
  printf '.agents/\n' >>"$p/.gitignore"
  has "doctor.sh: .agents/ gitignore 경고(게이트 훅)" "$(cd "$p" && scripts/doctor.sh 2>&1)" ".agents/hooks.json이 .gitignore로 제외됨"
  has "install.sh: .agents/ gitignore 경고(게이트 훅)" "$(install_kit "$p" 2>&1)" ".gitignore가 .agents/hooks.json 을 제외한다"
}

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
}

t_dispatch_inline() {
  local RETRY=1; export RETRY   # 같은 범위(HEAD~1..HEAD)를 ID만 바꿔 여러 번 리뷰한다(같은 범위 중복 생략 우회)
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

t_review_metrics() {
  local RETRY=1; export RETRY   # 같은 범위(HEAD~1..HEAD)를 ID만 바꿔 여러 번 리뷰한다(같은 범위 중복 생략 우회)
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
  # 리뷰 완료 기록(reviews.jsonl)은 --done이 남긴다(집계는 experimental metrics.sh)
  (cd "$p" && PATH="$d:$PATH" scripts/review-status.sh --done M1 >/dev/null 2>&1; PATH="$d:$PATH" scripts/review-status.sh --done M2 >/dev/null 2>&1)
  # jq가 없으면 예전처럼 텍스트 모드로 띄우고 사용량은 남기지 않는다
  mkdir -p "$TMP/nojq-m"; path_without "$TMP/nojq-m" jq codex claude; ln -sf "$d/claude" "$TMP/nojq-m/claude"
  echo "export const c = 1;" >"$p/src/c.js"; commit_all "$p" nojq
  (cd "$p" && PATH="$TMP/nojq-m" MAIN_VENDOR=codex ROLE_REVIEW="claude/default" scripts/dispatch.sh review M4 HEAD~1..HEAD >/dev/null 2>&1)
  check "--done: reviews.jsonl 기록" grep -q '"id":"M1"' "$p/.harness/metrics/reviews.jsonl"
  check "jq 없음: claude 텍스트 모드로 결과 파일 생성" wait_file "$p/.harness/reviews/M4.md"
  lacks "jq 없음: 사용량 기록 없음" "$(cat "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null)" '"id":"M4"'
}

t_antigravity() {
  local RETRY=1; export RETRY   # 같은 범위(HEAD~1..HEAD)를 ID만 바꿔 여러 번 리뷰한다(같은 범위 중복 생략 우회)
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
  # 벤더 판정: antigravity 기본 → antigravity, 모델이 claude면 claude
  eq "slot_vendor: antigravity/default → antigravity" "$(cd "$p" && bash -c 'source scripts/lib.sh; slot_vendor antigravity/default')" "antigravity"
  eq "slot_vendor: agy/claude-sonnet → claude" "$(cd "$p" && bash -c 'source scripts/lib.sh; slot_vendor agy/claude-sonnet-4:high')" "claude"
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
  for i in $(seq 1 50); do echo "line $i"; done >>"$p/src/a.js"; commit_all "$p" big   # 40줄 넘는 diff: 자동 low로 낮추지 않는다
  (cd "$p" && PATH="$d:$PATH" ROLE_REVIEW="antigravity/gem-x-high:xhigh" scripts/dispatch.sh review A1x HEAD~1..HEAD >/dev/null 2>&1)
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
  # 모르는 프로바이더 슬롯(예전 gemini/…)은 지원 프로바이더 안내와 함께 실패한다
  out=$(cd "$p" && PATH="$d:$PATH" ROLE_REVIEW="gemini/default" scripts/dispatch.sh review A3 HEAD~1..HEAD 2>&1)
  has "모르는 프로바이더 슬롯: 안내" "$out" "지원하지 않는 프로바이더"
  # agy plan 모드가 아니면 막는다(MODE_antigravity로 기본 모드를 강제해도)
  out=$(cd "$p" && PATH="$d:$PATH" ROLE_REVIEW="antigravity/default" MODE_antigravity=auto scripts/dispatch.sh review A4 HEAD~1..HEAD 2>&1)
  has "agy: plan 외 모드 차단" "$out" "허용하지 않음 (plan"
  # REVIEW_USAGE=0: 사용량을 남기지 않는다
  echo "c" >>"$p/src/a.js"; commit_all "$p" c2
  (cd "$p" && PATH="$d:$PATH" REVIEW_USAGE=0 ROLE_REVIEW="antigravity/default" scripts/dispatch.sh review A5 HEAD~1..HEAD >/dev/null 2>&1)
  check "REVIEW_USAGE=0: 리뷰는 그대로" wait_file "$p/.harness/reviews/A5.md"
  lacks "REVIEW_USAGE=0: 사용량 기록 없음" "$(cat "$p/.harness/metrics/reviewer-usage.jsonl" 2>/dev/null)" '"id":"A5"'
  unset HK_AGY_ARGV HK_AGY_STDIN

}

t_stop_gate() {
  # 검사 게이트 훅(scripts/stop-gate.sh). 입력은 S1 벤더 프로브 실측 덤프(경로만 익명화, tests/fixtures/gate/)
  local FX="$KIT/tests/fixtures/gate" v p q out cmd fpb wt
  sg() { local d=$1 e=$2 f=$3; shift 3; (cd "$d" && env "$@" scripts/stop-gate.sh "$v" "$e" <"$FX/$v-$f.json" 2>&1); }
  blk() { if [[ $v == agy ]]; then echo '"decision":"continue"'; else echo '"decision":"block"'; fi; }
  okout() { if [[ $v == claude ]]; then echo ""; else echo "{}"; fi; }
  for v in claude codex agy; do
    p=$(new_proj "gate-$v"); printf 'x = 1\n' >"$p/a.py"; install_kit "$p" >/dev/null 2>&1; commit_all "$p" init
    sg "$p" start start >/dev/null
    eq "$v: 변경 없음 → 허용" "$(sg "$p" stop stop)" "$(okout)"
    printf 'x = 2\n' >"$p/a.py"
    out=$(sg "$p" stop stop); has "$v: 바뀜 → 벤더 형식으로 차단" "$out" "$(blk)"
    has "$v: 차단 이유(파일 수·check.sh)" "$out" "코드가 바뀌었다(1개 파일) → scripts/check.sh를 실행한다"
    eq "$v: 같은 지문 재차단 없음" "$(sg "$p" stop stop)" "$(okout)"
    printf 'x = 3\n' >"$p/a.py"
    eq "$v: 재진입 표시 → 허용" "$(sg "$p" stop stop-reentry)" "$(okout)"
    has "$v: 지문이 또 바뀌면 다시 1회 차단" "$(sg "$p" stop stop)" "$(blk)"
    (cd "$p" && scripts/check.sh >/dev/null 2>&1)
    check "$v: check.sh PASS → .harness/.gate/pass" test -s "$p/.harness/.gate/pass"
    printf 'x = 4\n' >"$p/a.py"; (cd "$p" && scripts/check.sh >/dev/null 2>&1)
    eq "$v: 지문 == pass → 허용" "$(sg "$p" stop stop)" "$(okout)"
    printf '# t\n' >"$p/README.md"; printf -- '- t\n' >>"$p/.harness/NEXT.md"; commit_all "$p" docs
    eq "$v: check PASS 뒤 README·NEXT.md 수정·커밋 → 허용" "$(sg "$p" stop stop)" "$(okout)"
    printf 'x = 5\n' >"$p/a.py"
    eq "$v: HARNESS_ROLE → 허용" "$(sg "$p" stop stop HARNESS_ROLE=reviewer)" "$(okout)"
    touch "$p/.harness/.gate/disabled"; eq "$v: .gate/disabled → 허용" "$(sg "$p" stop stop)" "$(okout)"; rm -f "$p/.harness/.gate/disabled"
    # 훅 파일의 명령 그대로(agy는 .agents/에서 돈다 — S1 실측)
    case $v in claude) f=.claude/settings.json; d=. ;; codex) f=.codex/hooks.json; d=. ;; agy) f=.agents/hooks.json; d=.agents ;; esac
    cmd=$(grep -F "stop-gate.sh $v stop" "$p/$f" | sed -E 's/^ *"command": "(.*)",?$/\1/; s/\\"/"/g')
    out=$(cd "$p/$d" && sh -c "$cmd" <"$FX/$v-stop.json" 2>&1); has "$v: 훅 파일 명령으로 실행 → 차단" "$out" "$(blk)"
    out=$(cd "$TMP" && sh -c "$cmd" <"$FX/$v-stop.json" 2>&1); eq "$v: 훅 명령 — 저장소 밖에서는 허용" "$out" "$(okout)"
    check_not "$v: 내부 오류 없음(error.log)" test -e "$p/.harness/.gate/error.log"
  done
  # 훅 명령: 하네스가 없는 하위 저장소에서 상위 폴더의 다른 프로젝트 stop-gate.sh를 실행하지 않는다
  q="$TMP/ws/gate-parent"; rm -rf "$q"; mkdir -p "$q/scripts" "$q/child"
  printf '#!/bin/sh\necho PARENT-RAN\n' >"$q/scripts/stop-gate.sh"; chmod +x "$q/scripts/stop-gate.sh"; git -C "$q/child" init -q
  for v in claude codex agy; do
    case $v in claude) f=.claude/settings.json ;; codex) f=.codex/hooks.json ;; agy) f=.agents/hooks.json ;; esac
    cmd=$(grep -F "stop-gate.sh $v stop" "$KIT/$f" | sed -E 's/^ *"command": "(.*)",?$/\1/; s/\\"/"/g')
    out=$(cd "$q/child" && CLAUDE_PROJECT_DIR="" sh -c "$cmd" <"$FX/$v-stop.json" 2>&1)
    eq "$v: 하위 저장소(하네스 없음) → 상위 stop-gate.sh 미실행·허용" "$out" "$(okout)"
  done
  # agy: 백그라운드 작업을 기다리며 멈춘 Stop(fullyIdle=false)은 막지 않는다
  v=agy; p="$TMP/ws/gate-agy"; printf 'x = 77\n' >"$p/a.py"
  sed 's/"fullyIdle": true/"fullyIdle": false/' "$FX/agy-stop.json" >"$TMP/agy-notidle.json"
  rm -f "$p/.harness/.gate"/s-*; (cd "$p" && scripts/stop-gate.sh agy start <"$FX/agy-start.json" >/dev/null 2>&1); printf 'x = 78\n' >"$p/a.py"
  eq "agy: fullyIdle=false → 허용" "$(cd "$p" && scripts/stop-gate.sh agy stop <"$TMP/agy-notidle.json" 2>&1)" "{}"
  check_not "agy: fullyIdle=false → blocked 기록 없음" grep -q '^blocked=' "$p"/.harness/.gate/s-*
  has "agy: 그 뒤 fullyIdle=true → 차단" "$(cd "$p" && scripts/stop-gate.sh agy stop <"$FX/agy-stop.json" 2>&1)" '"decision":"continue"'
  # agy SessionStart: HARNESS.md를 시스템 메시지로 주입(F-30). 리뷰어(HARNESS_ROLE)·claude·codex는 출력 없음
  out=$(cd "$p" && scripts/stop-gate.sh agy start <"$FX/agy-start.json" 2>&1)
  has "agy start: injectSteps 시스템 메시지" "$out" '{"injectSteps":[{"systemMessage":{"systemMessage":"# HARNESS.md'
  has "agy start: HARNESS.md 본문(줄바꿈 이스케이프)" "$out" '\n## 3. 리뷰 처리'
  eq "agy start: 한 줄 JSON" "$(printf '%s\n' "$out" | grep -c .)" "1"
  if command -v python3 >/dev/null; then check "agy start: 유효한 JSON" python3 -c 'import json,sys; json.loads(sys.argv[1])' "$out"; fi
  eq "agy start: 리뷰어(HARNESS_ROLE) → 주입 없음" "$(cd "$p" && HARNESS_ROLE=reviewer scripts/stop-gate.sh agy start <"$FX/agy-start.json" 2>&1)" ""
  eq "claude start: 주입 없음" "$(cd "$TMP/ws/gate-claude" && scripts/stop-gate.sh claude start <"$FX/claude-start.json" 2>&1)" ""
  # 지문: 대문자 .MD 문서도 뺀다
  v=claude; p="$TMP/ws/gate-claude"; (cd "$p" && scripts/check.sh >/dev/null 2>&1)
  printf 'note\n' >"$p/NOTE.MD"; commit_all "$p" note-md
  eq "지문: NOTE.MD(대문자) 추가·커밋 → 지문 그대로" "$(cd "$p" && bash -c 'source scripts/lib.sh; tree_fingerprint')" "$(cat "$p/.harness/.gate/pass")"
  # doctor·install: Claude SessionStart 누락 → 미연결 / 기존 .codex·.agents 훅 파일 보존 + 합치기 안내
  q=$(new_proj gate-partial); install_kit "$q" >/dev/null 2>&1
  grep -vF 'stop-gate.sh claude start' "$q/.claude/settings.json" >"$TMP/cs.json"; cp "$TMP/cs.json" "$q/.claude/settings.json"
  has "doctor.sh: Claude SessionStart 누락 → 미연결" "$(cd "$q" && scripts/doctor.sh 2>&1)" "검사 게이트 미연결: claude(.claude/settings.json)"
  printf '{"hooks":{}}\n' >"$q/.codex/hooks.json"; printf '{}\n' >"$q/.agents/hooks.json"
  out=$(install_kit "$q" 2>&1)
  has "install.sh: Claude 훅 일부 누락 → 합치기 안내" "$out" "검사 게이트 훅(Claude)이 연결되지 않았다"
  has "install.sh: 기존 .codex/hooks.json 보존 안내" "$out" "기존 .codex/hooks.json을 보존했다"
  has "install.sh: 기존 .agents/hooks.json 보존 안내" "$out" "기존 .agents/hooks.json을 보존했다"
  eq "install.sh: 기존 .codex/hooks.json 덮어쓰지 않음" "$(cat "$q/.codex/hooks.json")" '{"hooks":{}}'
  v=codex
  # 초기 커밋 전 빈 저장소: 인덱스가 없어도 지문을 만든다
  p=$(new_proj gate-empty); install_kit "$p" >/dev/null 2>&1
  sg "$p" start start >/dev/null; eq "빈 저장소: 변경 없음 → 허용" "$(sg "$p" stop stop)" "{}"
  printf 'y\n' >"$p/b.py"; has "빈 저장소: 새 파일 → 차단" "$(sg "$p" stop stop)" '"decision":"block"'
  check_not "빈 저장소: error.log 없음" test -e "$p/.harness/.gate/error.log"
  # 내부 오류 → 허용 + error.log
  mkdir -p "$TMP/badgit"; printf '#!/bin/sh\ncase "$*" in *write-tree*) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v git)" >"$TMP/badgit/git"; chmod +x "$TMP/badgit/git"
  out=$(sg "$p" stop stop PATH="$TMP/badgit:$PATH"); eq "내부 오류 → 허용({})" "$out" "{}"
  check "내부 오류 → .harness/.gate/error.log" test -s "$p/.harness/.gate/error.log"
  has "doctor.sh: 게이트 내부 오류 경고" "$(cd "$p" && scripts/doctor.sh 2>&1)" "검사 게이트 내부 오류 1건"
  # Git 저장소 아님 · .harness 없음
  q="$TMP/ws/gate-nogit"; mkdir -p "$q"; cp -R "$p/scripts" "$q/"; mkdir -p "$q/.harness"
  eq "Git 저장소 아님 → 허용" "$(sg "$q" stop stop)" "{}"; check_not "Git 저장소 아님: 상태 파일 없음" test -e "$q/.harness/.gate"
  q=$(new_proj gate-noharness); cp -R "$p/scripts" "$q/"; printf 'z\n' >"$q/c.py"
  eq ".harness 없음 → 허용" "$(sg "$q" stop stop)" "{}"
  # linked worktree: 지문 계산과 리뷰어 즉시 허용
  p=$(new_proj gate-wt); printf 'x = 1\n' >"$p/a.py"; install_kit "$p" >/dev/null 2>&1; commit_all "$p" init
  wt="$TMP/ws/gate-wt-linked"; git -C "$p" worktree add -q --detach "$wt" HEAD
  sg "$wt" start start >/dev/null; printf 'x = 9\n' >"$wt/a.py"
  has "linked worktree: 바뀜 → 차단" "$(sg "$wt" stop stop)" '"decision":"block"'
  check_not "linked worktree: error.log 없음" test -e "$wt/.harness/.gate/error.log"
  fpb=$(cksum <"$p/.git/index")
  (cd "$wt" && scripts/check.sh >/dev/null 2>&1); eq "linked worktree: 지문 계산이 원래 인덱스를 바꾸지 않음" "$(cksum <"$p/.git/index")" "$fpb"
  eq "linked worktree: check PASS 뒤 허용" "$(sg "$wt" stop stop)" "{}"
  rm -rf "$wt/.harness/.gate"; out=$(sg "$wt" stop stop HARNESS_ROLE=reviewer)
  eq "리뷰어(HARNESS_ROLE) → 허용" "$out" "{}"; check_not "리뷰어: 아무것도 쓰지 않음" test -e "$wt/.harness/.gate"
  # dispatch.sh가 리뷰어에 HARNESS_ROLE을 넘긴다
  has "dispatch.sh: HARNESS_ROLE 전달" "$(cat "$p/scripts/dispatch.sh")" "export HARNESS_ROLE=reviewer"
  # doctor: 연결 상태
  has "doctor.sh: 게이트 연결됨" "$(cd "$p" && scripts/doctor.sh 2>&1)" "검사 게이트 훅 연결됨"
  rm -f "$p/.agents/hooks.json"
  has "doctor.sh: 게이트 미연결(agy)" "$(cd "$p" && scripts/doctor.sh 2>&1)" "검사 게이트 미연결: agy(.agents/hooks.json)"
}

t_post_commit() {
  # .githooks/post-commit 자동 리뷰(F-30). 가짜 codex만 있는 PATH에서 돈다(실제 CLI를 부르지 않는다)
  local p q out sha sha2 d="$TMP/fakepc" t0 base="$TMP/pc-noclis"
  path_without "$base" claude codex agy gemini
  mkdir -p "$d"; cat >"$d/codex" <<'EOF2'
#!/usr/bin/env bash
out=""; prev=""; for a in "$@"; do [[ $prev == --output-last-message ]] && out=$a; prev=$a; done
cat >/dev/null; [[ -n $out ]] && printf '# 결과\n판정: PASS\n' >"$out"; exit 0
EOF2
  chmod +x "$d/codex"
  p=$(new_proj postc); printf 'x = 1\n' >"$p/a.py"; install_kit "$p" >/dev/null 2>&1; commit_all "$p" init
  pc() { (cd "$p" && env -u HARNESS_NO_AUTO_REVIEW PATH="$d:$base" "$@" 2>&1); }
  check "post-commit: 키트 훅 설치(실행 권한)" test -x "$p/.githooks/post-commit"
  printf 'x = 2\n' >"$p/a.py"; t0=$(date +%s)
  out=$(pc git commit -qam code); eq "post-commit: 커밋 exit 0" "$?" "0"
  check "post-commit: 3초 안에 끝남(백그라운드 리뷰)" test $(( $(date +%s) - t0 )) -le 3
  sha=$(git -C "$p" rev-parse --short HEAD)
  has "post-commit: 코드 커밋 → 자동 리뷰 시작" "$out" "자동 리뷰 시작: R-$sha"
  check "post-commit: 리뷰 결과 도착" wait_file "$p/.harness/reviews/R-$sha.md"
  # 같은 범위 수동 요청 → 생략하고 실제 ID를 알려 준다 / RETRY=1이면 띄운다
  out=$(pc scripts/dispatch.sh review T01 HEAD~1..HEAD); eq "같은 범위 수동 요청: exit 0" "$?" "0"
  has "같은 범위 수동 요청 → 생략" "$out" "리뷰 생략: 같은 범위"
  has "생략 메시지에 실제 ID" "$out" "ID R-$sha"
  check_not "생략: T01 대기 항목 없음" grep -q '^T01' "$p/.harness/reviews/.pending"
  out=$(pc env RETRY=1 scripts/dispatch.sh review T02 HEAD~1..HEAD); has "RETRY=1 → 같은 범위라도 리뷰" "$out" "review 시작: T02"
  check "RETRY=1: 결과 도착" wait_file "$p/.harness/reviews/T02.md"
  pc scripts/review-status.sh --done "R-$sha" >/dev/null; pc scripts/review-status.sh --done T02 >/dev/null
  out=$(pc scripts/dispatch.sh review T03 HEAD~1..HEAD); has "--done 뒤에도 같은 범위 생략(reviews.jsonl)" "$out" "리뷰 생략: 같은 범위"
  # 생략 사례(모두 exit 0, 리뷰 없음)
  printf '# doc\n' >"$p/NOTES.md"; git -C "$p" add NOTES.md
  out=$(pc git commit -qm docs); eq "문서만 커밋: exit 0" "$?" "0"; lacks "문서만 커밋 → 자동 리뷰 없음" "$out" "자동 리뷰"
  cp "$p/harness.conf" "$TMP/pc-conf"; conf_add "$p" 'AUTO_REVIEW=0'
  printf 'x = 3\n' >"$p/a.py"; out=$(pc git commit -qam off); lacks "AUTO_REVIEW=0 → 생략" "$out" "자동 리뷰"
  cp "$TMP/pc-conf" "$p/harness.conf"
  printf 'x = 4\n' >"$p/a.py"; out=$(pc env HARNESS_NO_AUTO_REVIEW=1 git commit -qam once); lacks "HARNESS_NO_AUTO_REVIEW=1 → 생략" "$out" "자동 리뷰"
  printf 'x = 5\n' >"$p/a.py"; out=$(pc env HARNESS_ROLE=worker git commit -qam role); lacks "HARNESS_ROLE → 생략" "$out" "자동 리뷰"
  printf 'x = 6\n' >"$p/a.py"; out=$(cd "$p" && env -u HARNESS_NO_AUTO_REVIEW PATH="$base" git commit -qam nocli 2>&1)
  eq "리뷰어 CLI 미설치: exit 0" "$?" "0"; eq "리뷰어 CLI 미설치 → 조용히 생략" "$out" ""
  mkdir -p "$p/.git/rebase-merge"; printf 'x = 7\n' >"$p/a.py"; out=$(pc git commit -qam rebasing); rm -rf "$p/.git/rebase-merge"
  lacks "rebase 진행 중 → 생략" "$out" "자동 리뷰"
  git -C "$p" checkout -q -b side; printf 'y = 1\n' >"$p/b.py"; git -C "$p" add b.py; HARNESS_NO_AUTO_REVIEW=1 git -C "$p" commit -qm side
  git -C "$p" checkout -q -; printf 'x = 8\n' >"$p/a.py"; HARNESS_NO_AUTO_REVIEW=1 git -C "$p" commit -qam main8
  out=$(pc git merge -q --no-ff -m merge side); lacks "머지 커밋 → 생략" "$out" "자동 리뷰"
  q=$(new_proj postc-first); install_kit "$q" >/dev/null 2>&1; git -C "$q" add -A
  out=$(cd "$q" && env -u HARNESS_NO_AUTO_REVIEW PATH="$d:$base" git commit -qm first 2>&1); eq "첫 커밋: exit 0" "$?" "0"; lacks "첫 커밋 → 생략" "$out" "자동 리뷰"
  # dispatch 실패 → 경고 한 줄, 커밋은 성공
  printf 'ORCH_BACKEND="nope"\n' >>"$p/.harness/models.local.env"
  printf 'x = 9\n' >"$p/a.py"; out=$(pc git commit -qam fail); eq "dispatch 실패해도 커밋 exit 0" "$?" "0"
  has "dispatch 실패 → 경고" "$out" "자동 리뷰를 띄우지 못함"
  sed -i.bak '/ORCH_BACKEND="nope"/d' "$p/.harness/models.local.env"; rm -f "$p/.harness/models.local.env.bak"
  has "doctor.sh: 자동 리뷰 상태 표시" "$(cd "$p" && PATH="$d:$base" scripts/doctor.sh 2>&1)" "post-commit 자동 리뷰=on"
}

t_single_vendor() {
  # 단일 벤더 비동기 리뷰(F-31): 대체 슬롯 CLI가 없으면 같은 벤더로 리뷰한다
  local p out base="$TMP/sv-noclis" fc="$TMP/sv-claude" fx="$TMP/sv-codex" lf
  path_without "$base" claude codex agy gemini
  mkdir -p "$fc" "$fx"
  printf '#!/bin/sh\n[ "$1" = --version ] && { echo "9.9.9 (fake)"; exit 0; }\ncat >/dev/null; printf "# 결과\\n판정: PASS\\n"\n' >"$fc/claude"
  printf '#!/bin/sh\n[ "$1" = --version ] && { echo "codex 9.9.9"; exit 0; }\nout=""; prev=""; for a in "$@"; do [ "$prev" = --output-last-message ] && out=$a; prev=$a; done\ncat >/dev/null; [ -n "$out" ] && printf "# 결과\\n판정: PASS\\n" >"$out"; exit 0\n' >"$fx/codex"
  chmod +x "$fc/claude" "$fx/codex"
  p=$(new_proj single); printf 'x = 1\n' >"$p/a.py"; install_kit "$p" >/dev/null 2>&1; commit_all "$p" init
  printf 'x = 2\n' >"$p/a.py"; commit_all "$p" change
  es() { (cd "$p" && PATH="$1" bash -c 'source scripts/lib.sh; effective_review_slot codex codex/default claude/default:medium cli'); }
  eq "실효 슬롯: 대체 CLI(claude) 없음 → 같은 벤더 유지" "$(es "$fx:$base")" "codex/default"
  eq "실효 슬롯: 대체 CLI 있음 → 대체 슬롯" "$(es "$fc:$fx:$base")" "claude/default:medium"
  out=$(cd "$p" && PATH="$fx:$base" MAIN_VENDOR=codex ROLE_REVIEW=codex/default ROLE_REVIEW_FALLBACK=claude/default:medium scripts/dispatch.sh review S1 HEAD~1..HEAD 2>&1)
  has "dispatch: codex만 설치 → 미설치 claude로 바꾸지 않음(단일 벤더 알림)" "$out" "단일 벤더 비동기 리뷰(codex/default"
  check "dispatch: 단일 벤더 리뷰 결과 도착" wait_file "$p/.harness/reviews/S1.md"
  lf="$p/.harness/models.local.env"; rm -f "$lf"
  out=$(cd "$p" && PATH="$fc:$base" scripts/configure.sh --main claude --review claude/default:medium --audit claude/default:high --task claude/default:medium --fast claude/default:low --no-doctor 2>&1)   # doctor가 안내하는 단일 벤더 명령
  has_line "configure: 같은 벤더 리뷰 → ROLE_REVIEW_FALLBACK 비움" "$lf" 'ROLE_REVIEW_FALLBACK=""'
  has "configure: 한도 공유 안내" "$out" "같은 구독 한도를 공유"
  out=$(cd "$p" && PATH="$fc:$base" scripts/doctor.sh --cli 2>&1)
  has "doctor: CLI 1종(claude)·같은 벤더 리뷰 → INFO" "$out" "[INFO] 단일 벤더 비동기 리뷰: claude"
  lacks "doctor: 단일 벤더면 리뷰어 WARN 없음" "$out" "[WARN]"
  rm -f "$lf"
  out=$(cd "$p" && PATH="$fc:$base" scripts/doctor.sh --cli 2>&1)
  has "doctor: 기본 리뷰어(codex) 미설치 → WARN" "$out" "교차 리뷰 CLI 'codex'가 없음"
  has "doctor: claude만 설치 → 단일 벤더 설정 명령 안내" "$out" "scripts/configure.sh --review claude/default:medium"
  out=$(cd "$p" && PATH="$fc:$fx:$base" ROLE_REVIEW=claude/default ROLE_REVIEW_FALLBACK="" scripts/doctor.sh --cli 2>&1)
  has "doctor: 다른 벤더 CLI가 있는데 같은 벤더 리뷰 → 교차 리뷰 권장" "$out" "설치된 다른 벤더(codex)로 교차 리뷰 권장"
}

# ── 실행 ───────────────────────────────────────────────────────
run_groups t_meta t_stop_gate t_post_commit t_single_vendor t_install_empty t_install_stacks t_install_packs t_install_update t_install_hooks t_install_guard t_configure t_gates t_orch_cli t_examples t_doctor t_secrets_location t_extract_errors t_loop_guard t_dispatch_inline t_review_metrics t_antigravity
