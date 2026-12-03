#!/usr/bin/env bash
# 팩 테스트: app(smoke.sh·smoke.d) · monorepo(stack-run.sh). 틀은 tests/lib.sh. 사용법은 tests/smoke-kit.sh와 같다.
source "$(dirname "$0")/../../tests/lib.sh"

t_pack_app() {
  local p out
  p=$(new_proj packapp); install_kit "$p" --pack app >/dev/null 2>&1; commit_all "$p"
  cp "$p/harness.conf" "$TMP/conf.orig"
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
  # smoke.sh: 빌드 실패면 build.log 오류 줄, 기동 실패면 app.log 오류 줄(시크릿 값은 가림)
  local port=$(( 21000 + $$ % 20000 )) sec="$TMP/extract-secret.env"
  cp "$TMP/conf.orig" "$p/harness.conf"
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
  # smoke.sh 빌드 실패 3회 → 경고
  cp "$TMP/conf.orig" "$p/harness.conf"
  conf_add "$p" "SMOKE_PORT=$(( 22000 + $$ % 20000 ))"; conf_add "$p" "START_CMD='true'"
  conf_add "$p" "BUILD_CMD='echo src/x.js:3: error: build-broke-xyz; exit 1'"
  for i in 1 2 3; do out=$(cd "$p" && scripts/smoke.sh 2>&1); done
  has "smoke.sh: 같은 빌드 실패 3회 → [loop-guard]" "$out" "3회 연속(SMOKE)"
  cp "$TMP/conf.orig" "$p/harness.conf"
}

t_pack_monorepo() {
  local p out
  p=$(new_proj packmono); install_kit "$p" --pack monorepo >/dev/null 2>&1; commit_all "$p"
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
  out=$(cd "$p" && scripts/doctor.sh 2>&1); lacks "doctor.sh: stack-run.sh 있으면 팩 안내 없음" "$out" "--pack monorepo"
  rm -f "$p/scripts/stack-run.sh"
  has "doctor.sh: stacks.conf만 있고 stack-run.sh 없음 → 팩 안내" "$(cd "$p" && scripts/doctor.sh 2>&1)" "install.sh . --pack monorepo"
}

run_groups t_pack_app t_pack_monorepo
